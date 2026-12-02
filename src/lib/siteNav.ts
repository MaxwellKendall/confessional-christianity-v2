// Site header nav (TKL-1208). Signed out, the header is the original
// Library · Resources · Account. Signed in, it follows the approved TKL-1191
// prototype: Catechism · Lord's Day · Library · Resources, with the current
// section underlined, and an avatar linking /me where the left spacer was.
import type { AccountUser } from './account/machine';

export interface SiteNavLink {
  href: string;
  label: string;
  current: boolean;
}

/** Where Lord's Day points: /me until the sermon journal route lands (TKL-1193). */
export const LORDS_DAY_HREF = '/me';

const within = (pathname: string, base: string) =>
  pathname === base || pathname.startsWith(`${base}/`);

export const siteNavLinks = ({
  signedIn,
  pathname,
}: {
  signedIn: boolean;
  pathname: string;
}): SiteNavLink[] => {
  if (!signedIn) {
    // Unchanged from before TKL-1208: no section is marked current.
    return [
      { href: '/library', label: 'Library', current: false },
      { href: '/reflections', label: 'Resources', current: false },
      { href: '/account', label: 'Account', current: false },
    ];
  }
  return [
    { href: '/me/catechism', label: 'Catechism', current: within(pathname, '/me/catechism') },
    // Current on the journal's own routes once they exist, never on /me itself
    // (that is the avatar's page).
    { href: LORDS_DAY_HREF, label: "Lord's Day", current: LORDS_DAY_HREF !== '/me' && within(pathname, LORDS_DAY_HREF) },
    { href: '/library', label: 'Library', current: within(pathname, '/library') },
    { href: '/reflections', label: 'Resources', current: within(pathname, '/reflections') },
  ];
};

export const avatarInitial = (user: AccountUser): string =>
  (user.email ?? '').trim().charAt(0).toUpperCase();
