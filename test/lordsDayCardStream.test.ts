import { describe, expect, test, vi } from 'vitest';

import { createAnswerScanner } from '@/lib/lordsDay/cardStream';
import { draftPage } from '@/lib/lordsDay/gemini';
import { handleCardsRequest, type CardsDeps } from '@/lib/lordsDay/handler';
import { createRateLimiter } from '@/lib/lordsDay/rateLimit';
import { createPageReplayCache } from '@/lib/lordsDay/replayCache';

// TKL-1228: cards go to the app as the model closes each one, not after the whole page.

const answerObject = {
  extractedText: 'Peacemakers. "God is ready to forgive {all} who ask." Ps 86:5 \\ [?]',
  cards: [
    { kind: 'key_point', text: 'We are called to bring peace, even "when" it costs us.' },
    { kind: 'quote', text: 'God is ready to forgive {all} who ask.' },
    { kind: 'reflection_question', text: 'Rejected kind, still an element.' },
    { kind: 'verse', reference: 'Psalm 86:5' },
    { kind: 'quote', text: 'A line nobody wrote down.' },
    { kind: 'key_point', text: 'Peace is a fruit, not a technique.' },
  ],
  sermon: { title: 'Peacemakers', passage: 'Psalm 86:5' },
};
const answer = JSON.stringify(answerObject, null, 1);
const cardEnds = [...answer.matchAll(/\n  \}/g)].map((m) => m.index! + m[0].length);

describe('createAnswerScanner', () => {
  test('at every split point it finds the transcription and each card as it closes, and nothing else', () => {
    for (let cut = 0; cut <= answer.length; cut += 1) {
      const scanner = createAnswerScanner();
      scanner.feed(answer.slice(0, cut));
      const early = scanner.cards.length;
      scanner.feed(answer.slice(cut));
      expect(scanner.extractedText).toBe(answerObject.extractedText);
      expect(scanner.cards).toEqual(answerObject.cards);
      // a card is only reported once its closing brace has arrived (cards close at two spaces' indent)
      const closedBeforeCut = cardEnds.filter((end) => end <= cut).length;
      expect(early).toBe(closedBeforeCut);
    }
  });

  test('fed one character at a time it reports each card exactly once, in order', () => {
    const scanner = createAnswerScanner();
    const seen: number[] = [];
    for (const ch of answer) {
      scanner.feed(ch);
      if (seen.at(-1) !== scanner.cards.length) seen.push(scanner.cards.length);
    }
    expect(seen).toEqual([0, 1, 2, 3, 4, 5, 6]);
  });

  test('cards written before the transcription are found, but the transcription is unknown until it closes', () => {
    const scanner = createAnswerScanner();
    const reordered = JSON.stringify({ cards: answerObject.cards.slice(0, 2), extractedText: 'later' });
    scanner.feed(reordered.slice(0, reordered.indexOf('extractedText')));
    expect(scanner.cards).toHaveLength(2);
    expect(scanner.extractedText).toBeUndefined();
    scanner.feed(reordered.slice(reordered.indexOf('extractedText')));
    expect(scanner.extractedText).toBe('later');
  });

  test('nested objects named cards and strings that look like JSON are not cards', () => {
    const scanner = createAnswerScanner();
    scanner.feed(JSON.stringify({ extractedText: '"cards": [{"kind":"quote"}]', sermon: { cards: [{ kind: 'verse' }] }, cards: [] }));
    expect(scanner.cards).toEqual([]);
  });

  test('garbage never throws', () => {
    const scanner = createAnswerScanner();
    expect(() => scanner.feed('}}]] "cards": [ {"kind": ] } {{{')).not.toThrow();
  });
});

// Gemini's SSE reply with the answer spread over `pieces` text chunks.
const sseText = (text: string, pieces: number) => {
  const size = Math.ceil(text.length / pieces);
  const chunks: unknown[] = [];
  for (let i = 0; i < text.length; i += size) chunks.push({ candidates: [{ content: { parts: [{ text: text.slice(i, i + size) }] } }] });
  chunks.push({ candidates: [{ content: { parts: [] }, finishReason: 'STOP' }], usageMetadata: { promptTokenCount: 1000, candidatesTokenCount: 300 } });
  return chunks.map((c) => `data: ${JSON.stringify(c)}\r\n\r\n`).join('');
};

