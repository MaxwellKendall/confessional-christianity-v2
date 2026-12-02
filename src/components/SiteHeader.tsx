import { publicCognitoConfig } from '@/lib/account/config';

import { SiteHeaderClient } from './SiteHeaderClient';

// The site header (TKL-1208). Without account config it is always the
// signed-out header; with it, the browser shows the signed-in nav when this
// browser holds a session. The markup is SiteHeaderView.
export function SiteHeader() {
  return <SiteHeaderClient config={publicCognitoConfig()} />;
}
