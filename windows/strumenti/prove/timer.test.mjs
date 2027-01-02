// Il timer (ui/viste/timer.js) con un nucleo finto: errori di scrittura, ora d'inizio, doppio clic.
import { test, mock, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const via = new Date(2026, 11, 4, 17, 12, 0).getTime(); mock.timers.enable({ apis: ["Date"], now: via });
const st = statoFinto(), storico = []; let guasto = null, attesa = 0;
const forse = (cmd, fai) => async (a) => { if (attesa) await lento(attesa); if (guasto === cmd) throw new Error("Disco pieno"); return fai(a); };
pagina({ "training.state.get": forse("get", st["training.state.get"]), "training.state.set": forse("set", st["training.state.set"]), "training.state.clear": forse("clear", st["training.state.clear"]),
  "training.timer.build": () => ({ segments: [{ label: "Lavoro", kind: "work", seconds: 60 }, { label: "Recupero", kind: "rest", seconds: 30 }, { label: "Lavoro", kind: "work", seconds: 60 }], total_s: 150 }),
  "training.history.list": forse("list", ({ kind, month }) => storico.map((a, i) => ({ id: i + 1, ...a })).filter((a) => a.kind === kind && a.started_at.startsWith(month))),
  "training.activity.save": forse("save", (a) => { storico.push(a); return { id: storico.length }; }) });   // come core/src/training.rs: due richieste, due attività
const { timer, cambiaAllenamento } = await import("../../ui/viste/timer.js"), N = await import("../../ui/nucleo.js");
const passano = (s) => mock.timers.setTime(Date.now() + s * 1000), quieto = () => new Promise((f) => setTimeout(f, 40));
beforeEach(() => { timer.riposa(); for (const k in st.v) delete st.v[k]; st.v.settings = { sound: false }; storico.length = 0; guasto = null; attesa = 0; N.stato.errore = null; mock.timers.setTime(via); });

test("saltare le fasi non sposta l'ora d'inizio nello Storico", async () => {
  assert.equal(await timer.avvia("Prova", "tabata", {}), true); passano(10);
  timer.avanti(); await quieto(); assert.equal(timer.fase.i, 1); timer.avanti(); await quieto(); assert.equal(timer.fase.i, 2); passano(5); timer.batti(); timer.indietro(); await quieto(); passano(12); timer.batti();
  await timer.salva(); assert.equal(storico[0].started_at.slice(0, 16), "2026-12-04T17:12"); assert.equal(timer.tipo, null);
});
test("due clic su «Salva nello storico» scrivono un'attività sola", async () => {
  await timer.avvia("Prova", "tabata", {}); passano(200); timer.batti(); attesa = 20;
  await Promise.all([timer.salva(), timer.salva()]); assert.equal(storico.length, 1); assert.deepEqual(Object.keys(st.v), ["settings"]);
});
test("un timer che non si può scrivere non parte, e lo dice", async () => {
  guasto = "set"; assert.equal(await timer.avvia("Prova", "tabata", {}), false); assert.equal(timer.tipo, null); assert.equal(N.stato.errore.message, "Disco pieno");
  guasto = null; assert.equal(await timer.avvia("Prova", "tabata", {}), true); assert.equal(st.v.timer2.name, "Prova");
});
test("una pausa non scritta si vede, resta e si può riprovare", async () => {
  await timer.avvia("Prova", "tabata", {}); passano(10); guasto = "set"; timer.alterna(); await quieto();
  assert.equal(timer.guasto, "Disco pieno"); assert.ok(timer.pausa); await timer.sveglia(); assert.ok(timer.pausa, "lo stato vecchio dell'archivio non la cancella");
  guasto = null; await timer.riprova(); assert.equal(timer.guasto, null); assert.ok(st.v.timer2.paused_at);
});
test("se dopo il salvataggio il timer non si chiude, riprovando non si scrive due volte", async () => {
  await timer.avvia("Prova", "tabata", {}); passano(200); timer.batti(); guasto = "clear"; await timer.salva();
  assert.equal(storico.length, 1); assert.equal(timer.guasto, "Disco pieno"); assert.equal(timer.tipo, "timer");
  guasto = null; await timer.riprova(); assert.equal(storico.length, 1); assert.equal(timer.tipo, null);
});
test("due modifiche vicine alle impostazioni valgono entrambe; se la lettura non riesce non si scrive", async () => {
  attesa = 10; await Promise.all([cambiaAllenamento({ auto_rest: false }), cambiaAllenamento((v) => ({ rest_default: v.rest_default + 15 })), cambiaAllenamento((v) => ({ rest_default: v.rest_default + 15 }))]);
  assert.deepEqual([st.v.settings.auto_rest, st.v.settings.rest_default, st.v.settings.sound], [false, 120, false]);
  guasto = "get"; const prima = structuredClone(st.v.settings), r = await cambiaAllenamento({ sound: true }); assert.equal(r.ok, false); assert.deepEqual(st.v.settings, prima); assert.equal(N.stato.errore.message, "Disco pieno");
});
test("se il timer non si legge resta quello che c'è; se non c'è più si azzera", async () => {
  await timer.avvia("Prova", "tabata", {}); passano(10); timer.batti(); guasto = "get"; await timer.sveglia(); assert.equal(timer.tipo, "timer"); assert.equal(timer.trascorsi, 10);
  guasto = null; delete st.v.timer2; await timer.sveglia(); assert.equal(timer.tipo, null);
});
test("salvato ma non chiuso, e riaperta l'app: salvando di nuovo l'attività resta una", async () => {
  await timer.avvia("Prova", "tabata", {}); passano(200); timer.batti(); guasto = "clear"; await timer.salva(); assert.equal(storico.length, 1);
  guasto = null; timer.riposa(); await timer.sveglia(); assert.equal(timer.tipo, "timer", "l'archivio lo ha ancora");
  await timer.salva(); assert.equal(storico.length, 1); assert.equal(timer.tipo, null); assert.ok(!st.v.timer2);
  await timer.avvia("Prova", "tabata", {}); passano(200); timer.batti(); await timer.salva(); assert.equal(storico.length, 2, "un altro timer è un'altra attività");
});
test("lo stesso timer salvato da due finestre insieme è un'attività sola", async () => {
  let fila = Promise.resolve(); if (!navigator.locks) Object.defineProperty(navigator, "locks", { value: { request: (_, fai) => (fila = fila.then(fai)) } });   // come nel browser: uno alla volta fra le finestre
  const { timer: altro } = await import("../../ui/viste/timer.js?altra-finestra");
  await timer.avvia("Prova", "tabata", {}); await altro.sveglia(); assert.equal(altro.tipo, "timer"); passano(200); timer.batti(); altro.batti(); attesa = 20;
  await Promise.all([timer.salva(), altro.salva()]); attesa = 0; assert.equal(storico.length, 1); assert.deepEqual([timer.tipo, altro.tipo], [null, null]); assert.ok(!st.v.timer2);
  // Chiuso di qua e cominciatone un altro: «Salva» di là non tocca quello nuovo.
  await timer.avvia("Primo", "tabata", {}); await altro.sveglia(); passano(200); timer.batti(); await timer.salva(); await timer.avvia("Secondo", "tabata", {}); await altro.salva();
  assert.equal(storico.length, 2); assert.equal(st.v.timer2.name, "Secondo"); assert.equal(altro.nome, "Secondo"); await altro.scarta(); await timer.scarta();   // un timer acceso terrebbe aperta la prova
});
