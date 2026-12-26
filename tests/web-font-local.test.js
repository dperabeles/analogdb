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
