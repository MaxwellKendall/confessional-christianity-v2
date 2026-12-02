// TKL-1201: the library entry page shows the chapter title under its label,
// mirroring DomainKit's entryHeading (TKL-952).
import { describe, expect, it } from 'vitest';

import { loadConfessionContent } from '@/lib/confessionContent';
import { entryHeading } from '@/lib/entryDisplay';

const headingFor = async (confession: string, id: string) => {
  const content = await loadConfessionContent(confession);
  if (!content) throw new Error(`no confession ${confession}`);
  const entry = content.contentById[id];
  if (!entry) throw new Error(`no entry ${id}`);
  return entryHeading(entry, content.contentById);
};

describe('entryHeading', () => {
  it('a WCoF article takes its chapter title', async () => {
    expect(await headingFor('westminster-confession-of-faith', 'WCoF-2-1'))
      .toBe('Of God, and of the Holy Trinity');
  });

  it('a catechism question has no heading', async () => {
    expect(await headingFor('westminster-shorter-catechism', 'WSC-1')).toBeUndefined();
  });

  it('a Canons of Dort article strips -articles from its parent id', async () => {
    expect(await headingFor('canons-of-dort', 'CoD-1-articles-1')).toBe('Of Divine Predestination');
  });

  it('an entry with its own titled head uses its own title', async () => {
    expect(await headingFor('canons-of-dort', 'CoD-1')).toBe('Of Divine Predestination');
  });

  it('works without contentById for an untitled article', () => {
    expect(entryHeading({ id: 'X-1-1', parent: 'X-1', title: 'Article 1', text: '' } as never)).toBeUndefined();
  });
});
