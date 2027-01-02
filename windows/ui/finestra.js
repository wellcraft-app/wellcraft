// La barra della finestra (scelta F-1): integrata come sul Mac, con i pulsanti di Windows in alto a destra. Fuori dall'app si vede con `?finestra`.
import { html, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";
import { nellApp } from "./nucleo.js";
import { s } from "./lingua.js";
import { areaDi } from "./nav.js";
export const conPulsanti = nellApp || new URLSearchParams(location.search).has("finestra");
if (conPulsanti) document.documentElement.classList.add("con-pulsanti");
const f = () => (nellApp ? window.__TAURI__.window.getCurrentWindow() : null);
const viva = () => document.querySelector(".strato:last-child");
/** Sul Mac i pulsanti stanno sopra la barra laterale e la pagina non li incontra; qui stanno sopra la pagina. Appena scorre, una striscia alta quanto loro copre
 *  ciò che sale: nessun comando finisce sotto. La fascia della testata continua dentro la striscia, così si vede solo il testo che passa dietro. */
export function StrisciaFinestra({ vista }) {
  const d = useRef();
  useLayoutEffect(() => {
    if (!conPulsanti) return;
    const segui = () => {
      const sc = viva(), e = d.current; if (!e) return; e.hidden = !(sc?.scrollTop > 0); if (e.hidden) return;
      const r = sc.querySelector(".testata > .fascia")?.getBoundingClientRect(), q = e.getBoundingClientRect();
      Object.assign(e.firstChild.style, { left: (r?.left ?? 0) - q.left + "px", width: (r?.width ?? 0) + "px", height: Math.max(0, (r?.bottom ?? 0) - q.top) + "px" });
    };
    const scorre = (e) => { if (e.target === viva()) segui(); }, o = new ResizeObserver(segui), f = viva()?.querySelector(".testata > .fascia");
    // Anche la pagina: con i dati appena letti la testata può essere un'altra, e al ridimensionamento la prima non direbbe più niente.
    segui(); for (const x of [viva(), f]) if (x) o.observe(x); addEventListener("scroll", scorre, true); return () => { o.disconnect(); removeEventListener("scroll", scorre, true); };
  }, [vista]);
  return conPulsanti && html`<div class="striscia-finestra" ref=${d} hidden data-tauri-drag-region><i class=${"fascia-" + areaDi(vista)} aria-hidden="true" /></div>`;
}
export function PulsantiFinestra({ vista }) {
  // Con la pagina scorsa la testata colorata non c'è più: sotto ai pulsanti compare il fondo.
  const [sopra, setSopra] = useState(false);
  useEffect(() => { setSopra(false); const f = (e) => { if (e.target === viva()) setSopra((e.target.querySelector(".testata")?.getBoundingClientRect().bottom ?? 0) < 19); }; addEventListener("scroll", f, true); return () => removeEventListener("scroll", f, true); }, [vista]);
  const [piena, setPiena] = useState(false);
  useEffect(() => { const w = f(); if (!w) return; const guarda = () => w.isMaximized().then(setPiena, () => {}); guarda(); let via; w.onResized(guarda).then((u) => { via = u; }); return () => via?.(); }, []);
  if (!conPulsanti) return null;
  const T = (nome, d, fai, classe = "") => html`<button type="button" tabindex="-1" class=${classe} aria-label=${s(nome)} title=${s(nome)} onClick=${fai}><svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d=${d} /></svg></button>`;
  return html`<div class="trascina" data-tauri-drag-region /><div class=${"pulsanti-finestra" + (sopra ? " sopra" : "")}>${T("Riduci a icona", "M0 5.5h10", () => f()?.minimize())}${T(piena ? "Ripristina" : "Ingrandisci", piena ? "M.5 2.5h7v7h-7zM2.5 2.5v-2h7v7h-2" : "M.5.5h9v9h-9z", () => f()?.toggleMaximize())}${T("Chiudi", "M.5.5l9 9M9.5.5l-9 9", () => f()?.close(), "chiudi")}</div>`;
}
