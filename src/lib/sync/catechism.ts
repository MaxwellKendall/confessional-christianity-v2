// The catechism on the web (TKL-1192): a signed-in person's children and their
// catechism tracks, built from the synced rows, and the edits the web makes,
// each as the ordered sync changes the app would send for the same action
// (DomainKit Progress.swift: addChild + startTrack, advanceQuestion,
// jumpToQuestion, renameChild, switchCatechism; removal is the TKL-1116
// profile tombstone). Every function here is pure: `now` and ids come in.
import type { SyncRecord, SyncTable } from './client';
import type { SyncChange } from './push';
import { catechismIdForSlug, catechismSlugFor, findProgram, type SyncProgram } from './programs';
import { assignmentRowId, milestoneRowId, pacingRowId } from './uuid';

export const CATECHISM_TABLES = [
  'children',
  'catechism_assignments',
  'catechism_pacing',
  'catechism_milestones',
] as const satisfies readonly SyncTable[];

export type CatechismTable = (typeof CATECHISM_TABLES)[number];
export type CatechismRows = Record<CatechismTable, SyncRecord[]>;

type Json = Record<string, unknown>;

/** A synced row as the web last saw it, live or tombstoned. */
export interface RowRef {
  rowId: string;
  updatedAt: string;
  deleted: boolean;
  payload: Json;
}

export interface ChildTrack {
  catechismId: string;
  assignment: RowRef | null;
  pacing: RowRef | null;
  /** Keyed by question number. */
  milestones: Map<number, RowRef>;
  currentQuestion: number;
  startedAtQuestion: number;
  updatedAt: string;
}

export interface CatechismChild {
  id: string;
  name: string;
  age: number | null;
  createdAt: string | null;
  updatedAt: string;
  payload: Json;
  /** The catechism the child is on now (DomainKit content id, e.g. "WSC"). */
  catechismId: string;
  program: SyncProgram | undefined;
  title: string;
  total: number;
  /** 1-indexed; total + 1 once the catechism is finished. */
  currentQuestion: number;
  finished: boolean;
  tracks: Map<string, ChildTrack>;
  /** The server says this person owns the child: only then is Remove offered (a co-guardian's is refused). */
  canRemove: boolean;
}

export interface CatechismModel {
  children: CatechismChild[];
  /** Tombstoned progress row id → its updated_at. */
  tombstones: Map<string, string>;
}

export interface EditContext {
  now: Date;
  /** A new lowercase UUID (crypto.randomUUID in the browser). */
  newId: () => string;
}

const parse = (row: SyncRecord): Json | null => {
  if (!row.payload) return null;
  try {
    const parsed = JSON.parse(row.payload);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? (parsed as Json) : null;
  } catch {
    return null;
  }
};

const str = (v: unknown): string | null => (typeof v === 'string' ? v : null);
const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);
const later = (a: string, b: string) => (Date.parse(a) >= Date.parse(b) ? a : b);

const ref = (row: SyncRecord, payload: Json | null): RowRef => ({
  rowId: row.id.toLowerCase(),
  updatedAt: row.updated_at,
  deleted: !!row.deleted_at,
  payload: payload ?? {},
});

/** Prefers a live row over a tombstone, then the newer one. */
const better = (a: RowRef | null | undefined, b: RowRef): RowRef => {
  if (!a) return b;
  if (a.deleted !== b.deleted) return a.deleted ? b : a;
  return Date.parse(b.updatedAt) > Date.parse(a.updatedAt) ? b : a;
};

const totalFor = (catechismId: string, fallback: number) => findProgram(catechismId)?.total ?? fallback;

