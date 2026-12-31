import assert from 'node:assert/strict';
import test from 'node:test';
import { planComparison, readModelReply } from './compare-models.mjs';
import { checkReactionEquation, gradeAnswers, inspectMolecule } from './grade-answers.mjs';
import { readJson } from './benchmark.mjs';
import { fileURLToPath } from 'node:url';

const basic = {
  model: 'deepseek-flash', thinking: { type: 'disabled' }, max_tokens: 5_000,
  stream: true, response_format: { type: 'json_object' },
  messages: [{ role: 'system', content: 'Return JSON.' }, { role: 'user', content: 'Original constraints.' }],
};

test('direct B preserves the captured body, and ablations preserve the requested controls', () => {
  const item = { id: 'fixture', baselineRequest: basic, standardizedQuestion: 'Verified text.' };
  const groups = ['B', 'thinking', 'effort', 'budget', 'C', 'transport', 'format', 'D', 'E', 'F', 'G', 'split'];
  const plan = planComparison([item], groups);
  const by = Object.fromEntries(plan.tasks.map(({ group, request }) => [group, request]));
  assert.deepEqual(by.B, basic);
  assert.deepEqual(by.thinking, { ...basic, thinking: { type: 'enabled' }, reasoning_effort: 'high' });
  assert.deepEqual(by.effort, { ...by.thinking, reasoning_effort: 'max' });
  assert.deepEqual(by.budget, { ...basic, max_tokens: 32_768 });
  assert.deepEqual(by.C, { ...by.effort, max_tokens: 32_768 });
  assert.deepEqual(by.transport, { ...by.C, stream: false, stream_options: undefined });
  assert.deepEqual(by.format, { ...by.C, response_format: { type: 'text' } });
  assert.deepEqual(by.D.messages.slice(1), basic.messages.slice(1));
  assert.equal(by.E.messages[1].content, item.standardizedQuestion);
  assert.deepEqual(by.F, { ...by.E, model: 'deepseek-v4-pro' });
  assert.deepEqual(plan.unavailable, [{ id: 'fixture', group: 'G' }]);
  assert.equal(plan.requests, groups.length);
  assert.ok(plan.estimatedUsd > 0);
});

test('Flash off and high can omit max_tokens with distinct defaults reserved for cost', () => {
  const { max_tokens: _, ...baselineRequest } = basic;
  const item = { id: 'provider-defaults', baselineRequest, inputTokenEstimate: 100 };
  const { tasks, estimatedUsd } = planComparison([item], ['B', 'thinking']);
  assert.deepEqual(tasks.map((task) => task.outputTokensForEstimate), [8_192, 65_536]);
  assert.ok(tasks.every((task) => !Object.hasOwn(task.request, 'max_tokens')));
  assert.ok(Math.abs(estimatedUsd - 0.0885336) < 1e-10);

  assert.throws(() => planComparison([item], ['effort']), /unsupported request profile/);
  assert.throws(() => planComparison([{
    ...item, baselineRequest: { ...baselineRequest, max_tokens: null },
  }], ['B']), /unsupported request profile/);
});

test('provider reply diagnostics distinguish SSE corruption, usage, length and final text', () => {
  const response = readModelReply([
    'data: {bad-json}',
    'data: {"choices":[{"delta":{"reasoning_content":"hidden","content":"visible"},"finish_reason":null}]}',
    'data: {"choices":[{"finish_reason":"length"}],"usage":{"prompt_tokens":5,"completion_tokens":10,"total_tokens":15,"completion_tokens_details":{"reasoning_tokens":7}}}',
    'data: [DONE]',
  ].join('\n\n'), true);
  assert.equal(response.content, 'visible');
  assert.equal(response.hasReasoning, true);
  assert.equal(response.finish, 'length');
  assert.equal(response.finalTokens, 3);
  assert.equal(response.totalTokens, 15);
  assert.equal(response.malformed, 1);
  assert.equal(response.done, true);
  assert.ok(!JSON.stringify(response).includes('hidden'));
  assert.equal(readModelReply('{"choices":[{"message":{"content":" "},"finish_reason":"stop"}]}', false).jsonParsed, false);
  assert.equal(readModelReply('{"choices":[{"message":{"content":"{}"}}]}', false).reasoningTokens, null);
});

