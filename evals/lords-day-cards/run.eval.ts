import { mkdirSync, readFileSync, writeFileSync } from 'fs';
import path from 'path';
import { expect, test } from 'vitest';

import { SERMON_FIELDS, normalizeForMatch, type DraftCard, type SermonDetails, type SermonField } from '@/lib/lordsDay/cards';
import { cardsModel, cardsThinkingLevel } from '@/lib/lordsDay/gemini';
import { handleCardsRequest } from '@/lib/lordsDay/handler';
import type { JournalSummary } from '@/lib/lordsDay/journal';
import { proposeGroups, scoreGrouping } from '@/lib/lordsDay/grouping';
import { MAX_PAGES } from '@/lib/lordsDay/handler';
import { createRateLimiter } from '@/lib/lordsDay/rateLimit';

import { sermonFieldMadeUp, sermonFieldMatches, sermonFieldMisread } from './sermonMatch';

// Golden eval for the photo → cards generator (TKL-861). Calls Gemini for real
// (costs money: ~$0.01 per photo at the recorded rates). Run from the repo root:
//   set -a; source ~/dev/.secrets.env; set +a; npm run eval:cards
//   GEMINI_CARDS_MODEL=gemini-3.5-flash-lite npm run eval:cards   # compare a model
//   GEMINI_CARDS_THINKING=default npm run eval:cards              # compare a thinking level (low is the default)
// Writes evals/lords-day-cards/results/<model>.json and prints per-case pass and a total.
//
// A case passes when: (1) it drafts at least 3 cards, (2) a Verse card names the
// sermon passage (book and chapter), and (3) Key point / Quote cards carry at least
// 2 of its 4 key spans. Every card is one of the three kinds by construction.
//
// The journal (TKL-1058): every case's `done.journal.fairCopy` must be present and carry at
// least 2 of its key spans; cases with `topics` truth also need the first WCF topic returned
// to be one of those chapters.
//
// Cases with `sermon` truth (TKL-1061) also score the response's `sermon` object:
// each field must match the truth, and the run FAILS if any field is made up (a
// value where the truth is null, or a different value that isn't a misreading of
// it, sermonMatch.ts; misreads are reported and fail the case only). Cases with `typed` send
// typed notes instead of a photo.
//
// The grouping eval (TKL-1107) sends each batch in grouping.json the way the app's
// batch import does (chunks of up to 6 photos, no title/preacher/passage), groups
// the pages from the `sermon` events that come back plus the batch's photo times,
// and scores that against the batch's truth. It runs only when EVAL_CASES is unset
// or names `grouping`. ~18 photos, about $0.2 a run.

const DIR = __dirname;

interface Case {
  id: string;
  photo?: string;
  typed?: string;
  passage: string;
  otherPassages: string[];
  keySpans: string[];
  sermon?: Record<SermonField, string | null>;
  /** TKL-1058: WCF chapters (1-33) a fair reading of the notes could tag */
  topics?: number[];
}

const { cases } = JSON.parse(readFileSync(path.join(DIR, 'truth.json'), 'utf8')) as { cases: Case[] };

const bookChapter = (osis: string) => osis.split('-')[0].split('.').slice(0, 2).join('.');

const spanFound = (span: string, haystack: string) =>
  span.split('|').some((alt) => haystack.includes(normalizeForMatch(alt)));

const median = (xs: (number | null)[]) => {
  const v = xs.filter((x): x is number => x !== null).sort((a, b) => a - b);
  return v.length ? v[Math.floor(v.length / 2)] : null;
};

