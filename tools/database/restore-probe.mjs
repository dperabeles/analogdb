import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { constants } from 'node:fs';
import { chmod, mkdtemp, open, readFile, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createManifest, verifyManifest } from './backup-manifest.mjs';
import { executeLocalSql, inspectTarget } from './rebuild-local.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const projectRef = 'synthetic_profile_restore';
const fixtureCounts = Object.freeze({ users: 1, sessions: 1, profiles: 1, identities: 1,
  claims: 4, cameras: 1, lenses: 1, stocks: 1, rolls: 1, exposures: 1, preferences: 1, goals: 1 });
const dedicated = /^supabase_db_analog_(?:rebuild|restore)_[a-z0-9_]+$/;
const destination = /^supabase_db_analog_restore_[a-z0-9_]+$/;
const fail = (message) => { throw new Error(message); };
const sqlFile = (name) => readFile(path.join(root, 'supabase', name), 'utf8');

// Only this observed custom role is part of the fixture backup. Managed Supabase
// role definitions/passwords are not exported, replaced or copied between DBs.
export const roleDefinition = `do $fixture_role$
begin
  if not exists(select 1 from pg_roles where rolname='analog_profile_identity_executor') then
    create role analog_profile_identity_executor nologin noinherit nobypassrls;
  end if;
  assert exists(select 1 from pg_roles where rolname='analog_profile_identity_executor'
    and not rolcanlogin and not rolinherit and not rolbypassrls and not rolsuper
    and not rolcreaterole and not rolcreatedb and not rolreplication), 'Unexpected fixture executor role';
end $fixture_role$;\n`;

const emptyTarget = `do $restore_empty$
begin
  assert to_regclass('auth.users') is not null, 'Managed Auth foundation missing';
  assert not exists(select 1 from auth.users), 'Restore target has Auth users';
  assert not exists(select 1 from auth.sessions), 'Restore target has Auth sessions';
  assert to_regnamespace('app_private') is null, 'Restore target app_private is not empty';
  assert not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relkind in ('r','p','v','m','S','f')),
    'Restore target public is not empty';
  assert not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and not exists(select 1 from pg_depend d
      where d.classid='pg_proc'::regclass and d.objid=p.oid and d.deptype='e')),
    'Restore target has application functions';
  if to_regclass('cron.job') is not null then
    assert not exists(select 1 from cron.job where jobname='profile_username_cleanup'), 'Restore target already scheduled';
  end if;
end $restore_empty$;\n`;

export function validateFixtureInventory(value) {
  const keys = ['counts', 'fixture', 'formatVersion', 'kind', 'sourceContainer'];
  if (!value || typeof value !== 'object' || Array.isArray(value) ||
      Object.keys(value).sort().join(',') !== keys.join(',') || value.formatVersion !== 1 ||
      value.kind !== 'synthetic-profile-restore' || value.fixture !== 'qa_restore_fixture' ||
      typeof value.sourceContainer !== 'string' || !dedicated.test(value.sourceContainer) ||
      !value.counts || typeof value.counts !== 'object' || Array.isArray(value.counts) ||
      Object.keys(value.counts).sort().join(',') !== Object.keys(fixtureCounts).sort().join(',') ||
      Object.entries(fixtureCounts).some(([key, count]) => value.counts[key] !== count)) {
    fail('Invalid synthetic restore inventory');
  }
  return value;
}

async function readVerifiedArtifacts(directory) {
  const manifest = await verifyManifest(directory, { projectRef });
  const files = {};
  for (const item of manifest.files) {
    const handle = await open(path.join(directory, item.name), constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      if (!(await handle.stat()).isFile()) fail('Restore artifact is not a regular file');
      const bytes = await handle.readFile();
      if (bytes.length !== item.bytes || createHash('sha256').update(bytes).digest('hex') !== item.sha256) {
        fail('Restore artifact integrity changed after verification');
      }
      files[item.name] = bytes.toString('utf8');
    } finally { await handle.close(); }
  }
  return files;
}

