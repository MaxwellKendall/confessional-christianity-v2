// TKL-1192: catechizing a child on the website. The edits mirror DomainKit's
// (addChild + startTrack, advanceQuestion, jumpToQuestion, renameChild,
// switchCatechism, the TKL-1116 removal tombstone), every edit pulls first,
// and a refused change is reported instead of silently dropped.
import { describe, expect, test, vi } from 'vitest';

import type { SyncRecord, TokenProvider } from '@/lib/sync/client';
import {
  addChildChanges,
  advanceChanges,
  applyChanges,
  buildCatechismModel,
  changedChildFields,
  editChildChanges,
  EditError,
  jumpChanges,
  nameError,
  rejectionMessage,
  removeChildChanges,
  stampAfter,
  type CatechismRows,
} from '@/lib/sync/catechism';
import { CatechismSync, sharedCatechismSync } from '@/lib/sync/catechismSync';
import { assignmentRowId, milestoneRowId, pacingRowId } from '@/lib/sync/uuid';

const URL_ = 'https://example.appsync-api.us-east-1.amazonaws.com/graphql';
const token: TokenProvider = async () => 'tok';
const NOW = new Date('2026-12-02T12:00:00.000Z');
const SAM = 'aaaaaaaa-0000-4000-8000-000000000001';
const TOM = 'aaaaaaaa-0000-4000-8000-000000000002';
// A pacing row created by an older app build with a random id: the web must reuse it.
const SAM_PACING = 'bbbbbbbb-0000-4000-8000-00000000000a';

const rec = (table: string, id: string, payload: unknown, over: Partial<SyncRecord> = {}): SyncRecord => ({
  table,
  id,
  child_id: null,
  note_id: null,
  updated_at: '2026-11-30T12:00:00.000Z',
  deleted_at: null,
  change_id: '1',
  payload: payload === null ? null : JSON.stringify(payload),
  ...over,
});

const seedRows = (): CatechismRows => ({
  children: [
    rec('children', SAM, { name: 'Samuel', age: 9, created_at: '2026-11-01T00:00:00.000Z', active_catechism_id: 'WSC', nickname: 'Sam' }),
    rec('children', TOM, { name: 'Thomas', created_at: '2026-11-02T00:00:00.000Z', active_catechism_id: 'CFYC' }),
  ],
  catechism_assignments: [
    rec('catechism_assignments', assignmentRowId(SAM, 'WSC'), { catechism_slug: 'catechizing-shorter-catechism', started_at: '2026-11-01T00:00:00.000Z', started_at_question: 1 }, { child_id: SAM }),
    rec('catechism_assignments', assignmentRowId(TOM, 'CFYC'), { catechism_slug: 'catechism-for-young-children', started_at: '2026-11-02T00:00:00.000Z', started_at_question: 4 }, { child_id: TOM }),
  ],
  catechism_pacing: [
    rec('catechism_pacing', SAM_PACING, { catechism_slug: 'catechizing-shorter-catechism', current_question: 32 }, { child_id: SAM, updated_at: '2026-12-02T12:00:00.000Z' }),
    rec('catechism_pacing', pacingRowId(TOM, 'CFYC'), { catechism_slug: 'catechism-for-young-children', current_question: 12 }, { child_id: TOM }),
  ],
  catechism_milestones: [
    rec('catechism_milestones', milestoneRowId(SAM, 'WSC', 31), { catechism_slug: 'catechizing-shorter-catechism', question: 31, state: 'introduced', introduced_at: '2026-11-30T12:00:00.000Z', review_count: 0 }, { child_id: SAM }),
  ],
});

let ids = 0;
const ctx = () => ({ now: NOW, newId: () => `cccccccc-0000-4000-8000-${String(++ids).padStart(12, '0')}` });
const payloadOf = (c: { payload?: string | null }) => JSON.parse(c.payload!);

describe('buildCatechismModel', () => {
  test('a child per live profile, on its active catechism at its current question', () => {
    const model = buildCatechismModel(seedRows());
    expect(model.children.map((c) => [c.name, c.catechismId, c.title, c.currentQuestion, c.total])).toEqual([
      ['Samuel', 'WSC', 'Westminster Shorter Catechism', 32, 107],
      ['Thomas', 'CFYC', 'Catechism for Young Children', 12, 145],
    ]);
  });

  test('a tombstoned child is gone; a child past the last question is finished', () => {
    const rows = seedRows();
    rows.children[1] = { ...rows.children[1], deleted_at: NOW.toISOString(), payload: null };
    rows.catechism_pacing[0] = rec('catechism_pacing', SAM_PACING, { catechism_slug: 'catechizing-shorter-catechism', current_question: 108 }, { child_id: SAM });
    const model = buildCatechismModel(rows);
    expect(model.children.map((c) => c.name)).toEqual(['Samuel']);
    expect(model.children[0].finished).toBe(true);
  });
});

