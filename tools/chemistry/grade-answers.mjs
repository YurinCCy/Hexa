import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { Molecule } from 'openchemlib';
import { readJson, structureIdentity } from './benchmark.mjs';

export const errorTags = [
  'INPUT_ERROR', 'VISION_ERROR', 'REASONING_ERROR', 'KNOWLEDGE_ERROR',
  'CONDITION_ERROR', 'STEREOCHEMISTRY_ERROR', 'STRUCTURE_ERROR', 'SMILES_ERROR',
  'MECHANISM_ERROR', 'CONSTRAINT_ERROR', 'CONSISTENCY_ERROR', 'PARSE_ERROR',
  'TRUNCATION_ERROR', 'VALIDATION_ERROR', 'POSTPROCESS_ERROR',
];

const dimensions = [
  'transcription', 'product', 'reactionType', 'condition', 'intermediate', 'mechanism',
  'arrowStart', 'arrowEnd', 'regioselectivity', 'chemoselectivity', 'stereoselectivity',
  'configurations', 'connectivity', 'smiles', 'consistency', 'route', 'constraints',
  'jsonParsed', 'complete',
];

function compareLists(reference, candidate, identity, unordered = false) {
  if (!candidate) return null;
  const expected = reference.map(structureIdentity);
  if (expected.includes(null)) throw new Error('Invalid reference SMILES');
  const actual = candidate.map((value) => typeof value === 'string' ? structureIdentity(value) : null);
  if (expected.length !== actual.length || actual.includes(null)) return false;
  const left = expected.map((value) => value[identity]);
  const right = actual.map((value) => value[identity]);
  if (unordered) { left.sort(); right.sort(); }
  return left.every((value, index) => value === right[index]);
}

export function inspectMolecule(smiles) {
  const identity = structureIdentity(smiles);
  if (!identity) return null;
  const molecule = Molecule.fromIDCode(identity.full);
  const { formula } = molecule.getMolecularFormula();
  const composition = {};
  let charge = 0;
  for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
    const atomicNumber = molecule.getAtomicNo(atom);
    const mass = molecule.getAtomMass(atom);
    const key = `${atomicNumber}:${mass}`;
    composition[key] = (composition[key] ?? 0) + 1;
    const hydrogen = molecule.getImplicitHydrogens(atom);
    if (hydrogen) composition['1:0'] = (composition['1:0'] ?? 0) + hydrogen;
    charge += molecule.getAtomCharge(atom);
  }
  const { stereo, aromaticRings, stereoCenters } = JSON.parse(globalThis.hexaMoleculeFacts(smiles))[0];
  return { ...identity, formula, composition, charge, aromaticRings, stereo, stereoCenters };
}

function reactionSide(side) {
  if (!Array.isArray(side) || side.length === 0) return null;
  const composition = {};
  const mapping = new Map();
  const bonds = new Map();
  let charge = 0;
  let unmapped = 0;
  let duplicate = false;
  for (const { smiles, coefficient = 1 } of side) {
    if (!Number.isSafeInteger(coefficient) || coefficient < 1) return null;
    const facts = inspectMolecule(smiles);
    if (!facts) return null;
    charge += coefficient * facts.charge;
    for (const [element, count] of Object.entries(facts.composition)) {
      composition[element] = (composition[element] ?? 0) + coefficient * count;
    }
    const molecule = Molecule.fromSmiles(smiles);
    for (let atom = 0; atom < molecule.getAllAtoms(); atom++) {
      const number = molecule.getAtomMapNo(atom);
      if (number === 0) {
        if (molecule.getAtomicNo(atom) > 1) unmapped++;
        continue;
      }
      if (mapping.has(number) || coefficient !== 1) duplicate = true;
      mapping.set(number, `${molecule.getAtomicNo(atom)}:${molecule.getAtomMass(atom)}`);
    }
    for (let bond = 0; bond < molecule.getAllBonds(); bond++) {
      const left = molecule.getAtomMapNo(molecule.getBondAtom(0, bond));
      const right = molecule.getAtomMapNo(molecule.getBondAtom(1, bond));
      if (!left || !right) continue;
      const name = `${Math.min(left, right)}-${Math.max(left, right)}`;
      bonds.set(name, molecule.isAromaticBond(bond) ? 'aromatic' : molecule.getBondOrder(bond));
    }
  }
  return { composition, charge, mapping, bonds, duplicate, unmapped };
}

