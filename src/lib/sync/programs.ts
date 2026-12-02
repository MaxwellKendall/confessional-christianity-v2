// The catechism programs the app syncs by slug (DomainKit Programs.swift).
// `catechism_slug` ↔ content id, e.g. "catechizing-shorter-catechism" ↔ "WSC".
export const SYNC_PROGRAMS = [
  { slug: 'catechizing-shorter-catechism', contentId: 'WSC', title: 'Westminster Shorter Catechism' },
  { slug: 'catechism-for-young-children', contentId: 'CFYC', title: 'Catechism for Young Children' },
  { slug: 'catechizing-larger-catechism', contentId: 'WLC', title: 'Westminster Larger Catechism' },
  { slug: 'catechizing-heidelberg-catechism', contentId: 'HC', title: 'Heidelberg Catechism' },
] as const;

const find = (idOrSlug: string) =>
  SYNC_PROGRAMS.find(
    (p) => p.slug === idOrSlug || p.contentId.toUpperCase() === idOrSlug.toUpperCase(),
  );

/** Mirrors `SyncTables.contentId(forCatechismSlug:)`: unknown slugs pass through. */
export const catechismIdForSlug = (slug: string): string => find(slug)?.contentId ?? slug;

export const catechismTitleFor = (idOrSlug: string): string => find(idOrSlug)?.title ?? idOrSlug;