export function buildCatechismModel(rows: CatechismRows): CatechismModel {
  const tracksByChild = new Map<string, Map<string, ChildTrack>>();
  const trackFor = (childId: string, catechismId: string): ChildTrack => {
    let tracks = tracksByChild.get(childId);
    if (!tracks) tracksByChild.set(childId, (tracks = new Map()));
    let track = tracks.get(catechismId);
    if (!track) {
      track = {
        catechismId,
        assignment: null,
        pacing: null,
        milestones: new Map(),
        currentQuestion: 1,
        startedAtQuestion: 1,
        updatedAt: '1970-01-01T00:00:00.000Z',
      };
      tracks.set(catechismId, track);
    }
    return track;
  };
  const progress = (row: SyncRecord) => {
    const payload = parse(row);
    const slug = payload && str(payload.catechism_slug);
    const childId = row.child_id?.toLowerCase();
    if (!childId || !slug || row.deleted_at) return null;
    return { payload, track: trackFor(childId, catechismIdForSlug(slug)) };
  };

  for (const row of rows.catechism_assignments) {
    const p = progress(row);
    if (p) p.track.assignment = better(p.track.assignment, ref(row, p.payload));
  }
  for (const row of rows.catechism_pacing) {
    const p = progress(row);
    if (p) p.track.pacing = better(p.track.pacing, ref(row, p.payload));
  }
  for (const row of rows.catechism_milestones) {
    const p = progress(row);
    const question = p?.payload && num(p.payload.question);
    if (p && question !== null && question !== undefined) {
      p.track.milestones.set(question, better(p.track.milestones.get(question), ref(row, p.payload)));
    }
  }
  // Tombstones carry no payload, so they can't name their catechism. Keep
  // their stamps by id: a new write to the same deterministic id lands after.
  const tombstones = new Map<string, string>();
  for (const table of ['catechism_assignments', 'catechism_pacing', 'catechism_milestones'] as const) {
    for (const row of rows[table]) if (row.deleted_at) tombstones.set(row.id.toLowerCase(), row.updated_at);
  }

  for (const tracks of tracksByChild.values()) {
    for (const track of tracks.values()) {
      const assignment = track.assignment && !track.assignment.deleted ? track.assignment : null;
      const pacing = track.pacing && !track.pacing.deleted ? track.pacing : null;
      track.startedAtQuestion = num(assignment?.payload.started_at_question) ?? 1;
      track.currentQuestion = num(pacing?.payload.current_question) ?? track.startedAtQuestion;
      track.updatedAt = [assignment?.updatedAt, pacing?.updatedAt]
        .filter((x): x is string => !!x)
        .reduce(later, track.updatedAt);
    }
  }

  const children: CatechismChild[] = [];
  for (const row of rows.children) {
    if (row.deleted_at) continue;
    const payload = parse(row);
    const name = payload && str(payload.name);
    if (!payload || !name) continue;
    const id = row.id.toLowerCase();
    const tracks = tracksByChild.get(id) ?? new Map<string, ChildTrack>();
    const active = str(payload.active_catechism_id);
    const newestTrack = [...tracks.values()].sort((a, b) => Date.parse(b.updatedAt) - Date.parse(a.updatedAt))[0];
    const catechismId = (active ? catechismIdForSlug(active) : newestTrack?.catechismId) ?? 'WSC';
    const track = tracks.get(catechismId);
    const program = findProgram(catechismId);
    const total = totalFor(catechismId, track?.currentQuestion ?? 1);
    const currentQuestion = Math.max(1, Math.min(total + 1, track?.currentQuestion ?? 1));
    children.push({
      id,
      name,
      age: num(payload.age),
      createdAt: str(payload.created_at),
      updatedAt: row.updated_at,
      payload,
      catechismId,
      program,
      title: program?.title ?? catechismId,
      total,
      currentQuestion,
      finished: currentQuestion > total,
      tracks,
      canRemove: row.owned === true,
    });
  }
  children.sort(
    (a, b) => (a.createdAt ?? '').localeCompare(b.createdAt ?? '') || a.name.localeCompare(b.name),
  );
  return { children, tombstones };
}

// ---------------------------------------------------------------- edits

export class EditError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'EditError';
  }
}

/** UTC ISO 8601 with milliseconds, strictly after `after` so last-write-wins favours this edit. */
export const stampAfter = (now: Date, after?: string | null): string => {
  const floor = after ? Date.parse(after) + 1 : -Infinity;
  return new Date(Math.max(now.getTime(), Number.isNaN(floor) ? -Infinity : floor)).toISOString();
};

export const normalizeName = (name: string) => name.trim().replace(/\s+/g, ' ');

/** The Add / Edit name check: a name, and not another child's. */
export function nameError(model: CatechismModel, name: string, exceptChildId?: string): string | null {
  const clean = normalizeName(name);
  if (!clean) return 'Enter a first name.';
  if (clean.length > 40) return 'Use a shorter name.';
  const taken = model.children.find(
    (c) => c.id !== exceptChildId && normalizeName(c.name).toLowerCase() === clean.toLowerCase(),
  );
  return taken ? `You already have a child named ${taken.name}.` : null;
}

const child = (model: CatechismModel, childId: string): CatechismChild => {
  const found = model.children.find((c) => c.id === childId.toLowerCase());
  if (!found) throw new EditError('This child is no longer in your account.');
  return found;
};

const childChange = (ctx: EditContext, c: { id: string; payload: Json }, updatedAt: string): SyncChange => {
  const payload: Json = { ...c.payload };
  if (payload.age == null) delete payload.age;
  return {
    id: ctx.newId(),
    table: 'children',
    row_id: c.id,
    child_id: c.id,
    updated_at: updatedAt,
    payload: JSON.stringify(payload),
  };
};

const progressChange = (
  ctx: EditContext,
  table: CatechismTable,
  childId: string,
  rowId: string,
  payload: Json,
  updatedAt: string,
): SyncChange => ({
  id: ctx.newId(),
  table,
  row_id: rowId,
  child_id: childId,
  updated_at: updatedAt,
  payload: JSON.stringify(payload),
});

