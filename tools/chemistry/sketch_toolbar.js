// CanvasEditor 9.26.0 has no public tool API. Keep its toolbar as the
// dispatcher for tools and undo while Flutter supplies the visible controls.
export function bindSketchToolbar(editorRoot) {
  const toolbar = editorRoot.querySelector('[data-openchemlib-canvas-editor]')
    ?.shadowRoot?.firstElementChild;
  if (!(toolbar instanceof HTMLCanvasElement)) {
    throw new Error('CanvasEditor toolbar is unavailable');
  }
  Object.assign(toolbar.style, {
    position: 'absolute',
    inset: '0 auto auto 0',
    opacity: '0',
    pointerEvents: 'none',
  });
  toolbar.setAttribute('aria-hidden', 'true');

  const rows = 17;
  const toolPointerId = 2147483647;
  return (slot) => {
    if (!Number.isInteger(slot) || slot < 0 || slot >= 2 * rows) {
      throw new RangeError('Unknown CanvasEditor tool');
    }
    const rect = toolbar.getBoundingClientRect();
    const cell = rect.width * 21 / 46;
    const border = rect.width * 2 / 46;
    const offsetX = border + cell * (Math.floor(slot / rows) + 0.5);
    const offsetY = border + cell * (slot % rows + 0.5);
    for (const [type, buttons] of [['pointerdown', 1], ['pointerup', 0]]) {
      const event = new PointerEvent(type, {
        pointerId: toolPointerId,
        clientX: rect.left + offsetX,
        clientY: rect.top + offsetY,
        bubbles: true,
        composed: true,
        button: 0,
        buttons,
      });
      // OpenChemLib uses canvas-relative offsets for press and release.
      Object.defineProperties(event, {
        offsetX: { value: offsetX },
        offsetY: { value: offsetY },
      });
      toolbar.dispatchEvent(event);
    }
  };
}
