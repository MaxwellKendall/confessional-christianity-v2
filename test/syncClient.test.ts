// TKL-1190: the website reads the signed-in person's own rows from the AppSync
// sync store (infra/SYNC.md): paging, tombstones, refresh-on-401, decoders and
// the /me library view built from them.
import { describe, expect, test, vi } from 'vitest';

import { pullAll, SyncError, type SyncRecord, type TokenProvider } from '@/lib/sync/client';
import { publicSyncUrl } from '@/lib/sync/config';
import {
  decodeAssignment,
  decodeChild,
  decodeNote,
  decodeNoteCard,
  decodePacing,
  live,
} from '@/lib/sync/decoders';
import { buildLibrary, catechismTitle } from '@/lib/sync/library';
import { sessionTokenProvider } from '@/lib/sync/session';

const URL_ = 'https://example.appsync-api.us-east-1.amazonaws.com/graphql';

const record = (over: Omit<Partial<SyncRecord>, 'payload'> & { payload?: unknown }): SyncRecord => {
  const { payload, ...rest } = over;
  return {
    table: 'children',
    id: 'a1',
    child_id: null,
    note_id: null,
    updated_at: '2026-11-30T12:00:00.000Z',
    deleted_at: null,
    change_id: '1',
    payload: payload === undefined ? null : typeof payload === 'string' ? payload : JSON.stringify(payload),
    ...rest,
  };
};

const jsonResponse = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

const page = (rows: SyncRecord[]) => jsonResponse({ data: { pullSync: rows } });

const fixedToken: TokenProvider = async () => 'tok';

