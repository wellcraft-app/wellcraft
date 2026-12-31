// I riquadri del Diario che stanno anche in Oggi, e «Rileggi» (mac/App/MacJournalTiles.swift). Registrano e mostrano: nessun anello, voto, soglia o commento.
import { rileggeIA } from "../assistente.js";
import { html, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, ricordo, notifica } from "../nucleo.js";
import { s } from "../lingua.js";
import { oggi } from "../formati.js";
import { Icona, Riquadro, Segmenti, Tasto, Vuoto, MenuTasto } from "../componenti.js";
import { SCALE, sonnoDi } from "./checkin.js";
import { PRATICHE, SCRIVERE, giornoLetto, detta } from "./diario-parole.js";
import { Campanella, PassoGiorno, TempoPerTe, PERIODI, periodo, DURATE, giorniFino, Linee, ChiaveLinea, letturaGiorno, gira } from "./diario-parti.js";

export function TempoRiquadro({ c }) {
  const quale = periodo();
  return html`<${Riquadro} icona="week" titolo="Tempo per te" area="mind" coda=${html`<${Segmenti} voci=${PERIODI} scelta=${quale} nome="Periodo" cambia=${(v) => { ricordo.scrivi("mind.time.span", v); notifica(); }} />`}><${TempoPerTe} c=${c} quale=${quale} /><//>`;
}
/** Le cinque voci, ognuna col suo promemoria. `dettaglio`: anche la domanda con cui si apre. */
export function RigheScrivi({ dettaglio, scrivi }) {
  const domande = dettaglio ? get("mind.prompts")?.prompts ?? [] : [];
  return html`<ul class=${"scrivi-righe" + (dettaglio ? " con-domanda" : "")}>${SCRIVERE.map((p) => { const [titolo, chiave, , icona] = PRATICHE[p], q = domande.find((x) => x.key === chiave)?.text; return html`<li key=${p}><button type="button" aria-label=${s(titolo)} onClick=${() => scrivi(chiave)}><${Icona} nome=${icona} lato=${20} /><span><b>${s(titolo)}</b>${q && html`<small class="taglia" style=${{ WebkitLineClamp: 2 }}>${s(q)}</small>`}</span></button><${Campanella} pratica=${p} /></li>`; })}</ul>`;
}
export const ScriviRiquadro = ({ c, scrivi }) => html`<${Riquadro} icona="pencil" titolo="Scrivi" area="mind"><${RigheScrivi} dettaglio=${c.span === "large"} scrivi=${scrivi} /><//>`;

/** Le ultime cose scritte nel giorno scelto. L'elenco intero, con «Elimina», è nel foglio del giorno. */
export function RileggiRiquadro({ c, giorno, vai, apri, tutto, cerca }) {
  const { voci } = giornoLetto(giorno), largo = c.dentro > 480, colonne = largo ? 2 : 1, quante = Math.max(1, c.righe(40, largo ? 28 : 62)) * colonne, di = (...t) => (voci ?? []).filter((v) => t.includes(v.tipo));
  const l = [...di("voce", "checkin").reverse(), ...di("riflessione"), ...di("sonno")].slice(0, quante), passo = html`<${PassoGiorno} giorno=${giorno} vai=${vai} />`;
  return html`<${Riquadro} icona="doc" titolo="Rileggi" area="mind" azione=${["Cerca", "Cerca", cerca]} coda=${largo && html`<span class="passo-in-testata">${passo}</span>`}><div class="rileggi">${!largo && html`<div class="passo-sotto">${passo}</div>`}
    ${voci && !l.length && html`<p class="sub">${s(giorno === oggi() ? "Oggi non c’è ancora niente." : "In questo giorno non hai scritto.")}</p>`}
    <ul style=${{ gridTemplateColumns: `repeat(${colonne}, minmax(0, 1fr))` }}>${l.map((v) => html`<li key=${v.id}><button type="button" aria-label=${`${s("Apri")}, ${detta(v)}`} onClick=${() => (v.tipo === "voce" ? apri(v.riga) : tutto())}><b>${v.testo.split(/\n+/).join(" ")}</b><small>${[v.che, v.ora].filter(Boolean).join(" · ")}</small></button></li>`)}</ul>
    <span class="spazio" /><div class="fila-rileggi"><${Tasto} tipo="collega" onClick=${tutto}>Apri il giorno<//>${rileggeIA() && html`<${Tasto} tipo="collega" onClick=${rileggeIA()}>Rileggi con la tua IA<//>`}</div></div><//>`;
}

