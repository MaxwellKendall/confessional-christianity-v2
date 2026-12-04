import { readFileSync } from 'node:fs';
import { expect, test } from 'vitest';

// TKL-1236: Settings is a sheet with a drag indicator, so a downward pull must close
// it. `.refreshable` on its ScrollView takes that pull for a refresh instead.
const sources = new URL('../../ios/App/Sources/', import.meta.url);
const read = (path) => readFileSync(new URL(path, sources), 'utf8');

test('the Settings sheet has no pull-to-refresh, so pulling down closes it', () => {
  const settings = read('Settings/SettingsView.swift');
  expect(settings).toContain('.presentationDragIndicator(.visible)');
  expect(settings).not.toMatch(/^\s*\.refreshable\s*\{/m);
});

test('Settings syncs when it opens, so its last-synced line is current', () => {
  expect(read('Settings/SettingsView.swift')).toMatch(/\.task \{ await sync\.refresh\(\) \}/);
});

test('the tabs keep their pull-to-refresh', () => {
  for (const path of ['Home/TodayView.swift', 'Catechism/CatechismTabView.swift', 'LordsDay/LordsDayLandingView.swift']) {
    expect(read(path), path).toContain('.refreshable');
  }
});
