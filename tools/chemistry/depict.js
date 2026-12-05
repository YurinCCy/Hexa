import { Molecule, SSSearcher } from 'openchemlib';
import { chooseLayout } from './layout.js';
import { validateForDepiction } from './validate_molecule.js';

const groups = [
  ['羧基', '#8b359e', [['[CX3](=[OX1])[OX2H1]', [0, 1, 2]]]],
  ['酯基', '#036e6a', [
    ['[#6][CX3](=[OX1])[OX2][#6]', [1, 2, 3]],
    ['[CX3H1](=[OX1])[OX2][#6]', [0, 1, 2]],
  ]],
  ['酰胺基', '#8e5127', [['[CX3](=[OX1])[NX3]', [0, 1, 2]]]],
  ['酚羟基', '#4162ae', [['[c][OX2H1]', [0, 1]]]],
  ['醇羟基', '#a82b58', [['[CX4][OX2H1]', [0, 1]]]],
  ['醛基', '#654920', [['[CX3H1](=[OX1])[#6]', [0, 1]]]],
  ['酮羰基', '#3656a0', [['[#6][CX3](=[OX1])[#6]', [1, 2]]]],
];

// OpenChemLib uses this CIP text marker for an unspecified stereocentre.
const unspecifiedStereo = /<text\b[^>]*\bfill="rgb\(160,0,0\)"[^>]*>\?<\/text>/g;
const absoluteStereo = /<text\b[^>]*\bfill="rgb\(160,0,0\)"[^>]*>abs<\/text>/g;

function annotateGroups(molecule, svg) {
  // OpenChemLib's event markers carry atom positions in SVG coordinates.
  const points = new Map();
  const marker = /id="molecule:Atom:(\d+)" class="event" cx="(-?[\d.]+)" cy="(-?[\d.]+)"/g;
  for (const [, index, x, y] of svg.matchAll(marker)) {
    points.set(Number(index), [Number(x), Number(y)]);
  }

  const labels = [];
  const parts = [];
  const searcher = new SSSearcher({ matchAtomCharge: true });
  searcher.setMolecule(molecule);
  for (const [label, color, patterns] of groups) {
    const atoms = new Set();
    const bonds = new Set();
    for (const [smarts, indices] of patterns) {
      const query = Molecule.fromSmiles(smarts, { smartsMode: 'smarts', noCoordinates: true });
      query.setFragment(true);
      searcher.setFragment(query);
      if (!searcher.findFragmentInMolecule({ countMode: 'overlapping' })) continue;
      for (const mapping of searcher.getMatchList()) {
        const match = new Set(indices.map((index) => mapping[index]).filter((atom) => points.has(atom)));
        for (const atom of match) atoms.add(atom);
        for (let bond = 0; bond < molecule.getAllBonds(); bond++) {
          const start = molecule.getBondAtom(0, bond);
          const end = molecule.getBondAtom(1, bond);
          if (match.has(start) && match.has(end)) bonds.add(bond);
        }
      }
    }
    if (atoms.size === 0) continue;
    labels.push({ label, color });
    for (const bond of bonds) {
      const [x1, y1] = points.get(molecule.getBondAtom(0, bond));
      const [x2, y2] = points.get(molecule.getBondAtom(1, bond));
      parts.push('<line x1="' + x1 + '" y1="' + y1 + '" x2="' + x2 + '" y2="' + y2
        + '" stroke="' + color + '" stroke-width="13" opacity=".24"/>');
    }
    for (const atom of atoms) {
      const [x, y] = points.get(atom);
      parts.push('<circle cx="' + x + '" cy="' + y + '" r="8" fill="' + color + '" opacity=".20"/>');
    }
  }
  return { svg: svg.replace(/<svg[^>]*>/, (opening) => opening + parts.join('')), groups: labels };
}

function normalizeSmiles(value) {
  if (typeof value !== 'string') return '';
  return value.trim()
    .replace(/^\x60([^\x60]+)\x60$/, '$1')
    .replace(/\s*\.\s*/g, '.')
    .replace(/\[[^\]]+\]/g, (atom) => atom.replace(/−/g, '-').replace(/＋/g, '+'))
    .trim();
}

