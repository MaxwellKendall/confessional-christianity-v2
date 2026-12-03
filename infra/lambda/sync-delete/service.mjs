// TKL-1071: Account deletion cleanup hook invoked by studio-platform's DeleteAccount Lambda
// with { sub, product: "confessional" }. Implements the 5-step resumable contract in infra/SYNC.md:
// 1. Set account#<sub>/disabled first (with version) and retain it permanently.
// 2. Retire and purge every owned child's rows, catalog entries and co-guardian reverse member# entries,
//    then strip owner/guardians from child#<id>/access and delete owned#<id>.
// 3. Retire and purge every owned Lord's Day note and its cards, then strip owner from note#<id>/access
//    and delete owned_note#<id>.
// 3b. Delete every account-scoped record (TKL-1220: family_reading) and its owned_record#<table>#<id> entry.
// 4. Atomically remove departing sub from other owners' child#<id>/access.guardians and delete member#<id>.
// 5. Purge account#<sub>/change#* references and delete account#<sub>/sequence.
// TKL-1091: children, notes, memberships and stream batches are worked on CONCURRENCY at a time, and the hook
// checks its Lambda deadline between units of work. Short of time, it throws SyncDeleteNotFinished; the studio
// caller records the deletion as pending and retries it (its next call or the 15-minute sweep), which resumes here.
import { createHash, randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { SyncDeleteNotFinished } from "./errors.mjs";

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const MAX_ATTEMPTS = 8;
// One BatchWriteItem call (TKL-1091).
const BATCH_SIZE = 25;
// Containers in flight at once. Each owns disjoint keys, so their order doesn't matter.
const CONCURRENCY = 16;
// Stop starting new work, or retrying a throttled batch (TKL-1134), with this much time left.
// One retry step is at most a 1 s backoff and one call, so this leaves room to throw the named error.
const DEADLINE_MARGIN_MS = 5000;

export { SyncDeleteNotFinished };

// Runs fn over items, `limit` at a time. After the first failure no new item starts; the ones in flight finish,
// then the first error is thrown, so nothing keeps running after the handler returns.
async function forEachLimited(items, limit, fn) {
  let next = 0;
  let failure;
  const worker = async () => {
    while (failure === undefined && next < items.length) {
      const item = items[next++];
      try {
        await fn(item);
      } catch (error) {
        failure ??= { error };
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker));
  if (failure) throw failure.error;
}

const pkForUser = (sub) => `account#${sub}`;
const pkForChild = (id) => `child#${id}`;
const pkForNote = (id) => `note#${id}`;
const pkForRecord = (table, id) => `record#${table}#${id}`;

function stripKeys(item) {
  const copy = { ...item };
  delete copy.pk;
  delete copy.sk;
  return copy;
}

async function backoff(sleep, attempt) {
  await sleep(Math.random() * Math.min(10 * 2 ** attempt, 250));
}

async function ensureDisabled(db, accountKey) {
  if (await db.get(accountKey, "disabled")) return;
  const wrote = await db.putConditional(accountKey, "disabled", undefined, { version: randomUUID() });
  if (!wrote && !(await db.get(accountKey, "disabled"))) {
    throw new Error("Failed to set account disabled marker");
  }
}

function chunks(items, size = BATCH_SIZE) {
  const out = [];
  for (let i = 0; i < items.length; i += size) out.push(items.slice(i, i + size));
  return out;
}

// Deletes in batches. Each chunk's record# values go before their row# catalog entries,
// so an interrupted run never leaves a record without the catalog entry that finds it.
async function deleteCatalogRows(db, containerPk, checkpoint) {
  const rows = await db.queryPrefix(containerPk, "row#");
  for (const chunk of chunks(rows)) {
    checkpoint();
    const records = [];
    for (const row of chunk) {
      const rest = row.sk.slice("row#".length);
      const sep = rest.indexOf("#");
      if (sep > 0) {
        records.push({ pk: pkForRecord(rest.slice(0, sep), rest.slice(sep + 1)), sk: "value" });
      }
    }
    if (records.length) await db.removeMany(records, { checkpoint });
    await db.removeMany(chunk.map((row) => ({ pk: containerPk, sk: row.sk })), { checkpoint });
  }
}

async function retireOwnedAccess(db, containerPk, subject, kind, id, sleep) {
  for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
    const access = await db.get(containerPk, "access");
    if (!access) return { state: "missing" };
    if (access.retired === true && access.owner === undefined) {
      return { state: "finalized", access };
    }
    if (access.owner !== subject) {
      throw new Error(`Ownership mismatch for ${kind} ${id}`);
    }
    if (access.retired === true) {
      return { state: "retired", access };
    }
    const next = { ...stripKeys(access), version: randomUUID(), retired: true };
    if (await db.putConditional(containerPk, "access", access.version, next)) {
      return { state: "retired", access: { pk: containerPk, sk: "access", ...next } };
    }
    await backoff(sleep, attempt);
  }
  throw new Error(`Contention retiring ${kind} ${id}`);
}

async function finalizeRetiredAccess(db, containerPk, kind, id, sleep) {
  for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
    const access = await db.get(containerPk, "access");
    if (!access) return;
    if (access.retired === true && access.owner === undefined && access.guardians === undefined) {
      return;
    }
    if (await db.putConditional(containerPk, "access", access.version, { version: randomUUID(), retired: true })) {
      return;
    }
    await backoff(sleep, attempt);
  }
  throw new Error(`Contention finalizing ${kind} ${id}`);
}

