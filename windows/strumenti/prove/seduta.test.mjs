// La seduta in corso (ui/viste/seduta*.js), con la pagina vera e un nucleo finto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(); let w, guasta = false, attesa = 0;
const serie = () => w.exercises.flatMap((e) => e.sets), nuova = () => ({ id: 1, name: "Spinta A", elapsed_s: 0, sets_done: 0, sets_total: 2, volume_kg: 0, exercises: [{ exercise_id: 1, name: "Esercizio di prova", muscle: "Petto", rest_s: 90, goal: { reps_min: 8, reps_max: 8, rir: 2 }, previous: [], sets: [1, 2].map((id) => ({ id, set_type: "working", load_kg: 60, reps: 8, rir: null, done: 0, target_reps: 8, target_rir: 2 })) }] });
const p = pagina({ ...st, "system.data_version": () => ({ version: 1 }), "training.workout.active": () => w, "training.workout.plan_changes": () => ({ changes: [{ kind: "sets", name: "Esercizio di prova", from: 3, to: 2 }], plan: { x: 1 } }),
  "training.set.update": async ({ id, ...a }) => { if (guasta) throw new Error("disco pieno"); if (attesa) await lento(attesa); for (const x of serie()) if (x.id === id || (a.propagate && x.id > id && !x.done)) Object.assign(x, x.id === id ? { ...a, done: +(a.done ?? x.done) } : { load_kg: a.load_kg }); w.sets_done = serie().filter((x) => x.done).length; return {}; },
  "training.workout.after_set": () => ({ rest_s: 90, next: { exercise_id: 1 } }), "training.workout.finish": () => { const r = { ...w, duration_s: 60 }; w = null; return r; }, "training.workout.plan_apply": async () => { await lento(80); return { items: [] }; } });
const nulla = new Proxy(function () {}, { get: (_, k) => (k === Symbol.toPrimitive ? () => 0 : nulla), apply: () => nulla, construct: () => nulla, set: () => true });
Object.assign(globalThis, { devicePixelRatio: 1, innerWidth: 1280, innerHeight: 800, Path2D: nulla, history: { replaceState() {} } }); Object.assign(p.radice.constructor.prototype, { getContext: () => nulla, scrollTo() {} });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Seduta } = await import("../../ui/viste/seduta.js"), { recupero } = await import("../../ui/viste/seduta-recupero.js");
let aperta = false; const disegna = () => aperta && render(html`<${Seduta} />`, p.radice); N.alDisegno(disegna);
const spunta = (i = 0) => p.radice.tutti.filter((x) => x.nodeName === "input" && /per spuntarla/.test(x.attr["aria-label"] ?? ""))[i], segna = async () => { const x = spunta(); x.checked = true; x.gesto("change"); await p.quieto(200); };
beforeEach(async () => { aperta = false; render(null, p.radice); recupero.salta(); await p.quieto(); w = nuova(); guasta = false; attesa = 0; p.chiamate.length = 0; N.aggiorna(); aperta = true; disegna(); await p.quieto(150); });

test("Invio e poi l'uscita dal campo scrivono una volta sola, e ciò che si scrive intanto resta", async () => {
  const c = p.trova("Serie 1, Carico (kg)"); attesa = 60; c.scrive("65"); await p.quieto(); c.gesto("keydown", { key: "Enter" }); c.gesto("blur"); await p.quieto(20); c.scrive("67"); await p.quieto(200);
  assert.equal(p.quante("training.set.update"), 1); assert.deepEqual(serie().map((x) => x.load_kg), [65, 65]); assert.equal(c.value, "67");
});
test("la serie fatta avvia il recupero; se non si salva resta «Riprova»", async () => {
  guasta = true; await segna(); assert.equal(w.sets_done, 0); assert.equal(recupero.fine, null); assert.ok(p.trova("Riprova"));
  guasta = false; p.trova("Riprova").gesto("click"); await p.quieto(250); assert.equal(w.sets_done, 1); assert.ok(recupero.restano() > 80); assert.equal(st.v.rest.total, 90); assert.ok(!p.trova("Riprova"));
});
test("chiusa la seduta il riepilogo resta, anche se la scheda si salva con calma", async () => {
  await segna(); p.trova("Termina la seduta").gesto("click"); await p.quieto(150); p.trova("Sì").gesto("click"); await p.quieto(); p.trova("Termina e salva").gesto("click"); await p.quieto(400);
  assert.equal(p.quante("training.workout.plan_apply"), 1); assert.match(p.radice.textContent, /Seduta salvata/);
  assert.equal((await import("../../ui/nav.js")).nav.vista === "trainHome", false);
});
test("senza una risposta la scheda resta com'è", async () => {
  await segna(); p.trova("Termina la seduta").gesto("click"); await p.quieto(150); p.trova("Termina e salva").gesto("click"); await p.quieto(300); assert.equal(p.quante("training.workout.plan_apply"), 0); assert.match(p.radice.textContent, /Seduta salvata/);
});
