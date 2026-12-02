import { NextResponse } from 'next/server';

import { getCatechismQuestion } from '@/lib/catechismQuestion';

// One catechism question for the signed-in catechism screens (TKL-1192).
// Public text that never changes, so it is cached hard.
export async function GET(
  _request: Request,
  { params }: { params: Promise<{ catechism: string; question: string }> },
) {
  const { catechism, question } = await params;
  const q = /^\d+$/.test(question) ? await getCatechismQuestion(catechism, Number(question)) : null;
  if (!q) return NextResponse.json({ error: 'not found' }, { status: 404 });
  return NextResponse.json(q, {
    headers: { 'Cache-Control': 'public, max-age=86400, s-maxage=31536000, immutable' },
  });
}
