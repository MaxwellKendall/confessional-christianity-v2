import { existsSync, readFileSync } from 'fs';
import path from 'path';
import { describe, expect, test } from 'vitest';

import { proposeGroups, scoreGrouping, type GroupingPage } from '@/lib/lordsDay/grouping';
import type { SermonDetails } from '@/lib/lordsDay/cards';

// TKL-1107: batch import groups pages into sermons from each page's `sermon` event
// and photo time. The app's rule is DomainKit's SermonGrouping; this port scores the
// eval offline (no model call) from the recorded page events in grouping.json.

const blank: SermonDetails = { title: null, preacher: null, passage: null, church: null, serviceDate: null };
const page = (s: Partial<SermonDetails> = {}, takenAt: string | null = null): GroupingPage => ({
  takenAt,
  sermon: { ...blank, ...s },
});

describe('proposeGroups', () => {
  test('a heading change starts a new sermon; a page naming nothing continues it', () => {
    expect(proposeGroups([page({ title: 'Gospel Partnership' }), page(), page({ title: 'A Tale of Two Prayers' })])).toEqual([[0, 1], [2]]);
  });
  test('a date or passage change starts a new sermon', () => {
    expect(proposeGroups([page({ serviceDate: '2020-09-06' }), page({ serviceDate: '2020-09-20' })])).toEqual([[0], [1]]);
    expect(proposeGroups([page({ passage: 'Psalms 1' }), page({ passage: 'Malachi 1:2-5' })])).toEqual([[0], [1]]);
  });
  test('the same title in another case or punctuation continues it', () => {
    expect(proposeGroups([page({ title: 'Benediction' }), page({ title: 'benediction.' })])).toEqual([[0, 1]]);
  });
  test('a page naming a heading field the sermon lacked, matching nothing, starts a new sermon (TKL-1105)', () => {
    expect(
      proposeGroups([page({ title: 'Rules for Walking in Fellowship' }), page(), page({ passage: 'Malachi 1:2-5', serviceDate: '2026-10-16' }), page()]),
    ).toEqual([[0, 1], [2, 3]]);
  });
  test('a page repeating the title and adding the passage continues it', () => {
    expect(proposeGroups([page({ title: 'Congregational Singing' }), page({ title: 'Congregational Singing', passage: 'Psalms 98' })])).toEqual([[0, 1]]);
  });
  test('a heading after leading unnamed pages fills the sermon in', () => {
    expect(proposeGroups([page(), page({ title: 'Triumph of the Lamb' }), page()])).toEqual([[0, 1, 2]]);
  });
  test('a photo gap over 6 hours starts a new sermon', () => {
    expect(proposeGroups([page({}, '2026-11-01T17:00:00Z'), page({}, '2026-11-01T22:00:00Z'), page({}, '2026-11-08T17:00:00Z')])).toEqual([[0, 1], [2]]);
  });
});

describe('scoreGrouping', () => {
  test('scores each boundary between neighbouring pages', () => {
    expect(scoreGrouping([[0, 1], [2]], [[0, 1], [2]])).toEqual({ correct: 2, total: 2, pass: true });
    expect(scoreGrouping([[0, 1, 2]], [[0, 1], [2]])).toEqual({ correct: 1, total: 2, pass: false });
  });
});

interface GroupingEval {
  gapHours: number;
  recorded: Record<string, SermonDetails>;
  photos?: Record<string, string>;
  batches: { id: string; pages: { case: string; takenAt: string | null }[]; truth: number[][] }[];
}

test('grouping eval: every batch groups as its truth from the recorded page events', () => {
  const evalFile = path.join(__dirname, '..', 'evals', 'lords-day-cards', 'grouping.json');
  const { gapHours, recorded, photos = {}, batches } = JSON.parse(readFileSync(evalFile, 'utf8')) as GroupingEval;
  const truth = JSON.parse(readFileSync(path.join(__dirname, '..', 'evals', 'lords-day-cards', 'truth.json'), 'utf8')) as {
    cases: { id: string; photo?: string }[];
  };
  expect(batches.length).toBeGreaterThanOrEqual(3);
  for (const batch of batches) {
    for (const p of batch.pages) {
      expect(recorded[p.case], `${batch.id}: ${p.case} has a recorded read`).toBeDefined();
      const photo = photos[p.case] ?? truth.cases.find((c) => c.id === p.case)?.photo;
      expect(photo, `${p.case} is a golden or grouping photo`).toBeTruthy();
      expect(existsSync(path.join(path.dirname(evalFile), photo!)), `${photo} exists`).toBe(true);
    }
    const groups = proposeGroups(batch.pages.map((p) => ({ takenAt: p.takenAt, sermon: recorded[p.case] })), gapHours);
    expect(scoreGrouping(groups, batch.truth), batch.id).toMatchObject({ pass: true });
  }
});

// TKL-1105: the live eval grouped weekly-photos 1/3 and one-sitting 3/5 because both
// used sermon-02 as a page that names nothing, but sermon-02 is headed "Matthew 5:9;
// 43-48", which the model reads (rightly) as a new sermon. A continuation page in the
// truth must be a grouping-only photo with no heading, never a golden sermon photo.
test('grouping eval: every continuation page is a headless grouping photo, not a golden sermon', () => {
  const evalFile = path.join(__dirname, '..', 'evals', 'lords-day-cards', 'grouping.json');
  const { photos = {}, batches } = JSON.parse(readFileSync(evalFile, 'utf8')) as GroupingEval;
  for (const batch of batches) {
    for (const group of batch.truth) {
      for (const index of group.slice(1)) {
        const id = batch.pages[index].case;
        expect(photos[id], `${batch.id}: page ${index} (${id}) continues a sermon, so it is a grouping-only photo`).toBeTruthy();
      }
    }
  }
});
