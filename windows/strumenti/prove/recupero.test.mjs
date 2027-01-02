// Il recupero fra le serie (ui/viste/seduta-recupero.js): le parole dell'avviso, due finestre, dati cancellati o sostituiti, scritture che non riescono.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";
const p = pagina({}), st = statoFinto(), detti = []; let guasto = null, attesa = 0;
window.__TAURI__ = { core: { invoke: async (nome, args) => {
  if (nome === "avviso_recupero") detti.push([args.titolo, args.testo]); if (nome === "dimentica_avvisi") detti.push(["dimentica"]); if (nome === "avvisi") return { spenti: false };
  if (nome !== "chiama") return null; if (attesa) await lento(attesa); return args.cmd === guasto ? { ok: false, error: { code: "store", message: "Disco pieno" } } : { ok: true, data: st[args.cmd]?.(args.args) ?? null };
} }, event: { listen: async () => () => {} } };
const N = await import("../../ui/nucleo.js"), { avvisi } = await import("../../ui/avvisi.js"), { recupero } = await import("../../ui/viste/seduta-recupero.js"), { recupero: altra } = await import("../../ui/viste/seduta-recupero.js?altra-finestra");
const traUn = (s) => Date.now() / 1000 + s, suonano = () => detti.filter(([t]) => t?.startsWith("Recupero finito")).length;
beforeEach(async () => { guasto = null; attesa = 0; recupero.salta(); altra.salta(); await p.quieto(); await Promise.all([recupero.riprendiSalvato(), altra.riprendiSalvato()]); await p.quieto(); detti.length = 0; N.stato.errore = null; });
after(async () => { guasto = null; recupero.salta(); altra.salta(); await p.quieto(); });

test("il titolo cambia con ciò che viene dopo", async () => {
  for (const t of ["Panca · 60 kg × 8", "Seduta completa: puoi terminare", ""]) { recupero.avvia(90, t); await p.quieto(400); }
  recupero.salta(); await p.quieto(); assert.deepEqual(detti.filter((x) => x[0]), [["Recupero finito, tocca a te", "Panca · 60 kg × 8"], ["Recupero finito", ""], ["Recupero finito", ""]]);
});
test("dati cancellati: il recupero va via in tutte le finestre, con il suo avviso, e non torna nei dati nuovi", async () => {
  recupero.avvia(90, "Panca"); await p.quieto(100); assert.ok(altra.restano() > 80, "l'altra finestra lo segue"); detti.length = 0;
  delete st.v.rest; await avvisi.dimentica(); await p.quieto(100);
  assert.deepEqual([recupero.fine, altra.fine], [null, null]); assert.ok(detti.some(([t]) => t === "dimentica")); assert.equal(suonano(), 0); assert.equal(st.v.rest, undefined);
  recupero.ritocca(15); altra.ritocca(15); altra.pausa(); await p.quieto(100); assert.equal(st.v.rest, undefined);
});
test("dati sostituiti: si riprende il recupero che c'è in quelli nuovi", async () => {
  recupero.avvia(90, "Panca"); await p.quieto(100); detti.length = 0; const end = traUn(40); st.v.rest = { end, total: 60, body: "Squat" };
  await avvisi.dimentica(); await p.quieto(100); assert.deepEqual([recupero.fine, recupero.totale, recupero.testo, altra.fine], [end, 60, "Squat", end]); assert.deepEqual(detti.at(-1), ["Recupero finito, tocca a te", "Squat"]);
});
test("una scrittura ancora in viaggio per i dati di prima non finisce nei nuovi", async () => {
  attesa = 40; recupero.avvia(90, "Panca"); await p.quieto(10); recupero.ritocca(15); delete st.v.rest; recupero.rileggi(true); attesa = 0; await p.quieto(250);
  assert.equal(st.v.rest, undefined); assert.equal(recupero.fine, null);
});
test("un gesto su un recupero che nell'archivio non c'è più non lo rimette", async () => {
  recupero.avvia(90, "Panca"); await p.quieto(100); delete st.v.rest; recupero.ritocca(15); await p.quieto(100); assert.equal(st.v.rest, undefined); assert.equal(recupero.fine, null);
});
test("alla scadenza si toglie solo il proprio: quello più recente dell'altra finestra resta", async () => {
  recupero.avvia(1, "Panca"); await p.quieto(100); const nuovo = { end: traUn(90), total: 90, body: "Squat" }; st.v.rest = nuovo;   // scritto dall'altra, senza che questa lo sappia ancora
  await p.quieto(1200); assert.equal(st.v.rest, nuovo); assert.equal(recupero.fine, nuovo.end);
});
test("«Salta» toglie solo il proprio: quello appena avviato dall'altra finestra resta, con il suo avviso", async () => {
  recupero.avvia(90, "Panca"); await p.quieto(100); const nuovo = { end: traUn(60), total: 60, body: "Squat" }; st.v.rest = nuovo; detti.length = 0;   // questa finestra non lo sa ancora
  recupero.salta(); await p.quieto(150); assert.equal(st.v.rest, nuovo); assert.equal(recupero.fine, nuovo.end); assert.deepEqual(detti.at(-1), ["Recupero finito, tocca a te", "Squat"]);
  recupero.salta(); await p.quieto(100); assert.equal(st.v.rest, undefined); assert.equal(recupero.fine, null);
});
test("alla scadenza il proprio si toglie, e «Recupero finito» resta scritto", async () => {
  recupero.avvia(1, "Panca"); await p.quieto(1300); assert.equal(st.v.rest, undefined); assert.ok(recupero.fine && altra.fine); assert.equal(recupero.restano(), 0);
  const c = new BroadcastChannel("wellcraft.recupero"); c.postMessage("altri dati"); await p.quieto(100); c.close(); assert.deepEqual([recupero.fine, altra.fine], [null, null], "con dati nuovi, detto da un'altra finestra, no");
});
test("il recupero avviato da una finestra non suona e non avvisa due volte", async () => { recupero.avvia(90, "Panca"); await p.quieto(150); assert.ok(altra.fine); assert.equal(suonano(), 1); });
test("se il recupero non si scrive o non si toglie lo si dice, e «Riprova» lo fa", async () => {
  guasto = "training.state.set"; recupero.avvia(90, "Panca"); await p.quieto(); assert.equal(N.stato.errore?.message, "Disco pieno"); assert.ok(recupero.restano() > 80, "il conto va avanti"); assert.equal(st.v.rest, undefined);
  guasto = null; N.stato.errore.riprova(); N.stato.errore = null; await p.quieto(); assert.equal(st.v.rest.total, 90);
  guasto = "training.state.clear"; recupero.salta(); await p.quieto(); assert.equal(N.stato.errore?.message, "Disco pieno"); assert.ok(st.v.rest); guasto = null; N.stato.errore.riprova(); await p.quieto(); assert.equal(st.v.rest, undefined); assert.equal(recupero.fine, null);
});