describe('edits', () => {
  test('add a child: the profile first, then its assignment and pacing, with DomainKit ids', () => {
    const model = buildCatechismModel(seedRows());
    const { childId, changes } = addChildChanges(model, { name: '  Anna ', catechismId: 'HC', startingQuestion: 500 }, ctx());
    expect(changes.map((c) => c.table)).toEqual(['children', 'catechism_assignments', 'catechism_pacing']);
    expect(changes.every((c) => c.child_id === childId)).toBe(true);
    expect(changes[0].row_id).toBe(childId);
    expect(payloadOf(changes[0])).toEqual({ name: 'Anna', created_at: NOW.toISOString(), active_catechism_id: 'HC' });
    expect(changes[1].row_id).toBe(assignmentRowId(childId, 'HC'));
    expect(payloadOf(changes[1])).toEqual({ catechism_slug: 'catechizing-heidelberg-catechism', started_at: NOW.toISOString(), started_at_question: 129 });
    expect(changes[2].row_id).toBe(pacingRowId(childId, 'HC'));
    expect(payloadOf(changes[2])).toEqual({ catechism_slug: 'catechizing-heidelberg-catechism', current_question: 129 });
    expect(changes.map((c) => c.updated_at)).toEqual(Array(3).fill(NOW.toISOString()));
    expect(new Set(changes.map((c) => c.id)).size).toBe(3);
  });

  test('a duplicate or empty name is refused before anything is sent', () => {
    const model = buildCatechismModel(seedRows());
    expect(() => addChildChanges(model, { name: 'samuel', catechismId: 'WSC', startingQuestion: 1 }, ctx())).toThrow(
      new EditError('You already have a child named Samuel.'),
    );
    expect(nameError(model, '   ')).toBe('Enter a first name.');
    expect(nameError(model, 'Samuel', SAM)).toBeNull();
  });

  test('Next question: pacing advances on the server row id, then the milestone is introduced', () => {
    const model = buildCatechismModel(seedRows());
    const changes = advanceChanges(model, SAM, ctx());
    expect(changes.map((c) => [c.table, c.row_id])).toEqual([
      ['catechism_pacing', SAM_PACING],
      ['catechism_milestones', milestoneRowId(SAM, 'WSC', 32)],
    ]);
    expect(payloadOf(changes[0])).toEqual({ catechism_slug: 'catechizing-shorter-catechism', current_question: 33 });
    // The stored pacing row was written at NOW, so this write lands 1 ms after it.
    expect(changes[0].updated_at).toBe('2026-12-02T12:00:00.001Z');
    expect(payloadOf(changes[1])).toEqual({
      catechism_slug: 'catechizing-shorter-catechism',
      question: 32,
      state: 'introduced',
      introduced_at: NOW.toISOString(),
      review_count: 0,
    });
  });

  test('Next on a question that already has a milestone moves pacing only; at the end it finishes', () => {
    const rows = seedRows();
    rows.catechism_pacing[0] = rec('catechism_pacing', SAM_PACING, { catechism_slug: 'catechizing-shorter-catechism', current_question: 31 }, { child_id: SAM });
    expect(advanceChanges(buildCatechismModel(rows), SAM, ctx()).map((c) => c.table)).toEqual(['catechism_pacing']);

    rows.catechism_pacing[0] = rec('catechism_pacing', SAM_PACING, { catechism_slug: 'catechizing-shorter-catechism', current_question: 107 }, { child_id: SAM });
    const last = advanceChanges(buildCatechismModel(rows), SAM, ctx());
    expect(payloadOf(last[0]).current_question).toBe(108);
    const finished = buildCatechismModel(applyChanges(rows, last));
    expect(finished.children[0].finished).toBe(true);
    expect(advanceChanges(finished, SAM, ctx())).toEqual([]);
  });

  test('Prev moves pacing only', () => {
    const changes = jumpChanges(buildCatechismModel(seedRows()), TOM, 11, ctx());
    expect(changes.map((c) => [c.table, c.row_id])).toEqual([['catechism_pacing', pacingRowId(TOM, 'CFYC')]]);
    expect(payloadOf(changes[0]).current_question).toBe(11);
  });

  test('rename keeps the full snapshot: age, created_at, catechism and fields the web does not know', () => {
    const changes = editChildChanges(buildCatechismModel(seedRows()), SAM, { name: 'Sammy' }, ctx());
    expect(changes).toHaveLength(1);
    expect(changes[0]).toMatchObject({ table: 'children', row_id: SAM, child_id: SAM, updated_at: NOW.toISOString() });
    expect(payloadOf(changes[0])).toEqual({
      name: 'Sammy',
      age: 9,
      created_at: '2026-11-01T00:00:00.000Z',
      active_catechism_id: 'WSC',
      nickname: 'Sam',
    });
  });

  test('changing catechism starts a new track at Q. 1, or resumes an existing one', () => {
    const model = buildCatechismModel(seedRows());
    const fresh = editChildChanges(model, TOM, { catechismId: 'WSC' }, ctx());
    expect(fresh.map((c) => [c.table, c.row_id])).toEqual([
      ['children', TOM],
      ['catechism_assignments', assignmentRowId(TOM, 'WSC')],
      ['catechism_pacing', pacingRowId(TOM, 'WSC')],
    ]);
    expect(payloadOf(fresh[0]).active_catechism_id).toBe('WSC');
    expect(payloadOf(fresh[2]).current_question).toBe(1);

    // Thomas back to the Catechism for Young Children: his Q. 12 track is resumed, untouched.
    const moved = buildCatechismModel(applyChanges(seedRows(), fresh));
    expect(moved.children[1].currentQuestion).toBe(1);
    const back = editChildChanges(moved, TOM, { catechismId: 'CFYC' }, ctx());
    expect(back.map((c) => c.table)).toEqual(['children']);
    expect(buildCatechismModel(applyChanges(applyChanges(seedRows(), fresh), back)).children[1].currentQuestion).toBe(12);
  });

  test('saving an unchanged edit sends nothing', () => {
    expect(editChildChanges(buildCatechismModel(seedRows()), SAM, { name: 'Samuel', catechismId: 'WSC' }, ctx())).toEqual([]);
  });

  test('remove sends only the profile tombstone', () => {
    const changes = removeChildChanges(buildCatechismModel(seedRows()), TOM, ctx());
    expect(changes).toEqual([
      { id: expect.any(String), table: 'children', row_id: TOM, child_id: TOM, updated_at: NOW.toISOString(), deleted_at: NOW.toISOString() },
    ]);
    expect(buildCatechismModel(applyChanges(seedRows(), changes)).children.map((c) => c.name)).toEqual(['Samuel']);
  });

  test('stamps are UTC ms and strictly after the stored row', () => {
    expect(stampAfter(NOW)).toBe('2026-12-02T12:00:00.000Z');
    expect(stampAfter(NOW, '2026-12-02T12:00:05.000Z')).toBe('2026-12-02T12:00:05.001Z');
  });

  test('a refusal reads as plain words', () => {
    expect(rejectionMessage('Removing Thomas', 'UNAUTHORIZED', true)).toBe(
      "Removing Thomas wasn't removed: only the person who added this child can remove them.",
    );
    expect(rejectionMessage("Samuel's progress", 'CLOCK_SKEW')).toContain('clock is ahead');
  });
});

