const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// Diego, 15-dec: the home page and the access page are always light, also
// when the phone or computer is in dark mode.

const root = path.join(__dirname, '..');
const read = (filePath) => fs.readFileSync(path.join(root, filePath), 'utf8');

for (const file of [
  'src/features/landing/landing.module.css',
  'src/features/auth/contacto-access.module.css',
]) {
  const css = read(file);
  assert.doesNotMatch(css, /prefers-color-scheme:\s*dark/, `${file} does not switch to dark with the system`);
  assert.doesNotMatch(css, /color-scheme:\s*dark/, `${file} never declares a dark color scheme`);
  assert.match(css, /color-scheme:\s*light/, `${file} declares the light color scheme`);
}
