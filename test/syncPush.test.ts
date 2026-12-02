// TKL-1192: the website writes to the AppSync sync store (infra/SYNC.md "Push
// and pull"): batches of 20 in order, each status handled, RETRY resent with
// backoff, and deterministic UUIDv5 row ids identical to DomainKit's.
import { readFileSync } from 'node:fs';
import path from 'node:path';

import { describe, expect, test, vi } from 'vitest';

import { SyncError, type TokenProvider } from '@/lib/sync/client';
import { MAX_PUSH_BATCH, push, pushUntilSettled, retryDelayMs, type SyncChange } from '@/lib/sync/push';
import { assignmentRowId, milestoneRowId, pacingRowId, sha1, uuidV5 } from '@/lib/sync/uuid';

const URL_ = 'https://example.appsync-api.us-east-1.amazonaws.com/graphql';
const token: TokenProvider = async () => 'tok';

const jsonResponse = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

const change = (n: number, over: Partial<SyncChange> = {}): SyncChange => ({
  id: `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`,
  table: 'catechism_pacing',
  row_id: `10000000-0000-4000-8000-${String(n).padStart(12, '0')}`,
  child_id: 'C0000000-0000-4000-8000-000000000001',
  updated_at: '2026-12-02T12:00:00.000Z',
  payload: JSON.stringify({ catechism_slug: 'catechizing-shorter-catechism', current_question: n }),
  ...over,
});

type Status = 'ACCEPTED' | 'REJECTED' | 'RETRY';

/** A fake pushSync answering each change by `answer(change)`, recording every request. */
const fakeServer = (answer: (input: Record<string, string>, call: number) => [Status, string | null]) => {
  const calls: Array<Array<Record<string, string>>> = [];
  const fetchImpl = vi.fn(async (_url: RequestInfo | URL, init?: RequestInit) => {
    const body = JSON.parse(String(init?.body));
    expect(body.query).toContain('pushSync');
    const inputs = body.variables.changes as Array<Record<string, string>>;
    calls.push(inputs);
    let stopped = false;
    const results = inputs.map((input) => {
      // The server stops at a RETRY and answers RETRY for the rest of the batch.
      if (stopped) return { id: input.id, status: 'RETRY', reason: 'CONTENTION' };
      const [status, reason] = answer(input, calls.length);
      if (status === 'RETRY') stopped = true;
      return { id: input.id, status, reason };
    });
    return jsonResponse({ data: { pushSync: results } });
  });
  return { calls, fetchImpl };
};

describe('UUIDv5 row ids', () => {
  test('SHA-1 matches the FIPS test vectors', () => {
    const hex = (b: Uint8Array) => Buffer.from(b).toString('hex');
    expect(hex(sha1(new TextEncoder().encode('abc')))).toBe('a9993e364706816aba3e25717850c26c9cd0d89d');
    expect(hex(sha1(new Uint8Array()))).toBe('da39a3ee5e6b4b0d3255bfef95601890afd80709');
    const long = new TextEncoder().encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq');
    expect(hex(sha1(long))).toBe('84983e441c3bd26ebaae4aa1f95129e5e54670f1');
  });

  test('RFC 4122 v5 of a DNS name matches the reference value', () => {
    // Python: uuid.uuid5(uuid.NAMESPACE_DNS, 'python.org')
    expect(uuidV5('python.org', '6ba7b810-9dad-11d1-80b4-00c04fd430c8')).toBe('886313e1-3b8a-5372-9b90-0c9aee199e5d');
  });

  test('every id matches the fixture DomainKit generated (SyncRowIdFixtureTests)', () => {
    const fixture = JSON.parse(
      readFileSync(path.resolve(__dirname, 'fixtures/syncRowIds.json'), 'utf8'),
    ) as { cases: Array<{ table: string; childId: string; catechismId: string; question?: number; rowId: string }> };
    expect(fixture.cases.length).toBeGreaterThanOrEqual(40);
    for (const c of fixture.cases) {
      // Upper-case input ids hash the same as the app's lowercased ones.
      const childId = c.childId.toUpperCase();
      const actual =
        c.table === 'catechism_assignments'
          ? assignmentRowId(childId, c.catechismId)
          : c.table === 'catechism_pacing'
            ? pacingRowId(childId, c.catechismId)
            : milestoneRowId(childId, c.catechismId, c.question!);
      expect({ ...c, rowId: actual }).toEqual(c);
    }
  });
});

