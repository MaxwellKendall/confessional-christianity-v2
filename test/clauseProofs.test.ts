// TKL-1206: Web catechism and confession UX matches the iOS app:
// marked clauses are highlighted in-line (first clause active by default,
// others muted until selected) and the active clause's scripture is shown
// automatically underneath.
import React from 'react';
import { renderToStaticMarkup } from 'react-dom/server';
import { describe, expect, test } from 'vitest';

import {
  ActiveProofTexts,
  ClauseLines,
  LibraryEntryContent,
} from '@/components/ClauseProofTexts';
import {
  activeClauseLabel,
  defaultActiveMarker,
  splitClauseLeading,
  truncateClause,
} from '@/lib/clauseProofs';
import type { ProofTextGroup, TextSegment } from '@/lib/entryDisplay';

const wsc1Lines: TextSegment[][] = [
  [{ text: 'Q. What is the chief end of man?' }],
  [
    { text: 'A. ' },
    { text: "Man's chief end is to glorify God,", marker: 'a' },
    { text: ' and to enjoy him for ever.', marker: 'b' },
  ],
];

const wsc1Groups: ProofTextGroup[] = [
  {
    marker: 'a',
    refs: [
      { osis: '1Cor.10.31', citation: '1 Corinthians 10:31' },
      { osis: 'Rom.11.36', citation: 'Romans 11:36' },
    ],
  },
  {
    marker: 'b',
    refs: [
      { osis: 'Ps.73.25-Ps.73.28', citation: 'Psalms 73:25-28' },
    ],
  },
];

const wsc32Answer: TextSegment[] = [
  { text: 'They that are effectually called do in this life partake of justification', marker: 'a' },
  { text: ', adoption', marker: 'b' },
  { text: ', and sanctification, and the several benefits which in this life do either accompany or flow from them', marker: 'c' },
  { text: '.' },
];

const wsc32Groups: ProofTextGroup[] = [
  { marker: 'a', refs: [{ osis: 'Rom.8.30', citation: 'Romans 8:30' }] },
  { marker: 'b', refs: [{ osis: 'Eph.1.5', citation: 'Ephesians 1:5' }] },
  {
    marker: 'c',
    refs: [
      { osis: '1Cor.1.26', citation: '1 Corinthians 1:26' },
      { osis: '1Cor.1.30', citation: '1 Corinthians 1:30' },
    ],
  },
];

describe('clauseProofs helpers', () => {
  test('defaultActiveMarker picks the first proof-text group by default, or a valid initialMarker', () => {
    expect(defaultActiveMarker(wsc1Groups)).toBe('a');
    expect(defaultActiveMarker(wsc1Groups, 'b')).toBe('b');
    expect(defaultActiveMarker(wsc1Groups, 'z')).toBe('a');
    expect(defaultActiveMarker([])).toBeNull();
  });

  test('truncateClause strips edge punctuation and cuts long clauses on a word boundary (matching ClauseLabel.swift)', () => {
    expect(truncateClause(', adoption')).toBe('adoption');
    expect(truncateClause(' and to enjoy him for ever.')).toBe('and to enjoy him for ever');
    expect(truncateClause('The Word of God, which is contained in the Scriptures of the Old and New Testaments'))
      .toBe('The Word of God, which is…');
    expect(truncateClause('Supercalifragilisticexpialidocious')).toBe('Supercalifragilisticexpial…');
  });

  test('splitClauseLeading keeps leading whitespace and punctuation outside the highlighted clause', () => {
    expect(splitClauseLeading(', adoption')).toEqual({ leading: ', ', body: 'adoption' });
    expect(splitClauseLeading(' and to enjoy him for ever.')).toEqual({
      leading: ' ',
      body: 'and to enjoy him for ever.',
    });
    expect(splitClauseLeading("Man's chief end is to glorify God,")).toEqual({
      leading: '',
      body: "Man's chief end is to glorify God,",
    });
    expect(splitClauseLeading('   ')).toEqual({ leading: '', body: '   ' });
  });

  test('activeClauseLabel resolves and truncates the active marker clause across lines', () => {
    expect(activeClauseLabel(wsc1Lines, 'a')).toBe("Man's chief end is to…");
    expect(activeClauseLabel(wsc1Lines, 'b')).toBe('and to enjoy him for ever');
    expect(activeClauseLabel([wsc32Answer], 'b')).toBe('adoption');
    expect(activeClauseLabel(wsc1Lines, null)).toBeNull();
    expect(activeClauseLabel(wsc1Lines, 'missing')).toBeNull();
  });
});

