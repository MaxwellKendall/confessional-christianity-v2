import { readFileSync } from 'node:fs';
import { expect, it } from 'vitest';

it('gives reel cards the full viewport width while keeping the title in the top bar', () => {
  const reel = readFileSync(new URL('../../ios/App/Sources/LordsDay/LordsDayReelView.swift', import.meta.url), 'utf8');
  const page = reel.slice(reel.indexOf('private func page('), reel.indexOf('private func jump('));
  expect(page).toContain('showsBinding: false');
  expect(page).toContain('.padding(.top, safeInsets.top + 58)');
  expect(page).toContain('.padding(.bottom, max(safeInsets.bottom, 18))');
  expect(page).not.toMatch(/leading:|trailing:|\.horizontal/);
});
