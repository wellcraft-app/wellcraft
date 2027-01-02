// Mattoni dell'interfaccia: gli stessi di mac/App/DeskStyle.swift e MacKit.swift. I testi arrivano in italiano e si traducono qui (`s`).
import { html, useEffect, useLayoutEffect, useRef, useState, useContext } from "./terze/preact-htm.js";
import { ICONE } from "./icone.js";
import { s, f } from "./lingua.js";
import { n } from "./formati.js";
import { Posto, Pannello } from "./apertura.js";
import { useDisegno } from "./movimento.js";
import { Nuvola } from "./nuvola.js";
import { Colonne } from "./colonne.js";
export { Foglio, Apribile, useChiudi, useEsci, useBozza, useNonSalvato, useDomandaQui } from "./apertura.js";

export const AREE = {
  today: ["Oggi", "calendar"], training: ["Allenamento", "train"], nutrition: ["Nutrizione", "food"], health: ["Salute", "health"], mind: ["Diario", "mind"], more: ["Impostazioni", "gear"],
};
/** Icona di linea. Il contenuto viene solo da icone.js, generato dal repository: mai da dati della persona. */
export const Icona = ({ nome, lato = 20 }) => html`<svg class="icona" width=${lato} height=${lato} viewBox="0 0 24 24" aria-hidden="true" dangerouslySetInnerHTML=${{ __html: ICONE[nome] ?? "" }} />`;
export const Glifo = ({ nome, area, lato = 32 }) => html`<span class=${"glifo" + (area ? " area-" + area : "")} style=${{ width: lato + "px", height: lato + "px" }}><${Icona} nome=${nome} lato=${Math.round(lato * 0.58)} /></span>`;
export const Logo = ({ largo = 27 }) => html`<svg width=${largo} height=${largo * 0.7} viewBox="0 0 994 495" aria-hidden="true" class="logo">
  <defs><linearGradient id="sfumatura"><stop offset="0" stop-color="#00C4F0"/><stop offset=".272" stop-color="#00C6EE"/><stop offset=".468" stop-color="#24E0C0"/><stop offset=".667" stop-color="#F02AD4"/><stop offset="1" stop-color="#F62AD8"/></linearGradient></defs>
  <polyline points="36,250 80,250 143,138 270,459 465,36 663,459 810,77 895,250 958,250" fill="none" stroke="url(#sfumatura)" stroke-width="92" stroke-linecap="round" stroke-linejoin="round"/></svg>`;

/** tipo: normale | primario | collega | tondo. `alto`: 46 px. `pericolo` per ciò che elimina. */
export const Tasto = ({ tipo = "normale", pericolo, alto, pieno, icona, etichetta, children, classe = "", ...altro }) => html`<button type="button" class=${`tasto ${tipo}${pericolo ? " pericolo" : ""}${alto ? " alto" : ""}${pieno ? " pieno" : ""} ${classe}`} aria-label=${etichetta && s(etichetta)} title=${tipo === "tondo" ? etichetta && s(etichetta) : null} ...${altro}>
  ${icona && html`<${Icona} nome=${icona} lato=${17} />`}${typeof children === "string" ? s(children) : children}</button>`;

/** La scheda di un riquadro: icona, titolo, al massimo un'azione [testo, etichetta, funzione], e il contenuto nello spazio che resta. */
export const Riquadro = ({ icona, titolo, area = "today", azione, coda, children, classe = "" }) => html`<section class=${`riquadro area-${area} ${classe}`}>
  <header><${Glifo} nome=${icona} /><h2>${s(titolo)}</h2>${coda}${azione && html`<button type="button" class="tasto collega" aria-label=${s(azione[1])} onClick=${azione[2]}>${s(azione[0])}</button>`}</header>${children}</section>`;
/** Scheda fuori da una bacheca (MacCard). Dentro un riquadro aperto il bordo c'è già: niente scheda nella scheda. */
export function Scheda({ titolo, icona, area = "today", azione, coda, children, classe = "" }) {
  const piatta = useContext(Pannello)?.imbottito;
  return html`<section class=${`${piatta ? "piatta" : "scheda"} area-${area} ${classe}`}>${(titolo || icona) && html`<header>${icona && html`<${Glifo} nome=${icona} lato=${34} />`}${titolo && html`<h2>${s(titolo)}</h2>`}${coda}${azione && html`<button type="button" class="tasto collega" onClick=${azione[1]}>${s(azione[0])}</button>`}</header>`}${children}</section>`;
}
export const Filo = () => html`<hr />`;

