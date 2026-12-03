import assert from 'node:assert/strict';
import test from 'node:test';
import { Molecule } from 'openchemlib';
import { chooseLayout, layoutPenalty } from './layout.js';

import '../../assets/chemistry/depict.js';

test('standalone alkylation retains the haloalkyl substrate scaffold', () => {
  const source = 'BrCC(=O)c1ccccc1';
  const lostCarbonyl = 'CCOC(=O)C(Cc1ccccc1)C(=O)C';
  const retainedCarbonyl = 'CCOC(=O)C(CC(=O)c1ccccc1)C(=O)C';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['alkylation', source, lostCarbonyl],
    ['alkylation', source, retainedCarbonyl],
    ['alkylation', 'CCBr', 'CCOC'],
    ['alkylation', 'Brc1ccccc1', 'OCc1ccccc1'],
  ])), [false, true, true, null]);
});

test('ester hydrolysis and decarboxylation retain the positions of other carbonyls', () => {
  const substrate = 'CCC(C(C)=O)(C(=O)OCC)CC(=O)c1ccccc1';
  const movedCarbonyl = 'CCC(C(C)=O)C(=O)Cc1ccccc1';
  const correct = 'CCC(C(C)=O)CC(=O)c1ccccc1';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['ester_decarboxylation', substrate, movedCarbonyl],
    ['ester_decarboxylation', substrate, correct],
    ['ester_decarboxylation', 'CC(=O)OCC', 'C'],
  ])), [false, true, true]);
});

test('matches hydrolysis explanations to the full molecular graphs', () => {
  const ketal = 'C1CCC2(CC1)OCCO2';
  const ester = 'CCOC(=O)[C@H](O)[C@@H](O)C(=O)OCC';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['spiro_ketal_hydrolysis', ketal, 'O=C1CCCCC1'],
    ['spiro_ketal_hydrolysis', ketal, 'O=C1CCCC1'],
    ['spiro_ketal_hydrolysis', 'CC1(C)OCCO1', 'CC(C)=O'],
    ['diethyl_ester_hydrolysis', ester, 'O=C(O)[C@H](O)[C@@H](O)C(=O)O'],
    ['diethyl_ester_hydrolysis', ester, 'O=C(O)[C@H](O)[C@H](O)C(=O)O'],
    ['diethyl_ester_hydrolysis', 'CC(=O)OCC', 'CC(=O)O'],
  ])), [true, false, false, true, false, false]);
});

function draw(smiles, annotate = false) {
  return JSON.parse(globalThis.hexaDrawMolecules([smiles], annotate))[0];
}

test('draws the named cyclopentanone intermediate and rejects the extra carbonyl branch', () => {
  const invalid = 'CC1(CCC2CCCC2(C)=O)OCCO1';
  const corrected = 'CC1(CCC2CCCC2=O)OCCO1';
  const reference = 'O=C1C(CCC2(C)OCCO2)CCC1';
  const routeDrawings = JSON.parse(globalThis.hexaDrawMolecules([invalid, corrected], false, true));
  assert.equal(routeDrawings[0], null);
  assert.match(routeDrawings[1].svg, /<svg/);
  const ids = JSON.parse(globalThis.hexaMoleculeIds([corrected, reference]));
  assert.ok(ids[0]);
  assert.equal(ids[0], ids[1]);
});

test('counts depicted aromatic rings without adding rings for substituents', () => {
  const facts = (smiles) => JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  assert.deepEqual(facts('c1ccccc1CC(Br)(C)C'), {
    aromaticRings: 1, bromine: 1, chlorine: 0,
    carbonCount: 10, singleRingSize: 6, acyclicHydrocarbon: false, complexRings: false,
    ketoneBranchDistance: null, stereoCenters: 0, stereo: [],
  });
  assert.deepEqual(facts('CC(Br)(c1ccccc1)Cc2ccccc2'), {
    aromaticRings: 2, bromine: 1, chlorine: 0,
    carbonCount: 15, singleRingSize: null, acyclicHydrocarbon: false, complexRings: false,
    ketoneBranchDistance: null, stereoCenters: 1, stereo: [],
  });
  assert.equal(facts('C1CCCCC1Cl').aromaticRings, 0);
  assert.equal(facts('C1CC'), null);
});

