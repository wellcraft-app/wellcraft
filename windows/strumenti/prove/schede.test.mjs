// Le bozze delle schede (ui/viste/schede.js), con la pagina vera e un nucleo finto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(), schede = {}; let attesa = 0, prossimo = 10, guasto = () => false;
const forse = (cmd) => (a) => { if (guasto(cmd, a.key)) throw new Error("Archivio occupato"); return st[cmd](a); };
const p = pagina({ ...Object.fromEntries(["get", "set", "clear"].map((x) => ["training.state." + x, forse("training.state." + x)])),
  "training.programs.list": () => Object.values(schede).map((x) => ({ id: x.id, name: x.name, days: x.days.length, active: x.id === 1 })),
  "training.programs.get": ({ id }) => schede[id], "system.data_version": () => ({ version: 1 }),
  "training.programs.save": async (a) => { if (attesa) await lento(attesa); const id = a.id ?? prossimo++; schede[id] = { ...schede[id], ...a, id }; return { id }; },
});
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { Programmi } = await import("../../ui/viste/schede.js");
const giorno = () => [{ name: "Giorno A", exercises: [] }], copia = (id) => ({ id, name: "Scheda " + id, days: giorno() });
let aperta = false; const disegna = () => aperta && render(html`<${Programmi} />`, p.radice); N.alDisegno(disegna);
const apri = async () => { aperta = true; disegna(); await p.quieto(); await p.quieto(); }, chiudi = async () => { aperta = false; render(null, p.radice); await p.quieto(); };
const nome = () => p.trova("Nome della scheda"), bozze = () => Object.entries(st.v).filter(([, b]) => Array.isArray(b?.days)).map(([k, b]) => [k, b.name]);
beforeEach(async () => { await chiudi(); for (const k in st.v) delete st.v[k]; for (const k in schede) delete schede[k]; schede[1] = copia(1); schede[2] = copia(2); nav.richiesta = null; attesa = 0; guasto = () => false; N.stato.errore = null; N.aggiorna(); await p.quieto(); });

