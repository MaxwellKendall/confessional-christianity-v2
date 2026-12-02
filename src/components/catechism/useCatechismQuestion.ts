'use client';

// A catechism question's text for the signed-in screens (TKL-1192), fetched
// once per page from /api/catechism/[id]/[n] and kept in memory, so "Next
// question" shows the next one at once (it is fetched ahead).
import { useEffect, useState } from 'react';

import type { CatechismQuestion } from '@/lib/catechismQuestion';

const cache = new Map<string, Promise<CatechismQuestion | null>>();

export function fetchCatechismQuestion(catechismId: string, number: number): Promise<CatechismQuestion | null> {
  const key = `${catechismId.toUpperCase()}:${number}`;
  let found = cache.get(key);
  if (!found) {
    found = fetch(`/api/catechism/${encodeURIComponent(catechismId)}/${number}`)
      .then((r) => (r.ok ? (r.json() as Promise<CatechismQuestion>) : null))
      .catch(() => {
        cache.delete(key);
        return null;
      });
    cache.set(key, found);
  }
  return found;
}

export type QuestionState =
  | { kind: 'loading' }
  | { kind: 'ready'; question: CatechismQuestion }
  | { kind: 'missing' };

export function useCatechismQuestion(catechismId: string | null, number: number | null, prefetchNext = false) {
  const [state, setState] = useState<{ key: string; value: QuestionState } | null>(null);
  const key = catechismId && number ? `${catechismId}:${number}` : '';

  useEffect(() => {
    if (!catechismId || !number) return;
    let live = true;
    void fetchCatechismQuestion(catechismId, number).then((q) => {
      if (live) setState({ key: `${catechismId}:${number}`, value: q ? { kind: 'ready', question: q } : { kind: 'missing' } });
    });
    if (prefetchNext) void fetchCatechismQuestion(catechismId, number + 1);
    return () => {
      live = false;
    };
  }, [catechismId, number, prefetchNext]);

  return state && state.key === key ? state.value : ({ kind: 'loading' } as QuestionState);
}
