export function validateForDepiction(molecule) {
  try {
    molecule.validate();
  } catch (error) {
    // A drawable ion does not require a counterion. Do not waive abnormal valence.
    if (!/^(?:.*: )?unbalanced atom charge$/.test(String(error))) throw error;
    for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
      if (molecule.getAtomAbnormalValence(atom) !== -1) throw error;
    }
  }
}
