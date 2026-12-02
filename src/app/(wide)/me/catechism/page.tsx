import type { Metadata } from 'next';
import { Suspense } from 'react';

import { CatechismClient } from '@/components/catechism/CatechismClient';
import { publicCognitoConfig } from '@/lib/account/config';
import { publicSyncUrl } from '@/lib/sync/config';

// Signed-in catechism (TKL-1192). Only public config is read on the server;
// the person's children are pulled in the browser, straight from AppSync.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = {
  title: 'Catechism',
  description: 'Catechize your children, in step with the Confessional Christianity app.',
  robots: { index: false, follow: false },
};

export default function CatechismPage() {
  return (
    <Suspense>
      <CatechismClient config={publicCognitoConfig()} syncUrl={publicSyncUrl()} />
    </Suspense>
  );
}
