// The catechism programs the app syncs by slug (DomainKit Programs.swift).
// `catechism_slug` ↔ content id, e.g. "catechizing-shorter-catechism" ↔ "WSC".
// `contentId` is DomainKit's `ContentId.rawValue`, the value the app writes to
// `children.active_catechism_id`.
export const SYNC_PROGRAMS = [
  {
    slug: 'catechizing-shorter-catechism',
    contentId: 'WSC',
    title: 'Westminster Shorter Catechism',
    shortTitle: 'Shorter Catechism',
    total: 107,
    librarySlug: 'westminster-shorter-catechism',
  },
  {
    slug: 'catechism-for-young-children',
    contentId: 'CFYC',
    title: 'Catechism for Young Children',
    shortTitle: 'Catechism for Young Children',
    total: 145,
    librarySlug: 'catechism-for-young-children',
  },
  {
    slug: 'catechizing-larger-catechism',
    contentId: 'WLC',
    title: 'Westminster Larger Catechism',
    shortTitle: 'Larger Catechism',
    total: 196,
    librarySlug: 'westminster-larger-catechism',
  },
  {
    slug: 'catechizing-heidelberg-catechism',
    contentId: 'HC',
    title: 'Heidelberg Catechism',
    shortTitle: 'Heidelberg Catechism',
    total: 129,
    librarySlug: 'heidelberg-catechism',
  },
] as const;

export type SyncProgram = (typeof SYNC_PROGRAMS)[number];

export const findProgram = (idOrSlug: string): SyncProgram | undefined =>
  SYNC_PROGRAMS.find(
    (p) => p.slug === idOrSlug || p.contentId.toUpperCase() === idOrSlug.toUpperCase(),
  );

/** Mirrors `SyncTables.contentId(forCatechismSlug:)`: unknown slugs pass through. */
export const catechismIdForSlug = (slug: string): string => findProgram(slug)?.contentId ?? slug;

/** Mirrors `SyncTable.catechismSlug(forContentId:)`: unknown ids pass through. */
export const catechismSlugFor = (contentId: string): string => findProgram(contentId)?.slug ?? contentId;

export const catechismTitleFor = (idOrSlug: string): string => findProgram(idOrSlug)?.title ?? idOrSlug;
