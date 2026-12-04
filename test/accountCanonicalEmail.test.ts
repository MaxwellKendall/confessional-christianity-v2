// TKL-1239: one Gmail mailbox, one account. The vectors are studio-platform's testdata/canonical-email.json,
// copied; the pool refuses a non-canonical Gmail sign-up, so the web form must send the canonical form.
import { readFileSync } from 'node:fs';
import { describe, expect, test } from 'vitest';
import { canonicalEmail } from '@studio/auth/email';
import { accountReducer, normalizeEmail } from '@/lib/account/machine';

const vectors = JSON.parse(readFileSync(new URL('./fixtures/canonical-email.json', import.meta.url), 'utf8')) as {
  canonical: [string, string][];
  sameIdentity: string[][];
  differentIdentities: string[][];
};

describe('canonical email (TKL-1239)', () => {
  test.each(vectors.canonical)('vendored canonicalEmail(%s) = %s', (raw, want) => {
    expect(canonicalEmail(raw)).toBe(want);
  });

  test('normalizeEmail folds every form of one Gmail mailbox to one address', () => {
    for (const group of vectors.sameIdentity) {
      expect(new Set(group.map(normalizeEmail)).size).toBe(1);
    }
    expect(normalizeEmail(' Maxwell.N.Kendall+notes@googlemail.com ')).toBe('maxwellnkendall@gmail.com');
  });

  test('the sign-in form sends the canonical Gmail address to Cognito', () => {
    const guest = { phase: { kind: 'guest' as const }, error: null };
    const next = accountReducer(guest as never, { type: 'requestCode', email: 'maxwell.n.kendall@gmail.com' });
    expect(next.phase).toEqual({ kind: 'sendingCode', email: 'maxwellnkendall@gmail.com' });
  });

  test('normalizeEmail keeps dotted and undotted addresses at other domains apart', () => {
    for (const group of vectors.differentIdentities) {
      expect(new Set(group.map(normalizeEmail)).size).toBe(group.length);
    }
  });
});
