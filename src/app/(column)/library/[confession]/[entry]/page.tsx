import type { Metadata } from 'next';
import Link from 'next/link';
import { notFound } from 'next/navigation';

import { LibraryEntryContent } from '@/components/ClauseProofTexts';
import { entryHeading, entryPageLabel, entryQuoteSegments, proofTextGroups } from '@/lib/entryDisplay';
import { entryMetaDescription, entryMetaTitle } from '@/lib/entryMeta';
import { getAllEntryParams, getEntryPage } from '@/lib/library';
import { loadConfessionContent } from '@/lib/confessionContent';
import { getReflectionByEntryId } from '@/lib/reflections';

interface Params {
  confession: string;
  entry: string;
}

export const dynamicParams = false;

export async function generateStaticParams(): Promise<Params[]> {
  return getAllEntryParams();
}

export async function generateMetadata(
  { params }: { params: Promise<Params> },
): Promise<Metadata> {
  const { confession, entry } = await params;
  const page = await getEntryPage(confession, entry);
  if (!page) return {};
  const content = await loadConfessionContent(confession);
  const contentById = content?.contentById ?? {};
  const title = entryMetaTitle(page.documentTitle, page.item, contentById);
  const description = entryMetaDescription(page.documentTitle, page.item, contentById);
  const canonical = `/library/${confession}/${entry}`;
  // absolute: the entry title already names the document; the site-name
  // suffix would push the question past what search results show.
  return {
    title: { absolute: title },
    description,
    alternates: { canonical },
    openGraph: { title, description, url: canonical, type: 'article' },
  };
}

export default async function EntryPage({ params }: { params: Promise<Params> }) {
  const { confession, entry } = await params;
  const page = await getEntryPage(confession, entry);
  if (!page) notFound();

  const content = await loadConfessionContent(confession);
  const label = entryPageLabel(page.item, content?.contentById);
  const heading = entryHeading(page.item, content?.contentById);
  const quoteLines = entryQuoteSegments(page.item);
  const proofTexts = proofTextGroups(page.item);
  const reflection = await getReflectionByEntryId(page.item.id);

  return (
    <div className="pb-6">
      <div className="px-5 pt-5 label-caps text-[9.5px] tracking-[0.1em] text-ink-3">
        <Link href="/library" className="dotted-link text-ink-3">Library</Link>
        {' / '}
        <Link href={`/library/${confession}`} className="text-ink-3 no-underline">
          {page.documentTitle}
        </Link>
      </div>

      <LibraryEntryContent
        label={label}
        heading={heading}
        quoteLines={quoteLines}
        groups={proofTexts}
        commentary={reflection ? { slug: reflection.slug, title: reflection.title } : null}
      />

      <div className="mx-5 mt-7 flex items-center justify-between border-t border-line pt-4 label-caps text-[10px] tracking-[0.1em]">
        {page.prevEntry ? (
          <Link href={page.prevEntry.href} className="dotted-link text-ink">
            ← {page.prevEntry.title}
          </Link>
        ) : (
          <span className="text-muted">← Prev</span>
        )}
        {page.nextEntry ? (
          <Link href={page.nextEntry.href} className="dotted-link text-ink">
            {page.nextEntry.title} →
          </Link>
        ) : (
          <span className="text-muted">Next →</span>
        )}
      </div>
    </div>
  );
}
