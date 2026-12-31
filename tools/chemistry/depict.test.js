import assert from 'node:assert/strict';
import test from 'node:test';
import { Molecule } from 'openchemlib';
import { chooseLayout, layoutPenalty } from './layout.js';
import { assessWorksheet } from './worksheet-benchmark.mjs';
import { assessRouteRun } from './grade-routes.mjs';
import { restoreSketchDraft, sketchDraft, sketchSmiles } from './sketch_molecule.js';

import '../../assets/chemistry/depict.js';

test('checks both reactants of ester alpha-formylation against the printed product', () => {
  const product = 'CCOC(=O)C(CCc1ccccc1)C=O';
  const checks = JSON.parse(globalThis.hexaRouteStepChecks([
    ['blank_ethyl_formate_formylation', 'O=COCC.CCOC(=O)CCCc1ccccc1', product],
    ['blank_ethyl_formate_formylation', 'c1ccccc1CCCC(=O)OCC.CCOC=O', product],
    ['blank_ethyl_formate_formylation', 'O=COCC.CCOC(=O)CCc1ccccc1', product],
    ['blank_ethyl_formate_formylation', 'CC(=O)OCC.CCOC(=O)CCCc1ccccc1', product],
    ['blank_ethyl_formate_formylation', 'O=COCC.CCOC(=O)CCCc1ccccc1', 'CCOC(=O)CCCc1ccccc1'],
    ['blank_ethyl_formate_formylation', 'O=COCC.CCOC(=O)CCCc1ccccc1', 'CCOC(=O)[C@H](CCc1ccccc1)C=O'],
    ['blank_ethyl_formate_formylation', 'O=COCC.CCOC(=O)CCCc1ccccc1', 'CCOC(=O)C(CCc1ccccc1)[13CH]=O'],
  ]));
  assert.deepEqual(checks, [true, true, false, false, null, null, null]);
});

test('distinguishes aryl-amine chain length and rejects direct anhydride formation from a monoacid', () => {
  const checks = JSON.parse(globalThis.hexaRouteStepChecks([
    ['aryl_nitrogen_bonds:3', 'CNCCc1ccccc1', 'CNCCc1ccccc1'],
    ['aryl_nitrogen_bonds:3', 'CNCCCc1ccccc1', 'CNCCCc1ccccc1'],
    ['cyclic_anhydride', 'O=C(O)CCCBr', 'O=C1CCC(=O)O1'],
    ['cyclic_anhydride', 'O=C(O)CCC(=O)O', 'O=C1CCC(=O)O1'],
    ['two_ring_closures', 'CCOC(=O)C1CC=CCC1C(C)=O', 'O=C1CC(=O)C2CC=CCC12'],
  ]));
  assert.deepEqual(checks, [true, false, false, true, false]);
});

test('checks claimed and unexplained ring changes in consecutive reaction graphs', () => {
  const acyclic = 'CCOC(=O)C(C)(CCCC(=O)OCC)C(=O)OCC';
  const cyclohexanone = 'CC1CCCCC1=O';
  const verdicts = JSON.parse(globalThis.hexaRouteStepChecks([
    ['ring_closure', 'CCOC(=O)CC(=O)OCC.ClCCCCl.CI', acyclic],
    ['hydrolysis_without_ring_formation', acyclic, cyclohexanone],
    ['ring_closure', 'CCOC(=O)CC(=O)OCC.ClCCCCl', 'CCOC(=O)C1(CCC1)C(=O)OCC'],
    ['ring_opening', 'c1ccccc1[Mg]Br.C1CO1', 'OCCc1ccccc1'],
    ['ring_opening', 'C1CO1', 'CC1CO1'],
    ['hydrolysis_without_ring_formation', 'CCOC(=O)C1CCCCC1=O', 'O=C1CCCCC1'],
  ]));
  assert.deepEqual(verdicts, [false, false, true, true, false, true]);
});