describe('push', () => {
  test('sends up to 20 changes per call, in order, with full snapshots and lowercase ids', async () => {
    const changes = Array.from({ length: 45 }, (_, i) => change(i + 1));
    const { calls, fetchImpl } = fakeServer(() => ['ACCEPTED', null]);
    const outcome = await push(changes, { url: URL_, token, fetchImpl });
    expect(calls.map((c) => c.length)).toEqual([MAX_PUSH_BATCH, MAX_PUSH_BATCH, 5]);
    expect(calls.flat().map((c) => c.id)).toEqual(changes.map((c) => c.id));
    expect(calls[0][0]).toEqual({
      id: changes[0].id,
      table: 'catechism_pacing',
      row_id: changes[0].row_id,
      child_id: 'c0000000-0000-4000-8000-000000000001',
      updated_at: '2026-12-02T12:00:00.000Z',
      payload: changes[0].payload,
    });
    expect(outcome.accepted).toHaveLength(45);
    expect(outcome.rejected).toEqual([]);
    expect(outcome.retry).toEqual([]);
  });

  test('a tombstone carries deleted_at and no payload', async () => {
    const { calls, fetchImpl } = fakeServer(() => ['ACCEPTED', null]);
    await push(
      [change(1, { table: 'children', deleted_at: '2026-12-02T12:00:00.000Z', payload: 'ignored' })],
      { url: URL_, token, fetchImpl },
    );
    expect(calls[0][0].deleted_at).toBe('2026-12-02T12:00:00.000Z');
    expect('payload' in calls[0][0]).toBe(false);
  });

  test('ACCEPTED and REJECTED leave the queue; REJECTED reports its reason and later changes still go', async () => {
    const changes = [change(1), change(2), change(3)];
    const { fetchImpl } = fakeServer((input) => (input.id === changes[1].id ? ['REJECTED', 'UNAUTHORIZED'] : ['ACCEPTED', null]));
    const outcome = await push(changes, { url: URL_, token, fetchImpl });
    expect(outcome.accepted.map((c) => c.id)).toEqual([changes[0].id, changes[2].id]);
    expect(outcome.rejected).toEqual([{ change: changes[1], reason: 'UNAUTHORIZED' }]);
    expect(outcome.retry).toEqual([]);
  });

  test('RETRY keeps that change and everything after it, including later batches, unsent', async () => {
    const changes = Array.from({ length: 25 }, (_, i) => change(i + 1));
    const { calls, fetchImpl } = fakeServer((input) => (input.id === changes[5].id ? ['RETRY', 'CONTENTION'] : ['ACCEPTED', null]));
    const outcome = await push(changes, { url: URL_, token, fetchImpl });
    expect(calls).toHaveLength(1); // the second batch waits behind the RETRY
    expect(outcome.accepted).toEqual(changes.slice(0, 5));
    expect(outcome.retry).toEqual(changes.slice(5));
  });

  test('a request-level GraphQL error throws', async () => {
    const fetchImpl = vi.fn(async () => jsonResponse({ errors: [{ message: 'Too many changes' }] }));
    await expect(push([change(1)], { url: URL_, token, fetchImpl })).rejects.toThrow('Too many changes');
  });
});

describe('pushUntilSettled', () => {
  test('resends RETRY changes unchanged (same ids and timestamps) after 1 s, 2 s … backoff', async () => {
    const changes = [change(1), change(2), change(3)];
    let contended = 2;
    const { calls, fetchImpl } = fakeServer((input) => {
      if (input.id === changes[1].id && contended > 0) {
        contended--;
        return ['RETRY', 'CONTENTION'];
      }
      return ['ACCEPTED', null];
    });
    const waits: number[] = [];
    const onPending = vi.fn();
    const settled = await pushUntilSettled(changes, {
      url: URL_,
      token,
      fetchImpl,
      wait: async (ms) => void waits.push(ms),
      onPending,
    });
    expect(waits).toEqual([1000, 2000]);
    expect(calls.map((c) => c.map((x) => x.id))).toEqual([
      changes.map((c) => c.id),
      [changes[1].id, changes[2].id],
      [changes[1].id, changes[2].id],
    ]);
    expect(calls[2][0]).toEqual(calls[0][1]); // byte-for-byte the same change
    expect(settled.accepted.map((c) => c.id)).toEqual(changes.map((c) => c.id));
    expect(settled.pending).toEqual([]);
    expect(onPending).toHaveBeenCalledTimes(2);
  });

  test('a network failure keeps every change and resends it', async () => {
    const fetchImpl = vi
      .fn()
      .mockRejectedValueOnce(new TypeError('Failed to fetch'))
      .mockResolvedValueOnce(jsonResponse({ data: { pushSync: [{ id: change(1).id, status: 'ACCEPTED', reason: null }] } }));
    const onPending = vi.fn();
    const settled = await pushUntilSettled([change(1)], { url: URL_, token, fetchImpl, wait: async () => {}, onPending });
    expect(settled.accepted).toHaveLength(1);
    expect(onPending.mock.calls[0][1]).toBeInstanceOf(SyncError);
  });

  test('stops resending once the page is closed, leaving the changes pending', async () => {
    const { fetchImpl } = fakeServer(() => ['RETRY', 'CONTENTION']);
    let open = true;
    const settled = await pushUntilSettled([change(1)], {
      url: URL_,
      token,
      fetchImpl,
      wait: async () => {
        open = false;
      },
      isActive: () => open,
    });
    expect(settled.pending).toEqual([change(1)]);
    expect(fetchImpl).toHaveBeenCalledTimes(1);
  });

  test('a signed-out caller throws instead of retrying forever', async () => {
    const fetchImpl = vi.fn(async () => new Response('', { status: 401 }));
    await expect(
      pushUntilSettled([change(1)], { url: URL_, token, fetchImpl, wait: async () => {} }),
    ).rejects.toMatchObject({ kind: 'unauthenticated' });
  });

  test('backoff caps at 30 s', () => {
    expect([0, 1, 2, 3, 4, 5, 9].map(retryDelayMs)).toEqual([1000, 2000, 4000, 8000, 16000, 30000, 30000]);
  });
});
