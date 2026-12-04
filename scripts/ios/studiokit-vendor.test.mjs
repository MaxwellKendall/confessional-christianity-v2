// TKL-965: ios/StudioKit is a vendored copy of studio-platform's StudioKit; edits start upstream.
import { describe, expect, it } from "vitest";
import { cpSync, mkdtempSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { VENDOR_DIR, checkStudioKit } from "./studiokit-vendor.mjs";

describe("ios/StudioKit", () => {
  it("matches its VENDORED.json", () => {
    expect(checkStudioKit()).toEqual([]);
  });

  it("fails when a file was edited by hand", () => {
    const dir = mkdtempSync(join(tmpdir(), "studiokit-"));
    cpSync(VENDOR_DIR, dir, { recursive: true });
    writeFileSync(join(dir, "Sources/StudioAuth/StudioAuth.swift"), "// edited by hand\n");
    expect(checkStudioKit(dir)).toEqual(["Sources/StudioAuth/StudioAuth.swift was edited (change it in studio-platform and re-vendor)"]);
  });
});
