'use client';

// /me/catechism/[child] (TKL-1192): the session for a child's current
// question (question, answer, proof texts linking to /scripture). "Next
// question" advances catechism_pacing.current_question and writes the
// question's milestone, exactly as the app does; the app shows it after its
// next pull. "Prev" moves the position only.
import './catechism.css';

import Link from 'next/link';
import { useMemo, useState } from 'react';

import { ActiveProofTexts, ClauseLines, useActiveClause } from '@/components/ClauseProofTexts';
import type { PublicCognitoConfig } from '@/lib/account/config';
import type { CatechismQuestion } from '@/lib/catechismQuestion';
import { activeClauseLabel } from '@/lib/clauseProofs';
import { milestonesFor } from '@/lib/milestones';
import { advanceChanges, jumpChanges, type CatechismChild } from '@/lib/sync/catechism';
import { catechismSlugFor } from '@/lib/sync/programs';

import { CheckIcon, NoticeBar, SignedOut, Synced, Unavailable } from './parts';
import { useCatechismQuestion } from './useCatechismQuestion';
import { useCatechismSync } from './useCatechismSync';

/** The catechism division a child just finished by answering `question`, if any. */
const finishedDivision = (child: CatechismChild, question: number) =>
  milestonesFor(catechismSlugFor(child.catechismId)).find((m) => m.range[1] === question);

/** Interactive question + answer clauses + default-shown scripture (TKL-1206).
 * Keyed by catechism+number so switching questions resets to the first clause. */
function SessionQuestionBody({ question }: { question: CatechismQuestion }) {
  const { activeMarker, setActiveMarker, selectableMarkers, verseTexts } = useActiveClause(question.proofs);
  const answerLines = useMemo(() => [question.answer], [question.answer]);
  const activeLabel = useMemo(
    () => activeClauseLabel(answerLines, activeMarker),
    [answerLines, activeMarker],
  );

  return (
    <>
      <h1 className="cw-question">{question.question}</h1>
      <div className="cw-caps" style={{ marginBottom: 8 }}>Answer</div>
      <div className="cw-answer">
        <ClauseLines
          lines={answerLines}
          selectableMarkers={selectableMarkers}
          activeMarker={activeMarker}
          onSelectMarker={setActiveMarker}
        />
      </div>
      <div className="cw-proofs">
        {question.proofs.length > 0 ? (
          <ActiveProofTexts
            heading="The Scripture Behind It"
            groups={question.proofs}
            activeMarker={activeMarker}
            activeLabel={activeLabel}
            verseTexts={verseTexts}
          />
        ) : (
          <div className="cw-meta">This catechism gives no proof texts for this question.</div>
        )}
      </div>
    </>
  );
}

function Skeleton() {
  return (
    <div aria-busy="true" data-testid="session-loading">
      <div className="cw-sk" style={{ height: 14, width: 160, marginTop: 4 }} />
      <div className="cw-sk" style={{ height: 30, marginTop: 18 }} />
      <div className="cw-sk" style={{ height: 30, width: '70%', marginTop: 8 }} />
      <div className="cw-sk" style={{ height: 90, marginTop: 28 }} />
    </div>
  );
}

