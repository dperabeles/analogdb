const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

// The feature guide (ANA-225): twelve pages in Spanish and English, read by
// anyone who uses the app. Both languages always say the same things.

const root = path.join(__dirname, '..');
const read = (filePath) => fs.readFileSync(path.join(root, filePath), 'utf8');

const content = read('src/features/guide/guide-content.ts');
const slugs = [...content.matchAll(/^ {2}"([a-z-]+)",$/gm)].map((m) => m[1]);
assert.equal(slugs.length, 12, 'the guide has twelve pages');
assert.equal(new Set(slugs).size, 12, 'each one once');

for (const lang of ['es', 'en']) {
  const files = fs.readdirSync(path.join(root, 'src/content/guide', lang)).sort();
  assert.deepEqual(files, slugs.map((s) => `${s}.md`).sort(), `every page and nothing else in ${lang}`);
}

const headings = (md) => md.split('\n').filter((l) => l.startsWith('## ')).length;
const items = (md) => md.split('\n').filter((l) => /^(- |\d+\. )/.test(l)).length;
for (const slug of slugs) {
  const es = read(`src/content/guide/es/${slug}.md`);
  const en = read(`src/content/guide/en/${slug}.md`);
  for (const [lang, md] of [['es', es], ['en', en]]) {
    assert.match(md, /^# .+\n\n[^#\n-].+\n/, `${lang}/${slug} opens with its title and a sentence`);
    assert.ok(headings(md) > 1, `${lang}/${slug} has sections`);
    assert.ok(!/\p{Extended_Pictographic}/u.test(md), `${lang}/${slug} has no emoji`);
    // Written for whoever uses the app: nothing of how it is built.
    assert.ok(!/ANA-\d|DEC-\d|GUIA-\d|\[\[|supabase|founder/i.test(md), `${lang}/${slug} has nothing internal`);
  }
  assert.equal(headings(es), headings(en), `${slug}: same sections in both languages`);
  assert.equal(items(es), items(en), `${slug}: same lists in both languages`);
  assert.ok(!/pel[ií]cula/i.test(es), `${slug} says film`);
}

assert.ok(fs.existsSync(path.join(root, 'src/app/guide/page.tsx')), '/guide exists');
assert.ok(fs.existsSync(path.join(root, 'src/app/guide/[slug]/page.tsx')), 'and each page');
assert.ok(read('src/app/guide/[slug]/page.tsx').includes('notFound()'), 'an unknown page is a 404');
const config = read('next.config.js');
assert.ok(config.includes('"/guide"') && config.includes('"/guide/[slug]"'), 'Vercel packs the markdown');
assert.ok(!read('src/lib/webapp-paused.ts').includes('"/guide"'), '/guide is not part of the paused web app');
// The links always carry the language: without it, someone reading Spanish on
// a phone in English would land on the English page (Accept-Language).
assert.ok(read('src/features/landing/landing.tsx').includes('href={`/guide?lang=${lang}`}'), 'the footer links it, in the same language');
const guide = read('src/features/guide/guide.tsx');
const links = [...guide.matchAll(/href=\{([^}]*)\}/g)].map((m) => m[1]);
assert.ok(links.length >= 5, 'the guide links its pages');
for (const link of links) assert.match(link, /^guideHref\(lang/, `«${link}» keeps the language`);
assert.ok(guide.includes('?lang=${lang}'), 'guideHref always says the language');
