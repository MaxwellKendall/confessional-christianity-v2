'use client';

// /me/catechism (TKL-1192): a card per child (catechism, question, progress),
// Add a child and Edit a child, from the approved TKL-1191 prototype. Sheets
// open from the URL (?add=1, ?edit=<child>[&remove=1]) so they can be linked.
import './catechism.css';

import Link from 'next/link';
import { usePathname, useRouter, useSearchParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';

import type { PublicCognitoConfig } from '@/lib/account/config';
import { addChildChanges, editChildChanges, removeChildChanges, type CatechismChild } from '@/lib/sync/catechism';

import { AddChildSheet, EditChildSheet } from './ChildSheets';
import { EditIcon, KidAvatar, NoticeBar, PlusIcon, SignedOut, Synced, Unavailable } from './parts';
import { useCatechismQuestion } from './useCatechismQuestion';
import { useCatechismSync } from './useCatechismSync';

function ChildCard({ child, index }: { child: CatechismChild; index: number }) {
  const q = useCatechismQuestion(child.finished ? null : child.catechismId, child.finished ? null : child.currentQuestion);
  const shown = Math.min(child.currentQuestion, child.total);
  return (
    <div className="cw-card" data-testid="child-card">
      <div className="top">
        <KidAvatar name={child.name} index={index} />
        <div style={{ flex: 1, minWidth: 0 }}>
          <div className="name">{child.name}</div>
          <div className="cw-meta">{child.title}</div>
        </div>
        <Link className="cw-iconbtn" href={`/me/catechism?edit=${child.id}`} scroll={false} title={`Edit ${child.name}`} aria-label={`Edit ${child.name}`}>
          <EditIcon />
        </Link>
      </div>
      <div>
        <div className="cw-qnum">{child.finished ? `All ${child.total} questions` : `Q. ${shown} of ${child.total}`}</div>
        <div className="cw-prog" style={{ marginTop: 8 }}>
          <i style={{ width: `${((child.currentQuestion - 1) / child.total) * 100}%` }} />
        </div>
      </div>
      <div className="q">
        {child.finished
          ? `${child.name} has finished the ${child.title}.`
          : q.kind === 'ready'
            ? q.question.question
            : q.kind === 'loading'
              ? <span className="cw-sk" style={{ display: 'block', height: 48 }} />
              : `Question ${shown}`}
      </div>
      <Link className="cw-btn primary block" href={`/me/catechism/${child.id}`}>
        {child.finished ? 'Review' : `Begin Q. ${shown}`}
      </Link>
    </div>
  );
}

export function CatechismClient({ config, syncUrl }: { config: PublicCognitoConfig | null; syncUrl: string | null }) {
  const { phase, model, notice, status, load, edit, retryNow, dismissNotice } = useCatechismSync(config, syncUrl);
  const params = useSearchParams();
  const router = useRouter();
  const pathname = usePathname();
  const [toast, setToast] = useState<string | null>(null);

  const adding = params.get('add') === '1';
  const editingId = params.get('edit');
  const confirmRemove = params.get('remove') === '1';
  const editing = editingId ? model?.children.find((c) => c.id === editingId.toLowerCase()) ?? null : null;

  const setQuery = useCallback(
    (query: string) => router.replace(query ? `${pathname}?${query}` : pathname, { scroll: false }),
    [router, pathname],
  );
  const close = useCallback(() => setQuery(''), [setQuery]);

  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(null), 2600);
    return () => clearTimeout(t);
  }, [toast]);

  if (phase.kind === 'unavailable') return <Unavailable />;
  if (phase.kind === 'signedOut') return <SignedOut />;

  const head = (
    <>
      <div className="cw-caps">Catechism</div>
      <div className="cw-head">
        <h1 className="cw-h-page">Who are you catechizing?</h1>
        {phase.kind === 'ready' && <Synced status={status} />}
      </div>
    </>
  );

  if (phase.kind === 'loading' || !model) {
    return (
      <div className="cw cw-wide" data-testid="catechism-loading">
        {head}
        {phase.kind === 'error' ? (
          <div className="cw-err" role="alert" style={{ marginTop: 16 }} data-testid="catechism-error">
            <span>Couldn&apos;t load your children. {phase.message}</span>
            <button type="button" onClick={() => void load()}>Retry</button>
          </div>
        ) : (
          <div className="cw-pager" aria-busy="true">
            {[0, 1].map((i) => (
              <div key={i} className="cw-card">
                <div className="cw-sk" style={{ height: 40, width: '50%' }} />
                <div className="cw-sk" style={{ height: 60 }} />
                <div className="cw-sk" style={{ height: 48 }} />
              </div>
            ))}
          </div>
        )}
      </div>
    );
  }

  const sheets = (
    <>
      {adding && (
        <AddChildSheet
          model={model}
          onClose={close}
          onSave={async (values) => {
            const result = await edit(
              { what: values.name.trim(), build: (m, ctx) => addChildChanges(m, values, ctx).changes },
              () => close(),
            );
            if (result.ok) setToast(`${values.name.trim()} added. The app shows them after its next sync.`);
            return result.formError ?? null;
          }}
        />
      )}
      {editing && (
        <EditChildSheet
          key={editing.id}
          model={model}
          child={editing}
          confirmRemove={confirmRemove}
          onConfirmRemove={(on) => setQuery(`edit=${editing.id}${on ? '&remove=1' : ''}`)}
          onClose={close}
          onSave={async (values) => {
            const result = await edit(
              { what: `${editing.name}'s details`, build: (m, ctx) => editChildChanges(m, editing.id, values, ctx) },
              () => close(),
            );
            if (result.ok) setToast('Saved.');
            return result.formError ?? null;
          }}
          onRemove={() => {
            if (!editing.canRemove) return;
            const name = editing.name;
            close();
            void edit({ what: `Removing ${name}`, removing: true, build: (m, ctx) => removeChildChanges(m, editing.id, ctx) }).then(
              (result) => result.ok && setToast(`${name} removed.`),
            );
          }}
        />
      )}
      {toast && <div className="cw-toast" role="status">{toast}</div>}
    </>
  );

  if (model.children.length === 0) {
    return (
      <div className="cw cw-col" style={{ textAlign: 'center', paddingTop: 48 }} data-testid="catechism-empty">
        <div className="cw-caps">Catechism</div>
        <h1 className="cw-h-page">Who are you catechizing?</h1>
        <NoticeBar notice={notice} onRetry={retryNow} onDismiss={dismissNotice} />
        <p className="cw-sub" style={{ maxWidth: '24rem', margin: '12px auto 22px' }}>
          Add a child to start a catechism. You pick the catechism and where to start; the app shows the same child.
        </p>
        <Link href="/me/catechism?add=1" scroll={false} className="cw-btn primary" style={{ minWidth: 220 }}>
          Add a child
        </Link>
        {sheets}
      </div>
    );
  }

  return (
    <div className="cw cw-wide" data-testid="catechism-children">
      {head}
      <NoticeBar notice={notice} onRetry={retryNow} onDismiss={dismissNotice} />
      <div className="cw-pager">
        {model.children.map((child, i) => (
          <ChildCard key={child.id} child={child} index={i} />
        ))}
        <Link className="cw-card add" href="/me/catechism?add=1" scroll={false}>
          <span className="cw-kid"><PlusIcon /></span>
          <div className="cw-h-sec">Add a child</div>
          <div className="cw-meta">Another child, another catechism</div>
        </Link>
      </div>
      <div className="cw-dots" aria-hidden="true">
        {model.children.map((c, i) => <i key={c.id} className={i === 0 ? 'on' : ''} />)}
        <i />
      </div>
      {sheets}
    </div>
  );
}
