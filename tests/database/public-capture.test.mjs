import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { guardCapture, scanPublicCapture } from '../../tools/database/capture-schema.mjs';
import { assertProductionLinked, productionCliArgs, PRODUCTION_REF } from '../../tools/database/production-link.mjs';

async function linkedDir(ref) {
  const dir = await mkdtemp(path.join(tmpdir(), 'linked-'));
  if (ref !== null) {
    await mkdir(path.join(dir, 'supabase', '.temp'), { recursive: true });
    await writeFile(path.join(dir, 'supabase', '.temp', 'project-ref'), ref + '\n');
  }
  return dir;
}

test('the production link is enforced', async () => {
  assert.equal(PRODUCTION_REF, 'dqjjxxqruxxfsfoejdzl');
  for (const [ref, ok] of [['dqjjxxqruxxfsfoejdzl', true], ['wxwfcxlyqnczujuoqnlj', false], [null, false], ['', false]]) {
    const dir = await linkedDir(ref);
    try {
      if (ok) assert.doesNotThrow(() => assertProductionLinked(dir));
      else assert.throws(() => assertProductionLinked(dir), /production|linked|project-ref/i, String(ref));
    } finally { await rm(dir, { recursive: true, force: true }); }
  }
});

test('a clean structure has no problems', () => {
  assert.deepEqual(scanPublicCapture('CREATE TABLE public.x (id bigint);\n'), []);
  assert.deepEqual(scanPublicCapture("select 'zz@example.invalid';\n"), []);
  assert.deepEqual(scanPublicCapture("select '00000000-0000-0000-0000-000000000000'::uuid;\n"), []);
  assert.deepEqual(scanPublicCapture(
    "CREATE FUNCTION f() RETURNS void AS $$ begin insert into public.labs(name) values ('x'); end $$;\n"), []);
});

for (const bad of [
  'COPY public.rolls (id) FROM stdin;',
  'INSERT INTO public.profiles VALUES (1);',
  "select 'alguien@correo.test';",
  "select '9f1c2b8e-1d2a-4c3b-9e8f-0a1b2c3d4e5f'::uuid;",
  "select 'eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.abc';",
  "select 'Bearer sk_live_abcdefghijklmnop';",
]) test(`flags ${bad.slice(0, 40)}`, () => assert.ok(scanPublicCapture(bad + '\n').length > 0, bad));

test('the committed capture is clean', async () => {
  for (const file of ['supabase/schema.sql', 'supabase/baseline/auth-links.sql']) {
    assert.deepEqual(scanPublicCapture(await readFile(file, 'utf8')), [], file);
  }
  const seed = await readFile('supabase/baseline/operational-seed.sql', 'utf8');
  assert.deepEqual(scanPublicCapture(seed, { seedRows: true }), []);
});

test('a LIKE pattern that matches a whole mail domain is not an address', () => {
  assert.deepEqual(scanPublicCapture("select 1 where e like '%@privaterelay.appleid.com';\n"), []);
  for (const bad of ["'a%@privaterelay.appleid.com'", "'%a@privaterelay.appleid.com'", "'_@privaterelay.appleid.com'"]) {
    assert.ok(scanPublicCapture(`select ${bad};\n`).some((p) => /email address/.test(p)), bad);
  }
});

test('seed rows are allowed only in the operational tables', () => {
  assert.deepEqual(scanPublicCapture("insert into app_private.feature_flags(feature) values ('x');\n", { seedRows: true }), []);
  assert.ok(scanPublicCapture("insert into public.profiles(id) values (1);\n", { seedRows: true }).length > 0);
  assert.ok(scanPublicCapture("insert into app_private.feature_members(feature) values ('x');\n", { seedRows: true }).length > 0);
  assert.ok(scanPublicCapture("select 'x@y.test';\n", { seedRows: true }).length > 0);
});

test('the checkpoint hashes match the files', async () => {
  const checkpoint = JSON.parse(await readFile('supabase/baseline/checkpoint.json', 'utf8'));
  assert.equal(checkpoint.productionRef, 'dqjjxxqruxxfsfoejdzl');
  assert.ok(checkpoint.files.length >= 4);
  for (const entry of checkpoint.files) {
    const bytes = await readFile(entry.path);
    assert.equal(bytes.length, entry.bytes, entry.path);
    assert.equal(createHash('sha256').update(bytes).digest('hex'), entry.sha256, entry.path);
  }
});

