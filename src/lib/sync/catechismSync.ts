// The web's catechism sync session (TKL-1192). Every edit pulls first, builds
// its changes from what the server holds now, shows them at once (the
// optimistic view), then pushes them until each is ACCEPTED or REJECTED.
// Edits run one at a time so their changes reach the server in order.
// A REJECTED change is reported in plain words and the view reloads from the
// server, so nothing is lost silently; RETRY and network failures keep the
// changes on the page and resend them with backoff while it is open.
// One session is shared by every catechism screen (sharedCatechismSync), so an
// edit still being sent survives moving between screens: a new screen's pull
// shows it, and its subscribers hear the notice and how it ends.
import { pullAll, SyncError, type TokenProvider } from './client';
import {
  applyChanges,
  buildCatechismModel,
  CATECHISM_TABLES,
  rejectionMessage,
  type CatechismModel,
  type CatechismRows,
} from './catechism';
import { pushUntilSettled, type Rejection, type SyncChange } from './push';

export interface CatechismSyncOptions {
  url: string;
  token: TokenProvider;
  fetchImpl?: typeof fetch;
  now?: () => Date;
  newId?: () => string;
  /** Waits before resending; tests resolve it at once. */
  wait?: (ms: number) => Promise<void>;
  isActive?: () => boolean;
}

export interface EditPlan {
  /** Plain words naming what is changing, e.g. "Samuel's progress". */
  what: string;
  removing?: boolean;
  build: (model: CatechismModel, ctx: { now: Date; newId: () => string }) => SyncChange[];
}

export interface EditHooks {
  /** The view with this edit applied, before the server has answered. */
  onOptimistic?: (model: CatechismModel) => void;
  /** Some changes are still unsent and will be retried. */
  onPending?: (message: string) => void;
}

export interface EditOutcome {
  model: CatechismModel;
  changes: SyncChange[];
  rejected: Rejection[];
  /** Unsent because the page closed; normally empty. */
  pending: SyncChange[];
  /** Set when a change was refused: shown to the person. */
  message: string | null;
}

export type SyncEvent =
  /** Some changes are still unsent and will be resent. */
  | { kind: 'pending'; message: string }
  /** An edit was answered: the view to show, and a refusal's message (null when saved). */
  | { kind: 'settled'; model: CatechismModel; message: string | null };

const defaultNewId = () => crypto.randomUUID().toLowerCase();

export class CatechismSync {
  private rows: CatechismRows | null = null;
  private queue: Promise<unknown> = Promise.resolve();
  private wake: (() => void) | null = null;
  private readonly opts: CatechismSyncOptions;
  private readonly listeners = new Set<(event: SyncEvent) => void>();
  /** Changes not yet ACCEPTED or REJECTED: shown over every pull until answered. */
  private inFlight: SyncChange[] = [];
  /** The notice for changes still being resent, for a screen that mounts meanwhile. */
  pendingNotice: string | null = null;

  /** Changes not yet ACCEPTED or REJECTED (for a leave-page warning). */
  get unsent() {
    return this.inFlight.length;
  }

  constructor(opts: CatechismSyncOptions) {
    this.opts = opts;
  }

  /** Pulls every catechism table and rebuilds the view. */
  async load(): Promise<CatechismModel> {
    const pulled = await Promise.all(
      CATECHISM_TABLES.map(
        async (table) =>
          [table, await pullAll(table, { url: this.opts.url, token: this.opts.token, fetchImpl: this.opts.fetchImpl })] as const,
      ),
    );
    // Unsent changes are newer than anything pulled: show them on top.
    this.rows = applyChanges(Object.fromEntries(pulled) as CatechismRows, this.inFlight);
    return buildCatechismModel(this.rows);
  }

  /** Hears pending notices and settled edits, whichever screen started them. Returns an unsubscribe. */
  subscribe(listener: (event: SyncEvent) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private emit(event: SyncEvent) {
    this.pendingNotice = event.kind === 'pending' ? event.message : this.inFlight.length > 0 ? this.pendingNotice : null;
    for (const listener of this.listeners) listener(event);
  }

  /** Resends unsent changes now instead of after the backoff. */
  retryNow() {
    this.wake?.();
  }

  edit(plan: EditPlan, hooks: EditHooks = {}): Promise<EditOutcome> {
    const run = this.queue.then(() => this.runEdit(plan, hooks));
    this.queue = run.catch(() => undefined);
    return run;
  }

  private wait = (ms: number) =>
    new Promise<void>((resolve) => {
      const done = () => {
        clearTimeout(timer);
        this.wake = null;
        resolve();
      };
      const timer = setTimeout(done, ms);
      this.wake = done;
    });

  private async runEdit(plan: EditPlan, hooks: EditHooks): Promise<EditOutcome> {
    const model = await this.load(); // every edit pulls first
    const ctx = { now: (this.opts.now ?? (() => new Date()))(), newId: this.opts.newId ?? defaultNewId };
    const changes = plan.build(model, ctx);
    if (changes.length === 0) return { model, changes, rejected: [], pending: [], message: null };

    this.rows = applyChanges(this.rows!, changes);
    const optimistic = buildCatechismModel(this.rows);
    hooks.onOptimistic?.(optimistic);

    this.inFlight.push(...changes);
    let settled;
    try {
      settled = await pushUntilSettled(changes, {
        url: this.opts.url,
        token: this.opts.token,
        fetchImpl: this.opts.fetchImpl,
        wait: this.opts.wait ?? this.wait,
        isActive: this.opts.isActive,
        onPending: (pending, error) => {
          const message = error
            ? `Couldn't save ${plan.what}. It's kept on this page and will be sent again.`
            : `Saving ${plan.what} is taking a moment. It's kept on this page and will be sent again.`;
          hooks.onPending?.(message);
          this.emit({ kind: 'pending', message });
        },
      });
    } finally {
      this.inFlight = this.inFlight.filter((c) => !changes.includes(c));
    }

    if (settled.rejected.length === 0) {
      const model = buildCatechismModel(this.rows!);
      this.emit({ kind: 'settled', model, message: null });
      return { model, changes, rejected: [], pending: settled.pending, message: null };
    }
    const message = rejectionMessage(plan.what, settled.rejected[0].reason, plan.removing);
    let truth = optimistic;
    try {
      truth = await this.load(); // show what the server holds, not what was refused
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') throw err;
    }
    this.emit({ kind: 'settled', model: truth, message });
    return { model: truth, changes, rejected: settled.rejected, pending: settled.pending, message };
  }
}

const shared = new Map<string, CatechismSync>();

/**
 * The page's one session for `key` (the sync URL and the account's client),
 * made on first use. Every catechism screen uses it, so leaving a screen with
 * an edit still being sent doesn't drop the edit (client-side navigation fires
 * no beforeunload).
 */
export function sharedCatechismSync(key: string, make: () => CatechismSync): CatechismSync {
  let sync = shared.get(key);
  if (!sync) {
    sync = make();
    shared.set(key, sync);
  }
  return sync;
}