test('locates a ketone relative to the chain branch at the same carbon count', () => {
  const facts = (smiles) => JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  const expected = facts('CC(=O)C(CC)Cc1ccccc1');
  const wrong = facts('CCC(CC(=O)C)c1ccccc1');
  assert.equal(expected.carbonCount, wrong.carbonCount);
  assert.equal(expected.ketoneBranchDistance, 1);
  assert.equal(wrong.ketoneBranchDistance, 2);
  assert.equal(facts('CC(=O)CCC1CCCC1=O').ketoneBranchDistance, null);
});

test('keeps spiro and complex polycyclic targets distinct from a graph match', () => {
  const facts = (smiles) => JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  const original = 'O=C1OC2(CCCCC2)C(=O)OC3(CCCCC3)1';
  const mistaken = 'O=C1OC2(CCCCC2)OC(=O)C3(CCCCC3)1';
  const id = (smiles) => Molecule.fromSmiles(smiles).getIDCode();
  assert.notEqual(id(original), id(mistaken));
  assert.equal(facts(original).complexRings, true);
  assert.equal(facts(mistaken).complexRings, true);
  assert.equal(facts('C1CCC2(CC1)CCCC2').complexRings, true);
  assert.equal(facts('c1ccc2ccccc2c1').complexRings, false);
});

test('reports repeated absolute configurations and E/Z from the molecular graph', () => {
  const facts = (smiles) => JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  assert.deepEqual(facts('O=C(O)[C@H](O)[C@@H](O)C(=O)O').stereo, ['R', 'R']);
  assert.deepEqual(facts('O=C(O)[C@H](O)[C@H](O)C(=O)O').stereo, ['R', 'S']);
  assert.equal(facts('O=C(O)C(O)C(O)C(=O)O').stereoCenters, 2);
  assert.deepEqual(facts('O=C(O)C(O)C(O)C(=O)O').stereo, []);
  assert.deepEqual(facts('C/C=C/C').stereo, ['E']);
  assert.deepEqual(facts('C/C=C\\C').stereo, ['Z']);
  assert.deepEqual(facts('CC=CC').stereo, []);
});

test('measures carbon count and true single-ring size for endpoint review', () => {
  const facts = (smiles) => JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  for (const [smiles, size] of [
    ['O=C1CCCCO1', 6], ['O=C1OCCCCC1', 7], ['O=C1OCCCCCC1', 8],
  ]) {
    assert.equal(facts(smiles).singleRingSize, size);
  }
  assert.equal(facts('CC#CCC').carbonCount, 5);
  assert.equal(facts('CC#CCC').acyclicHydrocarbon, true);
  assert.equal(facts('C1CCCCC1').acyclicHydrocarbon, false);
  assert.equal(facts('CCOC(=O)[C@H](C)O').acyclicHydrocarbon, false);
  assert.equal(facts('c1ccc2ccccc2c1').singleRingSize, null);
  assert.equal(facts('C1CCC1.C').singleRingSize, null);
});

test('aligns a single stated absolute configuration across different SMILES traversal orders', () => {
  const align = (smiles, expected) => JSON.parse(globalThis.hexaAlignAbsoluteStereo(smiles, expected))[0];
  assert.equal(align('CCOC(=O)[C@@H](C)O', 'S'), 'CCOC(=O)[C@H](C)O');
  assert.equal(align('C[C@H](O)C(=O)OCC', 'S'), 'C[C@H](O)C(=O)OCC');
  assert.equal(align('C[C@H](O)C(=O)O', 'R'), 'C[C@@H](O)C(=O)O');
  assert.equal(align('CC(O)C(=O)O', 'S'), null);
  assert.equal(align('C[C@H](O)[C@@H](O)C', 'R'), null);
});

test('draws diazonium and other isolated ions with their charges', () => {
  for (const annotate of [false, true]) {
    const cation = draw('c1ccccc1[N+]#N', annotate);
    assert.match(cation.svg, />\+<\/text>/);
    assert.doesNotMatch(cation.svg, />Cl<\/text>/);
    assert.match(draw('[Cl-]', annotate).svg, />Cl<\/text>/);
  }
});

test('preserves explicit counterions and accepts typographic signs and spacing', () => {
  const standard = draw('C1=CC=C(C=C1)[N+]#N.[Cl-]');
  const formatted = draw('\x60C1=CC=C(C=C1)[N＋]#N . [Cl−]\x60');
  assert.deepEqual(formatted, standard);
  assert.match(standard.svg, />Cl<\/text>/);
});

