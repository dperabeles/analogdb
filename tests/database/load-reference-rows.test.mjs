import assert from 'node:assert/strict';
import { mkdtemp, mkdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { REFERENCE_TABLES, referenceSelect, assertNoPeople, loadReferenceRows } from '../../tools/database/load-reference-rows.mjs';

test('reference tables load in dependency order and exclude labs', () => {
  assert.deepEqual(REFERENCE_TABLES.map((t) => t.table), ['public.currencies', 'public.lens_mounts',
    'public.manufacturers', 'public.camera_models', 'public.film_stocks']);
  assert.ok(!REFERENCE_TABLES.some((t) => /labs/.test(t.table)));
});

test('the production read keeps only approved catalog rows and blanks people', () => {
  const films = referenceSelect('public.film_stocks');
  assert.match(films, /status\s*=\s*'approved'/);
  assert.match(films, /in_catalog/);
  for (const column of ['created_by', 'reviewed_by', 'merged_into']) assert.match(films, new RegExp(`'${column}', null`));
  assert.match(referenceSelect('public.camera_models'), /mount_id/);
  assert.doesNotMatch(referenceSelect('public.currencies'), /status/);
  assert.throws(() => referenceSelect('public.labs'), /not a reference table/i);
});

test('a row that still names a person is refused', () => {
  assert.doesNotThrow(() => assertNoPeople([{ id: 1, created_by: null, reviewed_by: null }], 'public.film_stocks'));
  assert.throws(() => assertNoPeople([{ id: 1, created_by: '00000000-0000-4000-8000-000000000001' }], 'public.film_stocks'), /person/i);
  assert.throws(() => assertNoPeople([{ id: 1, reviewed_by: 'x' }], 'public.manufacturers'), /person/i);
});

test('loading refuses a directory linked to staging before reading anything', async () => {
  const dir = await mkdtemp(path.join(tmpdir(), 'linked-'));
  try {
    await mkdir(path.join(dir, 'supabase', '.temp'), { recursive: true });
    await writeFile(path.join(dir, 'supabase', '.temp', 'project-ref'), 'wxwfcxlyqnczujuoqnlj\n');
    await assert.rejects(loadReferenceRows('supabase_db_analog_rebuild_main', dir), /production/i);
  } finally { await rm(dir, { recursive: true, force: true }); }
});
