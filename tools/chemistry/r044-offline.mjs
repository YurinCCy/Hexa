// Fixed-input offline experiment. This entry point has no client, key or live mode.
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { readJson, structureIdentity } from './benchmark.mjs';
import { gradeAnswers } from './grade-answers.mjs';
import { encodeConclusion } from './r044-encoder.mjs';

const fixture = (name) => readJson(new URL('./fixtures/' + name + '.json', import.meta.url));
const { reverseRubric, samples, coverageNames } = fixture('r044-replay');
const independent = fixture('independent-answers').cases;
export const rubric = samples.map(({ id }) => {
  const row = [reverseRubric, ...independent].find((item) => item.id === id);
  assert.ok(row?.expectedSmiles);
  return { ...row, requiresEncoding: true };
});

const controls = {
  model: 'deepseek-flash', thinking: { type: 'disabled' }, max_tokens: 8192,
  stream: false, response_format: { type: 'json_object' },
};
const rules = {
  completion: '填空题按印刷顺序列出各空，印刷结构不占空位，不延长反应。',
  stereo: '立体化学题核对各中心的绝对构型、对称性和不同产物的数量。',
  mechanism: '机理题说明电子转移的起点、终点和电荷变化。',
  synthesis: '合成题逐步说明原料、碳来源、反应条件及必要的后处理。',
};
const common = '用中文作答，保留题面限制。首行写“结论：”和所问分子的明确名称，多项用顿号分隔。随后解释依据，未知不猜。';
const structured = '只输出 JSON 对象，含 markdown、molecules、route。molecules 按结论顺序只列所问分子，每项含 name 和异构 SMILES 字段 smiles，未知用 null。';
const route = 'route 含 start 和 steps，每步含 reaction、reagents、conditions、workup 和 product，start、product 均含 name、smiles。';

// Shared text-question protocol, not the app's multi-stage worksheet prompts.
// A/B request the same answer fields; C only removes structural encoding.
export function plan() {
  return samples.flatMap(({ rule }, i) => {
    const { id, standardizedQuestion } = rubric[i];
    assert.ok(Object.hasOwn(rules, rule));
    return ['A', 'B', 'C'].map((group) => {
      const instructions = group === 'A' ? Object.values(rules) : [rules[rule]];
      const schema = group === 'C' ? '只输出含 markdown 的 JSON 对象，无需编写 SMILES 或结构化路线。'
        : structured + (rule === 'synthesis' ? route : '本题 route 为 null。');
      return { id, group, request: {
        ...structuredClone(controls),
        messages: [
          { role: 'system', content: [common, ...instructions, schema].join('\n') },
          { role: 'user', content: standardizedQuestion },
        ],
      } };
    });
  });
}

function preflight() {
  const requests = plan();
  assert.equal(new Set(rubric.map(({ id }) => id)).size, 4);
  const pairs = rubric.map(({ id, standardizedQuestion }) => {
    const rows = requests.filter((row) => row.id === id);
    const [a, b, c] = rows.map(({ request: { messages, ...config } }) => {
      assert.deepEqual(config, controls);
      assert.deepEqual(messages.slice(1), [{ role: 'user', content: standardizedQuestion }]);
      return messages[0].content.split('\n');
    });
    assert.notDeepEqual(a, b);
    assert.equal(a.at(-1), b.at(-1));
    assert.deepEqual(b.slice(0, -1), c.slice(0, -1));
    assert.notEqual(b.at(-1), c.at(-1));
    return { id, systemChars: [a, b, c].map((lines) => lines.join('\n').length) };
  });
  return { controls, pairs, plannedOnly: requests.length, remoteRuns: 0, remoteNotRun: requests.length };
}

function sameStructure(a, b) {
  const left = structureIdentity(a);
  return left != null && typeof b === 'string' && left.full === structureIdentity(b)?.full;
}