test('keeps rejecting invalid syntax and invalid valence', () => {
  assert.equal(draw('C1CC'), null);
  assert.equal(draw('O(C)(C)C'), null);
  assert.equal(draw('[NH4+]C'), null);
  assert.ok(draw('[NH4+]'));
});

test('shows the reported organomagnesium structure only as a marked route schematic', () => {
  const reported = 'c1(CC([Mg+](Br))(C)C)ccccc1';
  const neutral = 'c1(CC([Mg]Br)(C)C)ccccc1';
  const drawRoute = (smiles) => JSON.parse(globalThis.hexaDrawMolecules([smiles], false, true))[0];
  assert.equal(draw(reported), null);
  assert.deepEqual(JSON.parse(globalThis.hexaMoleculeIds([reported])), [null]);
  assert.equal(drawRoute(reported)?.grignardSchematic, true);
  assert.equal(drawRoute(reported)?.svg, draw(neutral)?.svg);
  assert.equal(drawRoute(neutral)?.grignardSchematic, undefined);
  assert.equal(drawRoute('C[Mg+](C)Br'), null);
  assert.equal(drawRoute('C[Mg+](O)'), null);
  assert.equal(drawRoute('O(C)(C)C'), null);
});

test('explains unspecified configurations outside the SVG and preserves known stereo', () => {
  for (const annotate of [false, true]) {
    const unspecified = draw('CC(O)CC(=O)O', annotate);
    assert.equal(unspecified.stereochemistryUnspecified, true);
    assert.doesNotMatch(unspecified.svg, />\?<\/text>/);
    assert.doesNotMatch(unspecified.svg, /unknown chirality/);

    const ester = draw('CCOC(=O)C(CC)C(=O)CCC', annotate);
    assert.equal(ester.stereochemistryUnspecified, true);
    assert.doesNotMatch(ester.svg, /unknown chirality/);

    for (const [smiles, label] of [
      ['C[C@H](O)CC(=O)O', 'S'],
      ['C[C@@H](O)CC(=O)O', 'R'],
    ]) {
      const defined = draw(smiles, annotate);
      assert.equal(defined.stereochemistryUnspecified, undefined);
      assert.ok(defined.svg.includes('>' + label + '</text>'));
      assert.doesNotMatch(defined.svg, /this enantiomer/);
      assert.doesNotMatch(defined.svg, />abs<\/text>/);
      assert.notEqual(defined.svg, unspecified.svg);
    }
    assert.equal(draw('CC(O)C', annotate).stereochemistryUnspecified, undefined);
  }
});

test('removes the absolute-config label while retaining worksheet stereo depiction', () => {
  const smiles = 'CCOC(=O)[C@H](C)O';
  const svg = draw(smiles).svg;
  assert.doesNotMatch(svg, />abs<\/text>/);
  assert.match(svg, />S<\/text>/);
  assert.match(svg, /<polygon\b/);
});

test('separates a phenyl branch from a neighbouring carbonyl without changing molecular identity', () => {
  const smiles = 'CC(=O)C(CC)(Cc1ccccc1)C(=O)OCC';
  const original = Molecule.fromSmiles(smiles);
  const improved = chooseLayout(original);
  assert.ok(layoutPenalty(original) > 1);
  assert.ok(layoutPenalty(improved) < 0.01);
  assert.equal(improved.getIDCode(), original.getIDCode());
  assert.ok(draw(smiles, true).groups.find((group) => group.label === '酯基'));
});

test('distinguishes a crossed double bond from a coordinate collision', () => {
  assert.equal(draw('CC=CC').doubleBondStereoUnspecified, true);
  assert.equal(draw('C/C=C/C').doubleBondStereoUnspecified, undefined);
  assert.equal(draw('CC=C(C)C').doubleBondStereoUnspecified, undefined);
});

test('canonical comparison detects misplaced branches and distinguishes stereoisomers', () => {
  const [first, same, shifted, e, z, invalid] = JSON.parse(globalThis.hexaMoleculeIds([
    'CC(C)CO', 'OCC(C)C', 'CC(O)CC', 'C/C=C/C', 'C/C=C\\C', 'C1CC',
  ]));
  assert.ok(first);
  assert.equal(first, same);
  assert.notEqual(first, shifted);
  assert.notEqual(e, z);
  assert.equal(invalid, null);
});