export function checkReactionEquation(equation) {
  if (equation?.complete !== true) return { status: 'insufficient', reason: 'partial_equation' };
  const start = reactionSide(equation.reactants);
  const end = reactionSide(equation.products);
  if (!start || !end) return { status: 'error', reason: 'invalid_species_or_coefficient' };
  const elements = new Set([...Object.keys(start.composition), ...Object.keys(end.composition)]);
  const atomsBalanced = [...elements].every((key) => start.composition[key] === end.composition[key]);
  const chargeBalanced = start.charge === end.charge;
  const mapped = start.mapping.size || end.mapping.size;
  const mismatchedMap = [...start.mapping].some(([id, element]) => end.mapping.has(id) && end.mapping.get(id) !== element);
  const mappingError = start.duplicate || end.duplicate || mismatchedMap;
  const completeMap = mapped && !start.unmapped && !end.unmapped;
  const mappingValid = mappingError ? false : completeMap
    ? start.mapping.size === end.mapping.size && [...start.mapping.keys()].every((id) => end.mapping.has(id))
    : null;
  const bondChanges = mappingValid === true
    ? [...new Set([...start.bonds.keys(), ...end.bonds.keys()])].flatMap((bond) => {
      const from = start.bonds.get(bond) ?? 0;
      const to = end.bonds.get(bond) ?? 0;
      return from === to ? [] : [{ bond, from, to }];
    }) : null;
  return {
    status: atomsBalanced && chargeBalanced && mappingValid !== false ? 'rules_pass' : 'error',
    atomsBalanced, chargeBalanced, mappingValid, bondChanges,
  };
}

const rate = (count, denominator) => denominator ? count / denominator : null;
const boolean = (value) => typeof value === 'boolean' ? value : null;

function scoreCase(fixture, result, review) {
  const criteria = Object.keys(fixture.criteria ?? {});
  if (criteria.some((name) => !dimensions.includes(name))) throw new Error(`Unknown criterion for ${fixture.id}`);
  const caseMetrics = Object.fromEntries(dimensions.map((name) => [name, null]));
  const errors = new Set(review?.errors ?? []);
  if ([...errors].some((tag) => !errorTags.includes(tag))) throw new Error(`Unknown error tag for ${fixture.id}`);
  const call = result?.calls?.at(-1);
  const diagnostics = (result?.calls ?? []).filter((entry) => !entry.stage || ['answer', 'answer_retry'].includes(entry.stage));
  const terminal = diagnostics.at(-1) ?? call;
  if (result) {
    for (const name of criteria) caseMetrics[name] = boolean(review?.checks?.[name]);
    if (terminal?.expectsJson ?? result.config?.expectsJson ?? result.group === 'split') {
      caseMetrics.jsonParsed = boolean(terminal?.jsonParsed);
    }
    caseMetrics.complete = ['length', 'aborted', 'insufficient_system_resource'].includes(terminal?.finish) &&
      (!result.response || result.response.batch_incomplete)
      ? false : boolean(review?.complete);
    if (result.failure || (terminal?.status && terminal.status !== 200) || terminal?.contentChars === 0) {
      caseMetrics.complete ??= false;
    }
    if (diagnostics.some((entry) => entry.finish === 'length')) errors.add('TRUNCATION_ERROR');
    if (diagnostics.some((entry) => entry.malformed > 0 || entry.malformedEnvelope)) errors.add('PARSE_ERROR');
    if (fixture.expectedSmiles && review?.encodedSmiles) {
      const alternatives = [fixture.expectedSmiles, ...(fixture.alternativeSmiles ?? [])];
      caseMetrics.connectivity = alternatives.some((gold) => compareLists(gold, review.encodedSmiles, 'graph', fixture.unorderedSmiles));
      caseMetrics.smiles = alternatives.some((gold) => compareLists(gold, review.encodedSmiles, 'full', fixture.unorderedSmiles));
    }
    if (review?.describedSmiles && review?.encodedSmiles) {
      caseMetrics.consistency = compareLists(review.describedSmiles, review.encodedSmiles, 'full');
    }
  }
  const required = [...criteria.map((name) => caseMetrics[name]), caseMetrics.complete];
  if (fixture.requiresEncoding || caseMetrics.smiles != null) required.push(caseMetrics.smiles);
  if (caseMetrics.consistency != null) required.push(caseMetrics.consistency);
  return {
    id: fixture.id, ran: result != null, metrics: caseMetrics, errors: [...errors],
    correct: !result ? null : required.includes(false) ? false
      : criteria.length && required.every((value) => value === true) ? true : null,
    gate: review?.gate ?? null,
    gateTruth: boolean(review?.gateTruth),
    equation: checkReactionEquation(review?.equation),
  };
}

