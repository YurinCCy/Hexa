import { Canonizer, Molecule } from 'openchemlib';
import { validateForDepiction } from './validate_molecule.js';

export function sketchDraft(molecule) {
  const canonizer = new Canonizer(molecule, { encodeAtomCustomLabels: true });
  return {
    idCode: canonizer.getIDCode(),
    coordinates: canonizer.getEncodedCoordinates(true),
    maps: canonizer.getGraphAtoms().map((atom) => molecule.getAtomMapNo(atom)),
  };
}

export function restoreSketchDraft({ idCode, coordinates, maps }) {
  const molecule = Molecule.fromIDCode(idCode, coordinates);
  maps.forEach((map, atom) => {
    if (map !== 0) molecule.setAtomMapNo(atom, map);
  });
  return molecule;
}

export function sketchSmiles(molecule) {
  const atoms = molecule.getAllAtoms();
  if (!atoms) return { issue: 'empty' };
  if (atoms > 160) return { issue: 'size' };
  if (molecule.isFragment()) return { issue: 'unsupported' };
  for (let atom = 0; atom < atoms; atom++) {
    const element = molecule.getAtomicNo(atom);
    if (element < 1 || element > 118 ||
        molecule.getAtomCustomLabel(atom) !== null || molecule.getAtomMapNo(atom) !== 0) {
      return { issue: 'unsupported' };
    }
  }
  try {
    validateForDepiction(molecule);
  } catch {
    return { issue: 'invalid' };
  }
  try {
    const identity = molecule.getIDCode();
    const smiles = molecule.toIsomericSmiles();
    if (!/^[!-~]+$/.test(smiles) || smiles.includes('*')) return { issue: 'unsupported' };
    if (smiles.length > 400) return { issue: 'size' };
    const restored = Molecule.fromSmiles(smiles);
    validateForDepiction(restored);
    if (identity !== restored.getIDCode()) return { issue: 'lossy' };
    return { smiles };
  } catch {
    return { issue: 'lossy' };
  }
}
