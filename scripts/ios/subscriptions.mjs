#!/usr/bin/env node
// npm run subscriptions [-- --dry-run]: appstore/subscriptions.json (Plus) against App Store Connect, through the
// shared @studio/appstore command vendored from studio-platform (TKL-1180). The ASC_* key comes from
// ~/dev/.secrets.env; a variable already in the environment wins.
import { homedir } from 'node:os';
import { join } from 'node:path';
import { loadEnvFile, runSubscriptions } from '../../packages/studio-appstore/src/run.mjs';

loadEnvFile(join(homedir(), 'dev/.secrets.env'));
process.exitCode = (await runSubscriptions({ bundleId: 'com.confessionalchristianity.app' })).code;
