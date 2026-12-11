import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { planHistory } from '../../tools/database/migration-plan.mjs';

const source = 'select 1;\n';
const sourceSha256 = createHash('sha256').update(source).digest('hex');
const md5 = '60d5ea478d240a60784b5ae85d9fe8c7';
const alternateMd5 = '07d79b26b7bbd2fbc2a1493aa2710afb';
const entry = () => ({ name: 'private_profile', path: 'supabase/migrations/profile.sql',
  sourceSha256, kind: 'forward', remote: [
    { version: '20260929210718', statementMd5: md5 },
    { version: '20261001022646', statementMd5: alternateMd5 },
  ] });
const manifest = () => ({ formatVersion: 1, mode: 'forward', migrations: [entry()] });
const local = () => [{ name: 'private_profile', content: source }];
const row = () => ({ name: 'private_profile', version: '20260929210718', statementMd5: md5 });

test('a missing, explicitly forward migration becomes pending', () => {
  assert.deepEqual(planHistory(manifest(), [], local()).pending, [
    { name: 'private_profile', path: 'supabase/migrations/profile.sql', sourceSha256 },
  ]);
});

test('exact verified content is already applied', () => {
  const result = planHistory(manifest(), [row()], local());
  assert.equal(result.observations[0].status, 'verified');
  assert.deepEqual(result.pending, []);
  assert.deepEqual(result.warnings, []);
});

test('an explicitly observed timestamp and content alias needs no DDL', () => {
  const result = planHistory(manifest(), [{ ...row(), version: '20261001022646', statementMd5: alternateMd5 }], local());
  assert.equal(result.observations[0].status, 'verified');
  assert.deepEqual(result.pending, []);
});

test('a declared raw timestamp-prefixed staging name resolves to its canonical logical migration', () => {
  const input = manifest();
  input.migrations[0].remote[1].recordedName = '20260929210718_private_profile_and_annual_goals';
  const result = planHistory(input, [{ name: '20260929210718_private_profile_and_annual_goals',
    version: '20261001022646', statementMd5: alternateMd5 }], local());
  assert.equal(result.observations[0].name, 'private_profile');
  assert.equal(result.observations[0].recordedName, '20260929210718_private_profile_and_annual_goals');
  assert.equal(result.observations[0].status, 'verified');
  assert.deepEqual(result.pending, []);
  assert.deepEqual(result.warnings, []);
});

test('a declared version with the wrong raw prefixed name is rejected', () => {
  const input = manifest();
  input.migrations[0].remote[1].recordedName = '20260929210718_private_profile_and_annual_goals';
  assert.throws(() => planHistory(input, [{ name: '20260930024935_private_profile_least_privilege',
    version: '20261001022646', statementMd5: alternateMd5 }], local()), /version.*name/i);
});

test('an unmapped timestamp-prefixed name remains uncertain without heuristic stripping', () => {
  const result = planHistory(manifest(), [{ name: '20260929210718_private_profile',
    version: '20261001022649', statementMd5: null }], local());
  assert.equal(result.observations[0].name, '20260929210718_private_profile');
  assert.equal(result.observations[0].status, 'uncertain');
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /unmapped history/i);
});

test('two raw name aliases cannot count the same logical migration as applied twice', () => {
  const input = manifest();
  input.migrations[0].remote[1].recordedName = '20260929210718_private_profile_and_annual_goals';
  assert.throws(() => planHistory(input, [row(), { name: '20260929210718_private_profile_and_annual_goals',
    version: '20261001022646', statementMd5: alternateMd5 }], local()), /duplicate/i);
});

test('source changed without updating provenance fails', () => {
  assert.throws(() => planHistory(manifest(), [], [{ name: 'private_profile', content: 'select 2;\n' }]), /source hash/i);
});

test('missing source never becomes pending', () => {
  assert.throws(() => planHistory(manifest(), [], []), /missing source/i);
});

test('a matching name and version with wrong remote content fails', () => {
  assert.throws(() => planHistory(manifest(), [{ ...row(), statementMd5: '0'.repeat(32) }], local()), /remote content/i);
});

test('known logical name at an unrecognized version fails', () => {
  assert.throws(() => planHistory(manifest(), [{ ...row(), version: '20261014000000' }], local()), /unknown version/i);
});

test('known version recorded under another logical name fails', () => {
  assert.throws(() => planHistory(manifest(), [{ ...row(), name: 'other_name' }], local()), /version.*name/i);
});

test('null remote statements remain uncertain rather than verified or pending', () => {
  const result = planHistory(manifest(), [{ ...row(), statementMd5: null }], local());
  assert.equal(result.observations[0].status, 'uncertain');
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /content unavailable/i);
});

test('a recorded historical version without verified content stays explicitly uncertain', () => {
  const input = manifest();
  input.migrations[0].remote[0].statementMd5 = null;
  const result = planHistory(input, [{ ...row(), statementMd5: null }], local());
  assert.equal(result.observations[0].status, 'uncertain');
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /content unavailable/i);
});

test('an unverified historical alias never proves equivalence even if new content is available', () => {
  const input = manifest();
  input.migrations[0].remote[0].statementMd5 = null;
  const result = planHistory(input, [row()], local());
  assert.equal(result.observations[0].status, 'uncertain');
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /alias content unverified/i);
});

test('unmapped historical rows are reported as uncertainty and block new pending DDL', () => {
  const result = planHistory(manifest(), [{ name: 'old_unknown', version: '20260424', statementMd5: null }], local());
  assert.equal(result.observations[0].status, 'uncertain');
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /unmapped history/i);
});

