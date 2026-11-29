import { readFileSync } from 'node:fs';
import { describe, expect, test } from 'vitest';

const review = readFileSync('ios/App/Sources/LordsDay/ReviewView.swift', 'utf8');
const tab = readFileSync('ios/App/Sources/LordsDay/LordsDayTabView.swift', 'utf8');
const batch = readFileSync('ios/App/Sources/LordsDay/BatchImportView.swift', 'utf8');

// TKL-1104: discarding an empty review must not spend the first-keep notification offer.
describe('first sermon reminder offer', () => {
  test('discard and keep report different outcomes after a successful action', () => {
    expect(review).toMatch(/var onFinish: \(Outcome\) -> Void/);
    expect(review).toMatch(/try model\.discard\(\)\s+onFinish\(\.discarded\)/);
    expect(review).toMatch(/try model\.finish\(\)\s+onFinish\(\.kept\)/);
  });

  test('either outcome dismisses the review, and only keeping a real sermon offers reminders', () => {
    const start = tab.indexOf('ReviewView(model: model');
    const handler = tab.slice(start, tab.indexOf('onReopenCapture', start));
    expect(handler).toMatch(/onFinish: \{ outcome in/);
    expect(handler).toMatch(/review = nil/);
    expect(handler).toMatch(/openAfterReview = outcome == \.kept && !model\.isSample \? model\.noteId : nil/);
    expect(handler).toMatch(/ReminderScheduler\.shared\.refresh\(in: context, keptSermon: outcome == \.kept && !model\.isSample\)/);
    expect(handler).not.toMatch(/keptSermon: true/);
  });

  test('batch review counts discards separately and only forwards actual keeps', () => {
    expect(batch).toMatch(/case \.discarded:\s+discarded\.insert\(review\.noteId\)\s+case \.kept:\s+kept\.insert\(review\.noteId\)\s+onKeep\(\)/);
  });
});
