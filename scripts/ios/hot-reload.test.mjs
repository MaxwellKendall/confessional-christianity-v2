// TKL-1269: the app opts into the factory's hot reload (TKL-1249) without carrying the engine.
import { describe, expect, it } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dirname, "..", "..");
const app = join(root, "ios", "App");
const read = (...p) => readFileSync(join(...p), "utf8");

// The screens agents iterate on: each ends its body with `.hotReload()`, or a reload keeps drawing the old view.
const SCREENS = [
  "Sources/RootView.swift",
  "Sources/Home/TodayView.swift",
  "Sources/Catechism/CatechismTabView.swift",
  "Sources/LordsDay/LordsDayTabView.swift",
  "Sources/LordsDay/LordsDayLandingView.swift",
  "Sources/LordsDay/LordsDayReelView.swift",
  "Sources/LordsDay/ReviewView.swift",
];

describe("hot reload", () => {
  it("has the app half in the app target", () => {
    const src = read(app, "Sources/HotReload.swift");
    expect(src).toContain("func hotReload() -> some View");
    expect(src).toContain('Notification.Name("INJECTION_BUNDLE_NOTIFICATION")');
  });

  it("keeps the store and its observer out of release builds", () => {
    const src = read(app, "Sources/HotReload.swift");
    const store = src.indexOf("final class HotReloadStore");
    expect(store).toBeGreaterThan(-1);
    expect(src.lastIndexOf("#if DEBUG", store)).toBeGreaterThan(src.lastIndexOf("#endif", store));
  });

  it.each(SCREENS)("%s redraws on reload", (file) => {
    expect(read(app, file)).toMatch(/\n\s+\.hotReload\(\)/);
  });

  it("links no engine into the app", () => {
    expect(read(app, "project.yml")).not.toMatch(/Injection|HotReload/i);
  });

  it("gitignores the warm-up file hotreload.js writes", () => {
    expect(read(root, ".gitignore")).toContain("ios/App/Sources/HotReloadWarmup.swift");
  });

  it("documents it in CLAUDE.md", () => {
    expect(read(root, "CLAUDE.md")).toMatch(/^## Hot reload/m);
  });

  it("keeps the HotReload sources out of the widget", () => {
    expect(existsSync(join(app, "Widget", "Sources", "HotReload.swift"))).toBe(false);
  });
});