test('baseline reconstruction consumes history and never replays old DDL', () => {
  const input = manifest();
  input.mode = 'baseline-reconstruction';
  input.migrations[0].kind = 'historical';
  const result = planHistory(input, [], local());
  assert.deepEqual(result.pending, []);
  assert.equal(result.observations[0].status, 'consumed-by-baseline');
});

test('historical missing history in forward mode is uncertainty, not pending', () => {
  const input = manifest();
  input.migrations[0].kind = 'historical';
  const result = planHistory(input, [], local());
  assert.deepEqual(result.pending, []);
  assert.equal(result.observations[0].status, 'uncertain');
});

for (const [name, mutate] of [
  ['duplicate manifest logical names', (m) => m.migrations.push(entry())],
  ['duplicate manifest alias versions', (m) => m.migrations[0].remote.push({ version: '20260929210718', statementMd5: md5 })],
  ['invalid source digest', (m) => { m.migrations[0].sourceSha256 = 'bad'; }],
  ['missing logical name', (m) => { delete m.migrations[0].name; }],
  ['unsafe source path', (m) => { m.migrations[0].path = '../private.sql'; }],
  ['unrecognized mode', (m) => { m.mode = 'apply'; }],
  ['unrecognized migration kind', (m) => { m.migrations[0].kind = 'maybe'; }],
]) {
  test(`rejects ${name}`, () => {
    const input = manifest(); mutate(input);
    assert.throws(() => planHistory(input, [], local()), /invalid|duplicate|unsafe/i);
  });
}

test('duplicate remote versions fail', () => {
  assert.throws(() => planHistory(manifest(), [row(), row()], local()), /duplicate/i);
});

test('duplicate applied logical names under two known aliases fail', () => {
  assert.throws(() => planHistory(manifest(), [row(), { ...row(), version: '20261001022646', statementMd5: alternateMd5 }], local()), /duplicate/i);
});

test('invalid remote digest fails rather than appearing unavailable', () => {
  assert.throws(() => planHistory(manifest(), [{ ...row(), statementMd5: '' }], local()), /invalid/i);
});

test('a source supplied twice cannot conceal an altered copy', () => {
  assert.throws(() => planHistory(manifest(), [], [...local(), { name: 'private_profile', content: 'altered' }]), /duplicate/i);
});

test('null content on one migration withholds other otherwise pending migrations', () => {
  const input = manifest();
  input.migrations.push({ ...entry(), name: 'next_forward', path: 'next.sql', remote: [] });
  const result = planHistory(input, [{ ...row(), statementMd5: null }], [...local(), { name: 'next_forward', content: source }]);
  assert.deepEqual(result.pending, []);
  assert.match(result.warnings.join(' '), /withheld/i);
});

test('CLI prints JSON from explicit files and leaves inputs byte-identical', async () => {
  const dir = await mkdtemp(path.join(tmpdir(), 'migration-plan-'));
  try {
    const manifestPath = path.join(dir, 'manifest.json');
    const remotePath = path.join(dir, 'remote.json');
    const sourcesPath = path.join(dir, 'supabase/migrations/profile.sql');
    await mkdir(path.dirname(sourcesPath), { recursive: true });
    const contents = [JSON.stringify(manifest()), JSON.stringify([row()]), source];
    await Promise.all([manifestPath, remotePath, sourcesPath].map((file, i) => writeFile(file, contents[i])));
    const cli = fileURLToPath(new URL('../../tools/database/migration-plan.mjs', import.meta.url));
    const run = spawnSync(process.execPath, [cli, manifestPath, remotePath, dir], { encoding: 'utf8' });
    assert.equal(run.status, 0, run.stderr);
    assert.equal(JSON.parse(run.stdout).observations[0].status, 'verified');
    assert.deepEqual(await Promise.all([manifestPath, remotePath, sourcesPath].map((file) => readFile(file, 'utf8'))), contents);
    await writeFile(remotePath, JSON.stringify([{ ...row(), statementMd5: null }]));
    const uncertain = spawnSync(process.execPath, [cli, manifestPath, remotePath, dir], { encoding: 'utf8' });
    assert.equal(uncertain.status, 2);
    assert.equal(JSON.parse(uncertain.stdout).observations[0].status, 'uncertain');
    const rejected = spawnSync(process.execPath, [cli, '--apply', manifestPath, remotePath, sourcesPath], { encoding: 'utf8' });
    assert.notEqual(rejected.status, 0);
    assert.match(rejected.stderr, /usage/i);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test('CLI rejects missing, altered and symlink sources before producing any plan', async () => {
  const dir = await mkdtemp(path.join(tmpdir(), 'migration-source-'));
  try {
    const input = manifest(); input.migrations[0].path = 'source.sql';
    const manifestPath = path.join(dir, 'manifest.json');
    const remotePath = path.join(dir, 'remote.json');
    await writeFile(manifestPath, JSON.stringify(input));
    await writeFile(remotePath, '[]');
    const cli = fileURLToPath(new URL('../../tools/database/migration-plan.mjs', import.meta.url));
    const run = () => spawnSync(process.execPath, [cli, manifestPath, remotePath, dir], { encoding: 'utf8' });
    let result = run();
    assert.notEqual(result.status, 0);
    assert.equal(result.stdout, '');
    await writeFile(path.join(dir, 'source.sql'), 'select 2;\n');
    result = run();
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /source hash/i);
    assert.equal(result.stdout, '');
    await rm(path.join(dir, 'source.sql'));
    await writeFile(path.join(dir, 'target.sql'), source);
    await symlink('target.sql', path.join(dir, 'source.sql'));
    result = run();
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /symlink/i);
    assert.equal(result.stdout, '');
  } finally { await rm(dir, { recursive: true, force: true }); }
});
