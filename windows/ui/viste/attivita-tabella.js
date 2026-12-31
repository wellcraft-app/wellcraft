// La tabella di Storico e Misure (DeskTable e DeskSplit in mac/App/DeskStyle.swift) e la pagina alta quanto la finestra che la contiene.
import { html, useRef } from "../terze/preact-htm.js";
import { s } from "../lingua.js";
import { Icona, useLarga } from "../componenti.js";
import { Testata } from "../bacheca.js";

/** Una pagina alta quanto la finestra: scorrono le sue parti. Con `due` parti, sotto gli 860 punti una va sotto l'altra e scorre la pagina. */
export function PaginaPiena({ titolo, luogo, indietro, coda, due, children }) {
  const [d, w] = useLarga();
  return html`<div class=${"foglio semplice pagina-piena area-training" + (indietro ? " con-indietro" : "")}><${Testata} area="training" titolo=${titolo} luogo=${luogo} indietro=${indietro} coda=${coda} /><div ref=${d} class=${"parti-piene" + (due ? " due" : "") + (due && w && w < 860 ? " in-pila" : "")}>${children}</div></div>`;
}
/** colonne: [{ id, titolo, peso, vale(r), testo(r), sub }] · scelte: Set di chiavi · scegli(chiave, aggiunge) · ordine [id, crescente] e ordina(ordine), se si può ordinare. */
export function TabellaScelta({ nome, righe, colonne, scelte, scegli, piu, ordine, ordina, destro, vuota }) {
  const corpo = useRef(), misura = { gridTemplateColumns: colonne.map((x) => `minmax(0, ${x.peso}fr)`).join(" ") }, ultima = [...scelte].at(-1);
  const tasti = (e) => {
    if (e.target !== e.currentTarget) return; const di = { ArrowDown: 1, ArrowUp: -1 }[e.key], i = righe.findIndex((r) => r.id === ultima); if (!righe.length) return;
    const j = e.key === "Home" ? 0 : e.key === "End" ? righe.length - 1 : di ? (i < 0 ? 0 : Math.min(righe.length - 1, Math.max(0, i + di))) : null; if (j === null) return;
    e.preventDefault(); scegli(righe[j].id, piu && e.shiftKey); requestAnimationFrame(() => corpo.current?.querySelector(`[data-riga="${righe[j].id}"]`)?.scrollIntoView({ block: "nearest" }));
  };
  return html`<div class="tabella-scelta" role="grid" tabindex="0" aria-label=${s(nome)} aria-multiselectable=${piu ? "true" : null} aria-activedescendant=${ultima != null ? "riga-tab-" + ultima : null} onKeyDown=${tasti}>
    <div class="capo-tab" role="row" style=${misura}>${colonne.map((x) => { const su = ordine?.[0] === x.id; return html`<span key=${x.id} role="columnheader" aria-sort=${su ? (ordine[1] ? "ascending" : "descending") : null}>${ordina ? html`<button type="button" class=${su ? "su" : ""} title=${s("Ordina")} onClick=${() => ordina([x.id, su ? !ordine[1] : true])}>${s(x.titolo)}${su && html`<${Icona} nome=${ordine[1] ? "su" : "giu"} lato=${15} />`}</button>` : s(x.titolo)}</span>`; })}</div>
    <div class="righe-tab" role="rowgroup" ref=${corpo}>${righe.map((r) => { const su = scelte.has(r.id); return html`<div key=${r.id} id=${"riga-tab-" + r.id} data-riga=${r.id} role="row" aria-selected=${su} class=${su ? "su" : ""} style=${misura} onClick=${(e) => { scegli(r.id, piu && (e.ctrlKey || e.metaKey)); e.currentTarget.closest("[role=grid]").focus({ preventScroll: true }); }} onContextMenu=${destro && ((e) => { e.preventDefault(); destro(r.id); })}>${colonne.map((x) => html`<span key=${x.id} role="gridcell" class=${x.sub ? "sotto-tono" : ""}>${x.testo(r)}</span>`)}</div>`; })}</div>
    ${!righe.length && html`<div class="tabella-vuota">${vuota}</div>`}</div>`;
}
export const inOrdine = (righe, colonne, [id, su]) => { const c = colonne.find((x) => x.id === id); return [...righe].sort((a, b) => { const x = c.vale(a), y = c.vale(b), v = typeof x === "number" ? x - y : String(x).localeCompare(String(y)); return su ? v : -v; }); };