test('checks common direct oxidations and reductions and a lactone/anhydride conflict', () => {
  const allylicAlcohol = 'OC1(C2C=CCCC2)C=CCC1';
  const ketonitrile = 'N#CC1CCCCC1=O';
  const verdicts = JSON.parse(globalThis.hexaRouteStepChecks([
    ['pcc_alcohol_oxidation', allylicAlcohol, 'O=C1C=CCC1C2C=CCCC2'],
    ['pcc_alcohol_oxidation', allylicAlcohol, 'O=C1C=C(C2C=CCCC2)CC1'],
    ['pcc_alcohol_oxidation', 'CC(C)(C)O', 'CC(C)=O'],
    ['pcc_alcohol_oxidation', 'OCCc1ccccc1', 'O=CCc1ccccc1'],
    ['nitrile_hydride_reduction', ketonitrile, 'OC1CCCCC1CO'],
    ['nitrile_hydride_reduction', ketonitrile, 'OC1CCCCC1CN'],
    ['nitrile_hydride_reduction', 'N#CCC', 'CCCN'],
    ['nitrile_hydride_reduction', 'CC(=O)C#N', 'CC(O)CN'],
    ['lactonization_anhydride_conflict', 'O=C(O)C(CCO)C(=O)O', 'O=C1CCC(=O)O1'],
    ['lactonization_anhydride_conflict', 'O=C(O)CCCO', 'O=C1CCCO1'],
  ]));
  assert.deepEqual(verdicts, [false, true, false, true, false, true, true, true, false, null]);
});

test('checks the independently transcribed feeds for worksheet 18 and 22', () => {
  const lactone = 'O=C1CCCO1.c1ccccc1[Mg]Br';
  const benzylation = 'CC(=O)CC(=O)OCC.BrCc1ccccc1';
  const ester = 'CCOC(=O)C(Cc1ccccc1)C(C)=O';
  const verdicts = JSON.parse(globalThis.hexaRouteStepChecks([
    ['blank_lactone_phenylgrignard', lactone, 'c1ccccc1C(O)(CCCO)c1ccccc1'],
    ['blank_lactone_phenylgrignard', lactone, 'OCCC(O)(c1ccccc1)c1ccccc1'],
    ['blank_lactone_phenylgrignard', 'O=C1CCCCO1.c1ccccc1[Mg]Br', 'OCCCC(O)(c1ccccc1)c1ccccc1'],
    ['blank_acetoacetate_benzylation', benzylation, ester],
    ['blank_acetoacetate_benzylation', benzylation, 'CCOC(=O)CC(=O)CCc1ccccc1'],
    ['blank_acetoacetate_hydrolysis', ester, 'CC(=O)CCc1ccccc1'],
    ['blank_acetoacetate_hydrolysis', ester, 'O=CCCc1ccccc1'],
  ]));
  assert.deepEqual(verdicts, [true, false, null, true, false, true, false]);
});

test('sketch export preserves connected graphs, unresolved stereo and specified E/Z and tetrahedral stereo', () => {
  const cases = [
    'c1ccccc1', 'C[C@H](O)CC', 'C[C@@H](O)CC', 'CC(O)CC',
    'F/C=C/F', 'F/C=C\\F', 'FC=CF', 'C[NH3+]', '[13CH3]CO', 'CC(=O)[O-].[Na+]',
  ];
  for (const original of cases) {
    const reference = Molecule.fromSmiles(original);
    reference.inventCoordinates();
    const draft = restoreSketchDraft(sketchDraft(reference));
    const { smiles } = sketchSmiles(draft);
    assert.ok(smiles, original);
    assert.equal(Molecule.fromSmiles(smiles).getIDCode(), reference.getIDCode(), original);
  }
});

