#!/usr/bin/env node
// TKL-1226: seeds App Review's demo account (appreview@confessionalchristianity.com, studio pool custom auth with
// the fixed code; see studio-platform infra/scripts/review-account.sh) with kept sermons through account sync, so
// the Lord's Day tab shows them after sign-in. Row ids are fixed, so a re-run updates the same sermons (moved to the
// latest Sundays) instead of adding more.
//
//   (cd ~/dev/studio-platform/infra && AWS_PROFILE=aicoach-dev scripts/review-account.sh prod token /tmp/review-tokens.json)
//   node scripts/review-account/seed.mjs /tmp/review-tokens.json [prod|dev]; rm /tmp/review-tokens.json
//
// Prints counts only, never the token.
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

/** UUIDv5-shaped id from a name, stable across runs. */
export function uuidFor(name) {
  const h = createHash("sha1").update(`tkl-1226-review-seed:${name}`).digest();
  h[6] = (h[6] & 0x0f) | 0x50;
  h[8] = (h[8] & 0x3f) | 0x80;
  const x = h.subarray(0, 16).toString("hex");
  return `${x.slice(0, 8)}-${x.slice(8, 12)}-${x.slice(12, 16)}-${x.slice(16, 20)}-${x.slice(20)}`;
}

const key = (body) => ({ kind: "key_point", body });
const quote = (body, attribution = null) => ({ kind: "quote", body, attribution });
const verse = (verse_ref) => ({ kind: "verse", body: "", verse_ref });

/** Newest first: one per recent Sunday. */
export const SERMONS = [
  {
    slug: "romans-8", passage_ref: "Romans 8:28–30", sermon_title: "The Golden Chain", preacher: "Rev. Thomas Reed", church: "Grace Presbyterian Church",
    cards: [
      verse("Romans 8:28"),
      key("God's purpose, not my circumstances, decides what is good."),
      quote("Your worst day is not outside his purpose. It is inside it, and he is not finished."),
      key("Foreknown, predestined, called, justified, glorified: every link is God's work."),
      quote("The golden chain has no weak link, because God forged every one."),
      key("“Glorified” is in the past tense. Tomorrow, worship like it is already settled."),
    ],
  },
  {
    slug: "revelation-2", passage_ref: "Revelation 2:8–11", sermon_title: "To the Church at Smyrna", preacher: "Rev. Thomas Reed", church: "Grace Presbyterian Church",
    cards: [
      key("The hatred of the world is part of our heritage with Christ."),
      verse("Revelation 2:10"),
      key("True union with Christ is a matter of the heart, by the Spirit."),
      quote("I see Christ wrestling there.", "Margaret Wilson"),
      key("“Do not fear”: Christ walks among his lampstands; he is with us in his Church."),
    ],
  },
  {
    slug: "psalm-118", passage_ref: "Psalm 118:19–29", sermon_title: "The Day the Lord Has Made", preacher: "Rev. Thomas Reed", church: "Grace Presbyterian Church",
    cards: [
      verse("Psalm 118:24"),
      key("The Lord's Day is a gift before it is a duty."),
      key("The stone the builders rejected is the cornerstone: Christ's rejection is our welcome."),
      quote("We rejoice not because the week was easy, but because the Lord has made this day."),
      verse("John 3:16"),
    ],
  },
];

/** The `count` Sundays before `now` (UTC), newest first, at 12:00 UTC so every time zone sees the same date. */
export function lastSundays(count, now = new Date()) {
  const day = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate(), 12));
  const back = day.getUTCDay() === 0 && now.getTime() > day.getTime() ? 0 : (day.getUTCDay() || 7);
  const first = new Date(day.getTime() - back * 864e5);
  return Array.from({ length: count }, (_, i) => new Date(first.getTime() - i * 7 * 864e5));
}

/** pushSync changes for every sermon: each note, then its cards (the server needs the note first). */
export function changesFor(now = new Date()) {
  const updated_at = now.toISOString();
  const sundays = lastSundays(SERMONS.length, now);
  const changes = [];
  SERMONS.forEach((s, i) => {
    const note_id = uuidFor(`note:${s.slug}`);
    const created_at = new Date(sundays[i].getTime() + 2 * 3600e3).toISOString();
    changes.push({
      id: uuidFor(`change:${s.slug}:${updated_at}`), table: "lords_day_notes", row_id: note_id, note_id, updated_at,
      payload: JSON.stringify({
        service_date: sundays[i].toISOString(), passage_ref: s.passage_ref, sermon_title: s.sermon_title, preacher: s.preacher,
        church: s.church, extracted_text: null, created_at,
      }),
    });
    s.cards.forEach((c, position) => {
      changes.push({
        id: uuidFor(`change:${s.slug}:${position}:${updated_at}`), table: "note_cards", row_id: uuidFor(`card:${s.slug}:${position}`), note_id, updated_at,
        payload: JSON.stringify({
          kind: c.kind, body: c.body, verse_ref: c.verse_ref ?? null, attribution: c.attribution ?? null, palette: null,
          position, edited_by_user: false, created_at,
        }),
      });
    });
  });
  return changes;
}

const MUTATION = "mutation PushSync($changes: [SyncChangeInput!]!) { pushSync(changes: $changes) { id status reason } }";

/** Pushes in outbox order, 20 at a time; throws on any change not ACCEPTED. Returns how many were accepted. */
export async function pushAll(changes, { url, token, fetch = globalThis.fetch }) {
  let accepted = 0;
  for (let i = 0; i < changes.length; i += 20) {
    const batch = changes.slice(i, i + 20);
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: token },
      body: JSON.stringify({ query: MUTATION, variables: { changes: batch } }),
    });
    const body = await res.json();
    if (!res.ok || body.errors?.length) throw new Error(`pushSync failed: ${res.status ?? ""} ${JSON.stringify(body.errors ?? body)}`);
    for (const r of body.data.pushSync) {
      if (r.status !== "ACCEPTED") throw new Error(`pushSync ${r.status} ${r.reason ?? ""} for change ${r.id}`);
      accepted += 1;
    }
  }
  return accepted;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const [tokensFile, stage = "prod"] = process.argv.slice(2);
  if (!tokensFile) { console.error("usage: seed.mjs <tokens.json from review-account.sh token> [prod|dev]"); process.exit(2); }
  const { AccessToken } = JSON.parse(readFileSync(tokensFile, "utf8"));
  const outputs = JSON.parse(readFileSync(new URL(`../../ios/App/Resources/amplify_outputs.${stage}.json`, import.meta.url), "utf8"));
  const url = outputs.custom?.account_sync_url ?? outputs.account_sync_url;
  if (!url) throw new Error(`no account_sync_url in amplify_outputs.${stage}.json`);
  const changes = changesFor();
  const accepted = await pushAll(changes, { url, token: AccessToken });
  console.log(`seeded ${SERMONS.length} sermons: ${accepted}/${changes.length} changes accepted`);
}
