import assert from 'node:assert/strict';
import test from 'node:test';
import { structureIdentity } from './benchmark.mjs';
import { encodeConclusion, encodeName } from './r044-encoder.mjs';
import { checkDelivery, experiment, plan, rubric, stereoControls } from './r044-offline.mjs';

test('R04.4 freezes questions, config and common schema without a transport', () => {
  const requests = plan();
  assert.equal(requests.length, 12);
  for (const { id, standardizedQuestion, expectedSmiles } of rubric) {
    const rows = requests.filter((r) => r.id === id);
    assert.deepEqual(rows.map((r) => r.group), ['A', 'B', 'C']);
    const [a, b, c] = rows.map(({ request }) => {
      const { messages, ...config } = request;
      assert.deepEqual(config, {
        model: 'deepseek-flash', thinking: { type: 'disabled' }, max_tokens: 8192,
        response_format: { type: 'json_object' }, stream: false,
      });
      assert.deepEqual(messages[1], { role: 'user', content: standardizedQuestion });
      assert.equal(messages.length, 2);
      for (const smiles of expectedSmiles) assert.ok(!messages[0].content.includes(smiles));
      return messages[0].content.split('\n');
    });
    assert.ok(a.length > b.length);
    assert.equal(a.at(-1), b.at(-1));
    assert.deepEqual(b.slice(0, -1), c.slice(0, -1));
    assert.match(b.at(-1), /molecules/u);
    assert.doesNotMatch(c.at(-1), /molecules/u);
  }
  const { live, preflight } = experiment();
  assert.equal(preflight.remoteNotRun, 12);
  assert.equal(live.calls + live.uploads + live.retries + live.tokens + live.costUsd, 0);
});

test('R04.4 preserves a missing arrow origin and does not score an endpoint as a route', () => {
  const { replay: [b, c, d] } = experiment();
  assert.deepEqual([b, c, d].map((r) => [r.ran, r.notRun, r.textCorrect, r.rewrites]),
    [[4, 0, 3, 0], [4, 0, 3, 0], [4, 0, 3, 0]]);
  assert.deepEqual([c.full, c.consistent, c.connectivity, c.strict], [null, null, null, null]);
  assert.deepEqual([b.connectivity, b.full, b.consistent, b.strict], [4, 3, 3, 2]);
  assert.deepEqual([d.connectivity, d.full, d.consistent, d.strict], [4, 4, 4, 2]);
  assert.deepEqual(b.rows.map((row) => row.strict), [true, false, false, true]);
  assert.deepEqual(d.rows.map((row) => row.strict), [true, true, false, false]);
  assert.equal(d.rows[3].status, 'missing_route');
  assert.equal(d.rows[3].complete, false);
  assert.equal(d.rows[2].textCorrect, false);
});

test('R04.4 stereo controls keep both equivalent depictions and hold all five faults', () => {
  const controls = stereoControls();
  assert.deepEqual(controls.filter((r) => r.valid).map((r) => r.id), ['meso', 'renumbered']);
  assert.equal(controls.filter((r) => !r.valid).length, 5);
  for (const row of controls) assert.equal(row.accepted, row.valid, row.id);
});

test('R04.4 reports out-of-set coverage separately, including unsupported names', () => {
  const { coverage } = experiment();
  assert.equal(coverage.ran, 12);
  assert.equal(coverage.notRun, 0);
  assert.equal(coverage.wrongResolved, 0);
  assert.equal(coverage.full + coverage.unresolved, coverage.ran);
  assert.ok(coverage.rows.find((row) => row.id === 'ester-nmr').full);
  assert.ok(coverage.rows.every((row) => !rubric.some(({ id }) => row.id === id)));
});

test('R04.4 checks each locant, including asymmetric chains with opposite configurations', () => {
  const identity = (name) => structureIdentity(encodeName(name));
  const left = identity('(2R,3S)-2,3-二氯戊烷');
  const right = identity('(2S,3R)-2,3-二氯戊烷');
  assert.equal(left.graph, right.graph);
  assert.notEqual(left.full, right.full);
  assert.equal(left.full, structureIdentity('C[C@@H](Cl)[C@@H](Cl)CC').full);
  assert.equal(identity('(2R,3R)-2,3-二溴丁烷').full, structureIdentity('C[C@@H](Br)[C@H](Br)C').full);
  assert.equal(identity('5-苯基戊酸乙酯').full, structureIdentity('CCOC(=O)CCCCc1ccccc1').full);
  assert.equal(identity('4-庚醇').full, structureIdentity('CCCC(O)CCC').full);
});

test('R04.4 refuses uncertain, unnumbered, unsupported and changed conclusions', () => {
  for (const name of ['2,3-二溴丁烷', '(2R,3S)-2,4-二溴丁烷', '(2R,4S)-2,4-二溴丁烷',
    '可能为3-戊醇', '2-戊醇', '3-苯基丁酸乙酯', '3-戊醇或1-戊醇', '1-戊醇-13C']) {
    assert.equal(encodeName(name), null, name);
  }
  for (const text of ['结论：甲酸乙酯、未知', '甲酸乙酯', '结论：1-戊醇\n结论：3-戊醇']) {
    const answer = encodeConclusion(text);
    assert.equal(answer.markdown, text);
    assert.equal(checkDelivery(text, answer, false), 'unresolved');
  }
  const text = '结论：3-戊醇';
  assert.equal(checkDelivery(text, encodeConclusion('结论：1-戊醇'), false), 'rewritten');
  const answer = encodeConclusion(text);
  answer.molecules[0].smiles = 'C1CC';
  assert.equal(checkDelivery(text, answer, false), 'conflict');
  answer.molecules[0].smiles = 'CCC(O)CC';
  answer.route = { start: { smiles: 'CC' }, steps: [{ reaction: '模拟', product: { smiles: 'OCC' } }] };
  assert.equal(checkDelivery(text, answer, true), 'route_conflict');
});
