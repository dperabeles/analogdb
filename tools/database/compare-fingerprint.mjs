// Compares the catalog fingerprint of a local rebuilt base with production.
// Production is read only, through the Supabase CLI from a directory linked to
// production. An empty side, a section with zero objects, a missing section or
// a failed query is an error: this tool never says EQUAL without both sides.
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { executeLocalSql } from './rebuild-local.mjs';
import { assertProductionLinked, productionCliArgs } from './production-link.mjs';
import { isMain } from './cli.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const FINGERPRINT = path.join(root, 'supabase/tests/catalog_fingerprint.sql');
const DIFFERENCES = path.join(root, 'supabase/baseline/platform-differences.json');

export const SECTIONS = ['column_acl', 'columns', 'constraints', 'cron_jobs', 'default_acl', 'extensions',
  'function_acl', 'functions', 'indexes', 'policies', 'schema_acl', 'sequences', 'table_acl', 'table_flags',
  'triggers', 'types', 'views'];

function bySection(rows, side, problems) {
  const map = new Map();
  for (const row of rows) {
    if (!SECTIONS.includes(row.section)) problems.push(`${side}: unknown section ${row.section}`);
    map.set(row.section, { objects: Number(row.objects), fingerprint: String(row.fingerprint) });
  }
  return map;
}

export function compareFingerprints(local, remote, allowed) {
  const problems = [];
  if (!Array.isArray(local) || local.length === 0) problems.push('local fingerprint is empty');
  if (!Array.isArray(remote) || remote.length === 0) problems.push('production fingerprint is empty');
  if (problems.length) return { equal: false, problems };
  for (const entry of allowed) {
    if (!entry.reason || !String(entry.reason).trim()) problems.push(`allowed difference in ${entry.section} has no reason`);
  }
  const l = bySection(local, 'local', problems);
  const r = bySection(remote, 'production', problems);
  for (const section of SECTIONS) {
    const a = l.get(section);
    const b = r.get(section);
    if (!a || !b) { problems.push(`${section}: missing on ${!a ? 'local' : 'production'}`); continue; }
    if (a.objects === 0 || b.objects === 0) { problems.push(`${section}: zero objects (local ${a.objects}, production ${b.objects})`); continue; }
    if (a.objects === b.objects && a.fingerprint === b.fingerprint) continue;
    const ok = allowed.some((d) => d.section === section && d.reason && String(d.reason).trim()
      && d.local === a.fingerprint && d.remote === b.fingerprint);
    if (!ok) problems.push(`${section}: differs (local ${a.objects} ${a.fingerprint}, production ${b.objects} ${b.fingerprint})`);
  }
  return { equal: problems.length === 0, problems };
}

export function localFingerprint(container) {
  const query = readFileSync(FINGERPRINT, 'utf8').trim().replace(/;\s*$/, '');
  const out = executeLocalSql(container, `select json_agg(f) from (\n${query}\n) f;`, { tuplesOnly: true }).trim();
  const rows = JSON.parse(out || 'null');
  if (!Array.isArray(rows)) throw new Error('Local fingerprint returned no rows');
  return rows;
}

export function productionFingerprint(linkedDir) {
  assertProductionLinked(linkedDir);
  const out = execFileSync('supabase', productionCliArgs(linkedDir, ['db', 'query', '--linked', '--agent=no', '-o', 'json', '-f', FINGERPRINT]),
    { cwd: linkedDir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 120000 });
  const rows = JSON.parse(out.slice(out.indexOf('[')));
  if (!Array.isArray(rows)) throw new Error('Production fingerprint returned no rows');
  return rows;
}

if (isMain(import.meta.url)) {
  const [container, flag, linkedDir, ...extra] = process.argv.slice(2);
  try {
    if (!container || flag !== '--linked-dir' || !linkedDir || extra.length) {
      throw new Error('Usage: compare-fingerprint.mjs <local-container> --linked-dir <dir linked to production>');
    }
    const allowed = JSON.parse(readFileSync(DIFFERENCES, 'utf8'));
    const local = localFingerprint(container);
    const remote = productionFingerprint(linkedDir);
    const l = new Map(local.map((x) => [x.section, x]));
    const r = new Map(remote.map((x) => [x.section, x]));
    for (const s of SECTIONS) {
      const a = l.get(s); const b = r.get(s);
      const same = a && b && Number(a.objects) === Number(b.objects) && a.fingerprint === b.fingerprint;
      console.log(`${s.padEnd(13)} local ${String(a?.objects ?? '-').padStart(5)}  production ${String(b?.objects ?? '-').padStart(5)}  ${same ? 'same' : 'DIFF'}`);
    }
    const result = compareFingerprints(local, remote, allowed);
    for (const p of result.problems) console.log('  ' + p);
    console.log(result.equal ? 'EQUAL' : 'DIFFERENT');
    process.exit(result.equal ? 0 : 1);
  } catch (error) {
    console.error(error.stderr?.toString().trim() || error.message);
    console.log('ERROR');
    process.exit(1);
  }
}
