// Ciò che serve alle pagine di Nutrizione alte quanto la finestra: elenchi e tabelle che scorrono dentro il loro pannello (DeskSplit, deskList, DeskTable in mac/App/DeskStyle.swift).
import { html, useRef } from "../terze/preact-htm.js";
import { titoloDi, ritorno, inSchede } from "../nav.js";
import { s, f } from "../lingua.js";
import { scritto, numero } from "../formati.js";
import { Icona, Scegli, useLarga } from "../componenti.js";
import { Testata } from "../bacheca.js";

/** `parti`: «due» affianca elenco e dettaglio; sotto 860 px uno va sotto l'altro e scorre la pagina. Con il testo molto ingrandito (sotto 600 px) scorre la pagina anche quando la parte è una. */
export function PaginaAlta({ vista, coda, classe = "", children }) {
  const [d, w] = useLarga(), giu = w > 0 && w < (classe.includes("due") ? 860 : 600);
  return html`<div class=${"foglio semplice area-nutrition pagina-alta" + (giu ? " in-giu" : "")}><${Testata} area="nutrition" titolo=${titoloDi(vista)} luogo=${inSchede(vista) ? "nutrition" : null} indietro=${ritorno(vista)} coda=${coda} /><div ref=${d} class=${"parti-alte " + classe}>${children}</div></div>`;
}
/** Mentre arriva la risposta nuova resta quella di prima: scrivendo nella ricerca l'elenco non lampeggia. */
export const useUltimo = (v) => { const r = useRef(v); if (v !== undefined) r.current = v; return r.current; };

const passo = (e, righe, chiave, ultima, scegli) => {
  const di = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!di || !righe.length || e.target !== e.currentTarget) return;
  e.preventDefault(); const i = righe.findIndex((r) => chiave(r) === ultima), j = i < 0 ? 0 : Math.min(righe.length - 1, Math.max(0, i + di)), k = chiave(righe[j]);
  scegli(k); requestAnimationFrame(() => e.target.querySelector(`[data-k="${CSS.escape(String(k))}"]`)?.scrollIntoView({ block: "nearest" }));
};
/** Elenco con una riga scelta (List + deskSelected). `disegna(riga, scelta)` dà il contenuto. */
export const Elenco = ({ nome, righe, chiave = (r) => r.id, scelta, scegli, disegna, vuoto }) => html`<div class="pannello-elenco"><ul class="elenco-alto" role="listbox" tabindex="0" aria-label=${s(nome)} aria-activedescendant=${scelta != null ? "riga-" + scelta : null} onKeyDown=${(e) => passo(e, righe, chiave, scelta, scegli)}>${righe.map((r) => { const k = chiave(r), su = k === scelta;
  return html`<li key=${k} id=${"riga-" + k} data-k=${k} role="option" aria-selected=${su} class=${su ? "su" : ""} onClick=${(e) => { scegli(k); e.currentTarget.parentElement.focus({ preventScroll: true }); }}>${disegna(r, su)}</li>`; })}</ul>${!righe.length && vuoto}</div>`;

/** Tabella ordinabile a colonne in proporzione. colonne: [{ id, titolo, peso, vale(r), testo(r), sub }] · ordine: [id, crescente]. Le colonne `seLargo` lasciano il posto alle altre quando lo spazio non basta. */
export function TabellaPiena({ nome, righe, colonne, chiave = (r) => r.id, scelta, scegli, ordine, setOrdine, vuoto, alta }) {
  const [d, w] = useLarga(), stretta = w > 0 && w < 440, c = ordine && colonne.find((x) => x.id === ordine[0]); if (stretta) colonne = colonne.filter((x) => !x.seLargo);
  const misura = { gridTemplateColumns: colonne.map((x) => `minmax(${stretta ? "42px" : 0}, ${x.peso}fr)`).join(" ") };
  const lista = c ? [...righe].sort((a, b) => { const x = c.vale(a), y = c.vale(b), v = typeof x === "number" ? x - y : String(x).localeCompare(String(y)); return ordine[1] ? v : -v; }) : righe;
  return html`<div class="pannello-tabella" ref=${d} style=${alta ? { maxHeight: alta + "px" } : null}><div class="tabella-alta" role="grid" aria-label=${s(nome)} tabindex=${scegli ? 0 : null} onKeyDown=${scegli && ((e) => passo(e, lista, chiave, scelta, scegli))}>
    <div class="capo" role="row" style=${misura}>${colonne.map((x) => { const su = ordine?.[0] === x.id; return html`<span key=${x.id} role="columnheader" class=${su ? "su" : ""} aria-sort=${su ? (ordine[1] ? "ascending" : "descending") : null}>${setOrdine && x.vale ? html`<button type="button" onClick=${() => setOrdine([x.id, su ? !ordine[1] : true])}>${s(x.titolo)}${su && html`<${Icona} nome=${ordine[1] ? "su" : "giu"} lato=${15} />`}</button>` : s(x.titolo)}</span>`; })}</div>
    ${lista.map((r) => { const k = chiave(r), su = scegli && k === scelta; return html`<div key=${k} data-k=${k} role="row" aria-selected=${scegli ? !!su : null} class=${"linea-tabella" + (su ? " su" : "")} style=${misura} onClick=${scegli && ((e) => { scegli(k); e.currentTarget.parentElement.focus({ preventScroll: true }); })}>${colonne.map((x) => html`<span key=${x.id} role="gridcell" class=${x.sub ? "sotto" : ""}>${x.testo(r)}</span>`)}</div>`; })}</div>${!righe.length && vuoto}</div>`;
}
/** Un posto vuoto al centro di ciò che lo contiene (MacEmptyState). */
export const Niente = ({ icona, titolo, testo, children }) => html`<div class="nut-niente"><${Scegli} icona=${icona} titolo=${titolo}>${testo}<//>${children}</div>`;

/** Un numero in un campo: si tiene il testo, così la virgola si può scrivere; `era` conserva le cifre di chi non l'ha toccato. */
export const cifra = (v, cifre = 2) => ({ testo: scritto(v ?? 0, cifre), era: v ?? 0, cifre });
/** Il numero, 0 se il campo è vuoto, null se non si capisce. */
export const vale = (c) => (c.testo.trim() === "" ? 0 : numero(c.testo, c.era, c.cifre));
export const Cifra = ({ c, cambia, nome, largo = 80, male, ...altro }) => html`<input type="text" inputmode="decimal" class="destra" style=${{ width: largo + "px" }} aria-label=${s(nome)} aria-invalid=${male || vale({ ...c, testo: c.testo.replace("−", "-") }) === null ? "true" : null} value=${c.testo} onFocus=${(e) => e.currentTarget.select()} onInput=${(e) => cambia({ ...c, testo: e.currentTarget.value })} ...${altro} />`;

/** Ciò che ha scritto la IA collegata si vede (apple/App/AIMark.swift). */
export const Firma = ({ da }) => (da ? html`<small class="firma-ia" title=${f("Scritto da %@ tramite il collegamento.", da)} aria-label=${f("Scritto dalla tua IA, %@.", da)}>${s("Scritto dalla tua IA")}</small>` : null);
/** Invio in un campo vale il pulsante principale. */
export const conInvio = (fai) => (e) => { if (e.key === "Enter" && e.target.tagName === "INPUT" && !e.isComposing) { e.preventDefault(); fai(); } };