export const Anello = ({ valore, traguardo = 1, lato = 128, spesso = 12, children }) => {
  const d = useRef(), [p, disegna] = useDisegno(d), r = lato / 2, giro = 2 * Math.PI * r, q = traguardo > 0 ? Math.min(1, Math.max(0, valore / traguardo)) * p : 0;
  return html`<div ref=${d} class=${"anello" + disegna} style=${{ width: lato + "px", height: lato + "px", margin: spesso / 2 + "px" }}><svg width=${lato} height=${lato} aria-hidden="true">
    <circle cx=${lato / 2} cy=${lato / 2} r=${r} class="fondo" stroke-width=${spesso} /><circle cx=${lato / 2} cy=${lato / 2} r=${r} class="pieno" stroke-width=${spesso} stroke-dasharray=${giro} stroke-dashoffset=${giro * (1 - q)} opacity=${q > 0 ? 1 : 0} /></svg><div>${children}</div></div>`;
};
/** L'altezza che un riquadro lascia davvero al contenuto: serve a chi mostra più o meno righe. */
export function useAltezza(d) {
  const [h, set] = useState(0);
  useLayoutEffect(() => { const e = d.current; if (!e) return; const m = () => set(e.clientHeight); m(); const o = new ResizeObserver(m); o.observe(e); return () => o.disconnect(); }, []);
  return h;
}
export const Barra = ({ valore, traguardo }) => { const d = useRef(), [p, disegna] = useDisegno(d); return html`<div ref=${d} class=${"barra" + disegna} aria-hidden="true"><i style=${{ width: (traguardo > 0 ? Math.min(100, (valore / traguardo) * 100) * p : 0) + "%" }} /></div>`; };
/** Un macronutriente: nome, valore e obiettivo, con l'unità. */
export const Macro = ({ nome, valore, traguardo, unita = "g" }) => html`<div class="macro"><div><span>${s(nome)}</span><b>${n(valore, 0)}${traguardo ? ` / ${n(traguardo, 0)}` : ""} ${unita}</b></div><${Barra} valore=${valore} traguardo=${traguardo} /></div>`;

export const Interruttore = ({ titolo, nota, acceso, cambia, disabled }) => html`<label class="interruttore"><span><b>${s(titolo)}</b>${nota && html`<small>${s(nota)}</small>`}</span><input type="checkbox" role="switch" checked=${!!acceso} disabled=${disabled} onChange=${(e) => cambia(e.currentTarget.checked)} /></label>`;
export const Spunta = ({ titolo, acceso, cambia, disabled, muta }) => html`<label class="spunta"><input type="checkbox" checked=${!!acceso} disabled=${disabled} aria-label=${muta ? s(titolo) : null} onChange=${(e) => cambia(e.currentTarget.checked)} />${!muta && html`<span>${s(titolo)}</span>`}</label>`;
/** voci: [[valore, "testo"]] */
export const Segmenti = ({ voci, scelta, cambia, nome }) => {
  const muovi = (e) => { const d = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key]; if (!d) return; e.preventDefault(); const i = (voci.findIndex(([v]) => v === scelta) + d + voci.length) % voci.length; cambia(voci[i][0]); e.currentTarget.querySelectorAll("button")[i].focus(); };
  const d = useRef(), [segno, setSegno] = useState(null);
  useLayoutEffect(() => { const su = d.current.querySelector(".su"); if (su && (segno?.x !== su.offsetLeft || segno.w !== su.offsetWidth)) setSegno({ x: su.offsetLeft, w: su.offsetWidth }); });
  return html`<div class="segmenti" ref=${d} role="radiogroup" aria-label=${nome && s(nome)} onKeyDown=${muovi}>${segno && html`<i style=${{ left: segno.x + "px", width: segno.w + "px" }} />`}${voci.map(([v, t]) => html`<button type="button" role="radio" key=${v} aria-checked=${v === scelta} tabindex=${v === scelta ? 0 : -1} class=${v === scelta ? "su" : ""} onClick=${() => cambia(v)}>${s(t)}</button>`)}</div>`;
};
/** Una scelta che si accende e si spegne. */
export const Gettone = ({ su, children, ...altro }) => html`<button type="button" class=${"gettone" + (su ? " su" : "")} aria-pressed=${!!su} ...${altro}>${typeof children === "string" ? s(children) : children}</button>`;
/** Riga di un modulo: il nome a sinistra (150 px), il campo a destra. */
export const Campo = ({ titolo, nota, children, blocco }) => html`<${blocco ? "div" : "label"} class="campo"><span>${s(titolo)}${nota && html`<small>${s(nota)}</small>`}</span><div>${children}</div><//>`;
/** In un riquadro aperto le righe si dividono in due colonne dove c'è posto: prima una, poi l'altra (DeskForm). In una finestra sono una colonna. */
export const Modulo = ({ children }) => (useContext(Pannello)?.gettone > 0 ? html`<div class="modulo"><${Colonne} minimo=${380} gap=${10} tra=${32}>${children}<//></div>` : html`<div class="modulo">${children}</div>`);
export const Testo = ({ valore, cambia, righe, segno, ...altro }) => righe
  ? html`<textarea rows=${righe} value=${valore ?? ""} placeholder=${segno && s(segno)} onInput=${(e) => cambia(e.currentTarget.value)} ...${altro} />`
  : html`<input type="text" value=${valore ?? ""} placeholder=${segno && s(segno)} onInput=${(e) => cambia(e.currentTarget.value)} ...${altro} />`;