describe('pullAll', () => {
  test('pages from cursor "0" after the last change_id until a short page', async () => {
    const calls: Array<{ after: string; limit: number; table: string; auth: string | null }> = [];
    const first = Array.from({ length: 3 }, (_, i) => record({ id: `r${i}`, change_id: String(i + 1) }));
    const second = [record({ id: 'r3', change_id: '9' })];
    const fetchImpl = vi.fn(async (_url: RequestInfo | URL, init?: RequestInit) => {
      const body = JSON.parse(String(init?.body));
      calls.push({ ...body.variables, auth: new Headers(init?.headers).get('Authorization') });
      expect(body.query).toContain('pullSync');
      return calls.length === 1 ? page(first) : page(second);
    });
    const rows = await pullAll('children', { url: URL_, token: fixedToken, fetchImpl, pageSize: 3 });
    expect(rows.map((r) => r.id)).toEqual(['r0', 'r1', 'r2', 'r3']);
    expect(calls).toEqual([
      { table: 'children', after: '0', limit: 3, auth: 'tok' },
      { table: 'children', after: '3', limit: 3, auth: 'tok' },
    ]);
  });

  test('a full last page is followed by one more (empty) request', async () => {
    const fetchImpl = vi
      .fn()
      .mockResolvedValueOnce(page([record({ change_id: '5' })]))
      .mockResolvedValueOnce(page([]));
    const rows = await pullAll('children', { url: URL_, token: fixedToken, fetchImpl, pageSize: 1 });
    expect(rows).toHaveLength(1);
    expect(fetchImpl).toHaveBeenCalledTimes(2);
  });

  test('keeps only the newest revision of a row seen twice', async () => {
    const fetchImpl = vi.fn().mockResolvedValueOnce(
      page([
        record({ id: 'x', change_id: '1', payload: { name: 'Old' } }),
        record({ id: 'X', change_id: '2', payload: { name: 'New' } }),
      ]),
    );
    const rows = await pullAll('children', { url: URL_, token: fixedToken, fetchImpl });
    expect(rows).toHaveLength(1);
    expect(JSON.parse(rows[0].payload!)).toEqual({ name: 'New' });
  });

  test('refreshes the token once on a 401 and retries', async () => {
    const tokens: boolean[] = [];
    const token: TokenProvider = async (force) => {
      tokens.push(force);
      return force ? 'fresh' : 'stale';
    };
    const auths: Array<string | null> = [];
    const fetchImpl = vi.fn(async (_u: RequestInfo | URL, init?: RequestInit) => {
      const auth = new Headers(init?.headers).get('Authorization');
      auths.push(auth);
      return auth === 'stale' ? jsonResponse({ errors: [{ errorType: 'UnauthorizedException' }] }, 401) : page([]);
    });
    await expect(pullAll('children', { url: URL_, token, fetchImpl })).resolves.toEqual([]);
    expect(tokens).toEqual([false, true]);
    expect(auths).toEqual(['stale', 'fresh']);
  });

  test('also refreshes on a 200 carrying an UnauthorizedException', async () => {
    const fetchImpl = vi
      .fn()
      .mockResolvedValueOnce(jsonResponse({ data: null, errors: [{ errorType: 'UnauthorizedException', message: 'x' }] }))
      .mockResolvedValueOnce(page([]));
    const token = vi.fn(async (force: boolean) => (force ? 'b' : 'a'));
    await pullAll('children', { url: URL_, token, fetchImpl });
    expect(token).toHaveBeenLastCalledWith(true);
  });

  test('a second 401 after refreshing fails as unauthenticated (no loop)', async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({}, 401));
    const err = await pullAll('children', { url: URL_, token: fixedToken, fetchImpl }).catch((e) => e);
    expect(err).toBeInstanceOf(SyncError);
    expect(err.kind).toBe('unauthenticated');
    expect(fetchImpl).toHaveBeenCalledTimes(2);
  });

  test('no token → unauthenticated without a request', async () => {
    const fetchImpl = vi.fn();
    const err = await pullAll('children', { url: URL_, token: async () => null, fetchImpl }).catch((e) => e);
    expect(err.kind).toBe('unauthenticated');
    expect(fetchImpl).not.toHaveBeenCalled();
  });

  test('a GraphQL error or a 5xx is a pull error', async () => {
    const gql = vi.fn(async () => jsonResponse({ data: null, errors: [{ message: 'boom', errorType: 'Lambda' }] }));
    expect((await pullAll('children', { url: URL_, token: fixedToken, fetchImpl: gql }).catch((e) => e)).kind).toBe(
      'failed',
    );
    const http = vi.fn(async () => jsonResponse({}, 502));
    expect((await pullAll('children', { url: URL_, token: fixedToken, fetchImpl: http }).catch((e) => e)).kind).toBe(
      'failed',
    );
    const offline = vi.fn(async () => {
      throw new TypeError('Failed to fetch');
    });
    expect(
      (await pullAll('children', { url: URL_, token: fixedToken, fetchImpl: offline }).catch((e) => e)).kind,
    ).toBe('failed');
  });

  test('calls fetch unbound, as browsers require (window.fetch throws "Illegal invocation" otherwise)', async () => {
    function browserLikeFetch(this: unknown) {
      if (this !== undefined && this !== globalThis) throw new TypeError('Illegal invocation');
      return Promise.resolve(page([]));
    }
    await expect(
      pullAll('children', { url: URL_, token: fixedToken, fetchImpl: browserLikeFetch as unknown as typeof fetch }),
    ).resolves.toEqual([]);
  });

  test('requests are never cached', async () => {
    const fetchImpl = vi.fn(async (_u: RequestInfo | URL, init?: RequestInit) => {
      expect(init?.cache).toBe('no-store');
      expect(init?.method).toBe('POST');
      return page([]);
    });
    await pullAll('children', { url: URL_, token: fixedToken, fetchImpl });
  });
});

