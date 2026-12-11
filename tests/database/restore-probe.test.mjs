import assert from 'node:assert/strict';
import { mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { createManifest } from '../../tools/database/backup-manifest.mjs';
import { prepareRestore, validateFixtureInventory, roleDefinition, expectPermissionDenied } from '../../tools/database/restore-probe.mjs';

test('negative SQL probe accepts only a failed query with permission-denied SQLSTATE', () => {
  assert.throws(() => expectPermissionDenied(() => 'unexpected success'), /allowed/i);
  assert.throws(() => expectPermissionDenied(() => { throw { stderr: 'ERROR: 42601\n' }; }), /not permission denied/i);
  assert.throws(() => expectPermissionDenied(() => { throw new Error('disconnected'); }), /not permission denied/i);
  assert.doesNotThrow(() => expectPermissionDenied(() => { throw { status: 3, stderr: 'ERROR:  42501\n' }; }));
});

const source = 'supabase_db_analog_rebuild_main';
const target = 'supabase_db_analog_restore_main';
const inventory = () => ({ formatVersion: 1, kind: 'synthetic-profile-restore',
  fixture: 'qa_restore_fixture', sourceContainer: source,
  counts: { users: 1, sessions: 1, profiles: 1, identities: 1, claims: 4,
    cameras: 1, lenses: 1, stocks: 1, rolls: 1, exposures: 1, preferences: 1, goals: 1 } });

async function bundle() {
  const directory = await mkdtemp(path.join(tmpdir(), 'restore-probe-test-'));
  const files = { 'schema.sql': 'CREATE SCHEMA app_private;\n', 'data.sql': '-- synthetic data only\n',
    'roles.sql': roleDefinition, 'inventory.json': JSON.stringify(inventory()) };
  for (const [name, content] of Object.entries(files)) await writeFile(path.join(directory, name), content);
  await createManifest(directory, { projectRef: 'synthetic_profile_restore' });
  return directory;
}

test('preparation accepts a complete synthetic bundle without changing its files', async () => {
  const directory = await bundle();
  try {
    const files = await readdir(directory);
    const before = await Promise.all(files.map((file) => readFile(path.join(directory, file))));
    const prepared = await prepareRestore(target, directory);
    assert.equal(prepared.container, target);
    assert.equal(prepared.sourceContainer, source);
    // The target is guarded like the rebuilt base before anything is restored:
    // the engine workaround first (outside a transaction), then local-guard.
    assert.equal(prepared.guard.length, 2);
    assert.match(prepared.guard[0], /alter system set supautils\.hint_roles = ''/);
    assert.match(prepared.guard[1], /^begin; set local analog\.bootstrap_mode='empty-local';/);
    assert.match(prepared.guard[1], /analog_local\.outbound_calls/);
    assert.match(prepared.guard[1], /commit;$/);
    assert.deepEqual(await readdir(directory), files);
    const after = await Promise.all(files.map((file) => readFile(path.join(directory, file))));
    assert.deepEqual(after, before);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

for (const name of ['supabase_db_dperabeles', 'https://production.supabase.co', source]) {
  test(`preparation refuses invalid destination ${name} before any Docker or DB command`, async () => {
    await assert.rejects(prepareRestore(name, '/definitely-not-a-backup'), /target|restore|dedicated/i);
  });
}

test('restoring to the captured source itself is rejected', async () => {
  const directory = await bundle();
  try {
    const value = inventory(); value.sourceContainer = target;
    await rm(path.join(directory, 'manifest.json'));
    await writeFile(path.join(directory, 'inventory.json'), JSON.stringify(value));
    await createManifest(directory, { projectRef: 'synthetic_profile_restore' });
    await assert.rejects(prepareRestore(target, directory), /same|source/i);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('same-size alteration in a dump refuses restore before mutation', async () => {
  const directory = await bundle();
  try {
    await writeFile(path.join(directory, 'data.sql'), '-- corrupted data only\n');
    await assert.rejects(prepareRestore(target, directory), /integrity|digest/i);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('missing manifest refuses restore before mutation', async () => {
  const directory = await bundle();
  try {
    await rm(path.join(directory, 'manifest.json'));
    await assert.rejects(prepareRestore(target, directory), /ENOENT|manifest/i);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

for (const [label, mutate] of [
  ['wrong synthetic marker', (x) => { x.kind = 'production'; }],
  ['wrong fixture', (x) => { x.fixture = 'someone_else'; }],
  ['unexpected user count', (x) => { x.counts.users = 2; }],
  ['missing count', (x) => { delete x.counts.sessions; }],
  ['extra inventory field', (x) => { x.email = 'not-allowed'; }],
  ['remote source', (x) => { x.sourceContainer = 'remote'; }],
]) {
  test(`rejects unsafe inventory: ${label}`, () => {
    const value = inventory(); mutate(value);
    assert.throws(() => validateFixtureInventory(value), /inventory|synthetic/i);
  });
}

test('an unsafe inventory is rejected even under a valid fresh manifest', async () => {
  const directory = await bundle();
  try {
    await rm(path.join(directory, 'manifest.json'));
    const value = inventory(); value.counts.users = 2;
    await writeFile(path.join(directory, 'inventory.json'), JSON.stringify(value));
    await createManifest(directory, { projectRef: 'synthetic_profile_restore' });
    await assert.rejects(prepareRestore(target, directory), /inventory/i);
  } finally { await rm(directory, { recursive: true, force: true }); }
});

test('a different project manifest cannot authorize the synthetic restore', async () => {
  const directory = await bundle();
  try {
    await rm(path.join(directory, 'manifest.json'));
    await createManifest(directory, { projectRef: 'other_project' });
    await assert.rejects(prepareRestore(target, directory), /project/i);
  } finally { await rm(directory, { recursive: true, force: true }); }
});
