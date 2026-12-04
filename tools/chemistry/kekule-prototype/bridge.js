import { Molecule } from 'openchemlib';
import { sketchSmiles } from '../sketch_molecule.js';
import { validateForDepiction } from '../validate_molecule.js';

export function exportToComposer(smiles) {
  const molecule = Molecule.fromSmiles(smiles);
  if (!sketchSmiles(molecule).smiles) throw new Error('无法导入这个 SMILES。');
  molecule.inventCoordinates();
  return molecule.toMolfileV3();
}

export function readComposerMolfile(molfile) {
  if (typeof molfile !== 'string' || molfile.length > 100000 ||
      !/\bV3000\b/.test(molfile)) return { issue: 'invalid' };
  try {
    const molecule = Molecule.fromMolfile(molfile);
    const result = sketchSmiles(molecule);
    if (result.issue !== 'invalid' || /\bCFG\s*=|\bBEGIN COLLECTION\b/i.test(molfile)) return result;

    // OCL can mark an unannotated tetrahedral centre from a MOL file as
    // under-specified. Rebuild only this case, preserving its unknown parity.
    try {
      validateForDepiction(molecule);
      return result;
    } catch (error) {
      if (!String(error).includes('Over- or under-specified stereo feature')) return result;
    }
    molecule.ensureHelperArrays(Molecule.cHelperCIP);
    if (!Array.from({ length: molecule.getAtoms() }, (_, atom) => atom)
      .some((atom) => molecule.isAtomStereoCenter(atom) &&
        molecule.getAtomParity(atom) === Molecule.cAtomParityUnknown)) return result;

    const { idCode, coordinates } = molecule.getIDCodeAndCoordinates();
    const restored = Molecule.fromIDCode(idCode, coordinates);
    if (restored.getIDCode() !== idCode ||
        restored.getAllAtoms() !== molecule.getAllAtoms() ||
        restored.getAllBonds() !== molecule.getAllBonds()) return result;
    return sketchSmiles(restored);
  } catch {
    return { issue: 'invalid' };
  }
}
