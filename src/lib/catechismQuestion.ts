// One catechism question for the web catechism session (TKL-1192): the
// question, its answer as clauses keyed by footnote marker, and its proof
// texts linking to /scripture. Catechisms are numbered by question, so the
// Heidelberg Catechism's Lord's Day nesting is looked through.
import { loadConfessionContent } from './confessionContent';
import { entryTextSegments, proofTextGroups, type TextSegment } from './entryDisplay';
import { entryIdToPathSegment } from './helpers';
import { findProgram } from './sync/programs';

export interface CatechismProofRef {
  osis: string;
  citation: string;
  href: string;
}

export interface CatechismQuestion {
  catechismId: string;
  number: number;
  total: number;
  question: string;
  answer: TextSegment[];
  proofs: Array<{ marker: string; refs: CatechismProofRef[] }>;
  libraryHref: string;
}

const QUESTION = /^Question\s(\d+):\s*/;

export async function getCatechismQuestion(catechismId: string, number: number): Promise<CatechismQuestion | null> {
  const program = findProgram(catechismId);
  if (!program || !Number.isInteger(number) || number < 1 || number > program.total) return null;
  const content = await loadConfessionContent(program.librarySlug);
  if (!content) return null;
  const entry = Object.values(content.contentById).find(
    (e) => !e.isParent && Number(e.title?.match(QUESTION)?.[1]) === number,
  );
  if (!entry) return null;
  return {
    catechismId: program.contentId,
    number,
    total: program.total,
    question: entry.title.replace(QUESTION, '').trim(),
    answer: entryTextSegments(entry.text ?? ''),
    proofs: proofTextGroups(entry).map((group) => ({
      marker: group.marker,
      // The citation's own /scripture page (every cited reference, ranges included, is pre-rendered).
      refs: group.refs.map((ref) => ({ ...ref, href: `/scripture/${ref.osis}` })),
    })),
    libraryHref: `/library/${program.librarySlug}/${entryIdToPathSegment(entry.id, content.documentId)}`,
  };
}