describe('LibraryEntryContent SSR', () => {
  test('highlights the first clause by default and renders the active clause scripture section immediately', () => {
    const html = renderToStaticMarkup(
      React.createElement(LibraryEntryContent, {
        label: 'Q. 1',
        quoteLines: wsc1Lines,
        groups: wsc1Groups,
        initialVerseTexts: {
          '1Cor.10.31': 'So, whether you eat or drink, or whatever you do, do all to the glory of God.',
          'Rom.11.36': 'For from him and through him and to him are all things.',
        },
      }),
    );

    // First clause is highlighted/active; second clause is muted/inactive.
    expect(html).toContain('aria-pressed="true"');
    expect(html).toContain('aria-pressed="false"');
    expect(html).toContain('bg-gilt/10');
    expect(html).toContain('text-ink-3');

    // Proof texts panel shows the active clause pill, verse text, citation links, and switch hint by default.
    expect(html).toContain('Proof Texts');
    expect(html).toContain('Now Showing');
    expect(html).toContain('Man&#x27;s chief end is to…');
    expect(html).toContain('do all to the glory of God.');
    expect(html).toContain('href="/scripture/1Cor.10.31"');
    expect(html).toContain('href="/scripture/Rom.11.36"');
    expect(html).toContain('Select another phrase above to see its verse');

    // Inactive clause's citations are not expanded at the same time.
    expect(html).not.toContain('href="/scripture/Ps.73.25-Ps.73.28"');
  });

  test('respects initialMarker and places commentary between the entry text and proof texts', () => {
    const html = renderToStaticMarkup(
      React.createElement(LibraryEntryContent, {
        label: 'Q. 1',
        quoteLines: wsc1Lines,
        groups: wsc1Groups,
        initialMarker: 'b',
        commentary: { slug: 'glorifying-god', title: 'Glorifying God' },
        initialVerseTexts: {
          'Ps.73.25-Ps.73.28': 'Whom have I in heaven but you?',
        },
      }),
    );

    expect(html).toContain('Now Showing');
    expect(html).toContain('and to enjoy him for ever');
    expect(html).toContain('Whom have I in heaven but you?');
    expect(html).toContain('href="/scripture/Ps.73.25-Ps.73.28"');
    expect(html).not.toContain('href="/scripture/1Cor.10.31"');

    const quoteIdx = html.indexOf('<blockquote');
    const commentaryIdx = html.indexOf('Commentary');
    const proofsIdx = html.indexOf('Proof Texts');
    expect(quoteIdx).toBeGreaterThan(-1);
    expect(commentaryIdx).toBeGreaterThan(quoteIdx);
    expect(proofsIdx).toBeGreaterThan(commentaryIdx);
  });

  test('omits the Now Showing pill and switch hint when there is only one proof-text group', () => {
    const singleGroup: ProofTextGroup[] = [wsc1Groups[0]];
    const html = renderToStaticMarkup(
      React.createElement(LibraryEntryContent, {
        label: 'Chapter 1 · Article 1',
        heading: 'Of the Holy Scripture',
        quoteLines: [[{ text: 'Although the light of nature,', marker: 'a' }]],
        groups: singleGroup,
        initialVerseTexts: {
          '1Cor.10.31': 'Do all to the glory of God.',
        },
      }),
    );

    expect(html).toContain('Of the Holy Scripture');
    expect(html).toContain('aria-pressed="true"');
    expect(html).toContain('Do all to the glory of God.');
    expect(html).not.toContain('Now Showing');
    expect(html).not.toContain('Select another phrase above to see its verse');
  });

  test('renders plain text with no muted clauses or proof-text section when an entry has no proof texts', () => {
    const html = renderToStaticMarkup(
      React.createElement(LibraryEntryContent, {
        label: 'Q. 12',
        quoteLines: [
          [{ text: 'Q. Does God know all things?' }],
          [{ text: 'A. ' }, { text: 'Yes; nothing can be hid from God.' }],
        ],
        groups: [],
      }),
    );

    expect(html).toContain('Yes; nothing can be hid from God.');
    expect(html).not.toContain('role="button"');
    expect(html).not.toContain('Proof Texts');
  });

  test('does not make orphan text markers without proof-text groups interactive', () => {
    const html = renderToStaticMarkup(
      React.createElement(LibraryEntryContent, {
        label: 'Article 6',
        quoteLines: [[
          { text: 'The First Book of Esdras', marker: 'Ezra' },
          { text: ' and the rest of the canon.', marker: 'a' },
        ]],
        groups: [{ marker: 'a', refs: [{ osis: '2Tim.3.16', citation: '2 Timothy 3:16' }] }],
      }),
    );

    // Exactly one interactive button (for 'a'), not two.
    const buttonMatches = html.match(/role="button"/g) ?? [];
    expect(buttonMatches).toHaveLength(1);
    expect(html).toContain('Ezra');
  });
});

describe('ClauseLines + ActiveProofTexts for catechism sessions', () => {
  test('keeps leading comma outside the highlighted span and renders The Scripture Behind It', () => {
    const clausesHtml = renderToStaticMarkup(
      React.createElement(ClauseLines, {
        lines: [wsc32Answer],
        selectableMarkers: new Set(['a', 'b', 'c']),
        activeMarker: 'b',
        onSelectMarker: () => {},
      }),
    );

    // Leading ", " stays outside the role="button" span for "adoption".
    expect(clausesHtml).toMatch(/, <span[^>]*role="button"[^>]*aria-pressed="true"[^>]*>adoption/);

    const proofsHtml = renderToStaticMarkup(
      React.createElement(ActiveProofTexts, {
        heading: 'The Scripture Behind It',
        groups: wsc32Groups,
        activeMarker: 'b',
        activeLabel: 'adoption',
        verseTexts: { 'Eph.1.5': 'he predestined us for adoption to himself as sons through Jesus Christ' },
      }),
    );

    expect(proofsHtml).toContain('The Scripture Behind It');
    expect(proofsHtml).toContain('Now Showing — “adoption”');
    expect(proofsHtml).toContain('he predestined us for adoption');
    expect(proofsHtml).toContain('href="/scripture/Eph.1.5"');
    expect(proofsHtml).toContain('Select another phrase above to see its verse');
  });

  test('degrades cleanly when ESV text is null (no duplicate citation text, keeps clickable link)', () => {
    const proofsHtml = renderToStaticMarkup(
      React.createElement(ActiveProofTexts, {
        heading: 'Proof Texts',
        groups: [wsc32Groups[0]],
        activeMarker: 'a',
        activeLabel: null,
        verseTexts: { 'Rom.8.30': null },
      }),
    );

    expect(proofsHtml).toContain('href="/scripture/Rom.8.30"');
    expect(proofsHtml).toContain('Romans 8:30');
    expect(proofsHtml).not.toContain('…');
  });
});
