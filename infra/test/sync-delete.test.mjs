import { describe, expect, it, vi } from "vitest";
import { createHandler } from "../lambda/sync/service.mjs";
import { createDeleteHandler } from "../lambda/sync-delete/service.mjs";
import { createDeleteStore } from "../lambda/sync-delete/store.mjs";

const departing = "11111111-1111-4111-8111-111111111111";
const coGuardian = "22222222-2222-4222-8222-222222222222";
const otherGuardian = "33333333-3333-4333-8333-333333333333";

const ownedChild = "44444444-4444-4444-8444-444444444444";
const sharedOtherChild = "55555555-5555-4555-8555-555555555555";
const privateOtherChild = "55555555-5555-4555-8555-555555555556";
const progress1 = "66666666-6666-4666-8666-666666666661";
const progress2 = "66666666-6666-4666-8666-666666666662";
const progress3 = "66666666-6666-4666-8666-666666666663";
const progress4 = "66666666-6666-4666-8666-666666666664";
const noteId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const cardId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const op = (n) => `77777777-7777-4777-8777-${String(n).padStart(12, "0")}`;

const defaultNow = Date.parse("2026-11-27T10:00:00.000Z");
const stamp = "2026-11-27T10:00:00.000Z";
const later = "2026-11-27T10:01:00.000Z";

function createWorld() {
  const rows = new Map();
  const key = (pk, sk) => JSON.stringify([pk, sk]);

  const db = {
    rows,
    async get(pk, sk) {
      const item = rows.get(key(pk, sk));
      return item ? structuredClone(item) : undefined;
    },
    async query(pk, after, end, limit) {
      return [...rows.values()]
        .filter((row) => row.pk === pk && row.sk > after && row.sk <= end)
        .sort((a, b) => (a.sk < b.sk ? -1 : 1))
        .slice(0, limit)
        .map((r) => structuredClone(r));
    },
    async queryPrefix(pk, prefix) {
      return [...rows.values()]
        .filter((row) => row.pk === pk && row.sk.startsWith(prefix))
        .sort((a, b) => (a.sk < b.sk ? -1 : 1))
        .map((r) => structuredClone(r));
    },
    async putConditional(pk, sk, expected, value) {
      const current = rows.get(key(pk, sk));
      if (expected === undefined ? current !== undefined : current?.version !== expected) {
        return false;
      }
      rows.set(key(pk, sk), structuredClone({ pk, sk, ...value }));
      return true;
    },
    async remove(pk, sk) {
      rows.delete(key(pk, sk));
    },
    // Goes through db.remove so failure injection on single removes also covers batches.
    async removeMany(keys) {
      for (const { pk, sk } of keys) await db.remove(pk, sk);
    },
    async commit(items) {
      for (const { pk, sk, expected, del } of items) {
        if (del) continue;
        if (rows.get(key(pk, sk))?.version !== expected) return false;
      }
      for (const { pk, sk, value, del } of items) {
        if (del) {
          rows.delete(key(pk, sk));
        } else if (value) {
          rows.set(key(pk, sk), structuredClone({ pk, sk, ...value }));
        }
      }
      return true;
    },
  };

  const syncHandler = createHandler(db, { now: () => defaultNow, sleep: async () => {} });
  const deleteHandler = createDeleteHandler(db, { sleep: async () => {} });

  return {
    db,
    rows,
    itemsFor(pk) {
      return [...rows.values()]
        .filter((r) => r.pk === pk)
        .sort((a, b) => (a.sk < b.sk ? -1 : 1));
    },
    grant(childId, memberId, guardianSub) {
      const accessKey = key(`child#${childId}`, "access");
      const current = rows.get(accessKey);
      rows.set(accessKey, {
        ...structuredClone(current),
        version: `grant-${memberId}`,
        guardians: { ...(current?.guardians ?? {}), [memberId]: guardianSub },
      });
      rows.set(key(`account#${guardianSub}`, `member#${childId}`), {
        pk: `account#${guardianSub}`,
        sk: `member#${childId}`,
        version: `grant-${memberId}`,
      });
    },
    push(sub, ...changes) {
      return syncHandler({ identity: { sub }, info: { fieldName: "pushSync" }, arguments: { changes } });
    },
    pull(sub, table, after = "0", limit = 50) {
      return syncHandler({ identity: { sub }, info: { fieldName: "pullSync" }, arguments: { table, after, limit } });
    },
    deleteAccount(payload) {
      return deleteHandler(payload);
    },
  };
}

async function seedFullScenario(world) {
  // 1. Departing user creates an owned child, shares it with coGuardian, adds progress + Lord's Day note & card.
  await world.push(departing, {
    id: op(1), table: "children", row_id: ownedChild, child_id: ownedChild,
    updated_at: stamp, payload: JSON.stringify({ name: "Departing Child", age: 7 }),
  });
  world.grant(ownedChild, "m-co-1", coGuardian);
  await world.push(
    departing,
    {
      id: op(2), table: "catechism_assignments", row_id: progress1, child_id: ownedChild,
      updated_at: stamp, payload: JSON.stringify({ catechism_slug: "catechizing-shorter-catechism", started_at: stamp, started_at_question: 1 }),
    },
    {
      id: op(3), table: "catechism_pacing", row_id: progress2, child_id: ownedChild,
      updated_at: stamp, payload: JSON.stringify({ catechism_slug: "catechizing-shorter-catechism", current_question: 5 }),
    },
    {
      id: op(4), table: "catechism_milestones", row_id: progress3, child_id: ownedChild,
      updated_at: stamp, payload: JSON.stringify({ catechism_slug: "catechizing-shorter-catechism", question: 1, state: "learned", review_count: 3 }),
    },
    {
      id: op(5), table: "lords_day_notes", row_id: noteId, note_id: noteId,
      updated_at: stamp, payload: JSON.stringify({ service_date: "2026-11-22", sermon_title: "The Golden Chain", created_at: stamp }),
    },
    {
      id: op(6), table: "note_cards", row_id: cardId, note_id: noteId,
      updated_at: stamp, payload: JSON.stringify({ kind: "key_point", body: "God works all things for good.", position: 0, edited_by_user: false, created_at: stamp }),
    },
  );

  // 2. Co-guardian owns a shared child (with departing + otherGuardian) and a private child.
  await world.push(coGuardian, {
    id: op(7), table: "children", row_id: sharedOtherChild, child_id: sharedOtherChild,
    updated_at: stamp, payload: JSON.stringify({ name: "CoGuardian Shared Child", age: 9 }),
  });
  world.grant(sharedOtherChild, "m-dep-1", departing);
  world.grant(sharedOtherChild, "m-oth-1", otherGuardian);
  await world.push(coGuardian, {
    id: op(8), table: "catechism_pacing", row_id: progress4, child_id: sharedOtherChild,
    updated_at: stamp, payload: JSON.stringify({ catechism_slug: "catechizing-shorter-catechism", current_question: 12 }),
  });
  await world.push(coGuardian, {
    id: op(9), table: "children", row_id: privateOtherChild, child_id: privateOtherChild,
    updated_at: stamp, payload: JSON.stringify({ name: "CoGuardian Private Child", age: 4 }),
  });
}

