// TKL-1239: one Gmail mailbox, one studio account. Gmail ignores dots in the local part and everything after a "+",
// so `first.last+x@googlemail.com` and `firstlast@gmail.com` reach the same inbox: they fold to `firstlast@gmail.com`.
// Every other domain keeps its local part exactly as typed (dots and +tags mean something there). Clients canonicalize
// before calling Cognito; the pool's PreSignUp trigger refuses a non-canonical Gmail sign-up. No dependencies, so it
// is safe in a browser bundle (`@studio/auth/email`). Vectors: studio-platform testdata/canonical-email.json.
const GMAIL = new Set(["gmail.com", "googlemail.com"]);

/** The address the studio pool knows this person by: trimmed, lowercased, and folded for Gmail. */
export function canonicalEmail(raw: string): string {
  const email = raw.trim().toLowerCase();
  const parts = email.split("@");
  if (parts.length !== 2 || !GMAIL.has(parts[1])) return email;
  const local = parts[0].split("+")[0].replaceAll(".", "");
  return local ? `${local}@gmail.com` : email;
}
