'use client';

// Interactive confession & catechism clause highlighting + live ESV proof-text
// panel (TKL-1206), matching iOS LibraryEntryView.swift & QuestionCardView.swift.
// One marked clause is active at a time (defaulting to the first group); its
// verses are fetched through /api/esv and displayed automatically.
import Link from 'next/link';
import { Fragment, useEffect, useMemo, useState } from 'react';

import {
  activeClauseLabel,
  defaultActiveMarker,
  splitClauseLeading,
  type DisplayProofTextGroup,
} from '@/lib/clauseProofs';
import type { TextSegment } from '@/lib/entryDisplay';
import { fetchEsvText } from '@/lib/esvClient';

export function useActiveClause(
  groups: readonly DisplayProofTextGroup[],
  options?: {
    initialMarker?: string | null;
    initialVerseTexts?: Record<string, string | null>;
  },
) {
  const [activeMarker, setActiveMarker] = useState<string | null>(() =>
    defaultActiveMarker(groups, options?.initialMarker),
  );
  const [verseTexts, setVerseTexts] = useState<Record<string, string | null>>(
    () => options?.initialVerseTexts ?? {},
  );

  const selectableMarkers = useMemo(
    () => new Set(groups.map((g) => g.marker)),
    [groups],
  );

  const activeGroup = useMemo(
    () => groups.find((g) => g.marker === activeMarker) ?? null,
    [groups, activeMarker],
  );

  useEffect(() => {
    if (!activeGroup) return;
    let cancelled = false;
    for (const ref of activeGroup.refs) {
      if (ref.osis in verseTexts) continue;
      fetchEsvText(ref.osis).then((text) => {
        if (!cancelled) {
          setVerseTexts((prev) => (ref.osis in prev ? prev : { ...prev, [ref.osis]: text }));
        }
      });
    }
    return () => {
      cancelled = true;
    };
  }, [activeGroup, verseTexts]);

  return {
    activeMarker,
    setActiveMarker,
    selectableMarkers,
    activeGroup,
    verseTexts,
  };
}

export function ClauseLines({
  lines,
  selectableMarkers,
  activeMarker,
  onSelectMarker,
  lineSpacingClass = 'space-y-3.5',
}: {
  lines: readonly (readonly TextSegment[])[];
  selectableMarkers: ReadonlySet<string>;
  activeMarker: string | null;
  onSelectMarker: (marker: string) => void;
  lineSpacingClass?: string;
}) {
  return (
    <div className={lineSpacingClass}>
      {lines.map((segments, lineIndex) => (
        <p key={lineIndex} className="m-0">
          {segments.map((segment, segIndex) => {
            const marker = segment.marker;
            const isSelectable = Boolean(marker && selectableMarkers.has(marker));

            if (!isSelectable || !marker) {
              return (
                <Fragment key={segIndex}>
                  {segment.text}
                  {marker && (
                    <sup className="ml-0.5 font-display text-[10px] not-italic text-ink-3">
                      {marker}
                    </sup>
                  )}
                </Fragment>
              );
            }

            const isActive = marker === activeMarker;
            const { leading, body } = splitClauseLeading(segment.text);

            return (
              <Fragment key={segIndex}>
                {leading}
                <span
                  role="button"
                  tabIndex={0}
                  aria-pressed={isActive}
                  data-clause-marker={marker}
                  onClick={() => onSelectMarker(marker)}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' || e.key === ' ') {
                      e.preventDefault();
                      onSelectMarker(marker);
                    }
                  }}
                  className={
                    isActive
                      ? 'cursor-pointer rounded-[3px] border-b border-gilt bg-gilt/10 px-1 -mx-0.5 py-px text-ink transition-colors [box-decoration-break:clone] [-webkit-box-decoration-break:clone] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-gilt'
                      : 'cursor-pointer border-b border-dotted border-ink-3 text-ink-3 transition-colors hover:border-gilt hover:text-ink-2 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-gilt'
                  }
                >
                  {body}
                  <sup className="ml-0.5 font-display text-[10px] font-semibold not-italic text-gilt">
                    {marker}
                  </sup>
                </span>
              </Fragment>
            );
          })}
        </p>
      ))}
    </div>
  );
}