// Pure filesystem preparation: all integrity and marker checks finish before a
// Docker inspection or database write. Returned SQL is used only by restore().
export async function prepareRestore(container, directory) {
  if (typeof container !== 'string' || !destination.test(container)) fail('Restore target must be a dedicated restore container');
  const files = await readVerifiedArtifacts(directory);
  if (Buffer.byteLength(files['inventory.json']) > 65536) fail('Invalid oversized inventory');
  const inventory = validateFixtureInventory(JSON.parse(files['inventory.json']));
  if (inventory.sourceContainer === container) fail('Restore target cannot be the captured source');
  if (files['roles.sql'] !== roleDefinition) fail('Unsafe synthetic role definition');
  // pg_dump omits temporary builder privileges. Keep its captured final ACL and
  // grant CREATE only across ownership restoration, then revoke it explicitly.
  const schemaCreation = /CREATE SCHEMA (?:"app_private"|app_private);/g;
  if ([...files['schema.sql'].matchAll(schemaCreation)].length !== 1) fail('Unexpected captured app_private schema definition');
  const schema = files['schema.sql'].replace(schemaCreation,
    '$&\nGRANT USAGE, CREATE ON SCHEMA app_private TO analog_profile_identity_executor;')
    .replace(/CREATE SCHEMA ("public"|public);/g, 'CREATE SCHEMA IF NOT EXISTS $1;')
    // Raw pg_dump also records the managed foundation's supabase_admin default
    // grants. Preserve them under their actual owner, not impersonated postgres.
    .replace(/^(ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public GRANT ALL ON (?:SEQUENCES|FUNCTIONS|TABLES) TO (?:postgres|anon|authenticated|service_role);)$/gm, // secret-scan: allow (Postgres role name, no value)
      'reset role;\n$1\nset local role postgres;');
  const [prerequisites, authLinks, assertions, localEngine, localGuard] = await Promise.all([
    sqlFile('baseline/prerequisites.sql'), sqlFile('baseline/auth-links.sql'),
    sqlFile('tests/restore_fixture_assertions.sql'),
    sqlFile('baseline/local-engine.sql'), sqlFile('baseline/local-guard.sql'),
  ]);
  // Same guard as the rebuilt base: nothing restored here may call out.
  const guard = [localEngine,
    `begin; set local analog.bootstrap_mode='empty-local';\n${localGuard}\ncommit;`];
  const sql = ['begin;', 'set local role postgres;', "set local analog.bootstrap_mode='empty-local';", emptyTarget,
    files['roles.sql'], prerequisites, schema,
    'revoke create on schema app_private from analog_profile_identity_executor;', authLinks,
    'reset role;', 'set local session_replication_role=replica;', files['data.sql'],
    'set local session_replication_role=origin;', 'set local role postgres;', 'set local row_security=on;',
    'set local search_path=public,extensions;',
    "select cron.schedule('profile_username_cleanup','0 * * * *','select app_private.cleanup_username_holds();');",
    assertions, 'set constraints all immediate;', 'commit;'].join('\n');
  return { container, sourceContainer: inventory.sourceContainer, guard, sql };
}

function dockerExec(container, args, input) {
  inspectTarget(container);
  return execFileSync('docker', ['exec', ...(input === undefined ? [] : ['-i']), container, ...args],
    { input, encoding: 'utf8', timeout: 120000, maxBuffer: 16_000_000, stdio: ['pipe', 'pipe', 'pipe'] });
}

export function expectPermissionDenied(query) {
  let error;
  try { query(); } catch (caught) { error = caught; }
  if (!error) fail('Anonymous restore writer was allowed');
  if (!/^ERROR:\s+42501\s*$/m.test(error.stderr?.toString() ?? '')) {
    fail('Anonymous negative probe failed, but not permission denied');
  }
}

export async function verifyFixture(container) {
  inspectTarget(container);
  executeLocalSql(container, `begin; set local row_security=on;\n${await sqlFile('tests/restore_fixture_assertions.sql')}\nrollback;`);
}

function verifyDeniedExecution(container) {
  // Optional and deliberately separate from recovery assertions. Supautils
  // 3.2.0's hint_roles error path can crash the local PG17.6 image on denied
  // EXECUTE (upstream #214). verifyFixture checks the actual ACL instead, as
  // upstream recommends. A crash/disconnect never counts as a denied query.
  expectPermissionDenied(() => executeLocalSql(container,
    "\\set VERBOSITY sqlstate\nbegin; set local role anon;\n" +
    "select public.save_my_profile_edit(false,null,null,null,null,null,'1',null);\nrollback;"));
}

async function seed(container) {
  inspectTarget(container);
  const [baseline, seedSql, assertions] = await Promise.all([
    sqlFile('tests/baseline_contract.sql'), sqlFile('tests/restore_fixture_seed.sql'),
    sqlFile('tests/restore_fixture_assertions.sql'),
  ]);
  executeLocalSql(container, ['begin;', baseline, seedSql, assertions, 'set constraints all immediate;', 'commit;'].join('\n'));
  await verifyFixture(container);
}

