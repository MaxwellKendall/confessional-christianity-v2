// Browsing screens (the signed-in catechism cards, TKL-1192) use a wider
// measure with a grid at desktop width; each page sets its own padding.
export default function WideLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return <div className="mx-auto flex w-full max-w-[64rem] flex-1 flex-col">{children}</div>;
}