function parseMolecule(value, { routeSchematic = null } = {}) {
  const smiles = normalizeSmiles(value);
  if (!/^[!-~]{1,400}$/.test(smiles)) return null;
  if (/\[(?:Ac|Ar|Pr)(?:[+-]\d*|\d*[+-]?)?\]/.test(smiles)) return null;
  const molecule = Molecule.fromSmiles(smiles);
  if (molecule.getAllAtoms() === 0 || molecule.getAllAtoms() > 160) return null;
  try {
    validateForDepiction(molecule);
  } catch (error) {
    if (!routeSchematic || !/atom valence exceeded$/.test(String(error))) throw error;
    let magnesium = -1;
    for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
      const charge = molecule.getAtomCharge(atom);
      if (charge === 0) continue;
      if (charge !== 1 || molecule.getAtomicNo(atom) !== 12 || magnesium !== -1) throw error;
      magnesium = atom;
    }
    if (magnesium === -1 || molecule.getAllConnAtoms(magnesium) !== 2) throw error;
    const elements = [0, 1].map((bond) => {
      if (molecule.getConnBondOrder(magnesium, bond) !== 1) throw error;
      const neighbor = molecule.getConnAtom(magnesium, bond);
      const element = molecule.getAtomicNo(neighbor);
      if (element !== 6 && molecule.getAllConnAtoms(neighbor) !== 1) throw error;
      return element;
    });
    if (!elements.includes(6) || !elements.some((n) => n === 17 || n === 35 || n === 53)) throw error;
    // Render the conventional R–Mg–X connectivity as a marked schematic.
    // The original charge-bearing SMILES stays out of structure validation.
    molecule.setAtomCharge(magnesium, 0);
    validateForDepiction(molecule);
    routeSchematic.applied = true;
  }
  return molecule;
}

function readRouteMolecule(value, routeSchematic) {
  try {
    const molecule = parseMolecule(value, { routeSchematic });
    if (molecule) return { molecule };
    return { issue: normalizeSmiles(value) ? 'unsupported' : 'missing' };
  } catch (error) {
    const message = String(error);
    if (/valence|unbalanced atom charge/i.test(message)) return { issue: 'valence' };
    return { issue: /SmilesParser/i.test(message) ? 'syntax' : 'unsupported' };
  }
}

globalThis.hexaRouteMoleculeIssues = (smilesList) => JSON.stringify(smilesList.map(
  (value) => readRouteMolecule(value, { applied: false }).issue ?? null,
));

globalThis.hexaMoleculeIds = (smilesList) => JSON.stringify(smilesList.map((value) => {
  try {
    return parseMolecule(value)?.getIDCode() ?? null;
  } catch {
    return null;
  }
}));

// A standalone alkyl substitution can lose the leaving halide and retain its scaffold.
// A non-halogen neutral C/H/O/N substrate (e.g. a ketone or alcohol) must keep its full scaffold.
function alkylationPreservesScaffold(substrate, product) {
  const leavingGroups = [];
  let hasHalogen = false;
  let organicOnly = true;
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    const element = substrate.getAtomicNo(atom);
    if (substrate.getAtomCharge(atom) !== 0) organicOnly = false;
    if (![1, 6, 7, 8].includes(element)) organicOnly = false;
    if ([17, 35, 53].includes(element)) {
      hasHalogen = true;
      if (substrate.getConnAtoms(atom) === 1) {
        const carbon = substrate.getConnAtom(atom, 0);
        if (substrate.getAtomicNo(carbon) === 6 && substrate.getAtomPi(carbon) === 0 &&
            !substrate.isAromaticAtom(carbon) && substrate.getConnBondOrder(atom, 0) === 1) {
          leavingGroups.push(atom);
        }
      }
    }
  }
  const searcher = new SSSearcher({ matchAtomCharge: true });
  searcher.setMolecule(product);
  if (leavingGroups.length > 0) {
    return leavingGroups.some((atom) => {
      const fragment = substrate.getCompactCopy();
      fragment.deleteAtom(atom);
      fragment.setFragment(true);
      searcher.setFragment(fragment);
      return searcher.isFragmentInMolecule();
    });
  }
  if (hasHalogen || !organicOnly) return null;
  const fragment = substrate.getCompactCopy();
  fragment.setFragment(true);
  searcher.setFragment(fragment);
  return searcher.isFragmentInMolecule();
}

// Removing the acyclic ethyl ester group must leave the rest of the graph intact.
function ethylEsterDecarboxylationMatches(substrate, product) {
  const ester = new SSSearcher({ matchAtomCharge: true });
  ester.setMolecule(substrate);
  const pattern = Molecule.fromSmiles('CC(=O)OCC');
  pattern.setFragment(true);
  ester.setFragment(pattern);
  if (ester.findFragmentInMolecule() !== 1) return null;
  const [[alpha, carbonyl, oxygen, esterOxygen, ethyl, methyl]] = ester.getMatchList();
  const atoms = [carbonyl, oxygen, esterOxygen, ethyl, methyl];
  const degrees = [3, 1, 2, 2, 1];
  if (substrate.getAtomicNo(alpha) !== 6 || substrate.getAtomRingSize(carbonyl) !== 0 ||
      atoms.some((atom, index) => substrate.getAllConnAtoms(atom) !== degrees[index])) return null;
  const expected = substrate.getCompactCopy();
  expected.deleteAtoms(atoms);
  expected.stripStereoInformation();
  product.stripStereoInformation();
  return expected.getIDCode() === product.getIDCode();
}

function fragmentMatches(molecule, smiles) {
  const searcher = new SSSearcher({ matchAtomCharge: true });
  const query = Molecule.fromSmiles(smiles, { smartsMode: 'smarts', noCoordinates: true });
  query.setFragment(true);
  searcher.setMolecule(molecule);
  searcher.setFragment(query);
  return searcher.findFragmentInMolecule({ countMode: 'overlapping' })
    ? searcher.getMatchList()
    : [];
}

