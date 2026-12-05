import { readFileSync } from 'fs';
import path from 'path';

import { describe, expect, test, vi } from 'vitest';

import { GENERATION_SCHEMA } from '@/lib/lordsDay/cards';
import { handleCardsRequest } from '@/lib/lordsDay/handler';
import {
  FAIR_COPY_PAGE_JOINER,
  WCF_CHAPTERS,
  journalSummary,
  mergeJournals,
  validateJournal,
  type PageJournal,
} from '@/lib/lordsDay/journal';
import { createRateLimiter } from '@/lib/lordsDay/rateLimit';
import { createPageReplayCache } from '@/lib/lordsDay/replayCache';

// TKL-1058: the same cards call also tags the notes with Westminster Confession
// chapters (the Topic lens) and sets them in type (the fair copy). Key points and
// cited Scripture come from the cards already drafted, so `done.journal` carries
// all four faces of the journal without a second model call.

const SMYRNA = `Rev 2:8-11 To the Church at Smyrna
The words of the first and the last, who died and came to life.
The hatred of the world is part of our heritage with Christ (Jn 15:18-25).
"Do not fear" is a command, not a suggestion.
Be faithful unto death and I will give you the crown of life.`;

describe('WCF_CHAPTERS', () => {
  test('are the 33 chapter heads of the Westminster Confession, as the library has them', () => {
    const wcf = JSON.parse(readFileSync(path.join(__dirname, '../normalized-data/westminster/wcf.json'), 'utf8')) as {
      content: { title: string; isParent?: boolean; number?: number }[];
    };
    const heads = wcf.content.filter((e) => e.isParent).map((e) => e.title.replace(/^Chapter \d+: /, ''));
    expect(WCF_CHAPTERS).toHaveLength(33);
    expect(WCF_CHAPTERS).toEqual(heads);
    expect(WCF_CHAPTERS[10]).toBe('Of Justification');
  });
});

describe('validateJournal', () => {
  test('nothing usable from the model → no topics and no fair copy', () => {
    const empty: PageJournal = { topics: [], fairCopy: null };
    expect(validateJournal(undefined, SMYRNA)).toEqual(empty);
    expect(validateJournal('Of Justification', SMYRNA)).toEqual(empty);
    expect(validateJournal([], SMYRNA)).toEqual(empty);
    expect(validateJournal({}, SMYRNA)).toEqual(empty);
  });

  test('keeps chapters 1-33 once each, in the order given, at most five', () => {
    expect(validateJournal({ topics: [17, 8, 17, 0, 34, 2.5, '11', 33] }, SMYRNA).topics).toEqual([17, 8, 33]);
    expect(validateJournal({ topics: [1, 2, 3, 4, 5, 6, 7] }, SMYRNA).topics).toEqual([1, 2, 3, 4, 5]);
    expect(validateJournal({ topics: 'nope' }, SMYRNA).topics).toEqual([]);
  });

  test('keeps a fair copy that only rearranges the notes into headings and lines', () => {
    const fairCopy = `# Rev 2:8-11 To the Church at Smyrna

- The words of the first and the last, who died and came to life.
- The hatred of the world is part of our heritage with Christ (Jn 15:18-25).

> "Do not fear" is a command, not a suggestion.`;
    expect(validateJournal({ fairCopy: `  ${fairCopy}\n` }, SMYRNA).fairCopy).toBe(fairCopy);
  });

  test('allows a few spelled-out abbreviations, but drops a fair copy that adds content', () => {
    const notes = 'Xt is First and Last\nHe died and came to life\nThe world hates us as it hated him';
    const spelled = 'Christ is First and Last\nHe died and came to life\nThe world hates us as it hated him';
    expect(validateJournal({ fairCopy: spelled }, notes).fairCopy).toBe(spelled);
    const padded = `${notes}\nThis sermon teaches the perseverance of the saints and the eternal security of every believer in glory`;
    expect(validateJournal({ fairCopy: padded }, notes).fairCopy).toBeNull();
  });

  test('drops an empty or oversized fair copy', () => {
    expect(validateJournal({ fairCopy: '   ' }, SMYRNA).fairCopy).toBeNull();
    expect(validateJournal({ fairCopy: 'Christ '.repeat(5000) }, 'Christ').fairCopy).toBeNull();
  });
});

