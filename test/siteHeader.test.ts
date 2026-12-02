// TKL-1208: the site header for a signed-in person shows the /me avatar and
// Catechism · Lord's Day · Library · Resources with the current section
// marked, as in the approved TKL-1191 prototype. Signed out (or with no
// account config) it stays Library · Resources · Account, unchanged.
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, test, vi } from 'vitest';

import { clearSession, saveSession, SESSION_CHANGE_EVENT, storedUser } from '@/lib/account/cognitoClient';
import { SiteHeaderView } from '@/components/SiteHeaderView';
import { avatarInitial, LORDS_DAY_HREF, siteNavLinks } from '@/lib/siteNav';

const user = { sub: 'abc', email: 'maxwell@example.com' };

const render = (props: React.ComponentProps<typeof SiteHeaderView>) =>
  renderToStaticMarkup(React.createElement(SiteHeaderView, props));

const navLinks = (html: string) =>
  [...html.matchAll(/<nav[^>]*>(.*)<\/nav>/g)][0][1]
    .split('</a>')
    .filter(Boolean)
    .map((a) => ({
      href: /href="([^"]+)"/.exec(a)?.[1],
      label: a.replace(/<[^>]+>/g, '').replace(/&#x27;|&#39;/g, "'"),
      current: a.includes('aria-current="page"'),
    }));

describe('siteNavLinks', () => {
  test('signed out: Library · Resources · Account, nothing marked current', () => {
    for (const pathname of ['/', '/library', '/reflections', '/account', '/me/catechism']) {
      expect(siteNavLinks({ signedIn: false, pathname })).toEqual([
        { href: '/library', label: 'Library', current: false },
        { href: '/reflections', label: 'Resources', current: false },
        { href: '/account', label: 'Account', current: false },
      ]);
    }
  });

  test('signed in: Catechism · Lord\'s Day · Library · Resources', () => {
    expect(siteNavLinks({ signedIn: true, pathname: '/' }).map(({ href, label }) => [href, label])).toEqual([
      ['/me/catechism', 'Catechism'],
      [LORDS_DAY_HREF, "Lord's Day"],
      ['/library', 'Library'],
      ['/reflections', 'Resources'],
    ]);
  });

  test('Lord\'s Day goes to /me until the journal route lands (TKL-1193)', () => {
    expect(LORDS_DAY_HREF).toBe('/me');
  });

  const current = (pathname: string) =>
    siteNavLinks({ signedIn: true, pathname }).filter((l) => l.current).map((l) => l.label);

  test.each([
    ['/me/catechism', ['Catechism']],
    ['/me/catechism/', ['Catechism']],
    ['/me/catechism/child-1', ['Catechism']],
    ['/library', ['Library']],
    ['/library/westminster-confession-of-faith', ['Library']],
    ['/reflections', ['Resources']],
    ['/reflections/some-essay', ['Resources']],
    ['/', []],
    ['/me', []],
    ['/search', []],
    ['/me/catechismx', []],
    ['/libraryx', []],
  ])('signed in on %s marks %j current', (pathname, expected) => {
    expect(current(pathname)).toEqual(expected);
  });
});

describe('avatarInitial', () => {
  test('first letter of the email, uppercased', () => {
    expect(avatarInitial(user)).toBe('M');
    expect(avatarInitial({ sub: 'x', email: '  zoe@example.com' })).toBe('Z');
  });
  test('no email: empty', () => {
    expect(avatarInitial({ sub: 'x', email: null })).toBe('');
  });
});

describe('SiteHeaderView', () => {
  test('signed out renders today\'s header exactly: spacer, Library · Resources · Account', () => {
    const html = render({ user: null, pathname: '/me/catechism' });
    expect(navLinks(html)).toEqual([
      { href: '/library', label: 'Library', current: false },
      { href: '/reflections', label: 'Resources', current: false },
      { href: '/account', label: 'Account', current: false },
    ]);
    expect(html).not.toContain('href="/me"');
    expect(html).toContain('<span class="w-[22px]" aria-hidden="true"></span>');
    // Today's styling: Library in ink, the rest in ink-3.
    expect(html).toContain('<a class="text-ink no-underline" href="/library">Library</a>');
    expect(html).toContain('<a class="text-ink-3 no-underline" href="/reflections">Resources</a>');
    expect(html).toContain('<a class="text-ink-3 no-underline" href="/account">Account</a>');
  });

  test('signed in on /me/catechism: avatar to /me and Catechism current', () => {
    const html = render({ user, pathname: '/me/catechism' });
    expect(navLinks(html)).toEqual([
      { href: '/me/catechism', label: 'Catechism', current: true },
      { href: '/me', label: "Lord's Day", current: false },
      { href: '/library', label: 'Library', current: false },
      { href: '/reflections', label: 'Resources', current: false },
    ]);
    const avatar = /<a [^>]*aria-label="Your page"[^>]*>(M)<span[^>]*bg-gilt/.exec(html);
    expect(avatar?.[0]).toContain('href="/me"');
    expect(html).not.toContain('href="/account"');
  });

  test('signed in on a child\'s session keeps Catechism current', () => {
    const html = render({ user, pathname: '/me/catechism/abc' });
    expect(navLinks(html).filter((l) => l.current).map((l) => l.label)).toEqual(['Catechism']);
  });

  test('wordmark and search are unchanged in both variants', () => {
    for (const u of [null, user]) {
      const html = render({ user: u, pathname: '/' });
      expect(html).toContain('href="/"');
      expect(html).toContain('Confessional Christianity');
      expect(html).toContain('href="/search"');
    }
  });
});

describe('header session (TKL-1208)', () => {
  const config = { userPoolId: 'us-east-1_abc', clientId: 'client', region: 'us-east-1' };
  const b64url = (obj: Record<string, unknown>) => Buffer.from(JSON.stringify(obj)).toString('base64url');
  const jwt = (payload: Record<string, unknown>) => `${b64url({ alg: 'RS256' })}.${b64url(payload)}.sig`;
  const memory = () => {
    const store = new Map<string, string>();
    return {
      getItem: (k: string) => store.get(k) ?? null,
      setItem: (k: string, v: string) => void store.set(k, v),
      removeItem: (k: string) => void store.delete(k),
    };
  };

  test('storedUser: the stored session\'s person, or null when signed out or unconfigured', () => {
    const storage = memory();
    expect(storedUser(config, storage)).toBeNull();
    expect(storedUser(null, storage)).toBeNull();
    // An expired id token with a refresh token still counts as signed in for the header.
    saveSession(config, {
      idToken: jwt({ sub: 's-1', email: 'ann@example.com' }),
      accessToken: 'a',
      refreshToken: 'r',
      expiresAt: Date.now() - 10_000,
    }, storage);
    expect(storedUser(config, storage)).toEqual({ sub: 's-1', email: 'ann@example.com' });
    expect(storedUser(null, storage)).toBeNull();
    clearSession(config, storage);
    expect(storedUser(config, storage)).toBeNull();
  });

  test('saving or clearing a session tells the header in this tab', () => {
    const target = new EventTarget();
    const seen: string[] = [];
    target.addEventListener(SESSION_CHANGE_EVENT, () => seen.push('change'));
    vi.stubGlobal('window', target);
    try {
      const storage = memory();
      saveSession(config, { idToken: jwt({ sub: 's' }), accessToken: 'a', refreshToken: 'r', expiresAt: 0 }, storage);
      clearSession(config, storage);
    } finally {
      vi.unstubAllGlobals();
    }
    expect(seen).toEqual(['change', 'change']);
  });
});
