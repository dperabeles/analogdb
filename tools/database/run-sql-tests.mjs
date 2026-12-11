// Runs supabase/tests/*.sql against a LOCAL rebuilt base, each inside a
// transaction that is rolled back, after the helpers its header names.
import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { executeLocalSql } from './rebuild-local.mjs';
import { isMain } from './cli.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const TESTS = path.join(root, 'supabase/tests');
const SMOKE = 'smoke_after_migration.sql';
const NOT_TESTS = new Set(['film_inventory_helpers.sql', 'inbox_helpers.sql', 'baseline_contract.sql',
  'catalog_fingerprint.sql', 'restore_fixture_seed.sql', 'restore_fixture_assertions.sql']);

export function prerequisitesOf(sql) {
  const header = [];
  for (const line of sql.split('\n')) {
    if (!line.startsWith('--')) break;
    header.push(line);
  }
  const found = [...header.join('\n').matchAll(/after\s+([a-z0-9_]+\.sql)/gi)].map((m) => m[1]);
  return [...new Set(found)];
}

const HELPERS = ['film_inventory_helpers.sql', 'inbox_helpers.sql'];
const defined = (sql) => new Set([...sql.matchAll(/create\s+(?:or\s+replace\s+)?function\s+pg_temp\.(\w+)/gi)].map((m) => m[1]));
const used = (sql) => new Set([...sql.matchAll(/pg_temp\.(\w+)/gi)].map((m) => m[1]));

// Some tests name their helper in the header; the inbox tests do not. A helper
// is needed when the test calls a pg_temp function the helper defines and the
// test does not define itself. Declared helpers come first.
export function helpersFor(sql) {
  const declared = prerequisitesOf(sql).filter((p) => HELPERS.includes(p));
  const own = defined(sql);
  const missing = [...used(sql)].filter((name) => !own.has(name));
  const offers = new Map(HELPERS.map((h) => [h, defined(readFileSync(path.join(TESTS, h), 'utf8'))]));
  const covered = new Set(declared.flatMap((h) => [...offers.get(h)]));
  const result = [...declared];
  // Greedy: the helper that covers the most uncovered names first, then any
  // other only for names still uncovered (both helpers define como/yo).
  const candidates = HELPERS.filter((h) => !declared.includes(h))
    .sort((x, y) => missing.filter((n) => offers.get(y).has(n)).length - missing.filter((n) => offers.get(x).has(n)).length);
  for (const helper of candidates) {
    const adds = missing.filter((name) => !covered.has(name) && offers.get(helper).has(name));
    if (adds.length === 0) continue;
    result.push(helper);
    for (const name of offers.get(helper)) covered.add(name);
  }
  return result;
}

export function wrapTest(texts) {
  return 'begin;\n' + texts.join('\n') + '\nrollback;\n';
}

// Several tests end by raising their own success message so that nothing they
// did survives; those three phrasings are the only ones that mean success.
const SUCCESS = /^ERROR:\s+(RESULTADO: OK\b|ENSAYO\b[^:\n]*\bOK:|[^\n]*\ball checks passed\b)/m;
const CRASH = /server closed the connection unexpectedly|terminated abnormally|in recovery mode|not accepting connections/;

export function classify(file, { code, stderr = '' }) {
  if (code !== 0 && CRASH.test(stderr)) return 'crash';
  if (file === SMOKE) return code !== 0 && /RESULTADO: OK\b/.test(stderr) ? 'pass' : 'fail';
  if (code === 0) return 'pass';
  return SUCCESS.test(stderr) ? 'pass' : 'fail';
}

export function selectTests(names) {
  return names.filter((n) => n.endsWith('.sql') && !NOT_TESTS.has(n)).sort();
}

function runOne(container, file) {
  const text = readFileSync(path.join(TESTS, file), 'utf8');
  const texts = [...helpersFor(text).map((p) => readFileSync(path.join(TESTS, p), 'utf8')), text];
  try {
    executeLocalSql(container, wrapTest(texts));
    return { code: 0, stderr: '' };
  } catch (error) {
    return { code: error.status ?? 1, stderr: error.stderr?.toString() ?? error.message };
  }
}

// After a backend crash Postgres restarts every connection; wait for it so
// one crash does not fail the tests that follow.
function waitForRecovery(container) {
  for (let i = 0; i < 60; i += 1) {
    try { executeLocalSql(container, 'select 1;'); return; } catch { execFileSync('sleep', ['1']); }
  }
  throw new Error('Local database did not recover after a crash');
}

function firstError(stderr) {
  return (stderr.split('\n').find((l) => l.startsWith('ERROR:')) ?? stderr.split('\n')[0] ?? '').slice(0, 160);
}

if (isMain(import.meta.url)) {
  const [container, ...requested] = process.argv.slice(2);
  if (!container) { console.error('Usage: run-sql-tests.mjs <local-container> [file.sql ...]'); process.exit(1); }
  const files = requested.length ? requested : selectTests(readdirSync(TESTS));
  let failedRequired = false;
  const tally = { pass: 0, fail: 0, crash: 0 };
  for (const file of files) {
    const result = runOne(container, file);
    const verdict = classify(file, result);
    tally[verdict] += 1;
    const label = { pass: 'pass ', fail: 'FAIL ', crash: 'CRASH' }[verdict];
    console.log(`${label} ${file}${verdict === 'pass' ? '' : '  ' + firstError(result.stderr)}`);
    if (verdict === 'crash') waitForRecovery(container);
    if (verdict !== 'pass' && (requested.length || file === SMOKE)) failedRequired = true;
  }
  console.log(`${tally.pass} passed, ${tally.fail} failed, ${tally.crash} crashed the local server`);
  process.exit(failedRequired ? 1 : 0);
}