async function capture(container) {
  await verifyFixture(container);
  const directory = await mkdtemp(path.join(tmpdir(), 'analog-synthetic-profile-restore-'));
  await chmod(directory, 0o700);
  // These captures contain only the exact synthetic fixture checked before and
  // after capture. Auth's managed schema history is not application fixture data.
  const schema = dockerExec(container, ['pg_dump', '-U', 'postgres', '-d', 'postgres',
    '--no-password', '--schema-only', '--schema=public', '--schema=app_private']);
  const data = dockerExec(container, ['pg_dump', '-U', 'postgres', '-d', 'postgres',
    '--no-password', '--data-only', '--schema=auth', '--schema=public', '--schema=app_private',
    '--exclude-table-data=auth.schema_migrations']);
  await verifyFixture(container);
  const inventory = { formatVersion: 1, kind: 'synthetic-profile-restore',
    fixture: 'qa_restore_fixture', sourceContainer: container, counts: { ...fixtureCounts } };
  for (const [name, content] of Object.entries({ 'schema.sql': schema, 'data.sql': data,
    'roles.sql': roleDefinition, 'inventory.json': `${JSON.stringify(inventory, null, 2)}\n` })) {
    await writeFile(path.join(directory, name), content, { flag: 'wx', mode: 0o600 });
  }
  await createManifest(directory, { projectRef });
  await verifyManifest(directory, { projectRef });
  return directory;
}

async function restore(container, directory) {
  const prepared = await prepareRestore(container, directory);
  inspectTarget(container);
  // Supabase's postgres may lack SET session_replication_role. Inspect the
  // actual privilege before choosing the local managed superuser for COPY.
  const capability = executeLocalSql(container, `select case when
    (select rolsuper from pg_roles where rolname='postgres') or
    has_parameter_privilege('postgres','session_replication_role','SET')
    then 'RESTORE_CAN_USE_POSTGRES' else 'RESTORE_NEEDS_ADMIN' end;`);
  if (!capability.includes('RESTORE_CAN_USE_POSTGRES') && !capability.includes('RESTORE_NEEDS_ADMIN')) fail('Restore privilege inspection failed');
  const user = capability.includes('RESTORE_NEEDS_ADMIN') ? 'supabase_admin' : 'postgres';
  for (const step of prepared.guard) executeLocalSql(container, step, { user: 'supabase_admin' });
  // Local image requires password authentication for supabase_admin. Read its
  // own synthetic managed password inside the container, never print/export it.
  dockerExec(container, ['sh', '-c', 'PGPASSWORD="$POSTGRES_PASSWORD" exec psql "$@"', 'psql',
    '-X', '-U', user, '-d', 'postgres', '--set', 'ON_ERROR_STOP=1', '--no-psqlrc', '--quiet', '--no-password'], prepared.sql);
  await verifyFixture(container);
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    const [operation, container, directory, ...extra] = process.argv.slice(2);
    if (!container || extra.length || !['seed', 'capture', 'restore', 'verify', 'denial'].includes(operation) ||
        (operation === 'restore' ? !directory : directory !== undefined)) {
      fail('Usage: restore-probe.mjs seed|capture|verify|denial <source> OR restore <target> <backup-directory>');
    }
    if (operation === 'seed') await seed(container);
    if (operation === 'capture') console.log(await capture(container));
    if (operation === 'restore') await restore(container, directory);
    if (operation === 'verify') await verifyFixture(container);
    if (operation === 'denial') verifyDeniedExecution(container);
    if (operation !== 'capture') console.log(JSON.stringify({ operation, synthetic: true, verified: true,
      anonymousDenialEvidence: operation === 'denial' ? 'runtime-42501' : 'catalog-acl' }));
  } catch (error) {
    if (error.stderr?.length) {
      // COPY/SQL diagnostics can contain row details. Keep stderr available to
      // the operator in a private local file; never print it or dump stdout.
      const directory = await mkdtemp(path.join(tmpdir(), 'analog-restore-error-'));
      await chmod(directory, 0o700);
      const file = path.join(directory, 'stderr.log');
      await writeFile(file, error.stderr, { flag: 'wx', mode: 0o600 });
      console.error(`Local database command failed; private stderr: ${file}`);
    } else {
      console.error(error.message);
    }
    process.exitCode = 1;
  }
}
