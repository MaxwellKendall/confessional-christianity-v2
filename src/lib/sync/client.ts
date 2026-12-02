// Read-only client for the AppSync sync store (infra/SYNC.md, TKL-1190).
// The browser calls AppSync directly with the signed-in person's Cognito ID
// token; there is no Next.js proxy. Writes (pushSync) come in later passes.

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

const PULL_QUERY = `query PullSync($table: String!, $after: String!, $limit: Int!) {
  pullSync(table: $table, after: $after, limit: $limit) {
    table
    id
    child_id
    note_id
    updated_at
    deleted_at
    payload
    change_id
  }
}`;

interface GraphQLEnvelope {
  data?: { pullSync?: SyncRecord[] | null } | null;
  errors?: Array<{ message?: string; errorType?: string }>;
}

const isUnauthorized = (body: GraphQLEnvelope | null) =>
  !!body?.errors?.some((e) => e.errorType === 'UnauthorizedException');

async function graphql(
  opts: Required<Pick<PullOptions, 'url' | 'token'>> & { fetchImpl: typeof fetch },
  variables: Record<string, unknown>,
): Promise<GraphQLEnvelope> {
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
        body: JSON.stringify({ query: PULL_QUERY, variables }),
      });
    } catch {
      throw new SyncError('failed', 'Could not reach your library. Check your connection.');
    }

    let body: GraphQLEnvelope | null = null;
    try {
      body = (await response.json()) as GraphQLEnvelope;
    } catch {
      body = null;
    }

    // An expired or revoked token: refresh once, then give up (no loop).
    if (response.status === 401 || (response.ok && isUnauthorized(body))) {
      if (attempt === 0) continue;
      throw new SyncError('unauthenticated', 'Your sign-in has expired. Sign in again.');
    }
    if (!response.ok) {
      throw new SyncError('failed', `Your library could not be loaded (${response.status}).`);
    }
    if (!body || (body.errors && body.errors.length > 0)) {
      throw new SyncError('failed', body?.errors?.[0]?.message || 'Your library could not be loaded.');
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
    const body = await graphql(ctx, { table, after, limit });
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