describe('mergeJournals and journalSummary', () => {
  test('topics merge in page order without repeats; fair copies join with the notes page joiner', () => {
    const merged = mergeJournals([
      { topics: [17, 8], fairCopy: 'page one' },
      { topics: [8, 11], fairCopy: null },
      { topics: [], fairCopy: 'page three' },
    ]);
    expect(merged).toEqual({ topics: [17, 8, 11], fairCopy: `page one${FAIR_COPY_PAGE_JOINER}page three` });
    expect(FAIR_COPY_PAGE_JOINER).toBe('\n\f\n');
    expect(mergeJournals([])).toEqual({ topics: [], fairCopy: null });
  });

  test('key points and cited Scripture come from the drafted cards, in card order, without repeats', () => {
    const summary = journalSummary(
      [
        { id: 'p0-0', kind: 'verse', page: 0, order: 0, reference: 'Revelation 2:8-11', osis: 'Rev.2.8-Rev.2.11' },
        { id: 'p0-1', kind: 'key_point', page: 0, order: 1, text: 'Christ is First and Last.' },
        { id: 'p0-2', kind: 'quote', page: 0, order: 2, text: 'Do not fear' },
        { id: 'p0-3', kind: 'verse', page: 0, order: 3, reference: 'John 15:18-25', osis: 'John.15.18-John.15.25' },
        { id: 'p1-0', kind: 'verse', page: 1, order: 0, reference: 'Revelation 2:8-11', osis: 'Rev.2.8-Rev.2.11' },
        { id: 'p1-1', kind: 'key_point', page: 1, order: 1, text: 'Be faithful unto death.' },
      ],
      { topics: [17, 8], fairCopy: 'notes' },
    );
    expect(summary).toEqual({
      topics: [
        { chapter: 17, title: 'Of the Perseverance of the Saints' },
        { chapter: 8, title: 'Of Christ the Mediator' },
      ],
      keyPoints: ['Christ is First and Last.', 'Be faithful unto death.'],
      references: [
        { reference: 'Revelation 2:8-11', osis: 'Rev.2.8-Rev.2.11' },
        { reference: 'John 15:18-25', osis: 'John.15.18-John.15.25' },
      ],
      fairCopy: 'notes',
    });
  });
});

describe('the cards call', () => {
  test('asks for topics and a fair copy in the same schema, after the cards', () => {
    const props = GENERATION_SCHEMA.properties as Record<string, { properties?: Record<string, unknown> }>;
    expect(Object.keys(props)).toEqual(['extractedText', 'cards', 'sermon', 'journal']);
    expect(Object.keys(props.journal.properties ?? {})).toEqual(['topics', 'fairCopy']);
  });

  const geminiReply = (answer: unknown) =>
    new Response(
      JSON.stringify({
        candidates: [{ content: { parts: [{ text: JSON.stringify(answer) }] }, finishReason: 'STOP' }],
        usageMetadata: { promptTokenCount: 1000, candidatesTokenCount: 500 },
      }),
      { status: 200, headers: { 'content-type': 'application/json' } },
    );

  const run = async (fetchImpl: typeof fetch, replayCache = createPageReplayCache({})) => {
    const response = await handleCardsRequest(
      new Request('http://test/api/lords-day/cards', {
        method: 'POST',
        headers: { authorization: 'Bearer t', 'content-type': 'application/json' },
        body: JSON.stringify({ extractedText: SMYRNA }),
      }),
      {
        geminiApiKey: 'k',
        model: 'm',
        verifyAccessToken: async () => ({ sub: 'u' }),
        limiter: createRateLimiter({ limit: 100, windowMs: 1000 }),
        replayCache,
        fetchImpl,
        retryDelayMs: 0,
      },
    );
    return (await response.text())
      .split('\n')
      .filter(Boolean)
      .map((line) => JSON.parse(line));
  };

  test('one model call returns the journal: a `journal` event for the page and `done.journal`', async () => {
    const fetchImpl = vi.fn(async () =>
      geminiReply({
        extractedText: '',
        cards: [
          { kind: 'verse', reference: 'Revelation 2:8-11' },
          { kind: 'key_point', text: 'Christ is First and Last.' },
        ],
        journal: { topics: [17, 99, 8], fairCopy: '# To the Church at Smyrna\n- "Do not fear" is a command, not a suggestion.' },
      }),
    );
    const events = await run(fetchImpl as unknown as typeof fetch);
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    const pageJournal = events.find((e) => e.type === 'journal');
    expect(pageJournal).toEqual({
      type: 'journal',
      page: 0,
      journal: { topics: [17, 8], fairCopy: '# To the Church at Smyrna\n- "Do not fear" is a command, not a suggestion.' },
    });
    const done = events.find((e) => e.type === 'done');
    expect(done.journal.topics.map((t: { chapter: number }) => t.chapter)).toEqual([17, 8]);
    expect(done.journal.keyPoints).toEqual(['Christ is First and Last.']);
    expect(done.journal.references).toEqual([{ reference: 'Revelation 2:8-11', osis: 'Rev.2.8-Rev.2.11' }]);
    expect(done.journal.fairCopy).toContain('To the Church at Smyrna');
  });

  test('a model that leaves the journal out still drafts; the journal is empty, never invented', async () => {
    const events = await run((async () => geminiReply({ extractedText: '', cards: [{ kind: 'key_point', text: 'A point.' }] })) as unknown as typeof fetch);
    expect(events.some((e) => e.type === 'journal')).toBe(false);
    const done = events.find((e) => e.type === 'done');
    expect(done.cards).toHaveLength(1);
    expect(done.journal).toEqual({ topics: [], keyPoints: ['A point.'], references: [], fairCopy: null });
  });

  test('a replayed page brings its journal back without calling the model again', async () => {
    const cache = createPageReplayCache({});
    const fetchImpl = vi.fn(async () =>
      geminiReply({ extractedText: '', cards: [{ kind: 'key_point', text: 'A point.' }], journal: { topics: [11] } }),
    );
    await run(fetchImpl as unknown as typeof fetch, cache);
    const again = await run(fetchImpl as unknown as typeof fetch, cache);
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    expect(again.find((e) => e.type === 'done').journal.topics).toEqual([{ chapter: 11, title: 'Of Justification' }]);
  });
});
