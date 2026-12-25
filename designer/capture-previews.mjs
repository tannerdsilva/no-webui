// preview screenshots: full-page captures of the compiled previews, light + dark.
// usage: node designer/capture-previews.mjs [--width 1440] [--out <dir>] [--check] [--verify-url <base>]
//
// the sheet a capture injects is the BUILD-EMITTED SERVED sheet — the exact
// bytes `DesignSystemAssets.minifiedCss` serves at `/__assets/css.<sha>` — not
// the designer working file (`designer/assets/design-system.css`, which carries
// comments, no `@layer webui.utilities` block and no derived dark pass). the
// canonical source is the generated `Assets+Generated.swift` that
// `WebUIBuildPlugin` emits under `.build/plugins/outputs/...`: `WebUIAssets.cssMinified`
// (the full sheet) and `WebUIAssets.cssShards` (the pruned page shards). the
// script FAILS (non-zero exit, clear message) when:
//   - the generated assets are absent (no build yet) or carry no `cssMinified`;
//   - a preview page links `/__assets/css.<sha>` and no build-emitted sheet has
//     that content address (stale artifact or stale build — the preview would
//     be rendered from bytes the server never serves);
//   - `--verify-url <base>` is given and the sheet the server answers for the
//     tag hashes to different bytes.
// the served-sheet sha is recorded on every result and printed, so a preview
// built from a stale sheet is detectable.
//
// two things a file:// load cannot do for itself, handled here:
//
// 1. the compiled showcase links its sheet at the *content-addressed server
//    path* (`/__assets/css.<hash>`), which resolves to nothing on the local
//    filesystem — so the served sheet bytes are injected and the capture shows
//    the styled page instead of an unstyled dump.
// 2. Chromium refuses a capture past ~16384 device px on either axis, and the
//    showcase page is taller than that — the capture scale is reduced to fit
//    one file per page+theme, and the chosen scale is reported.
import { chromium } from 'playwright';
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '..');
const args = process.argv.slice(2);
const argValue = (name) => {
  const i = args.indexOf(name);
  return i !== -1 && i + 1 < args.length ? args[i + 1] : null;
};
let width = 1440;
if (argValue('--width')) width = parseInt(argValue('--width'), 10);
const outArg = argValue('--out');
const outDir = outArg ? path.resolve(outArg) : path.join(root, 'designer/previews/screenshots');
const checkOnly = args.includes('--check');
const verifyUrl = argValue('--verify-url');

const sha256 = (bytes) => createHash('sha256').update(bytes).digest('hex');

// --- the build-emitted served sheet ------------------------------------------
// recursive find of the plugin-emitted `Assets+Generated.swift`.
function findGeneratedAssets(dir) {
  let entries;
  try { entries = readdirSync(dir); } catch { return null; }
  for (const name of entries) {
    const p = path.join(dir, name);
    let st;
    try { st = statSync(p); } catch { continue; }
    if (st.isDirectory()) {
      const hit = findGeneratedAssets(p);
      if (hit) return hit;
    } else if (name === 'Assets+Generated.swift') {
      return p;
    }
  }
  return null;
}

// read one Swift multiline string literal emitted by `emitString` (each line
// prefixed with four spaces; backslashes doubled).
function swiftMultiline(src, marker) {
  const start = src.indexOf(marker);
  if (start === -1) return null;
  const bodyStart = start + marker.length;
  const end = src.indexOf('\n    """', bodyStart);
  if (end === -1) return null;
  const body = src.slice(bodyStart, end)
    .split('\n')
    .map((line) => (line.startsWith('    ') ? line.slice(4) : line))
    .join('\n');
  return body.replace(/\\\\/g, '\\');
}

const generatedPath = findGeneratedAssets(path.join(root, '.build/plugins/outputs'));
if (!generatedPath) {
  console.error('FAIL: the build-emitted sheet is absent — no Assets+Generated.swift under .build/plugins/outputs.');
  console.error('      run `swift build --disable-sandbox` (WebUIBuildPlugin emits WebUIAssets) and retry.');
  process.exit(1);
}
const generated = readFileSync(generatedPath, 'utf8');
const fullSheet = swiftMultiline(generated, 'public static let cssMinified: String = """\n');
if (!fullSheet || fullSheet.length === 0) {
  console.error('FAIL: WebUIAssets.cssMinified is absent in ' + generatedPath);
  console.error('      the served sheet has not been emitted — rebuild with `swift build --disable-sandbox`.');
  process.exit(1);
}
const fullSheetSha = sha256(Buffer.from(fullSheet, 'utf8'));

// the pruned page shards, keyed by their content address (sha256 of the bytes).
const shardsBySha = new Map();
{
  const re = /name: "([^"]+)",[\s\S]*?css: cssShardText(\d+)/g;
  let m;
  while ((m = re.exec(generated)) !== null) {
    const [, name, index] = m;
    const text = swiftMultiline(generated, 'private static let cssShardText' + index + ': String = """\n');
    if (text === null) continue;
    const bytes = Buffer.from(text, 'utf8');
    shardsBySha.set(sha256(bytes), { name, css: text });
  }
}