/** A fake AppSync holding `rows`, answering pulls and pushes; pushes are judged by `judge`. */
const fakeAppSync = (rows: CatechismRows, judge: (input: Record<string, string>) => [string, string | null] = () => ['ACCEPTED', null]) => {
  const log: string[] = [];
  const fetchImpl = vi.fn(async (_url: RequestInfo | URL, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body));
    if (body.query.includes('pullSync')) {
      log.push(`pull:${body.variables.table}`);
      return Response.json({ data: { pullSync: rows[body.variables.table as keyof CatechismRows] } });
    }
    const inputs = body.variables.changes as Array<Record<string, string>>;
    log.push(`push:${inputs.map((i) => i.table).join(',')}`);
    const results = inputs.map((input) => {
      const [status, reason] = judge(input);
      if (status === 'ACCEPTED') {
        const table = input.table as keyof CatechismRows;
        const stored = rec(input.table, input.row_id, null, {
          child_id: input.child_id,
          updated_at: input.updated_at,
          deleted_at: input.deleted_at ?? null,
        });
        stored.payload = input.payload ?? null;
        rows[table] = [...rows[table].filter((r) => r.id !== input.row_id), stored];
      }
      return { id: input.id, status, reason };
    });
    return Response.json({ data: { pushSync: results } });
  });
  return { fetchImpl, log };
};