function sameGraphWithoutStereo(left, right) {
  const first = left.getCompactCopy();
  const second = right.getCompactCopy();
  first.stripStereoInformation();
  second.stripStereoInformation();
  return first.getIDCode() === second.getIDCode();
}

function hydrideNitrileReductionMatches(substrate, product) {
  const nitriles = fragmentMatches(substrate, '[#6]-[CX2]#[NX1]');
  if (nitriles.length !== 1 || product.getFragments().length !== 1) return null;
  const [, carbon, nitrogen] = nitriles[0];
  const carbonyls = [];
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    const element = substrate.getAtomicNo(atom);
    if (substrate.getAtomCharge(atom) !== 0) return null;
    if (element === 6 || element === 1 || atom === nitrogen) continue;
    if (element !== 8 || substrate.getConnAtoms(atom) !== 1) return null;
    if (substrate.getConnBondOrder(atom, 0) === 2) {
      const center = substrate.getConnAtom(atom, 0);
      for (let i = 0; i < substrate.getConnAtoms(center); i++) {
        const neighbor = substrate.getConnAtom(center, i);
        if (neighbor !== atom && substrate.getAtomicNo(neighbor) !== 6) return null;
      }
      carbonyls.push(substrate.getBond(atom, center));
    }
  }
  const expected = substrate.getCompactCopy();
  const cnBond = substrate.getBond(carbon, nitrogen);
  expected.setBondType(cnBond, Molecule.cBondTypeSingle);
  if (sameGraphWithoutStereo(expected, product)) return true;
  for (const bond of carbonyls) expected.setBondType(bond, Molecule.cBondTypeSingle);
  if (sameGraphWithoutStereo(expected, product)) return true;
  // Multiple reducible carbonyls can introduce selectivity not resolved here.
  return carbonyls.length <= 1 ? false : null;
}

function pccAlcoholOxidationMatches(substrate, product) {
  const alcohols = fragmentMatches(substrate, '[CX4]-[OX2H1]');
  if (alcohols.length !== 1 || product.getFragments().length !== 1) return null;
  const [[center, oxygen]] = alcohols;
  const coBond = substrate.getBond(center, oxygen);
  if (substrate.getAllHydrogens(center) > 0) {
    const expected = substrate.getCompactCopy();
    expected.setBondType(coBond, Molecule.cBondTypeDouble);
    return sameGraphWithoutStereo(expected, product);
  }
  // Tertiary allylic alcohols can undergo oxidative transposition. The
  // alkene moves toward the original alcohol and the oxygen moves away.
  for (const [first, , middle, end] of fragmentMatches(
    substrate, '[CX4](-[OX2H1])-[CX3]=[CX3]',
  )) {
    if (first !== center || substrate.getAllHydrogens(end) === 0) continue;
    const expected = substrate.getCompactCopy();
    expected.setBondType(substrate.getBond(middle, end), Molecule.cBondTypeSingle);
    expected.setBondType(substrate.getBond(center, middle), Molecule.cBondTypeDouble);
    const centerEnd = expected.getBondAtom(0, coBond) === center ? 0 : 1;
    expected.setBondAtom(centerEnd, coBond, end);
    expected.setBondType(coBond, Molecule.cBondTypeDouble);
    if (sameGraphWithoutStereo(expected, product)) return true;
  }
  return false;
}

function cycleRank(molecule) {
  return molecule.getAllBonds() - molecule.getAllAtoms() + molecule.getFragments().length;
}

function matchesReactants(reactants, ...smiles) {
  const actual = reactants.getFragments().map((part) => part.getIDCode()).sort();
  const expected = smiles.map((value) => Molecule.fromSmiles(value).getIDCode()).sort();
  return actual.length === expected.length && actual.every((id, index) => id === expected[index]);
}

function worksheetProductCheck(kind, reactants, product) {
  if (kind === 'blank_lactone_phenylgrignard') {
    if (!matchesReactants(reactants, 'O=C1OCCC1', '[Mg](Br)c1ccccc1')) return null;
    return product.getIDCode() === Molecule.fromSmiles('OCCCC(O)(c1ccccc1)c2ccccc2').getIDCode();
  }
  if (kind === 'blank_acetoacetate_benzylation') {
    if (!matchesReactants(reactants, 'CCOC(=O)CC(C)=O', 'BrCc1ccccc1')) return null;
    return product.getIDCode() === Molecule.fromSmiles('CCOC(=O)C(Cc1ccccc1)C(C)=O').getIDCode();
  }
  if (kind === 'blank_acetoacetate_hydrolysis') {
    if (!matchesReactants(reactants, 'CCOC(=O)C(Cc1ccccc1)C(C)=O')) return null;
    return ethylEsterDecarboxylationMatches(reactants, product);
  }
  return null;
}