test('sketch export refuses empty drafts, query atoms and atomic labels that SMILES cannot preserve', () => {
  assert.deepEqual(sketchSmiles(new Molecule(1, 1)), { issue: 'empty' });
  assert.deepEqual(sketchSmiles(Molecule.fromSmiles('*')), { issue: 'unsupported' });
  const query = Molecule.fromSmiles('CC');
  query.setFragment(true);
  assert.deepEqual(sketchSmiles(query), { issue: 'unsupported' });
  const named = Molecule.fromSmiles('CO');
  named.setAtomCustomLabel(0, 'R');
  assert.deepEqual(sketchSmiles(named), { issue: 'unsupported' });
  assert.deepEqual(sketchSmiles(restoreSketchDraft(sketchDraft(named))), { issue: 'unsupported' });
  const mapped = Molecule.fromSmiles('CCO');
  mapped.setAtomMapNo(0, 1);
  assert.deepEqual(sketchSmiles(restoreSketchDraft(sketchDraft(mapped))), { issue: 'unsupported' });
});

test('worksheet scoring requires two valid endpoints and retains missing cases', () => {
  const image = 'fixture';
  const cases = Array.from({ length: 10 }, (_, index) => ({
    image, expected: index % 2 === 0 ? 'CC' : 'CCO',
  }));
  const displayed = [[], ['CC'], ['CC', 'OCC'], null];
  const score = assessWorksheet({ image, displayed }, { cases });
  assert.equal(score.questions, 5);
  assert.equal(score.graph, 1);
  assert.equal(score.full, 1);
  assert.deepEqual(score.wrongShown, [1, 2]);
  assert.deepEqual(score.pending, [4]);
  assert.deepEqual(score.notRun, [5]);
});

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

test('partial reduction checks the scaffold and E/Z for simple alkynes', () => {
  const cis = 'monoalkyne_cis_reduction';
  const trans = 'monoalkyne_trans_reduction';
  const alkyne = 'CC#CCC';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    [cis, alkyne, 'CC/C=C\\C'],
    [trans, alkyne, 'CC/C=C/C'],
    [cis, alkyne, 'CC/C=C/C'],
    [trans, alkyne, 'CCC=CC'],
    [cis, alkyne, 'C=CCCC'],
    [cis, 'C#CCC', 'C=CCC'],
    [cis, 'OCC#CC', 'OC/C=C/C'],
  ])), [true, true, false, false, false, true, null]);
});

test('route grading separates missing answers, wrong shown stereo, and manual review', () => {
  const start = 'CC#CCC';
  const z = 'CC/C=C\\C';
  const e = 'CC/C=C/C';
  const routes = [{ start, target: z }, { start, target: e }];
  const rubric = ['missing', 'partial', 'wrong', 'pending', 'failed'].map((id) =>
    ({ id, routes, review: ['Check conditions'] }));
  const route = (smiles) => ({ route: { start: { smiles: start }, steps: [{ product: { smiles } }] } });
  const result = assessRouteRun(rubric, {
    mode: 'standard',
    source: 'offlineReplay',
    cases: {
      partial: { response: route(z) },
      wrong: { response: { answers: [route(z), route('CCC=CC')] }, review: ['fail'], promptTokens: 120 },
      pending: { response: { route_review_pending: true } },
      failed: { response: null },
    },
  });
  assert.deepEqual(result.cases.map((item) => item.status),
    ['notRun', 'incomplete', 'answered', 'pending', 'failed']);
  assert.equal(result.cases[1].wrongShown, 0);
  assert.equal(result.cases[2].wrongShown, 1);
  assert.equal(result.cases[2].graphEndpointsMatched, true);
  assert.equal(result.cases[2].endpointsMatched, false);
  assert.equal(result.cases[2].manualReview[0].result, 'fail');
  assert.equal(result.cases[2].promptTokens, 120);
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

test('the confirmed target distinguishes constitutional and stereo differences', () => {
  const target = 'CCCC(C)C(C)O';
  const compare = 'same_graph_without_stereo';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    [compare, target, 'CC(O)C(C)CCC'],
    [compare, target, 'CCC[C@H](C)[C@H](C)O'],
    [compare, target, 'CCCCC(C)CO'],
    [compare, target, 'CCCC(C)C(C)[O-]'],
    [compare, target, 'CCCC(C)C([13CH3])O'],
    [compare, target, 'C1CC'],
  ])), [true, true, false, false, false, null]);
  const ids = JSON.parse(globalThis.hexaMoleculeIds([
    target, 'CC(O)C(C)CCC', 'CCC[C@H](C)[C@H](C)O',
  ]));
  assert.equal(ids[0], ids[1]);
  assert.notEqual(ids[0], ids[2]);
});

