// Plus is sold through the shared @studio/appstore package (TKL-1180), vendored from studio-platform.
// A hand edit to the copy fails here: change it upstream and re-vendor.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { checkVendored } from '../../packages/studio-appstore/src/vendored.mjs';
import { assertSubscriptions } from '../../packages/studio-appstore/src/subscriptions.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const read = (path) => readFileSync(`${root}${path}`, 'utf8');

describe('subscriptions as code', () => {
  it('packages/studio-appstore matches its VENDORED.json', () => {
    expect(checkVendored(`${root}packages/studio-appstore`)).toEqual({ ok: true, changed: [], missing: [], extra: [] });
  });

  it('appstore/subscriptions.json passes the shared checks', () => {
    expect(() => assertSubscriptions(JSON.parse(read('appstore/subscriptions.json')))).not.toThrow();
  });

  it('npm run subscriptions runs the shared command for the app bundle id', () => {
    expect(JSON.parse(read('package.json')).scripts.subscriptions).toBe('node scripts/ios/subscriptions.mjs');
    const cli = read('scripts/ios/subscriptions.mjs');
    const bundleId = read('ios/App/project.yml').match(/PRODUCT_BUNDLE_IDENTIFIER:\s*(com\.confessionalchristianity\.app)\s*$/m)?.[1];
    expect(bundleId).toBe('com.confessionalchristianity.app');
    expect(cli).toContain(`bundleId: '${bundleId}'`);
    expect(cli).toMatch(/runSubscriptions\(/);
  });

  it('no script imports barbrabell by path', () => {
    expect(read('scripts/ios/subscriptions.mjs')).not.toMatch(/ai-coach-app/);
  });
});
