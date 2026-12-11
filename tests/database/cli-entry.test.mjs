import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cp, mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import test from 'node:test';

// A CLI that compares its own URL with an unencoded path never runs from a
// folder whose name needs encoding: it printed nothing and exited 0.
const clis = ['backup-manifest.mjs', 'migration-plan.mjs', 'capture-schema.mjs', 'compare-fingerprint.mjs', 'load-reference-rows.mjs',
  'run-sql-tests.mjs', 'rebuild-local.mjs', 'restore-probe.mjs'];

test('every database CLI runs, and refuses missing arguments, from a path with a space', async () => {
  const root = await mkdtemp(path.join(tmpdir(), 'analog cli '));
  try {
    const tools = path.join(root, 'tools', 'database');
    await cp(path.resolve('tools/database'), tools, { recursive: true, filter: (src) => !src.includes('stacks') });
    for (const cli of clis) {
      const result = spawnSync(process.execPath, [path.join(tools, cli)], { encoding: 'utf8', input: '' });
      assert.notEqual(result.status, 0, `${cli} exited 0 without arguments`);
      assert.match(result.stderr + result.stdout, /usage|linked|container|required/i, `${cli} said nothing`);
    }
  } finally { await rm(root, { recursive: true, force: true }); }
});
