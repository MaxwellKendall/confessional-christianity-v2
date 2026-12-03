#!/usr/bin/env node
// npm run subscriptions [-- --dry-run]: appstore/subscriptions.json (Plus) against App Store Connect, through the
// shared @studio/appstore command vendored from studio-platform (TKL-1180). The ASC_* key comes from
// ~/dev/.secrets.env; a variable already in the environment wins.
// A real write first takes the per-bundle lock in subscriptions-lock.py, so two worktrees never write at once
// (TKL-1215); --dry-run and --help only read and skip it.
import { spawnSync } from 'node:child_process';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadEnvFile, runSubscriptions } from '../../packages/studio-appstore/src/run.mjs';

const app = { bundleId: 'com.confessionalchristianity.app' };
const argv = process.argv.slice(2);
const readOnly = argv.some((arg) => arg === '--dry-run' || arg === '--help' || arg === '-h');

if (!readOnly && process.env.SUBSCRIPTIONS_LOCK_PID !== String(process.pid)) {
  const lock = fileURLToPath(new URL('subscriptions-lock.py', import.meta.url));
  const run = spawnSync('python3', [lock, app.bundleId, fileURLToPath(import.meta.url), ...argv], { stdio: 'inherit' });
  if (run.error) console.error(run.error.message);
  process.exitCode = run.status ?? 1;
} else {
  loadEnvFile(join(homedir(), 'dev/.secrets.env'));
  process.exitCode = (await runSubscriptions({ ...app, argv })).code;
}
