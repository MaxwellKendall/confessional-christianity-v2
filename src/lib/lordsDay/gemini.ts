import { createAnswerScanner } from './cardStream';
import { GENERATION_SCHEMA } from './cards';
import { JOURNAL_INSTRUCTIONS } from './journalSchema';

// The vision call follows remix's photo-import pattern (TKL-861, decision D4):
// Gemini, model behind an env override, JSON enforced at the API, cost per call,
// typed errors, and a golden eval (evals/lords-day-cards) that picks the model.

// gemini-3.8-flash over gemini-3.5-flash-lite (eval 2026-11-21, 12 real note photos,
// evals/lords-day-cards/results): flash passed 12/12 then 11/12 across two runs
// (sermon-07 fell to 1 of 4 key spans once); flash-lite passed 8/12, missing the
// sermon passage's Verse card on 3 photos and the key spans on 1. Realized cost for
// flash: ~$0.017 per photo, thinking included, median ~14-16 s. flash-lite ran ~2 s
// and under $0.006 per photo even priced at flash's rates below, but a third of its
// sermons lose the passage or the points, so the cheaper call is a false economy.
export const GEMINI_CARDS_MODEL_DEFAULT = 'gemini-3.8-flash';
// Standard rates from 2027-01-01 (intro pricing until then is half this): errs high.
// Same model and rates as remix's GEMINI_BOX_* constants.
export const GEMINI_CARDS_INPUT_PER_1M = 1.5;
export const GEMINI_CARDS_OUTPUT_PER_1M = 7.5;

export const cardsModel = (): string => process.env.GEMINI_CARDS_MODEL?.trim() || GEMINI_CARDS_MODEL_DEFAULT;

// Low thinking (TKL-1227, eval 2026-12-03, 15 cases): 14/15 pass as with the model's default
// thinking, first card at a median 12.8 s against 23.0 s, $0.0058 per photo against $0.0178. It
// sends no thought lines, so the app shows its own reading steps. gemini-3.8-flash refuses `minimal`.
export const GEMINI_CARDS_THINKING_DEFAULT = 'low';

/** Gemini `thinkingLevel` for drafting; `GEMINI_CARDS_THINKING=default` leaves it to the model. */
export const cardsThinkingLevel = (): string | undefined => {
  const level = process.env.GEMINI_CARDS_THINKING?.trim() || GEMINI_CARDS_THINKING_DEFAULT;
  return level === 'default' ? undefined : level;
};

export interface GeminiUsage {
  promptTokenCount?: number;
  candidatesTokenCount?: number;
  thoughtsTokenCount?: number;
}

/** Thinking tokens bill as output. */
export const geminiCost = (usage: GeminiUsage | undefined): number => {
  if (!usage) return 0;
  const output = (usage.candidatesTokenCount ?? 0) + (usage.thoughtsTokenCount ?? 0);
  return ((usage.promptTokenCount ?? 0) / 1_000_000) * GEMINI_CARDS_INPUT_PER_1M + (output / 1_000_000) * GEMINI_CARDS_OUTPUT_PER_1M;
};

/** An expected failure, mapped by the route to a status instead of a raw 500. */
export class CardsError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
  ) {
    super(message);
    this.name = 'CardsError';
  }
}

export type PageInput = { kind: 'image'; data: string; mimeType: string } | { kind: 'text'; text: string };

export interface SermonMeta {
  passage?: string;
  title?: string;
}

export interface DraftPageOptions {
  apiKey: string;
  model: string;
  fetchImpl?: typeof fetch;
  /** extra attempts on a dropped connection, 429 or 5xx (the JSON body is safe to resend) */
  retries?: number;
  retryDelayMs?: number;
  timeoutMs?: number;
  /** Gemini `thinkingLevel`; unset leaves the model's default. Thinking bills as output and delays the first thought. */
  thinkingLevel?: string;
  /**
   * Called with each thought summary's headline as the model reads (TKL-1098). Setting it
   * streams the call (`streamGenerateContent`, SSE) with thought summaries on; a callback that
   * throws is ignored, so a closed client stream can't break a draft another request shares.
   */
  onThought?: (text: string) => void;
  /**
   * Called each time another element of the answer's `cards` closes (TKL-1228), with every
   * element so far and the text quotes are checked against: the typed notes, or the answer's
   * `extractedText` once it has closed (the schema writes it first; cards that come before it
   * wait for it). Setting it streams the call. A callback that throws is ignored.
   */
  onCards?: (rawCards: unknown[], sourceText: string) => void;
}

const THOUGHT_MAX_CHARS = 90;

/**
 * The line the app shows for one thought summary: its bold heading (Gemini opens each summary
 * with one), else its first line, capped on a word. Empty when there is nothing to show.
 */
