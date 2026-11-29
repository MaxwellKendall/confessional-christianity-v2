import { readFileSync } from 'node:fs';
import { describe, expect, test } from 'vitest';

const review = readFileSync('ios/App/Sources/LordsDay/ReviewView.swift', 'utf8');
const tab = readFileSync('ios/App/Sources/LordsDay/LordsDayTabView.swift', 'utf8');
const batch = readFileSync('ios/App/Sources/LordsDay/BatchImportView.swift', 'utf8');

describe('first sermon reminder offer', () => {
  test('discard and keep report different outcomes after a successful action', () => {
    expect(review).toMatch(/try model\.discard\(\)\s+onFinish\(\.discarded\)/);
    expect(review).toMatch(/try model\.finish\(\)\s+onFinish\(\.kept\)/);
  });

  test('either outcome dismisses the review, and only keeping requests the offer', () => {
    const handler = tab.slice(tab.indexOf('ReviewView(model:'), tab.indexOf('.fullScreenCover(item: $reelStart'));
    expect(handler).toMatch(/onFinish: \{ outcome in\s+review = nil\s+if outcome == \.kept \{\s+ReminderScheduler\.shared\.refresh\(in: context, keptSermon: true\)/);
  });

  test('batch review counts discards separately and only forwards actual keeps', () => {
    expect(batch).toMatch(/case \.discarded:\s+discarded\.insert\(review\.noteId\)\s+case \.kept:\s+kept\.insert\(review\.noteId\)\s+onKeep\(\)/);
  });
});
