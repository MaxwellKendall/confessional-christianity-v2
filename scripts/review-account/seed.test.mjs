// TKL-1226: the App Review demo account is seeded with kept sermons through account sync.
import { describe, expect, it, vi } from "vitest";
import { changesFor, lastSundays, pushAll, SERMONS, uuidFor } from "./seed.mjs";

const NOW = new Date("2026-12-03T17:00:00.000Z"); // a Thursday

describe("lastSundays", () => {
  it("is the most recent Sundays before now, newest first, at noon UTC", () => {
    expect(lastSundays(3, NOW).map((d) => d.toISOString())).toEqual([
      "2026-11-29T12:00:00.000Z", "2026-11-22T12:00:00.000Z", "2026-11-15T12:00:00.000Z",
    ]);
  });
});

describe("changesFor", () => {
  const changes = changesFor(NOW);
  const notes = changes.filter((c) => c.table === "lords_day_notes");
  const cards = changes.filter((c) => c.table === "note_cards");

  it("seeds several kept sermons, each with cards, notes before their cards", () => {
    expect(notes.length).toBe(SERMONS.length);
    expect(SERMONS.length).toBeGreaterThanOrEqual(3);
    for (const note of notes) {
      const own = cards.filter((c) => c.note_id === note.note_id);
      expect(own.length).toBeGreaterThanOrEqual(4);
      expect(changes.indexOf(note)).toBeLessThan(Math.min(...own.map((c) => changes.indexOf(c))));
    }
  });

  it("keeps the same row ids on every run, so a re-seed updates instead of duplicating", () => {
    const again = changesFor(new Date(NOW.getTime() + 7 * 864e5));
    expect(again.map((c) => c.row_id)).toEqual(changes.map((c) => c.row_id));
    expect(new Set(changes.map((c) => c.id)).size).toBe(changes.length);
    expect(uuidFor("a")).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
  });

  it("follows the sync contract (infra/SYNC.md)", () => {
    for (const n of notes) {
      expect(n.row_id).toBe(n.note_id);
      expect(n.child_id).toBeUndefined();
      const p = JSON.parse(n.payload);
      expect(Object.keys(p).sort()).toEqual(["church", "created_at", "extracted_text", "passage_ref", "preacher", "sermon_title", "service_date"]);
      expect(p.service_date).toMatch(/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/);
    }
    for (const c of cards) {
      const p = JSON.parse(c.payload);
      expect(["key_point", "quote", "verse"]).toContain(p.kind);
      expect(Number.isInteger(p.position) && p.position >= 0).toBe(true);
      expect(typeof p.edited_by_user).toBe("boolean");
      if (p.kind === "verse") { expect(p.verse_ref).toBeTruthy(); expect(p.body).toBe(""); }
      else expect(p.body.length).toBeGreaterThan(0);
      expect(Buffer.byteLength(c.payload)).toBeLessThanOrEqual(4096);
    }
    for (const c of changes) {
      expect(c.updated_at).toBe(NOW.toISOString());
      expect(c.deleted_at).toBeUndefined();
    }
  });
});

describe("pushAll", () => {
  it("sends batches of at most 20 with the token, and fails on anything not ACCEPTED", async () => {
    const changes = changesFor(NOW);
    const fetch = vi.fn(async (_url, init) => {
      const { variables } = JSON.parse(init.body);
      expect(variables.changes.length).toBeLessThanOrEqual(20);
      expect(init.headers.Authorization).toBe("tok");
      return { ok: true, json: async () => ({ data: { pushSync: variables.changes.map((c) => ({ id: c.id, status: "ACCEPTED", reason: null })) } }) };
    });
    expect(await pushAll(changes, { url: "https://x/graphql", token: "tok", fetch })).toBe(changes.length);
    expect(fetch).toHaveBeenCalledTimes(Math.ceil(changes.length / 20));

    const refuse = vi.fn(async (_url, init) => {
      const { variables } = JSON.parse(init.body);
      return { ok: true, json: async () => ({ data: { pushSync: variables.changes.map((c, i) => ({ id: c.id, status: i ? "ACCEPTED" : "REJECTED", reason: "INVALID_INPUT" })) } }) };
    });
    await expect(pushAll(changes, { url: "https://x/graphql", token: "tok", fetch: refuse })).rejects.toThrow(/REJECTED/);
  });
});
