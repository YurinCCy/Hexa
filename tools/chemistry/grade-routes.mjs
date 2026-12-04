import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';
import { readJson, structureIdentity } from './benchmark.mjs';

function pair(start, target) {
  const left = structureIdentity(start);
  const right = structureIdentity(target);
  return left && right ? {
    full: JSON.stringify([left.full, right.full]),
    graph: JSON.stringify([left.graph, right.graph]),
  } : null;
}

function compare(expected, actual, key) {
  const remaining = expected.map((value) => value[key]);
  let wrongShown = 0;
  for (const result of actual) {
    const match = remaining.indexOf(result?.[key]);
    if (match === -1) wrongShown++;
    else remaining.splice(match, 1);
  }
  return { matched: wrongShown === 0 && remaining.length === 0, wrongShown };
}

export function assessRouteRun(rubric, run) {
  const cases = rubric.map(({ id, routes = [], review }) => {
    const measurement = run.cases[id];
    const response = measurement?.response;
    const sections = Array.isArray(response?.answers) ? response.answers : [response];
    const pending = sections.filter((section) => section?.route_note || section?.route_review_pending).length;
    const drawn = sections.flatMap((section) =>
      section?.route && !section.route_note && !section.route_review_pending ? [section.route] : []);
    const actual = drawn.map((route) =>
      pair(route.start?.smiles, Array.isArray(route.steps) ? route.steps.at(-1)?.product?.smiles : null));
    const expected = routes.map((route) => pair(route.start, route.target));
    if (expected.some((value) => value == null)) throw new Error(`Invalid reference for ${id}`);
    const full = compare(expected, actual, 'full');
    const graph = compare(expected, actual, 'graph');
    const status = measurement == null ? 'notRun'
      : response == null ? 'failed'
      : pending > 0 ? 'pending'
      : actual.length < expected.length ? 'incomplete'
      : 'answered';
    return {
      id,
      status,
      routeCount: actual.length,
      invalidShown: actual.filter((value) => value == null).length,
      wrongShown: full.wrongShown,
      endpointsMatched: response == null || expected.length === 0 ? null : full.matched,
      graphEndpointsMatched: response == null || expected.length === 0 ? null : graph.matched,
      milliseconds: measurement?.milliseconds ?? null,
      requests: measurement?.requests ?? null,
      unmeteredRequests: measurement?.unmeteredRequests ?? null,
      promptTokens: measurement?.promptTokens ?? null,
      completionTokens: measurement?.completionTokens ?? null,
      manualReview: review.map((criterion, index) => ({
        criterion,
        result: ['pass', 'fail'].includes(measurement?.review?.[index]) ? measurement.review[index] : 'unreviewed',
      })),
    };
  });
  return {
    mode: run.mode,
    model: run.model ?? null,
    source: run.source,
    counts: {
      cases: cases.length,
      answered: cases.filter((item) => item.status === 'answered').length,
      pending: cases.filter((item) => item.status === 'pending').length,
      incomplete: cases.filter((item) => item.status === 'incomplete').length,
      failed: cases.filter((item) => item.status === 'failed').length,
      notRun: cases.filter((item) => item.status === 'notRun').length,
      fullEndpoints: cases.filter((item) => item.endpointsMatched).length,
      graphEndpoints: cases.filter((item) => item.graphEndpointsMatched).length,
      wrongShown: cases.reduce((sum, item) => sum + item.wrongShown, 0),
      invalidShown: cases.reduce((sum, item) => sum + item.invalidShown, 0),
    },
    cases,
  };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const path = process.argv[2];
  if (!path) throw new Error('Usage: node grade-routes.mjs <responses.json>');
  const rubric = readJson(fileURLToPath(new URL('./fixtures/chemistry-rubric.json', import.meta.url)));
  const responses = readJson(path);
  const runs = Array.isArray(responses.runs) ? responses.runs : [{
    mode: 'historical',
    source: 'offlineReplay',
    cases: Object.fromEntries(Object.entries(responses).map(([id, response]) => [id, { response }])),
  }];
  console.log(JSON.stringify(runs.map((run) => assessRouteRun(rubric, run)), null, 2));
}
