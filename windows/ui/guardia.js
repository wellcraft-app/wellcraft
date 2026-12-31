// Attesa ed errore di lettura, per ogni riquadro e ogni pagina. Senza, un archivio che non risponde sembrerebbe «0 ml» con i comandi accesi.
// Finché le prime letture non sono arrivate il contenuto non si vede; se una fallisce, al suo posto c'è l'errore con «Riprova».
// Chi mostra l'errore per conto suo usa `erroreDi`: quella lettura qui non conta. Un valore rifiutato mentre si scrive non è un errore di lettura.
import { html, options, useLayoutEffect, useReducer, useRef } from "./terze/preact-htm.js";
import { alLeggere, aggiorna } from "./nucleo.js";
import { s } from "./lingua.js";
import { Icona, Tasto } from "./componenti.js";

let chi = null;
const prima = options.__r, dopo = options.diffed;
options.__r = (v) => { chi = v; prima?.(v); };
options.diffed = (v) => { chi = null; dopo?.(v); };
alLeggere((voce, trattata) => { for (let v = chi; v; v = v.__) if (v.__c?.guardia) { (trattata ? v.__c.guardia.trattate : v.__c.guardia.lette).add(voce); return; } });

const ROTTE = new Set(["store", "core", "migration"]);
export function Guardia({ titolo, children }) {
  const [, rifai] = useReducer((x) => x + 1, 0), io = useRef(null), segno = useRef();
  io.current ??= { lette: new Set(), trattate: new Set(), figli: null, pronta: false, stato: "attende" }; const g = io.current;
  if (chi?.__c) chi.__c.guardia = g;
  if (g.figli !== children) { g.figli = children; g.lette.clear(); g.trattate.clear(); }
  useLayoutEffect(() => {
    const l = [...g.lette], rotta = l.some((v) => v.errore && ROTTE.has(v.errore.code) && !g.trattate.has(v));
    if (l.every((v) => v.pronta)) g.pronta = true;
    const stato = rotta ? "guasta" : g.pronta ? "" : "attende", box = segno.current.parentElement;
    box.classList.toggle("guasta", stato === "guasta"); box.classList.toggle("attende", stato === "attende");
    if (stato !== g.stato) { g.stato = stato; rifai(); }
  });
  return html`${children}<div ref=${segno} class="esito-lettura" hidden=${g.stato !== "guasta"} role=${g.stato === "guasta" ? "alert" : null}>${g.stato === "guasta" && html`<${Icona} nome="alert" lato=${20} /><div>${titolo && html`<b>${titolo}</b>`}<p>${s("Non riesco a leggere i dati")}</p><${Tasto} onClick=${aggiorna}>Riprova<//></div>`}</div>`;
}