describe("sync account deletion hook (infra/SYNC.md)", () => {
  it("runs all 5 contract steps: disables first, deletes owned children/notes/rows, removes memberships, purges stream, and preserves co-guardian data", async () => {
    const world = createWorld();
    await seedFullScenario(world);

    const coGuardianSeqBefore = (await world.db.get(`account#${coGuardian}`, "sequence"))?.sequence;
    expect(coGuardianSeqBefore).toBeDefined();

    // Spy on order: disabled marker must be written before any removal or retirement.
    const order = [];
    const origPut = world.db.putConditional.bind(world.db);
    const origRemove = world.db.remove.bind(world.db);
    const origCommit = world.db.commit.bind(world.db);
    world.db.putConditional = async (pk, sk, expected, value) => {
      order.push(`put:${pk}:${sk}`);
      return origPut(pk, sk, expected, value);
    };
    world.db.remove = async (pk, sk) => {
      order.push(`remove:${pk}:${sk}`);
      return origRemove(pk, sk);
    };
    world.db.commit = async (items) => {
      order.push(`commit:${items.map((i) => `${i.pk}:${i.sk}`).join(",")}`);
      return origCommit(items);
    };

    const result = await world.deleteAccount({ sub: departing, product: "confessional" });
    expect(result).toEqual({ ok: true, sub: departing });

    // Step 1: disabled marker was the very first write.
    expect(order[0]).toBe(`put:account#${departing}:disabled`);

    // Account partition has ONLY the disabled marker (with version).
    const departingAccountItems = world.itemsFor(`account#${departing}`);
    expect(departingAccountItems.map((i) => i.sk)).toEqual(["disabled"]);
    expect(typeof departingAccountItems[0].version).toBe("string");

    // Disabled marker blocks subsequent push and pull even with an unexpired token.
    await expect(world.pull(departing, "children")).rejects.toThrow("Not authorized");
    await expect(world.push(departing, {
      id: op(99), table: "children", row_id: "99999999-9999-4999-8999-999999999999",
      child_id: "99999999-9999-4999-8999-999999999999", updated_at: later,
      payload: JSON.stringify({ name: "Zombie" }),
    })).rejects.toThrow("Not authorized");

    // Step 2: owned child access is retired with ONLY version and retired: true; all rows and catalog entries gone.
    const ownedChildAccess = await world.db.get(`child#${ownedChild}`, "access");
    expect(ownedChildAccess).toEqual({ pk: `child#${ownedChild}`, sk: "access", version: expect.any(String), retired: true });
    expect(world.itemsFor(`child#${ownedChild}`)).toEqual([ownedChildAccess]);
    expect(await world.db.get(`record#children#${ownedChild}`, "value")).toBeUndefined();
    expect(await world.db.get(`record#catechism_assignments#${progress1}`, "value")).toBeUndefined();
    expect(await world.db.get(`record#catechism_pacing#${progress2}`, "value")).toBeUndefined();
    expect(await world.db.get(`record#catechism_milestones#${progress3}`, "value")).toBeUndefined();
    // Co-guardian's reverse membership entry for departing user's child is gone.
    expect(await world.db.get(`account#${coGuardian}`, `member#${ownedChild}`)).toBeUndefined();

    // Step 3: owned Lord's Day note access is retired with ONLY version and retired: true; note & card rows gone.
    const ownedNoteAccess = await world.db.get(`note#${noteId}`, "access");
    expect(ownedNoteAccess).toEqual({ pk: `note#${noteId}`, sk: "access", version: expect.any(String), retired: true });
    expect(world.itemsFor(`note#${noteId}`)).toEqual([ownedNoteAccess]);
    expect(await world.db.get(`record#lords_day_notes#${noteId}`, "value")).toBeUndefined();
    expect(await world.db.get(`record#note_cards#${cardId}`, "value")).toBeUndefined();

    // Step 4: membership in co-guardian's child removed, preserving owner, other co-guardian, progress, and sequence.
    const sharedAccess = await world.db.get(`child#${sharedOtherChild}`, "access");
    expect(sharedAccess).toMatchObject({
      owner: coGuardian,
      guardians: { "m-oth-1": otherGuardian },
    });
    expect(sharedAccess.retired).toBeUndefined();
    expect(await world.db.get(`account#${departing}`, `member#${sharedOtherChild}`)).toBeUndefined();

    // Co-guardian's own children and progress survive completely and remain writable.
    const coChildren = await world.pull(coGuardian, "children");
    expect(coChildren.map((r) => r.id).sort()).toEqual([sharedOtherChild, privateOtherChild].sort());
    const coPacing = await world.pull(coGuardian, "catechism_pacing");
    expect(coPacing.map((r) => r.id)).toEqual([progress4]);
    expect((await world.db.get(`account#${coGuardian}`, "sequence"))?.sequence).toBe(coGuardianSeqBefore);

    // Other guardian still accesses the shared child, and coGuardian can still write to both of their children.
    await expect(world.push(otherGuardian, {
      id: op(10), table: "catechism_pacing", row_id: progress4, child_id: sharedOtherChild,
      updated_at: later, payload: JSON.stringify({ catechism_slug: "catechizing-shorter-catechism", current_question: 13 }),
    })).resolves.toEqual([{ id: op(10), status: "ACCEPTED", reason: null }]);
    await expect(world.push(coGuardian, {
      id: op(11), table: "children", row_id: privateOtherChild, child_id: privateOtherChild,
      updated_at: later, payload: JSON.stringify({ name: "Still Alive", age: 5 }),
    })).resolves.toEqual([{ id: op(11), status: "ACCEPTED", reason: null }]);
  });

  it("resumes cleanly after partial failures at every stage (mid-child, post-finalize, mid-note, mid-membership, mid-stream)", async () => {
    const failurePoints = [
      // Fail during child row deletion (after retiring child access, keeping owner/guardians)
      (call) => call === `remove:record#catechism_pacing#${progress2}:value`,
      // Fail during co-guardian reverse member removal
      (call) => call === `remove:account#${coGuardian}:member#${ownedChild}`,
      // Fail right after finalizing child access, before removing owned# index
      (call) => call === `remove:account#${departing}:owned#${ownedChild}`,
      // Fail during Lord's Day note card deletion
      (call) => call === `remove:record#note_cards#${cardId}:value`,
      // Fail during membership removal from another owner's child
      (call) => call.startsWith(`commit:child#${sharedOtherChild}:access`),
      // Fail during stream change# purge
      (call) => call.startsWith(`remove:account#${departing}:change#`),
      // Fail right before removing sequence
      (call) => call === `remove:account#${departing}:sequence`,
    ];

    for (const shouldFail of failurePoints) {
      const world = createWorld();
      await seedFullScenario(world);

      let injected = false;
      const origRemove = world.db.remove.bind(world.db);
      const origCommit = world.db.commit.bind(world.db);
      world.db.remove = async (pk, sk) => {
        const tag = `remove:${pk}:${sk}`;
        if (!injected && shouldFail(tag)) {
          injected = true;
          throw new Error(`injected failure at ${tag}`);
        }
        return origRemove(pk, sk);
      };
      world.db.commit = async (items) => {
        const tag = `commit:${items.map((i) => `${i.pk}:${i.sk}`).join(",")}`;
        if (!injected && shouldFail(tag)) {
          injected = true;
          throw new Error(`injected failure at ${tag}`);
        }
        return origCommit(items);
      };

      await expect(world.deleteAccount({ sub: departing, product: "confessional" })).rejects.toThrow("injected failure");
      expect(injected).toBe(true);

      // Disabled marker is already in place even after partial failure.
      expect(await world.db.get(`account#${departing}`, "disabled")).toBeDefined();

      // Retry succeeds and leaves exact clean end state.
      await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
      expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
      expect(await world.db.get(`child#${ownedChild}`, "access")).toEqual({
        pk: `child#${ownedChild}`, sk: "access", version: expect.any(String), retired: true,
      });
      expect(await world.db.get(`note#${noteId}`, "access")).toEqual({
        pk: `note#${noteId}`, sk: "access", version: expect.any(String), retired: true,
      });
      expect(await world.db.get(`account#${coGuardian}`, `member#${ownedChild}`)).toBeUndefined();
      expect((await world.db.get(`child#${sharedOtherChild}`, "access")).guardians).toEqual({ "m-oth-1": otherGuardian });

      // Idempotent second full run.
      await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
      expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
    }
  });

  it("deletes the account's family reading place and leaves another account's alone (TKL-1220)", async () => {
    const world = createWorld();
    // UUIDv5("family_reading:<sub>"): the only row id the server accepts for each account.
    const mine = "a0df1245-a5cb-57bb-82b8-78498c761618";
    const theirs = "f24ab59d-66d9-5204-8ea4-2f33cc8af6e2";
    const row = (id, rowId) => ({
      id, table: "family_reading", row_id: rowId, updated_at: stamp,
      payload: JSON.stringify({ last_chapter: "Gen.2", last_day: "2026-11-27" }),
    });
    await expect(world.push(departing, row(op(20), mine))).resolves.toMatchObject([{ status: "ACCEPTED" }]);
    await expect(world.push(coGuardian, row(op(21), theirs))).resolves.toMatchObject([{ status: "ACCEPTED" }]);

    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });

    expect(await world.db.get(`record#family_reading#${mine}`, "value")).toBeUndefined();
    expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
    expect(await world.db.get(`record#family_reading#${theirs}`, "value")).toBeDefined();
    await expect(world.pull(coGuardian, "family_reading")).resolves.toMatchObject([{ id: theirs }]);
    // Idempotent on retry.
    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
  });

  it("deletes the account's family reading row by its account-derived key even without an index entry (TKL-1220)", async () => {
    const world = createWorld();
    const mine = "a0df1245-a5cb-57bb-82b8-78498c761618";
    await expect(world.push(departing, {
      id: op(22), table: "family_reading", row_id: mine, updated_at: stamp,
      payload: JSON.stringify({ last_chapter: "Gen.2", last_day: "2026-11-27" }),
    })).resolves.toMatchObject([{ status: "ACCEPTED" }]);
    // Simulate a lost owned_record# index entry: deletion must still find the row from the subject.
    await world.db.remove(`account#${departing}`, `owned_record#family_reading#${mine}`);

    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
    expect(await world.db.get(`record#family_reading#${mine}`, "value")).toBeUndefined();
  });

  it("deletes catalog rows and records even when the container's access item is missing (TKL-1091)", async () => {
    const world = createWorld();
    await seedFullScenario(world);
    // Lose both access items while their rows still exist.
    world.rows.delete(JSON.stringify([`child#${ownedChild}`, "access"]));
    world.rows.delete(JSON.stringify([`note#${noteId}`, "access"]));

    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });

    expect(world.itemsFor(`child#${ownedChild}`)).toEqual([]);
    expect(world.itemsFor(`note#${noteId}`)).toEqual([]);
    for (const [table, id] of [
      ["children", ownedChild], ["catechism_assignments", progress1], ["catechism_pacing", progress2],
      ["catechism_milestones", progress3], ["lords_day_notes", noteId], ["note_cards", cardId],
    ]) {
      expect(await world.db.get(`record#${table}#${id}`, "value")).toBeUndefined();
    }
    expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
    // The co-guardian's own data is untouched.
    expect(await world.db.get(`record#catechism_pacing#${progress4}`, "value")).toBeDefined();
  });

  it("deletes an account with 2,000+ catalog rows in batched round trips that fit one DeleteAccount call (TKL-1091)", async () => {
    const world = createWorld();
    const set = (pk, sk, extra = {}) => world.rows.set(JSON.stringify([pk, sk]), { pk, sk, ...extra });
    const accountKey = `account#${departing}`;
    set(accountKey, `owned#${ownedChild}`, { version: "o1" });
    set(`child#${ownedChild}`, "access", { version: "a1", owner: departing, guardians: {} });
    set(accountKey, `owned_note#${noteId}`, { version: "o2" });
    set(`note#${noteId}`, "access", { version: "a2", owner: departing });
    const rowsPerContainer = 1200;
    for (let i = 0; i < rowsPerContainer; i++) {
      const id = `m-${i}`;
      set(`child#${ownedChild}`, `row#catechism_milestones#${id}`);
      set(`record#catechism_milestones#${id}`, "value", { payload: "{}" });
      set(`note#${noteId}`, `row#note_cards#${id}`);
      set(`record#note_cards#${id}`, "value", { payload: "{}" });
      set(accountKey, `change#${String(i).padStart(10, "0")}`);
    }
    set(accountKey, "sequence", { sequence: rowsPerContainer });

    // One store call is one DynamoDB round trip; a batch of up to 25 deletes is one BatchWriteItem.
    let roundTrips = 0;
    for (const name of ["get", "queryPrefix", "putConditional", "remove", "commit"]) {
      const orig = world.db[name].bind(world.db);
      world.db[name] = async (...args) => { roundTrips++; return orig(...args); };
    }
    let singleRemovesInBatches = 0;
    world.db.removeMany = async (keys) => {
      expect(keys.length).toBeLessThanOrEqual(25);
      roundTrips++;
      singleRemovesInBatches += keys.length;
      for (const { pk, sk } of keys) world.rows.delete(JSON.stringify([pk, sk]));
    };

    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });

    expect(world.itemsFor(`child#${ownedChild}`).map((i) => i.sk)).toEqual(["access"]);
    expect(world.itemsFor(`note#${noteId}`).map((i) => i.sk)).toEqual(["access"]);
    expect(world.itemsFor(accountKey).map((i) => i.sk)).toEqual(["disabled"]);
    expect([...world.rows.keys()].some((k) => k.includes("record#"))).toBe(false);
    expect(singleRemovesInBatches).toBe(5 * rowsPerContainer);
    // 6,000+ deletes; one at a time that is 6,000+ round trips (~60 s at 10 ms each, over the 25 s timeout).
    // Batched it is ~300, a few seconds even at 20 ms each.
    expect(roundTrips).toBeLessThan(400);
  });

  // The verify probe (TKL-1091 round 2): rows spread over realistic notes, not packed into two containers.
  function seedManyNotes(world, notes = 500, cardsPerNote = 3) {
    const set = (pk, sk, extra = {}) => world.rows.set(JSON.stringify([pk, sk]), { pk, sk, ...extra });
    const accountKey = `account#${departing}`;
    let catalogRows = 0;
    for (let n = 0; n < notes; n++) {
      const id = `bbbbbbbb-bbbb-4bbb-8bbb-${String(n).padStart(12, "0")}`;
      set(accountKey, `owned_note#${id}`, { version: `o${n}` });
      set(`note#${id}`, "access", { version: `a${n}`, owner: departing });
      set(`note#${id}`, `row#lords_day_notes#${id}`);
      set(`record#lords_day_notes#${id}`, "value", { payload: "{}" });
      catalogRows++;
      for (let c = 0; c < cardsPerNote; c++) {
        set(`note#${id}`, `row#note_cards#${id}-${c}`);
        set(`record#note_cards#${id}-${c}`, "value", { payload: "{}" });
        catalogRows++;
      }
      set(accountKey, `change#${String(n).padStart(10, "0")}`);
    }
    set(accountKey, "sequence", { sequence: notes });
    return catalogRows;
  }

  function withLatency(world, ms) {
    let calls = 0;
    for (const name of ["get", "queryPrefix", "putConditional", "remove", "removeMany", "commit"]) {
      const orig = world.db[name].bind(world.db);
      world.db[name] = async (...args) => {
        calls++;
        await new Promise((resolve) => setTimeout(resolve, ms));
        return orig(...args);
      };
    }
    return () => calls;
  }

  it("deletes 2,000 catalog rows spread over 500 notes well inside one call at real per-call latency (TKL-1091)", async () => {
    const world = createWorld();
    expect(seedManyNotes(world)).toBe(2000);
    // What one 1 ms timer really costs on this machine (often 2-3 ms on the loaded build Mac).
    let probe = performance.now();
    for (let i = 0; i < 50; i++) await new Promise((resolve) => setTimeout(resolve, 1));
    const perCall = (performance.now() - probe) / 50;
    const calls = withLatency(world, 1);

    const started = performance.now();
    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
    const elapsed = performance.now() - started;

    expect([...world.rows.keys()].some((k) => k.includes("record#") || k.includes("row#"))).toBe(false);
    expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
    // ~4,000 store calls. One after another that is a 4,000-call critical path: 40+ s at a real 10 ms per
    // DynamoDB call (the verify probe). Working on notes in parallel, the critical path must be under 1,000
    // calls (10 s at 10 ms each, well inside the 25 s timeout).
    expect(calls()).toBeGreaterThan(3500);
    expect(elapsed / perCall).toBeLessThan(1000);
  });

  it("stops before its deadline with a resumable 'not finished' error, and the retry finishes (TKL-1091)", async () => {
    const world = createWorld();
    seedManyNotes(world);
    let calls = 0;
    for (const name of ["get", "queryPrefix", "putConditional", "remove", "removeMany", "commit"]) {
      const orig = world.db[name].bind(world.db);
      world.db[name] = async (...args) => { calls++; return orig(...args); };
    }
    const handler = createDeleteHandler(world.db, { sleep: async () => {} });
    // A 25 s budget where every store call costs 10 ms: ~2,500 calls fit, the account needs ~4,000.
    const context = (budgetMs) => {
      const start = calls;
      return { getRemainingTimeInMillis: () => budgetMs - (calls - start) * 10 };
    };

    const first = context(25_000);
    const error = await handler({ sub: departing, product: "confessional" }, first).catch((e) => e);
    expect(error).toBeInstanceOf(Error);
    expect(error.name).toBe("SyncDeleteNotFinished");
    expect(error.message).toMatch(/not finished/);
    // It stopped with time to spare rather than being killed by the timeout.
    expect(first.getRemainingTimeInMillis()).toBeGreaterThan(1000);
    // Partway: sync is off, some notes are gone, others still indexed for the retry.
    expect(await world.db.get(`account#${departing}`, "disabled")).toBeDefined();
    const indexed = world.itemsFor(`account#${departing}`).filter((i) => i.sk.startsWith("owned_note#")).length;
    expect(indexed).toBeGreaterThan(0);
    expect(indexed).toBeLessThan(500);
    // Every note still holding rows is still indexed, so nothing is orphaned.
    for (const key of world.rows.keys()) {
      const [pk, sk] = JSON.parse(key);
      if (pk.startsWith("note#") && sk.startsWith("row#")) {
        expect(await world.db.get(`account#${departing}`, `owned_note#${pk.slice("note#".length)}`)).toBeDefined();
      }
    }

    // The caller (studio DeleteAccount) records the failure as pending and retries it; the retry finishes.
    // Each retry makes progress and the account is gone within a few tries.
    let result;
    let remaining = indexed;
    for (let attempt = 0; attempt < 5 && !result; attempt++) {
      try {
        result = await handler({ sub: departing, product: "confessional" }, context(25_000));
      } catch (e) {
        expect(e.name).toBe("SyncDeleteNotFinished");
        const now = world.itemsFor(`account#${departing}`).filter((i) => i.sk.startsWith("owned_note#")).length;
        expect(now).toBeLessThan(remaining);
        remaining = now;
      }
    }
    expect(result).toEqual({ ok: true, sub: departing });
    expect([...world.rows.keys()].some((k) => k.includes("record#") || k.includes("row#"))).toBe(false);
    expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
  });

  // The real store adapter over an in-memory DynamoDB that throttles BatchWriteItem: each batch drains one
  // item per call and succeeds on its 8th attempt (the TKL-1091 probe). Time is simulated: every call costs
  // CALL_MS and every backoff sleep advances the clock by its full length. `batchMs(attempt)` makes a batch call
  // slow; a call given an abortSignal (from `signalAfter` below) stops at the signal's time with an AbortError,
  // after its writes have landed, as a real request cancelled client-side may still have been applied.
  function throttledDynamo(rows, clock, { CALL_MS = 20, batchMs } = {}) {
    const k = (pk, sk) => JSON.stringify([pk, sk]);
    const attempts = new Map();
    const state = { throttled: true, batchCalls: 0, aborted: 0 };
    const cmd = (name) => class { constructor(input) { this.input = input; this.name = name; } };
    const commands = Object.fromEntries(
      ["GetCommand", "QueryCommand", "PutCommand", "DeleteCommand", "TransactWriteCommand", "BatchWriteCommand"]
        .map((n) => [n, cmd(n)]),
    );
    const conditionHolds = (input, current) => {
      if (!input.ConditionExpression) return true;
      if (input.ConditionExpression.startsWith("attribute_not_exists")) return current === undefined;
      return current?.version === input.ExpressionAttributeValues[":version"];
    };
    const signalAfter = (ms) => ({ at: clock.now + ms });
    const client = {
      async send(command, options) {
        const result = await apply(command);
        const at = options?.abortSignal?.at;
        if (at !== undefined && clock.now > at) {
          clock.now = at;
          state.aborted++;
          throw Object.assign(new Error("Request aborted"), { name: "AbortError" });
        }
        return result;
      },
    };
    async function apply({ name, input }) {
        clock.now += CALL_MS;
        switch (name) {
          case "GetCommand": {
            const item = rows.get(k(input.Key.pk, input.Key.sk));
            return { Item: item ? structuredClone(item) : undefined };
          }
          case "QueryCommand": {
            const pk = input.ExpressionAttributeValues[":pk"];
            const prefix = input.ExpressionAttributeValues[":prefix"];
            const Items = [...rows.values()]
              .filter((r) => r.pk === pk && r.sk.startsWith(prefix))
              .sort((a, b) => (a.sk < b.sk ? -1 : 1))
              .map((r) => structuredClone(r));
            return { Items };
          }
          case "PutCommand": {
            if (!conditionHolds(input, rows.get(k(input.Item.pk, input.Item.sk)))) {
              throw Object.assign(new Error("failed"), { name: "ConditionalCheckFailedException" });
            }
            rows.set(k(input.Item.pk, input.Item.sk), structuredClone(input.Item));
            return {};
          }
          case "DeleteCommand":
            rows.delete(k(input.Key.pk, input.Key.sk));
            return {};
          case "TransactWriteCommand": {
            for (const t of input.TransactItems) {
              const op = t.Put ?? t.ConditionCheck;
              if (!op) continue;
              const key = t.Put ? t.Put.Item : op.Key;
              if (!conditionHolds(op, rows.get(k(key.pk, key.sk)))) {
                throw Object.assign(new Error("cancelled"), {
                  name: "TransactionCanceledException",
                  CancellationReasons: input.TransactItems.map(() => ({ Code: "ConditionalCheckFailed" })),
                });
              }
            }
            for (const t of input.TransactItems) {
              if (t.Put) rows.set(k(t.Put.Item.pk, t.Put.Item.sk), structuredClone(t.Put.Item));
              if (t.Delete) rows.delete(k(t.Delete.Key.pk, t.Delete.Key.sk));
            }
            return {};
          }
          case "BatchWriteCommand": {
            state.batchCalls++;
            const [table] = Object.keys(input.RequestItems);
            const requests = input.RequestItems[table];
            // The last request stays unprocessed until the batch succeeds, so it identifies the batch.
            const last = requests.at(-1).DeleteRequest.Key;
            const id = k(last.pk, last.sk);
            const attempt = (attempts.get(id) ?? 0) + 1;
            attempts.set(id, attempt);
            if (batchMs) clock.now += batchMs(attempt);
            const processed = !state.throttled || attempt >= 8 ? requests : requests.slice(0, 1);
            for (const r of processed) rows.delete(k(r.DeleteRequest.Key.pk, r.DeleteRequest.Key.sk));
            const left = requests.slice(processed.length);
            return left.length ? { UnprocessedItems: { [table]: left } } : {};
          }
          default:
            throw new Error(`unexpected ${name}`);
        }
    }
    return { client, commands, state, signalAfter };
  }

  it("stops inside its deadline under sustained BatchWriteItem throttling, keeps every record discoverable, and finishes on retry (TKL-1134)", async () => {
    const world = createWorld();
    seedManyNotes(world, 4, 15); // 4 notes of 16 catalog rows: each container is a 25 + 7 batch pair, twice.
    const clock = { now: 0 };
    const dynamo = throttledDynamo(world.rows, clock);
    const sleep = async (ms) => { clock.now += ms; };
    const store = createDeleteStore(dynamo.client, "sync-table", dynamo.commands, { sleep });
    // The notes run concurrently on one shared clock, so every check sees at least the real elapsed time.
    const accountKey = `account#${departing}`;
    const handler = createDeleteHandler(store, { sleep });
    const context = (budgetMs) => {
      const start = clock.now;
      return { getRemainingTimeInMillis: () => budgetMs - (clock.now - start) };
    };

    const assertDiscoverable = async () => {
      // Every remaining record is still reachable: a row# catalog entry in a container the account still indexes.
      for (const key of world.rows.keys()) {
        const [pk] = JSON.parse(key);
        if (!pk.startsWith("record#")) continue;
        const [, table, id] = pk.split("#");
        const holder = [...world.rows.values()].find((r) => r.sk === `row#${table}#${id}`);
        expect(holder, `catalog row for ${pk}`).toBeDefined();
        const noteId = holder.pk.slice("note#".length);
        expect(world.rows.has(JSON.stringify([accountKey, `owned_note#${noteId}`])), `index for ${holder.pk}`).toBe(true);
      }
    };

    // Enough time for the first deadline check to pass (more than the 5 s margin), not enough for the
    // two throttled batches of the first pair (~7 s of backoff alone).
    const first = context(7000);
    const error = await handler({ sub: departing, product: "confessional" }, first).catch((e) => e);
    expect(error).toBeInstanceOf(Error);
    expect(error.name).toBe("SyncDeleteNotFinished");
    // Named error, before the Lambda deadline (not killed by its timeout).
    expect(first.getRemainingTimeInMillis()).toBeGreaterThan(0);
    expect(dynamo.state.batchCalls).toBeGreaterThan(1);
    await assertDiscoverable();
    expect(world.itemsFor(accountKey).filter((i) => i.sk.startsWith("owned_note#")).length).toBeGreaterThan(0);

    // The studio caller retries with a fresh 25 s budget each time; throttling goes on, yet each retry
    // stops in time or finishes, and the account is gone within a few tries.
    let result;
    for (let attempt = 0; attempt < 10 && !result; attempt++) {
      const ctx = context(25_000);
      try {
        result = await handler({ sub: departing, product: "confessional" }, ctx);
      } catch (e) {
        expect(e.name).toBe("SyncDeleteNotFinished");
        expect(ctx.getRemainingTimeInMillis()).toBeGreaterThan(0);
        await assertDiscoverable();
      }
    }
    expect(result).toEqual({ ok: true, sub: departing });
    expect([...world.rows.keys()].some((k) => k.includes("record#") || k.includes("row#"))).toBe(false);
    expect(world.itemsFor(accountKey).map((i) => i.sk)).toEqual(["disabled"]);
  });

  it("cancels a slow DynamoDB call at the deadline and stops with SyncDeleteNotFinished, not the Lambda timeout (TKL-1134)", async () => {
    // The TKL-1134 verify probe: the 8th attempt of a throttled batch passes its checkpoint with ~5 s left,
    // then the call itself takes 4.3 s. Unbounded, the hook overran its deadline.
    const world = createWorld();
    seedManyNotes(world, 4, 15);
    const clock = { now: 0 };
    const dynamo = throttledDynamo(world.rows, clock, { batchMs: (attempt) => (attempt === 8 ? 4300 : 0) });
    const sleep = async (ms) => { clock.now += ms; };
    const store = createDeleteStore(dynamo.client, "sync-table", dynamo.commands, { sleep, signalAfter: dynamo.signalAfter });
    const handler = createDeleteHandler(store, { sleep });
    const accountKey = `account#${departing}`;
    const context = (budgetMs) => {
      const start = clock.now;
      return { getRemainingTimeInMillis: () => budgetMs - (clock.now - start) };
    };
    const assertDiscoverable = () => {
      for (const key of world.rows.keys()) {
        const [pk] = JSON.parse(key);
        if (!pk.startsWith("record#")) continue;
        const [, table, id] = pk.split("#");
        const holder = [...world.rows.values()].find((r) => r.sk === `row#${table}#${id}`);
        expect(holder, `catalog row for ${pk}`).toBeDefined();
        const noteId = holder.pk.slice("note#".length);
        expect(world.rows.has(JSON.stringify([accountKey, `owned_note#${noteId}`])), `index for ${holder.pk}`).toBe(true);
      }
    };

    let result;
    let stopped = 0;
    for (let attempt = 0; attempt < 12 && !result; attempt++) {
      const ctx = context(25_000);
      try {
        result = await handler({ sub: departing, product: "confessional" }, ctx);
      } catch (e) {
        expect(e.name).toBe("SyncDeleteNotFinished");
        // Stopped with the abort margin still left, never past the deadline.
        expect(ctx.getRemainingTimeInMillis()).toBeGreaterThanOrEqual(1000);
        assertDiscoverable();
        stopped++;
      }
    }
    expect(stopped).toBeGreaterThan(0);
    expect(dynamo.state.aborted).toBeGreaterThan(0);
    expect(result).toEqual({ ok: true, sub: departing });
    expect([...world.rows.keys()].some((k) => k.includes("record#") || k.includes("row#"))).toBe(false);
    expect(world.itemsFor(accountKey).map((i) => i.sk)).toEqual(["disabled"]);
  });

  it("finishes what is in flight and reports the first error when one container fails (TKL-1091)", async () => {
    const world = createWorld();
    seedManyNotes(world, 40, 1);
    const orig = world.db.putConditional.bind(world.db);
    world.db.putConditional = async (pk, sk, expected, value) => {
      if (pk === "note#bbbbbbbb-bbbb-4bbb-8bbb-000000000007") throw new Error("boom");
      return orig(pk, sk, expected, value);
    };
    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).rejects.toThrow("boom");
    // The failed note keeps its rows and its index entry.
    expect(world.itemsFor("note#bbbbbbbb-bbbb-4bbb-8bbb-000000000007").length).toBe(3);
    expect(await world.db.get(`account#${departing}`, "owned_note#bbbbbbbb-bbbb-4bbb-8bbb-000000000007")).toBeDefined();
    world.db.putConditional = orig;
    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).resolves.toEqual({ ok: true, sub: departing });
    expect(world.itemsFor(`account#${departing}`).map((i) => i.sk)).toEqual(["disabled"]);
  });

  it("refuses invalid sub or wrong product, and never deletes a child owned by someone else", async () => {
    const world = createWorld();
    await seedFullScenario(world);

    await expect(world.deleteAccount({})).rejects.toThrow("Invalid subject");
    await expect(world.deleteAccount({ sub: "not-a-uuid", product: "confessional" })).rejects.toThrow("Invalid subject");
    await expect(world.deleteAccount({ sub: departing, product: "remix" })).rejects.toThrow("Unexpected product");

    // Simulate a stray owned# entry pointing to another user's child: must not touch that child.
    world.rows.set(JSON.stringify([`account#${departing}`, `owned#${privateOtherChild}`]), {
      pk: `account#${departing}`, sk: `owned#${privateOtherChild}`, version: "stray",
    });
    await expect(world.deleteAccount({ sub: departing, product: "confessional" })).rejects.toThrow("Ownership mismatch");
    const otherAccess = await world.db.get(`child#${privateOtherChild}`, "access");
    expect(otherAccess.owner).toBe(coGuardian);
    expect(otherAccess.retired).toBeUndefined();
    expect(await world.db.get(`record#children#${privateOtherChild}`, "value")).toBeDefined();
  });
});

