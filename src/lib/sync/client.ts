// Client for the AppSync sync store (infra/SYNC.md): pull (TKL-1190) and push
// (TKL-1192). The browser calls AppSync directly with the signed-in person's
// Cognito ID token; there is no Next.js proxy.

export type SyncTable =
  | 'children'
  | 'catechism_assignments'
  | 'catechism_pacing'
  | 'catechism_milestones'
  | 'lords_day_notes'
  | 'note_cards';

export interface SyncRecord {
  table: string;
  id: string;
  child_id: string | null;
  note_id: string | null;
  updated_at: string;
  deleted_at: string | null;
  payload: string | null;
  change_id: string;
  /** Whether the signed-in person owns the row's child or note (TKL-1192); only the owner may remove a child. */
  owned?: boolean | null;
}

/** Returns the current ID token; `forceRefresh` asks for a freshly refreshed one. */
export type TokenProvider = (forceRefresh: boolean) => Promise<string | null>;

export class SyncError extends Error {
  readonly kind: 'unauthenticated' | 'failed';

  constructor(kind: 'unauthenticated' | 'failed', message: string) {
    super(message);
    this.name = 'SyncError';
    this.kind = kind;
  }
}

export interface PullOptions {
  url: string;
  token: TokenProvider;
  fetchImpl?: typeof fetch;
  /** Rows per page; the server caps it at 100. */
  pageSize?: number;
}

export const MAX_PULL_PAGE_SIZE = 100;

export const PULL_QUERY = `query PullSync($table: String!, $after: String!, $limit: Int!) {
  pullSync(table: $table, after: $after, limit: $limit) {
    table
    id
    child_id
    note_id
    updated_at
    deleted_at
    payload
    change_id
    owned
  }
}`;

// The pull without `owned`, for an API deployed before it (prod until TKL-1146).
const LEGACY_PULL_QUERY = PULL_QUERY.replace(/\n\s*owned\b/, '');
let serverKnowsOwned = true;
const isOwnedUndefined = (err: unknown) =>
  err instanceof SyncError && /FieldUndefined/.test(err.message) && /'owned'/.test(err.message);

export interface GraphQLEnvelope<T = { pullSync?: SyncRecord[] | null }> {
  data?: T | null;
  errors?: Array<{ message?: string; errorType?: string }>;
}

const isUnauthorized = (body: GraphQLEnvelope<unknown> | null) =>
  !!body?.errors?.some((e) => e.errorType === 'UnauthorizedException');

export interface GraphQLContext {
  url: string;
  token: TokenProvider;
  fetchImpl: typeof fetch;
  /** What failed, for messages: "Your library could not be loaded", "Your change could not be saved". */
  failure?: string;
}

export async function graphql<T = { pullSync?: SyncRecord[] | null }>(
  opts: GraphQLContext,
  variables: Record<string, unknown>,
  query: string = PULL_QUERY,
): Promise<GraphQLEnvelope<T>> {
  const failure = opts.failure ?? 'Your library could not be loaded';
  for (let attempt = 0; attempt < 2; attempt++) {
    const token = await opts.token(attempt > 0);
    if (!token) throw new SyncError('unauthenticated', 'You are signed out.');

    let response: Response;
    // Called unbound: browsers throw "Illegal invocation" for window.fetch called as a method.
    const fetchImpl = opts.fetchImpl;
    try {
      response = await fetchImpl(opts.url, {
        method: 'POST',
        cache: 'no-store',
        headers: { 'Content-Type': 'application/json', Authorization: token },
        body: JSON.stringify({ query, variables }),
      });
    } catch {
      throw new SyncError('failed', 'Could not reach your library. Check your connection.');
    }

    let body: GraphQLEnvelope<T> | null = null;
    try {
      body = (await response.json()) as GraphQLEnvelope<T>;
    } catch {
      body = null;
    }

    // An expired or revoked token: refresh once, then give up (no loop).
    if (response.status === 401 || (response.ok && isUnauthorized(body))) {
      if (attempt === 0) continue;
      throw new SyncError('unauthenticated', 'Your sign-in has expired. Sign in again.');
    }
    if (!response.ok) {
      throw new SyncError('failed', `${failure} (${response.status}).`);
    }
    if (!body || (body.errors && body.errors.length > 0)) {
      throw new SyncError('failed', body?.errors?.[0]?.message || `${failure}.`);
    }
    return body;
  }
  throw new SyncError('unauthenticated', 'Your sign-in has expired. Sign in again.');
}

/**
 * Pages `pullSync` for one table from cursor "0", each page strictly after the
 * last `change_id`, until a page comes back shorter than requested. Returns the
 * newest revision of every row, tombstones included (decoders drop them).
 */
export async function pullAll(table: SyncTable, opts: PullOptions): Promise<SyncRecord[]> {
  const limit = Math.min(Math.max(1, opts.pageSize ?? MAX_PULL_PAGE_SIZE), MAX_PULL_PAGE_SIZE);
  const ctx = { url: opts.url, token: opts.token, fetchImpl: opts.fetchImpl ?? fetch };
  const byId = new Map<string, SyncRecord>();
  let after = '0';

  // Guard against a server that never shortens its pages.
  for (let pages = 0; pages < 10_000; pages++) {
    let body;
    try {
      body = await graphql(ctx, { table, after, limit }, serverKnowsOwned ? PULL_QUERY : LEGACY_PULL_QUERY);
    } catch (err) {
      // An API without `owned` yet: pull without it from now on (rows then carry no ownership).
      if (!serverKnowsOwned || !isOwnedUndefined(err)) throw err;
      serverKnowsOwned = false;
      body = await graphql(ctx, { table, after, limit }, LEGACY_PULL_QUERY);
    }
    const rows = body.data?.pullSync ?? [];
    for (const row of rows) {
      const key = row.id.toLowerCase();
      const prev = byId.get(key);
      if (!prev || BigInt(row.change_id) >= BigInt(prev.change_id)) byId.set(key, row);
    }
    if (rows.length < limit) break;
    after = rows[rows.length - 1].change_id;
  }
  return [...byId.values()];
}
