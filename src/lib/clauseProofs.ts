// Shared clause-highlighting and proof-text helpers for web confessions and
// catechisms (TKL-1206), matching iOS ClauseLabel.swift / LibraryEntryView /
// QuestionCardView: one clause is active at a time (defaulting to the first
// proof-text group) and its scripture is shown automatically.
import type { TextSegment } from './entryDisplay';

export interface DisplayProofTextRef {
  osis: string;
  citation: string;
  href?: string;
}

export interface DisplayProofTextGroup {
  marker: string;
  refs: DisplayProofTextRef[];
}

// Mirrors ClauseLabel.swift's maxClauseLabelLength = 26 so the "Now Showing"
// pill stays on one line on mobile widths.
export const MAX_CLAUSE_LABEL_LENGTH = 26;

export function truncateClause(text: string, maxLength = MAX_CLAUSE_LABEL_LENGTH): string {
  const trimmed = text
    .replace(/\s+/g, ' ')
    .replace(/^[\s,;:.]+/, '')
    .replace(/[.,;:\s]+$/, '');
  if (trimmed.length <= maxLength) return trimmed;
  const cut = trimmed.slice(0, maxLength);
  const lastSpace = cut.lastIndexOf(' ');
  return `${cut.slice(0, lastSpace > 0 ? lastSpace : maxLength)}…`;
}

// Separates leading whitespace and sentence punctuation (e.g. ", adoption" in
// WSC Q. 32 or " and to enjoy him" in WSC Q. 1) so the highlight pill starts
// cleanly on the clause's first word.
export function splitClauseLeading(text: string): { leading: string; body: string } {
  const match = text.match(/^([\s,;:.]+)([^\s,;:.][\s\S]*)$/);
  if (!match) return { leading: '', body: text };
  return { leading: match[1], body: match[2] };
}

export function defaultActiveMarker(
  groups: readonly Pick<DisplayProofTextGroup, 'marker'>[],
  initialMarker?: string | null,
): string | null {
  if (initialMarker && groups.some((g) => g.marker === initialMarker)) {
    return initialMarker;
  }
  return groups[0]?.marker ?? null;
}

export function activeClauseLabel(
  lines: readonly (readonly TextSegment[])[],
  activeMarker: string | null,
): string | null {
  if (!activeMarker) return null;
  for (const line of lines) {
    const segment = line.find((s) => s.marker === activeMarker);
    if (segment) {
      const label = truncateClause(segment.text);
      return label || null;
    }
  }
  return null;
}