function gradeGroup(fixtures, run, reviews, group, repetition) {
  const rows = fixtures.map((fixture) => {
    const result = run.results.find((item) => item.id === (fixture.requestId ?? fixture.id) &&
      item.group === group && item.repetition === repetition);
    const review = reviews.find((item) => item.id === fixture.id && item.group === group && item.repetition === repetition);
    return scoreCase(fixture, result, review);
  });
  const calls = run.results.filter((item) => item.group === group && item.repetition === repetition)
    .flatMap((item) => item.calls ?? []);
  const measured = (field, fallback) => {
    const values = calls.map((call) => call[field] ?? call[fallback]).filter(Number.isFinite);
    const sum = values.length ? values.reduce((total, value) => total + value, 0) : null;
    return { measured: values.length, sum, mean: sum == null ? null : sum / values.length };
  };
  const metrics = Object.fromEntries(dimensions.map((name) => {
    const assessed = rows.filter((row) => row.metrics[name] != null);
    const correct = assessed.filter((row) => row.metrics[name]).length;
    return [name, { correct, assessed: assessed.length, rate: rate(correct, assessed.length) }];
  }));
  const ran = rows.filter((row) => row.ran).length;
  const correct = rows.filter((row) => row.correct === true).length;
  const unreviewed = rows.filter((row) => row.ran && row.correct == null).length;
  const adjudicatedGates = rows.filter((row) => ['pass', 'hold'].includes(row.gate) && row.gateTruth != null);
  const good = adjudicatedGates.filter((row) => row.gateTruth);
  const bad = adjudicatedGates.filter((row) => !row.gateTruth);
  const falseAllows = bad.filter((row) => row.gate === 'pass').length;
  const falseRejects = good.filter((row) => row.gate === 'hold').length;
  return {
    group, repetition, total: fixtures.length, ran, notRun: rows.length - ran, correct, unreviewed,
    strictRate: unreviewed === 0 ? rate(correct, ran) : null,
    falseAllow: { errors: falseAllows, assessed: bad.length, rate: rate(falseAllows, bad.length) },
    falseReject: { errors: falseRejects, assessed: good.length, rate: rate(falseRejects, good.length) },
    requests: calls.length, promptTokens: measured('promptTokens', 'prompt_tokens'),
    reasoningTokens: measured('reasoningTokens', 'reasoning_tokens'),
    finalTokens: measured('finalTokens'), completionTokens: measured('completionTokens', 'completion_tokens'),
    totalTokens: measured('totalTokens', 'total_tokens'), milliseconds: measured('milliseconds'),
    estimatedUsd: measured('estimatedUsd'), metrics, rows,
  };
}

export function gradeAnswers(fixtures, run, reviews) {
  const groups = new Map();
  for (const group of run.groups ?? []) {
    for (let repetition = 1; repetition <= run.repeats; repetition++) {
      groups.set(`${group}:${repetition}`, [group, repetition]);
    }
  }
  for (const { group, repetition } of [...run.results, ...(run.profiles ?? [])]) {
    groups.set(`${group}:${repetition}`, [group, repetition]);
  }
  return [...groups.values()].map(([group, repetition]) => gradeGroup(fixtures, run, reviews, group, repetition));
}

