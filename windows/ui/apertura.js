// Riquadri che si aprono sul posto (mac/App/DeskUnfold.swift). In tutta l'app ne è aperto uno solo; gli strati in più sono passaggi dentro
// lo stesso riquadro (un elenco, poi una voce). Con modifiche non salvate decide la persona.
//   <${Apribile} aperto=${voce} titolo="…" chiudi=${() => set(null)} pannello=${(voce) => html`…`}>contenuto<//>
//     `grande` (predefinito): prende tutta la riga · `dentro`: il contenuto diventa il modulo · `sotto`: si apre sotto la riga · `invece`: al posto del contenuto
//     `nudo`: il pannello ha già i margini di un riquadro. Fuori da una bacheca diventa una finestra sopra la pagina.
//   useBozza(valore, pronta)   chiudendo chiede, se il valore è cambiato da quando era pronto
//   useNonSalvato(vero)        lo stesso, quando il modulo sa già che cosa è salvato
//   useDomandaQui(vero, testo) lo stesso con parole proprie: torna la domanda da mettere sopra ciò che c'è, senza cambiarne l'altezza (deskUnsavedHere)
//   useProtetta(vero)          lo stesso per ciò che si scrive in una pagina, fuori da un riquadro: torna la domanda da disegnare. Chi cambia scelta passa da `lascia`
//   useChiudi()                la funzione che chiude il pannello in cui ci si trova, senza chiedere: dopo un salvataggio, o con «Annulla»
//   useEsci()                  per i tasti «Chiudi»: come Esc, con modifiche non salvate chiede
import { html, createContext, useContext, useEffect, useLayoutEffect, useRef, useState } from "./terze/preact-htm.js";
import { notifica } from "./nucleo.js";
import { s } from "./lingua.js";
import { useTrapasso, porta } from "./movimento.js";
import { chiediPrimaDiChiudere } from "./chiusura.js";

export const Posto = createContext(null);      // { pagina, tile, larga, piena } messo dalla bacheca
export const Pannello = createContext(null);   // { gettone, chiudi, esci, imbottito }

let conta = 0, strati = [], domanda = null, protetta = null;
const bozze = new Set(), parole = new Map();
export const apertura = {
  get strati() { return strati; },
  get domanda() { return domanda; },
  inCima: (pagina) => { const l = strati.findLast((x) => !x.riga); return l && l.pagina === pagina ? { ...l, grande: strati.some((x) => x.grande && !x.riga) } : null; },
  mostra: (g) => strati.some((x) => x.gettone === g),
  apri(l) {
    if (this.mostra(l.gettone)) return;
    const primo = strati[0], entra = () => { strati = [...strati, l]; notifica(); };
    if (primo && (primo.pagina !== l.pagina || primo.tile !== l.tile)) this.lascia(entra, l.chiudi, true); else entra();
  },
  /** Il riquadro si è chiuso da sé, per esempio dopo un salvataggio. */
  chiuso(g) {
    const i = strati.findIndex((x) => x.gettone === g);
    if (i < 0) return;
    const via = strati.slice(i);
    strati = strati.slice(0, i);
    via.forEach((x) => bozze.delete(x.gettone));
    if (domanda && via.some((x) => x.gettone === domanda.gettone)) domanda = null;
    via.reverse().forEach((x) => { if (x.gettone !== g) x.chiudi(); });
    notifica();
  },
  /** Prima di andare altrove: con modifiche non salvate si chiede, altrimenti si chiude e si va. */
  lascia(poi, resta = () => {}, qui = false) {   // `qui`: si apre un altro riquadro, la pagina resta
    const l = strati.findLast((x) => bozze.has(x.gettone));
    if (l) chiedi({ gettone: l.gettone, via: () => { solo(l); this.lascia(poi, resta, qui); }, resta }); else if (protetta && !qui) chiedi({ gettone: protetta, via: () => { tutti(); poi(); }, resta }); else { tutti(); poi(); }
  },
  indietro(g) {
    const l = strati.find((x) => x.gettone === g);
    if (!l) return;
    if (domanda) return this.tieni();
    // Anche ciò che si scrive in un passaggio più interno: chiudendo questo si perderebbe.
    const b = strati.slice(strati.indexOf(l)).findLast((x) => bozze.has(x.gettone));
    if (b) chiedi({ gettone: b.gettone, via: () => { if (b !== l) solo(b); this.indietro(g); }, resta: () => {} }); else l.chiudi();
  },
  tieni() { const d = domanda; domanda = null; d?.resta(); notifica(); },
  scarta() { const d = domanda; domanda = null; if (d) bozze.delete(d.gettone); d?.via(); notifica(); },
  bozza(g, si) { if (si) bozze.add(g); else bozze.delete(g); },
};
function chiedi(d) { domanda?.resta(); domanda = d; notifica(); }
/** Scartato uno, si chiude solo quello con i suoi passaggi interni: di ciò che è scritto negli altri si chiede ancora. */
function solo(l) { apertura.chiuso(l.gettone); l.chiudi(); }
function tutti() { const p = strati[0]; if (p) { apertura.chiuso(p.gettone); p.chiudi(); } }