/** Campo numerico con unità: il valore resta testo, si legge con `numero`. */
export const Numero = ({ valore, cambia, unita, ...altro }) => html`<span class="numero"><input type="text" inputmode="decimal" value=${valore ?? ""} onInput=${(e) => cambia(e.currentTarget.value)} onFocus=${(e) => e.currentTarget.select()} ...${altro} />${unita && html`<em>${s(unita)}</em>`}</span>`;
export const Data = ({ valore, cambia, tipo = "date", ...altro }) => html`<input type=${tipo} value=${valore ?? ""} onInput=${(e) => cambia(e.currentTarget.value)} ...${altro} />`;
export const Menu = ({ valore, cambia, voci, ...altro }) => html`<select value=${valore ?? ""} onChange=${(e) => cambia(e.currentTarget.value)} ...${altro}>${voci.map(([v, t]) => html`<option value=${v} selected=${String(v) === String(valore ?? "")}>${s(t)}</option>`)}</select>`;
export const Passo = ({ valore, cambia, passo = 1, min = -Infinity, max = Infinity, testo, nome }) => html`<span class="passo"><button type="button" aria-label=${f("%@: meno", s(nome ?? ""))} disabled=${valore <= min} onClick=${() => cambia(Math.max(min, valore - passo))}><${Icona} nome="meno" lato=${19} /></button><b aria-live="polite">${testo ?? n(valore)}</b><button type="button" aria-label=${f("%@: più", s(nome ?? ""))} disabled=${valore >= max} onClick=${() => cambia(Math.min(max, valore + passo))}><${Icona} nome="plus" lato=${19} /></button></span>`;
/** I comandi in fondo a un modulo: a sinistra ciò che elimina, a destra Annulla e il comando principale. */
export const Comandi = ({ sinistra, children }) => html`<footer class="comandi">${sinistra}<span class="spazio" />${children}</footer>`;