export function summarizeHistorical(fixtures, live, human, followup) {
  const saved = [...human.cases, ...followup.cases];
  for (const fixture of fixtures) {
    const page = live.cases.find((item) => item.image === fixture.page);
    if (!page?.answers.some((answer) => answer.label === fixture.label) ||
        fixture.resent !== human.cases.some((item) => item.image === fixture.page && item.label === fixture.label)) {
      throw new Error(`Historical evidence does not match ${fixture.id}`);
    }
  }
  const text = saved.filter((item) => item.entry === 'human_text');
  const repair = saved.filter((item) => item.entry === 'repairWorksheet');
  const stages = repair.flatMap((item) => item.events);
  const metered = stages.flatMap((event) => {
    const match = /prompt_tokens=(\d+) completion_tokens=(\d+)/u.exec(event);
    return match ? [[Number(match[1]), Number(match[2])]] : [];
  });
  const correct = fixtures.filter((item) => item.outcome === 'correct').length;
  const resent = fixtures.filter((item) => item.resent);
  const input = text.reduce((tokens, item) => tokens + item.usage.prompt_tokens, 0) + metered.reduce((tokens, pair) => tokens + pair[0], 0);
  const output = text.reduce((tokens, item) => tokens + item.usage.completion_tokens, 0) + metered.reduce((tokens, pair) => tokens + pair[1], 0);
  return {
    source: 'historicalLiveEvidence', cases: fixtures.length, correct,
    wrongOrIncomplete: fixtures.filter((item) => item.outcome === 'wrong').length,
    missing: fixtures.filter((item) => item.outcome === 'missing').length,
    strictRate: rate(correct, fixtures.length), resent: resent.length,
    correctAmongResent: resent.filter((item) => item.outcome === 'correct').length,
    requests: text.length + stages.filter((event) => / http=\d+$/u.test(event)).length,
    modelTextRequests: text.length, modelTextJsonParsed: text.filter((item) => item.answer != null).length,
    modelTextTruncations: text.filter((item) => item.finish === 'length').length,
    modelTextStopParseFailures: text.filter((item) => item.finish === 'stop' && item.status === 'FormatException').length,
    promptTokens: input, completionTokens: output, totalTokens: input + output,
    elapsedMilliseconds: saved.reduce((total, item) => total + item.elapsedMs, 0),
    initialPageRequests: live.cases.flatMap((item) => item.events).filter((event) => / http=\d+$/u.test(event)).length,
    initialPageLengthFinishes: live.cases.flatMap((item) => item.events).filter((event) => / finish=length /u.test(event)).length,
  };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { values } = parseArgs({ options: {
    fixtures: { type: 'string' }, run: { type: 'string' }, review: { type: 'string' },
    'history-dir': { type: 'string' }, 'raw-a': { type: 'boolean' },
  } });
  if (values['history-dir']) {
    const fixtures = readJson(fileURLToPath(new URL('./fixtures/historical-22.json', import.meta.url)));
    const saved = ['live', 'human', 'human-followup']
      .map((phase) => readJson(resolve(values['history-dir'], `hexa-four-${phase}-20261205.json`)));
    console.log(JSON.stringify(summarizeHistorical(fixtures.cases, ...saved), null, 2));
  } else {
    if (!values.fixtures || !values.run) throw new Error('Pass --fixtures and --run, with optional --review');
    const run = readJson(values.run);
    if (values['raw-a']) {
      run.results = run.results.flatMap(({ id, group, repetition, calls }) => {
        if (group !== 'A') return [];
        const answers = calls.filter(({ stage }) => stage === 'answer' || stage === 'answer_retry');
        if (answers.length !== 1) return [];
        return [{ id, group: 'A-raw', repetition, calls: answers }];
      });
    }
    const result = gradeAnswers(readJson(values.fixtures).cases, run, values.review ? readJson(values.review) : []);
    console.log(JSON.stringify(result, null, 2));
  }
}