function betaKetoAcidDecarboxylationMatches(substrate, product) {
  const acids = new Map();
  for (const [ketone, , , acid, oxygen, hydroxyl] of fragmentMatches(
    substrate, '[CX3](=[OX1])[CX4][CX3](=[OX1])[OX2H1]',
  )) {
    const neighbors = Array.from({ length: substrate.getConnAtoms(ketone) },
      (_, bond) => substrate.getConnAtom(ketone, bond));
    if (neighbors.filter((atom) => substrate.getAtomicNo(atom) === 6).length === 2) {
      acids.set(acid, [acid, oxygen, hydroxyl]);
    }
  }
  if (acids.size !== 1) return null;
  const expected = substrate.getCompactCopy();
  expected.deleteAtoms(acids.values().next().value);
  return sameGraphWithoutStereo(expected, product);
}

// For a neutral C/O substrate with one aldehyde or ketone and no other
// unsaturation, these two reactions have an unambiguous constitutional product.
function simpleCarbonylAdditionMatches(substrate, product, addsMethyl) {
  const oxygens = [];
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    const element = substrate.getAtomicNo(atom);
    if (substrate.getAtomCharge(atom) !== 0 || ![6, 8].includes(element)) return null;
    if (element === 8) oxygens.push(atom);
  }
  if (oxygens.length !== 1) return null;
  const [oxygen] = oxygens;
  if (substrate.getConnAtoms(oxygen) !== 1 || substrate.getConnBondOrder(oxygen, 0) !== 2) return null;
  const carbon = substrate.getConnAtom(oxygen, 0);
  const carbonyl = substrate.getBond(carbon, oxygen);
  for (let bond = 0; bond < substrate.getAllBonds(); bond++) {
    if (bond !== carbonyl && substrate.getBondOrder(bond) !== 1) return null;
  }
  const expected = substrate.getCompactCopy();
  expected.setBondType(carbonyl, Molecule.cBondTypeSingle);
  if (addsMethyl) expected.addBond(carbon, expected.addAtom(6));
  return sameGraphWithoutStereo(expected, product);
}

function spiroKetalHydrolysisMatches(substrate, product) {
  const rings = substrate.getRingSet();
  for (const [center, firstOxygen, firstCarbon, secondCarbon, secondOxygen]
       of fragmentMatches(substrate, '[CX4]1[OX2][CH2][CH2][OX2]1')) {
    const glycolRing = [firstOxygen, firstCarbon, secondCarbon, secondOxygen];
    if (substrate.getAllConnAtoms(center) !== 4 ||
        Array.from({ length: 4 }, (_, index) => substrate.getConnAtom(center, index))
          .filter((atom) => substrate.getAtomicNo(atom) === 6).length !== 2 ||
        !Array.from({ length: rings.getSize() }, (_, index) => rings.getRingAtoms(index))
          .some((ring) => ring.includes(center) && glycolRing.every((atom) => !ring.includes(atom)))) {
      continue;
    }
    const expected = substrate.getCompactCopy();
    expected.setBondType(substrate.getBond(center, firstOxygen), Molecule.cBondTypeDouble);
    expected.deleteAtoms([firstCarbon, secondCarbon, secondOxygen]);
    if (expected.getIDCode() === product.getIDCode()) return true;
  }
  return false;
}

function diethylEsterHydrolysisMatches(substrate, product) {
  const esters = new Map(fragmentMatches(substrate, '[#6][CX3](=[OX1])[OX2][CH2][CH3]')
    .map(([, carbonyl, , , ethyl, methyl]) => [carbonyl, [ethyl, methyl]]));
  if (esters.size !== 2) return false;
  const expected = substrate.getCompactCopy();
  expected.deleteAtoms([...esters.values()].flat());
  return expected.getIDCode() === product.getIDCode();
}

function monoalkyneReductionMatches(substrate, product, expectedParity) {
  if (substrate.getAllAtoms() < 2 ||
      Array.from({ length: substrate.getAllAtoms() }, (_, index) => index).some((atom) =>
        substrate.getAtomicNo(atom) !== 6 || substrate.getAtomCharge(atom) !== 0 ||
        substrate.getAtomRingSize(atom) !== 0)) return null;
  const multipleBonds = Array.from({ length: substrate.getAllBonds() }, (_, index) => index)
    .filter((bond) => substrate.getBondOrder(bond) > 1);
  const [triple] = multipleBonds;
  if (multipleBonds.length !== 1 || substrate.getBondOrder(triple) !== 3) return null;
  const terminal = [0, 1].some((end) =>
    substrate.getConnAtoms(substrate.getBondAtom(end, triple)) === 1);
  product.ensureHelperArrays(Molecule.cHelperCIP);
  const doubles = Array.from({ length: product.getAllBonds() }, (_, index) => index)
    .filter((bond) => product.getBondOrder(bond) === 2);
  if (doubles.length !== 1) return false;
  const parity = product.getBondCIPParity(doubles[0]);
  const expected = substrate.getCompactCopy();
  expected.setBondType(triple, Molecule.cBondTypeDouble);
  expected.stripStereoInformation();
  const productGraph = product.getCompactCopy();
  productGraph.stripStereoInformation();
  return expected.getIDCode() === productGraph.getIDCode() &&
    (terminal || parity === expectedParity);
}