const runCase = async (c: Case, model: string, apiKey: string) => {
  const payload = c.typed
    ? { extractedText: c.typed }
    : { images: [{ data: readFileSync(path.join(DIR, c.photo!)).toString('base64'), mimeType: 'image/jpeg' }] };
  const started = Date.now();
  const response = await handleCardsRequest(
    new Request('http://eval/api/lords-day/cards', {
      method: 'POST',
      headers: { authorization: 'Bearer eval', 'content-type': 'application/json' },
      body: JSON.stringify(payload),
    }),
    {
      geminiApiKey: apiKey,
      model,
      thinkingLevel: cardsThinkingLevel(),
      verifyAccessToken: async () => ({ sub: 'eval' }),
      limiter: createRateLimiter({ limit: 1000, windowMs: 1000 }),
    },
  );
  // read the stream as the app does, so time to the first thought and first card is real
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const events: any[] = [];
  let firstThoughtSeconds: number | null = null;
  let firstCardSeconds: number | null = null;
  const reader = response.body!.pipeThrough(new TextDecoderStream()).getReader();
  let buffered = '';
  for (;;) {
    const { value, done: ended } = await reader.read();
    if (ended) break;
    buffered += value;
    const lines = buffered.split('\n');
    buffered = lines.pop() ?? '';
    for (const line of lines.filter(Boolean)) {
      const event = JSON.parse(line);
      const at = (Date.now() - started) / 1000;
      if (event.type === 'thought' && firstThoughtSeconds === null) firstThoughtSeconds = at;
      if (event.type === 'card' && firstCardSeconds === null) firstCardSeconds = at;
      events.push(event);
    }
  }
  if (buffered.trim()) events.push(JSON.parse(buffered));
  const seconds = (Date.now() - started) / 1000;
  const firstCardIndex = events.findIndex((e) => e.type === 'card');
  const page = events.find((e) => e.type === 'page');
  const error = events.find((e) => e.type === 'error');
  const done = events.find((e) => e.type === 'done') ?? { cards: [], rejected: 0, costUsd: 0 };
  const cards: DraftCard[] = done.cards;

  const verses = cards.filter((k) => k.kind === 'verse').map((k) => bookChapter(k.osis!));
  const prose = normalizeForMatch(
    cards
      .filter((k) => k.kind !== 'verse')
      .map((k) => k.text)
      .join(' \n '),
  );
  const transcript = normalizeForMatch(page?.extractedText ?? '');
  const spansInCards = c.keySpans.filter((s) => spanFound(s, prose));
  const spansInTranscript = c.keySpans.filter((s) => spanFound(s, transcript));
  const passageFound = c.passage === '' || verses.includes(c.passage);
  const sermon: SermonDetails | undefined = done.sermon;
  const sermonScore = c.sermon
    ? {
        matched: SERMON_FIELDS.filter((f) => sermonFieldMatches(f, sermon?.[f] ?? null, c.sermon![f])),
        misread: SERMON_FIELDS.filter((f) => sermonFieldMisread(f, sermon?.[f] ?? null, c.sermon![f])),
        madeUp: SERMON_FIELDS.filter((f) => sermonFieldMadeUp(f, sermon?.[f] ?? null, c.sermon![f])),
      }
    : undefined;
  const otherFound = c.otherPassages.filter((p) => verses.includes(p));
  const journal: JournalSummary | undefined = done.journal;
  const topics = journal?.topics.map((t) => t.chapter) ?? [];
  const fairCopy = normalizeForMatch(journal?.fairCopy ?? '');
  const spansInFairCopy = c.keySpans.filter((s) => spanFound(s, fairCopy));

  const checks = {
    atLeast3Cards: cards.length >= 3,
    passageFound,
    keySpans: spansInCards.length >= 2,
    ...(sermonScore ? { sermon: sermonScore.matched.length === SERMON_FIELDS.length } : {}),
    fairCopy: fairCopy.length > 0 && spansInFairCopy.length >= 2,
    ...(c.topics ? { topic: topics.length > 0 && c.topics.includes(topics[0]) } : {}),
  };
  return {
    id: c.id,
    pass: Object.values(checks).every(Boolean),
    checks,
    error: error ? `${error.code}: ${error.message}` : undefined,
    kinds: cards.map((k) => k.kind),
    verses,
    otherPassagesFound: `${otherFound.length}/${c.otherPassages.length}`,
    spansInCards: `${spansInCards.length}/${c.keySpans.length}`,
    spansInTranscript: `${spansInTranscript.length}/${c.keySpans.length}`,
    sermon,
    transcript: page?.extractedText ?? '',
    sermonMatched: sermonScore ? `${sermonScore.matched.length}/${SERMON_FIELDS.length}` : undefined,
    sermonMisread: sermonScore?.misread ?? [],
    sermonMadeUp: sermonScore?.madeUp ?? [],
    topics,
    spansInFairCopy: `${spansInFairCopy.length}/${c.keySpans.length}`,
    fairCopyChars: journal?.fairCopy?.length ?? 0,
    quotesKept: cards.filter((k) => k.kind === 'quote').length,
    rejected: done.rejected,
    costUsd: done.costUsd,
    seconds,
    firstThoughtSeconds,
    firstCardSeconds,
    streamedBeforeDone: firstCardIndex >= 0 && firstCardIndex < events.findIndex((e) => e.type === 'done'),
    cards,
  };
};

