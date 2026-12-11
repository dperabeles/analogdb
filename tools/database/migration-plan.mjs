import { createHash } from 'node:crypto';
import { lstat, readFile, realpath } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const logicalName = /^[a-z][a-z0-9_]*$/;
const recordedNameFormat = /^[a-z0-9][a-z0-9_]*$/;
const versionFormat = /^\d{8}(?:\d{6})?$/;
const sha256Format = /^[a-f0-9]{64}$/;
const md5Format = /^[a-f0-9]{32}$/;
const fail = (message) => { throw new Error(message); };
const record = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const safePath = (value) => typeof value === 'string' && value.length > 0 &&
  !value.includes('\\') && !value.includes('\0') && !path.posix.isAbsolute(value) &&
  value.split('/').every((segment) => segment !== '' && segment !== '.' && segment !== '..');

function validateManifest(manifest) {
  if (!record(manifest) || manifest.formatVersion !== 1 ||
      !['forward', 'baseline-reconstruction'].includes(manifest.mode) || !Array.isArray(manifest.migrations)) {
    fail('Invalid manifest format or mode');
  }
  const names = new Map();
  const versions = new Map();
  const paths = new Set();
  for (const migration of manifest.migrations) {
    if (!record(migration) || typeof migration.name !== 'string' || !logicalName.test(migration.name) ||
        typeof migration.sourceSha256 !== 'string' || !sha256Format.test(migration.sourceSha256) ||
        !['historical', 'forward'].includes(migration.kind) || !Array.isArray(migration.remote)) {
      fail('Invalid migration provenance');
    }
    if (!safePath(migration.path)) fail('Unsafe source path');
    if (names.has(migration.name) || paths.has(migration.path)) fail('Duplicate migration name or source path');
    names.set(migration.name, migration);
    paths.add(migration.path);
    for (const alias of migration.remote) {
      if (!record(alias) || typeof alias.version !== 'string' || !versionFormat.test(alias.version) ||
          (alias.recordedName !== undefined && (typeof alias.recordedName !== 'string' || !recordedNameFormat.test(alias.recordedName))) ||
          !(alias.statementMd5 === null || (typeof alias.statementMd5 === 'string' && md5Format.test(alias.statementMd5)))) {
        fail('Invalid remote alias');
      }
      if (versions.has(alias.version)) fail('Duplicate remote alias version');
      versions.set(alias.version, { name: migration.name, recordedName: alias.recordedName ?? migration.name, statementMd5: alias.statementMd5 });
    }
  }
  return { names, versions };
}

/**
 * Compare evidence; this function never executes SQL or changes migration history.
 * Hashes are exact bytes. Comment-only remote equivalence must be an explicit,
 * independently observed alias, not normalization guessed by this planner.
 */
