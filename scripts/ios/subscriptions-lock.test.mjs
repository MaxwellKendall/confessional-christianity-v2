// Real subscription writes serialize on one per-bundle lock on this Mac, across worktrees (TKL-1215).
// Each "worktree" here is a temp copy of the CLI and its lock with a mock @studio/appstore run.mjs that
// records every App Store Connect contact; HOME points at the temp dir, so the lock lives there too.
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { afterEach, describe, expect, it } from 'vitest';

const MOCK_RUN = `
import { appendFileSync, existsSync, writeFileSync } from 'node:fs';
export function loadEnvFile() {}
export async function runSubscriptions({ bundleId }) {
  const argv = process.argv.slice(2);
  const id = process.env.FACTORY_RUN_ID;
  appendFileSync(process.env.TEST_CONTACTS, id + (argv.includes('--dry-run') ? ' dry-run' : ' write') + ' ' + bundleId + '\\n');
  if (id === 'holder') {
    writeFileSync(process.env.TEST_READY, String(process.pid));
    while (!existsSync(process.env.TEST_RELEASE)) await new Promise((r) => setTimeout(r, 25));
  }
  return { code: 0 };
}
`;

const files = ['scripts/ios/subscriptions.mjs', 'scripts/ios/subscriptions-lock.py'];
let dir;
let holder;

afterEach(async () => {
  if (holder && holder.exitCode === null && holder.signalCode === null) {
    holder.kill('SIGKILL');
    await once(holder, 'close');
  }
  holder = undefined;
  if (dir) rmSync(dir, { recursive: true, force: true });
});

function worktree(name) {
  const root = join(dir, name);
  for (const file of files) {
    mkdirSync(join(root, file, '..'), { recursive: true });
    const source = new URL(`../../${file}`, import.meta.url);
    if (existsSync(source)) cpSync(source, join(root, file));
  }
  mkdirSync(join(root, 'packages/studio-appstore/src'), { recursive: true });
  writeFileSync(join(root, 'packages/studio-appstore/src/run.mjs'), MOCK_RUN);
  return root;
}

describe('npm run subscriptions write lock', () => {
  it('a second worktree exits before contacting App Store Connect, dry runs still work, and a retry succeeds after the holder exits', async () => {
    dir = mkdtempSync(join(tmpdir(), 'cc-subscriptions-lock-'));
    const contacts = join(dir, 'contacts');
    const ready = join(dir, 'ready');
    const release = join(dir, 'release');
    const env = { ...process.env, HOME: dir, TEST_CONTACTS: contacts, TEST_READY: ready, TEST_RELEASE: release };
    const [first, second] = [worktree('first'), worktree('second')];
    const cli = (root) => join(root, 'scripts/ios/subscriptions.mjs');

    holder = spawn('node', [cli(first)], { cwd: first, env: { ...env, FACTORY_RUN_ID: 'holder' }, stdio: ['ignore', 'ignore', 'pipe'] });
    let holderError = '';
    holder.stderr.setEncoding('utf8').on('data', (chunk) => { holderError += chunk; });
    const holderClosed = once(holder, 'close');
    for (let tries = 0; !existsSync(ready) && tries < 1200; tries++) await sleep(25);
    expect(existsSync(ready), `holder reached App Store Connect: ${holderError}`).toBe(true);

    const run = (id, ...args) => spawnSync('node', [cli(second), ...args], {
      cwd: second, env: { ...env, FACTORY_RUN_ID: id }, encoding: 'utf8', timeout: 30_000,
    });

    const lockFile = join(dir, 'dev/factory/state/locks/com.confessionalchristianity.app.subscriptions.lock');
    const holderPid = Number(readFileSync(ready, 'utf8'));
    expect(readFileSync(lockFile, 'utf8')).toBe(`holder (PID ${holderPid})\n`);

    for (const args of [[], ['--screenshots']]) {
      const contender = run('contender', ...args);
      expect(contender.status, contender.stderr).toBe(1);
      expect(contender.stderr).toMatch(/already running for com\.confessionalchristianity\.app: holder \(PID \d+\)/);
      expect(contender.stderr).toMatch(new RegExp(`Processes holding the lock:[\\s\\S]*\\b${holderPid}\\b`));
    }
    const preview = run('preview', '--dry-run');
    expect(preview.status, preview.stderr).toBe(0);
    expect(readFileSync(contacts, 'utf8')).toBe(
      'holder write com.confessionalchristianity.app\npreview dry-run com.confessionalchristianity.app\n',
    );

    writeFileSync(release, '');
    await holderClosed;
    expect(holder.exitCode).toBe(0);
    const retry = run('retry');
    expect(retry.status, retry.stderr).toBe(0);
    expect(readFileSync(contacts, 'utf8')).toMatch(/retry write com\.confessionalchristianity\.app\n$/);
  });

  it('a writer killed mid-run leaves no lock behind', async () => {
    dir = mkdtempSync(join(tmpdir(), 'cc-subscriptions-lock-'));
    const contacts = join(dir, 'contacts');
    const ready = join(dir, 'ready');
    const env = { ...process.env, HOME: dir, TEST_CONTACTS: contacts, TEST_READY: ready, TEST_RELEASE: join(dir, 'never') };
    const root = worktree('only');
    const cli = join(root, 'scripts/ios/subscriptions.mjs');
    holder = spawn('node', [cli], { cwd: root, env: { ...env, FACTORY_RUN_ID: 'holder' }, stdio: 'ignore' });
    const closed = once(holder, 'close');
    for (let tries = 0; !existsSync(ready) && tries < 1200; tries++) await sleep(25);
    expect(existsSync(ready)).toBe(true);
    process.kill(Number(readFileSync(ready, 'utf8')), 'SIGKILL');
    await closed;
    const next = spawnSync('node', [cli], { cwd: root, env: { ...env, FACTORY_RUN_ID: 'next' }, encoding: 'utf8', timeout: 30_000 });
    expect(next.status, next.stderr).toBe(0);
  });
});