const uguali = (a, b) => JSON.stringify(a) === JSON.stringify(b);
export const useChiudi = () => useContext(Pannello)?.chiudi ?? (() => {});
export const useEsci = () => { const p = useContext(Pannello); return p?.esci ?? p?.chiudi ?? (() => {}); };
/** Anche chiudere la finestra del programma passa da qui: vale per ogni modulo, dentro o fuori da un riquadro. */
const useChiedeChiudendo = (si) => useEffect(() => (si ? chiediPrimaDiChiudere(() => true) : undefined), [!!si]);
export function useNonSalvato(si) { const g = useContext(Pannello)?.gettone; useEffect(() => { if (g) apertura.bozza(g, !!si); }, [g, !!si]); useChiedeChiudendo(si); }
export function useProtetta(si) {
  const [g] = useState(() => "pagina-" + ++conta), qui = useRef(), chiede = domanda?.gettone === g; useChiedeChiudendo(si);
  useEffect(() => { if (!si) return; protetta = g; return () => { if (protetta === g) protetta = null; if (domanda?.gettone === g) apertura.tieni(); }; }, [si]);
  useEffect(() => { if (chiede) porta(qui.current, "vicino"); }, [chiede]);
  return chiede && html`<div ref=${qui}><${Domanda} /></div>`;
}
export function useBozza(valore, pronta = true) {
  const primo = useRef(), testo = JSON.stringify(valore);
  useEffect(() => { if (pronta && primo.current === undefined) primo.current = valore; }, [pronta, testo]);
  useNonSalvato(primo.current !== undefined && !uguali(primo.current, valore));
}

export function Apribile({ aperto, titolo = "", chiudi, pannello, children, dentro, minimo = 270, sotto, invece, nudo, classe = "" }) {
  const posto = useContext(Posto), padre = useContext(Pannello), [gettone] = useState(() => ++conta), torna = useRef(null);
  const ce = aperto !== null && aperto !== undefined && aperto !== false, k = ce ? (typeof aperto === "object" ? JSON.stringify(aperto.id ?? aperto) : String(aperto)) : null;
  const riga = sotto || invece, foglio = !posto && !riga && !padre, chiudiOra = useRef(chiudi);
  chiudiOra.current = chiudi;
  useLayoutEffect(() => {
    if (foglio) return;
    if (!ce) { apertura.chiuso(gettone); return; }
    if (!apertura.mostra(gettone)) torna.current = document.activeElement;
    const mio = riga && !padre ? { pagina: "riga-" + gettone, tile: "", riga: true } : { pagina: posto?.pagina, tile: posto?.tile, riga: !!riga, grande: !riga && (!dentro || (posto?.larga ?? 0) < minimo) };
    apertura.apri({ gettone, titolo, chiudi: () => chiudiOra.current(), ...mio });
  }, [k]);
  useEffect(() => () => { if (!foglio) apertura.chiuso(gettone); }, []);
  // Chiudendo, la tastiera torna sul comando che aveva aperto.
  useEffect(() => { if (!ce && torna.current?.isConnected) { torna.current.focus?.({ preventScroll: true }); torna.current = null; } }, [ce]);
  const su = !foglio && ce && apertura.mostra(gettone), qui = useRef();
  // Nel riquadro le due metà si scambiano: 0,22 s aprendo, 0,42 s chiudendo, quanto il riquadro impiega a stringersi (`DeskMotion.swap(_:)`).
  useTrapasso(() => (riga ? null : qui.current), su, su ? "apre" : "chiude", { sfuma: ":scope > .prima:not([hidden]), :scope > .aperto" });
  if (foglio) return html`${children}${ce && html`<${Foglio} titolo=${titolo} chiudi=${chiudi} gettone=${gettone}>${pannello(aperto)}<//>`}`;
  const imbottito = padre?.imbottito;
  const corpo = su && html`<${Aperto} key=${"p" + k} gettone=${gettone} titolo=${titolo} chiudi=${() => chiudiOra.current()} classe=${riga ? "sotto" : nudo || imbottito ? "" : "imbottito"} imbottito=${riga ? false : imbottito || !nudo}>${pannello(aperto)}<//>`;
  return html`<div ref=${qui} class=${`apribile ${classe}${su && !sotto ? " su" : ""}`}><div class="prima" hidden=${su && !sotto}>${children}</div>${corpo}</div>`;
}

