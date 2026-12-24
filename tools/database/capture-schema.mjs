// Captures production's structure (public + app_private) into supabase/schema.sql.
// Structure only: the dump runs schema-only, and the result is scanned for rows,
// people and secrets before anything is written into the repository.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { assertProductionLinked, productionCliArgs, PRODUCTION_REF } from './production-link.mjs';
import { isMain } from './cli.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const NIL_UUID = '00000000-0000-0000-0000-000000000000';

// Removes dollar-quoted bodies so statements written inside functions do not
// count as rows; everything else in the capture is plain DDL.
function outsideFunctionBodies(text) {
  return text.replace(/\$([A-Za-z_]*)\$[\s\S]*?\$\1\$/g, '$$$$');
}

// The operational seed may insert only into these tables; nothing that names
// an account (feature_members, profiles, claims with a user) is ever seeded.
const SEED_TABLES = new Set(['app_private.identity_policy', 'app_private.username_claims', 'app_private.feature_flags']);

export function scanPublicCapture(text, { seedRows = false } = {}) {
  const problems = [];
  const ddl = outsideFunctionBodies(text);
  if (/^\s*COPY\s+\S+.*FROM\s+stdin/im.test(ddl)) problems.push('COPY data block');
  for (const [, table] of ddl.matchAll(/^\s*INSERT\s+INTO\s+([A-Za-z_."]+)/gim)) {
    const name = table.replaceAll('"', '');
    if (!seedRows) problems.push(`INSERT into ${name} outside a function body`);
    else if (!SEED_TABLES.has(name)) problems.push(`seed row in ${name}`);
  }
  for (const email of text.match(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g) ?? []) {
    // A local part of only % is a SQL LIKE pattern for a whole domain, never a person.
    if (email.startsWith('%@')) continue;
    if (!/@example\.(invalid|com)$/i.test(email)) problems.push(`email address ${email}`);
  }
  for (const uuid of text.match(/\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/gi) ?? []) {
    if (uuid !== NIL_UUID) problems.push(`literal UUID ${uuid}`);
  }
  if (/eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*/.test(text)) problems.push('JWT-like token');
  if (/\b(sk_(live|test)_|sb_secret_|sbp_)[A-Za-z0-9]/.test(text)) problems.push('secret key prefix');
  if (/Bearer\s+[A-Za-z0-9._-]{16,}/.test(text)) problems.push('bearer token');
  // A push secret or API key without a known prefix: a long quoted literal
  // that mixes letters and digits (identifiers and alphabets have no digits).
  for (const [, literal] of text.matchAll(/'([A-Za-z0-9+\/=_-]{32,})'/g)) {
    if (/[0-9]/.test(literal) && /[A-Za-z]/.test(literal)) problems.push(`secret-like literal ${literal.slice(0, 6)}...`);
  }
  if (/[?&](api_?key|access_token|token|key|secret|sig|signature)=/i.test(text)) problems.push('token in a URL'); // secret-scan: allow (query-parameter names in a scanner pattern, no value)
  return problems;
}

const HEADER = (date) => `-- Structure of production (public + app_private) captured ${date}.
-- No rows, credentials, Auth settings, cron rows or Storage files.
-- Historical migrations are provenance, NOT a list to replay after this file.
-- Rebuild with tools/database/rebuild-local.mjs; prerequisites and Auth links are separate.
DO $empty_target$
BEGIN
  IF current_setting('analog.bootstrap_mode', true) IS DISTINCT FROM 'empty-local'
     OR to_regclass('public.profiles') IS NOT NULL
     OR to_regnamespace('app_private') IS NOT NULL THEN
    RAISE EXCEPTION 'Baseline requires the guarded empty-local reconstruction workflow';
  END IF;
END
$empty_target$;
`;

const BUILDER_GRANT = `
-- ALTER FUNCTION OWNER requires CREATE during reconstruction. The captured
-- final ACL grants only USAGE; revoke this temporary builder privilege below.
GRANT USAGE, CREATE ON SCHEMA "app_private" TO "analog_profile_identity_executor";
`;

// The commit hook blocks the Postgres role name of the backend key even when
// it is only a name. Each line that names it must be a complete one-line
// GRANT/REVOKE/ALTER DEFAULT PRIVILEGES statement, and gets the marker the
// hook accepts for names (never values). Anything else stops the capture.
const ROLE_NAME = /service[ _-]?role/i;
const GRANT_LINE = /^(GRANT|REVOKE|ALTER DEFAULT PRIVILEGES)\b[^'$]*;$/;
const MARKER = ' -- secret-scan: allow (Postgres role name in a grant, no value)';

function markRoleNameGrants(text) {
  return text.split('\n').map((line) => {
    if (!ROLE_NAME.test(line)) return line;
    if (!GRANT_LINE.test(line)) throw new Error(`Role name outside a one-line grant: ${line.slice(0, 120)}`);
    return line + MARKER;
  }).join('\n');
}

export function guardCapture(raw, date) {
  const owner = /^ALTER SCHEMA "app_private" OWNER TO "postgres";$/m;
  if (!owner.test(raw)) throw new Error('Dump has no app_private schema owner line');
  const body = raw.replace(owner, (line) => line + '\n' + BUILDER_GRANT);
  return HEADER(date) + '\n' + markRoleNameGrants(body.trimEnd()) + '\n\nREVOKE CREATE ON SCHEMA "app_private" FROM "analog_profile_identity_executor";\n';
}

export function fileEntry(relative) {
  const bytes = readFileSync(path.join(root, relative));
  return { path: relative, bytes: bytes.length, sha256: createHash('sha256').update(bytes).digest('hex') };
}

function newestMigration() {
  return readdirSync(path.join(root, 'supabase/migrations')).filter((f) => f.endsWith('.sql')).sort().at(-1);
}

// A fresh capture records the commit and the newest migration it follows;
// --checkpoint-only refreshes the file hashes and keeps those, so it cannot
// make a stale capture look current.
export function writeCheckpoint(date, { fresh = false } = {}) {
  const file = path.join(root, 'supabase/baseline/checkpoint.json');
  let previous = null;
  if (!fresh) {
    try { previous = JSON.parse(readFileSync(file, 'utf8')); } catch { throw new Error('No checkpoint yet: run a full capture first'); }
  }
  const head = fresh ? execFileSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim() : previous.sourceBaseCommit;
  const files = ['supabase/schema.sql', 'supabase/baseline/prerequisites.sql', 'supabase/baseline/auth-links.sql',
    'supabase/baseline/operational-seed.sql', 'supabase/baseline/local-engine.sql', 'supabase/baseline/local-guard.sql']
    .filter((file) => { try { readFileSync(path.join(root, file)); return true; } catch { return false; } });
  const checkpoint = { formatVersion: 1, recordedAt: fresh ? date : previous.recordedAt, productionRef: PRODUCTION_REF,
    sourceBaseCommit: head, latestMigration: fresh ? newestMigration() : previous.latestMigration,
    files: files.map(fileEntry) };
  writeFileSync(file, JSON.stringify(checkpoint, null, 2) + '\n');
}

function capture(linkedDir) {
  assertProductionLinked(linkedDir);
  const work = mkdtempSync(path.join(tmpdir(), 'analog-capture-'));
  try {
    const dump = path.join(work, 'schema.sql');
    execFileSync('supabase', productionCliArgs(linkedDir, ['db', 'dump', '--linked', '--schema', 'public,app_private', '-f', dump]),
      { cwd: linkedDir, stdio: ['ignore', 'inherit', 'inherit'] });
    const date = new Date().toISOString().slice(0, 10);
    const text = guardCapture(readFileSync(dump, 'utf8'), date);
    const problems = scanPublicCapture(text);
    if (problems.length) throw new Error('Refusing to write the capture:\n- ' + [...new Set(problems)].slice(0, 20).join('\n- '));
    writeFileSync(path.join(root, 'supabase/schema.sql'), text);
    writeCheckpoint(date, { fresh: true });
    console.log(JSON.stringify({ written: 'supabase/schema.sql', bytes: Buffer.byteLength(text) }));
  } finally {
    rmSync(work, { recursive: true, force: true });
  }
}

if (isMain(import.meta.url)) {
  const args = process.argv.slice(2);
  try {
    if (args[0] === '--checkpoint-only') writeCheckpoint(new Date().toISOString().slice(0, 10));
    else if (args[0] === '--linked-dir' && args[1] && args.length === 2) capture(args[1]);
    else throw new Error('Usage: capture-schema.mjs --linked-dir <dir linked to production> | --checkpoint-only');
  } catch (error) {
    console.error(error.message);
    process.exit(1);
  }
}