function arylNitrogenDistance(molecule) {
  molecule.ensureHelperArrays(Molecule.cHelperRings);
  const arylCarbons = [];
  const nitrogens = [];
  for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
    const element = molecule.getAtomicNo(atom);
    if (element === 6 && molecule.isAromaticAtom(atom)) arylCarbons.push(atom);
    if (element === 7 && !molecule.isRingAtom(atom)) nitrogens.push(atom);
  }
  if (arylCarbons.length !== 6 || nitrogens.length !== 1) return null;
  const distances = arylCarbons.map((atom) => molecule.getPathLength(atom, nitrogens[0]))
    .filter((distance) => distance > 0);
  return distances.length ? Math.min(...distances) : null;
}

function isAcylCarbon(molecule, atom) {
  if (molecule.getAtomicNo(atom) !== 6) return false;
  for (let index = 0; index < molecule.getConnAtoms(atom); index++) {
    if (molecule.getConnBondOrder(atom, index) === 2 &&
        molecule.getAtomicNo(molecule.getConnAtom(atom, index)) === 8) return true;
  }
  return false;
}

function hasCyclicAnhydride(product) {
  product.ensureHelperArrays(Molecule.cHelperRings);
  for (let atom = 0; atom < product.getAllAtoms(); atom++) {
    if (product.getAtomicNo(atom) !== 8 || !product.isRingAtom(atom) ||
        product.getConnAtoms(atom) !== 2) continue;
    if ([0, 1].every((index) => isAcylCarbon(product, product.getConnAtom(atom, index)))) {
      return true;
    }
  }
  return false;
}

function cyclicAnhydridePossible(substrate, product) {
  if (!hasCyclicAnhydride(product)) return null;
  let acylSites = 0;
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    if (!isAcylCarbon(substrate, atom)) continue;
    for (let index = 0; index < substrate.getConnAtoms(atom); index++) {
      const element = substrate.getAtomicNo(substrate.getConnAtom(atom, index));
      if ([7, 8, 9, 16, 17, 35, 53].includes(element) &&
          substrate.getConnBondOrder(atom, index) === 1) {
        acylSites++;
        break;
      }
    }
  }
  return acylSites >= 2;
}

function countElement(molecule, atomicNo) {
  let total = 0;
  for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
    if (molecule.getAtomicNo(atom) === atomicNo) total++;
  }
  return total;
}

function countAcyclicEsters(molecule) {
  let count = 0;
  for (const smiles of ['[#6][CX3](=[OX1])[OX2][#6]', '[CX3H1](=[OX1])[OX2][#6]']) {
    for (const match of fragmentMatches(molecule, smiles)) {
      const carbonyl = smiles.startsWith('[CX3H1]') ? match[0] : match[1];
      const esterOxygen = smiles.startsWith('[CX3H1]') ? match[2] : match[3];
      if (molecule.getAtomRingSize(carbonyl) === 0 && molecule.getAtomRingSize(esterOxygen) === 0) {
        count++;
      }
    }
  }
  return count;
}

function hydrideReductionNoHydration(substrate, product) {
  if (product.getFragments().length !== 1) return null;
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    if (substrate.getAtomCharge(atom) !== 0) return null;
  }
  for (let atom = 0; atom < product.getAllAtoms(); atom++) {
    if (product.getAtomCharge(atom) !== 0) return null;
  }
  const reducedEsters = Math.max(0, countAcyclicEsters(substrate) - countAcyclicEsters(product));
  const reducedAcids = Math.max(
    0,
    fragmentMatches(substrate, '[CX3](=[OX1])[OX2H1]').length -
      fragmentMatches(product, '[CX3](=[OX1])[OX2H1]').length,
  );
  const reducedAmides = Math.max(
    0,
    fragmentMatches(substrate, '[CX3](=[OX1])[NX3]').length -
      fragmentMatches(product, '[CX3](=[OX1])[NX3]').length,
  );
  const maxAllowedOxygens = countElement(substrate, 8) - reducedEsters - reducedAcids - reducedAmides;
  return countElement(product, 8) <= maxAllowedOxygens;
}

