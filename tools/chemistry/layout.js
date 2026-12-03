import { Molecule } from 'openchemlib';

function side(p, q, r) {
  return (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
}

export function layoutPenalty(molecule, crowded) {
  const scale = molecule.getAverageBondLength(true) || 1;
  const atoms = Array.from({ length: molecule.getAllAtoms() }, (_, index) => ({
    x: molecule.getAtomX(index) / scale,
    y: molecule.getAtomY(index) / scale,
    labelled: molecule.getAtomicNo(index) !== 6 || molecule.getAtomCharge(index) !== 0,
  }));
  const bonds = Array.from({ length: molecule.getAllBonds() }, (_, index) => [
    atoms[molecule.getBondAtom(0, index)], atoms[molecule.getBondAtom(1, index)],
  ]);
  let penalty = 0;
  for (let i = 0; i < atoms.length; i++) {
    const a = atoms[i];
    if (!a.labelled) continue;
    for (let j = 0; j < i; j++) {
      const b = atoms[j];
      if (!b.labelled) continue;
      const overlap = 0.6 - Math.hypot(a.x - b.x, a.y - b.y);
      if (overlap > 0) {
        penalty += overlap;
        crowded?.add(i);
        crowded?.add(j);
      }
    }
  }
  for (let i = 0; i < bonds.length; i++) {
    const [a, b] = bonds[i];
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const lengthSquared = dx * dx + dy * dy;
    if (lengthSquared < 1e-8) continue;
    for (const atom of atoms) {
      if (atom === a || atom === b) continue;
      const t = Math.max(0, Math.min(1, ((atom.x - a.x) * dx + (atom.y - a.y) * dy) / lengthSquared));
      const distance = Math.hypot(atom.x - a.x - t * dx, atom.y - a.y - t * dy);
      penalty += Math.max(0, (atom.labelled ? 0.38 : 0.18) - distance);
    }
    for (let j = 0; j < i; j++) {
      const [c, d] = bonds[j];
      if (a === c || a === d || b === c || b === d) continue;
      if (side(a, b, c) * side(a, b, d) < -1e-8 && side(c, d, a) * side(c, d, b) < -1e-8) {
        penalty += 1;
      }
    }
  }
  return penalty;
}

function branchAtoms(molecule, pivot, first) {
  const branch = [first];
  const visited = new Set([pivot, first]);
  for (let index = 0; index < branch.length; index++) {
    const atom = branch[index];
    for (let i = 0; i < molecule.getAllConnAtoms(atom); i++) {
      const next = molecule.getConnAtom(atom, i);
      if (visited.has(next)) continue;
      visited.add(next);
      branch.push(next);
      if (branch.length > 12) return [];
    }
  }
  return branch;
}

function* separateLabels(molecule, crowded) {
  if (crowded.size === 0) return;
  const labels = [...crowded];
  let attempts = 0;
  for (let bond = 0; bond < molecule.getAllBonds(); bond++) {
    if (molecule.getBondType(bond) !== Molecule.cBondTypeSingle || molecule.isRingBond(bond)) continue;
    const a = molecule.getBondAtom(0, bond);
    const b = molecule.getBondAtom(1, bond);
    for (const [pivot, first] of [[a, b], [b, a]]) {
      const branch = branchAtoms(molecule, pivot, first);
      if (!branch.some((atom) => crowded.has(atom)) || labels.every((atom) => branch.includes(atom))) continue;
      const x = molecule.getAtomX(pivot);
      const y = molecule.getAtomY(pivot);
      for (const angle of [Math.PI / 9, -Math.PI / 9, Math.PI / 6, -Math.PI / 6]) {
        const candidate = molecule.getCompactCopy();
        const cos = Math.cos(angle);
        const sin = Math.sin(angle);
        for (const atom of branch) {
          const dx = molecule.getAtomX(atom) - x;
          const dy = molecule.getAtomY(atom) - y;
          candidate.setAtomX(atom, x + dx * cos - dy * sin);
          candidate.setAtomY(atom, y + dx * sin + dy * cos);
        }
        yield candidate;
        if (++attempts >= 32) return;
      }
    }
  }
}

export function chooseLayout(molecule) {
  let best = molecule;
  let penalty = layoutPenalty(molecule);
  if (penalty < 0.01) return best;
  const identity = molecule.getIDCode();
  const canonical = Molecule.fromIDCode(identity);
  // Canonical atom ordering gives the coordinate inventor a different layout.
  // Keep the original molecule unless the new positions improve clearance.
  const candidates = function* () {
    yield canonical;
    for (const seed of [2, 7, 31]) {
      for (const source of [molecule, canonical]) {
        const copy = source.getCompactCopy();
        copy.inventCoordinates({ seed, keepHydrogens: true });
        yield copy;
      }
    }
  };
  for (const candidate of candidates()) {
    if (candidate.getAllAtoms() !== molecule.getAllAtoms()) continue;
    const nextPenalty = layoutPenalty(candidate);
    if (nextPenalty >= penalty || candidate.getIDCode() !== identity) continue;
    best = candidate;
    penalty = nextPenalty;
    if (penalty < 0.01) return best;
  }
  const crowded = new Set();
  layoutPenalty(best, crowded);
  for (const candidate of separateLabels(best, crowded)) {
    const nextPenalty = layoutPenalty(candidate);
    if (nextPenalty >= penalty || candidate.getIDCode() !== identity) continue;
    best = candidate;
    penalty = nextPenalty;
    if (penalty < 0.01) break;
  }
  return best;
}
