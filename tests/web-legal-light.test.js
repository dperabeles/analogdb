const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// Diego, 15-dec: the legal pages (privacy, terms, cookies, credits, contact)
// are light, in the Contacto palette of the home page, whatever the system
// theme.

const css = fs.readFileSync(path.join(__dirname, '..', 'src/app/globals.css'), 'utf8');
const start = css.indexOf('Legal pages (privacy/terms/cookies/contact)');
assert.ok(start > 0, 'the legal section is in globals.css');
const legal = css.slice(start);

const shell = legal.match(/\.legal-shell \{[^}]*\}/);
assert.ok(shell, 'the legal shell has its own block');
assert.match(shell[0], /color-scheme:\s*light/, 'the legal shell declares the light color scheme');
assert.match(shell[0], /--bg:\s*#e8e6de/i, 'the legal shell uses the Contacto light background');
assert.match(shell[0], /--text:\s*#14110d/i, 'the legal shell uses the Contacto dark text');

assert.match(legal, /:has\(\.legal-shell\)\s*\{[^}]*background:\s*#e8e6de/i, 'the body behind the legal pages is light too');
assert.doesNotMatch(legal, /rgba\(20,\s*16,\s*13/, 'no dark overlay is left in the legal pages');
assert.doesNotMatch(legal, /rgba\(244,\s*237,\s*226/, 'no light-on-dark tint is left in the legal pages');
assert.doesNotMatch(legal, /prefers-color-scheme:\s*dark/, 'the legal pages do not switch to dark with the system');