const dump = (extra) => `CREATE SCHEMA IF NOT EXISTS "app_private";\nALTER SCHEMA "app_private" OWNER TO "postgres";\n${extra}\n`;
const role = ['service', 'role'].join('_');

test('role-name grant lines carry the approved scan marker, nothing else does', () => {
  const out = guardCapture(dump(`GRANT ALL ON TABLE "public"."x" TO "${role}";\nGRANT ALL ON TABLE "public"."x" TO "anon";`), '2026-12-11');
  const marked = out.split('\n').filter((line) => line.includes('secret-scan: allow'));
  assert.equal(marked.length, 1);
  assert.match(marked[0], new RegExp(`^GRANT ALL ON TABLE "public"\\."x" TO "${role}"; -- secret-scan: allow`));
});

test('a role name inside a function body or an unfinished statement is refused', () => {
  assert.throws(() => guardCapture(dump(`CREATE FUNCTION f() RETURNS text AS $$ select '${role}' $$;`), 'd'), /role name/i);
  assert.throws(() => guardCapture(dump(`COMMENT ON TABLE "public"."x" IS 'for ${role}\nmore';`), 'd'), /role name/i);
});

test('the guard header and the builder grant wrap the dump', () => {
  const out = guardCapture(dump(''), '2026-12-11');
  assert.match(out, /^-- Structure of production/);
  assert.match(out, /analog\.bootstrap_mode/);
  assert.match(out, /GRANT USAGE, CREATE ON SCHEMA "app_private" TO "analog_profile_identity_executor";/);
  assert.match(out, /REVOKE CREATE ON SCHEMA "app_private" FROM "analog_profile_identity_executor";\n$/);
});

test('the CLI reads the same linked folder that was checked', async () => {
  const dir = await mkdtemp(path.join(tmpdir(), 'linked-'));
  try {
    await mkdir(path.join(dir, 'supabase', '.temp'), { recursive: true });
    await writeFile(path.join(dir, 'supabase', '.temp', 'project-ref'), PRODUCTION_REF);
    // Without --workdir the CLI may walk up to another supabase/config.toml.
    assert.deepEqual(productionCliArgs(dir, ['db', 'query', '--linked']),
      ['--workdir', path.resolve(dir), 'db', 'query', '--linked']);
    await writeFile(path.join(dir, 'supabase', '.temp', 'project-ref'), 'wxwfcxlyqnczujuoqnlj');
    assert.throws(() => productionCliArgs(dir, ['db', 'query', '--linked']), /not production/);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test('tools that read production only call the CLI through the checked arguments', async () => {
  for (const tool of ['capture-schema.mjs', 'compare-fingerprint.mjs', 'load-reference-rows.mjs']) {
    const source = await readFile(path.join('tools/database', tool), 'utf8');
    assert.doesNotMatch(source, /execFileSync\('supabase', \[/, `${tool} calls the CLI directly`);
    assert.match(source, /productionCliArgs\(/, `${tool} does not use productionCliArgs`);
  }
});

test('secrets without a known prefix and URLs carrying a token are refused', () => {
  // Invented values with the shapes of a push secret and a signed URL.
  const hex = '0123456789abcdef'.repeat(3);
  const base64 = 'QWxsIG9mIHRoaXMgaXMgaW52ZW50ZWQgZm9yIGEgdGVzdA==';
  assert.ok(scanPublicCapture(`select '${hex}';\n`).some((p) => /secret-like literal/.test(p)));
  assert.ok(scanPublicCapture(`select '${base64}';\n`).some((p) => /secret-like literal/.test(p)));
  assert.ok(scanPublicCapture("select 'https://example.invalid/hook?apikey=abc';\n").some((p) => /token in a URL/.test(p)));
  assert.ok(scanPublicCapture("select 'https://example.invalid/x?a=1&token=abc';\n").some((p) => /token in a URL/.test(p)));
  // Long identifiers and alphabets in the real capture stay allowed.
  assert.deepEqual(scanPublicCapture("select 'supports_interchangeable_lenses', 'abcdefghijklmnopqrstuvwxyz';\n"), []);
});

test('the capture is as new as the newest migration (a migration PR brings its capture)', async () => {
  const checkpoint = JSON.parse(await readFile('supabase/baseline/checkpoint.json', 'utf8'));
  const { readdir } = await import('node:fs/promises');
  const newest = (await readdir('supabase/migrations')).filter((f) => f.endsWith('.sql')).sort().at(-1);
  assert.equal(checkpoint.latestMigration, newest,
    'supabase/schema.sql was not captured again after the newest migration: run capture-schema.mjs --linked-dir');
});