const DEVICE_PX_LIMIT = 16000;
const targets = [
  { name: 'showcase', file: 'designer/previews/showcase.html' },
  { name: 'design-system', file: 'designer/previews/designer-preview.html' },
];

// resolve the sheet bytes a preview page is served: a page that links the
// content-addressed route must resolve to an emitted shard whose sha is the
// link's tag; a page that links the working file (designer-preview) is served
// the full minified sheet.
function servedSheetFor(target) {
  const html = readFileSync(path.join(root, target.file), 'utf8');
  const link = html.match(/\/__assets\/css\.([0-9a-f]{64})/);
  if (link) {
    const tag = link[1];
    const shard = shardsBySha.get(tag);
    if (!shard) {
      console.error(`FAIL: ${target.file} links /__assets/css.${tag}, but no build-emitted sheet has that content address.`);
      console.error('      the preview artifact is stale (regenerate with `swift package --disable-sandbox plugin showcase --allow-writing-to-package-directory`)');
      console.error('      or the build is stale (rebuild with `swift build --disable-sandbox`).');
      process.exit(1);
    }
    const css = shard.css;
    const sha = sha256(Buffer.from(css, 'utf8'));
    if (sha !== tag) {
      console.error(`FAIL: ${target.file} links css.${tag} but the sheet resolves to sha ${sha} — the served bytes do not match the content address.`);
      process.exit(1);
    }
    return { css, sha, kind: 'shard', name: shard.name, link: '/__assets/css.' + tag };
  }
  // the designer preview links ../assets/design-system.css (the working file):
  // the served equivalent is the full minified sheet.
  const css = fullSheet;
  const sha = sha256(Buffer.from(css, 'utf8'));
  return { css, sha, kind: 'full', name: 'full', link: '/__assets/css.' + sha };
}

const resolved = targets.map((t) => ({ target: t, ...servedSheetFor(t) }));

if (verifyUrl) {
  for (const r of resolved) {
    const url = verifyUrl.replace(/\/$/, '') + r.link;
    let bytes;
    try {
      const res = await fetch(url);
      if (!res.ok) throw new Error('HTTP ' + res.status);
      bytes = Buffer.from(await res.arrayBuffer());
    } catch (e) {
      console.error(`FAIL: --verify-url could not fetch ${url}: ${e.message}`);
      process.exit(1);
    }
    const sha = sha256(bytes);
    if (sha !== r.sha) {
      console.error(`FAIL: the served sheet at ${url} hashes to ${sha}, expected ${r.sha} — sha mismatch against the served bytes.`);
      process.exit(1);
    }
    console.log(`served sheet verified at ${url} (sha ${sha})`);
  }
}

console.log(`served sheet source: ${path.relative(root, generatedPath)} (WebUIAssets.cssMinified)`);
console.log(`served sheet sha:    ${fullSheetSha}  (${Buffer.byteLength(fullSheet, 'utf8')} bytes)`);
for (const r of resolved) {
  console.log(`  ${r.target.name}: ${r.kind} sheet "${r.name}" sha ${r.sha} (${Buffer.byteLength(r.css, 'utf8')} bytes) -> ${r.link}`);
}
if (checkOnly) process.exit(0);

const browser = await chromium.launch();
const results = [];

async function load(r, scheme, deviceScaleFactor) {
  const context = await browser.newContext({
    viewport: { width, height: 900 },
    deviceScaleFactor,
    colorScheme: scheme,
  });
  const page = await context.newPage();
  await page.goto('file://' + path.join(root, r.target.file), { waitUntil: 'networkidle' });
  await page.addStyleTag({ content: r.css });
  await page.waitForTimeout(400);
  return { context, page };
}

mkdirSync(outDir, { recursive: true });

for (const r of resolved) {
  for (const scheme of ['light', 'dark']) {
    // measure first: the page height is css px, independent of capture scale
    let { context, page } = await load(r, scheme, 2);
    const size = await page.evaluate(() => ({
      h: document.documentElement.scrollHeight,
      bg: getComputedStyle(document.body).backgroundColor,
    }));
    const dsf = Math.min(2, DEVICE_PX_LIMIT / size.h);
    const scaled = dsf < 2;
    if (scaled) {
      await context.close();
      ({ context, page } = await load(r, scheme, dsf));
    }
    const out = path.join(outDir, `${r.target.name}-${scheme}.png`);
    await page.screenshot({ path: out, fullPage: true });
    const devicePx = `${Math.round(width * dsf)}x${Math.round(size.h * dsf)} px`;
    console.log(
      `${path.basename(out)}  ${width}x${size.h} css px  ->  ${devicePx}` +
        (scaled ? `  (scaled to ${(dsf / 2).toFixed(2)} to fit the capture limit)` : '')
    );
    results.push({
      target: r.target.name,
      scheme,
      file: path.basename(out),
      height: size.h,
      deviceScaleFactor: dsf,
      bg: size.bg,
      servedSheet: {
        source: path.relative(root, generatedPath) + ' (WebUIAssets.cssMinified)',
        kind: r.kind,
        name: r.name,
        link: r.link,
        sha: r.sha,
        bytes: Buffer.byteLength(r.css, 'utf8'),
      },
    });
    await context.close();
  }
}

await browser.close();
console.log(JSON.stringify(results, null, 2));