/** A new track's assignment and pacing rows (DomainKit createTrack / startTrack). */
const startTrackChanges = (
  model: CatechismModel,
  ctx: EditContext,
  childId: string,
  catechismId: string,
  startingQuestion: number,
  existing?: ChildTrack,
): SyncChange[] => {
  const slug = catechismSlugFor(catechismId);
  const assignmentId = existing?.assignment?.rowId ?? assignmentRowId(childId, catechismId);
  const pacingId = existing?.pacing?.rowId ?? pacingRowId(childId, catechismId);
  const assignmentAt = stampAfter(ctx.now, existing?.assignment?.updatedAt ?? model.tombstones.get(assignmentId));
  const pacingAt = stampAfter(ctx.now, existing?.pacing?.updatedAt ?? model.tombstones.get(pacingId));
  return [
    progressChange(ctx, 'catechism_assignments', childId, assignmentId, {
      catechism_slug: slug,
      started_at: assignmentAt,
      started_at_question: startingQuestion,
    }, assignmentAt),
    progressChange(ctx, 'catechism_pacing', childId, pacingId, {
      catechism_slug: slug,
      current_question: startingQuestion,
    }, pacingAt),
  ];
};

export const clampStart = (question: number, catechismId: string) =>
  Math.min(Math.max(Math.round(Number.isFinite(question) ? question : 1), 1), totalFor(catechismId, 1));

export interface AddChildInput {
  name: string;
  catechismId: string;
  startingQuestion: number;
}

/** Add a child: the profile first, then its track (child before its progress rows). */
export function addChildChanges(
  model: CatechismModel,
  input: AddChildInput,
  ctx: EditContext,
): { childId: string; changes: SyncChange[] } {
  const problem = nameError(model, input.name);
  if (problem) throw new EditError(problem);
  const program = findProgram(input.catechismId);
  if (!program) throw new EditError('Choose a catechism.');
  const childId = ctx.newId().toLowerCase();
  const createdAt = stampAfter(ctx.now);
  const start = clampStart(input.startingQuestion, program.contentId);
  return {
    childId,
    changes: [
      childChange(ctx, {
        id: childId,
        payload: { name: normalizeName(input.name), created_at: createdAt, active_catechism_id: program.contentId },
      }, createdAt),
      ...startTrackChanges(model, ctx, childId, program.contentId, start),
    ],
  };
}

const activeTrack = (c: CatechismChild): ChildTrack | undefined => c.tracks.get(c.catechismId);

/**
 * "Next question" (DomainKit advanceQuestion): the current question enters
 * the record as introduced (unless it already has a milestone) and the
 * position advances, clamped one past the end so a finished track reads as
 * complete. Pacing first, then the milestone, as the app sends them.
 */
export function advanceChanges(model: CatechismModel, childId: string, ctx: EditContext): SyncChange[] {
  const c = child(model, childId);
  if (c.finished) return [];
  const track = activeTrack(c);
  const question = c.currentQuestion;
  const slug = catechismSlugFor(c.catechismId);
  const changes: SyncChange[] = [];
  if (!track?.assignment) {
    // A child with no track yet (an old row): start it where it is, as the app would.
    changes.push(...startTrackChanges(model, ctx, c.id, c.catechismId, question, track).slice(0, 1));
  }
  const pacingId = track?.pacing?.rowId ?? pacingRowId(c.id, c.catechismId);
  const pacingAt = stampAfter(ctx.now, track?.pacing?.updatedAt ?? model.tombstones.get(pacingId));
  changes.push(
    progressChange(ctx, 'catechism_pacing', c.id, pacingId, {
      ...track?.pacing?.payload,
      catechism_slug: slug,
      current_question: Math.min(c.total + 1, question + 1),
    }, pacingAt),
  );
  if (question <= c.total && !track?.milestones.has(question)) {
    const milestoneId = milestoneRowId(c.id, c.catechismId, question);
    const at = stampAfter(ctx.now, model.tombstones.get(milestoneId));
    changes.push(
      progressChange(ctx, 'catechism_milestones', c.id, milestoneId, {
        catechism_slug: slug,
        question,
        state: 'introduced',
        introduced_at: at,
        review_count: 0,
      }, at),
    );
  }
  return changes;
}

/** "Prev" (DomainKit jumpToQuestion): moves the position only; milestones are untouched. */
export function jumpChanges(model: CatechismModel, childId: string, question: number, ctx: EditContext): SyncChange[] {
  const c = child(model, childId);
  const track = activeTrack(c);
  const target = Math.min(c.total, Math.max(1, Math.round(question)));
  const pacingId = track?.pacing?.rowId ?? pacingRowId(c.id, c.catechismId);
  const pacingAt = stampAfter(ctx.now, track?.pacing?.updatedAt ?? model.tombstones.get(pacingId));
  return [
    progressChange(ctx, 'catechism_pacing', c.id, pacingId, {
      ...track?.pacing?.payload,
      catechism_slug: catechismSlugFor(c.catechismId),
      current_question: target,
    }, pacingAt),
  ];
}

