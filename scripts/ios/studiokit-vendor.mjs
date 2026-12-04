#!/usr/bin/env node
/**
 * TKL-965: the iOS app signs in through studio-platform's StudioKit (StudioAuth). studio-platform is private and
 * keeps its Swift package in `swift/` (not at a repo root SPM can fetch), so the app builds against a vendored copy
 * at ios/StudioKit, as with @studio/auth and @studio/appstore. VENDORED.json records the upstream commit and a
 * sha256 per file; `checkStudioKit` fails when the copy was edited by hand, so every change starts upstream.
 *
 *   node scripts/ios/studiokit-vendor.mjs [~/dev/studio-platform]   re-vendor from a clean studio-platform checkout
 */
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { homedir } from "node:os";

const here = dirname(fileURLToPath(import.meta.url));
export const VENDOR_DIR = resolve(here, "../../ios/StudioKit");
const MANIFEST = "VENDORED.json";
const SOURCE = "MaxwellKendall/studio-platform swift";

const sha256 = (path) => createHash("sha256").update(readFileSync(path)).digest("hex");

/** Problems with the vendored copy (empty when it matches its manifest). */
export function checkStudioKit(dir = VENDOR_DIR) {
  const manifestPath = join(dir, MANIFEST);
  if (!existsSync(manifestPath)) return [`${MANIFEST} is missing`];
  const { files } = JSON.parse(readFileSync(manifestPath, "utf8"));
  const problems = [];
  for (const [file, hash] of Object.entries(files)) {
    const path = join(dir, file);
    if (!existsSync(path)) problems.push(`${file} is missing`);
    else if (sha256(path) !== hash) problems.push(`${file} was edited (change it in studio-platform and re-vendor)`);
  }
  return problems;
}

export function vendorStudioKit(platformRoot, dir = VENDOR_DIR) {
  const git = (...args) => execFileSync("git", ["-C", platformRoot, ...args], { encoding: "utf8" }).trim();
  if (git("status", "--porcelain", "--", "swift")) throw new Error("studio-platform swift/ has uncommitted changes");
  const commit = git("rev-parse", "--short=12", "HEAD");
  const tracked = git("ls-files", "--", "swift").split("\n").filter(Boolean);
  rmSync(dir, { recursive: true, force: true });
  const files = {};
  for (const path of tracked) {
    const rel = path.replace(/^swift\//, "");
    mkdirSync(dirname(join(dir, rel)), { recursive: true });
    cpSync(join(platformRoot, path), join(dir, rel));
    files[rel] = sha256(join(dir, rel));
  }
  const manifest = {
    note: "Vendored copy. Do not edit: change it in studio-platform, then run `node scripts/ios/studiokit-vendor.mjs`.",
    source: SOURCE,
    commit,
    files,
  };
  writeFileSync(join(dir, MANIFEST), `${JSON.stringify(manifest, null, 2)}\n`);
  return manifest;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const root = resolve(process.argv[2] ?? join(homedir(), "dev/studio-platform"));
  const manifest = vendorStudioKit(root);
  console.log(`Vendored StudioKit ${manifest.commit}: ${Object.keys(manifest.files).length} files → ios/StudioKit`);
}