function primoCampo(d) {
  if (!d || d.contains(document.activeElement)) return;
  const c = d.querySelector("[autofocus], input:not([type=checkbox]):not([type=radio]):not([type=file]):not(:disabled), textarea:not(:disabled)");
  (c ?? d).focus({ preventScroll: true });
}
function Aperto({ gettone, titolo, chiudi, classe, imbottito, children }) {
  const d = useRef(), bacheca = useContext(Posto) && classe !== "sotto";   // in una bacheca è lei a portarlo in vista
  useEffect(() => {
    const t = setTimeout(() => { primoCampo(d.current); 
      // Il Mac non sposta la pagina: qui solo se il pannello si è aperto dove non si vede.
      const r = d.current?.getBoundingClientRect(); if (!bacheca && r && (r.top > innerHeight - 80 || r.bottom < 80)) porta(d.current, "vicino", "unfold"); }, 90);
    return () => clearTimeout(t);
  }, []);
  useTrapasso(() => d.current, domanda?.gettone === gettone, "fade", { sfuma: ":scope > .domanda, .domanda-qui", soloEsce: true });
  // In un modulo lungo la domanda compare in fondo: senza portarla in vista «Chiudi» sembra non fare niente.
  const chiede = domanda?.gettone === gettone; useEffect(() => { if (chiede) porta(d.current?.querySelector(":scope > .domanda, .domanda-qui"), "vicino"); }, [chiede]);
  const esc = (e) => { if (e.key === "Escape" && !e.defaultPrevented && apertura.strati.at(-1)?.gettone === gettone) { e.preventDefault(); e.stopPropagation(); apertura.indietro(gettone); } };
  return html`<${Pannello.Provider} value=${{ gettone, chiudi, esci: () => apertura.indietro(gettone), imbottito }}><div ref=${d} class=${"aperto " + classe} tabindex="-1" role="group" aria-label=${s(titolo)} onKeyDown=${esc}>
    ${children}${domanda?.gettone === gettone && !parole.has(gettone) && html`<${Domanda} />`}</div><//>`;
}
/** `false` finché nessuno chiede; poi la domanda, da disegnare dentro un elemento con la classe `chiede-qui` quando è vera. */
export function useDomandaQui(si, testo) {
  const g = useContext(Pannello)?.gettone;
  useNonSalvato(si);
  useEffect(() => { if (!g) return; if (si) parole.set(g, testo); else parole.delete(g); return () => parole.delete(g); }, [g, !!si, testo]);
  return g && domanda?.gettone === g ? html`<div class="domanda-qui" role="alertdialog" aria-label=${testo}><b>${testo}</b><span><button type="button" class="tasto normale" autofocus onClick=${() => apertura.tieni()}>${s("Continua")}</button><button type="button" class="tasto normale pericolo" onClick=${() => apertura.scarta()}>${s("Scarta")}</button></span></div>` : false;
}
const Domanda = () => html`<div class="domanda" role="alertdialog" aria-label=${s("Hai modifiche non salvate.")}><b>${s("Hai modifiche non salvate.")}</b>
  <span><button type="button" class="tasto" autofocus onClick=${() => apertura.tieni()}>${s("Continua a scrivere")}</button><button type="button" class="tasto pericolo" onClick=${() => apertura.scarta()}>${s("Scarta")}</button></span></div>`;
// Esc funziona anche se il fuoco è altrove nella pagina.
addEventListener("keydown", (e) => { if (e.key === "Escape" && !e.defaultPrevented && strati.length && !document.querySelector("dialog[open]")) { e.preventDefault(); apertura.indietro(strati.at(-1).gettone); } });

/** Finestra sopra la pagina: <dialog> tiene il fuoco dentro e si chiude con Esc. */
export function Foglio({ titolo, chiudi, children, largo, senzaTesta, nuda, classe = "" }) {
  const d = useRef(), [mio] = useState(() => -++conta), [chiede, setChiede] = useState(false);
  useEffect(() => { d.current.showModal(); primoCampo(d.current); return () => bozze.delete(mio); }, []);
  useEffect(() => { if (chiede) porta(d.current?.querySelector(":scope > .domanda"), "vicino"); }, [chiede]);
  // Con la domanda a schermo, un'altra X vale «Continua a scrivere»: si scarta solo con il suo tasto.
  const via = () => (chiede ? setChiede(false) : bozze.has(mio) ? setChiede(true) : chiudi());
  return html`<dialog ref=${d} class=${`${largo ? "largo " : ""}${classe}`} aria-label=${s(titolo)} onCancel=${(e) => { e.preventDefault(); via(); }}>
    <${Posto.Provider} value=${null}><${Pannello.Provider} value=${{ gettone: mio, chiudi, esci: via, imbottito: true }}>
    ${!senzaTesta && html`<header><h2>${s(titolo)}</h2>${!nuda && html`<button type="button" class="tasto tondo" aria-label=${s("Chiudi")} title=${s("Chiudi")} onClick=${via}>✕</button>`}</header>`}
    ${children}
    ${chiede && html`<div class="domanda" role="alertdialog"><b>${s("Hai modifiche non salvate.")}</b><span><button type="button" class="tasto" autofocus onClick=${() => setChiede(false)}>${s("Continua a scrivere")}</button><button type="button" class="tasto pericolo" onClick=${chiudi}>${s("Scarta")}</button></span></div>`}
    <//><//></dialog>`;
}
