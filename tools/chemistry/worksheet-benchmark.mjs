import { fileURLToPath } from 'node:url';
import { resolve } from 'node:path';
import { readJson, structureIdentity } from './benchmark.mjs';

export function assessWorksheet(run, fixtures) {
  const cases = fixtures.cases.filter((entry) => entry.image === run.image);
  if (cases.length === 0 || cases.length % 2 !== 0) {
    throw new Error(`Invalid reference endpoint pairs for ${run.image}`);
  }
  const displayed = run.displayed ?? [];
  if (!Array.isArray(displayed) || displayed.length > cases.length / 2) {
    throw new Error(`Invalid displayed worksheet results for ${run.image}`);
  }
  const rows = Array.from({ length: cases.length / 2 }, (_, index) => {
    const pair = displayed[index];
    const expected = cases.slice(index * 2, index * 2 + 2).map((entry) => structureIdentity(entry.expected));
    if (expected.some((endpoint) => endpoint === null)) {
      throw new Error(`Invalid reference structure for ${run.image} question ${index + 1}`);
    }
    const actual = Array.isArray(pair) && pair.length === 2
      ? pair.map((value) => typeof value === 'string' ? structureIdentity(value) : null)
      : null;
    return {
      question: index + 1,
      shown: pair != null,
      ran: index in displayed,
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
    pending: rows.filter((row) => row.ran && !row.shown).map((row) => row.question),
    notRun: rows.filter((row) => !row.ran).map((row) => row.question),
    chatTokens: run.chatTokens,
  };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const fixtures = readJson(fileURLToPath(new URL('./fixtures/structures.json', import.meta.url)));
  const runs = readJson(fileURLToPath(new URL('./fixtures/worksheet-runs.json', import.meta.url)));
  console.log(JSON.stringify(runs.map((run) => assessWorksheet(run, fixtures)), null, 2));
}