export function SessionClient({
  config,
  syncUrl,
  childId,
}: {
  config: PublicCognitoConfig | null;
  syncUrl: string | null;
  childId: string;
}) {
  const { phase, model, notice, status, load, edit, retryNow, dismissNotice } = useCatechismSync(config, syncUrl);
  const [reached, setReached] = useState<{ question: number; title: string } | null>(null);
  const child = model?.children.find((c) => c.id === childId.toLowerCase()) ?? null;
  const question = useCatechismQuestion(child && !child.finished ? child.catechismId : null, child && !child.finished ? child.currentQuestion : null, true);

  if (phase.kind === 'unavailable') return <Unavailable />;
  if (phase.kind === 'signedOut') return <SignedOut />;

  const crumbs = (
    <div className="cw-crumbs">
      <Link href="/me/catechism">Catechism</Link>
      <span aria-hidden="true">›</span>
      <b>{child?.name ?? '…'}</b>
    </div>
  );

  if (phase.kind === 'error') {
    return (
      <div className="cw cw-col">
        {crumbs}
        <div className="cw-err" role="alert" data-testid="session-error">
          <span>Couldn&apos;t load this child. {phase.message}</span>
          <button type="button" onClick={() => void load()}>Retry</button>
        </div>
      </div>
    );
  }
  if (phase.kind === 'loading' || !model) {
    return (
      <div className="cw cw-col">
        {crumbs}
        <Skeleton />
      </div>
    );
  }
  if (!child) {
    return (
      <div className="cw cw-col" data-testid="session-missing">
        {crumbs}
        <p className="cw-sub">This child isn&apos;t in your account any more.</p>
        <Link href="/me/catechism" className="cw-btn line sm" style={{ marginTop: 12 }}>All children</Link>
      </div>
    );
  }

  const current = child.currentQuestion;
  const shown = Math.min(current, child.total);
  const next = () => {
    const division = finishedDivision(child, current);
    setReached(null);
    void edit({ what: `${child.name}'s progress`, build: (m, ctx) => advanceChanges(m, child.id, ctx) }, () => {
      if (division) setReached({ question: current, title: division.title });
      window.scrollTo({ top: 0 });
    });
  };
  const prev = () => {
    setReached(null);
    void edit({ what: `${child.name}'s progress`, build: (m, ctx) => jumpChanges(m, child.id, Math.min(current, child.total + 1) - 1, ctx) }, () =>
      window.scrollTo({ top: 0 }),
    );
  };

  return (
    <div className="cw cw-col" data-testid="session">
      {crumbs}
      <div className="cw-head">
        <div className="cw-qnum" data-testid="session-qnum">
          {child.finished ? `All ${child.total} questions · ${child.catechismId === 'CFYC' ? 'CfYC' : child.catechismId}` : `Question ${shown} of ${child.total} · ${child.catechismId === 'CFYC' ? 'CfYC' : child.catechismId}`}
        </div>
        <Synced status={status} />
      </div>
      <div className="cw-prog" style={{ marginTop: 10 }}>
        <i style={{ width: `${((current - 1) / child.total) * 100}%` }} />
      </div>

      {child.finished ? (
        <>
          <h1 className="cw-question">{child.name} has finished the {child.title}.</h1>
          <p className="cw-sub">Every question has been introduced. Go back to review any of them.</p>
        </>
      ) : question.kind === 'ready' ? (
        <SessionQuestionBody
          key={`${question.question.catechismId}:${question.question.number}`}
          question={question.question}
        />
      ) : question.kind === 'loading' ? (
        <Skeleton />
      ) : (
        <h1 className="cw-question">Question {shown}</h1>
      )}

      {reached && (
        <div className="cw-milestone" role="status" data-testid="session-milestone">
          <CheckIcon />
          <span>
            <b>{child.name} finished “{reached.title}”</b> with Q. {reached.question}.
          </span>
        </div>
      )}
      <NoticeBar notice={notice} onRetry={retryNow} onDismiss={dismissNotice} />

      <div className="cw-foot">
        <button type="button" className="cw-btn line sm" onClick={prev} disabled={current <= 1}>
          ← Prev
        </button>
        {!child.finished && (
          <button type="button" className="cw-btn primary" onClick={next} data-testid="session-next">
            {current >= child.total ? 'Finish the catechism' : 'Next question →'}
          </button>
        )}
      </div>
      {!child.finished && (
        <p className="cw-meta" style={{ marginTop: 12 }}>
          {current >= child.total
            ? `Next marks the ${child.title} finished for ${child.name}; the app shows it after its next sync.`
            : `Next moves ${child.name} to Q. ${current + 1}; the app shows it after its next sync.`}
        </p>
      )}
    </div>
  );
}
