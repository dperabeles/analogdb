import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtemp, writeFile, readFile, stat, unlink, symlink, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createManifest, verifyManifest } from '../../tools/database/backup-manifest.mjs';

const projectRef = 'qa_project';
async function fixture(t) {
  const directory = await mkdtemp(path.join(tmpdir(), 'analog-backup-manifest-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  for (const file of ['schema.sql', 'data.sql', 'roles.sql', 'inventory.json']) {
    await writeFile(path.join(directory, file), file === 'inventory.json' ? '{"synthetic":true}\n' : `-- ${file} synthetic fixture\n`, { mode: 0o600 });
  }
  return directory;
}

test('verification compares a fixed manifest without rewriting it or changing permissions', async (t) => {
  const dir = await fixture(t);
  const created = await createManifest(dir, { projectRef });
  assert.equal(created.project_ref, 'qa_project');
  assert.equal(created.files.length, 4);
  const file = path.join(dir, 'manifest.json');
  const before = await readFile(file);
  const info = await stat(file);
  const result = await verifyManifest(dir, { projectRef });
  assert.deepEqual(result.files.map((item) => item.name).sort(), ['data.sql', 'inventory.json', 'roles.sql', 'schema.sql']);
  assert.deepEqual(await readFile(file), before);
  assert.equal((await stat(file)).mtimeMs, info.mtimeMs);
  assert.equal((await stat(file)).mode, info.mode);
});

test('same-size corruption fails rather than becoming the new reference', async (t) => {
  const dir = await fixture(t);
  await createManifest(dir, { projectRef });
  const manifest = await readFile(path.join(dir, 'manifest.json'));
  const data = await readFile(path.join(dir, 'data.sql'));
  data[3] ^= 1;
  await writeFile(path.join(dir, 'data.sql'), data);
  await assert.rejects(verifyManifest(dir, { projectRef }), /digest|integrity/i);
  assert.deepEqual(await readFile(path.join(dir, 'manifest.json')), manifest);
});

test('missing artifact and missing manifest are failures, not empty verified backups', async (t) => {
  const dir = await fixture(t);
  await assert.rejects(verifyManifest(dir, { projectRef }), /manifest|ENOENT/i);
  await createManifest(dir, { projectRef });
  await unlink(path.join(dir, 'roles.sql'));
  await assert.rejects(verifyManifest(dir, { projectRef }), /roles.sql|ENOENT/i);
});

test('creation cannot replace an existing manifest or conceal a wrong project', async (t) => {
  const dir = await fixture(t);
  await createManifest(dir, { projectRef });
  const before = await readFile(path.join(dir, 'manifest.json'));
  await assert.rejects(createManifest(dir, { projectRef }), /exists|EEXIST/i);
  await assert.rejects(verifyManifest(dir, { projectRef: 'other_project' }), /project/i);
  assert.deepEqual(await readFile(path.join(dir, 'manifest.json')), before);
});

for (const [name, mutate] of [
  ['path traversal', (m) => { m.files[0].name = '../schema.sql'; }],
  ['duplicate entry', (m) => { m.files[1] = m.files[0]; }],
  ['missing coverage', (m) => { m.files.pop(); }],
  ['invalid digest', (m) => { m.files[0].sha256 = 'not-a-digest'; }],
  ['invalid byte count', (m) => { m.files[0].bytes = -1; }],
]) {
  test(`rejects malformed manifest: ${name}`, async (t) => {
    const dir = await fixture(t);
    const manifest = await createManifest(dir, { projectRef });
    mutate(manifest);
    await writeFile(path.join(dir, 'manifest.json'), JSON.stringify(manifest));
    await assert.rejects(verifyManifest(dir, { projectRef }));
  });
}

test('rejects symlink artifacts even when their bytes match', async (t) => {
  const dir = await fixture(t);
  await createManifest(dir, { projectRef });
  const file = path.join(dir, 'schema.sql');
  await writeFile(path.join(dir, 'elsewhere.sql'), await readFile(file));
  await unlink(file);
  await symlink('elsewhere.sql', file);
  await assert.rejects(verifyManifest(dir, { projectRef }), /regular|symbolic|symlink/i);
});

test('reads the historical manifest format without recreating or upgrading it', async (t) => {
  const dir = await fixture(t);
  const manifest = await createManifest(dir, { projectRef });
  delete manifest.schemaVersion;
  manifest.local_only = true;
  await writeFile(path.join(dir, 'manifest.json'), JSON.stringify(manifest));
  const before = await readFile(path.join(dir, 'manifest.json'));
  await verifyManifest(dir, { projectRef });
  assert.deepEqual(await readFile(path.join(dir, 'manifest.json')), before);
});