test('acetoacetic ester hydrolysis and beta-keto acid decarboxylation preserve the ketone', () => {
  const ester = 'CCOC(=O)C(CCC)C(C)=O';
  const acid = 'OC(=O)C(CCC)C(C)=O';
  const ketone = 'CC(=O)CCCC';
  const aldehyde = 'CCCC(C)C=O';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['ester_decarboxylation', ester, ketone],
    ['ester_decarboxylation', ester, aldehyde],
    ['beta_keto_acid_decarboxylation', acid, ketone],
    ['beta_keto_acid_decarboxylation', acid, aldehyde],
    ['beta_keto_acid_decarboxylation', 'CC(=O)O', 'C'],
  ])), [true, false, true, false, null]);
});

test('carbonyl reduction and methyl addition do not silently move carbon or hydroxyl groups', () => {
  const alcohol = 'CCCC(C)C(C)O';
  const ketone = 'CC(=O)C(C)CCC';
  const reduce = 'simple_carbonyl_reduction';
  const add = 'simple_methyl_grignard';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    [reduce, ketone, alcohol],
    [reduce, ketone, 'CCCCC(C)CO'],
    [reduce, 'CC(=O)C(C)CC', alcohol],
    [reduce, 'CC(=O)OCC', 'CCO'],
    [add, 'O=CC(C)CCC', alcohol],
    [add, ketone, alcohol],
    [add, ketone, 'CCCC(C)C(C)(C)O'],
  ])), [true, false, false, null, true, false, true]);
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

test('separates route syntax, valence and missing structures and checks the enamine graph', () => {
  const reported = 'C1CCC2=C(C1)N3CCCC3';
  const overvalent = 'CC1(CCC2CCCC2(C)=O)OCCO1';
  const cyclopentanone = 'O=C1CCCC1';
  const wrongRing = 'C1CCC=C(C1)N3CCCC3';
  const enamine = 'C1CCC=C1N2CCCC2';
  const inputs = [cyclopentanone, reported, overvalent, null, enamine, '[Na+]'];
  assert.deepEqual(JSON.parse(globalThis.hexaRouteMoleculeIssues(inputs)), [
    null, 'syntax', 'valence', 'missing', null, null,
  ]);
  const drawings = JSON.parse(globalThis.hexaDrawMolecules(inputs, false, true, true));
  assert.deepEqual(drawings.map((drawing) => drawing.issue ?? Boolean(drawing.svg)), [
    true, 'syntax', 'valence', 'missing', true, true,
  ]);
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['cyclopentanone_enamine', cyclopentanone, 'N1(C2=CCCC2)CCCC1'],
    ['cyclopentanone_enamine', cyclopentanone, wrongRing],
    ['cyclopentanone_enamine', cyclopentanone, reported],
  ])), [true, false, null]);
});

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

