// Scrivere o cambiare a mano una programmazione di cardio o di mobilità (mac/App/MacPlanEditor.swift). Lo stesso modulo per una nuova, per una copia
// («Usa come base») e per il piano di corsa, che ha solo nome, distanza, durata e nota.
import { html, useState } from "../terze/preact-htm.js";
import { get, scrivi } from "../nucleo.js";
import { elimina } from "../annulla.js";
import { s, f, nucleo, iniziali } from "../lingua.js";
import { oggi, scritto, numero } from "../formati.js";
import { Tasto, MenuTasto, Menu, Gettone, Icona, Foglio, useNonSalvato } from "../componenti.js";
import { FiguraStretching } from "../figura.js";
import { useScorri } from "../movimento.js";
import { SPORT, sportDi, miglia, MIGLIO } from "./attivita-comune.js";
import { posizioni, perNucleo, lati, DurataPosizione, ScegliPosizioni } from "./attivita-stretching.js";
import { nomePiano, offriPiano, INTENTI, GIORNI } from "./attivita-piani.js";

let conta = 0;
const riga = (x = {}) => ({ k: ++conta, name: "", sport: "run", intent: "", far: "", time: "", note: "", items: [], days: [], era: {}, ...x });
const unita = (sport) => (sportDi(sport).distanza === "corta" ? 1 : miglia() ? MIGLIO : 1000);
export const vuota = (area) => ({ k: ++conta, area, piano: null, nome: "", era: "", righe: [riga()] });
/** Da `plans.get`, con il suo id (0 è il piano di corsa), o da `plans.base`, senza. */
export const daPiano = (p, piano) => ({ k: ++conta, area: p.area, piano, copia: piano === null, nome: nomePiano(p), era: p.name ?? "", risposte: p.answers, righe: (p.sessions ?? []).map((x) => riga({ id: piano === null ? null : x.id, name: nomePiano(x), sport: x.sport ?? "run", intent: x.intent ?? "", note: x.note ?? "", era: x, far: x.target_m != null ? scritto(x.target_m / unita(x.sport ?? "run"), 3) : "", time: x.target_s != null ? scritto(x.target_s / 60, 2) : "", items: posizioni(x.items), days: x.weekdays ?? [] })) });

const legge = (t) => numero(t), sbagliato = (t) => String(t).trim() !== "" && !(legge(t) > 0);
/** Che cosa manca, seduta per seduta: si dice solo quando c'è. */
function manca(b, r) {
  if (!r.name.trim()) return "Dai un nome alla seduta.";
  if (b.area === "mobility") return r.items.length ? null : "Aggiungi almeno una posizione.";
  if (sportDi(r.sport).distanza && sbagliato(r.far)) return "Controlla la distanza.";
  if ((legge(r.time) ?? 0) > (b.piano === 0 ? 600 : 1440)) return b.piano === 0 ? "La durata va da 1 a 600 minuti." : "La durata va da 1 minuto a 24 ore.";
  return sbagliato(r.time) ? "Scrivi la durata in minuti, per esempio 45." : null;
}
function argomenti(b) {
  const piano = b.piano === 0, righe = b.righe.map((r) => {
    const d = { name: r.name === nomePiano(r.era) ? r.era.name ?? "" : r.name, note: r.note };
    if (r.id != null) d.id = r.id;
    if (!piano) d.weekdays = r.days;
    if (b.area === "mobility") return { ...d, items: r.items.map(perNucleo) };
    if (!piano) { d.sport = r.sport; d.intent = r.intent || null; }
    const uguale = (r.era.sport ?? "run") === r.sport, u = unita(r.sport);
    if (sportDi(r.sport).distanza) { const v = numero(r.far, uguale && r.era.target_m != null ? r.era.target_m / u : null, 3); d.target_m = v == null ? null : Math.round(v * u * 10) / 10; } else if (!uguale) d.target_m = null;
    const t = numero(r.time, r.era.target_s != null ? r.era.target_s / 60 : null, 2); d.target_s = t == null ? null : Math.round(t * 60);
    return d;
  });
  if (piano) return { sessions: righe };
  return { area: b.area, name: b.era && b.nome === nucleo(b.era) ? b.era : b.nome, sessions: righe, date: oggi(), ...(b.piano != null ? { id: b.piano } : b.risposte ? { answers: b.risposte } : {}) };
}