export const summarizeThought = (raw: string): string => {
  const heading = raw.match(/^\s*\*\*(.+?)\*\*/)?.[1];
  const line = (heading ?? raw.trim().split('\n')[0] ?? '').replace(/\*\*/g, '').replace(/\s+/g, ' ').trim();
  if (line.length <= THOUGHT_MAX_CHARS) return line;
  const cut = line.slice(0, THOUGHT_MAX_CHARS - 1);
  const space = cut.lastIndexOf(' ');
  return `${(space > 40 ? cut.slice(0, space) : cut).trimEnd()}…`;
};

interface GeminiChunk {
  candidates?: { content?: { parts?: { text?: string; thought?: boolean }[] }; finishReason?: string }[];
  usageMetadata?: GeminiUsage;
}

export interface DraftPageResult {
  extractedText: string;
  rawCards: unknown[];
  /** the model's `sermon` object, unchecked (validateSermon) */
  rawSermon?: unknown;
  /** the model's `journal` object, unchecked (validateJournal, TKL-1058) */
  rawJournal?: unknown;
  usage?: GeminiUsage;
  costUsd: number;
}

const INSTRUCTIONS = `You turn one Christian's notes on a Sunday sermon into short cards they will revisit through the week.

Return JSON with:
- extractedText: a faithful transcription of the notes. Keep the writer's words and abbreviations; do not fix, expand or add anything. Mark an unreadable word as [?].
- cards: one card for each distinct point, quotable line and passage the notes actually contain, in the order the notes run. Let the notes decide how many: a sparse page may give only two or three, a full page of a well-structured sermon may give a dozen or more. Never pad with filler to reach a number, and never leave out something worth keeping to stay under one. Each card is exactly one of three kinds:
  - key_point: one main point of the sermon as one clear sentence (at most 200 characters), in plain words, faithful to the notes. Never add doctrine the notes do not contain.
  - quote: a memorable line copied character for character from extractedText. Never compose, paraphrase, merge or tidy a quote. If no line is worth quoting, give no quote cards.
  - verse: a Bible passage named in the notes, as a reference only, with the full English book name ("Psalm 86:5", "1 Thessalonians 3", "Matthew 5:43-48"). Never write the words of Scripture, and never add a passage the notes do not name.
Do not name the preacher or anyone else as the speaker of a quote.
- sermon: which sermon the notes are on, only as the notes themselves state it, usually in a heading: title, preacher, passage (the main text, full book name), church, and serviceDate (the date written on the page, as YYYY-MM-DD). Leave out every field the notes do not state. Naming the passage here never replaces its verse card: the sermon's passage still gets its own verse card in cards. Never guess a title from the content, a passage from the topic, or a date from anything but what is written.
${JOURNAL_INSTRUCTIONS}`;

const promptFor = (input: PageInput, meta: SermonMeta) => {
  const context = [
    meta.title ? `Sermon title: ${meta.title}` : '',
    meta.passage ? `Sermon passage: ${meta.passage}` : '',
  ].filter(Boolean);
  const parts = [INSTRUCTIONS, ...context];
  if (input.kind === 'text') {
    parts.push('The notes were typed, not photographed. Set extractedText to an empty string.', `Notes:\n${input.text}`);
  } else {
    parts.push('The notes are handwritten, in the photo above.');
  }
  return parts.join('\n\n');
};

const sleep = (ms: number) => (ms > 0 ? new Promise((r) => setTimeout(r, ms)) : Promise.resolve());

const RETRYABLE_STATUS = new Set([429, 500, 502, 503, 504]);

