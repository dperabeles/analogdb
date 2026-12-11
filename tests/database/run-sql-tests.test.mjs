import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';
import { prerequisitesOf, helpersFor, wrapTest, classify, selectTests } from '../../tools/database/run-sql-tests.mjs';

test('prerequisites come from "after X.sql" in the header comment', async () => {
  assert.deepEqual(prerequisitesOf(await readFile('supabase/tests/camera_catalog_base.sql', 'utf8')), ['film_inventory_helpers.sql']);
  assert.deepEqual(prerequisitesOf('-- Run after inbox_helpers.sql, inside BEGIN / ROLLBACK.\nselect 1;\n'), ['inbox_helpers.sql']);
  assert.deepEqual(prerequisitesOf('-- no prerequisite here\nselect 1; -- after x.sql\n'), []);
  assert.deepEqual(prerequisitesOf('-- after a.sql and after b.sql\n-- after a.sql again\nselect 1;\n'), ['a.sql', 'b.sql']);
});

test('every test runs inside a transaction that is rolled back', () => {
  const sql = wrapTest(['select 1;', 'select 2;']);
  assert.match(sql, /^begin;\n/);
  assert.match(sql, /\nrollback;\n$/);
  assert.ok(sql.indexOf('select 1;') < sql.indexOf('select 2;'));
});

test('the smoke test passes only when it raises RESULTADO: OK', () => {
  const smoke = 'smoke_after_migration.sql';
  assert.equal(classify(smoke, { code: 3, stderr: 'ERROR:  RESULTADO: OK\n' }), 'pass');
  assert.equal(classify(smoke, { code: 3, stderr: 'ERROR:  RESULTADO: crear rollo: denied\n' }), 'fail');
  assert.equal(classify(smoke, { code: 0, stderr: '' }), 'fail');
  assert.equal(classify('camera_catalog_base.sql', { code: 0, stderr: '' }), 'pass');
  assert.equal(classify('camera_catalog_base.sql', { code: 3, stderr: 'ERROR: assertion' }), 'fail');
});

test('the full run skips helpers and the baseline files', () => {
  const picked = selectTests(['a.sql', 'film_inventory_helpers.sql', 'inbox_helpers.sql', 'baseline_contract.sql',
    'catalog_fingerprint.sql', 'restore_fixture_seed.sql', 'restore_fixture_assertions.sql', 'notes.md']);
  assert.deepEqual(picked, ['a.sql']);
});

test('a test that ends by raising its own success message passes', () => {
  assert.equal(classify('roll_counts_valid.sql', { code: 3, stderr: 'ERROR:  ENSAYO COUNTS OK: rechaza exp 0\n' }), 'pass');
  assert.equal(classify('gear_delete_freeze.sql', { code: 3, stderr: 'ERROR:  gear_delete_freeze: all checks passed (rolled back)\n' }), 'pass');
  assert.equal(classify('film_review_serialized.sql', { code: 3, stderr: 'ERROR:  RESULTADO: OK\n' }), 'pass');
  assert.equal(classify('x.sql', { code: 3, stderr: 'ERROR:  RESULTADO: crear rollo\n' }), 'fail');
  assert.equal(classify('x.sql', { code: 3, stderr: 'ERROR:  duplicate notice accepted\n' }), 'fail');
  assert.equal(classify('x.sql', { code: 2, stderr: 'server closed the connection unexpectedly\n' }), 'crash');
});

test('helpers are added for the pg_temp functions a test uses', async () => {
  const inbox = await readFile('supabase/tests/inbox_base.sql', 'utf8');
  assert.deepEqual(helpersFor(inbox), ['inbox_helpers.sql']);
  const camera = await readFile('supabase/tests/camera_catalog_base.sql', 'utf8');
  assert.deepEqual(helpersFor(camera), ['film_inventory_helpers.sql']);
  assert.deepEqual(helpersFor('-- nothing\nselect 1;\n'), []);
  assert.deepEqual(helpersFor('create function pg_temp.mine() returns int as $$ select 1 $$ language sql;\nselect pg_temp.mine();\n'), []);
});
