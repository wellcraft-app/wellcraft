// Le bozze non salvate delle schede: una per scheda, come sull'iPhone (apple/App/TrainingHome.swift, taDraft), e una per ogni scheda nuova. Prima ce n'era
// una sola in `program.draft.mac` e due finestre se la toglievano a vicenda: quella rimasta lì si legge ancora.
// Una bozza resta finché le modifiche non sono salvate o scartate: riprenderla non la cancella.
// Ogni comando risponde { ok, data | error }: «non si legge» non è «non c'è». Un elenco non letto non si riscrive, o le bozze che nominava si perderebbero.
import { calcola } from "../nucleo.js";

const COMUNE = "program.draft.mac", ELENCO = COMUNE + ".elenco";
export const chiaveDi = (id) => `${COMUNE}.${id}`;
export const chiaveNuova = () => chiaveDi("nuova-" + Math.random().toString(36).slice(2));
const chiedi = async (cmd, args) => { const r = await calcola(cmd, args); if (!r.ok) throw r.error; return r.data; };
const valore = async (key) => (await chiedi("training.state.get", { key }))?.value ?? null, metti = (key, value) => chiedi("training.state.set", { key, value }), togli = (key) => chiedi("training.state.clear", { key });
const vera = (b) => (b && typeof b === "object" && Array.isArray(b.days) ? b : null), elenco = async () => { const l = await valore(ELENCO); return Array.isArray(l) ? l : []; };
let fila = Promise.resolve();
const inFila = (fai) => (fila = fila.then(fai).then((data) => ({ ok: true, data }), (error) => ({ ok: false, error })));

/** L'elenco serve a ritrovare le bozze senza una scheda (nuove, o di una scheda eliminata intanto). L'ultima è la più recente. */
export const tieni = (chiave, b) => inFila(async () => { await metti(chiave, b); const l = await elenco(); if (l.at(-1) !== chiave) await metti(ELENCO, [...l.filter((x) => x !== chiave), chiave]); });
export const lascia = (chiave) => inFila(async () => { await togli(chiave); const l = await elenco(); if (l.includes(chiave)) await metti(ELENCO, l.filter((x) => x !== chiave)); });
export const bozza = (chiave) => inFila(async () => vera(await valore(chiave)));
/** La bozza lasciata a metà più di recente: `data` è { chiave, b }, oppure null. */
export const ultima = (schede) => inFila(async () => {
  const vecchia = vera(await valore(COMUNE)); let l = await elenco();
  if (vecchia) {
    const k = vecchia.id == null ? chiaveNuova() : chiaveDi(vecchia.id);
    if (!vera(await valore(k))) { await metti(k, vecchia); await metti(ELENCO, l = [...l.filter((x) => x !== k), k]); }
    if (vera(await valore(k))) await togli(COMUNE);
  }
  for (const chiave of new Set([...l.reverse(), ...schede.map(chiaveDi)])) { const b = vera(await valore(chiave)); if (b) return { chiave, b }; }
  return null;
});