export function ActiveProofTexts({
  heading,
  groups,
  activeMarker,
  activeLabel,
  verseTexts,
}: {
  heading: string;
  groups: readonly DisplayProofTextGroup[];
  activeMarker: string | null;
  activeLabel: string | null;
  verseTexts: Record<string, string | null>;
}) {
  const activeGroup = groups.find((g) => g.marker === activeMarker) ?? null;
  if (!activeGroup) return null;

  return (
    <div className="text-center" data-testid="active-proof-texts">
      <div className="label-caps text-[9.5px] tracking-[0.12em] text-ink-3">
        {heading}
      </div>

      {groups.length > 1 && activeLabel && (
        <div className="mt-3 flex justify-center">
          <div
            className="label-caps inline-flex max-w-full items-center gap-1.5 rounded-full bg-gilt/10 px-3 py-1.5 text-[9.5px] tracking-[0.1em] text-gilt"
            data-testid="now-showing-pill"
          >
            <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-gilt" aria-hidden="true" />
            <span>Now Showing — &ldquo;{activeLabel}&rdquo;</span>
          </div>
        </div>
      )}

      <div
        className="mt-4 flex min-h-[70px] flex-col items-center gap-4"
        aria-live="polite"
      >
        {activeGroup.refs.map((ref) => {
          const loaded = ref.osis in verseTexts;
          const verseText = verseTexts[ref.osis];
          return (
            <div key={ref.osis} className="max-w-prose">
              {!loaded ? (
                <p
                  className="m-0 font-body text-[15px] italic leading-[1.6] text-ink-3"
                  aria-busy="true"
                >
                  …
                </p>
              ) : verseText ? (
                <p className="m-0 font-body text-[15px] italic leading-[1.6] text-ink">
                  {verseText}
                </p>
              ) : null}
              <Link
                href={ref.href ?? `/scripture/${ref.osis}`}
                className="label-caps dotted-link mt-1.5 inline-block text-[9.5px] tracking-[0.1em] text-ink-3 transition-colors hover:text-ink"
              >
                {ref.citation}
              </Link>
            </div>
          );
        })}
      </div>

      {groups.length > 1 && (
        <p className="mt-3 mb-0 font-body text-[11.5px] italic text-muted">
          Select another phrase above to see its verse
        </p>
      )}
    </div>
  );
}

export function LibraryEntryContent({
  label,
  heading,
  quoteLines,
  groups,
  commentary,
  initialMarker,
  initialVerseTexts,
}: {
  label: string;
  heading?: string;
  quoteLines: readonly (readonly TextSegment[])[];
  groups: readonly DisplayProofTextGroup[];
  commentary?: { slug: string; title: string } | null;
  initialMarker?: string | null;
  initialVerseTexts?: Record<string, string | null>;
}) {
  const {
    activeMarker,
    setActiveMarker,
    selectableMarkers,
    verseTexts,
  } = useActiveClause(groups, { initialMarker, initialVerseTexts });

  const activeLabel = useMemo(
    () => activeClauseLabel(quoteLines, activeMarker),
    [quoteLines, activeMarker],
  );

  return (
    <>
      <div className="px-6 pt-5 sm:px-11">
        <div className="label-caps mb-4 text-center text-[9.5px] text-ink-3">{label}</div>
        {heading && (
          <h2 className="-mt-2 mb-4 text-center text-ink [font:var(--cc-type-h2)]">{heading}</h2>
        )}
        <blockquote className="m-0 text-left font-body text-[17px] italic leading-[1.7] text-ink">
          <ClauseLines
            lines={quoteLines}
            selectableMarkers={selectableMarkers}
            activeMarker={activeMarker}
            onSelectMarker={setActiveMarker}
          />
        </blockquote>
      </div>

      {commentary && (
        <div className="mx-5 mt-6 border-t border-line pt-4 text-center">
          <Link
            href={`/reflections/${commentary.slug}`}
            className="label-caps dotted-link text-[9.5px] text-ink"
          >
            <span aria-hidden="true">† </span>
            Commentary — {commentary.title}
          </Link>
        </div>
      )}

      {groups.length > 0 && (
        <div className="mx-5 mt-6 border-t border-line pt-5">
          <ActiveProofTexts
            heading="Proof Texts"
            groups={groups}
            activeMarker={activeMarker}
            activeLabel={activeLabel}
            verseTexts={verseTexts}
          />
        </div>
      )}
    </>
  );
}