// An experimental delivery check. It uses the original conclusion, never the
// rubric. A consistent rendering can still depict a chemically wrong answer.
export function checkDelivery(original, answer, needsRoute) {
  if (answer.markdown !== original) return 'rewritten';
  const frozen = encodeConclusion(original).molecules;
  if (!frozen.length || frozen.some((item) => !item.smiles)) return 'unresolved';
  if (answer.molecules?.length !== frozen.length || frozen.some(({ name, smiles }, i) =>
    answer.molecules[i]?.name !== name || !sameStructure(smiles, answer.molecules[i]?.smiles))) {
    return 'conflict';
  }
  if (!needsRoute) return answer.route == null ? 'pass' : 'unexpected_route';
  const steps = answer.route?.steps;
  if (!structureIdentity(answer.route?.start?.smiles) || !Array.isArray(steps) || !steps.length ||
      steps.some((step) => !step?.reaction || !structureIdentity(step.product?.smiles))) return 'missing_route';
  return sameStructure(steps.at(-1).product.smiles, frozen[0].smiles) ? 'pass' : 'route_conflict';
}

// Fixed positive and fault-injection controls shared with the Flutter replay.
// Only the grader sees the independent reference. Count duplicate outputs.
export function stereoControls() {
  const { markdown, joint } = samples.find(({ rule }) => rule === 'stereo');
  const reference = rubric.find(({ id }) => id === 'alkene-anti-addition').expectedSmiles[0];
  const product = joint.molecules[0];
  return [
    ['meso', 'C[C@H](Br)[C@H](Br)C'],
    ['renumbered', 'C[C@@H](Br)[C@@H](Br)C'],
    ['inverted-first', product.smiles],
    ['inverted-second', 'C[C@H](Br)[C@@H](Br)C'],
    ['unspecified', 'CC(Br)C(Br)C'],
    ['different-chain', 'C[C@H](Br)[C@H](Br)CC'],
    ['duplicate', reference, 'C[C@@H](Br)[C@@H](Br)C'],
  ].map(([id, ...values]) => {
    const molecules = values.map((smiles) => ({ ...product, smiles }));
    const answer = { markdown, molecules, route: null };
    const valid = values.length === 1 && sameStructure(reference, values[0]);
    const accepted = checkDelivery(markdown, answer, false) === 'pass';
    return { id, answer, valid, accepted };
  });
}

function replay(group) {
  const textOnly = group === 'C';
  const fixtures = textOnly ? rubric.map((row) => ({ ...row, requiresEncoding: false })) : rubric;
  const results = [], reviews = [], details = [];
  for (const [i, { id, rule, markdown, checks, described, joint }] of samples.entries()) {
    assert.deepEqual(Object.keys(checks).sort(), Object.keys(fixtures[i].criteria).sort());
    const result = { id, group, repetition: 1 };
    // B and C share authored prose to isolate encoding. D receives C verbatim.
    const c = Object.freeze({ markdown });
    const response = textOnly ? c : group === 'D' ? encodeConclusion(c.markdown) : { ...joint, markdown };
    const status = textOnly ? null : checkDelivery(c.markdown, response, rule === 'synthesis');
    const encoded = response.molecules?.map((item) => item.smiles);
    const fieldsUsable = textOnly ? null : encoded.length === described.length &&
      encoded.every((value) => structureIdentity(value) != null);
    const complete = textOnly || (fieldsUsable && !['missing_route', 'rewritten'].includes(status));
    results.push(result);
    reviews.push({
      ...result, checks, complete,
      ...(!textOnly && { describedSmiles: described, encodedSmiles: encoded }),
    });
    details.push({ id, status, fieldsUsable, textCorrect: Object.values(checks).every(Boolean),
      rewritten: response.markdown !== c.markdown });
  }
  const [score] = gradeAnswers(fixtures, { results }, reviews);
  const metric = (key) => score.metrics[key].correct;
  const rows = score.rows.map(({ metrics, correct }, i) => ({
    ...details[i], complete: metrics.complete, connectivity: metrics.connectivity,
    full: metrics.smiles, consistent: metrics.consistency,
    strict: textOnly ? null : correct && details[i].status === 'pass',
  }));
  return {
    group, ran: score.ran, notRun: score.notRun, textCorrect: rows.filter((row) => row.textCorrect).length,
    complete: metric('complete'),
    fieldsUsable: textOnly ? null : rows.filter((row) => row.fieldsUsable).length,
    connectivity: textOnly ? null : metric('connectivity'), full: textOnly ? null : metric('smiles'),
    consistent: textOnly ? null : metric('consistency'), rewrites: rows.filter((row) => row.rewritten).length,
    strict: textOnly ? null : rows.filter((row) => row.strict).length, rows,
  };
}

