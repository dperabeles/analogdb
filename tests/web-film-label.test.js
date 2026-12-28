const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// The QR of a printed label (ANA-190) opens analog-archive.com/app/f/<code>.
// The iPhone with the app opens the app; everyone else lands on this page. It
// is the same for every code: it knows nothing about the film.

const root = path.join(__dirname, '..');
const read = (filePath) => fs.readFileSync(path.join(root, filePath), 'utf8');

const page = read('src/app/app/f/[code]/page.tsx');
const view = read('src/features/film-label/film-label.tsx');
const copy = read('src/features/film-label/film-label-copy.ts');

for (const [name, source] of [['the page', page], ['its view', view], ['its copy', copy]]) {
  assert.ok(!/supabase|fetch\(|cookies\(/i.test(source), `${name} asks nothing about the film`);
}
assert.ok(/robots:\s*{\s*index:\s*false/.test(page), 'no search engine keeps a label');
assert.ok(page.includes('referrer: "no-referrer"'), 'the code does not travel to other sites');

for (const text of ['Este código abre un film', 'This code opens a film', 'App Store']) {
  assert.ok(copy.includes(text), `the copy says «${text}»`);
}
assert.ok(!/película|rollo/i.test(copy), 'in Spanish it is a film');
assert.ok(!/\p{Extended_Pictographic}/u.test(copy), 'no emoji');

// The address is printed: the page lives there for good, and it is not part
// of the paused web app.
const paused = read('src/lib/webapp-paused.ts');
assert.ok(!paused.includes('"/app"'), '/app is not paused');
const aasa = JSON.parse(read('src/app/.well-known/apple-app-site-association/aasa.json'));
assert.ok(aasa.applinks.details[0].components.some((c) => c['/'] === '/app/*'), 'the app opens it');
