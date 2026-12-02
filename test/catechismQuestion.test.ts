// TKL-1192: the catechism session's content (question, answer, proof texts)
// for a child's catechism and question, as served by /api/catechism/[id]/[n].
import { describe, expect, test } from 'vitest';

import { GET } from '@/app/api/catechism/[catechism]/[question]/route';
import { getCatechismQuestion } from '@/lib/catechismQuestion';

describe('getCatechismQuestion', () => {
  test('WSC Q. 32: question, answer clauses and proof texts linking to /scripture', async () => {
    const q = await getCatechismQuestion('WSC', 32);
    expect(q).toMatchObject({
      catechismId: 'WSC',
      number: 32,
      total: 107,
      question: 'What benefits do they that are effectually called partake of in this life?',
      libraryHref: '/library/westminster-shorter-catechism/32',
    });
    expect(q!.answer.map((s) => s.marker ?? '')).toEqual(['a', 'b', 'c', '']);
    expect(q!.answer[0].text).toBe('They that are effectually called do in this life partake of justification');
    expect(q!.proofs).toEqual([
      { marker: 'a', refs: [{ osis: 'Rom.8.30', citation: expect.stringContaining('Romans 8:30'), href: '/scripture/Rom.8.30' }] },
      { marker: 'b', refs: [{ osis: 'Eph.1.5', citation: expect.stringContaining('Ephesians 1:5'), href: '/scripture/Eph.1.5' }] },
      {
        marker: 'c',
        refs: [
          expect.objectContaining({ href: '/scripture/1Cor.1.26' }),
          expect.objectContaining({ href: '/scripture/1Cor.1.30' }),
        ],
      },
    ]);
  });

  test('a cited range links to its own /scripture page, which exists', async () => {
    const { getAllScriptureParams } = await import('@/lib/scripture');
    const pages = new Set((await getAllScriptureParams()).map((p) => p.osis));
    for (const id of ['WSC', 'CFYC', 'WLC', 'HC'] as const) {
      const total = { WSC: 107, CFYC: 145, WLC: 196, HC: 129 }[id];
      for (let n = 1; n <= total; n++) {
        const q = await getCatechismQuestion(id, n);
        expect(q, `${id} ${n}`).not.toBeNull();
        for (const ref of q!.proofs.flatMap((g) => g.refs)) {
          expect(pages.has(ref.osis), `${id} ${n} ${ref.osis}`).toBe(true);
          expect(ref.href).toBe(`/scripture/${ref.osis}`);
        }
      }
    }
  });

  test('the Heidelberg Catechism is numbered by question, across its Lord’s Days', async () => {
    const q = await getCatechismQuestion('HC', 1);
    expect(q?.question).toMatch(/^What is thy only comfort/);
    expect(q?.libraryHref).toBe('/library/heidelberg-catechism/1-1');
    expect((await getCatechismQuestion('HC', 129))?.number).toBe(129);
  });

  test('the Catechism for Young Children has no proof texts; ids are case-insensitive', async () => {
    const q = await getCatechismQuestion('cfyc', 12);
    expect(q).toMatchObject({ number: 12, total: 145, question: 'Does God know all things?', proofs: [] });
    expect(q!.answer).toEqual([{ text: 'Yes; nothing can be hid from God.' }]);
  });

  test('unknown catechisms and questions out of range are null', async () => {
    expect(await getCatechismQuestion('WSC', 0)).toBeNull();
    expect(await getCatechismQuestion('WSC', 108)).toBeNull();
    expect(await getCatechismQuestion('WCF', 1)).toBeNull();
  });
});

describe('GET /api/catechism/[catechism]/[question]', () => {
  test('answers JSON with a long public cache, or 404', async () => {
    const ok = await GET(new Request('http://x/api/catechism/WSC/1'), { params: Promise.resolve({ catechism: 'WSC', question: '1' }) });
    expect(ok.status).toBe(200);
    expect(ok.headers.get('cache-control')).toContain('public');
    expect((await ok.json()).question).toBe('What is the chief end of man?');
    const missing = await GET(new Request('http://x/api/catechism/WSC/abc'), { params: Promise.resolve({ catechism: 'WSC', question: 'abc' }) });
    expect(missing.status).toBe(404);
  });
});