test(
  'lords-day cards eval',
  async () => {
    const apiKey = process.env.GEMINI_API_KEY;
    if (!apiKey) throw new Error('GEMINI_API_KEY is not set (source ~/dev/.secrets.env)');
    const model = cardsModel();
    const only = process.env.EVAL_CASES?.split(',');
    const selected = only ? cases.filter((c) => only.includes(c.id)) : cases;

    // 4 at a time
    const results: Awaited<ReturnType<typeof runCase>>[] = [];
    for (let i = 0; i < selected.length; i += 4) {
      results.push(...(await Promise.all(selected.slice(i, i + 4).map((c) => runCase(c, model, apiKey)))));
    }

    const passed = results.filter((r) => r.pass).length;
    const cost = results.reduce((s, r) => s + r.costUsd, 0);
    const rows = results.map(
      (r) =>
        `${r.pass ? 'PASS' : 'FAIL'}  ${r.id}  cards=${r.kinds.length} passage=${r.checks.passageFound ? 'y' : 'n'} spans=${r.spansInCards}${r.sermonMatched ? ` sermon=${r.sermonMatched}${r.sermonMisread.length ? ` misread=${r.sermonMisread.join(',')}` : ''}${r.sermonMadeUp.length ? ` MADE-UP=${r.sermonMadeUp.join(',')}` : ''}` : ''} topics=${r.topics.join(',') || '-'}${r.checks.topic === false ? ' TOPIC-MISS' : ''} fair=${r.spansInFairCopy}${r.fairCopyChars ? '' : ' NO-FAIR-COPY'} transcript=${r.spansInTranscript} other=${r.otherPassagesFound} quotes=${r.quotesKept} rejected=${r.rejected} $${r.costUsd.toFixed(4)} thought@${r.firstThoughtSeconds?.toFixed(1) ?? '-'}s card@${r.firstCardSeconds?.toFixed(1) ?? '-'}s total ${r.seconds.toFixed(1)}s${r.error ? ` ERROR ${r.error}` : ''}`,
    );
    const summary = {
      model,
      thinkingLevel: cardsThinkingLevel() ?? 'default',
      date: new Date().toISOString(),
      passed,
      total: results.length,
      costUsdTotal: cost,
      costUsdPerPhoto: cost / results.length,
      medianSeconds: [...results.map((r) => r.seconds)].sort((a, b) => a - b)[Math.floor(results.length / 2)],
      medianFirstThoughtSeconds: median(results.map((r) => r.firstThoughtSeconds)),
      medianFirstCardSeconds: median(results.map((r) => r.firstCardSeconds)),
      rejectedTotal: results.reduce((s, r) => s + r.rejected, 0),
    };
    console.log(`\n${rows.join('\n')}\n\nTOTAL ${passed}/${results.length}  model=${model} thinking=${cardsThinkingLevel() ?? 'default'}  cost=$${cost.toFixed(4)} ($${summary.costUsdPerPhoto.toFixed(4)}/photo)  median first thought ${summary.medianFirstThoughtSeconds?.toFixed(1) ?? '-'}s, first card ${summary.medianFirstCardSeconds?.toFixed(1) ?? '-'}s, total ${summary.medianSeconds.toFixed(1)}s\n`);

    mkdirSync(path.join(DIR, 'results'), { recursive: true });
    writeFileSync(path.join(DIR, 'results', `${model}${process.env.GEMINI_CARDS_THINKING ? `-thinking-${process.env.GEMINI_CARDS_THINKING}` : ''}.json`), `${JSON.stringify({ summary, results }, null, 2)}\n`);
    // the run is a report, not a gate; it fails only if nothing came back at all,
    // or if any sermon field was made up (TKL-1061: null when the notes don't say it)
    expect(results.some((r) => r.kinds.length > 0)).toBe(true);
    expect(results.flatMap((r) => r.sermonMadeUp.map((f) => `${r.id}.${f}=${JSON.stringify(r.sermon?.[f])}`))).toEqual([]);
  },
  10 * 60 * 1000,
);