function intramolecularAldolMatches(substrate, product) {
  if (product.getFragments().length !== 1) return null;
  const carbonyls = [];
  for (let atom = 0; atom < substrate.getAllAtoms(); atom++) {
    if (substrate.getAtomCharge(atom) !== 0) return null;
    if (substrate.getAtomicNo(atom) !== 6) continue;
    let oxygen = -1;
    let nonCarbon = false;
    for (let bond = 0; bond < substrate.getConnAtoms(atom); bond++) {
      const neighbor = substrate.getConnAtom(atom, bond);
      const element = substrate.getAtomicNo(neighbor);
      const order = substrate.getConnBondOrder(atom, bond);
      if (element === 8 && order === 2 && substrate.getConnAtoms(neighbor) === 1 && oxygen === -1) {
        oxygen = neighbor;
      } else if (element !== 6 && element !== 1) {
        nonCarbon = true;
      }
    }
    if (oxygen !== -1 && !nonCarbon) carbonyls.push([atom, oxygen]);
  }
  if (carbonyls.length < 2) return null;
  for (const [c1] of carbonyls) {
    for (let bond = 0; bond < substrate.getConnAtoms(c1); bond++) {
      const alpha = substrate.getConnAtom(c1, bond);
      if (substrate.getConnBondOrder(c1, bond) !== 1 ||
          substrate.getAtomicNo(alpha) !== 6 ||
          substrate.getAtomPi(alpha) !== 0 ||
          substrate.getAllHydrogens(alpha) < 1) {
        continue;
      }
      for (const [c2, o2] of carbonyls) {
        if (c1 === c2 || alpha === c2 || substrate.getBond(alpha, c2) !== -1) continue;
        const path = substrate.getPathLength(alpha, c2);
        if (path < 4 || path > 6) continue;
        const carbonylBond = substrate.getBond(c2, o2);
        const addition = substrate.getCompactCopy();
        addition.addBond(alpha, c2);
        addition.setBondType(carbonylBond, Molecule.cBondTypeSingle);
        if (sameGraphWithoutStereo(addition, product)) return true;
        if (substrate.getAllHydrogens(alpha) >= 2) {
          const condensation = substrate.getCompactCopy();
          const newBond = condensation.addBond(alpha, c2);
          condensation.setBondType(newBond, Molecule.cBondTypeDouble);
          condensation.deleteAtom(o2);
          if (sameGraphWithoutStereo(condensation, product)) return true;
        }
      }
    }
  }
  return false;
}

function ringKetoneBranchDistance(molecule) {
  molecule.ensureHelperArrays(Molecule.cHelperRings);
  const rings = molecule.getRingSet();
  const nonAromaticRings = [];
  for (let ring = 0; ring < rings.getSize(); ring++) {
    if (!rings.isAromatic(ring)) nonAromaticRings.push(rings.getRingAtoms(ring));
  }
  if (nonAromaticRings.length !== 1) return null;
  const ringAtoms = nonAromaticRings[0];
  const ringSet = new Set(ringAtoms);
  const ketones = [];
  const branches = [];
  for (const atom of ringAtoms) {
    if (molecule.getAtomicNo(atom) !== 6) continue;
    let ringCarbons = 0;
    let carbonylOxygen = false;
    for (let bond = 0; bond < molecule.getConnAtoms(atom); bond++) {
      const neighbor = molecule.getConnAtom(atom, bond);
      const element = molecule.getAtomicNo(neighbor);
      const order = molecule.getConnBondOrder(atom, bond);
      if (ringSet.has(neighbor) && element === 6 && order === 1) ringCarbons++;
      if (!ringSet.has(neighbor) && element === 8 && order === 2 &&
          molecule.getConnAtoms(neighbor) === 1) {
        carbonylOxygen = true;
      }
    }
    if (ringCarbons === 2 && carbonylOxygen) {
      ketones.push(atom);
    } else if (molecule.getAtomPi(atom) === 0 && molecule.getConnAtoms(atom) > 2) {
      branches.push(atom);
    }
  }
  if (ketones.length !== 1 || branches.length !== 1) return null;
  for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
    if (ringSet.has(atom) || molecule.getAtomicNo(atom) !== 6) continue;
    let carbonNeighbors = 0;
    let carbonylOxygen = false;
    for (let bond = 0; bond < molecule.getConnAtoms(atom); bond++) {
      const element = molecule.getAtomicNo(molecule.getConnAtom(atom, bond));
      const order = molecule.getConnBondOrder(atom, bond);
      if (element === 6 && order === 1) carbonNeighbors++;
      if (element === 8 && order === 2) carbonylOxygen = true;
    }
    if (carbonNeighbors === 2 && carbonylOxygen) return null;
  }
  return molecule.getPathLength(ketones[0], branches[0]) || null;
}

