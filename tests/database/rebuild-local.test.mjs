import assert from 'node:assert/strict';
import { test } from 'node:test';
import { validateLocalTarget } from '../../tools/database/rebuild-local.mjs';

const info = (project, running = true) => ({
  State: { Running: running }, Config: { Labels: { 'com.supabase.cli.project': project } },
});

test('accepts only dedicated local rebuild/restore containers', () => {
  assert.equal(validateLocalTarget('supabase_db_analog_rebuild_main', info('analog_rebuild_main')),
    'supabase_db_analog_rebuild_main');
  assert.equal(validateLocalTarget('supabase_db_analog_restore_main', info('analog_restore_main')),
    'supabase_db_analog_restore_main');
});
for (const [label, name, inspected] of [
  ['the old audit prefix', 'supabase_db_analog_profile_audit_x', info('analog_profile_audit_x')],
  ['an old local database', 'supabase_db_dperabeles', info('dperabeles')],
  ['an unrelated project label', 'supabase_db_analog_rebuild_main', info('other')],
  ['a stopped container', 'supabase_db_analog_rebuild_main', info('analog_rebuild_main', false)],
  ['a host or URL', 'postgres://x', info('analog_rebuild_main')],
  ['a missing inspection', 'supabase_db_analog_rebuild_main', {}],
]) test(`refuses ${label}`, () => assert.throws(() => validateLocalTarget(name, inspected), /dedicated|local|running|target/i));
