// Offline feasibility probe. No question, answer key, model or network input.
import { Molecule } from 'openchemlib';
import { structureIdentity } from './benchmark.mjs';

const chains = '甲乙丙丁戊己庚辛壬癸';
const carbonCount = (word) => chains.indexOf(word) + 1;
const cip = { R: Molecule.cAtomCIPParityRorM, S: Molecule.cAtomCIPParitySorP };

// Only two explicitly numbered, internal halogenated carbons on a straight
// chain. @/@@ depend on SMILES traversal: check CIP at each specified atom.
function encodeDihalide(name) {
  const match = /^\(([2-9])([RS]),([2-9])([RS])\)-\1,\3-二(氯|溴)([丁戊己庚辛壬癸])烷$/u.exec(name);
  if (!match) return null;
  const [, first, left, second, right, element, chain] = match;
  const n = carbonCount(chain);
  const a = Number(first), b = Number(second);
  if (a >= b || b >= n) return null;
  const carbon = (tag) => '[C' + tag + 'H](' + (element === '溴' ? 'Br' : 'Cl') + ')';
  const matches = new Map();
  for (const [x, y] of [['@', '@'], ['@', '@@'], ['@@', '@'], ['@@', '@@']]) {
    const smiles = 'C'.repeat(a - 1) + carbon(x) + 'C'.repeat(b - a - 1) + carbon(y) + 'C'.repeat(n - b);
    const molecule = Molecule.fromSmiles(smiles);
    molecule.ensureHelperArrays(Molecule.cHelperCIP);
    // The first halogen takes one atom index before the second center.
    if (molecule.getAtomCIPParity(a - 1) !== cip[left] ||
        molecule.getAtomCIPParity(b) !== cip[right]) continue;
    const id = structureIdentity(smiles);
    if (id) matches.set(id.full, smiles);
  }
  return matches.size === 1 ? matches.values().next().value : null;
}

export function encodeName(name) {
  // Unbranched primary or symmetric secondary alcohols only. No guessing
  // unspecified stereochemistry at an asymmetric alcohol carbon.
  const alcohol = /^([1-9])-([乙丙丁戊己庚辛壬癸])醇$/u.exec(name);
  if (alcohol) {
    const n = carbonCount(alcohol[2]), i = Number(alcohol[1]);
    if (i === 1) return 'O' + 'C'.repeat(n);
    if (2 * i === n + 1) return 'C'.repeat(i) + '(O)' + 'C'.repeat(n - i);
    return null;
  }
  // Unsubstituted or terminal phenyl-substituted straight-chain ethyl esters.
  const ester = /^(?:([2-9])-苯基)?([甲乙丙丁戊己庚辛壬癸])酸乙酯$/u.exec(name);
  if (ester) {
    const n = carbonCount(ester[2]);
    if (ester[1] && Number(ester[1]) !== n) return null;
    return 'CCOC(=O)' + 'C'.repeat(n - 1) + (ester[1] ? 'c1ccccc1' : '');
  }
  return encodeDihalide(name);
}

export function conclusionNames(markdown) {
  const lines = markdown.split(/\r?\n/u);
  if (!lines[0].startsWith('结论：') || lines.slice(1).some((line) => /^结论[:：]/u.test(line.trim()))) return [];
  const names = lines[0].slice(3).split('、').map((name) => name.trim());
  return names.length <= 6 && names.every((name) => name && name.length <= 80) ? names : [];
}

export function encodeConclusion(markdown, resolveName = encodeName) {
  const names = conclusionNames(markdown);
  const molecules = names.map((name) => {
    const value = resolveName(name);
    return { name, smiles: value && structureIdentity(value) ? value : null };
  });
  // Never invent route intermediates from an end product. Preserve unresolved slots.
  return { markdown, molecules, route: null };
}