describe('decoders (payloads shaped like the app’s, infra/SYNC.md)', () => {
  test('live() drops tombstoned rows', () => {
    const rows = [record({ id: 'a' }), record({ id: 'b', deleted_at: '2026-11-30T13:00:00.000Z' })];
    expect(live(rows).map((r) => r.id)).toEqual(['a']);
  });

  test('children', () => {
    const row = record({
      id: '6F1C2D9E-0000-4000-8000-000000000001',
      child_id: '6f1c2d9e-0000-4000-8000-000000000001',
      payload: { name: 'Samuel', age: 9, created_at: '2026-08-01T10:00:00.000Z', active_catechism_id: 'WSC' },
    });
    expect(decodeChild(row)).toEqual({
      id: '6f1c2d9e-0000-4000-8000-000000000001',
      name: 'Samuel',
      age: 9,
      createdAt: '2026-08-01T10:00:00.000Z',
      activeCatechismId: 'WSC',
      updatedAt: '2026-11-30T12:00:00.000Z',
    });
    expect(decodeChild(record({ payload: '{not json' }))).toBeNull();
    expect(decodeChild(record({ payload: { age: 3 } }))).toBeNull();
    expect(decodeChild(record({ deleted_at: '2026-11-30T13:00:00.000Z', payload: { name: 'X' } }))).toBeNull();
  });

  test('catechism_assignments', () => {
    const row = record({
      table: 'catechism_assignments',
      id: 'as1',
      child_id: 'C1',
      payload: {
        catechism_slug: 'catechizing-shorter-catechism',
        started_at: '2026-08-01T10:00:00.000Z',
        started_at_question: 4,
      },
    });
    expect(decodeAssignment(row)).toEqual({
      id: 'as1',
      childId: 'c1',
      catechismSlug: 'catechizing-shorter-catechism',
      catechismId: 'WSC',
      startedAt: '2026-08-01T10:00:00.000Z',
      startedAtQuestion: 4,
    });
  });

  test('catechism_pacing', () => {
    const row = record({
      table: 'catechism_pacing',
      id: 'p1',
      child_id: 'c1',
      payload: { catechism_slug: 'catechism-for-young-children', current_question: 12 },
    });
    expect(decodePacing(row)).toEqual({
      id: 'p1',
      childId: 'c1',
      catechismSlug: 'catechism-for-young-children',
      catechismId: 'CFYC',
      currentQuestion: 12,
      updatedAt: '2026-11-30T12:00:00.000Z',
    });
    expect(decodePacing(record({ table: 'catechism_pacing', child_id: 'c1', payload: { catechism_slug: 'x' } }))).toBeNull();
  });

  test('lords_day_notes', () => {
    const row = record({
      table: 'lords_day_notes',
      id: 'N1',
      note_id: 'n1',
      payload: {
        service_date: '2026-11-29T05:00:00.000Z',
        passage_ref: 'Rom.8.28',
        sermon_title: 'All Things for Good',
        preacher: 'Rev. Smith',
        church: null,
        extracted_text: 'notes…',
        created_at: '2026-11-29T18:00:00.000Z',
      },
    });
    expect(decodeNote(row)).toEqual({
      id: 'n1',
      serviceDate: '2026-11-29T05:00:00.000Z',
      passageRef: 'Rom.8.28',
      sermonTitle: 'All Things for Good',
      preacher: 'Rev. Smith',
      church: null,
      createdAt: '2026-11-29T18:00:00.000Z',
    });
    expect(decodeNote(record({ table: 'lords_day_notes', payload: { sermon_title: 'no date' } }))).toBeNull();
  });

  test('note_cards', () => {
    const verse = record({
      table: 'note_cards',
      id: 'k1',
      note_id: 'N1',
      payload: {
        kind: 'verse',
        body: '',
        verse_ref: 'Rom.8.28',
        attribution: null,
        palette: 'oxblood',
        position: 0,
        edited_by_user: false,
        created_at: '2026-11-29T18:00:00.000Z',
      },
    });
    expect(decodeNoteCard(verse)).toEqual({
      id: 'k1',
      noteId: 'n1',
      kind: 'verse',
      body: '',
      verseRef: 'Rom.8.28',
      attribution: null,
      palette: 'oxblood',
      position: 0,
      editedByUser: false,
    });
    expect(decodeNoteCard(record({ table: 'note_cards', note_id: 'n1', payload: { kind: 'poem', position: 0 } }))).toBeNull();
    expect(decodeNoteCard(record({ table: 'note_cards', payload: { kind: 'quote', body: 'x', position: 0 } }))).toBeNull();
  });
});