test('review uses graph identity and preserves unsampled and unreviewed rows', () => {
  const fixtures = [
    { id: 'one', expectedSmiles: ['CCO'], criteria: { product: 'ethanol' } },
    { id: 'two', expectedSmiles: ['C/C=C/C'], criteria: { configurations: 'E' } },
    { id: 'three', criteria: { route: 'chemically feasible' } },
    { id: 'four', criteria: { route: 'chemically feasible' } },
  ];
  const run = { results: ['one', 'two', 'three'].map((id) => ({ id, group: 'A', repetition: 1, calls: [{ finish: 'stop' }] })) };
  const reviews = [
    { id: 'one', group: 'A', repetition: 1, complete: true, checks: { product: true },
      encodedSmiles: ['OCC'], describedSmiles: ['CCO'], gate: 'hold', gateTruth: true },
    { id: 'two', group: 'A', repetition: 1, complete: true, checks: { configurations: false },
      encodedSmiles: ['C/C=C\\C'], gate: 'pass', gateTruth: false, errors: ['STEREOCHEMISTRY_ERROR'] },
  ];
  const [score] = gradeAnswers(fixtures, run, reviews);
  assert.equal(score.correct, 1);
  assert.equal(score.notRun, 1);
  assert.equal(score.unreviewed, 1);
  assert.equal(score.strictRate, null);
  assert.equal(score.rows[1].metrics.connectivity, true);
  assert.equal(score.rows[1].metrics.smiles, false);
  assert.deepEqual(score.falseAllow, { errors: 1, assessed: 1, rate: 1 });
  assert.deepEqual(score.falseReject, { errors: 1, assessed: 1, rate: 1 });
});

test('explicitly balanced reactions are checked without judging partial organic schemes', () => {
  const reactants = [{ smiles: '[CH3:1][Br:2]' }, { smiles: '[OH-:3]' }];
  const products = [{ smiles: '[CH3:1][OH:3]' }, { smiles: '[Br-:2]' }];
  const checked = checkReactionEquation({ complete: true, reactants, products });
  assert.equal(checked.status, 'rules_pass');
  assert.equal(checked.chargeBalanced, true);
  assert.equal(checked.mappingValid, true);
  assert.deepEqual(checked.bondChanges, [{ bond: '1-2', from: 1, to: 0 }, { bond: '1-3', from: 0, to: 1 }]);
  assert.equal(checkReactionEquation({ complete: true, reactants, products: products.slice(0, 1) }).status, 'error');
  assert.equal(checkReactionEquation({ reactants, products: products.slice(0, 1) }).status, 'insufficient');
  assert.equal(checkReactionEquation({ complete: true, reactants, products: [{ smiles: '[CH3:2][OH:3]' }, { smiles: '[Br-:1]' }] }).mappingValid, false);
});

test('independent reference structures carry the intended connectivity and CIP labels', () => {
  const path = fileURLToPath(new URL('./fixtures/independent-answers.json', import.meta.url));
  const { cases } = readJson(path);
  const by = Object.fromEntries(cases.map(({ id, expectedSmiles }) => [id, (expectedSmiles ?? []).map(inspectMolecule)]));
  for (const facts of Object.values(by).flat()) assert.ok(facts?.formula);
  assert.deepEqual(by['sn2-inversion'][0].stereo, ['R']);
  assert.deepEqual(by['alkyne-cis-hexene'][0].stereo, ['Z']);
  assert.deepEqual(by['alkene-anti-addition'][0].stereo.toSorted(), ['R', 'S']);
  assert.equal(by['ester-saponification'][0].charge, -1);
  assert.notEqual(inspectMolecule('O=C1OCCC1').full, inspectMolecule('O=C1OC(=O)CC1').full);
});