async function deleteOwnedChildren(db, accountKey, subject, sleep, checkpoint) {
  const owned = await db.queryPrefix(accountKey, "owned#");
  await forEachLimited(owned, CONCURRENCY, async (entry) => {
    checkpoint();
    const childId = entry.sk.slice("owned#".length);
    const childKey = pkForChild(childId);
    const retired = await retireOwnedAccess(db, childKey, subject, "child", childId, sleep);

    if (retired.state === "retired") {
      await deleteCatalogRows(db, childKey, checkpoint);
      const guardians = [...new Set(Object.values(retired.access.guardians ?? {}))];
      for (const guardianSub of guardians) {
        await db.remove(pkForUser(guardianSub), `member#${childId}`);
      }
      await finalizeRetiredAccess(db, childKey, "child", childId, sleep);
    } else {
      // "finalized" (a retry) or "missing" (access item lost): still purge any rows left behind
      // before dropping the index entry that is the only way to find them (TKL-1091).
      await deleteCatalogRows(db, childKey, checkpoint);
    }

    await db.remove(accountKey, entry.sk);
  });
}

async function deleteOwnedNotes(db, accountKey, subject, sleep, checkpoint) {
  const owned = await db.queryPrefix(accountKey, "owned_note#");
  await forEachLimited(owned, CONCURRENCY, async (entry) => {
    checkpoint();
    const noteId = entry.sk.slice("owned_note#".length);
    const noteKey = pkForNote(noteId);
    const retired = await retireOwnedAccess(db, noteKey, subject, "note", noteId, sleep);

    if (retired.state === "retired") {
      await deleteCatalogRows(db, noteKey, checkpoint);
      await finalizeRetiredAccess(db, noteKey, "note", noteId, sleep);
    } else {
      // "finalized" or "missing": purge leftover rows before dropping the index entry (TKL-1091).
      await deleteCatalogRows(db, noteKey, checkpoint);
    }

    await db.remove(accountKey, entry.sk);
  });
}


