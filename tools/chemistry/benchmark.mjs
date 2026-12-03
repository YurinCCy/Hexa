import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { Molecule } from 'openchemlib';
import '../../assets/chemistry/depict.js';

export function readJson(path) {
  return JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/u, ''));
}

export function structureIdentity(smiles) {
  if (!smiles) return null;
  const full = JSON.parse(globalThis.hexaMoleculeIds([smiles]))[0];
  if (!full) return null;
  const molecule = Molecule.fromIDCode(full);
  molecule.stripStereoInformation();
  return { full, graph: molecule.getIDCode() };
}

function fromMolfile(encoded) {
  if (!encoded) return null;
  try {
    const molecule = Molecule.fromMolfile(Buffer.from(encoded, 'base64').toString('utf8'));
    return molecule.getAllAtoms() > 0 ? molecule.toIsomericSmiles() : null;
  } catch {
    return null;
  }
}

function runMolvec(manifest, cases, jar) {
  const [width, height] = manifest.cropSpace;
  const input = cases.map(({ id, image, crop }) => [
    id,
    image,
    ...(crop ? crop.map((position, index) => position / (index % 2 ? height : width)) : []),
  ].join('\t')).join('\n') + '\n';
  const start = performance.now();
  const result = spawnSync('java', [
    '-Djava.awt.headless=true', '-Xmx512m', '-cp', jar,
    fileURLToPath(new URL('./MolvecBenchmark.java', import.meta.url)),
  ], { input, encoding: 'utf8', timeout: 180_000, maxBuffer: 5_000_000 });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(result.stderr || `Java exit ${result.status}`);
  const predictions = {};
  for (const line of result.stdout.split(/\r?\n/u)) {
    if (!line.startsWith('HEXA\t')) continue;
    const [, id, milliseconds, heap, encoded] = line.split('\t');
    predictions[id] = {
      smiles: fromMolfile(encoded),
      milliseconds: Number(milliseconds),
      heapBytes: Number(heap),
    };
  }
  if (Object.keys(predictions).length !== cases.length) {
    throw new Error(`MolVec returned incomplete results: ${result.stderr}`);
  }
  return { predictions, wallMilliseconds: Math.round(performance.now() - start) };
}

function score(cases, predictions) {
  const rows = cases.map(({ id, category, expected }) => {
    const predicted = predictions[id];
    const reference = structureIdentity(expected);
    if (!reference) throw new Error(`Invalid reference: ${id}`);
    const candidate = structureIdentity(predicted?.smiles);
    const stereo = JSON.parse(globalThis.hexaMoleculeFacts(expected))[0].stereo.length > 0;
    return {
      id, category, stereo, predicted: predicted?.smiles ?? null,
      graphCorrect: candidate?.graph === reference.graph,
      fullCorrect: candidate?.full === reference.full,
      failed: predicted != null && candidate == null,
      notRun: predicted == null,
      milliseconds: predicted?.milliseconds ?? null,
      heapBytes: predicted?.heapBytes ?? null,
      rssBytes: predicted?.rssBytes ?? null,
    };
  });
  const counts = (group) => ({
    total: group.length,
    fullCorrect: group.filter((r) => r.fullCorrect).length,
    graphCorrect: group.filter((r) => r.graphCorrect).length,
    stereoCases: group.filter((r) => r.stereo).length,
    stereoCorrect: group.filter((r) => r.stereo && r.fullCorrect).length,
    failed: group.filter((r) => r.failed).length,
    notRun: group.filter((r) => r.notRun).length,
    wrongValid: group.filter((r) => !r.notRun && !r.failed && !r.fullCorrect).length,
  });
  const timings = rows.map((r) => r.milliseconds).filter(Number.isFinite).sort((a, b) => a - b);
  const heaps = rows.map((r) => r.heapBytes).filter(Number.isFinite);
  const rss = rows.map((r) => r.rssBytes).filter(Number.isFinite);
  return {
    counts: counts(rows),
    categories: Object.fromEntries([...new Set(rows.map((r) => r.category))]
      .map((category) => [category, counts(rows.filter((r) => r.category === category))])),
    medianMilliseconds: timings.length ? timings[Math.floor(timings.length / 2)] : null,
    p95Milliseconds: timings.length ? timings[Math.ceil(timings.length * 0.95) - 1] : null,
    maxSampledHeapBytes: heaps.length ? Math.max(...heaps) : null,
    maxSampledRssBytes: rss.length ? Math.max(...rss) : null,
    rows,
  };
}

function main() {
  const [mode, file, ...args] = process.argv.slice(2);
  if (!file || !['--molvec', '--predictions', '--image'].includes(mode)) {
    throw new Error('Usage: node benchmark.mjs --molvec <trusted jar> | --predictions <json> | --image <trusted jar> <single-structure image>');
  }
  if (mode === '--image') {
    const [image] = args;
    if (!image) throw new Error('Provide a single-structure PNG or JPEG image');
    const run = runMolvec({ cropSpace: [1, 1] }, [{ id: 'input', image: resolve(image) }], resolve(file));
    const { smiles, milliseconds } = run.predictions.input;
    const valid = Boolean(structureIdentity(smiles)) && !smiles.includes('*');
    console.log(JSON.stringify({ candidate: valid ? smiles : null, milliseconds, requiresConfirmation: true }, null, 2));
    return;
  }
  if (args.length && (args.length !== 2 || args[0] !== '--manifest')) {
    throw new Error('Use --manifest <file> to select a different evaluation set');
  }
  const path = args.length
    ? resolve(args[1])
    : fileURLToPath(new URL('./fixtures/structures.json', import.meta.url));
  const manifest = readJson(path);
  const cases = manifest.cases.map((entry) => ({ ...entry, image: resolve(dirname(path), entry.image) }));
  const run = mode === '--molvec'
    ? runMolvec(manifest, cases, resolve(file))
    : { predictions: readJson(file), wallMilliseconds: null };
  console.log(JSON.stringify({ wallMilliseconds: run.wallMilliseconds, ...score(cases, run.predictions) }, null, 2));
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
