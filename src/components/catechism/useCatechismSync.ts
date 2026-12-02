'use client';

// The signed-in catechism screens' sync state (TKL-1192): restore the /account
// session, pull the person's children, and run edits through CatechismSync so
// each one pulls first, shows at once, and is pushed until the server answers.
// The session is shared by every catechism screen and lives as long as the
// page, so an edit still being sent survives moving between screens.
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';

import { restoreSession } from '@/lib/account/cognitoClient';
import type { PublicCognitoConfig } from '@/lib/account/config';
import { EditError, type CatechismModel } from '@/lib/sync/catechism';
import { CatechismSync, sharedCatechismSync, type EditPlan } from '@/lib/sync/catechismSync';
import { SyncError } from '@/lib/sync/client';
import { sessionTokenProvider } from '@/lib/sync/session';

export type Phase =
  | { kind: 'unavailable' }
  | { kind: 'loading' }
  | { kind: 'signedOut' }
  | { kind: 'error'; message: string }
  | { kind: 'ready' };

export type Notice =
  | { kind: 'pending'; message: string }
  | { kind: 'rejected'; message: string }
  | { kind: 'failed'; message: string };

export type SaveStatus = 'synced' | 'saving';

export interface EditResult {
  ok: boolean;
  /** For an edit refused before sending (a duplicate name): show it in the form. */
  formError?: string;
}

export function useCatechismSync(config: PublicCognitoConfig | null, syncUrl: string | null) {
  const [phase, setPhase] = useState<Phase>(config && syncUrl ? { kind: 'loading' } : { kind: 'unavailable' });
  const [model, setModel] = useState<CatechismModel | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [saving, setSaving] = useState(0);
  const active = useRef(true);

  // Made in the browser only: on the server there is no page to outlive, and no person.
  const sync = useMemo(
    () => (config && syncUrl && typeof window !== 'undefined' ? catechismSyncFor(config, syncUrl) : null),
    [config, syncUrl],
  );

  // Notices and outcomes reach whichever screen is showing, including edits
  // started on a screen the person has since left.
  useEffect(() => {
    if (!sync) return;
    if (sync.pendingNotice) setNotice({ kind: 'pending', message: sync.pendingNotice });
    return sync.subscribe((event) => {
      if (event.kind === 'pending') {
        setNotice({ kind: 'pending', message: event.message });
        return;
      }
      setModel(event.model);
      setNotice(event.message ? { kind: 'rejected', message: event.message } : null);
    });
  }, [sync]);

  const load = useCallback(async () => {
    if (!config || !sync) return;
    setPhase({ kind: 'loading' });
    if (!(await restoreSession(config))) {
      setPhase({ kind: 'signedOut' });
      return;
    }
    try {
      setModel(await sync.load());
      setPhase({ kind: 'ready' });
    } catch (err) {
      if (err instanceof SyncError && err.kind === 'unauthenticated') setPhase({ kind: 'signedOut' });
      else setPhase({ kind: 'error', message: err instanceof Error ? err.message : 'Your children could not be loaded.' });
    }
  }, [config, sync]);

  useEffect(() => {
    active.current = true;
    void load();
    return () => {
      active.current = false;
    };
  }, [load]);

  const edit = useCallback(
    async (plan: EditPlan, onDone?: (model: CatechismModel) => void): Promise<EditResult> => {
      if (!sync) return { ok: false };
      setSaving((n) => n + 1);
      setNotice(null);
      try {
        const outcome = await sync.edit(plan, {
          onOptimistic: (m) => {
            setModel(m);
            onDone?.(m);
          },
        });
        // The model and notice arrive through the subscription above.
        return { ok: !outcome.message };
      } catch (err) {
        if (err instanceof EditError) return { ok: false, formError: err.message };
        if (err instanceof SyncError && err.kind === 'unauthenticated') {
          if (active.current) setPhase({ kind: 'signedOut' });
          return { ok: false };
        }
        // The pull before the edit failed: nothing was sent or changed.
        setNotice({
          kind: 'failed',
          message: `Couldn't reach your account, so ${plan.what} wasn't changed. Check your connection and try again.`,
        });
        return { ok: false };
      } finally {
        setSaving((n) => n - 1);
      }
    },
    [sync],
  );

  const retryNow = useCallback(() => sync?.retryNow(), [sync]);
  const status: SaveStatus = saving > 0 || notice?.kind === 'pending' ? 'saving' : 'synced';
  return { phase, model, notice, status, load, edit, retryNow, dismissNotice: () => setNotice(null) };
}

/**
 * The page's catechism sync session for this account and endpoint. It keeps
 * resending while the page is open, whichever screen is showing, and asks
 * before the page closes with changes unsent, so nothing is lost silently.
 */
function catechismSyncFor(config: PublicCognitoConfig, syncUrl: string): CatechismSync {
  return sharedCatechismSync(`${syncUrl}|${config.clientId}`, () => {
    const sync = new CatechismSync({
      url: syncUrl,
      // Built per call: the browser's localStorage doesn't exist while the page renders on the server.
      token: (forceRefresh) => sessionTokenProvider(config)(forceRefresh),
    });
    window.addEventListener('beforeunload', (event) => {
      if (sync.unsent > 0) event.preventDefault();
    });
    return sync;
  });
}