describe('buildLibrary', () => {
  const child = (id: string, name: string, cat: string, created: string) =>
    record({ id, child_id: id, payload: { name, age: 8, created_at: created, active_catechism_id: cat } });
  const note = (id: string, date: string, title: string | null) =>
    record({ table: 'lords_day_notes', id, note_id: id, payload: { service_date: date, sermon_title: title, created_at: date } });
  const card = (id: string, noteId: string, deleted = false) =>
    record({
      table: 'note_cards',
      id,
      note_id: noteId,
      deleted_at: deleted ? '2026-11-30T00:00:00.000Z' : null,
      payload: { kind: 'key_point', body: 'b', position: 0, created_at: '2026-11-29T00:00:00.000Z' },
    });

  test('children with catechism title and current question; kept sermons newest first with card counts', () => {
    const lib = buildLibrary({
      children: [
        child('c2', 'Thomas', 'CfYC', '2026-09-01T00:00:00.000Z'),
        child('c1', 'Samuel', 'WSC', '2026-08-01T00:00:00.000Z'),
        record({ id: 'c3', child_id: 'c3', deleted_at: '2026-11-01T00:00:00.000Z' }),
      ],
      catechism_pacing: [
        record({ table: 'catechism_pacing', id: 'p1', child_id: 'c1', payload: { catechism_slug: 'catechizing-shorter-catechism', current_question: 32 } }),
        record({ table: 'catechism_pacing', id: 'p2', child_id: 'c1', payload: { catechism_slug: 'catechizing-heidelberg-catechism', current_question: 7 } }),
      ],
      catechism_assignments: [
        record({ table: 'catechism_assignments', id: 'a2', child_id: 'c2', payload: { catechism_slug: 'catechism-for-young-children', started_at: '2026-09-01T00:00:00.000Z', started_at_question: 12 } }),
      ],
      lords_day_notes: [
        note('n1', '2026-11-22T05:00:00.000Z', 'Older'),
        note('n2', '2026-11-29T05:00:00.000Z', null),
        note('n3', '2026-11-30T05:00:00.000Z', 'Not kept (no cards)'),
        note('n4', '2026-11-15T05:00:00.000Z', 'Only removed cards'),
      ],
      note_cards: [card('k1', 'n1'), card('k2', 'n2'), card('k3', 'n2'), card('k4', 'n2', true), card('k5', 'n4', true)],
    });
    expect(lib.children).toEqual([
      { id: 'c1', name: 'Samuel', catechismTitle: 'Westminster Shorter Catechism', currentQuestion: 32 },
      { id: 'c2', name: 'Thomas', catechismTitle: 'Catechism for Young Children', currentQuestion: 12 },
    ]);
    expect(lib.sermons).toEqual([
      { id: 'n2', serviceDate: '2026-11-29T05:00:00.000Z', title: 'Untitled sermon', cardCount: 2 },
      { id: 'n1', serviceDate: '2026-11-22T05:00:00.000Z', title: 'Older', cardCount: 1 },
    ]);
    expect(lib.isEmpty).toBe(false);
  });

  test('an empty account is empty; a child without pacing starts at question 1', () => {
    expect(buildLibrary({ children: [], catechism_pacing: [], catechism_assignments: [], lords_day_notes: [], note_cards: [] }).isEmpty).toBe(true);
    const lib = buildLibrary({
      children: [child('c1', 'Ruth', 'HC', '2026-08-01T00:00:00.000Z')],
      catechism_pacing: [],
      catechism_assignments: [],
      lords_day_notes: [],
      note_cards: [],
    });
    expect(lib.children[0]).toMatchObject({ catechismTitle: 'Heidelberg Catechism', currentQuestion: 1 });
  });

  test('catechismTitle accepts content ids in any case and program slugs', () => {
    expect(catechismTitle('CFYC')).toBe('Catechism for Young Children');
    expect(catechismTitle('wlc')).toBe('Westminster Larger Catechism');
    expect(catechismTitle('catechizing-heidelberg-catechism')).toBe('Heidelberg Catechism');
    expect(catechismTitle('???')).toBe('???');
  });
});

