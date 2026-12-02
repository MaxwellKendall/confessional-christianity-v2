// Decoders for the app's sync rows, following the field mapping in
// infra/SYNC.md ("DomainKit / iOS field mapping"). Each returns null for a
// tombstoned row (`deleted_at` set) or a payload that isn't the expected shape.
import type { SyncRecord } from './client';
import { catechismIdForSlug } from './programs';

export const live = (rows: SyncRecord[]): SyncRecord[] => rows.filter((r) => !r.deleted_at);

type Json = Record<string, unknown>;

const payloadOf = (row: SyncRecord): Json | null => {
  if (row.deleted_at || !row.payload) return null;
  try {
    const parsed = JSON.parse(row.payload);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? (parsed as Json) : null;
  } catch {
    return null;
  }
};

const str = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const lower = (v: string | null) => (v ? v.toLowerCase() : null);

export interface SyncChild {
  id: string;
  name: string;
  age: number | null;
  createdAt: string | null;
  activeCatechismId: string | null;
  updatedAt: string;
}

export function decodeChild(row: SyncRecord): SyncChild | null {
  const p = payloadOf(row);
  const name = p && str(p.name);
  if (!p || !name) return null;
  return {
    id: row.id.toLowerCase(),
    name,
    age: num(p.age),
    createdAt: str(p.created_at),
    activeCatechismId: str(p.active_catechism_id),
    updatedAt: row.updated_at,
  };
}

export interface SyncAssignment {
  id: string;
  childId: string;
  catechismSlug: string;
  catechismId: string;
  startedAt: string | null;
  startedAtQuestion: number | null;
}

export function decodeAssignment(row: SyncRecord): SyncAssignment | null {
  const p = payloadOf(row);
  const slug = p && str(p.catechism_slug);
  const childId = lower(row.child_id);
  if (!p || !slug || !childId) return null;
  return {
    id: row.id.toLowerCase(),
    childId,
    catechismSlug: slug,
    catechismId: catechismIdForSlug(slug),
    startedAt: str(p.started_at),
    startedAtQuestion: num(p.started_at_question),
  };
}

export interface SyncPacing {
  id: string;
  childId: string;
  catechismSlug: string;
  catechismId: string;
  currentQuestion: number;
  updatedAt: string;
}

export function decodePacing(row: SyncRecord): SyncPacing | null {
  const p = payloadOf(row);
  const slug = p && str(p.catechism_slug);
  const current = p && num(p.current_question);
  const childId = lower(row.child_id);
  if (!p || !slug || current === null || !childId) return null;
  return {
    id: row.id.toLowerCase(),
    childId,
    catechismSlug: slug,
    catechismId: catechismIdForSlug(slug),
    currentQuestion: current,
    updatedAt: row.updated_at,
  };
}

export interface SyncNote {
  id: string;
  serviceDate: string;
  passageRef: string | null;
  sermonTitle: string | null;
  preacher: string | null;
  church: string | null;
  createdAt: string | null;
}

export function decodeNote(row: SyncRecord): SyncNote | null {
  const p = payloadOf(row);
  const serviceDate = p && str(p.service_date);
  if (!p || !serviceDate) return null;
  return {
    id: row.id.toLowerCase(),
    serviceDate,
    passageRef: str(p.passage_ref),
    sermonTitle: str(p.sermon_title),
    preacher: str(p.preacher),
    church: str(p.church),
    createdAt: str(p.created_at),
  };
}

export type CardKind = 'key_point' | 'quote' | 'verse';
const CARD_KINDS: readonly string[] = ['key_point', 'quote', 'verse'];

export interface SyncNoteCard {
  id: string;
  noteId: string;
  kind: CardKind;
  body: string;
  verseRef: string | null;
  attribution: string | null;
  palette: string | null;
  position: number;
  editedByUser: boolean;
}

export function decodeNoteCard(row: SyncRecord): SyncNoteCard | null {
  const p = payloadOf(row);
  const kind = p && str(p.kind);
  const position = p && num(p.position);
  const noteId = lower(row.note_id);
  if (!p || !kind || !CARD_KINDS.includes(kind) || position === null || !noteId) return null;
  return {
    id: row.id.toLowerCase(),
    noteId,
    kind: kind as CardKind,
    body: kind === 'verse' ? '' : (str(p.body) ?? ''),
    verseRef: str(p.verse_ref),
    attribution: str(p.attribution),
    palette: str(p.palette),
    position,
    editedByUser: p.edited_by_user === true,
  };
}
