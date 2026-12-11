import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { lstat, open, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const artifacts = ['schema.sql', 'data.sql', 'roles.sql', 'inventory.json'];

function validateManifest(value, projectRef) {
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
      !/^[a-z0-9_-]+$/.test(value.project_ref ?? '') ||
      (projectRef !== undefined && value.project_ref !== projectRef)) {
    throw new Error('Invalid backup project');
  }
  if (value.schemaVersion !== undefined && value.schemaVersion !== 1) {
    throw new Error('Unsupported manifest version');
  }
  if (!Array.isArray(value.files) || value.files.length !== artifacts.length) {
    throw new Error('Incomplete manifest coverage');
  }
  const seen = new Set();
  for (const item of value.files) {
    if (!item || !artifacts.includes(item.name) || seen.has(item.name) ||
        !Number.isSafeInteger(item.bytes) || item.bytes <= 0 ||
        !/^[a-f0-9]{64}$/.test(item.sha256 ?? '')) {
      throw new Error('Invalid manifest artifact');
    }
    seen.add(item.name);
  }
  return value;
}

async function requireDirectory(directory) {
  const resolved = path.resolve(directory);
  const info = await lstat(resolved);
  if (!info.isDirectory() || info.isSymbolicLink()) {
    throw new Error('Backup directory must be a real directory');
  }
  return resolved;
}

async function digestFile(file) {
  // Open the actual file once, without following a substituted symlink. Hashing
  // streams so verifying a growing archive does not load its dump into RAM.
  const handle = await open(file, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const before = await handle.stat();
    if (!before.isFile()) throw new Error('Backup artifact must be a regular file');
    const hash = createHash('sha256');
    let bytes = 0;
    for await (const chunk of handle.createReadStream({ autoClose: false })) {
      bytes += chunk.length;
      hash.update(chunk);
    }
    const after = await handle.stat();
    const current = await lstat(file);
    if (!current.isFile() || current.isSymbolicLink() || before.ino !== current.ino ||
        before.dev !== current.dev || before.size !== after.size ||
        before.mtimeMs !== after.mtimeMs || before.ctimeMs !== after.ctimeMs ||
        bytes !== after.size || bytes === 0) {
      throw new Error('Backup artifact changed while verifying integrity');
    }
    return { bytes, sha256: hash.digest('hex') };
  } finally {
    await handle.close();
  }
}

export async function createManifest(directory, { projectRef } = {}) {
  if (typeof projectRef !== 'string' || !/^[a-z0-9_-]+$/.test(projectRef)) {
    throw new Error('An explicit backup project is required');
  }
  const dir = await requireDirectory(directory);
  const files = [];
  for (const name of artifacts) files.push({ name, ...await digestFile(path.join(dir, name)) });
  const manifest = {
    schemaVersion: 1,
    project_ref: projectRef,
    created_at: new Date().toISOString(),
    local_only: true,
    files,
  };
  // Exclusive creation is the boundary: never turn whatever bytes exist today
  // into the reference for an older backup. Verification has no write path.
  await writeFile(path.join(dir, 'manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`,
    { flag: 'wx', mode: 0o600 });
  return manifest;
}

export async function verifyManifest(directory, { projectRef } = {}) {
  const dir = await requireDirectory(directory);
  const manifestPath = path.join(dir, 'manifest.json');
  const info = await lstat(manifestPath);
  if (!info.isFile() || info.isSymbolicLink() || info.size > 65536) {
    throw new Error('Manifest must be a bounded regular file');
  }
  const manifest = validateManifest(JSON.parse(await readFile(manifestPath, 'utf8')), projectRef);
  for (const item of manifest.files) {
    const actual = await digestFile(path.join(dir, item.name));
    if (actual.bytes !== item.bytes || actual.sha256 !== item.sha256) {
      throw new Error(`Backup integrity digest mismatch: ${item.name}`);
    }
  }
  return manifest;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const [operation, directory, projectRef, ...extra] = process.argv.slice(2);
  try {
    if (!['create', 'verify'].includes(operation) || !directory || !projectRef || extra.length) {
      throw new Error('Usage: backup-manifest.mjs create|verify <directory> <projectRef>');
    }
    const result = await (operation === 'create' ? createManifest : verifyManifest)(directory, { projectRef });
    console.log(JSON.stringify({ operation, verified: true, project_ref: result.project_ref,
      files: result.files.map(({ name, bytes }) => ({ name, bytes })) }));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