// Each row uses a reference, an equivalent encoding, and a distinct valid structure.
// The last column indicates whether removing stereo makes the distinct structure match.
for (const [name, reference, equivalent, distinct, matchesWithoutStereo] of [
  ['aromatic and Kekulé anisole', 'COc1ccccc1', 'C1=CC=C(C=C1)OC', 'OCc1ccccc1', false],
  ['glycine with both formal charges', '[NH3+]CC(=O)[O-]', '[O-]C(=O)C[NH3+]', 'NCC(=O)O', false],
  ['acetic acid labeled at the carbonyl carbon', 'C[13C](=O)O', 'O=[13C](O)C', '[13CH3]C(=O)O', false],
  ['L-alanine with reordered neighbors', 'N[C@@H](C)C(=O)O', 'N[C@H](C(=O)O)C', 'N[C@H](C)C(=O)O', true],
  ['E-3-hexene with reversed direction marks', 'CC/C=C/CC', 'CC\\C=C\\CC', 'CC/C=C\\CC', true],
]) {
  test(`R02 accepts equivalent SMILES for ${name}`, () => {
    const [referenceId, equivalentId, distinctId] = JSON.parse(
      globalThis.hexaMoleculeIds([reference, equivalent, distinct]),
    );
    assert.ok(referenceId && equivalentId && distinctId);
    assert.equal(equivalentId, referenceId);
    assert.notEqual(distinctId, referenceId);
    assert.ok(draw(equivalent)?.svg);

    assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
      ['same_graph_without_stereo', reference, equivalent],
      ['same_graph_without_stereo', reference, distinct],
    ])), [true, matchesWithoutStereo]);
  });
}

test('checks hydride oxygen balance, dialdehyde aldol, nucleophile alkylation, diester decarboxylation, and ring locants', () => {
  const diester = 'CCOC(=O)C1(C)CC(=O)CC(CC(=O)OCC)C1';
  const threeSub = 'CC1(CC(=O)O)CC(=O)CCC1';
  const fourSub = 'CC1(CC(=O)O)CCC(=O)CC1';
  const lactam5 = 'NCC1CCC(=O)NC1';
  assert.deepEqual(JSON.parse(globalThis.hexaRouteStepChecks([
    ['hydride_oxygen_balance', 'CCOC(=O)C=C1CCCCC1', 'OCC1CCCCC1O'],
    ['simple_carbonyl_reduction', 'CCOC(=O)C=C1CCCCC1', 'OCC1CCCCC1O'],
    ['hydride_oxygen_balance', 'CCOC(=O)C=C1CCCCC1', 'OCC=C1CCCCC1'],
    ['hydride_oxygen_balance', 'O=C1CCCO1', 'OCCCCO'],
    ['hydride_oxygen_balance', 'CCOC(=O)CC(=O)C', 'CCOC(=O)CC(O)C'],
    ['intramolecular_aldol', 'O=CCCCCC=O', 'O=C1CCCC1CO'],
    ['intramolecular_aldol', 'O=CCCCCC=O', 'O=C1CCCC1'],
    ['intramolecular_aldol', 'O=CCCCCC=O', 'O=CC1CCCC1O'],
    ['intramolecular_aldol', 'O=CCCCCC=O', 'O=CC1=CCCC1'],
    ['alkylation', 'O=C1CCCC1CO', 'O=C1CCCC1Cc1ccccc1'],
    ['alkylation', 'O=C1CCCC1', 'O=C1CCCC1Cc1ccccc1'],
    ['alkylation', 'O=C1CCCC1', 'COC1=CCCC1'],
    ['ester_decarboxylation', diester, fourSub],
    ['ester_decarboxylation', diester, 'CC1CC(=O)CC(CC(=O)O)C1'],
    ['ring_ketone_substituent_bonds:2', threeSub, threeSub],
    ['ring_ketone_substituent_bonds:2', fourSub, fourSub],
    ['ring_lactam_locant:5', lactam5, lactam5],
    ['ring_lactam_locant:4', lactam5, lactam5],
    ['ring_lactam_locant:6', lactam5, lactam5],
  ])), [
    false, false, true, true, true,
    false, false, true, true,
    false, true, true,
    false, true,
    true, false,
    true, false, false,
  ]);
});