/** Menu che si apre da un pulsante. voci: [{ testo, fai, pericolo, spento, scelto, sotto: [voci di un sottomenu] } | { titolo } (un'intestazione) | null (un filo)] */
export function MenuTasto({ testo, icona, etichetta, aiuto = etichetta, voci, classe = "tasto", destra, children }) {
  const [su, set] = useState(false), [ramo, setRamo] = useState(null), d = useRef(), chiudi = () => { set(false); setRamo(null); };
  useEffect(() => { if (su) d.current.querySelector("[role^=menuitem]:not(:disabled)")?.focus(); }, [su]);
  useEffect(() => { if (ramo?.tasti) d.current.querySelector("[role=menu] [role=menu] [role^=menuitem]:not(:disabled)")?.focus(); }, [ramo]);
  const tasti = (e) => {
    if (!su) return;
    const menu = document.activeElement.closest("[role=menu]"), interno = menu?.parentElement.closest("[role=menu]");
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); if (interno) { menu.previousElementSibling.focus(); setRamo(null); } else { chiudi(); d.current.querySelector("button").focus(); } return; }
    if (e.key === "Tab") { chiudi(); return; }
    if (e.key === "ArrowLeft" && interno) { e.preventDefault(); menu.previousElementSibling.focus(); setRamo(null); return; }
    const v = [...(menu ?? d.current).querySelectorAll("[role^=menuitem]:not(:disabled)")].filter((x) => !menu || x.closest("[role=menu]") === menu), i = v.indexOf(document.activeElement);
    if (e.key === "ArrowDown") { e.preventDefault(); v[(i + 1) % v.length]?.focus(); } else if (e.key === "ArrowUp") { e.preventDefault(); v[(i - 1 + v.length) % v.length]?.focus(); }
  };
  const voce = (v, i, dentro) => (v === null ? html`<hr />` : v.titolo ? html`<small class="gruppo-menu">${s(v.titolo)}</small>` : v.sotto ? html`<div class="ramo" onPointerEnter=${() => setRamo({ i })}><button type="button" role="menuitem" aria-haspopup="menu" aria-expanded=${ramo?.i === i} onClick=${(e) => setRamo({ i, tasti: e.detail === 0 })} onKeyDown=${(e) => { if (e.key === "ArrowRight") { e.preventDefault(); setRamo({ i, tasti: true }); } }}><span>${s(v.testo)}</span><${Icona} nome="chev" lato=${12} /></button>${ramo?.i === i && html`<${Nuvola} lato classe="tendina" role="menu">${v.sotto.filter((x) => x !== false && x !== undefined).map((x) => voce(x, 0, true))}<//>`}</div>`
    : html`<button type="button" role=${v.scelto === undefined ? "menuitem" : "menuitemradio"} aria-checked=${v.scelto} disabled=${v.spento} class=${v.pericolo ? "pericolo" : ""} onPointerEnter=${() => !dentro && ramo && setRamo(null)} onClick=${() => { chiudi(); v.fai(); }}>${v.scelto !== undefined && html`<i>${v.scelto ? "✓" : ""}</i>`}${s(v.testo)}</button>`);
  return html`<div class=${"menu" + (destra ? " destra" : "")} ref=${d} onKeyDown=${tasti}><button type="button" class=${classe} aria-haspopup="menu" aria-expanded=${su} aria-label=${etichetta && s(etichetta)} title=${aiuto && s(aiuto)} onClick=${() => (su ? chiudi() : set(true))}>${icona && html`<${Icona} nome=${icona} lato=${icona === "dots" ? 19 : 17} />`}${testo && html`<span>${s(testo)}</span>`}${children}</button>
    ${su && html`<${Nuvola} classe="tendina" role="menu" destra=${destra} chiudi=${chiudi}>${voci.filter((v) => v !== false && v !== undefined).map((v, i) => voce(v, i))}<//>`}</div>`;
}
/** Il menu del tasto destro (o Maiusc+F10), dove sta il puntatore. punto: {x, y} · voci: come `MenuTasto`, senza sottomenu; { titolo } è un'intestazione. */
export function MenuPunto({ punto, voci, chiudi }) {
  const d = useRef(), prima = useRef(document.activeElement), via = () => { chiudi(); prima.current?.focus?.({ preventScroll: true }); };
  useEffect(() => { d.current.parentElement.querySelector("[role^=menuitem]:not(:disabled)")?.focus(); }, []);
  const tasti = (e) => {
    const l = [...e.currentTarget.querySelectorAll("[role^=menuitem]:not(:disabled)")], i = l.indexOf(document.activeElement), m = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (e.key === "Escape" || e.key === "Tab") { e.preventDefault(); e.stopPropagation(); via(); } else if (m) { e.preventDefault(); e.stopPropagation(); l[(i + m + l.length) % l.length]?.focus(); }
  };
  return html`<i style=${{ position: "fixed", left: punto.x + "px", top: punto.y - 6 + "px", width: 0, height: 0 }} ref=${d} /><${Nuvola} classe="tendina" role="menu" chiudi=${chiudi} onKeyDown=${tasti}>${voci.filter((v) => v !== false && v !== undefined).map((v) => (v === null ? html`<hr />` : v.titolo ? html`<small class="gruppo-menu">${s(v.titolo)}</small>`
    : html`<button type="button" role=${v.scelto === undefined ? "menuitem" : "menuitemradio"} aria-checked=${v.scelto} disabled=${v.spento} class=${v.pericolo ? "pericolo" : ""} onClick=${() => { via(); v.fai(); }}>${v.scelto !== undefined && html`<i>${v.scelto ? "✓" : ""}</i>`}${s(v.testo)}</button>`))}<//>`;
}
/** Eliminare chiede sempre: il comando diventa la domanda, sul posto. */
export function Elimina({ testo = "Elimina", domanda = "Vuoi eliminare?", conferma = "Elimina", fai, tipo = "normale" }) {
  const [chiede, set] = useState(false), d = useRef();
  useEffect(() => { if (chiede) d.current?.querySelector("button")?.focus(); }, [chiede]);
  return chiede ? html`<span class="elimina" ref=${d} role="alertdialog" onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); set(false); } }}><b>${s(domanda)}</b><${Tasto} onClick=${() => set(false)}>Annulla<//><${Tasto} pericolo onClick=${async () => { set(false); await fai(); }}>${conferma}<//></span>`
    : html`<${Tasto} tipo=${tipo} pericolo onClick=${() => set(true)}>${testo}<//>`;
}

