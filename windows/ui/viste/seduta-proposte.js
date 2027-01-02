// Le proposte dell'adattamento dinamico e quale esercizio si guarda nella vista concentrata (apple/App/TrainingFocus.swift · TAAdapts, TAFocusLook).
import { html, useReducer, useRef } from "../terze/preact-htm.js";
import { calcola, scrivi } from "../nucleo.js";
import { s } from "../lingua.js";
import { Tasto } from "../componenti.js";
import { testoAdatta } from "./seduta-dati.js";

/** Lo stesso esercizio può comparire due volte: la chiave dice quale dei due. */
export const chiaviDi = (lista) => lista.map((e, i) => `${e.id}/${lista.slice(0, i).filter((y) => y.id === e.id).length}`);

/** Le proposte, una per esercizio: una fonte sola per la seduta e per la vista concentrata. Si applicano solo col sì e si annullano col loro inverso. */
export function useProposte(lista) {
  const [, batti] = useReducer((n) => n + 1, 0), c = useRef(null);
  c.current ??= { una: {}, ultima: null, giro: {}, occupata: new Set() };
  const q = c.current, posto = (id) => chiaviDi(lista)[lista.findIndex((e) => e.serie.some((x) => x.id === id))];
  const metti = (k, p) => { if (p) q.una[k] = p; else delete q.una[k]; batti(); };
  /** Solo quando cambia il carico: una proposta a ogni serie sarebbe rumore. Se intanto ne è partita un'altra, vale l'ultima. */
  const fai = async (k, serie) => {
    const g = (q.giro[k] = (q.giro[k] ?? 0) + 1), r = await calcola("training.progression.adapt", { set_id: serie, preview: true }), a = r.ok && r.data; if (g !== q.giro[k]) return;
    metti(k, a && ["increase", "decrease"].includes(a.action) && a.changes?.length ? { serie, testo: testoAdatta(a), cambi: a.changes } : null);
  };
  const lascia = (k) => { q.giro[k] = (q.giro[k] ?? 0) + 1; metti(k, null); };
  /** Una volta sola anche con due clic. Se la scrittura non riesce la proposta resta com'era. */
  const manda = async (k, cmd, dopo) => {
    const p = q.una[k]; if (!p || q.occupata.has(p)) return; q.occupata.add(p);
    const r = await scrivi(cmd, { changes: p.cambi }); q.occupata.delete(p); if (r && q.una[k] === p) { q.giro[k] = (q.giro[k] ?? 0) + 1; metti(k, dopo(r, p)); }
  };
  return {
    di: (k) => q.una[k] ?? null, get ultima() { return q.ultima; },
    /** Parte da una serie fatta, o appena se ne scrive la riserva. */
    proponi(x) { const k = posto(x.id); if (!k) return; q.ultima = k; return x.tipo === "working" ? fai(k, x.id) : lascia(k); },
    /** Cambiato un numero la proposta si rifà: dalla serie stessa se se ne conosce la riserva, da quella di partenza se è una di quelle che toccherebbe. */
    cambiata(x) {
      if (x.rir != null) return this.proponi(x); const k = posto(x.id), p = q.una[k]; if (!p) return;
      if (p.serie === x.id) lascia(k); else if (!p.applicata && p.cambi.some((c) => c.set_id === x.id)) return fai(k, p.serie);
    },
    // Se intanto quelle serie sono cambiate altrove non si è adattato niente, e non si dice il contrario.
    applica: (k) => manda(k, "training.progression.adapt_apply", (r, p) => (r.applied === 0 ? null : { ...p, applicata: true })),
    annulla: (k) => manda(k, "training.progression.adapt_undo", () => null),
    chiudi: lascia, vuota() { for (const k in q.una) lascia(k); q.ultima = null; },
  };
}
/** La proposta di un esercizio con i suoi comandi. */
export function Proposta({ proposte, chiave, classe }) {
  const p = proposte.di(chiave); if (!p) return null;
  return html`<div class=${classe} role="status"><p>${p.applicata ? s("Serie successive adattate.") : p.testo}</p>${p.applicata
    ? html`<${Tasto} onClick=${() => proposte.annulla(chiave)}>undo.action<//><${Tasto} onClick=${() => proposte.chiudi(chiave)}>Chiudi<//>`
    : html`<${Tasto} onClick=${() => proposte.applica(chiave)}>Applica<//><${Tasto} onClick=${() => proposte.chiudi(chiave)}>No<//>`}</div>`;
}

/** Quale esercizio si guarda. Guardare non scrive niente: la seduta resta dov'era finché non si fa una serie.
 *  `guarda` può non esserci più, tolto da qui o da un altro dispositivo: si torna a quello in corso. `posto` -1: la seduta è completa e non se ne guarda nessuno. */
export function sguardo(lista, ora, guarda) {
  const chiavi = chiaviDi(lista), resta = lista.some((e) => e.serie.some((x) => !x.fatta)), visto = chiavi.indexOf(guarda), corso = resta ? lista.indexOf(ora) : -1, posto = visto >= 0 ? visto : corso;
  const verso = (i) => (i >= 0 && i < lista.length ? () => (i === corso ? null : chiavi[i]) : null);   // tornati a quello in corso non si ricorda niente
  return { posto, quanti: lista.length, resta, e: lista[posto], chiave: chiavi[posto], prima: verso(posto < 0 ? lista.length - 1 : posto - 1), dopo: posto < 0 ? null : verso(posto + 1) };
}
