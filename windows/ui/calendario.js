// Un mese da cui scegliere un giorno (il `DatePicker` grafico del Mac). Con le frecce ci si sposta fra i giorni, Invio sceglie.
//   <${Calendario} giorno="2026-12-04" scegli=${(d) => …} fine=${oggi()} />     `fine`: l'ultimo giorno che si può scegliere
import { html, useEffect, useRef, useState } from "./terze/preact-htm.js";
import { s, iniziali } from "./lingua.js";
import { oggi, daIso, sposta, spostaMesi, dataLunga, formatta, maiuscola } from "./formati.js";
import { Icona } from "./componenti.js";

export function Calendario({ giorno, scegli, chiudi, fine }) {
  const [qui, setQui] = useState(giorno), d = useRef(), primo = qui.slice(0, 8) + "01", via = daIso(primo), quanti = new Date(via.getFullYear(), via.getMonth() + 1, 0).getDate(), vuoti = (via.getDay() + 6) % 7;
  useEffect(() => { d.current.querySelector(".qui")?.focus({ preventScroll: true }); }, [qui]);
  const vai = (x) => setQui(fine && x > fine ? fine : x), frecce = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 };
  const tasti = (e) => { if (e.key === "Escape" && chiudi) { e.preventDefault(); e.stopPropagation(); chiudi(); } else if (frecce[e.key]) { e.preventDefault(); vai(sposta(qui, frecce[e.key])); } else if (e.key === "PageUp" || e.key === "PageDown") { e.preventDefault(); vai(spostaMesi(qui, e.key === "PageUp" ? -1 : 1)); } };
  const freccia = (icona, testo, x, spento) => html`<button type="button" class="tasto tondo" aria-label=${s(testo)} title=${s(testo)} disabled=${spento} onClick=${() => vai(x)}><${Icona} nome=${icona} lato=${15} /></button>`;
  return html`<div class="calendario-mese" ref=${d} role="group" aria-label=${s("Scegli un giorno")} onKeyDown=${tasti}><header><b>${maiuscola(formatta(via, { month: "long", year: "numeric" }))}</b>${freccia("left", "Mese precedente", spostaMesi(primo, -1))}${freccia("right", "Mese successivo", spostaMesi(primo, 1), fine && spostaMesi(primo, 1) > fine)}</header>
    <div>${iniziali.map((x) => html`<small aria-hidden="true">${x}</small>`)}${vuoti > 0 && html`<span style=${{ gridColumn: `span ${vuoti}` }} />`}${Array.from({ length: quanti }, (_, i) => { const x = sposta(primo, i); return html`<button type="button" key=${x} class=${`${x === giorno ? "su" : ""}${x === oggi() ? " oggi" : ""}${x === qui ? " qui" : ""}`} tabindex=${x === qui ? 0 : -1} disabled=${fine && x > fine} aria-pressed=${x === giorno} aria-label=${dataLunga(x)} onClick=${() => scegli(x)}>${i + 1}</button>`; })}</div></div>`;
}
