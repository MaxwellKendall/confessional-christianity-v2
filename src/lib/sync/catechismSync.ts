// The web's catechism sync session (TKL-1192). Every edit pulls first, builds
// its changes from what the server holds now, shows them at once (the
// optimistic view), then pushes them until each is ACCEPTED or REJECTED.
// Edits run one at a time so their changes reach the server in order.
// A REJECTED change is reported in plain words and the view reloads from the
// server, so nothing is lost silently; RETRY and network failures keep the
// changes on the page and resend them with backoff while it is open.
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

const defaultNewId = () => crypto.randomUUID().toLowerCase();

export class CatechismSync {
  private rows: CatechismRows | null = null;
  private queue: Promise<unknown> = Promise.resolve();
  private wake: (() => void) | null = null;
  private readonly opts: CatechismSyncOptions;
  /** Changes not yet ACCEPTED or REJECTED (for a leave-page warning). */
  unsent = 0;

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
    this.rows = Object.fromEntries(pulled) as CatechismRows;
    return buildCatechismModel(this.rows);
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

    this.unsent += changes.length;
    let settled;
    try {
      settled = await pushUntilSettled(changes, {
        url: this.opts.url,
        token: this.opts.token,
        fetchImpl: this.opts.fetchImpl,
        wait: this.opts.wait ?? this.wait,
        isActive: this.opts.isActive,
        onPending: (pending, error) =>
          hooks.onPending?.(
            error
              ? `Couldn't save ${plan.what}. It's kept on this page and will be sent again.`
              : `Saving ${plan.what} is taking a moment. It's kept on this page and will be sent again.`,
          ),
      });
    } finally {
      this.unsent -= changes.length;
    }

    if (settled.rejected.length === 0) {
      return { model: optimistic, changes, rejected: [], pending: settled.pending, message: null };
    }
    const message = rejectionMessage(plan.what, settled.rejected[0].reason, plan.removing);
    let truth = optimistic;
    try {
      truth = await this.load(); // show what the server holds, not what was refused
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') throw err;
    }
    return { model: truth, changes, rejected: settled.rejected, pending: settled.pending, message };
  }
}
