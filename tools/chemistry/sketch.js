import { CanvasEditor, Molecule } from 'openchemlib';
import { restoreSketchDraft, sketchDraft, sketchSmiles } from './sketch_molecule.js';
import { bindSketchToolbar } from './sketch_toolbar.js';

const editorRoot = document.getElementById('editor');
const editor = new CanvasEditor(editorRoot, { initialMode: 'molecule' });
const selectTool = bindSketchToolbar(editorRoot);
let draftTimer;

function saveDraft() {
  clearTimeout(draftTimer);
  if (!globalThis.HexaSketchEvents) return;
  const molecule = editor.getMolecule();
  if (!molecule.getAllAtoms()) {
    globalThis.HexaSketchEvents.postMessage('');
    return;
  }
  if (molecule.getAllAtoms() > 500) return;
  try {
    const draft = JSON.stringify(sketchDraft(molecule.getCompactCopy()));
    if (draft.length <= 100000) globalThis.HexaSketchEvents.postMessage(draft);
  } catch {
    // An unsavable draft stays on the canvas.
  }
}

editor.setOnChangeListener((event) => {
  if (event.type !== 'molecule') return;
  clearTimeout(draftTimer);
  draftTimer = setTimeout(saveDraft, 100);
});

globalThis.hexaSketch = {
  selectTool(slot) {
    selectTool(slot);
    return JSON.stringify({});
  },
  load({ smiles, draft }) {
    try {
      if (draft) {
        editor.setMolecule(restoreSketchDraft(JSON.parse(draft)));
      } else if (smiles) {
        if (!/^[!-~]{1,400}$/.test(smiles)) return JSON.stringify({ issue: 'invalid' });
        const molecule = Molecule.fromSmiles(smiles);
        const result = sketchSmiles(molecule);
        if (!result.smiles) return JSON.stringify(result);
        molecule.inventCoordinates();
        editor.setMolecule(molecule);
      }
      saveDraft();
      return JSON.stringify({});
    } catch {
      return JSON.stringify({ issue: 'invalid' });
    }
  },
  preview() {
    saveDraft();
    return JSON.stringify(sketchSmiles(editor.getMolecule().getCompactCopy()));
  },
};