globalThis.hexaRouteStepChecks = (steps) => JSON.stringify(steps.map(([kind, source, target]) => {
  try {
    const substrate = parseMolecule(source);
    const product = parseMolecule(target);
    if (!substrate || !product) return null;
    if (kind.startsWith('blank_')) return worksheetProductCheck(kind, substrate, product);
    if (kind.startsWith('aryl_nitrogen_bonds:')) {
      const distance = arylNitrogenDistance(substrate);
      return distance === null ? null : distance === Number(kind.split(':')[1]);
    }
    if (kind.startsWith('ring_ketone_branch_bonds:')) {
      const distance = ringKetoneBranchDistance(substrate);
      return distance === null ? null : distance === Number(kind.split(':')[1]);
    }
    if (kind === 'two_ring_closures') {
      return cycleRank(product) - cycleRank(substrate) >= 2;
    }
    if (kind === 'ring_closure') {
      return cycleRank(product) > cycleRank(substrate);
    }
    if (kind === 'ring_opening') {
      const before = cycleRank(substrate);
      return before === 0 ? null : cycleRank(product) < before;
    }
    if (kind === 'hydrolysis_without_ring_formation') {
      return cycleRank(product) <= cycleRank(substrate);
    }
    if (kind === 'lactonization_anhydride_conflict') {
      return hasCyclicAnhydride(product) ? false : null;
    }
    if (kind === 'same_graph_without_stereo') return sameGraphWithoutStereo(substrate, product);
    if (substrate.getFragments().length !== 1) return null;
    substrate.ensureHelperArrays(Molecule.cHelperRings);
    if (kind === 'nitrile_hydride_reduction') return hydrideNitrileReductionMatches(substrate, product);
    if (kind === 'hydride_reduction') return hydrideReductionNoHydration(substrate, product);
    if (kind === 'intramolecular_aldol') return intramolecularAldolMatches(substrate, product);
    if (kind === 'pcc_alcohol_oxidation') return pccAlcoholOxidationMatches(substrate, product);
    if (kind === 'cyclic_anhydride') return cyclicAnhydridePossible(substrate, product);
    if (kind === 'alkylation') return alkylationPreservesScaffold(substrate, product);
    if (kind === 'ester_decarboxylation') return ethylEsterDecarboxylationMatches(substrate, product);
    if (kind === 'beta_keto_acid_decarboxylation') return betaKetoAcidDecarboxylationMatches(substrate, product);
    if (kind === 'simple_carbonyl_reduction') return simpleCarbonylAdditionMatches(substrate, product, false);
    if (kind === 'simple_methyl_grignard') return simpleCarbonylAdditionMatches(substrate, product, true);
    if (kind === 'spiro_ketal_hydrolysis') return spiroKetalHydrolysisMatches(substrate, product);
    if (kind === 'diethyl_ester_hydrolysis') return diethylEsterHydrolysisMatches(substrate, product);
    if (kind === 'monoalkyne_cis_reduction') {
      return monoalkyneReductionMatches(substrate, product, Molecule.cBondCIPParityZorM);
    }
    if (kind === 'monoalkyne_trans_reduction') {
      return monoalkyneReductionMatches(substrate, product, Molecule.cBondCIPParityEorP);
    }
    if (kind === 'cyclopentanone_enamine') {
      if (substrate.getIDCode() !== Molecule.fromSmiles('O=C1CCCC1').getIDCode()) return null;
      return product.getIDCode() === Molecule.fromSmiles('C1CCC=C1N2CCCC2').getIDCode();
    }
    return null;
  } catch {
    return null;
  }
}));

function ketoneBranchDistance(molecule) {
  const ketones = [];
  const branches = [];
  for (let atom = 0; atom < molecule.getAtoms(); atom++) {
    if (molecule.getAtomicNo(atom) !== 6 || molecule.getAtomRingSize(atom) !== 0) continue;
    let carbonNeighbors = 0;
    let carbonylOxygen = false;
    for (let bond = 0; bond < molecule.getConnAtoms(atom); bond++) {
      const element = molecule.getAtomicNo(molecule.getConnAtom(atom, bond));
      const order = molecule.getConnBondOrder(atom, bond);
      if (element === 6 && order === 1) carbonNeighbors++;
      if (element === 8 && order === 2) carbonylOxygen = true;
    }
    if (carbonNeighbors === 2 && carbonylOxygen) ketones.push(atom);
    if (carbonNeighbors >= 3 && molecule.getAtomPi(atom) === 0) branches.push(atom);
  }
  if (ketones.length !== 1 || branches.length !== 1) return null;
  return molecule.getPathLength(ketones[0], branches[0]) || null;
}

