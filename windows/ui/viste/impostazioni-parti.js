// Le parti di Altro dentro un riquadro (apple/App/MoreComponents.swift con `moreInline`): righe, etichette, note, conferme. I testi arrivano in italiano.
import { html, useEffect, useRef, useContext } from "../terze/preact-htm.js";
import { s, f, italiano } from "../lingua.js";
import { oggi, sposta, ora, dataBreve, n } from "../formati.js";
import { Icona, Glifo, Tasto, Foglio, Posto } from "../componenti.js";
import { useCambio } from "../movimento.js";
import { TILE } from "../griglia.js";

/** Un passo dentro il riquadro: «Indietro» e il titolo (MorePage). */
export const Passo = ({ titolo, indietro, children, piede }) => html`<div class="imp-pagina">${indietro && html`<header class="imp-passo"><button type="button" class="imp-indietro" onClick=${indietro}><${Icona} nome="back" lato=${16} />${s("Indietro")}</button><h3>${s(titolo)}</h3></header>`}${children}${piede && html`<div class="imp-piede">${piede}</div>`}</div>`;
/** Una scheda in un riquadro è un elenco con una linea sopra. `piena`: contenuto libero, senza linee tra le righe. */
export const Lista = ({ piena, stretta, children, classe = "" }) => html`<div class=${`imp-lista${piena ? " piena" : ""}${stretta ? " stretta" : ""} ${classe}`}>${children}</div>`;
export const Etichetta = ({ children }) => html`<h3 class="imp-etichetta">${s(children)}</h3>`;
export const NotaImp = ({ children }) => html`<p class="imp-nota">${typeof children === "string" ? s(children) : children}</p>`;
export const Corpo = ({ children, pieno }) => html`<p class=${"imp-corpo" + (pieno ? " pieno" : "")}>${typeof children === "string" ? s(children) : children}</p>`;
const Dentro = ({ icona, area = "more", titolo, dettaglio, valore, freccia, pericolo }) => html`${icona && html`<${Glifo} nome=${icona} area=${pericolo ? null : area} />`}<span class="nome"><b>${s(titolo)}</b>${dettaglio && html`<small>${s(dettaglio)}</small>`}</span>${valore && html`<small class="valore">${s(valore)}</small>`}${freccia && html`<${Icona} nome="right" lato=${16} />`}`;
/** Una riga che si tocca. Senza `fai` è solo da leggere (MoreInfoRow). */
export const Riga = ({ fai, densa, freccia = true, pericolo, spenta, ...p }) => (fai ? html`<button type="button" class=${`imp-riga${densa ? " densa" : ""}${pericolo ? " pericolo" : ""}`} disabled=${spenta} onClick=${fai}><${Dentro} ...${p} freccia=${freccia} pericolo=${pericolo} /></button>`
  : html`<div class=${"imp-riga" + (densa ? " densa" : "")}><${Dentro} ...${p} /></div>`);
export const Leva = ({ acceso, cambia, etichetta, spenta }) => html`<input type="checkbox" role="switch" checked=${!!acceso} disabled=${spenta} aria-label=${etichetta && s(etichetta)} onChange=${(e) => { const v = e.currentTarget.checked; e.currentTarget.checked = !!acceso; cambia(v); }} />`;
export const RigaLeva = ({ icona, area = "more", titolo, dettaglio, acceso, cambia, spenta, densa, children }) => html`<div class=${"imp-riga" + (densa ? " densa" : "")}><${Dentro} icona=${icona} area=${area} titolo=${titolo} dettaglio=${dettaglio} />${children}<${Leva} acceso=${acceso} cambia=${cambia} etichetta=${titolo} spenta=${spenta} /></div>`;
/** Un pulsante su una riga sua, largo quanto il nome. stile: normale | primario | testo; `pericolo`. */
export const Pulsante = ({ stile = "normale", pericolo, children, ...altro }) => html`<div class="imp-pulsante"><${Tasto} tipo=${stile === "testo" ? "collega" : stile} pericolo=${pericolo} ...${altro}>${children}<//></div>`;
export const Avviso = ({ prima, forte, dopo }) => html`<div class="imp-avviso" role="note"><${Icona} nome="alert" lato=${20} /><p><b>${s(prima)}</b>${forte && html`<b>${s(forte)}</b>`}${s(dopo)}</p></div>`;
export const Affiancate = ({ children, larga = usaLarga() }) => html`<div class=${"imp-colonne" + (larga >= 760 ? " due" : "")}>${children}</div>`;
/** La larghezza del pannello aperto: quella della bacheca meno i margini di un riquadro. */
export const usaLarga = () => { const p = useContext(Posto); return Math.max(0, (p?.piena ?? 900) - TILE.lato * 2); };

/** Una domanda in finestra, come gli `alert` del Mac: il comando che toglie è rosso, Esc annulla. */
export const Chiede = ({ titolo, testo, fatto, no = "Annulla", pericolo = true, spento, fai, chiudi, children }) => html`<${Foglio} titolo=${titolo} nuda classe="imp-domanda" chiudi=${chiudi}><p>${s(testo)}</p>${children}
  <footer class="comandi"><${Tasto} autofocus onClick=${chiudi}>${s(no)}<//><${Tasto} tipo=${pericolo ? "normale" : "primario"} pericolo=${pericolo} disabled=${spento} onClick=${() => { chiudi(); fai(); }}>${s(fatto)}<//></footer><//>`;

/** Il contenuto di un riquadro che cambia schermata: quella nuova entra in dissolvenza (DeskMotion.swap). */
export function Scambia({ chi, ritmo = "apre", classe = "", children }) {
  const d = useRef(); useCambio(d, chi, ritmo);
  return html`<div ref=${d} class=${classe}>${children}</div>`;
}

/** «Oggi, 17:05» · «Ieri, 18:40» · «4 dic, 11:02» (MoreFmt.when). */
export const quando = (at) => { const g = String(at ?? "").slice(0, 10), t = ora(at); return g === oggi() ? f("Oggi, %@", t) : g === sposta(oggi(), -1) ? f("Ieri, %@", t) : `${dataBreve(g)}, ${t}`; };
/** Come ByteCountFormatter: decimale, KB senza cifre, MB con una, GB con due. */
export function peso(b, zero) {
  if (!b && zero) return zero; if (b < 1024) return `${b} B`;
  return b < 999.5e3 ? `${n(b / 1e3, 0)} KB` : b < 999.95e6 ? `${n(b / 1e6, 1)} MB` : `${n(b / 1e9, 2)} GB`;
}
export async function copia(testo) { try { await navigator.clipboard.writeText(testo); return true; } catch { return false; } }
export const sito = (it, en) => (italiano ? it : en);