describe('config and session token provider', () => {
  test('NEXT_PUBLIC_ACCOUNT_SYNC_URL, https only', () => {
    expect(publicSyncUrl({})).toBeNull();
    expect(publicSyncUrl({ NEXT_PUBLIC_ACCOUNT_SYNC_URL: '  ' })).toBeNull();
    expect(publicSyncUrl({ NEXT_PUBLIC_ACCOUNT_SYNC_URL: 'http://x/graphql' })).toBeNull();
    expect(publicSyncUrl({ NEXT_PUBLIC_ACCOUNT_SYNC_URL: ` ${URL_} ` })).toBe(URL_);
  });

  test('forceRefresh expires the stored session so restoreSession refreshes it with Cognito', async () => {
    const b64url = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
    const jwt = (sub: string) => `${b64url({ alg: 'none' })}.${b64url({ sub })}.sig`;
    const store = new Map<string, string>();
    const storage = {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => void store.set(k, v),
      removeItem: (k: string) => void store.delete(k),
    };
    const config = { userPoolId: 'us-east-1_abc', clientId: 'cid', region: 'us-east-1' };
    store.set(
      `cc.studio.auth.v1:${config.userPoolId}:${config.clientId}`,
      JSON.stringify({ idToken: jwt('old'), accessToken: 'a', refreshToken: 'r', expiresAt: Date.now() + 3_600_000 }),
    );
    const fetchImpl = vi.fn(async (_u: RequestInfo | URL, init?: RequestInit) => {
      expect(JSON.parse(String(init?.body)).AuthFlow).toBe('REFRESH_TOKEN_AUTH');
      return jsonResponse({ AuthenticationResult: { IdToken: jwt('new'), AccessToken: 'a2', ExpiresIn: 3600 } });
    });
    const provider = sessionTokenProvider(config, storage, fetchImpl);
    expect(await provider(false)).toBe(jwt('old'));
    expect(fetchImpl).not.toHaveBeenCalled();
    expect(await provider(true)).toBe(jwt('new'));
    expect(fetchImpl).toHaveBeenCalledTimes(1);
  });
});

// TKL-1192: `owned` is new in the sync API. Until the prod stack is deployed
// (TKL-1146) AppSync rejects the field, so the pull falls back to the old
// query, and rows come back without `owned` (the web then offers no Remove).
describe('pull before the API serves owned', () => {
  test('a FieldUndefined error on owned retries without it, and later pulls skip it', async () => {
    const queries: string[] = [];
    const fetchImpl = vi.fn(async (_url: RequestInfo | URL, init?: RequestInit) => {
      const { query } = JSON.parse(String(init?.body));
      queries.push(query);
      if (/\bowned\b/.test(query)) {
        return jsonResponse({
          data: null,
          errors: [{ errorType: 'ValidationError', message: "Validation error of type FieldUndefined: Field 'owned' in type 'SyncRecord' is undefined @ 'pullSync/owned'" }],
        });
      }
      return page([record({ payload: { name: 'Samuel' } })]);
    }) as unknown as typeof fetch;
    const token: TokenProvider = async () => 'tok';
    const rows = await pullAll('children', { url: URL_, token, fetchImpl });
    expect(rows).toHaveLength(1);
    expect(rows[0].owned).toBeUndefined();
    await pullAll('children', { url: URL_, token, fetchImpl });
    expect(queries.map((q) => /\bowned\b/.test(q))).toEqual([true, false, false]);
  });

  test('any other GraphQL error still fails the pull', async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({ data: null, errors: [{ message: 'boom' }] })) as unknown as typeof fetch;
    await expect(pullAll('children', { url: URL_, token: async () => 'tok', fetchImpl })).rejects.toThrow('boom');
  });
});
