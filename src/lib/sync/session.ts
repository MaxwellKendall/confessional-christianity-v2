// ID tokens for sync calls from the browser's stored /account session
// (src/lib/account/cognitoClient.ts). A forced refresh marks the stored
// session expired, so restoreSession trades its refresh token with Cognito
// for new tokens, exactly as on page load. No token handling is changed.
import {
  loadSession,
  restoreSession,
  saveSession,
  type CognitoStorage,
} from '@/lib/account/cognitoClient';
import type { PublicCognitoConfig } from '@/lib/account/config';

import type { TokenProvider } from './client';

export const sessionTokenProvider =
  (
    config: PublicCognitoConfig,
    storage: CognitoStorage = window.localStorage,
    fetchImpl: typeof fetch = fetch,
  ): TokenProvider =>
  async (forceRefresh) => {
    if (forceRefresh) {
      const existing = loadSession(config, storage);
      if (!existing) return null;
      saveSession(config, { ...existing, expiresAt: 0 }, storage);
    }
    const restored = await restoreSession(config, storage, fetchImpl);
    return restored?.tokens.idToken ?? null;
  };
