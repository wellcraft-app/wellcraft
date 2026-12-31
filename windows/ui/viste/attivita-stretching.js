// Le posizioni di mobilità e le sequenze: modello, durata, scelta dal catalogo, costruttore (apple/App/TrainingStretch.swift).
import { html, useState } from "../terze/preact-htm.js";
import { get, prova } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { MenuTasto, Tasto, Icona, Foglio, useNonSalvato } from "../componenti.js";
import { FiguraStretching } from "../figura.js";

export const ZONE = ["collo", "spalle", "braccia", "petto", "schiena", "fianchi", "gambe", "polpacci", "piedi"];
const iniz = (z) => (z ? z[0].toUpperCase() + z.slice(1) : "");
/** Il nucleo le scrive minuscole, il catalogo dei testi con l'iniziale maiuscola. */
export const nomeZona = (z) => s(iniz(z));
export const catalogo = () => get("training.stretch.positions") ?? [];
export const lati = (p) => Math.min(2, Math.max(1, p.sides ?? 1));
/** Le sequenze vecchie non hanno chiave o spiegazione: si completano dal catalogo per nome. */
export function posizioni(lista, cat = catalogo()) {
  if (typeof lista === "string") { try { lista = JSON.parse(lista); } catch { lista = []; } }
  return (lista ?? []).map((d) => { const k = cat.find((c) => c.key === (d.key ?? "#")) ?? cat.find((c) => c.name === d.name); return { key: k?.key ?? "", name: d.name ?? "", zone: d.zone ?? k?.zone ?? "", seconds: d.seconds ?? k?.seconds ?? 30, sides: d.sides ?? k?.sides ?? 1, how: d.how ?? k?.how ?? "", figure: d.figure ?? k?.figure ?? "stand" }; });
}
export const perNucleo = (p) => ({ key: p.key, name: p.name, zone: p.zone, seconds: p.seconds, sides: lati(p), how: p.how, figure: p.figure });
export const totale = (l) => l.reduce((t, p) => t + p.seconds * lati(p), 0);
export const minuti = (x) => (x < 90 ? `${x} s` : `${Math.round(x / 60)} min`);
export const nPosizioni = (l) => f("%lld posizioni · %@", l.length, minuti(totale(l)));
export const quantoDura = (p) => (lati(p) > 1 ? f("%lld s per lato", p.seconds) : `${p.seconds} s`);

export const DurataPosizione = ({ valore, cambia, nome }) => html`<span class="durata-posizione"><button type="button" aria-label=${f("Meno tempo per %@", nome)} onClick=${() => cambia(Math.max(10, valore - 5))}>−</button><b>${valore} s</b><button type="button" aria-label=${f("Più tempo per %@", nome)} onClick=${() => cambia(Math.min(300, valore + 5))}><${Icona} nome="plus" lato=${16} /></button></span>`;

/** Il catalogo delle posizioni, in una finestra: si toccano quelle da aggiungere. */
export function ScegliPosizioni({ aggiungi, chiudi }) {
  const [cerca, setCerca] = useState(""), [zona, setZona] = useState(""), [prese, setPrese] = useState([]), q = cerca.trim().toLowerCase();
  const lista = catalogo().filter((p) => (!zona || p.zone === zona) && (!q || s(p.name).toLowerCase().includes(q)));
  return html`<${Foglio} titolo="Posizioni" chiudi=${chiudi} senzaTesta classe="scegli-posizioni area-training"><header><h2 class="grande">${s("Posizioni")}</h2><${Tasto} tipo="primario" onClick=${() => (prese.length ? aggiungi(prese) : chiudi())}>${prese.length ? f("Aggiungi %lld", prese.length) : s("Annulla")}<//></header>
    <label class="campo-grande"><span aria-hidden="true">${s("Cerca")}</span><input type="text" aria-label=${s("Cerca")} placeholder=${s("Per esempio collo")} value=${cerca} onInput=${(e) => setCerca(e.currentTarget.value)} /></label>
    <div class="zone">${["", ...ZONE].map((z) => html`<button type="button" key=${z} class=${z === zona ? "su" : ""} aria-pressed=${z === zona} onClick=${() => setZona(z)}>${z ? nomeZona(z) : s("Tutte")}</button>`)}</div>
    <ul>${lista.map((p) => { const su = prese.some((x) => x.key === p.key); return html`<li key=${p.key}><button type="button" class=${su ? "su" : ""} aria-pressed=${su} onClick=${() => setPrese(su ? prese.filter((x) => x.key !== p.key) : [...prese, p])}><${FiguraStretching} nome=${p.name} zona=${p.zone} largo=${40} /><span><b>${s(p.name)}</b><small>${nomeZona(p.zone)} · ${quantoDura(p)}</small></span><${Icona} nome=${su ? "check" : "plus"} lato=${18} /></button></li>`; })}</ul>
    ${!lista.length && html`<p class="nessuna">${s("Nessuna posizione trovata.")}</p>`}<//>`;
}

