import { normalizeForMatch, type DraftCard } from './cards';
import { WCF_CHAPTERS } from './journalSchema';

export { JOURNAL_INSTRUCTIONS, JOURNAL_SCHEMA, WCF_CHAPTERS } from './journalSchema';

// The sermon journal's data (TKL-1058), drafted in the same cards call as the cards:
// - topics: Westminster Confession chapters the sermon teaches (the journal's Topic lens),
// - fairCopy: the notes set in type, with light structure (the fair copy face).
// Key points and cited Scripture are the page's key_point and verse cards, so they cost
// nothing extra. Like `sermon`, everything here is checked against the notes before it
// leaves the server.

export const MAX_TOPICS = 5;
export const MAX_FAIR_COPY_CHARS = 20_000;
/** Share of a fair copy's words that must be in the notes: room to spell out "Xt", none to add a paragraph. */
export const FAIR_COPY_MIN_SOURCE_SHARE = 0.9;
/** Same as the app's `SermonNotes.pageJoiner`: a form-feed line between pages. */
export const FAIR_COPY_PAGE_JOINER = '\n\f\n';

export interface PageJournal {
  /** WCF chapter numbers, 1-33, most central first */
  topics: number[];
  /** the notes set in type: `# ` headings, `- ` points, `> ` quoted lines; null when there is none to trust */
  fairCopy: string | null;
}

export interface JournalSummary {
  topics: { chapter: number; title: string }[];
  keyPoints: string[];
  references: { reference: string; osis: string }[];
  fairCopy: string | null;
}

const words = (value: string) => normalizeForMatch(value).split(' ').filter(Boolean);

/** The model's `journal` object, checked: real chapters only, and a fair copy made of the notes' own words. */
export const validateJournal = (raw: unknown, sourceText: string): PageJournal => {
  const journal: PageJournal = { topics: [], fairCopy: null };
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return journal;
  const { topics, fairCopy } = raw as Record<string, unknown>;

  if (Array.isArray(topics)) {
    for (const topic of topics) {
      if (journal.topics.length >= MAX_TOPICS) break;
      if (typeof topic !== 'number' || !Number.isInteger(topic) || topic < 1 || topic > WCF_CHAPTERS.length) continue;
      if (!journal.topics.includes(topic)) journal.topics.push(topic);
    }
  }

  if (typeof fairCopy === 'string') {
    const trimmed = fairCopy.trim();
    const copyWords = words(trimmed);
    if (trimmed && trimmed.length <= MAX_FAIR_COPY_CHARS && copyWords.length > 0) {
      const source = new Set(words(sourceText));
      const found = copyWords.filter((w) => source.has(w)).length;
      if (found / copyWords.length >= FAIR_COPY_MIN_SOURCE_SHARE) journal.fairCopy = trimmed;
    }
  }
  return journal;
};

export const hasJournal = (journal: PageJournal) => journal.topics.length > 0 || journal.fairCopy !== null;

/** One journal for the whole request: topics in page order without repeats, fair copies joined page by page. */
export const mergeJournals = (pages: PageJournal[]): PageJournal => {
  const topics: number[] = [];
  for (const page of pages) for (const topic of page.topics) if (!topics.includes(topic)) topics.push(topic);
  const copies = pages.map((p) => p.fairCopy).filter((c): c is string => c !== null);
  return { topics, fairCopy: copies.length ? copies.join(FAIR_COPY_PAGE_JOINER) : null };
};

/** `done.journal`: the merged journal plus the key points and Scripture the cards already carry. */
export const journalSummary = (cards: DraftCard[], journal: PageJournal): JournalSummary => {
  const keyPoints = cards.filter((c) => c.kind === 'key_point' && c.text).map((c) => c.text!);
  const references: JournalSummary['references'] = [];
  for (const card of cards) {
    if (card.kind !== 'verse' || !card.osis || !card.reference) continue;
    if (!references.some((r) => r.osis === card.osis)) references.push({ reference: card.reference, osis: card.osis });
  }
  return {
    topics: journal.topics.map((chapter) => ({ chapter, title: WCF_CHAPTERS[chapter - 1] })),
    keyPoints,
    references,
    fairCopy: journal.fairCopy,
  };
};
