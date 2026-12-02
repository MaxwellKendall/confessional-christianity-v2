// TKL-1195: the website draws from the app's Chapel design system. The web
// tokens are parsed against DesignSystem.swift and QuoteCard.swift, so the two
// cannot drift, and no screen holds a hex of its own.
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const root = path.resolve(__dirname, '..');
const read = (p: string) => readFileSync(path.join(root, p), 'utf8');

const css = read('src/app/globals.css');
const designSystem = read('ios/App/Sources/DesignSystem.swift');
const quoteCard = read('ios/DomainKit/Sources/DomainKit/QuoteCard/QuoteCard.swift');

// `ccInk2` → `cc-ink-2`, `ccDangerFill` → `cc-danger-fill`
const kebab = (swiftName: string) => swiftName
  .replace(/([a-z])([A-Z0-9])/g, '$1-$2')
  .toLowerCase();

const hex = (value: string, alpha?: string) => {
  const rgb = value.toLowerCase().padStart(6, '0');
  if (alpha === undefined || Number(alpha) === 1) return `#${rgb}`;
  return `#${rgb}${Math.round(Number(alpha) * 255).toString(16).padStart(2, '0')}`;
};

// The custom properties declared inside a block, by name.
const block = (source: string, opener: RegExp) => {
  const start = source.search(opener);
  expect(start, String(opener)).toBeGreaterThanOrEqual(0);
  const open = source.indexOf('{', start);
  let depth = 0;
  for (let i = open; i < source.length; i += 1) {
    if (source[i] === '{') depth += 1;
    if (source[i] === '}') depth -= 1;
    if (depth === 0) return source.slice(open + 1, i);
  }
  throw new Error(`unclosed block ${opener}`);
};
const props = (body: string) => Object.fromEntries(
  [...body.matchAll(/--([\w-]+):\s*([^;]+);/g)].map((m) => [m[1], m[2].trim().toLowerCase()]),
);

const lightProps = props(block(css, /:root\s*\{/));
const darkProps = props(block(block(css, /@media \(prefers-color-scheme: dark\)/), /:root\s*\{/));

const swiftPairs = [...designSystem.matchAll(
  /static let (cc\w+) = Color\(light: 0x(\w+), dark: 0x(\w+)(?:, lightAlpha: ([\d.]+), darkAlpha: ([\d.]+))?\)/g,
)].map(([, name, light, dark, lightAlpha, darkAlpha]) => ({
  name,
  light: hex(light, lightAlpha),
  dark: hex(dark, darkAlpha),
}));

describe('Chapel colours on the web', () => {
  it('finds every light/dark colour in DesignSystem.swift', () => {
    expect(swiftPairs.map((p) => p.name)).toEqual(expect.arrayContaining([
      'ccPaper', 'ccSurface', 'ccFill', 'ccLine', 'ccInk', 'ccInk2', 'ccInk3',
      'ccChapel', 'ccOnChapel', 'ccGilt', 'ccDanger', 'ccDangerFill', 'ccHeroTrack',
    ]));
  });

  it.each(swiftPairs)('$name has the same light and dark value', ({ name, light, dark }) => {
    expect(lightProps[kebab(name)], `light --${kebab(name)}`).toBe(light);
    expect(darkProps[kebab(name)], `dark --${kebab(name)}`).toBe(dark);
  });

  it('carries the single-value colours', () => {
    const onGilt = designSystem.match(/static let ccOnGilt = Color\(hex: 0x(\w+)\)/)![1];
    expect(lightProps['cc-on-gilt']).toBe(hex(onGilt));
    const shadow = designSystem.match(/static let ccShadow = Color\(hex: 0x(\w+)\)\.opacity\(([\d.]+)\)/)!;
    expect(lightProps['cc-shadow']).toBe(hex(shadow[1], shadow[2]));
  });
});

describe('QuoteCard palettes on the web', () => {
  const palettes = [...quoteCard.matchAll(/static let (\w+) = Self\(name: "\w+", ([^)]+)\)/g)];

  it('finds all nine', () => {
    expect(palettes.map((p) => p[1])).toEqual([
      'vellum', 'psalter', 'cloister', 'vespers', 'hymnal', 'lectern', 'ironstone', 'ember', 'puritan',
    ]);
  });

  it.each(palettes.map((p) => [p[1], p[2]]))('%s has every role', (name, fields) => {
    for (const [, role, value] of fields.matchAll(/(\w+): 0x(\w+)/g)) {
      expect(lightProps[`qc-${name}-${role}`], `--qc-${name}-${role}`).toBe(hex(value));
    }
  });
});

describe('Chapel scales on the web', () => {
  const swiftScale = (enumName: string) => Object.fromEntries(
    [...block(designSystem, new RegExp(`enum ${enumName}\\s*\\{`)).matchAll(/static let (\w+): CGFloat = ([\d.]+)/g)]
      .map((m) => [m[1], m[2]]),
  );

  it.each(Object.entries(swiftScale('ChapelSpace')))('space %s is %spx', (name, value) => {
    expect(lightProps[`cc-space-${kebab(name)}`]).toBe(`${value}px`);
  });

  it.each(Object.entries(swiftScale('ChapelRadius')))('radius %s is %spx', (name, value) => {
    expect(lightProps[`cc-radius-${kebab(name)}`]).toBe(`${value}px`);
  });

  it('has the type roles and the hairline', () => {
    for (const role of ['title', 'h2', 'label-caps', 'reading', 'ui']) {
      expect(lightProps[`cc-type-${role}`], `--cc-type-${role}`).toBeDefined();
    }
    expect(lightProps['cc-hairline']).toBe('1px');
  });

  it('follows the system setting, with no toggle', () => {
    expect(css).toContain('color-scheme: light dark');
    expect(css).not.toMatch(/\.dark\b|data-theme/);
  });

  it('no longer carries the pre-Chapel handoff palette', () => {
    expect(css).not.toMatch(/design_handoff|#e9e6dd|#faf9f6|#211e19|#ab7e2e/i);
  });
});

describe('no hex outside the token block', () => {
  const files = readdirSync(path.join(root, 'src'), { recursive: true })
    .map(String)
    .filter((f) => /\.(tsx|css)$/.test(f) && f !== path.join('app', 'globals.css'));

  it('scans the screens', () => {
    expect(files.length).toBeGreaterThan(20);
  });

  it.each(files)('src/%s has no hex colour', (file) => {
    expect(read(path.join('src', file))).not.toMatch(/#[0-9a-f]{3,8}\b(?![\w-])/i);
  });

  it('keeps every hex in globals.css inside a token declaration', () => {
    const stray = css.split('\n').filter((line) => /#[0-9a-f]{3,8}\b/i.test(line) && !/^\s*--[\w-]+:\s*#/.test(line));
    expect(stray).toEqual([]);
  });
});