interface GroupingBatch {
  id: string;
  pages: { case: string; takenAt: string | null }[];
  truth: number[][];
}

const groupingEval = JSON.parse(readFileSync(path.join(DIR, 'grouping.json'), 'utf8')) as {
  gapHours: number;
  photos?: Record<string, string>;
  batches: GroupingBatch[];
};

const runGroupingBatch = async (batch: GroupingBatch, model: string, apiKey: string) => {
  // grouping-only photos (a headless continuation page, TKL-1105) first, then the golden photos
  const photoOf = (id: string) => groupingEval.photos?.[id] ?? cases.find((c) => c.id === id)!.photo!;
  const sermons: (SermonDetails | null)[] = batch.pages.map(() => null);
  let costUsd = 0;
  for (let start = 0; start < batch.pages.length; start += MAX_PAGES) {
    const chunk = batch.pages.slice(start, start + MAX_PAGES);
    const response = await handleCardsRequest(
      new Request('http://eval/api/lords-day/cards', {
        method: 'POST',
        headers: { authorization: 'Bearer eval', 'content-type': 'application/json' },
        body: JSON.stringify({
          images: chunk.map((p) => ({ data: readFileSync(path.join(DIR, photoOf(p.case))).toString('base64'), mimeType: 'image/jpeg' })),
        }),
      }),
      {
        geminiApiKey: apiKey,
        model,
        thinkingLevel: cardsThinkingLevel(),
        verifyAccessToken: async () => ({ sub: 'eval' }),
        limiter: createRateLimiter({ limit: 1000, windowMs: 1000 }),
      },
    );
    for (const line of (await response.text()).split('\n').filter(Boolean)) {
      const event = JSON.parse(line);
      if (event.type === 'sermon') sermons[start + event.page] = event.sermon;
      if (event.type === 'done') costUsd += event.costUsd ?? 0;
    }
  }
  const groups = proposeGroups(batch.pages.map((p, i) => ({ takenAt: p.takenAt, sermon: sermons[i] })), groupingEval.gapHours);
  return { id: batch.id, ...scoreGrouping(groups, batch.truth), groups, truth: batch.truth, sermons, costUsd };
};

test.runIf(!process.env.EVAL_CASES || process.env.EVAL_CASES.split(',').includes('grouping'))(
  'lords-day batch grouping eval',
  async () => {
    const apiKey = process.env.GEMINI_API_KEY;
    if (!apiKey) throw new Error('GEMINI_API_KEY is not set (source ~/dev/.secrets.env)');
    const model = cardsModel();
    const results = await Promise.all(groupingEval.batches.map((b) => runGroupingBatch(b, model, apiKey)));
    const cost = results.reduce((s, r) => s + r.costUsd, 0);
    const rows = results.map(
      (r) => `${r.pass ? 'PASS' : 'FAIL'}  grouping ${r.id}  boundaries=${r.correct}/${r.total}  got=${JSON.stringify(r.groups)} want=${JSON.stringify(r.truth)}`,
    );
    console.log(`\n${rows.join('\n')}\n\nGROUPING ${results.filter((r) => r.pass).length}/${results.length}  model=${model}  cost=$${cost.toFixed(4)}\n`);
    mkdirSync(path.join(DIR, 'results'), { recursive: true });
    writeFileSync(path.join(DIR, 'results', `grouping-${model}.json`), `${JSON.stringify({ model, date: new Date().toISOString(), results }, null, 2)}\n`);
    // A report, not a gate: it fails only if no page read came back at all.
    expect(results.some((r) => r.sermons.some(Boolean))).toBe(true);
  },
  10 * 60 * 1000,
);
