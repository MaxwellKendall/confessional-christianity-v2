import type { Metadata } from 'next';

import { MeClient } from '@/components/MeClient';
import { publicCognitoConfig } from '@/lib/account/config';
import { publicSyncUrl } from '@/lib/sync/config';

// Only public config is read on the server; the person's own data is fetched
// in the browser, straight from AppSync, and never server-rendered or cached.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Your library',
  description: 'Your children and kept sermons from the Confessional Christianity app.',
  robots: { index: false, follow: false },
};

export default function MePage() {
  return <MeClient config={publicCognitoConfig()} syncUrl={publicSyncUrl()} />;
}
