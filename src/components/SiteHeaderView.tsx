import Link from 'next/link';

import type { AccountUser } from '@/lib/account/machine';
import { avatarInitial, siteNavLinks } from '@/lib/siteNav';

import { SearchIcon } from './SearchIcon';

// Primary nav: wordmark, small-caps text links, search icon. Signed out it is
// Library · Resources · Account with a spacer left of the wordmark. Signed in
// (TKL-1208, prototype TKL-1191) the spacer becomes an avatar linking /me with
// a gilt synced dot, and the nav reads Catechism · Lord's Day · Library ·
// Resources with the current section underlined. Sized for the phone frame at
// the base scale, stepping up with the full-bleed shell on wider screens.
export function SiteHeaderView({ user, pathname }: { user: AccountUser | null; pathname: string }) {
  return (
    <header className="border-b border-line px-5 pt-4 pb-3.5 text-center sm:px-10 sm:pt-6 sm:pb-5">
      <div className="flex items-center justify-between">
        {user ? (
          <Link
            href="/me"
            aria-label="Your page"
            className="relative grid h-[28px] w-[28px] place-items-center rounded-full border border-line bg-fill font-ui text-[12px] font-semibold text-ink-2 no-underline"
          >
            {avatarInitial(user)}
            <span
              aria-hidden="true"
              className="absolute -right-px -bottom-px h-[9px] w-[9px] rounded-full border-2 border-paper bg-gilt"
            />
          </Link>
        ) : (
          // spacer balancing the search icon so the wordmark stays centered
          <span className="w-[22px]" aria-hidden="true" />
        )}
        <Link
          href="/"
          className="site-wordmark text-ink no-underline"
        >
          Confessional Christianity
        </Link>
        <Link href="/search" aria-label="Search" className="p-1 text-ink">
          <SearchIcon />
        </Link>
      </div>
      {user ? (
        <nav className="mt-3 flex justify-center gap-[20px] label-caps text-[9.5px] tracking-[0.1em] text-ink-3 sm:mt-4 sm:gap-9 sm:text-[11.5px]">
          {siteNavLinks({ signedIn: true, pathname }).map((link) => (
            <Link
              key={link.label}
              href={link.href}
              aria-current={link.current ? 'page' : undefined}
              className={`border-b pb-[3px] no-underline ${
                link.current ? 'border-ink text-ink' : 'border-transparent text-ink-3'
              }`}
            >
              {link.label}
            </Link>
          ))}
        </nav>
      ) : (
        <nav className="mt-3 flex justify-center gap-[22px] label-caps text-[9.5px] tracking-[0.1em] text-ink-3 sm:mt-4 sm:gap-9 sm:text-[11.5px]">
          <Link href="/library" className="text-ink no-underline">Library</Link>
          <Link href="/reflections" className="text-ink-3 no-underline">Resources</Link>
          <Link href="/account" className="text-ink-3 no-underline">Account</Link>
        </nav>
      )}
    </header>
  );
}