describe('CatechismSync', () => {
  test('every edit pulls first, shows the change at once, then pushes it', async () => {
    const server = fakeAppSync(seedRows());
    const sync = new CatechismSync({ url: URL_, token, fetchImpl: server.fetchImpl, now: () => NOW, newId: ctx().newId });
    const optimistic = vi.fn();
    const outcome = await sync.edit(
      { what: "Samuel's progress", build: (model, c) => advanceChanges(model, SAM, c) },
      { onOptimistic: (m) => optimistic(m.children[0].currentQuestion) },
    );
    expect(server.log).toEqual([
      'pull:children',
      'pull:catechism_assignments',
      'pull:catechism_pacing',
      'pull:catechism_milestones',
      'push:catechism_pacing,catechism_milestones',
    ]);
    expect(optimistic).toHaveBeenCalledWith(33);
    expect(outcome.message).toBeNull();
    expect(outcome.model.children[0].currentQuestion).toBe(33);
    // The app's next pull sees Q. 33 on the row id it already had.
    expect((await sync.load()).children[0].tracks.get('WSC')!.pacing!.rowId).toBe(SAM_PACING);
  });

  test('a REJECTED change is reported and the view goes back to what the server holds', async () => {
    const server = fakeAppSync(seedRows(), (input) => (input.table === 'children' ? ['REJECTED', 'UNAUTHORIZED'] : ['ACCEPTED', null]));
    const sync = new CatechismSync({ url: URL_, token, fetchImpl: server.fetchImpl, now: () => NOW, newId: ctx().newId });
    const outcome = await sync.edit({
      what: 'Thomas',
      removing: true,
      build: (model, c) => removeChildChanges(model, TOM, c),
    });
    expect(outcome.rejected).toHaveLength(1);
    expect(outcome.message).toBe("Thomas wasn't removed: only the person who added this child can remove them.");
    expect(outcome.model.children.map((c) => c.name)).toEqual(['Samuel', 'Thomas']);
    expect(server.log.at(-1)).toBe('pull:catechism_milestones'); // reloaded after the refusal
  });

  test('RETRY keeps the change on the page and resends it; edits stay in order', async () => {
    let contended = 1;
    const server = fakeAppSync(seedRows(), () => (contended-- > 0 ? ['RETRY', 'CONTENTION'] : ['ACCEPTED', null]));
    const pending = vi.fn();
    const sync = new CatechismSync({ url: URL_, token, fetchImpl: server.fetchImpl, now: () => NOW, newId: ctx().newId, wait: async () => {} });
    const first = sync.edit({ what: "Samuel's progress", build: (m, c) => advanceChanges(m, SAM, c) }, { onPending: pending });
    const second = sync.edit({ what: "Samuel's progress", build: (m, c) => advanceChanges(m, SAM, c) });
    await Promise.all([first, second]);
    expect(pending).toHaveBeenCalledWith("Saving Samuel's progress is taking a moment. It's kept on this page and will be sent again.");
    const pushes = server.log.filter((l) => l.startsWith('push'));
    expect(pushes).toEqual([
      'push:catechism_pacing,catechism_milestones',
      'push:catechism_pacing,catechism_milestones',
      'push:catechism_pacing,catechism_milestones',
    ]);
    expect((await sync.load()).children[0].currentQuestion).toBe(34);
  });

  test('a pull failure stops the edit before anything is sent', async () => {
    const fetchImpl = vi.fn(async () => new Response('nope', { status: 500 }));
    const sync = new CatechismSync({ url: URL_, token, fetchImpl, now: () => NOW });
    await expect(sync.edit({ what: 'x', build: () => [] })).rejects.toThrow('Your library could not be loaded (500).');
  });
});