/** Body delivered in two network reads, split at byte `cut`, with a pause between so events can be observed. */
const sseResponse = (full: string, cut: number, between?: () => Promise<void>) => {
  const bytes = new TextEncoder().encode(full);
  const body = new ReadableStream<Uint8Array>({
    async start(controller) {
      controller.enqueue(bytes.slice(0, cut));
      if (between) await between();
      controller.enqueue(bytes.slice(cut));
      controller.close();
    },
  });
  return new Response(body, { status: 200, headers: { 'content-type': 'text/event-stream' } });
};

const image = { kind: 'image' as const, data: 'aGVsbG8=', mimeType: 'image/jpeg' };

describe('draftPage onCards', () => {
  test('streams the call and reports every card so far, with the closed transcription, before it returns', async () => {
    const full = sseText(answer, 9);
    const fetchImpl = vi.fn(async () => sseResponse(full, full.length));
    const calls: { cards: unknown[]; source: string }[] = [];
    const result = await draftPage(image, {}, {
      apiKey: 'k',
      model: 'm',
      fetchImpl: fetchImpl as unknown as typeof fetch,
      onCards: (cards, source) => calls.push({ cards: [...cards], source }),
    });
    const [url, init] = fetchImpl.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toContain(':streamGenerateContent?alt=sse');
    // thoughts stay off unless asked for
    expect(JSON.parse(init.body as string).generationConfig.thinkingConfig).toBeUndefined();
    expect(calls.at(-1)).toEqual({ cards: answerObject.cards, source: answerObject.extractedText });
    expect(calls.map((c) => c.cards.length)).toEqual([...new Set(calls.map((c) => c.cards.length))]);
    expect(result.rawCards).toEqual(answerObject.cards);
  });

  test('typed notes stream against the typed text, and a throwing listener never breaks the draft', async () => {
    const typed = JSON.stringify({ extractedText: '', cards: [{ kind: 'key_point', text: 'One.' }] });
    const full = sseText(typed, 3);
    const sources: string[] = [];
    const result = await draftPage({ kind: 'text', text: 'my typed notes' }, {}, {
      apiKey: 'k',
      model: 'm',
      fetchImpl: (async () => sseResponse(full, 10)) as unknown as typeof fetch,
      onCards: (_cards, source) => {
        sources.push(source);
        throw new Error('stream closed');
      },
    });
    expect(sources).toEqual(['my typed notes']);
    expect(result.rawCards).toHaveLength(1);
  });

  test('cards written before the transcription wait for it', async () => {
    const reordered = JSON.stringify({ cards: answerObject.cards.slice(0, 2), extractedText: 'x' });
    const lengths: number[] = [];
    await draftPage(image, {}, {
      apiKey: 'k',
      model: 'm',
      fetchImpl: (async () => sseResponse(sseText(reordered, 8), 5)) as unknown as typeof fetch,
      onCards: (cards) => lengths.push(cards.length),
    });
    expect(lengths).toEqual([2]);
  });
});

// The route with a streaming fake Gemini (cards.ts validation, replay cache, NDJSON out).
const signedDeps = (fetchImpl: typeof fetch, overrides: Partial<CardsDeps> = {}): CardsDeps => ({
  geminiApiKey: 'k',
  model: 'gemini-3.8-flash',
  verifyAccessToken: async () => ({ sub: 'user-1' }),
  limiter: createRateLimiter({ limit: 1000, windowMs: 60_000 }),
  replayCache: createPageReplayCache(),
  fetchImpl,
  retryDelayMs: 0,
  ...overrides,
});

const cardsRequest = (body: unknown) =>
  new Request('http://localhost/api/lords-day/cards', {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: 'Bearer t' },
    body: JSON.stringify(body),
  });

const onePhoto = { images: [{ data: 'cGFnZTE=', mimeType: 'image/jpeg' }], preacher: 'Rev. Smith' };

const readEvents = async (response: Response) =>
  (await response.text())
    .split('\n')
    .filter(Boolean)
    .map((line) => JSON.parse(line));