/** Una sequenza propria: nome e posizioni, ognuna con la sua durata. `bozza`: { id?, nome, items }. */
export function Costruttore({ bozza, chiudi }) {
  const [nome, setNome] = useState(bozza.nome), [items, setItems] = useState(bozza.items), [sceglie, setSceglie] = useState(false), [errore, setErrore] = useState(null);
  useNonSalvato(nome !== bozza.nome || JSON.stringify(items) !== JSON.stringify(bozza.items));
  const pronta = nome.trim() && items.length, cambia = (i, x) => setItems(items.map((p, k) => (k === i ? { ...p, ...x } : p))), scambia = (i, d) => { const l = [...items]; [l[i], l[i + d]] = [l[i + d], l[i]]; setItems(l); };
  const salva = async () => { if (!pronta) return setErrore(s("Servono un nome e almeno una posizione.")); const a = { name: nome.trim(), items: items.map(perNucleo) }, r = await prova(bozza.sequenza ? "training.stretch.update" : "training.stretch.save", bozza.sequenza ? { id: bozza.sequenza, ...a } : a); if (r.ok) chiudi(); else setErrore(r.error.message); };
  return html`<div class="costruttore"><header><i /><h2>${s(bozza.sequenza ? "Modifica routine" : "Nuova routine")}</h2><button type="button" class="salva-capsula" onClick=${salva}>${s("Salva")}</button></header>
    <label class="nome-routine"><small aria-hidden="true">${s("Nome")}</small><input type="text" aria-label=${s("Nome")} placeholder=${s("Per esempio Mattina")} value=${nome} onInput=${(e) => setNome(e.currentTarget.value)} /></label>
    ${items.length ? html`<ul>${items.map((p, i) => html`<li key=${p.key + i}><span><b>${s(p.name)}</b><small>${quantoDura(p)}</small></span><${DurataPosizione} valore=${p.seconds} nome=${s(p.name)} cambia=${(v) => cambia(i, { seconds: v })} />
        <${MenuTasto} icona="dots" destra classe="tasto tondo tre-punti" etichetta=${f("Altre azioni per %@", s(p.name))} voci=${[{ testo: "Sposta su", spento: i === 0, fai: () => scambia(i, -1) }, { testo: "Sposta giù", spento: i === items.length - 1, fai: () => scambia(i, 1) }, { testo: lati(p) === 2 ? "Un solo lato" : "Due lati", fai: () => cambia(i, { sides: lati(p) === 2 ? 1 : 2 }) }, { testo: "Togli", pericolo: true, fai: () => setItems(items.filter((_, k) => k !== i)) }]} /></li>`)}</ul><small class="quante">${nPosizioni(items)}</small>` : html`<p class="nota-costruttore">${s("Aggiungi le posizioni dal catalogo: ognuna ha la sua durata, che poi puoi cambiare.")}</p>`}
    <button type="button" class="aggiungi-largo" onClick=${() => setSceglie(true)}>${s("Aggiungi posizioni")}</button>
    ${errore && html`<div class="guasto" role="alert"><b>${s("Non salvato")}</b><p>${errore}</p></div>`}${!pronta && html`<p class="nota-costruttore">${s("Per salvare servono un nome e almeno una posizione.")}</p>`}
    ${sceglie && html`<${ScegliPosizioni} chiudi=${() => setSceglie(false)} aggiungi=${(l) => { setItems([...items, ...posizioni(l)]); setSceglie(false); }} />`}</div>`;
}