export const Vuoto = ({ children, azione }) => html`<div class="vuoto"><p>${typeof children === "string" ? s(children) : children}</p>${azione && html`<${Tasto} onClick=${azione[1]}>${azione[0]}<//>`}</div>`;
/** Il posto di un dettaglio finché non si sceglie una riga (DeskEmpty). */
export const Scegli = ({ icona, titolo, children, azione }) => html`<div class="scegli"><span class="glifo"><${Icona} nome=${icona} lato=${30} /></span><h2>${s(titolo)}</h2><p>${typeof children === "string" ? s(children) : children}</p>${azione && html`<${Tasto} onClick=${azione[1]}>${azione[0]}<//>`}</div>`;
/** Elenco a sinistra e dettaglio a destra (DeskSplit): sotto 860 px uno sotto l'altro. `lato`: larghezza massima della colonna di destra. */
export function Divisa({ elenco, lato = 420, children }) { const [d, w] = useLarga(); return html`<div ref=${d} class=${"divisa" + (w && w < 860 ? " in-colonna" : "")} style=${{ "--lato": lato + "px" }}><div>${elenco}</div><aside>${children}</aside></div>`; }
export const Attesa = () => html`<div class="attesa" aria-busy="true" />`;
export const Guasto = ({ errore }) => html`<div class="guasto" role="alert"><b>${s("Non riesco a leggere i dati")}</b><p>${errore.message}</p></div>`;
/** Esito di un'azione, letto anche da chi usa un lettore di schermo. */
export const Nota = ({ children, guasto }) => html`<p class=${"nota" + (guasto ? " guasta" : "")} role=${guasto ? "alert" : "status"}>${typeof children === "string" ? s(children) : children}</p>`;

/** Tabella ordinabile. colonne: [{ id, titolo, vale(r), testo(r), destra, larga }] · scelta/scegli per la riga in uso. */
export function Tabella({ righe, colonne, chiave = (r) => r.id, scelta, scegli, ordine: iniziale = null, area, vuota = "Nessuna voce." }) {
  const [ordine, setOrdine] = useState(iniziale), c = ordine && colonne.find((x) => x.id === ordine[0]);
  const lista = c ? [...righe].sort((a, b) => { const x = (c.vale ?? c.testo)(a), y = (c.vale ?? c.testo)(b), v = x == null ? 1 : y == null ? -1 : typeof x === "number" ? x - y : String(x).localeCompare(String(y)); return ordine[1] ? v : -v; }) : righe;
  if (!righe.length) return html`<${Vuoto}>${vuota}<//>`;
  return html`<div class=${"tabella" + (area ? " area-" + area : "")}><table><thead><tr>${colonne.map((x) => html`<th class=${x.destra ? "destra" : ""} style=${x.larga ? { width: x.larga + "px" } : null} aria-sort=${ordine?.[0] === x.id ? (ordine[1] ? "ascending" : "descending") : null}>${x.titolo && (x.fissa ? s(x.titolo) : html`<button type="button" onClick=${() => setOrdine([x.id, ordine?.[0] === x.id ? !ordine[1] : true])}>${s(x.titolo)}${ordine?.[0] === x.id ? (ordine[1] ? " ↑" : " ↓") : ""}</button>`)}</th>`)}</tr></thead>
    <tbody>${lista.map((r) => { const k = chiave(r), su = scelta !== undefined && scelta === k; return html`<tr key=${k} class=${su ? "su" : ""} aria-selected=${scegli ? su : null} tabindex=${scegli ? 0 : null} onClick=${scegli && (() => scegli(k, r))} onKeyDown=${scegli && ((e) => { if (e.target === e.currentTarget && (e.key === "Enter" || e.key === " ")) { e.preventDefault(); scegli(k, r); } })}>${colonne.map((x) => html`<td class=${x.destra ? "destra" : ""}>${x.testo(r)}</td>`)}</tr>`; })}</tbody></table></div>`;
}

/** Valore che si aggiorna dopo una pausa: per la ricerca mentre si scrive. */
export const usePausa = (v, ms = 180) => { const [r, set] = useState(v); useEffect(() => { const t = setTimeout(() => set(v), ms); return () => clearTimeout(t); }, [v]); return r; };
/** Larghezza di un elemento, per disporre ciò che contiene. */
export function useLarga() { const d = useRef(), [w, set] = useState(0); useEffect(() => { const o = new ResizeObserver(([e]) => set(Math.round(e.contentRect.width))); o.observe(d.current); return () => o.disconnect(); }, []); return [d, w]; }
export { Posto };