export function PlanEditor({ bozza, chiudi }) {
  const [b, set] = useState(bozza), [aggiunge, setAggiunge] = useState(null), [chiede, setChiede] = useState(false), elenco = useScorri(b.righe.map((r) => r.k).join());
  const pulita = (x) => JSON.stringify([x.nome, x.righe]);
  useNonSalvato(pulita(b) !== pulita(bozza));
  const cambia = (k, x) => set((v) => ({ ...v, righe: v.righe.map((r) => (r.k === k ? { ...r, ...x } : r)) })), righe = (l) => set((v) => ({ ...v, righe: l })), scambia = (i, d) => { const l = [...b.righe]; [l[i], l[i + d]] = [l[i + d], l[i]]; righe(l); };
  const completa = (b.piano === 0 || b.nome.trim()) && b.righe.length > 0 && b.righe.every((r) => !manca(b, r));
  async function salva(attiva) {
    const r = await scrivi(b.piano === 0 ? "training.run.plan.save" : "plans.save", { ...argomenti(b), ...(attiva ? { activate: true } : {}) }); if (!r) return;   // il motivo è già a schermo
    chiudi(); if (attiva) offriPiano(r.undo, b.nome);
  }
  return html`<div class="editor-piano"><h2 class="grande">${s(b.piano === null ? "Nuova programmazione" : "Modifica la programmazione")}</h2>${b.copia && html`<small class="sotto-titolo">${s("Parti da questa per crearne una nuova. Quella di oggi non cambia.")}</small>`}
    <div class="scorri" ref=${elenco}>
      ${b.piano !== 0 && html`<label class="riga-modulo nome"><span>${s("Nome")}</span><input type="text" value=${b.nome} placeholder=${s("Per esempio Primavera")} onInput=${(e) => set({ ...b, nome: e.currentTarget.value })} /></label>`}
      ${b.righe.map((r, i) => html`<${Seduta} key=${r.k} r=${r} b=${b} cambia=${(x) => cambia(r.k, x)} aggiungi=${() => setAggiunge(r.k)} menu=${b.righe.length > 1 && html`<${MenuTasto} icona="dots" destra classe="tasto tondo tre-punti" etichetta=${f("Altre azioni per %@", r.name || f("Seduta %lld", i + 1))} voci=${[{ testo: "Sposta su", spento: i === 0, fai: () => scambia(i, -1) }, { testo: "Sposta giù", spento: i === b.righe.length - 1, fai: () => scambia(i, 1) }, { testo: "Togli", pericolo: true, fai: () => righe(b.righe.filter((x) => x.k !== r.k)) }]} />`} />`)}
      <div data-k="aggiungi"><${Tasto} disabled=${b.righe.length >= 100} onClick=${() => righe([...b.righe, riga({ sport: b.righe.at(-1)?.sport ?? "run" })])}>Aggiungi una seduta<//></div></div>
    <footer>${b.piano > 0 && html`<${Tasto} tipo="collega" pericolo onClick=${() => setChiede(true)}>Elimina<//>`}<span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//>
      ${b.piano === null ? html`<${Tasto} disabled=${!completa} onClick=${() => salva(false)}>Salva<//><${Tasto} tipo="primario" disabled=${!completa} onClick=${() => salva(true)}>Salva e attiva<//>` : html`<${Tasto} tipo="primario" disabled=${!completa} onClick=${() => salva(false)}>Salva<//>`}</footer>
    ${aggiunge !== null && html`<${ScegliPosizioni} chiudi=${() => setAggiunge(null)} aggiungi=${(l) => { const r = b.righe.find((x) => x.k === aggiunge); cambia(aggiunge, { items: [...r.items, ...posizioni(l)] }); setAggiunge(null); }} />`}
    ${chiede && html`<${Foglio} titolo=${f("Eliminare «%@»?", b.nome)} chiudi=${() => setChiede(false)} nuda><p class="sub">${s("Le attività già registrate restano nello Storico.")}</p><footer class="comandi"><${Tasto} onClick=${() => setChiede(false)}>Annulla<//><${Tasto} pericolo onClick=${async () => { setChiede(false); if (await elimina("plans.delete", { id: b.piano }, b.nome)) chiudi(); }}>Elimina<//></footer><//>`}</div>`;
}
function Seduta({ r, b, cambia, aggiungi, menu }) {
  const x = sportDi(r.sport), problema = manca(b, r), piano = b.piano === 0;
  const cifra = (nome, k) => html`<label class="riga-modulo"><span>${s(nome)}</span><input type="text" inputmode="decimal" class="corto" value=${r[k]} onInput=${(e) => cambia({ [k]: e.currentTarget.value })} /></label>`;
  return html`<section class="seduta-editor" data-k=${r.k}><div class="nome-seduta-piano"><input type="text" aria-label=${s("Nome della seduta")} placeholder=${s("Nome della seduta")} value=${r.name} onInput=${(e) => cambia({ name: e.currentTarget.value })} />${menu}</div>
    ${b.area === "mobility" ? html`<ul class="posizioni-editor">${r.items.map((p, i) => html`<li key=${i + p.key}><${FiguraStretching} nome=${p.figure} zona=${p.zone} largo=${40} /><span><b>${s(p.name)}</b>${lati(p) > 1 && html`<small>${s("per lato")}</small>`}</span><${DurataPosizione} valore=${p.seconds} nome=${s(p.name)} cambia=${(v) => cambia({ items: r.items.map((q, k) => (k === i ? { ...q, seconds: v } : q)) })} /><button type="button" class="tasto tondo" aria-label=${f("Togli %@", s(p.name))} title=${s("Togli")} onClick=${() => cambia({ items: r.items.filter((_, k) => k !== i) })}><${Icona} nome="close" lato=${16} /></button></li>`)}</ul><div><${Tasto} onClick=${aggiungi}>Aggiungi posizioni<//></div>`
      : html`${!piano && html`<label class="riga-modulo"><span>${s("Sport")}</span><${Menu} valore=${r.sport} cambia=${(v) => cambia({ sport: v, ...(sportDi(v).distanza !== x.distanza ? { far: "" } : {}) })} voci=${SPORT.map((q) => [q.id, q.nome])} /></label><label class="riga-modulo"><span>${s("Tipo")}</span><${Menu} valore=${r.intent} cambia=${(v) => cambia({ intent: v })} voci=${[["", "Non detto"], ...INTENTI]} /></label>`}
        ${x.distanza && cifra(x.distanza === "corta" ? "Distanza (m)" : miglia() ? "Distanza (miglia)" : "Distanza (km)", "far")}${cifra("Durata (minuti)", "time")}`}
    ${!piano && html`<div class="giorni-editor"><small>${s("Giorni, se vuoi")}</small><div class="gettoni" role="group" aria-label=${s("Giorni della settimana")}>${GIORNI.map((g, i) => { const su = r.days.includes(i + 1); return html`<${Gettone} key=${i} su=${su} aria-label=${s(g)} onClick=${() => cambia({ days: su ? r.days.filter((q) => q !== i + 1) : [...r.days, i + 1].sort() })}>${html`${iniziali[i]}`}<//>`; })}</div></div>`}
    <textarea rows="1" aria-label=${s("Nota")} placeholder=${s("Nota, se vuoi")} value=${r.note} onInput=${(e) => { const t = e.currentTarget; cambia({ note: t.value }); t.style.height = "auto"; t.style.height = Math.min(88, Math.max(34, t.scrollHeight)) + "px"; }} />
    ${problema && html`<small>${s(problema)}</small>`}</section>`;
}
