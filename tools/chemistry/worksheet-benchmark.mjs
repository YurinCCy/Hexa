import { fileURLToPath } from 'node:url';
import { readJson, structureIdentity } from './benchmark.mjs';

const fixtures = readJson(fileURLToPath(new URL('./fixtures/structures.json', import.meta.url)));
const runs = readJson(fileURLToPath(new URL('./fixtures/worksheet-runs.json', import.meta.url)));

function assess(run) {
  const cases = fixtures.cases.filter((entry) => entry.image === run.image);
  const rows = run.displayed.map((pair, index) => {
    const expected = cases.slice(index * 2, index * 2 + 2).map((entry) => structureIdentity(entry.expected));
    const actual = pair?.map(structureIdentity);
    return {
      question: index + 1,
      shown: actual != null,
      graph: actual?.every((structure, side) => structure?.graph === expected[side].graph) ?? false,
      full: actual?.every((structure, side) => structure?.full === expected[side].full) ?? false,
    };
  });
  return {
    revision: run.revision,
    image: run.image,
    elapsedSeconds: run.elapsedSeconds,
    questions: rows.length,
    shown: rows.filter((row) => row.shown).length,
    graph: rows.filter((row) => row.graph).length,
    full: rows.filter((row) => row.full).length,
    wrongShown: rows.filter((row) => row.shown && !row.full).map((row) => row.question),
    pending: rows.filter((row) => !row.shown).map((row) => row.question),
    chatTokens: run.chatTokens,
  };
}

console.log(JSON.stringify(runs.map(assess), null, 2));
