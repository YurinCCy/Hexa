import { cp, mkdir, readFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const source = fileURLToPath(new URL('./', import.meta.url));
const workspace = fileURLToPath(new URL('../../../.toolchain/kekule-comparison/', import.meta.url));
const vendor = resolve(workspace, 'package');
const output = resolve(workspace, 'site');
const manifest = JSON.parse(await readFile(resolve(vendor, 'package.json'), 'utf8'));
if (manifest.name !== 'kekule' || manifest.version !== '1.0.4') {
  throw new Error('The comparison requires Kekule.js 1.0.4.');
}
await mkdir(resolve(output, 'vendor'), { recursive: true });
await Promise.all([
  ...['index.html', 'style.css'].map((file) => cp(resolve(source, file), resolve(output, file))),
  cp(resolve(vendor, 'dist/kekule.min.js'), resolve(output, 'vendor/kekule.min.js')),
  cp(resolve(vendor, 'dist/themes/default/kekule.css'), resolve(output, 'vendor/kekule.css')),
  cp(resolve(vendor, 'LICENSE'), resolve(output, 'vendor/Kekule.LICENSE')),
  cp(resolve(source, '../../../assets/chemistry/OpenChemLib.LICENSE'), resolve(output, 'vendor/OpenChemLib.LICENSE')),
  build({
    entryPoints: [resolve(source, 'comparison.js')],
    bundle: true,
    format: 'iife',
    legalComments: 'eof',
    outfile: resolve(output, 'comparison.js'),
  }),
]);
console.log(resolve(output, 'index.html'));
