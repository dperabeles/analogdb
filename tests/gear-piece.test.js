const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require('typescript');

const root = path.join(__dirname, '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');

const compiled = ts.transpileModule(read('src/features/equipment/piece.ts'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const sandbox = { exports: {} };
vm.runInNewContext(compiled, sandbox);
const { gearKey, pickPiece } = sandbox.exports;

// The same key the database keeps in match_key.
assert.equal(gearKey(' NIKON ', 'F3   HP'), 'nikon|f3 hp');
assert.equal(gearKey(null, 'Lubitel 2'), '|lubitel 2');
assert.equal(gearKey('Kmz', 'Helios 44-2', ' M42 '), 'kmz|helios 44-2|m42');
assert.equal(gearKey('Kmz', 'Helios 44-2', null), 'kmz|helios 44-2');

// Two pieces alike: the roll keeps the one it has.
assert.equal(pickPiece([{ id: 9 }, { id: 4 }], 9), 9);
assert.equal(pickPiece([{ id: 9 }, { id: 4 }], 7), 4);
assert.equal(pickPiece([{ id: 9 }, { id: 4 }]), 4);
assert.equal(pickPiece([], 7), null);

// One name may be two pieces, so no write may lean on a name being unique.
for (const file of ['src/features/equipment/actions.ts', 'src/features/rolls/actions.ts']) {
  assert.ok(!read(file).includes('owner_user_id,maker,model'), `${file} must look a piece up before writing it`);
}
assert.ok(
  read('src/features/rolls/actions.ts').includes('await rollCameraId(profile.userId, originalCode)'),
  'editing a roll must say which camera it already has'
);