export const draftPage = async (input: PageInput, meta: SermonMeta, options: DraftPageOptions): Promise<DraftPageResult> => {
  const { apiKey, model, fetchImpl = fetch, retries = 2, retryDelayMs = 500, timeoutMs = 50_000, thinkingLevel, onThought, onCards } = options;
  const parts: Record<string, unknown>[] = [];
  if (input.kind === 'image') parts.push({ inlineData: { mimeType: input.mimeType, data: input.data } });
  parts.push({ text: promptFor(input, meta) });
  const generationConfig: Record<string, unknown> = { responseMimeType: 'application/json', responseJsonSchema: GENERATION_SCHEMA };
  const thinkingConfig = { ...(onThought ? { includeThoughts: true } : {}), ...(thinkingLevel ? { thinkingLevel } : {}) };
  if (Object.keys(thinkingConfig).length) generationConfig.thinkingConfig = thinkingConfig;
  const body = JSON.stringify({ contents: [{ role: 'user', parts }], generationConfig });
  const method = onThought || onCards ? 'streamGenerateContent?alt=sse' : 'generateContent';
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:${method}`;

  let response: Response | undefined;
  for (let attempt = 0; attempt <= retries; attempt += 1) {
    try {
      response = await fetchImpl(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
        body,
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (error) {
      if (attempt === retries) {
        const name = error instanceof Error ? error.name : 'Error';
        throw new CardsError(502, 'provider_unreachable', `Couldn't reach the card generator (${name}). Try again.`);
      }
      await sleep(retryDelayMs * (attempt + 1));
      continue;
    }
    if (response.ok || !RETRYABLE_STATUS.has(response.status) || attempt === retries) break;
    await sleep(retryDelayMs * (attempt + 1));
  }

  if (!response || !response.ok) {
    throw new CardsError(502, 'provider_error', `The card generator returned ${response?.status ?? 'nothing'}. Try again.`);
  }

  const scanner = createAnswerScanner();
  let reportedCards = 0;
  const onChunk = (chunk: GeminiChunk) => {
    reportThoughts(chunk, onThought);
    if (!onCards) return;
    for (const part of chunk.candidates?.[0]?.content?.parts ?? []) if (!part.thought && part.text) scanner.feed(part.text);
    const sourceText = input.kind === 'text' ? input.text : scanner.extractedText;
    if (sourceText === undefined || scanner.cards.length === reportedCards) return;
    reportedCards = scanner.cards.length;
    try {
      onCards([...scanner.cards], sourceText);
    } catch {
      // the listener's stream is gone; the draft carries on
    }
  };
  const chunks = (response.headers.get('content-type') ?? '').includes('text/event-stream')
    ? await readEventStream(response, onChunk)
    : await readJson(response, onChunk);
  // The streamed reply spreads the answer over chunks; the last finish reason and usage count.
  let text = '';
  let finishReason: string | undefined;
  let usage: GeminiUsage | undefined;
  for (const chunk of chunks) {
    const candidate = chunk.candidates?.[0];
    for (const part of candidate?.content?.parts ?? []) if (!part.thought) text += part.text ?? '';
    finishReason = candidate?.finishReason ?? finishReason;
    usage = chunk.usageMetadata ?? usage;
  }
  if (finishReason && ['SAFETY', 'PROHIBITED_CONTENT', 'BLOCKLIST', 'RECITATION'].includes(finishReason)) {
    throw new CardsError(422, 'blocked', 'The card generator declined these notes.');
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    throw new CardsError(502, 'bad_model_output', 'The card generator returned invalid JSON.');
  }
  const { extractedText, cards, sermon, journal } = (parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {}) as Record<
    string,
    unknown
  >;
  if (!Array.isArray(cards)) {
    throw new CardsError(502, 'bad_model_output', 'The card generator returned no card list.');
  }
  return {
    extractedText: input.kind === 'text' ? input.text : typeof extractedText === 'string' ? extractedText : '',
    rawCards: cards,
    rawSermon: sermon,
    rawJournal: journal,
    usage,
    costUsd: geminiCost(usage),
  };
};

const reportThoughts = (chunk: GeminiChunk, onThought: ((text: string) => void) | undefined) => {
  if (!onThought) return;
  for (const part of chunk.candidates?.[0]?.content?.parts ?? []) {
    if (!part.thought || !part.text) continue;
    const line = summarizeThought(part.text);
    if (!line) continue;
    try {
      onThought(line);
    } catch {
      // the listener's stream is gone; the draft carries on
    }
  }
};

const readJson = async (response: Response, onChunk: (chunk: GeminiChunk) => void): Promise<GeminiChunk[]> => {
  let data: GeminiChunk;
  try {
    data = await response.json();
  } catch {
    throw new CardsError(502, 'bad_model_output', 'The card generator returned an unreadable reply.');
  }
  onChunk(data);
  return [data];
};

/** Server-sent events: each `data:` line is one JSON chunk, handled as soon as it arrives. */
const readEventStream = async (response: Response, onChunk: (chunk: GeminiChunk) => void): Promise<GeminiChunk[]> => {
  const chunks: GeminiChunk[] = [];
  const decoder = new TextDecoder();
  let buffer = '';
  const takeLine = (line: string) => {
    const trimmed = line.replace(/\r$/, '');
    if (!trimmed.startsWith('data:')) return;
    const payload = trimmed.slice(5).trim();
    if (!payload || payload === '[DONE]') return;
    let chunk: GeminiChunk;
    try {
      chunk = JSON.parse(payload);
    } catch {
      throw new CardsError(502, 'bad_model_output', 'The card generator returned an unreadable reply.');
    }
    chunks.push(chunk);
    onChunk(chunk);
  };
  const reader = response.body?.getReader();
  if (!reader) throw new CardsError(502, 'bad_model_output', 'The card generator returned an unreadable reply.');
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      let newline = buffer.indexOf('\n');
      while (newline >= 0) {
        takeLine(buffer.slice(0, newline));
        buffer = buffer.slice(newline + 1);
        newline = buffer.indexOf('\n');
      }
    }
  } catch (error) {
    if (error instanceof CardsError) throw error;
    const name = error instanceof Error ? error.name : 'Error';
    throw new CardsError(502, 'provider_unreachable', `Lost the card generator mid-reply (${name}). Try again.`);
  }
  takeLine(buffer + decoder.decode());
  return chunks;
};