/** Una linea per domanda nel periodo scelto. Dove manca la risposta la linea si interrompe. */
export function RisposteRiquadro({ c }) {
  const [quanti, setQuanti] = useState(28), [accese, setAccese] = useState(["mood", "stress"]), [puntato, punta] = useState(null), giorni = giorniFino(quanti), largo = c.dentro > 480;
  const r = get("mind.checkin.list", { from: giorni[0], to: giorni.at(-1), limit: 92 }), righe = new Map((r?.checkins ?? []).map((x) => [x.date, x])), cambia = (v) => { punta(null); setQuanti(v); };
  const lettura = () => { const t = letturaGiorno(puntato, righe, accese, sonnoDi(puntato)?.minutes); return t.length * 6.7 <= c.dentro ? t : letturaGiorno(puntato, righe, accese, null); };
  return html`<${Riquadro} icona="week" titolo="I tuoi check-in" area="mind" coda=${largo ? html`<${Segmenti} voci=${DURATE} scelta=${quanti} cambia=${cambia} nome="Periodo" />` : html`<${MenuTasto} classe="tasto collega" destra etichetta="Periodo" testo=${DURATE.find(([k]) => k === quanti)[1]} voci=${DURATE.map(([k, t]) => ({ testo: t, fai: () => cambia(k) }))} />`}>
    ${r && (!righe.size ? html`<${Vuoto}>In questo periodo non ci sono check-in. Quando ne salvi uno, le risposte compaiono qui.<//>` : html`<div class="risposte-linee"><${Linee} righe=${righe} giorni=${giorni} accese=${accese} puntato=${puntato} punta=${punta} tacche=${c.alto ? [1, 2, 3, 4, 5] : [1, 3, 5]} margini=${[10, 18]} segno=${quanti > 28 ? 14 : c.alto ? 44 : 26} sigla=${12} nome="I tuoi check-in" />
      <div class="sotto-linee">${puntato ? html`<small>${lettura()}</small>` : html`<${Chiavi} accese=${accese} gira=${(k) => setAccese(gira(accese, k))} />`}</div></div>`)}<//>`;
}
/** Le domande in fila; se non ci stanno, un menu. */
function Chiavi({ accese, gira }) {
  const d = useRef(), [ci, setCi] = useState(true);
  useLayoutEffect(() => { const m = () => setCi(d.current.querySelector(".chiavi").scrollWidth <= d.current.clientWidth + 1), o = new ResizeObserver(m); m(); o.observe(d.current); return () => o.disconnect(); }, []);
  return html`<div class="posto-chiavi" ref=${d}><div class="chiavi" inert=${!ci} style=${ci ? null : { visibility: "hidden", position: "absolute" }}>${SCALE.map(([k, t]) => { const su = accese.includes(k); return html`<button type="button" key=${k} class=${`linea-${k}${su ? " su" : ""}`} aria-pressed=${su} title=${s(su ? "Nascondi la linea" : "Mostra la linea")} onClick=${() => gira(k)}><${ChiaveLinea} k=${k} larga=${20} /><span>${s(t)}</span></button>`; })}</div>
    ${!ci && html`<${MenuTasto} classe="tasto collega" testo="Scegli le linee" voci=${SCALE.map(([k, t]) => ({ testo: t, scelto: accese.includes(k), fai: () => gira(k) }))} />`}</div>`;
}
