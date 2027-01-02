// Le bozze non salvate delle schede: una per scheda, come sull'iPhone (apple/App/TrainingHome.swift, taDraft), e una per ogni scheda nuova. Prima ce n'era
// una sola in `program.draft.mac` e due finestre se la toglievano a vicenda: quella rimasta lì si legge ancora.
// Una bozza resta finché le modifiche non sono salvate o scartate: riprenderla non la cancella.
// Ogni comando risponde { ok, data | error }: «non si legge» non è «non c'è». Un elenco non letto non si riscrive, o le bozze che nominava si perderebbero.
import { calcola } from "../nucleo.js";
import { aTurno } from "../serratura.js";

const COMUNE = "program.draft.mac", ELENCO = COMUNE + ".elenco";
export const chiaveDi = (id) => `${COMUNE}.${id}`;
export const chiaveNuova = () => chiaveDi("nuova-" + Math.random().toString(36).slice(2));
const chiedi = async (cmd, args) => { const r = await calcola(cmd, args); if (!r.ok) throw r.error; return r.data; };
const valore = async (key) => (await chiedi("training.state.get", { key }))?.value ?? null, metti = (key, value) => chiedi("training.state.set", { key, value }), togli = (key) => chiedi("training.state.clear", { key });
const vera = (b) => (b && typeof b === "object" && Array.isArray(b.days) ? b : null), elenco = async () => {
  const l = await valore(ELENCO); if (Array.isArray(l)) return l; if (l === null) return [];
  // C'è ma non è un elenco: si mette da parte com'è, e solo dopo se ne comincia uno nuovo. Se non si riesce a metterlo da parte non si tocca.
  await metti(`${ELENCO}.guasto-${Date.now()}`, l); await togli(ELENCO); return [];
};
/** Da quale versione della scheda è partita una bozza: si tiene con lei (`da`), e riaprendola si confronta con quella salvata. */
export const impronta = ({ revision: _, ...p }) => { const t = forma(p); let a = 0xdeadbeef, b = 0x41c6ce57; for (let i = 0; i < t.length; i++) { const c = t.charCodeAt(i); a = Math.imul(a ^ c, 2654435761); b = Math.imul(b ^ c, 1597334677); } return `${(a >>> 0).toString(36)}-${(b >>> 0).toString(36)}-${t.length}`; };
/** Ciò che questa finestra ha letto o scritto per ultimo, per chiave. Se la bozza salvata non è più quella, è di un'altra finestra: non si sostituisce e non si toglie. */
const mie = new Map(), ordinata = (x) => (Array.isArray(x) ? x.map(ordinata) : x && typeof x === "object" ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, ordinata(x[k])])) : x), forma = (b) => JSON.stringify(ordinata(JSON.parse(JSON.stringify(b))));
const ricorda = (chiave, b) => { if (b) mie.set(chiave, forma(b)); else mie.delete(chiave); return b; }, altrui = async (chiave) => { const b = vera(await valore(chiave)); return !!b && forma(b) !== mie.get(chiave); };
export const ALTRA = "La bozza di questa scheda è cambiata in un’altra finestra: le modifiche fatte qui non sono al sicuro finché non salvi.";
let fila = Promise.resolve();
/** Una cosa per volta, qui e nelle altre finestre: fra il controllo e la scrittura nessuno scrive nel mezzo. */
const inFila = (fai) => (fila = fila.then(() => aTurno("bozze", fai)).then((data) => ({ ok: true, data }), (error) => ({ ok: false, error })));

/** Le bozze che non si sono scritte: chiudendo la finestra si riprova. */
const perse = new Map();
/** L'elenco serve a ritrovare le bozze senza una scheda (nuove, o di una scheda eliminata intanto). L'ultima è la più recente. Si scrive prima della bozza:
 *  un nome senza la sua bozza si salta, una bozza senza il suo nome non si ritrova più. */
export const tieni = (chiave, b) => inFila(async () => {
  perse.set(chiave, b); if (await altrui(chiave)) throw { code: "bozza_altrove", message: ALTRA };
  // Con l'elenco guasto la bozza si scrive lo stesso, e poi lo si dice.
  let no = null; try { const l = await elenco(); if (l.at(-1) !== chiave) await metti(ELENCO, [...l.filter((x) => x !== chiave), chiave]); } catch (e) { no = e; }
  await metti(chiave, b); ricorda(chiave, b); if (no) throw no; perse.delete(chiave);
});
export const lascia = (chiave) => inFila(async () => { perse.delete(chiave); if (await altrui(chiave)) return; await togli(chiave); mie.delete(chiave); const l = await elenco(); if (l.includes(chiave)) await metti(ELENCO, l.filter((x) => x !== chiave)); });
export const bozza = (chiave) => inFila(async () => ricorda(chiave, vera(await valore(chiave))));
/** Quando tutto ciò che si è chiesto di scrivere è scritto, o rifiutato. */
export const finite = async () => { for (let f; f !== fila;) { f = fila; await f; } };
/** Prima di chiudere: falso se una bozza non si riesce a scrivere. */
export const alSicuro = async () => { await finite(); for (const [k, b] of [...perse]) await tieni(k, b); return !perse.size; };
/** La bozza lasciata a metà più di recente: `data` è { chiave, b }, oppure null. */
export const ultima = (schede) => inFila(async () => {
  const vecchia = vera(await valore(COMUNE)); let l = await elenco();
  if (vecchia) {
    // Dove va: al posto della sua scheda, o, se non ne ha una o lì ce n'è già una diversa e più recente, in un posto suo. Il posto dice da dove viene: se
    // l'altra volta si è scritta e non si è tolta da qui si riconosce da quello, non dal contenuto, che può essere uguale a quello di un'altra scheda.
    const { id, ...nuda } = vecchia, k = id == null ? null : chiaveDi(id), messa = `${COMUNE}.nuova-di-prima-${id ?? "senza"}`, qui = k && vera(await valore(k)), la = vera(await valore(messa));
    if (!(qui && forma(qui) === forma(vecchia)) && !(la && forma(la) === forma(nuda))) {
      // Con il suo numero si riaprirebbe l'altra: resta come scheda nuova, e viene dopo.
      const n = k && !qui ? k : la ? chiaveNuova() : messa, altri = l.filter((x) => x !== n);
      await metti(ELENCO, l = qui ? [n, ...altri, ...(l.includes(k) ? [] : [k])] : [...altri, n]); await metti(n, n === k ? vecchia : nuda);
    }
    await togli(COMUNE);
  }
  for (const chiave of new Set([...l.reverse(), ...schede.map(chiaveDi)])) { const b = vera(await valore(chiave)); if (b) { ricorda(chiave, b); return { chiave, b }; } }
  return null;
});