// TKL-1192 verify fixes: a stale edit form, pending edits across in-app
// navigation, and Remove only for the child's owner.
describe('verify fixes', () => {
  test('pull asks the server whether this person owns each row', async () => {
    const { PULL_QUERY } = await import('@/lib/sync/client');
    expect(PULL_QUERY).toMatch(/\bowned\b/);
  });

  test('only a child the server says this person owns can be removed', () => {
    const rows = seedRows();
    rows.children[0] = { ...rows.children[0], owned: true };
    rows.children[1] = { ...rows.children[1], owned: false };
    const model = buildCatechismModel(rows);
    expect(model.children.map((c) => [c.name, c.canRemove])).toEqual([
      ['Samuel', true],
      ['Thomas', false],
    ]);
    // A child added on this page is the person's own; an edit keeps what the server said.
    const { changes: added } = addChildChanges(model, { name: 'Ruth', catechismId: 'WSC', startingQuestion: 1 }, ctx());
    const renamed = editChildChanges(model, TOM, { name: 'Tom' }, ctx());
    const next = buildCatechismModel(applyChanges(rows, [...added, ...renamed]));
    expect(next.children.map((c) => [c.name, c.canRemove])).toEqual([
      ['Samuel', true],
      ['Tom', false],
      ['Ruth', true],
    ]);
  });

  test('the edit form sends only the fields the person changed', () => {
    expect(changedChildFields({ name: 'Samuel', catechismId: 'WSC' }, { name: 'Sam', catechismId: 'WSC' })).toEqual({ name: 'Sam' });
    expect(changedChildFields({ name: 'Samuel', catechismId: 'WSC' }, { name: 'Samuel', catechismId: 'CFYC' })).toEqual({ catechismId: 'CFYC' });
    expect(changedChildFields({ name: 'Samuel', catechismId: 'WSC' }, { name: ' Samuel ', catechismId: 'wsc' })).toEqual({});
  });

  test('a rename from a form opened before the app switched catechism keeps the app’s switch', () => {
    // The form opened on WSC; the app then moved Samuel to CFYC; the person only renamed him.
    const rows = seedRows();
    const opened = { name: 'Samuel', catechismId: 'WSC' };
    rows.children[0] = rec('children', SAM, { ...JSON.parse(rows.children[0].payload!), active_catechism_id: 'CFYC' }, { updated_at: '2026-12-02T11:00:00.000Z' });
    const pulled = buildCatechismModel(rows);
    const changes = editChildChanges(pulled, SAM, changedChildFields(opened, { name: 'Sammy', catechismId: 'WSC' }), ctx());
    expect(changes).toHaveLength(1);
    expect(payloadOf(changes[0])).toMatchObject({ name: 'Sammy', active_catechism_id: 'CFYC' });
  });

  test('pending edits outlive the screen: a new screen sees them, their notice, and their outcome', async () => {
    let contended = 1;
    const server = fakeAppSync(seedRows(), () => (contended-- > 0 ? ['RETRY', 'CONTENTION'] : ['ACCEPTED', null]));
    let release!: () => void;
    const sync = new CatechismSync({
      url: URL_, token, fetchImpl: server.fetchImpl, now: () => NOW, newId: ctx().newId,
      wait: () => new Promise<void>((r) => (release = r)),
    });
    const events: string[] = [];
    const first = sync.subscribe((e) => events.push(`first:${e.kind}`));
    const editing = sync.edit({ what: "Samuel's progress", build: (m, c) => advanceChanges(m, SAM, c) });
    await vi.waitFor(() => expect(events).toContain('first:pending'));
    first(); // the session screen unmounts (Catechism breadcrumb)

    // The list screen mounts: its pull shows the unsent change, and it hears how it ends.
    const later: string[] = [];
    sync.subscribe((e) => later.push(e.kind === 'settled' ? `settled:${e.message}` : e.kind));
    expect(sync.pendingNotice).toMatch(/kept on this page/);
    expect((await sync.load()).children[0].currentQuestion).toBe(33);
    expect(sync.unsent).toBe(2);
    release();
    await editing;
    expect(later).toEqual(['settled:null']);
    expect(sync.unsent).toBe(0);
    expect(sync.pendingNotice).toBeNull();
    expect((await sync.load()).children[0].currentQuestion).toBe(33);
  });

  test('one sync per account and endpoint, shared by every catechism screen', () => {
    const make = vi.fn(() => new CatechismSync({ url: URL_, token }));
    const a = sharedCatechismSync('k1', make);
    expect(sharedCatechismSync('k1', make)).toBe(a);
    expect(sharedCatechismSync('k2', make)).not.toBe(a);
    expect(make).toHaveBeenCalledTimes(2);
  });
});