// TKL-1220: the account's one family_reading row id, UUIDv5("family_reading:<sub>") under the
// app's sync namespace. DomainKit's SyncTable.familyReadingRowId(subject:) computes the same value.
// The server accepts no other id for the table, so each account has exactly one row and no
// account can write (or pre-claim) another's.
const syncNamespace = Buffer.from("7e53f24a94b14b9c8b645d0a1a2c3e4f", "hex");
function familyReadingRowId(subject) {
  const bytes = createHash("sha1").update(syncNamespace).update(`family_reading:${subject.toLowerCase()}`).digest().subarray(0, 16);
  bytes[6] = (bytes[6] & 0x0f) | 0x50;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = bytes.toString("hex");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

async function deleteOwnedRecords(db, accountKey, subject, checkpoint) {
  // The family_reading row's key comes from the subject alone, so it is removed even if its
  // index entry is missing; the owned_record# entries cover anything else account-scoped.
  checkpoint();
  await db.remove(pkForRecord("family_reading", familyReadingRowId(subject)), "value");
  const owned = await db.queryPrefix(accountKey, "owned_record#");
  await forEachLimited(owned, CONCURRENCY, async (entry) => {
    checkpoint();
    const [, table, id] = entry.sk.split("#");
    await db.remove(pkForRecord(table, id), "value");
    await db.remove(accountKey, entry.sk);
  });
}

async function removeMemberships(db, accountKey, subject, sleep, checkpoint) {
  const memberships = await db.queryPrefix(accountKey, "member#");
  await forEachLimited(memberships, CONCURRENCY, async (entry) => {
    checkpoint();
    const childId = entry.sk.slice("member#".length);
    const childKey = pkForChild(childId);
    let done = false;

    for (let attempt = 0; attempt < MAX_ATTEMPTS; attempt++) {
      const access = await db.get(childKey, "access");
      if (!access || access.retired) {
        await db.remove(accountKey, entry.sk);
        done = true;
        break;
      }
      const currentGuardians = access.guardians ?? {};
      const remainingEntries = Object.entries(currentGuardians).filter(([, sub]) => sub !== subject);
      if (remainingEntries.length === Object.keys(currentGuardians).length) {
        await db.remove(accountKey, entry.sk);
        done = true;
        break;
      }
      const updated = {
        ...stripKeys(access),
        version: randomUUID(),
        guardians: Object.fromEntries(remainingEntries),
      };
      const committed = await db.commit([
        { pk: childKey, sk: "access", expected: access.version, value: updated },
        { pk: accountKey, sk: entry.sk, del: true },
      ]);
      if (committed) {
        done = true;
        break;
      }
      await backoff(sleep, attempt);
    }

    if (!done) {
      throw new Error(`Contention removing membership for child ${childId}`);
    }
  });
}

async function purgeStream(db, accountKey, checkpoint) {
  const changes = await db.queryPrefix(accountKey, "change#");
  await forEachLimited(chunks(changes), CONCURRENCY, async (chunk) => {
    checkpoint();
    await db.removeMany(chunk.map((entry) => ({ pk: accountKey, sk: entry.sk })), { checkpoint });
  });
  checkpoint();
  await db.remove(accountKey, "sequence");
}

export function createDeleteHandler(store, { sleep = delay } = {}) {
  return async (event, context) => {
    const subject = event?.sub;
    if (typeof subject !== "string" || !uuidPattern.test(subject)) {
      throw new Error("Invalid subject");
    }
    if (event?.product !== undefined && event.product !== "confessional") {
      throw new Error(`Unexpected product: ${event.product}`);
    }

    const accountKey = pkForUser(subject);
    const timeLeft = context?.getRemainingTimeInMillis ? () => context.getRemainingTimeInMillis() : undefined;
    // TKL-1134: every DynamoDB call is cancelled shortly before the deadline, so a slow call can't carry the hook
    // past its Lambda timeout; the store turns the cancellation into SyncDeleteNotFinished.
    const db = timeLeft && store.withDeadline ? store.withDeadline(timeLeft) : store;
    const checkpoint = () => {
      const left = timeLeft?.();
      if (left !== undefined && left < DEADLINE_MARGIN_MS) throw new SyncDeleteNotFinished();
    };
    // Step 1: disable account before enumerating data so in-flight pushes/pulls stop immediately.
    await ensureDisabled(db, accountKey);
    // Step 2: retire and purge owned children, their rows and co-guardian reverse memberships.
    await deleteOwnedChildren(db, accountKey, subject, sleep, checkpoint);
    // Step 3: retire and purge owned Lord's Day notes and their cards.
    await deleteOwnedNotes(db, accountKey, subject, sleep, checkpoint);
    // Step 3b: delete account-scoped records (the family's Bible reading place).
    await deleteOwnedRecords(db, accountKey, subject, checkpoint);
    // Step 4: remove departing subject from other owners' children atomically with member# entries.
    await removeMemberships(db, accountKey, subject, sleep, checkpoint);
    // Step 5: purge departing subject's change stream and sequence (keep disabled marker).
    await purgeStream(db, accountKey, checkpoint);

    return { ok: true, sub: subject };
  };
}
