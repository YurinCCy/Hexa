import { CanvasEditor, Molecule } from 'openchemlib';
import { sketchSmiles } from '../sketch_molecule.js';
import { exportToComposer, readComposerMolfile } from './bridge.js';

const original = document.getElementById('ocl');
const alternate = document.getElementById('kekule');
const oclTab = document.getElementById('ocl-tab');
const kekuleTab = document.getElementById('kekule-tab');
const output = document.getElementById('result');
const preview = document.getElementById('preview');
const input = document.getElementById('smiles');
const ocl = new CanvasEditor(original, { initialMode: 'molecule' });
let active = 'ocl';
let composer;

function select(which) {
  active = which;
  for (const [panel, tab, selected] of [
    [original, oclTab, which === 'ocl'],
    [alternate, kekuleTab, which === 'kekule'],
  ]) {
    panel.inert = !selected;
    panel.classList.toggle('inactive', !selected);
    tab.setAttribute('aria-pressed', String(selected));
  }
  output.textContent = '';
}

function load(smiles) {
  const file = smiles ? exportToComposer(smiles) : null;
  const molecule = smiles ? Molecule.fromSmiles(smiles) : new Molecule(1, 1);
  if (smiles) molecule.inventCoordinates();
  const chemicalObject = file
    ? Kekule.IO.loadFormatData(file, 'mol3k')
    : new Kekule.Molecule();
  if (!chemicalObject) throw new Error('Kekule.js 无法读取该结构。');
  composer.setChemObj(chemicalObject);
  ocl.setMolecule(molecule);
}

function read() {
  if (active === 'ocl') return sketchSmiles(ocl.getMolecule().getCompactCopy());
  const molecules = composer.exportObjs(Kekule.Molecule);
  if (!molecules.length) return { issue: 'empty' };
  if (molecules.length !== 1) return { issue: 'multiple' };
  return readComposerMolfile(Kekule.IO.saveFormatData(molecules[0], 'mol3k'));
}

async function initialize() {
  // The documented bootstrap loader may initialize modules asynchronously.
  for (let attempt = 0; !globalThis.Kekule?.LOADED && attempt < 100; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  composer = new Kekule.Editor.Composer(alternate);
  composer.setEnableStyleToolbar(false);
  composer.setCommonToolButtons(['undo', 'redo', 'zoomIn', 'zoomOut']);
  composer.setChemToolButtons(['manipulate', 'erase', 'bond', 'atomAndFormula', 'ring', 'charge']);
  composer.setAllowCreateNewChild(false);
  load(input.value.trim());
  oclTab.onclick = () => select('ocl');
  kekuleTab.onclick = () => select('kekule');
  document.querySelector('form').onsubmit = (event) => {
    event.preventDefault();
    try {
      load(input.value.trim());
      output.textContent = '';
    } catch {
      output.textContent = '无法载入该 SMILES。';
    }
  };
  preview.onclick = () => {
    const result = read();
    output.textContent = result.smiles ?? ({
      empty: '请先绘制一个结构。',
      multiple: '请保留一个分子结构后再导出。',
      size: '结构超过支持的大小。',
      unsupported: '含常规 SMILES 无法表达的标记。',
    }[result.issue] ?? '结构未通过核验。');
  };
  preview.disabled = false;
  output.textContent = '';
}

initialize().catch((error) => {
  output.textContent = '无法打开对照画布。';
  console.error(error.stack ?? String(error));
});
