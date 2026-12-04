import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { Molecule } from 'openchemlib';
import { exportToComposer, readComposerMolfile } from './bridge.js';

const require = createRequire(import.meta.url);
const { Kekule } = require('../../../.toolchain/kekule-comparison/package/dist/kekule.cm.js');
assert.match(Kekule.VERSION, /^1\.0\.4\./);
for (const original of [
  'c1ccccc1', 'c1cccc2ccccc12', 'C[C@H](O)CC', 'C[C@@H](O)CC', 'CC(O)CC',
  'F/C=C/F', 'F/C=C\\F', 'FC=CF', '[13CH3]CO', 'C[NH3+]', 'CC(=O)[O-].[Na+]', 'c1ccccc1[N+]#N',
]) {
  const sourceMolfile = exportToComposer(original);
  const editable = Kekule.IO.loadFormatData(sourceMolfile, 'mol3k');
  const exchanged = Kekule.IO.saveFormatData(editable, 'mol3k');
  const result = readComposerMolfile(exchanged);
  assert.ok(result.smiles, `${original}: ${result.issue}`);
  assert.equal(Molecule.fromSmiles(result.smiles).getIDCode(), Molecule.fromSmiles(original).getIDCode(), original);
  console.log(`${original} -> ${result.smiles}`);
}
assert.deepEqual(readComposerMolfile(''), { issue: 'invalid' });
const mapped = Molecule.fromSmiles('CO');
mapped.setAtomMapNo(0, 1);
assert.deepEqual(readComposerMolfile(mapped.toMolfileV3()), { issue: 'unsupported' });
console.log('12 structure round trips and two rejection controls passed.');
