// La barra della finestra (scelta F-1): integrata come sul Mac, con i pulsanti di Windows in alto a destra. Fuori dall'app si vede con `?finestra`.
import { html, useEffect, useState } from "./terze/preact-htm.js";
import { nellApp } from "./nucleo.js";
import { s } from "./lingua.js";
export const conPulsanti = nellApp || new URLSearchParams(location.search).has("finestra");
if (conPulsanti) document.documentElement.classList.add("con-pulsanti");
const f = () => (nellApp ? window.__TAURI__.window.getCurrentWindow() : null);
export function PulsantiFinestra({ vista }) {
  // Con la pagina scorsa la testata colorata non c'è più: sotto ai pulsanti compare il fondo.
  const [sopra, setSopra] = useState(false);
  useEffect(() => { setSopra(false); const f = (e) => { if (e.target.classList?.contains("strato")) setSopra(e.target.scrollTop > 36); }; addEventListener("scroll", f, true); return () => removeEventListener("scroll", f, true); }, [vista]);
  const [piena, setPiena] = useState(false);
  useEffect(() => { const w = f(); if (!w) return; const guarda = () => w.isMaximized().then(setPiena, () => {}); guarda(); let via; w.onResized(guarda).then((u) => { via = u; }); return () => via?.(); }, []);
  if (!conPulsanti) return null;
  const T = (nome, d, fai, classe = "") => html`<button type="button" tabindex="-1" class=${classe} aria-label=${s(nome)} title=${s(nome)} onClick=${fai}><svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"><path d=${d} /></svg></button>`;
  return html`<div class="trascina" data-tauri-drag-region /><div class=${"pulsanti-finestra" + (sopra ? " sopra" : "")}>${T("Riduci a icona", "M0 5.5h10", () => f()?.minimize())}${T(piena ? "Ripristina" : "Ingrandisci", piena ? "M.5 2.5h7v7h-7zM2.5 2.5v-2h7v7h-2" : "M.5.5h9v9h-9z", () => f()?.toggleMaximize())}${T("Chiudi", "M.5.5l9 9M9.5.5l-9 9", () => f()?.close(), "chiudi")}</div>`;
}