globalThis.hexaMoleculeFacts = (smiles) => {
  try {
    const molecule = parseMolecule(smiles);
    if (!molecule) return '[null]';
    const rings = molecule.getRingSet();
    let aromaticRings = 0;
    for (let ring = 0; ring < rings.getSize(); ring++) {
      if (rings.getRingSize(ring) === 6 && rings.isAromatic(ring)) aromaticRings++;
    }
    let bromine = 0;
    let chlorine = 0;
    let carbonCount = 0;
    let hydrocarbon = true;
    let stereoCenters = 0;
    const stereo = [];
    molecule.ensureHelperArrays(Molecule.cHelperCIP);
    const atomCount = molecule.getAllAtoms();
    for (let atom = 0; atom < atomCount; atom++) {
      const atomicNumber = molecule.getAtomicNo(atom);
      if (atomicNumber === 6) carbonCount++;
      if (atomicNumber !== 6 && atomicNumber !== 1) hydrocarbon = false;
      if (atomicNumber === 35) bromine++;
      if (atomicNumber === 17) chlorine++;
      if (molecule.isAtomStereoCenter(atom) && molecule.getAtomPi(atom) !== 2
          && !molecule.isAtomParityPseudo(atom)) {
        stereoCenters++;
        const parity = molecule.getAtomCIPParity(atom);
        if (parity === Molecule.cAtomCIPParityRorM) stereo.push('R');
        if (parity === Molecule.cAtomCIPParitySorP) stereo.push('S');
      }
    }
    let singleRingSize = null;
    const bondCount = molecule.getAllBonds();
    for (let bond = 0; bond < bondCount; bond++) {
      if (molecule.getBondOrder(bond) !== 2 || molecule.isBondParityPseudo(bond)) continue;
      const parity = molecule.getBondCIPParity(bond);
      if (parity === Molecule.cBondCIPParityEorP) stereo.push('E');
      if (parity === Molecule.cBondCIPParityZorM) stereo.push('Z');
    }
    const components = molecule.getFragments().length;
    const connected = components === 1;
    const ringAtoms = Array.from({ length: rings.getSize() },
      (_, index) => new Set(rings.getRingAtoms(index)));
    const spiro = ringAtoms.some((ring, index) => ringAtoms.slice(index + 1)
      .some((other) => [...ring].filter((atom) => other.has(atom)).length === 1));
    const complexRings = bondCount - atomCount + components >= 3 || spiro;
    const acyclicHydrocarbon = connected && hydrocarbon && bondCount === atomCount - 1;
    // A connected molecule with as many edges as vertices has one cycle.
    // Per-atom ring sizes also cover cycles beyond getRingSet()'s small rings.
    if (connected && bondCount === atomCount) {
      const ringSize = Math.max(...Array.from(
        { length: atomCount }, (_, atom) => molecule.getAtomRingSize(atom),
      ));
      singleRingSize = ringSize || null;
    }
    return JSON.stringify([{
      aromaticRings, bromine, chlorine, carbonCount, singleRingSize, acyclicHydrocarbon, complexRings,
      ketoneBranchDistance: connected ? ketoneBranchDistance(molecule) : null,
      stereoCenters, stereo: stereo.sort(),
    }]);
  } catch {
    return '[null]';
  }
};

// @ and @@ depend on the traversal order in SMILES. Compare the actual
// Cahn–Ingold–Prelog descriptor before changing a single specified center.
globalThis.hexaAlignAbsoluteStereo = (value, expected) => {
  try {
    if (expected !== 'R' && expected !== 'S') return '[null]';
    const smiles = normalizeSmiles(value);
    if (smiles.match(/@{1,2}/g)?.length !== 1) return '[null]';
    const desired = expected === 'R' ? Molecule.cAtomCIPParityRorM : Molecule.cAtomCIPParitySorP;
    const current = (source) => {
      const molecule = parseMolecule(source);
      if (!molecule) return null;
      molecule.ensureHelperArrays(Molecule.cHelperCIP);
      const parities = [];
      for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
        const parity = molecule.getAtomCIPParity(atom);
        if (parity !== Molecule.cAtomCIPParityNone) parities.push(parity);
      }
      return parities.length === 1 ? parities[0] : null;
    };
    const parity = current(smiles);
    if (parity === desired) return JSON.stringify([smiles]);
    if (parity !== Molecule.cAtomCIPParityRorM && parity !== Molecule.cAtomCIPParitySorP) {
      return '[null]';
    }
    const inverted = smiles.replace(/@{1,2}/, (token) => token === '@' ? '@@' : '@');
    return JSON.stringify([current(inverted) === desired ? inverted : null]);
  } catch {
    return '[null]';
  }
};

globalThis.hexaDrawMolecules = (smilesList, annotate, allowRouteSchematic = false, reportFailures = false) => JSON.stringify(
  smilesList.map((value) => {
    try {
      const routeSchematic = allowRouteSchematic ? { applied: false } : null;
      const { molecule: parsed, issue } = readRouteMolecule(value, routeSchematic);
      if (!parsed) return reportFailures ? { issue } : null;
      const molecule = chooseLayout(parsed);
      const svg = molecule.toSVG(180, 115, 'molecule', {
        autoCrop: true,
        autoCropMargin: 10,
        suppressChiralText: true,
      });
      const drawing = annotate ? annotateGroups(molecule, svg) : { svg, groups: [] };
      if (routeSchematic?.applied) drawing.grignardSchematic = true;
      const cleaned = drawing.svg.replace(unspecifiedStereo, '');
      if (cleaned !== drawing.svg) drawing.stereochemistryUnspecified = true;
      for (let bond = 0; bond < molecule.getAllBonds(); bond++) {
        if (molecule.getBondType(bond) === Molecule.cBondTypeCross) {
          drawing.doubleBondStereoUnspecified = true;
          break;
        }
      }
      drawing.svg = cleaned
        .replace(absoluteStereo, '')
        .replace(/<style>[\s\S]*?<\/style>/, '')
        .replace(/^\s*<[^<>\n]*class="event"[^<>\n]*\/\s*>\s*$/gm, '');
      return drawing;
    } catch {
      return reportFailures ? { issue: 'rendering' } : null;
    }
  }),
);