describe('the route sends each card as it closes (TKL-1228)', () => {
  test('at every split point of the reply: the same cards, each sent once and before done, identical to done.cards', async () => {
    const full = sseText(answer, 12);
    const bytes = new TextEncoder().encode(full).length;
    let reference: unknown[] | undefined;
    for (let cut = 0; cut <= bytes; cut += 1) {
      const response = await handleCardsRequest(
        cardsRequest(onePhoto),
        signedDeps((async () => sseResponse(full, cut)) as unknown as typeof fetch, { replayCache: undefined }),
      );
      const events = await readEvents(response);
      const done = events.at(-1);
      expect(done.type).toBe('done');
      const cards = events.filter((e) => e.type === 'card').map((e) => e.card);
      // sourceKeys carry a fresh generation id per draft; compare everything else
      const comparable = cards.map(({ sourceKey, ...rest }: { sourceKey: string }) => ({ ...rest, order: Number(sourceKey.split(':')[1]) }));
      reference ??= comparable;
      expect(comparable).toEqual(reference);
      expect(cards).toEqual(done.cards);
      const page = events.find((e) => e.type === 'page');
      expect(page.cardCount).toBe(cards.length);
      expect(new Set(cards.map((c: { sourceKey: string }) => c.sourceKey.split(':')[0]))).toEqual(new Set([page.generationId]));
    }
    // the validated cards: rejected kind, made-up quote dropped; the quote checked against the streamed transcription
    expect(reference).toEqual([
      { id: 'p0-0', page: 0, kind: 'key_point', order: 0, text: answerObject.cards[0].text },
      { id: 'p0-1', page: 0, kind: 'quote', order: 1, text: answerObject.cards[1].text, attribution: 'Rev. Smith' },
      { id: 'p0-2', page: 0, kind: 'verse', order: 2, reference: 'Psalms 86:5', osis: 'Ps.86.5' },
      { id: 'p0-3', page: 0, kind: 'key_point', order: 3, text: answerObject.cards[5].text },
    ]);
  });

  test('a card goes out while the model is still writing the page', async () => {
    const firstEvent = sseText(answer.slice(0, cardEnds[1]), 1).split('\r\n\r\n')[0] + '\r\n\r\n';
    const full = firstEvent + sseText(answer.slice(cardEnds[1]), 3);
    const cut = new TextEncoder().encode(firstEvent).length;
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    const response = await handleCardsRequest(
      cardsRequest(onePhoto),
      signedDeps((async () => sseResponse(full, cut, () => gate)) as unknown as typeof fetch),
    );
    const reader = response.body!.getReader();
    const decoder = new TextDecoder();
    let text = '';
    while (!text.includes('"type":"card"')) text += decoder.decode((await reader.read()).value, { stream: true });
    expect(text).not.toContain('"type":"page"');
    expect(text).not.toContain('"type":"done"');
    release();
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      text += decoder.decode(value, { stream: true });
    }
    const events = text.split('\n').filter(Boolean).map((l) => JSON.parse(l));
    expect(events.filter((e) => e.type === 'card')).toHaveLength(4);
  });

  test('a retry replays the cached page with the same cards the stream sent', async () => {
    const full = sseText(answer, 6);
    const fetchImpl = vi.fn(async () => sseResponse(full, 40));
    const d = signedDeps(fetchImpl as unknown as typeof fetch);
    const first = await readEvents(await handleCardsRequest(cardsRequest(onePhoto), d));
    const genId = first.find((e) => e.type === 'page').generationId;
    const replay = await readEvents(
      await handleCardsRequest(cardsRequest({ ...onePhoto, replayOnlyPages: [0], expectedGenerationIds: { 0: genId } }), d),
    );
    expect(fetchImpl).toHaveBeenCalledTimes(1);
    expect(replay.filter((e) => e.type === 'card')).toEqual(first.filter((e) => e.type === 'card'));
  });

  test('a reply that breaks after some cards streamed fails the page, and nothing is cached for it', async () => {
    const broken = answer.slice(0, answer.indexOf('"verse"')) + '}{ nonsense';
    const fetchImpl = vi.fn(async () => sseResponse(sseText(broken, 5), 30));
    const d = signedDeps(fetchImpl as unknown as typeof fetch);
    const events = await readEvents(await handleCardsRequest(cardsRequest(onePhoto), d));
    expect(events.filter((e) => e.type === 'card')).toHaveLength(2);
    expect(events.find((e) => e.type === 'error')).toMatchObject({ page: 0, code: 'bad_model_output' });
    expect(events.at(-1)).toMatchObject({ type: 'done', failedPages: [0], cards: [] });
  });
});
