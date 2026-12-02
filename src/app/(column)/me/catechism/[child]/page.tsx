import type { Metadata } from 'next';

import { SessionClient } from '@/components/catechism/SessionClient';
import { publicCognitoConfig } from '@/lib/account/config';
import { publicSyncUrl } from '@/lib/sync/config';

// One child's catechism session (TKL-1192), pulled in the browser.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Catechism',
  robots: { index: false, follow: false },
};

export default async function SessionPage({ params }: { params: Promise<{ child: string }> }) {
  const { child } = await params;
  return <SessionClient config={publicCognitoConfig()} syncUrl={publicSyncUrl()} childId={child} />;
}
