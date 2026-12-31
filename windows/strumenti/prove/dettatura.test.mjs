// La dettatura (ui/dettatura.js): dove si taglia l'ascolto, che cosa finisce nel campo, quando si smette. Voce e trascrizione sono finte.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let stato, mandati, risposte, tracce, permesso, nodo;
const attesa = (ms = 5) => new Promise((r) => setTimeout(r, ms));
pagina({ "voce.stato": () => stato, "voce.scarica": () => null, "voce.annulla": () => null, "voce.trascrivi": async (a) => { mandati.push(a); return { testo: await risposte.shift()?.() ?? "" }; } });
Object.defineProperty(globalThis, "navigator", { configurable: true, value: { mediaDevices: { getUserMedia: async () => { if (permesso) throw Object.assign(new Error("no"), { name: permesso }); const t = { fermo: false, stop() { this.fermo = true; } }; tracce.push(t); return { getTracks: () => [t] }; } } } });
globalThis.AudioContext = class { audioWorklet = { addModule: async () => {} }; createMediaStreamSource() { return { connect() {} }; } async resume() {} async close() {} };
globalThis.AudioWorkletNode = class { port = {}; constructor() { nodo = this; } };
const { Pezzi, Dettatura, unisci } = await import("../../ui/dettatura.js");

const pezzo = (v) => new Float32Array(1024).fill(v), s = (x) => Math.round(x / 0.064);
const parla = (p, v, sec) => { for (let i = 0; i < s(sec); i++) p(pezzo(v)); };
const dillo = (sec = 5) => { parla((x) => nodo.port.onmessage({ data: x }), 0.0002, 0.3); parla((x) => nodo.port.onmessage({ data: x }), 0.2, sec); };
let campo, d; const leggi = () => campo, scrivi = (t) => { campo = t; };
beforeEach(() => { stato = { si_puo: true, pronto: true, peso: 190085487, scarico: null, guasto: null }; mandati = []; risposte = []; tracce = []; permesso = null; campo = ""; d = new Dettatura(() => {}); });

test("il silenzio non si trascrive, e un colpo non è una parola", () => {
  const u = [], p = new Pezzi((x) => u.push(x)); parla((x) => p.metti(x), 0, 40); p.chiudi(); parla((x) => p.metti(x), 0.0005, 40); p.chiudi(); p.metti(pezzo(0.5)); p.chiudi(); assert.equal(u.length, 0);
});
test("si taglia a una pausa dopo quattro secondi, e comunque a ventisette", () => {
  const u = [], p = new Pezzi((x) => u.push(x.length / 16000)), m = (x) => p.metti(x);
  parla(m, 0.0002, 1); parla(m, 0.2, 2); parla(m, 0.0002, 1); assert.equal(u.length, 0); parla(m, 0.2, 2); parla(m, 0.0002, 1); assert.equal(u.length, 1); assert.ok(u[0] > 4 && u[0] < 7);
  for (let i = 0; i < 30; i++) { parla(m, 0.2, 0.9); parla(m, 0.0002, 0.1); } assert.ok(u.length >= 2); assert.ok(Math.max(...u) < 28);
});
test("il testo si aggiunge a ciò che c'è già, nell'ordine in cui è stato detto", async () => {
  campo = "Ciao."; await d.tocca(leggi, scrivi); assert.equal(d.fase, "ascolta");
  risposte = [() => attesa(20).then(() => "Prima."), () => "Seconda."]; dillo(); parla((x) => nodo.port.onmessage({ data: x }), 0.0002, 1); dillo(); d.ferma();
  assert.equal(d.fase, "scrive"); assert.ok(tracce[0].fermo); await attesa(60); assert.equal(campo, "Ciao. Prima. Seconda."); assert.equal(d.fase, "ferma"); assert.equal(mandati.length, 2);
});
test("chi corregge a mano ferma la dettatura, e il suo testo resta com'è", async () => {
  await d.tocca(leggi, scrivi); risposte = [() => attesa(20).then(() => "Tardi.")]; dillo(); parla((x) => nodo.port.onmessage({ data: x }), 0.0002, 1); campo = "mio"; d.cambiato("mio"); assert.equal(d.fase, "ferma"); assert.ok(tracce[0].fermo); await attesa(40); assert.equal(campo, "mio");
  await d.tocca(leggi, scrivi); d.ferma(); await attesa(); assert.equal(d.fase, "ferma");
});
test("un solo campo ascolta alla volta", async () => { const e = new Dettatura(() => {}); await d.tocca(leggi, scrivi); await e.tocca(leggi, scrivi); assert.equal(d.fase, "ferma"); assert.equal(e.fase, "ascolta"); assert.deepEqual(tracce.map((t) => t.fermo), [true, false]); e.lascia(); });
test("senza modello si chiede prima, e il microfono non si apre", async () => { stato.pronto = false; await d.tocca(leggi, scrivi); assert.equal(d.fase, "chiede"); assert.equal(tracce.length, 0); d.no(); assert.equal(d.fase, "ferma"); stato.guasto = "disco"; await d.scarica(); assert.match(d.guasto, /spazio/); });
test("microfono negato, assente o PC non adatto: lo si dice", async () => {
  permesso = "NotAllowedError"; await d.tocca(leggi, scrivi); assert.ok(d.permesso); permesso = "NotFoundError"; await d.tocca(leggi, scrivi); assert.ok(!d.permesso && /non risponde/.test(d.guasto)); stato.si_puo = false; await d.tocca(leggi, scrivi); assert.match(d.guasto, /non è disponibile/); assert.equal(d.fase, "ferma");
});
test("unire non raddoppia gli spazi", () => { assert.equal(unisci("", "a"), "a"); assert.equal(unisci("a ", "b"), "a b"); assert.equal(unisci("a", ""), "a"); });