test("ciò che si scrive mentre la scheda si salva non sparisce", async () => {
  await apri(); assert.equal(nome().value, "Scheda 1");
  nome().scrive("Prima"); await p.quieto(); attesa = 80;
  p.trova("Salva").gesto("click"); await p.quieto(30); nome().scrive("Prima e dopo"); await p.quieto(250);
  assert.equal(schede[1].name, "Prima"); assert.equal(nome().value, "Prima e dopo"); assert.ok(!p.trova("Salva").disabled, "resta da salvare");
  attesa = 0; p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(schede[1].name, "Prima e dopo"); assert.equal(Object.keys(schede).length, 2);
});
test("una scheda nuova cambiata mentre si salva non diventa due schede", async () => {
  delete schede[1]; delete schede[2]; st.v["program.draft.mac"] = { name: "Nuova", days: giorno() }; N.aggiorna(); await apri(); assert.equal(nome().value, "Nuova");
  attesa = 80; p.trova("Salva").gesto("click"); await p.quieto(30); nome().scrive("Nuova bis"); await p.quieto(250); attesa = 0;
  p.trova("Salva").gesto("click"); await p.quieto(150); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova bis"]);
});
test("la bozza ripresa resta finché non è salvata", async () => {
  st.v["program.draft.mac.1"] = { ...copia(1), name: "A metà" }; await apri();
  assert.equal(nome().value, "A metà"); assert.deepEqual(bozze(), [["program.draft.mac.1", "A metà"]], "riprenderla non la cancella");
  p.trova("Salva").gesto("click"); await p.quieto(200); assert.equal(schede[1].name, "A metà"); assert.deepEqual(bozze(), []);
});
test("la bozza di prima, con la chiave comune, si legge ancora e non si perde", async () => {
  st.v["program.draft.mac"] = { ...copia(2), name: "Vecchia" }; await apri();
  assert.equal(nome().value, "Vecchia"); assert.deepEqual(bozze(), [["program.draft.mac.2", "Vecchia"]]);
});
test("due schede, due bozze: l'una non sostituisce l'altra", async () => {
  await apri(); nome().scrive("Uno cambiata"); await p.quieto(); await chiudi();
  nav.richiesta = { tipo: "scheda", dato: 2 }; await apri(); await p.quieto();
  assert.equal(nome().value, "Scheda 2"); nome().scrive("Due cambiata"); await p.quieto(); await chiudi();
  assert.deepEqual(bozze().sort(), [["program.draft.mac.1", "Uno cambiata"], ["program.draft.mac.2", "Due cambiata"]]);
});
test("la bozza di una scheda eliminata intanto torna come scheda nuova", async () => {
  st.v["program.draft.mac.7"] = { ...copia(7), name: "Orfana" }; st.v["program.draft.mac.elenco"] = ["program.draft.mac.7"]; await apri(); assert.equal(nome().value, "Orfana");
  p.trova("Salva").gesto("click"); await p.quieto(200); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Scheda 1", "Scheda 2", "Orfana"]); assert.deepEqual(bozze(), []);
});
const ELENCO = "program.draft.mac.elenco";
test("un elenco che non si legge non si riscrive, e lo si dice", async () => {
  st.v[ELENCO] = ["program.draft.mac.nuova-a"]; await apri(); await p.quieto(); guasto = (cmd, k) => cmd.endsWith("get") && k === ELENCO;
  nome().scrive("Cambiata"); await p.quieto(1500); assert.deepEqual(st.v[ELENCO], ["program.draft.mac.nuova-a"]); assert.equal(st.v["program.draft.mac.1"].name, "Cambiata", "la bozza c'è lo stesso");
  assert.ok(p.radice.textContent.includes("Archivio occupato")); guasto = () => false; nome().scrive("Cambiata bis"); await p.quieto(1500);
  assert.deepEqual(st.v[ELENCO], ["program.draft.mac.nuova-a", "program.draft.mac.1"]);
});
test("una scheda la cui bozza non si legge non si apre come se non ci fosse", async () => {
  st.v["program.draft.mac.1"] = { ...copia(1), name: "A metà" }; guasto = (cmd, k) => cmd.endsWith("get") && k === "program.draft.mac.1"; await apri();
  assert.equal(nome(), undefined); assert.equal(N.stato.errore.message, "Archivio occupato"); assert.equal(st.v["program.draft.mac.1"].name, "A metà");
});
const tre = () => { schede[1].days[0].exercises = ["Uno", "Due", "Tre"].map((name, i) => ({ exercise_id: i + 1, name, sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 90 })); N.aggiorna(); };
const scegli = async (n) => { const c = p.radice.tutti.find((x) => x.nodeName === "input" && x.attr["aria-label"]?.endsWith(": " + n) || x.nodeName === "input" && x.parentNode?.textContent?.endsWith(": " + n)); c.checked = true; c.gesto("change"); await p.quieto(); };
const premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(); }, nomi = async () => { await premi("Salva"); await p.quieto(150); return schede[1].days[0].exercises.map((x) => x.name); };
test("spostato un esercizio, la spunta lo segue: si toglie lui", async () => {
  tre(); await apri(); await scegli("Uno"); await premi("Sposta giù Uno"); await premi("Togli dalla scheda"); assert.deepEqual(await nomi(), ["Due", "Tre"]);
});
test("tolto un esercizio con il «meno», le altre spunte restano sui loro", async () => {
  tre(); await apri(); await scegli("Due"); await premi("Togli Uno"); await premi("Togli dalla scheda"); assert.deepEqual(await nomi(), ["Tre"]);
});
test("tolto con il «meno» l'esercizio spuntato, nessun altro resta scelto", async () => {
  tre(); await apri(); await scegli("Uno"); await premi("Togli Uno"); assert.equal(p.trova("Togli dalla scheda"), undefined);
});
test("se la bozza nuova non si scrive, quella di prima resta; appena si scrive, va via", async () => {
  delete schede[1]; delete schede[2]; const k = "program.draft.mac.nuova-a"; st.v[k] = { name: "Nuova", days: giorno() }; st.v["program.draft.mac.elenco"] = [k]; N.aggiorna(); await apri(); assert.equal(nome().value, "Nuova");
  attesa = 80; p.trova("Salva").gesto("click"); await p.quieto(30); nome().scrive("Nuova bis"); guasto = (cmd, x) => cmd.endsWith("set") && x === "program.draft.mac." + (prossimo - 1); await p.quieto(1500);
  assert.equal(st.v[k]?.name, "Nuova", "l'unica copia non va persa"); guasto = () => false; nome().scrive("Nuova ter"); await p.quieto(1500);
  assert.deepEqual(bozze().map((x) => x[1]), ["Nuova ter"]);
});
