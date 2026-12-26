// The build must not download fonts: twice (26-dic-2026) Google's answer broke
// a production deploy and the site stayed on the previous version.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = path.join(__dirname, '..');
const fonts = path.join(root, 'src/fonts');

function sources(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) return sources(p);
    return /\.(tsx?|jsx?|mjs)$/.test(e.name) ? [p] : [];
  });
}

test('no source asks Google for a font at build time', () => {
  const files = sources(path.join(root, 'src'));
  assert.ok(files.length > 10, 'the scan found the sources');
  const bad = files.filter((f) => fs.readFileSync(f, 'utf8').includes('next/font/google'));
  assert.deepEqual(bad.map((f) => path.relative(root, f)), []);
});

test('Instrument Sans is in the repo, with its license', () => {
  const font = fs.readFileSync(path.join(fonts, 'instrument-sans-latin.woff2'));
  assert.equal(font.subarray(0, 4).toString('latin1'), 'wOF2');
  assert.match(fs.readFileSync(path.join(fonts, 'OFL.txt'), 'utf8'), /Instrument Sans Project Authors[\s\S]*SIL Open Font License/i);
});

// globals.css gives every h1 the old webapp's Inter; a Contacto title that
// does not say otherwise takes it.
test('Contacto titles keep the page typeface', () => {
  for (const [file, rule] of [
    ['src/features/auth/contacto-access.module.css', '.title'],
    ['src/features/landing/landing.module.css', '.heroTitle'],
  ]) {
    const css = fs.readFileSync(path.join(root, file), 'utf8');
    const start = css.indexOf(`\n${rule} {`);
    assert.ok(start >= 0, `${rule} exists in ${file}`);
    const body = css.slice(start, css.indexOf('}', start));
    assert.match(body, /font-family: inherit;/, `${rule} in ${file}`);
  }
});
