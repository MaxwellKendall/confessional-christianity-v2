'use client';

// Picks the header variant in the browser (TKL-1208): the session lives in
// localStorage, so the server always renders the signed-out header and this
// swaps in the signed-in one after mount, and again whenever this tab signs in
// or out (SESSION_CHANGE_EVENT) or another tab does (`storage`).
import { usePathname } from 'next/navigation';
import { useEffect, useState } from 'react';

import { SESSION_CHANGE_EVENT, storedUser } from '@/lib/account/cognitoClient';
import type { PublicCognitoConfig } from '@/lib/account/config';
import type { AccountUser } from '@/lib/account/machine';

import { SiteHeaderView } from './SiteHeaderView';

export function SiteHeaderClient({ config }: { config: PublicCognitoConfig | null }) {
  const pathname = usePathname() ?? '/';
  const [user, setUser] = useState<AccountUser | null>(null);

  useEffect(() => {
    if (!config) return;
    const read = () => setUser(storedUser(config));
    read();
    window.addEventListener(SESSION_CHANGE_EVENT, read);
    window.addEventListener('storage', read);
    return () => {
      window.removeEventListener(SESSION_CHANGE_EVENT, read);
      window.removeEventListener('storage', read);
    };
  }, [config]);

  return <SiteHeaderView user={user} pathname={pathname} />;
}
