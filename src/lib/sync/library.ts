// The /me library view (TKL-1190): the signed-in person's children with their
// catechism and current question, and their kept sermons (notes with at least
// one live card), newest first.
import type { SyncRecord, SyncTable } from './client';
import {
  decodeAssignment,
  decodeChild,
  decodeNote,
  decodeNoteCard,
  decodePacing,
  type SyncAssignment,
  type SyncChild,
  type SyncNote,
  type SyncNoteCard,
  type SyncPacing,
} from './decoders';
import { catechismIdForSlug, catechismTitleFor } from './programs';

export const LIBRARY_TABLES = [
  'children',
  'catechism_pacing',
  'catechism_assignments',
  'lords_day_notes',
  'note_cards',
] as const satisfies readonly SyncTable[];

export type LibraryTable = (typeof LIBRARY_TABLES)[number];
export type LibraryRows = Record<LibraryTable, SyncRecord[]>;

export interface LibraryChild {
  id: string;
  name: string;
  catechismTitle: string;
  currentQuestion: number;
}

export interface LibrarySermon {
  id: string;
  serviceDate: string;
  title: string;
  cardCount: number;
}

export interface Library {
  children: LibraryChild[];
  sermons: LibrarySermon[];
  isEmpty: boolean;
}

export const catechismTitle = catechismTitleFor;

const decodeAll = <T,>(rows: SyncRecord[], decode: (r: SyncRecord) => T | null): T[] =>
  rows.map(decode).filter((x): x is T => x !== null);

export function buildLibrary(rows: LibraryRows): Library {
  const children = decodeAll<SyncChild>(rows.children, decodeChild);
  const pacing = decodeAll<SyncPacing>(rows.catechism_pacing, decodePacing);
  const assignments = decodeAll<SyncAssignment>(rows.catechism_assignments, decodeAssignment);
  const notes = decodeAll<SyncNote>(rows.lords_day_notes, decodeNote);
  const cards = decodeAll<SyncNoteCard>(rows.note_cards, decodeNoteCard);

  const libraryChildren = children
    .sort((a, b) => (a.createdAt ?? '').localeCompare(b.createdAt ?? '') || a.name.localeCompare(b.name))
    .map((child): LibraryChild => {
      const catechismId = catechismIdForSlug(child.activeCatechismId ?? 'WSC').toUpperCase();
      const matches = <T extends { childId: string; catechismId: string }>(r: T) =>
        r.childId === child.id && r.catechismId.toUpperCase() === catechismId;
      const pace = pacing.find(matches);
      const assignment = assignments.find(matches);
      return {
        id: child.id,
        name: child.name,
        catechismTitle: catechismTitleFor(catechismId),
        currentQuestion: pace?.currentQuestion ?? assignment?.startedAtQuestion ?? 1,
      };
    });

  const cardCounts = new Map<string, number>();
  for (const card of cards) cardCounts.set(card.noteId, (cardCounts.get(card.noteId) ?? 0) + 1);

  const sermons = notes
    .filter((n) => (cardCounts.get(n.id) ?? 0) > 0)
    .sort((a, b) => Date.parse(b.serviceDate) - Date.parse(a.serviceDate) || (b.createdAt ?? '').localeCompare(a.createdAt ?? ''))
    .map(
      (n): LibrarySermon => ({
        id: n.id,
        serviceDate: n.serviceDate,
        title: n.sermonTitle?.trim() || 'Untitled sermon',
        cardCount: cardCounts.get(n.id) ?? 0,
      }),
    );

  return {
    children: libraryChildren,
    sermons,
    isEmpty: libraryChildren.length === 0 && sermons.length === 0,
  };
}