describe("sync delete DynamoDB store adapter", () => {
  class GetCommand { constructor(input) { this.input = input; } }
  class QueryCommand extends GetCommand {}
  class PutCommand extends GetCommand {}
  class DeleteCommand extends GetCommand {}
  class TransactWriteCommand extends GetCommand {}
  class BatchWriteCommand extends GetCommand {}

  it("removes many keys in BatchWriteItem chunks of 25 and retries unprocessed items", async () => {
    const keys = Array.from({ length: 60 }, (_, i) => ({ pk: "child#c", sk: `row#t#${i}` }));
    const send = vi.fn()
      .mockResolvedValueOnce({ UnprocessedItems: { "sync-table": [{ DeleteRequest: { Key: keys[3] } }] } })
      .mockResolvedValue({});
    const sleep = vi.fn(async () => {});
    const store = createDeleteStore({ send }, "sync-table", {
      GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand, BatchWriteCommand,
    }, { sleep });

    await store.removeMany(keys);
    const batches = send.mock.calls.map(([cmd]) => cmd.input.RequestItems["sync-table"]);
    expect(send.mock.calls.every(([cmd]) => cmd instanceof BatchWriteCommand)).toBe(true);
    const sizes = batches.map((b) => b.length);
    expect(sizes.filter((n) => n === 25)).toHaveLength(2);
    expect(sizes).toContain(10);
    expect(sizes).toContain(1); // the retried unprocessed item
    expect(batches.flat().map((r) => r.DeleteRequest.Key.sk).sort()).toEqual([...keys.map((k) => k.sk), keys[3].sk].sort());
    expect(sleep).toHaveBeenCalled();
    await store.removeMany([]);
    expect(send).toHaveBeenCalledTimes(4);
  });

  it("checks the deadline before every retry of unprocessed items and stops there (TKL-1134)", async () => {
    const key = { pk: "child#c", sk: "row#t#1" };
    const send = vi.fn().mockResolvedValue({ UnprocessedItems: { "sync-table": [{ DeleteRequest: { Key: key } }] } });
    const sleep = vi.fn(async () => {});
    const store = createDeleteStore({ send }, "sync-table", {
      GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand, BatchWriteCommand,
    }, { sleep });
    let checks = 0;
    const checkpoint = () => {
      checks++;
      if (checks === 3) throw Object.assign(new Error("late"), { name: "SyncDeleteNotFinished" });
    };
    await expect(store.removeMany([key], { checkpoint })).rejects.toThrow("late");
    // First attempt, then two retries were checked; the third check stopped it before a third sleep.
    expect(send).toHaveBeenCalledTimes(3);
    expect(sleep).toHaveBeenCalledTimes(2);
  });

  it("bounds every DynamoDB call to the invocation's time left, less a margin, once given a deadline (TKL-1134)", async () => {
    const send = vi.fn(async (_cmd, options) => {
      if (options?.abortSignal?.ms === 0) throw Object.assign(new Error("Request aborted"), { name: "AbortError" });
      return { Items: [] };
    });
    const signalAfter = vi.fn((ms) => ({ ms }));
    const base = createDeleteStore({ send }, "sync-table", {
      GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand, BatchWriteCommand,
    }, { signalAfter });
    // Without a deadline, calls are unbounded.
    await base.get("account#u", "disabled");
    expect(send.mock.calls[0][1]?.abortSignal).toBeUndefined();

    let left = 9000;
    const store = base.withDeadline(() => left);
    await store.get("account#u", "disabled");
    await store.queryPrefix("account#u", "change#");
    await store.putConditional("account#u", "disabled", undefined, { version: "v" });
    await store.remove("account#u", "sequence");
    await store.commit([{ pk: "account#u", sk: "member#c", del: true }]);
    await store.removeMany([{ pk: "child#c", sk: "row#t#1" }]);
    expect(send.mock.calls.slice(1).map(([, o]) => o.abortSignal)).toEqual(Array(6).fill({ ms: 8000 }));

    // With no time left a call is not started, and an aborted call becomes the hook's named error.
    left = 500;
    await expect(store.get("account#u", "disabled")).rejects.toMatchObject({ name: "SyncDeleteNotFinished" });
    left = 1000;
    await expect(store.remove("account#u", "sequence")).rejects.toMatchObject({ name: "SyncDeleteNotFinished" });
    // Other errors pass through unchanged.
    send.mockRejectedValueOnce(Object.assign(new Error("throttled"), { name: "ProvisionedThroughputExceededException" }));
    left = 9000;
    await expect(store.get("account#u", "disabled")).rejects.toMatchObject({ name: "ProvisionedThroughputExceededException" });
  });

  it("throws when unprocessed items never drain", async () => {
    const key = { pk: "child#c", sk: "row#t#1" };
    const send = vi.fn().mockResolvedValue({ UnprocessedItems: { "sync-table": [{ DeleteRequest: { Key: key } }] } });
    const store = createDeleteStore({ send }, "sync-table", {
      GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand, BatchWriteCommand,
    }, { sleep: async () => {} });
    await expect(store.removeMany([key])).rejects.toThrow("Unprocessed");
  });

  it("paginates consistent prefix queries, runs conditional puts/commits, and deletes items", async () => {
    const send = vi.fn()
      .mockResolvedValueOnce({ Items: [{ pk: "account#u", sk: "change#1" }], LastEvaluatedKey: { pk: "account#u", sk: "change#1" } })
      .mockResolvedValueOnce({ Items: [{ pk: "account#u", sk: "change#2" }] })
      .mockResolvedValueOnce({})
      .mockRejectedValueOnce(Object.assign(new Error("exists"), { name: "ConditionalCheckFailedException" }))
      .mockResolvedValueOnce({})
      .mockResolvedValueOnce({});

    const store = createDeleteStore({ send }, "sync-table", {
      GetCommand, QueryCommand, PutCommand, DeleteCommand, TransactWriteCommand,
    });

    const queried = await store.queryPrefix("account#u", "change#");
    expect(queried).toEqual([{ pk: "account#u", sk: "change#1" }, { pk: "account#u", sk: "change#2" }]);
    expect(send.mock.calls[0][0].input).toMatchObject({
      TableName: "sync-table",
      KeyConditionExpression: "#pk = :pk AND begins_with(#sk, :prefix)",
      ConsistentRead: true,
    });
    expect(send.mock.calls[1][0].input.ExclusiveStartKey).toEqual({ pk: "account#u", sk: "change#1" });

    await expect(store.putConditional("account#u", "disabled", undefined, { version: "v1" })).resolves.toBe(true);
    await expect(store.putConditional("account#u", "disabled", undefined, { version: "v2" })).resolves.toBe(false);

    await expect(store.commit([
      { pk: "child#c", sk: "access", expected: "v1", value: { version: "v2", owner: "o", guardians: {} } },
      { pk: "account#u", sk: "member#c", del: true },
    ])).resolves.toBe(true);
    expect(send.mock.calls[4][0].input.TransactItems).toMatchObject([
      { Put: { TableName: "sync-table", ConditionExpression: "#version = :version" } },
      { Delete: { TableName: "sync-table", Key: { pk: "account#u", sk: "member#c" } } },
    ]);

    await store.remove("account#u", "sequence");
    expect(send.mock.calls[5][0].input).toMatchObject({
      TableName: "sync-table", Key: { pk: "account#u", sk: "sequence" },
    });
  });
});