export function planHistory(manifest, remoteRows, localSources) {
  const { names, versions } = validateManifest(manifest);
  if (!Array.isArray(remoteRows) || !Array.isArray(localSources)) fail('Invalid source/history arrays');
  const sources = new Map();
  for (const source of localSources) {
    if (!record(source) || typeof source.name !== 'string' ||
        !(typeof source.content === 'string' || Buffer.isBuffer(source.content))) fail('Invalid local source');
    if (sources.has(source.name)) fail('Duplicate local source');
    if (!names.has(source.name)) fail('Invalid unexpected local source');
    sources.set(source.name, source.content);
  }
  for (const migration of manifest.migrations) {
    if (!sources.has(migration.name)) fail(`Missing source: ${migration.name}`);
    const actual = createHash('sha256').update(sources.get(migration.name)).digest('hex');
    if (actual !== migration.sourceSha256) fail(`Source hash mismatch: ${migration.name}`);
  }

  const observations = [];
  const warnings = [];
  const seenVersions = new Set();
  const seenNames = new Set();
  const seenRecordedNames = new Set();
  for (const row of remoteRows) {
    if (!record(row) || typeof row.version !== 'string' || !versionFormat.test(row.version) ||
        typeof row.name !== 'string' || !recordedNameFormat.test(row.name) ||
        !(row.statementMd5 === null || (typeof row.statementMd5 === 'string' && md5Format.test(row.statementMd5)))) {
      fail('Invalid remote history row');
    }
    if (seenVersions.has(row.version) || seenRecordedNames.has(row.name)) fail('Duplicate remote history version or recorded name');
    seenVersions.add(row.version);
    seenRecordedNames.add(row.name);
    const alias = versions.get(row.version);
    if (alias && alias.recordedName !== row.name) fail(`Version/name mismatch: ${row.version}`);
    if (names.has(row.name) && !alias) fail(`Unknown version for known migration: ${row.name}`);
    if (alias && seenNames.has(alias.name)) fail(`Duplicate applied logical migration: ${alias.name}`);
    if (alias) seenNames.add(alias.name);
    const identity = alias ? { name: alias.name, version: row.version,
      ...(alias.recordedName !== alias.name ? { recordedName: row.name } : {}) } : { name: row.name, version: row.version };
    if (!alias) {
      observations.push({ ...identity, status: 'uncertain', reason: 'unmapped-history' });
      warnings.push(`Unmapped history: ${row.name} at ${row.version}`);
    } else if (row.statementMd5 === null) {
      observations.push({ ...identity, status: 'uncertain', reason: 'content-unavailable' });
      warnings.push(`Remote content unavailable: ${row.name} at ${row.version}`);
    } else if (alias.statementMd5 === null) {
      observations.push({ ...identity, status: 'uncertain', reason: 'alias-content-unverified' });
      warnings.push(`Alias content unverified: ${row.name} at ${row.version}`);
    } else if (row.statementMd5 !== alias.statementMd5) {
      fail(`Remote content mismatch: ${row.name} at ${row.version}`);
    } else {
      observations.push({ ...identity, status: 'verified' });
    }
  }

  const candidates = [];
  for (const migration of manifest.migrations) {
    if (seenNames.has(migration.name)) continue;
    if (migration.kind === 'historical') {
      if (manifest.mode === 'baseline-reconstruction') {
        observations.push({ name: migration.name, status: 'consumed-by-baseline' });
      } else {
        observations.push({ name: migration.name, status: 'uncertain', reason: 'historical-record-missing' });
        warnings.push(`Historical record missing: ${migration.name}; never replay automatically`);
      }
    } else {
      candidates.push({ name: migration.name, path: migration.path, sourceSha256: migration.sourceSha256 });
    }
  }
  // An incomplete history cannot establish that any candidate is safe to run.
  // Preserve uncertainty visibly and withhold pending DDL until reconciled.
  if (warnings.length && candidates.length) warnings.push('Pending forward migrations withheld until history uncertainty is resolved');
  return { observations, pending: warnings.length ? [] : candidates, warnings };
}

async function main(args) {
  if (args.length !== 3 || args.some((arg) => arg.startsWith('--'))) {
    fail('Usage: node tools/database/migration-plan.mjs <manifest.json> <remote-history.json> <source-root>');
  }
  const [manifestPath, remotePath, rootPath] = args;
  const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
  const remoteRows = JSON.parse(await readFile(remotePath, 'utf8'));
  validateManifest(manifest);
  const root = await realpath(rootPath);
  const sources = [];
  for (const migration of manifest.migrations) {
    const filePath = path.join(root, migration.path);
    let cursor = root;
    for (const segment of migration.path.split('/')) {
      cursor = path.join(cursor, segment);
      const info = await lstat(cursor);
      if (info.isSymbolicLink()) fail(`Unsafe symlink source: ${migration.name}`);
    }
    if (!(await lstat(filePath)).isFile()) fail(`Invalid source file: ${migration.name}`);
    sources.push({ name: migration.name, content: await readFile(filePath) });
  }
  const plan = planHistory(manifest, remoteRows, sources);
  process.stdout.write(`${JSON.stringify(plan, null, 2)}\n`);
  if (plan.warnings.length) process.exitCode = 2;
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  main(process.argv.slice(2)).catch((error) => {
    process.stderr.write(`${error.message}\n`);
    process.exitCode = 1;
  });
}
