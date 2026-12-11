import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { compareFingerprints, SECTIONS } from '../../tools/database/compare-fingerprint.mjs';

const g = (section, objects, fingerprint) => ({ section, objects, fingerprint });
const all = (n = 3, f = 'a') => SECTIONS.map((s) => g(s, n, f));
const swap = (rows, section, row) => rows.map((r) => (r.section === section ? row : r));

test('the fingerprint covers the agreed sections', () => {
  assert.deepEqual([...SECTIONS].sort(), ['column_acl', 'columns', 'constraints', 'cron_jobs', 'default_acl',
    'extensions', 'function_acl', 'functions', 'indexes', 'policies', 'schema_acl', 'sequences', 'table_acl',
    'table_flags', 'triggers', 'types', 'views']);
});

test('the fingerprint query emits every section and sees the privileges that decide isolation', async () => {
  const sql = await readFile('supabase/tests/catalog_fingerprint.sql', 'utf8');
  for (const section of SECTIONS) assert.match(sql, new RegExp(`'${section}'`), `${section} missing from the query`);
  assert.match(sql, /attacl/, 'column grants');
  assert.match(sql, /nspacl/, 'schema grants');
  assert.match(sql, /pg_default_acl/, 'default privileges');
  assert.match(sql, /defaclnamespace=0 or d\.defaclnamespace::regnamespace::text in \('public','app_private'\)/,
    'default privileges scoped like the other sections');
  assert.match(sql, /relkind in \('r','p','v','m','S'\)/, 'sequence and matview grants in table_acl');
});

test('equal when every section matches', () => {
  assert.deepEqual(compareFingerprints(all(), all(), []), { equal: true, problems: [] });
});

test('a differing digest is not equal', () => {
  const result = compareFingerprints(all(), swap(all(), 'indexes', g('indexes', 3, 'b')), []);
  assert.equal(result.equal, false);
  assert.match(result.problems.join('\n'), /indexes/);
});

test('an empty side is an error, never equal', () => {
  assert.equal(compareFingerprints([], all(1), []).equal, false);
  assert.equal(compareFingerprints(all(1), [], []).equal, false);
  assert.equal(compareFingerprints([], [], []).equal, false);
});

test('zero objects on a side is an error even when both digests agree', () => {
  const zero = swap(all(), 'triggers', g('triggers', 0, 'a'));
  assert.equal(compareFingerprints(zero, all(), []).equal, false);
  assert.equal(compareFingerprints(zero, zero, []).equal, false);
});

test('a missing or unknown section is an error', () => {
  assert.equal(compareFingerprints(all(), all().filter((r) => r.section !== 'views'), []).equal, false);
  assert.equal(compareFingerprints([...all(), g('mystery', 1, 'a')], all(), []).equal, false);
});

test('an allowed difference needs a reason and an exact match', () => {
  const local = swap(all(), 'extensions', g('extensions', 6, 'L'));
  const remote = swap(all(), 'extensions', g('extensions', 6, 'R'));
  const allowed = { section: 'extensions', reason: 'platform image', local: 'L', remote: 'R' };
  assert.deepEqual(compareFingerprints(local, remote, [allowed]), { equal: true, problems: [] });
  assert.equal(compareFingerprints(local, remote, [{ ...allowed, reason: '' }]).equal, false);
  assert.equal(compareFingerprints(local, remote, [{ ...allowed, remote: 'X' }]).equal, false);
});