export interface EditChildInput {
  name?: string;
  catechismId?: string;
}

/**
 * The fields an Edit form changed since it opened, so a save never writes back
 * a value the person didn't touch over a newer one from the app.
 */
export function changedChildFields(
  opened: { name: string; catechismId: string },
  values: { name: string; catechismId: string },
): EditChildInput {
  const changed: EditChildInput = {};
  if (normalizeName(values.name) !== normalizeName(opened.name)) changed.name = values.name;
  if (values.catechismId.toUpperCase() !== opened.catechismId.toUpperCase()) changed.catechismId = values.catechismId;
  return changed;
}

/**
 * Edit a child: rename and/or move them to another catechism (DomainKit
 * renameChild, switchCatechism). Switching resumes the child's track in that
 * catechism if they have one, else starts it at Q. 1; the old track is kept.
 */
export function editChildChanges(
  model: CatechismModel,
  childId: string,
  input: EditChildInput,
  ctx: EditContext,
): SyncChange[] {
  const c = child(model, childId);
  const payload: Json = { ...c.payload };
  if (input.name !== undefined) {
    const problem = nameError(model, input.name, c.id);
    if (problem) throw new EditError(problem);
    payload.name = normalizeName(input.name);
  }
  let switchTo: SyncProgram | undefined;
  if (input.catechismId !== undefined && input.catechismId.toUpperCase() !== c.catechismId.toUpperCase()) {
    switchTo = findProgram(input.catechismId);
    if (!switchTo) throw new EditError('Choose a catechism.');
    payload.active_catechism_id = switchTo.contentId;
  }
  if (payload.name === c.payload.name && payload.active_catechism_id === c.payload.active_catechism_id) return [];
  if (!payload.created_at) payload.created_at = c.createdAt ?? stampAfter(ctx.now);
  const changes = [childChange(ctx, { id: c.id, payload }, stampAfter(ctx.now, c.updatedAt))];
  if (switchTo) {
    const track = c.tracks.get(switchTo.contentId);
    const hasTrack = !!(track?.assignment || track?.pacing);
    if (!hasTrack) changes.push(...startTrackChanges(model, ctx, c.id, switchTo.contentId, 1, track));
  }
  return changes;
}

/**
 * Remove a child (TKL-1116): only the profile tombstone. The server removes the
 * child's progress rows itself, and refuses a co-guardian's removal.
 */
export function removeChildChanges(model: CatechismModel, childId: string, ctx: EditContext): SyncChange[] {
  const c = child(model, childId);
  const at = stampAfter(ctx.now, c.updatedAt);
  return [{ id: ctx.newId(), table: 'children', row_id: c.id, child_id: c.id, updated_at: at, deleted_at: at }];
}

/** Applies changes to the rows as the server will once it accepts them (the optimistic view). */
export function applyChanges(rows: CatechismRows, changes: SyncChange[]): CatechismRows {
  const next = Object.fromEntries(CATECHISM_TABLES.map((t) => [t, [...rows[t]]])) as CatechismRows;
  for (const change of changes) {
    const table = change.table as CatechismTable;
    if (!next[table]) continue;
    const record: SyncRecord = {
      table,
      id: change.row_id.toLowerCase(),
      child_id: change.child_id?.toLowerCase() ?? null,
      note_id: null,
      updated_at: change.updated_at,
      deleted_at: change.deleted_at ?? null,
      payload: change.deleted_at ? null : (change.payload ?? null),
      change_id: '0',
    };
    const at = next[table].findIndex((r) => r.id.toLowerCase() === record.id);
    // Ownership doesn't change with an edit; a row this person creates is theirs.
    record.owned = at >= 0 ? next[table][at].owned : true;
    if (at >= 0) next[table][at] = record;
    else next[table].push(record);
  }
  return next;
}

/** Plain words for a REJECTED change, so a refused edit never disappears silently. */
export function rejectionMessage(what: string, reason: string | null, removing = false): string {
  switch (reason) {
    case 'UNAUTHORIZED':
      return removing
        ? `${what} wasn't removed: only the person who added this child can remove them.`
        : `${what} wasn't saved: your account can't change this child any more.`;
    case 'CLOCK_SKEW':
      return `${what} wasn't saved: this device's clock is ahead. Check its date and time, then try again.`;
    default:
      return `${what} wasn't saved: the change wasn't accepted.`;
  }
}

export { catechismIdForSlug };