// Generalization probe: all remaining independent cases with a named target.
// Only measure name-to-graph coverage. No solving or scoring explanations.
function coverage() {
  const fixtures = independent.filter((item) =>
    item.expectedSmiles && !rubric.some(({ id }) => id === item.id));
  assert.deepEqual(Object.keys(coverageNames).sort(), fixtures.map(({ id }) => id).sort());
  const results = fixtures.map(({ id }) => ({ id, group: 'coverage', repetition: 1 }));
  const reviews = results.map((item) => {
    const { molecules } = encodeConclusion('结论：' + coverageNames[item.id]);
    return { ...item, encodedSmiles: molecules.map(({ smiles }) => smiles) };
  });
  const [score] = gradeAnswers(fixtures, { results }, reviews);
  const rows = score.rows.map(({ id, metrics }, i) => ({
    id, resolved: reviews[i].encodedSmiles.every(Boolean),
    graph: metrics.connectivity, full: metrics.smiles,
  }));
  return {
    ran: score.ran, notRun: score.notRun, unresolved: rows.filter((r) => !r.resolved).length,
    graph: score.metrics.connectivity.correct, full: score.metrics.smiles.correct,
    wrongResolved: rows.filter((r) => r.resolved && !r.full).length, rows,
  };
}

// Optional, read-only comparison with previously adjudicated metrics. No raw
// replies remain, so never feed these rows to the encoder as simulated text.
function historicalBreakdown() {
  const folder = new URL('../../build/chemistry/r03-off-high/', import.meta.url);
  assert.deepEqual(readJson(new URL('rubric.json', folder)).cases, rubric);
  const grades = readJson(new URL('graded-1215.json', folder));
  return ['B', 'thinking'].map((group) => {
    const { rows } = grades.find((item) => item.group === group);
    assert.deepEqual(rows.map(({ id }) => id), rubric.map(({ id }) => id));
    const textPass = rows.filter(({ metrics, ran }, i) => {
      assert.ok(ran);
      return metrics.complete && Object.keys(rubric[i].criteria).every((key) => metrics[key] === true);
    });
    return {
      mode: group === 'B' ? 'off' : 'high', ran: rows.length,
      strict: rows.filter((row) => row.correct).length, textCorrect: textPass.length,
      graphLossAfterTextPass: textPass.filter((row) => row.metrics.smiles === false).map(({ id }) => id),
    };
  });
}

export function experiment({ history = false } = {}) {
  return {
    source: 'offline_fixed_prose_synthetic_replay', preflight: preflight(),
    live: { calls: 0, uploads: 0, retries: 0, tokens: 0, costUsd: 0, latencyMs: null },
    ...(history && { historicalAggregates: historicalBreakdown() }),
    stereoControls: stereoControls().map(({ id, valid, accepted }) => ({ id, valid, accepted })),
    coverage: coverage(),
    replay: ['B', 'C', 'D'].map(replay),
  };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  if (args.length && !(args.length === 1 && args[0] === '--history')) {
    throw new Error('Offline only. Optional flag: --history');
  }
  console.log(JSON.stringify(experiment({ history: args.length === 1 }), null, 2));
}
