// Finestrella ancorata a un comando (i `popover` e i menu di SwiftUI). Sta nello strato più alto della pagina: i bordi di un riquadro non la tagliano.
//   <${Nuvola} chiudi=${() => set(false)}>…<//>   accanto al suo comando, dentro lo stesso elemento: si ancora al fratello che la precede
//   `destra`: allineata al bordo destro del comando · `lato`: di fianco, per un sottomenu
import { html, useEffect, useLayoutEffect, useRef } from "./terze/preact-htm.js";

const BORDO = 8;
export function Nuvola({ chiudi, destra, lato, classe = "nuvola", children, ...altro }) {
  const d = useRef();
  useLayoutEffect(() => {
    const e = d.current, ancora = e.previousElementSibling ?? e.parentElement;
    e.showPopover?.();
    const metti = () => {
      const a = ancora.getBoundingClientRect(), w = e.offsetWidth, h = e.offsetHeight, W = innerWidth, H = innerHeight;
      let x = lato ? a.right + 2 : destra ? a.right - w : a.left, y = lato ? a.top - 5 : a.bottom + 6;
      if (lato && x + w > W - BORDO) x = a.left - w - 2;
      if (!lato && y + h > H - BORDO && a.top - 6 - h >= BORDO) y = a.top - 6 - h;   // sotto non c'è posto: sopra
      e.style.left = Math.max(BORDO, Math.min(x, W - w - BORDO)) + "px"; e.style.top = Math.max(BORDO, Math.min(y, H - h - BORDO)) + "px";
    };
    metti();
    const o = new ResizeObserver(metti); o.observe(e); addEventListener("scroll", metti, true); addEventListener("resize", metti);
    return () => { o.disconnect(); removeEventListener("scroll", metti, true); removeEventListener("resize", metti); };
  }, []);
  // Un clic fuori la chiude; il comando che l'ha aperta la chiude da sé.
  useEffect(() => {
    if (!chiudi) return;
    const fuori = (e) => { if (!d.current?.parentElement?.contains(e.target)) chiudi(); };
    addEventListener("pointerdown", fuori, true); return () => removeEventListener("pointerdown", fuori, true);
  }, [!!chiudi]);
  return html`<div ref=${d} popover="manual" class=${classe} ...${altro}>${children}</div>`;
}
