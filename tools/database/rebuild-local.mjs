import { execFileSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

export function validateLocalTarget(container, info) {
  const match = /^supabase_db_(analog_(?:rebuild|restore)_[a-z0-9_]+)$/.exec(container ?? '');
  if (!match || info?.State?.Running !== true ||
      info?.Config?.Labels?.['com.supabase.cli.project'] !== match[1]) {
    throw new Error('Refusing target: a running dedicated local rebuild/restore container is required');
  }
  return container;
}

export function inspectTarget(container) {
  // Validate the name before invoking any process, then inspect its actual
  // Supabase project label. There is deliberately no database URL/--linked mode.
  if (!/^supabase_db_analog_(?:rebuild|restore)_[a-z0-9_]+$/.test(container ?? '')) {
    throw new Error('Refusing non-local reconstruction target');
  }
  const info = JSON.parse(execFileSync('docker', ['inspect', '--format', '{{json .}}', container],
    { encoding: 'utf8', timeout: 10000 }));
  return validateLocalTarget(container, info);
}

const SQL_USERS = new Set(['postgres', 'supabase_admin']);

export function executeLocalSql(container, sql, { user = 'postgres', tuplesOnly = false } = {}) {
  if (!SQL_USERS.has(user)) throw new Error(`Refusing SQL user ${user}`);
  inspectTarget(container);
  // Inside the local container, loopback TCP is trusted by the stack's own
  // pg_hba; supabase_admin's socket login needs a password we never handle.
  const host = user === 'supabase_admin' ? ['-h', '127.0.0.1'] : [];
  return execFileSync('docker', ['exec', '-i', container, 'psql', '-X', ...host, '-U', user,
    '-d', 'postgres', '--set', 'ON_ERROR_STOP=1', '--no-psqlrc', '--quiet', ...(tuplesOnly ? ['-At'] : [])],
  { input: sql, encoding: 'utf8', timeout: 60000, maxBuffer: 2_000_000,
    stdio: ['pipe', 'pipe', 'pipe'] });
}

export async function reconstructLocal(container, operation) {
  if (!['bootstrap', 'contracts', 'verify'].includes(operation)) {
    throw new Error('Operation must be bootstrap, contracts or verify');
  }
  inspectTarget(container);
  const source = (name) => readFile(path.join(root, 'supabase', name), 'utf8');
  if (operation === 'bootstrap') {
    // The network stub replaces a supabase_admin-owned pg_net function, so it
    // runs as that role, committed on its own; it is idempotent and refuses a
    // non-empty application, so a failed bootstrap can simply be repeated.
    executeLocalSql(container, await source('baseline/local-engine.sql'), { user: 'supabase_admin' });
    executeLocalSql(container, "begin; set local analog.bootstrap_mode='empty-local';\n" +
      await source('baseline/local-guard.sql') + '\ncommit;', { user: 'supabase_admin' });
    const files = await Promise.all([
      source('baseline/prerequisites.sql'), source('schema.sql'),
      source('baseline/auth-links.sql'), source('baseline/operational-seed.sql'),
      // The dump turns row security off and clears search_path for the whole
      // session; the contract must see the base as a normal connection does.
      'reset row_security;\nreset search_path;', source('tests/baseline_contract.sql'),
    ]);
    executeLocalSql(container, "begin; set local analog.bootstrap_mode='empty-local';\n" +
      files.join('\n') + '\ncommit;');
  } else if (operation === 'contracts') {
    const contract = await source('tests/profile_username_identity.sql');
    executeLocalSql(container, 'begin; set local search_path=public,extensions;\n' + contract + '\nrollback;');
  }
  // A different psql connection confirms commit or rollback and neutral state;
  // success from the connection that performed the work is insufficient.
  executeLocalSql(container, await source('tests/baseline_contract.sql'));
  return { operation, local: true, verified: true, productionChanged: false };
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  try {
    const [operation, container, ...extra] = process.argv.slice(2);
    if (!operation || !container || extra.length) throw new Error('Usage: rebuild-local.mjs bootstrap|contracts|verify <dedicated-container>');
    console.log(JSON.stringify(await reconstructLocal(container, operation)));
  } catch (error) {
    console.error(error.stderr?.toString().trim() || error.message);
    process.exitCode = 1;
  }
}
