// pushSync from the browser (infra/SYNC.md "Push and pull", TKL-1192). Changes
// go up to 20 per call, in order. ACCEPTED and REJECTED leave the queue
// (REJECTED is reported so nothing is lost silently); RETRY keeps the change,
// and every change after it, with their original ids and timestamps, to be
// resent after a backoff while the page is open.
import { graphql, SyncError, type TokenProvider } from './client';

export const MAX_PUSH_BATCH = 20;

export interface SyncChange {
  /** Outbox UUID, unique per change. */
  id: string;
  table: string;
  row_id: string;
  child_id?: string | null;
  note_id?: string | null;
  /** UTC ISO 8601 with milliseconds. */
  updated_at: string;
  deleted_at?: string | null;
  /** A complete row snapshot as a JSON object string; omitted for a tombstone. */
  payload?: string | null;
}

export type PushReason = 'UNAUTHORIZED' | 'INVALID_INPUT' | 'CLOCK_SKEW' | 'CONTENTION';

export interface Rejection {
  change: SyncChange;
  reason: PushReason | null;
}

export interface PushOutcome {
  accepted: SyncChange[];
  rejected: Rejection[];
  /** Not applied yet: RETRY, and everything queued after it, in order. */
  retry: SyncChange[];
}

export interface PushOptions {
  url: string;
  token: TokenProvider;
  fetchImpl?: typeof fetch;
}

const PUSH_MUTATION = `mutation PushSync($changes: [SyncChangeInput!]!) {
  pushSync(changes: $changes) {
    id
    status
    reason
  }
}`;

interface PushResult {
  id: string;
  status: 'ACCEPTED' | 'REJECTED' | 'RETRY';
  reason: PushReason | null;
}

const toInput = (change: SyncChange) => {
  const input: Record<string, string> = {
    id: change.id.toLowerCase(),
    table: change.table,
    row_id: change.row_id.toLowerCase(),
    updated_at: change.updated_at,
  };
  if (change.child_id) input.child_id = change.child_id.toLowerCase();
  if (change.note_id) input.note_id = change.note_id.toLowerCase();
  if (change.deleted_at) input.deleted_at = change.deleted_at;
  else if (change.payload != null) input.payload = change.payload;
  return input;
};

/**
 * One pass over `changes`: batches of 20 in order. A RETRY stops the pass (the
 * server stops applying the batch at the contended change), so it and every
 * later change come back in `retry`. Request-level failures throw SyncError.
 */
export async function push(changes: SyncChange[], opts: PushOptions): Promise<PushOutcome> {
  const ctx = {
    url: opts.url,
    token: opts.token,
    fetchImpl: opts.fetchImpl ?? fetch,
    failure: 'Your change could not be saved',
  };
  const outcome: PushOutcome = { accepted: [], rejected: [], retry: [] };
  for (let offset = 0; offset < changes.length; offset += MAX_PUSH_BATCH) {
    const batch = changes.slice(offset, offset + MAX_PUSH_BATCH);
    const body = await graphql<{ pushSync?: PushResult[] | null }>(
      ctx,
      { changes: batch.map(toInput) },
      PUSH_MUTATION,
    );
    const results = body.data?.pushSync;
    if (!results) throw new SyncError('failed', 'Your change could not be saved.');
    const byId = new Map(results.map((r) => [r.id.toLowerCase(), r]));
    let sawRetry = false;
    for (const change of batch) {
      const result = byId.get(change.id.toLowerCase());
      if (sawRetry || !result || result.status === 'RETRY') {
        sawRetry = true;
        outcome.retry.push(change);
      } else if (result.status === 'ACCEPTED') {
        outcome.accepted.push(change);
      } else {
        outcome.rejected.push({ change, reason: result.reason });
      }
    }
    if (sawRetry) {
      outcome.retry.push(...changes.slice(offset + MAX_PUSH_BATCH));
      break;
    }
  }
  return outcome;
}

/** 1 s, 2 s, 4 s … capped at 30 s. */
export const retryDelayMs = (attempt: number) => Math.min(30_000, 1_000 * 2 ** Math.max(0, attempt));

export interface SettleOptions extends PushOptions {
  /** Waits before a resend; resolve early to retry now. */
  wait?: (ms: number) => Promise<void>;
  /** False once the page is closed or the person signed out: stop resending. */
  isActive?: () => boolean;
  /** Called before each wait with what is still unsent and why. */
  onPending?: (pending: SyncChange[], error: SyncError | null) => void;
}

export interface SettleOutcome {
  accepted: SyncChange[];
  rejected: Rejection[];
  /** Left unsent because the page went inactive. */
  pending: SyncChange[];
}

const defaultWait = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/**
 * Pushes until every change is ACCEPTED or REJECTED. RETRY results and
 * network failures keep the unsent changes and resend them, unchanged, with
 * backoff, for as long as `isActive()` holds. A signed-out caller throws.
 */
export async function pushUntilSettled(changes: SyncChange[], opts: SettleOptions): Promise<SettleOutcome> {
  const wait = opts.wait ?? defaultWait;
  const isActive = opts.isActive ?? (() => true);
  const settled: SettleOutcome = { accepted: [], rejected: [], pending: [] };
  let queue = changes;
  for (let attempt = 0; queue.length > 0; attempt++) {
    let error: SyncError | null = null;
    try {
      const outcome = await push(queue, opts);
      settled.accepted.push(...outcome.accepted);
      settled.rejected.push(...outcome.rejected);
      queue = outcome.retry;
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') throw err;
      error = err instanceof SyncError ? err : new SyncError('failed', 'Your change could not be saved.');
    }
    if (queue.length === 0) break;
    if (!isActive()) break;
    opts.onPending?.(queue, error);
    await wait(retryDelayMs(attempt));
    if (!isActive()) break;
  }
  settled.pending = queue;
  return settled;
}
