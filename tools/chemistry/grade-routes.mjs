import { fileURLToPath } from 'node:url';
import { readJson, structureIdentity } from './benchmark.mjs';

const path = process.argv[2];
if (!path) throw new Error('Usage: node grade-routes.mjs <responses.json>');
const rubric = readJson(fileURLToPath(new URL('./fixtures/chemistry-rubric.json', import.meta.url)));
const responses = readJson(path);

function pair(start, target) {
  const left = structureIdentity(start)?.full;
  const right = structureIdentity(target)?.full;
  return left && right ? JSON.stringify([left, right]) : null;
}

const scores = rubric.map(({ id, routes, review }) => {
  const response = responses[id];
  const sections = Array.isArray(response?.answers) ? response.answers : [response];
  const drawn = sections.flatMap((section) => section?.route && !section.route_note
    ? [section.route]
    : []);
  const actual = drawn.map((route) => pair(route.start?.smiles, route.steps?.at(-1)?.product?.smiles));
  const expected = routes?.map((route) => pair(route.start, route.target));
  if (expected?.some((value) => value == null)) throw new Error(`Invalid reference for ${id}`);
  return {
    id,
    responseRecorded: response != null,
    routeCount: drawn.length,
    endpointsMatched: expected && response != null
      ? JSON.stringify([...actual].sort()) === JSON.stringify([...expected].sort())
      : null,
    manualReview: review,
  };
});
console.log(JSON.stringify(scores, null, 2));
