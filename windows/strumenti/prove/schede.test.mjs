// Le bozze delle schede (ui/viste/schede.js), con la pagina vera e un nucleo finto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(), schede = {}; let attesa = 0, prossimo = 10, guasto = () => false;
const attesi = [], impronta = (x) => JSON.stringify([x.name, x.days]);   // come nel nucleo: `revision` in lettura, `expected` in scrittura
const forse = (cmd) => (a) => { if (guasto(cmd, a.key)) throw new Error("Archivio occupato"); return st[cmd](a); };
const p = pagina({ ...Object.fromEntries(["get", "set", "clear"].map((x) => ["training.state." + x, forse("training.state." + x)])),
  "training.programs.list": () => Object.values(schede).map((x) => ({ id: x.id, name: x.name, days: x.days.length, active: x.id === 1 })),
  "training.programs.get": ({ id }) => { if (guasto("training.programs.get")) throw new Error("Archivio occupato"); return schede[id] && { ...schede[id], revision: impronta(schede[id]) }; }, "system.data_version": () => ({ version: 1 }),
  "training.programs.save": async (a) => { if (attesa) await lento(attesa); const { expected, ...dati } = a, id = a.id ?? prossimo++; attesi.push(expected);
    if (expected != null && expected !== impronta(schede[id])) throw { code: "changed", message: "Questa scheda è cambiata altrove" };
    schede[id] = { ...schede[id], ...dati, id }; return { id, revision: impronta(schede[id]) }; },
});
const tasti = new Set(); globalThis.addEventListener = (t, f) => { if (t === "keydown") tasti.add(f); }; globalThis.removeEventListener = (t, f) => { tasti.delete(f); };
Object.assign(globalThis, { innerWidth: 1200, innerHeight: 800, history: { replaceState() {} } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { Programmi, senzaGiorno } = await import("../../ui/viste/schede.js");
const B = await import("../../ui/viste/schede-bozze.js"), da = (id) => ({ da: B.impronta?.(copia(id)) });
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
test("in tabella un numero fuori dai limiti si segna e la scheda resta com'era", async () => {
  schede[1].days = [{ name: "Giorno A", exercises: [{ exercise_id: 1, name: "Panca", sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120, load_kg: 60 }] }]; N.aggiorna(); await apri();
  const c = () => p.trova("Carico (kg), Panca"), lascia = async (t) => { c().scrive(t); await p.quieto(); c().gesto("blur"); await p.quieto(); };
  await lascia("5000"); assert.equal(c().attr["aria-invalid"], "true"); p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(schede[1].days[0].exercises[0].load_kg, 60);
  await lascia("70"); assert.equal(c().attr["aria-invalid"], undefined); p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(schede[1].days[0].exercises[0].load_kg, 70);
});
const conPanca = async (altro = {}) => { schede[1].days = [{ name: "Giorno A", exercises: [{ exercise_id: 1, name: "Panca", sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120, load_kg: 60, ...altro }] }]; N.aggiorna(); await apri(); };
/** Come alla tastiera: una battuta alla volta, con il disegno in mezzo. */
const batte = async (c, t) => { for (let i = 1; i <= t.length; i++) { c().scrive(t.slice(0, i)); await p.quieto(); } }, lascia = async (c) => { c().gesto("blur"); await p.quieto(); }, panca = () => schede[1].days[0].exercises[0];
test("riscrivere «12» su 12 non è una modifica: gli obiettivi delle singole serie restano", async () => {
  await conPanca({ set_list: [{ reps_max: 12 }, { reps_max: 10 }] }); const c = () => p.trova("Rip. max, Panca"), n = p.quante("training.programs.save");
  await batte(c, "12"); await lascia(c); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n); assert.equal(panca().set_list.length, 2);
  await batte(c, "12"); c().gesto("keydown", { key: "Enter" }); await p.quieto(); nome().scrive("Altro nome"); await p.quieto(); await premi("Salva"); await p.quieto(150); assert.equal(schede[1].name, "Altro nome"); assert.equal(panca().set_list.length, 2);
  await batte(c, "11"); await lascia(c); await premi("Salva"); await p.quieto(150); assert.equal(panca().reps_max, 11); assert.equal(panca().set_list, null, "un valore diverso sì");
});
test("5000 kg scritto cifra per cifra: la cella resta segnata, «Salva» si ferma e il carico resta 60", async () => {
  await conPanca(); const c = () => p.trova("Carico (kg), Panca"), n = p.quante("training.programs.save"); nome().scrive("Altro nome"); await p.quieto();
  await batte(c, "5000"); await lascia(c); assert.equal(c().value, "5000"); assert.equal(c().attr["aria-invalid"], "true"); await premi("Salva"); await p.quieto(150);
  assert.equal(p.quante("training.programs.save"), n); assert.equal(panca().load_kg, 60); assert.match(p.radice.textContent, /fuori dai limiti|out of range/);
  await batte(c, "70"); await lascia(c); assert.doesNotMatch(p.radice.textContent, /fuori dai limiti|out of range/); await premi("Salva"); await p.quieto(150); assert.equal(panca().load_kg, 70); assert.equal(schede[1].name, "Altro nome");
});
test("«Salva» con il cursore ancora nella cella prende il numero scritto", async () => {
  await conPanca(); const c = () => p.trova("Carico (kg), Panca"); await batte(c, "75"); assert.ok(!p.trova("Salva").disabled); const x = c(); x.blur = () => x.gesto("blur"); document.activeElement = x;
  try { await premi("Salva"); await p.quieto(150); } finally { document.activeElement = null; } assert.equal(panca().load_kg, 75);
});
test("uscendo dalla pagina una cella a metà resta nella bozza", async () => {
  await conPanca(); const c = () => p.trova("Carico (kg), Panca"); await batte(c, "75"); const x = c(); x.blur = () => x.gesto("blur"); document.activeElement = x; await chiudi(); document.activeElement = null; await p.quieto(100);
  assert.equal(st.v["program.draft.mac.1"].days[0].exercises[0].load_kg, 75);
});
test("una cella sbagliata non passa a un'altra scheda, e prima si chiede", async () => {
  schede[2].days = [{ name: "Giorno A", exercises: [{ exercise_id: 1, name: "Panca", sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120, load_kg: 40 }] }]; await conPanca(); const c = () => p.trova("Carico (kg), Panca");
  await batte(c, "5000"); await lascia(c); nav.chiedi("scheda", 2); await p.quieto(20); await premi("Scarta le modifiche"); await p.quieto(100); assert.equal(nome().value, "Scheda 2"); assert.equal(c().value, "40"); assert.equal(c().attr["aria-invalid"], undefined);
});
test("una scheda nuova cambiata mentre si salva non diventa due schede", async () => {
  delete schede[1]; delete schede[2]; st.v["program.draft.mac"] = { name: "Nuova", days: giorno() }; N.aggiorna(); await apri(); assert.equal(nome().value, "Nuova");
  attesa = 80; p.trova("Salva").gesto("click"); await p.quieto(30); nome().scrive("Nuova bis"); await p.quieto(250); attesa = 0;
  p.trova("Salva").gesto("click"); await p.quieto(150); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova bis"]);
});
test("la bozza ripresa resta finché non è salvata", async () => {
  st.v["program.draft.mac.1"] = { ...copia(1), name: "A metà", ...da(1) }; await apri();
  assert.equal(nome().value, "A metà"); assert.deepEqual(bozze(), [["program.draft.mac.1", "A metà"]], "riprenderla non la cancella");
  p.trova("Salva").gesto("click"); await p.quieto(200); assert.equal(schede[1].name, "A metà"); assert.deepEqual(bozze(), []);
});
test("la bozza di prima, con la chiave comune, si legge ancora e non si perde", async () => {
  st.v["program.draft.mac"] = { ...copia(2), name: "Vecchia" }; await apri();
  assert.equal(nome().value, "Vecchia"); assert.deepEqual(bozze(), [["program.draft.mac.2", "Vecchia"]]);
});
test("la bozza di prima, se della stessa scheda ce n'è una nuova e diversa, si tiene con una chiave sua", async () => {
  const K = "program.draft.mac", nuova = { ...copia(1), name: "Nuova", ...da(1) }; st.v[K] = { ...copia(1), name: "Vecchia" }; st.v[K + ".1"] = nuova; await apri();
  assert.equal(nome().value, "Nuova", "la più recente viene prima"); assert.deepEqual(st.v[K + ".1"], nuova); assert.equal(st.v[K], undefined);
  const [altra] = bozze().find(([, n]) => n === "Vecchia"); assert.match(altra, /\.nuova-/); assert.deepEqual(st.v[K + ".elenco"], [altra, K + ".1"]);
  p.trova("Salva").gesto("click"); await p.quieto(200); await chiudi(); await apri(); assert.equal(nome().value, "Vecchia", "si ritrova, come scheda nuova");
  p.trova("Salva").gesto("click"); await p.quieto(200); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova", "Scheda 2", "Vecchia"]); assert.deepEqual(bozze(), []);
});
test("la bozza di prima uguale a quella nuova si toglie, e una tolta a metà non si raddoppia", async () => {
  const K = "program.draft.mac"; st.v[K] = { ...copia(1), name: "Stessa" }; st.v[K + ".1"] = Object.fromEntries(Object.entries(st.v[K]).reverse()); await apri(); assert.deepEqual(bozze(), [[K + ".1", "Stessa"]]); await chiudi();
  st.v[K] = { ...copia(1), name: "Vecchia" }; guasto = (cmd, k) => cmd.endsWith("clear") && k === K; await apri(); await chiudi(); guasto = () => false; await apri();
  assert.deepEqual(bozze().map(([, n]) => n).sort(), ["Stessa", "Vecchia"]); assert.equal(st.v[K], undefined);
});
test("la bozza di prima uguale a quella di un'altra scheda nuova non si butta via", async () => {
  const uguale = { name: "Senza numero", days: giorno() }; st.v[ELENCO] = ["program.draft.mac.nuova-a"]; st.v["program.draft.mac.nuova-a"] = { ...uguale }; st.v["program.draft.mac"] = { ...uguale };
  await apri(); await p.quieto(150); assert.equal(st.v["program.draft.mac"], undefined); assert.equal(bozze().filter(([, n]) => n === "Senza numero").length, 2); assert.equal(st.v[ELENCO].length, 2);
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
test("aperta un'altra scheda mentre la prima si salva, ognuna resta sé stessa", async () => {
  await apri(); nome().scrive("Uno cambiata"); await p.quieto(); attesa = 200; p.trova("Salva").gesto("click"); await p.quieto(20);
  nav.chiedi("scheda", 2); await p.quieto(20); p.trova("Scarta le modifiche").gesto("click"); await p.quieto(60); assert.equal(nome().value, "Scheda 2"); await p.quieto(300); attesa = 0;
  assert.equal(schede[1].name, "Uno cambiata"); assert.equal(nome().value, "Scheda 2"); nome().scrive("Due cambiata"); await p.quieto(); await premi("Salva"); await p.quieto(150);
  assert.deepEqual(Object.values(schede).map((x) => [x.id, x.name]), [[1, "Uno cambiata"], [2, "Due cambiata"]]);
});
test("aperta un'altra scheda subito dopo una modifica, il primo «Annulla» vale per lei", async () => {
  await apri(); nome().scrive("Uno cambiata"); await p.quieto(20); nav.chiedi("scheda", 2); await p.quieto(20); p.trova("Scarta le modifiche").gesto("click"); await p.quieto(60); assert.equal(nome().value, "Scheda 2");
  nome().scrive("Due cambiata"); await p.quieto(20); assert.ok(!p.trova("Annulla").disabled); await premi("Annulla"); assert.equal(nome().value, "Scheda 2");
});
const nuovaScheda = async () => { delete schede[1]; delete schede[2]; st.v["program.draft.mac"] = { name: "Nuova", days: giorno() }; N.aggiorna(); await apri(); }, NON_RILETTA = /salvata, ma non riesco a rileggerla|can’t be read back/;
test("salvata ma non riletta: lo si dice, e un secondo «Salva» non ne fa un'altra", async () => {
  await nuovaScheda(); guasto = (cmd) => cmd === "training.programs.get"; await premi("Salva"); await p.quieto(400); assert.equal(Object.keys(schede).length, 1); assert.match(p.radice.textContent, NON_RILETTA);
  nome().scrive("Nuova bis"); await p.quieto(); await premi("Salva"); await p.quieto(400); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova"], "non si può guardare se è cambiata: non si scrive sopra"); assert.match(p.radice.textContent, /Archivio occupato/);
  guasto = () => false; await premi("Salva"); await p.quieto(400); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova bis"]); N.aggiorna(); await p.quieto(400); assert.doesNotMatch(p.radice.textContent, NON_RILETTA); assert.equal(nome().value, "Nuova bis");
});
test("salvata ma non riletta, mentre si scriveva ancora: resta una scheda, e le modifiche restano da salvare", async () => {
  await nuovaScheda(); guasto = (cmd) => cmd === "training.programs.get"; attesa = 80; p.trova("Salva").gesto("click"); await p.quieto(30); nome().scrive("Nuova bis"); await p.quieto(400); attesa = 0;
  assert.ok(!p.trova("Salva").disabled); guasto = () => false; await premi("Salva"); await p.quieto(400); assert.deepEqual(Object.values(schede).map((x) => x.name), ["Nuova bis"]);
});
test("salvata, non riletta e poi cambiata altrove: il salvataggio dopo chiede", async () => {
  await nuovaScheda(); guasto = (cmd) => cmd === "training.programs.get"; await premi("Salva"); await p.quieto(400); nome().scrive("Nuova bis"); await p.quieto(); const [id] = Object.keys(schede); schede[id] = { ...schede[id], name: "Di là" };
  guasto = () => false; await premi("Salva"); await p.quieto(400); assert.equal(schede[id].name, "Di là"); assert.match(p.radice.textContent, /cambiata altrove|changed elsewhere/); assert.equal(nome().value, "Nuova bis");
});
test("in blocco gli stessi valori non toccano gli obiettivi delle singole serie; uno diverso sì", async () => {
  await conPanca({ set_list: [{ reps_max: 12 }, { reps_max: 10 }] }); const blocco = async (v) => { await scegli("Panca"); await premi("Modifica in blocco…"); await p.quieto(150); p.radice.tutti.filter((n) => n.nodeName === "form" && n.attr.class === "in-blocco" || n.className === "in-blocco").at(-1).tutti.find((n) => n.nodeName === "input").scrive(v); await p.quieto(); p.radice.tutti.filter((n) => n.nodeName === "form").at(-1).gesto("submit"); await p.quieto(150); };
  await blocco("3"); await premi("Salva"); await p.quieto(150); assert.equal(panca().set_list?.length, 2);
  await scegli("Panca"); await blocco("4"); await premi("Salva"); await p.quieto(150); assert.equal(panca().sets, 4); assert.equal(panca().set_list, null);
});
test("tolto un giorno, spunte e note seguono gli esercizi che restano", () => { assert.deepEqual(["0-1", "1-0", "2-3", null].map(senzaGiorno(1)), ["0-1", null, "1-3", null]); });
test("«Annulla» chiude la nota se gli esercizi cambiano posto, e la lascia se cambia solo un numero", async () => {
  const x = (id, name) => ({ exercise_id: id, name, sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120, load_kg: 60 }), nota = (n) => p.trova("Nota e settimane di " + n), aperta = (n) => String(nota(n).attr["aria-expanded"]) === "true";
  schede[1].days = [{ name: "Giorno A", exercises: [x(1, "Panca"), x(2, "Squat")] }]; N.aggiorna(); await apri();
  nota("Panca").gesto("click"); await p.quieto(); assert.ok(aperta("Panca")); const c = p.trova("Carico (kg), Panca"); c.scrive("70"); await p.quieto(); c.gesto("blur"); await p.quieto(); await premi("Annulla"); await p.quieto(); assert.ok(aperta("Panca"), "stesso ordine");
  await new Promise((f) => setTimeout(f, 850)); p.trova("Sposta giù Panca").gesto("click"); await p.quieto(); assert.ok(aperta("Panca"), "segue l'esercizio"); await premi("Annulla"); await p.quieto(); assert.ok(!aperta("Panca") && !aperta("Squat"));
});
const ALTROVE = /cambiata altrove|changed elsewhere/, diLa = async () => { schede[1] = { ...schede[1], days: [...schede[1].days, { name: "Aggiunto là", exercises: [] }] }; N.aggiorna(); await p.quieto(150); };
test("cambiata altrove mentre si scrive: l'avviso resta finché non si sceglie, e salvando si chiede", async () => {
  await apri(); nome().scrive("Mia"); await p.quieto(); await diLa(); assert.match(p.radice.textContent, ALTROVE); nome().scrive("Mia ancora"); await p.quieto(); assert.match(p.radice.textContent, ALTROVE, "scrivere non è scegliere");
  const n = p.quante("training.programs.save"); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n); p.radice.tutti.findLast((x) => x.nodeName === "button" && ["Annulla", "Cancel"].includes(x.textContent.trim())).gesto("click"); await p.quieto(); assert.equal(schede[1].days.length, 2); assert.equal(nome().value, "Mia ancora");
  await premi("Salva"); await p.quieto(150); await premi(p.trova("Salva la mia versione") ? "Salva la mia versione" : "Save my version"); await p.quieto(150); assert.equal(schede[1].name, "Mia ancora"); assert.equal(schede[1].days.length, 1); assert.doesNotMatch(p.radice.textContent, ALTROVE);
});
test("cambiata altrove con una cella a metà: il testo resta, e uscendo dal campo si dice", async () => {
  await conPanca(); const c = () => p.trova("Carico (kg), Panca"); await batte(c, "65"); await diLa(); await p.quieto(150); assert.equal(c().value, "65"); await lascia(c); await p.quieto(200);
  assert.equal(c().value, "65"); assert.match(p.radice.textContent, ALTROVE); assert.equal(schede[1].days.length, 2);
});
test("cambiata altrove con una cella riscritta uguale: uscendo arriva la scheda nuova", async () => {
  await conPanca(); const c = () => p.trova("Carico (kg), Panca"); await batte(c, "60"); await diLa(); await p.quieto(150); await lascia(c); await p.quieto(200); assert.doesNotMatch(p.radice.textContent, ALTROVE); assert.ok(p.radice.tutti.some((x) => x.value === "Aggiunto là"));
});
test("cambiata altrove e non ancora vista: se ne accorge il salvataggio; si può aprire quella salvata", async () => {
  await apri(); nome().scrive("Mia"); await p.quieto(); schede[1] = { ...schede[1], name: "Di là" }; const n = p.quante("training.programs.save"); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n); assert.equal(schede[1].name, "Di là");
  await premi(p.trova("Apri quella salvata") ? "Apri quella salvata" : "Open the saved one"); await p.quieto(200); assert.equal(nome().value, "Di là"); assert.doesNotMatch(p.radice.textContent, ALTROVE); assert.deepEqual(bozze(), []);
});
test("cambiata fra la lettura e la scrittura: il nucleo non scrive, e si chiede; «Salva la mia versione» non porta la revisione", async () => {
  await apri(); nome().scrive("Mia"); await p.quieto(); attesa = 80; p.trova("Salva").gesto("click"); await p.quieto(30); schede[1] = { ...schede[1], days: [...giorno(), { name: "Aggiunto là", exercises: [] }] }; await p.quieto(250); attesa = 0;
  assert.equal(schede[1].name, "Scheda 1"); assert.equal(schede[1].days.length, 2, "quello di là resta"); assert.equal(nome().value, "Mia"); assert.ok(attesi.at(-1));
  await premi(p.trova("Salva la mia versione") ? "Salva la mia versione" : "Save my version"); await p.quieto(150); assert.equal(schede[1].name, "Mia"); assert.equal(attesi.at(-1), undefined); assert.ok(!("revision" in schede[1])); assert.doesNotMatch(p.radice.textContent, ALTROVE);
  nome().scrive("Mia due"); await p.quieto(); await premi("Salva"); await p.quieto(150); assert.equal(schede[1].name, "Mia due", "il salvataggio dopo passa");
});
test("una bozza di prima di `revision` si riapre senza dire che la scheda è cambiata", async () => {
  st.v["program.draft.mac.1"] = { ...copia(1), name: "Di prima", ...da(1) }; await apri(); assert.equal(nome().value, "Di prima"); assert.doesNotMatch(p.radice.textContent, ALTROVE); assert.doesNotMatch(p.radice.textContent, /potrebbe essere cambiata|may have been changed/);
});
test("il conflitto resta anche nella bozza ripresa dopo", async () => {
  await apri(); nome().scrive("Mia"); await p.quieto(); await diLa(); await chiudi(); await p.quieto(100); await apri(); await p.quieto(100); assert.equal(nome().value, "Mia"); assert.match(p.radice.textContent, ALTROVE);
  await premi("Salva"); await p.quieto(150); await premi(p.trova("Salva la mia versione") ? "Salva la mia versione" : "Save my version"); await p.quieto(150); assert.equal(schede[1].name, "Mia"); assert.ok(!("altrove" in schede[1]));
});
test("Ctrl+Z in un campo in cui si scrive è del campo; su una cella ferma vale per la scheda", async () => {
  await conPanca(); nome().scrive("Rinominata"); await p.quieto(); const c = () => p.trova("Carico (kg), Panca"); await batte(c, "7"); let fermati = 0; const z = async (target) => { for (const f of [...tasti]) f({ key: "z", ctrlKey: true, target, preventDefault: () => { fermati++; } }); await p.quieto(); };
  await z(c()); assert.equal(nome().value, "Rinominata"); assert.equal(c().value, "7"); assert.equal(fermati, 0, "resta al campo"); await lascia(c); await new Promise((f) => setTimeout(f, 10)); await z(c()); assert.equal(panca().load_kg, 60); assert.equal(fermati, 1); assert.equal(c().value, "60");
});
test("un indice delle bozze illeggibile non si perde, e le bozze nuove si ritrovano", async () => {
  const E = "program.draft.mac.elenco", rotto = { 0: "program.draft.mac.nuova-vecchia" }; st.v[E] = rotto; const k = B.chiaveNuova();
  assert.ok((await B.tieni(k, { name: "Nuova", days: giorno() })).ok); assert.ok(Object.values(st.v).some((v) => JSON.stringify(v) === JSON.stringify(rotto)), "quello di prima c'è ancora"); assert.equal((await B.ultima([])).data?.chiave, k); await B.lascia(k);
});
test("cambiata altrove mentre la bozza era chiusa: riaprendola si dice, e salvando si chiede", async () => {
  await apri(); nome().scrive("Mia"); await p.quieto(); await chiudi(); await p.quieto(100); assert.equal(st.v["program.draft.mac.1"].name, "Mia"); await apri(); assert.doesNotMatch(p.radice.textContent, ALTROVE, "la stessa di prima"); await chiudi(); await p.quieto(100);
  schede[1] = { ...schede[1], days: [...giorno(), { name: "Aggiunto là", exercises: [] }] }; await apri(); assert.equal(nome().value, "Mia"); assert.match(p.radice.textContent, ALTROVE); const n = p.quante("training.programs.save"); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n); assert.equal(schede[1].days.length, 2);
});
test("una bozza che non dice da quale versione viene chiede prima di sostituire la scheda", async () => {
  st.v["program.draft.mac.1"] = { ...copia(1), name: "Di prima" }; await apri(); assert.equal(nome().value, "Di prima"); assert.match(p.radice.textContent, /potrebbe essere cambiata|may have been changed/); await premi("Salva"); await p.quieto(150); assert.equal(schede[1].name, "Scheda 1");
  await premi(p.trova("Salva la mia versione") ? "Salva la mia versione" : "Save my version"); await p.quieto(150); assert.equal(schede[1].name, "Di prima"); assert.ok(!("da" in schede[1]) && !("altrove" in schede[1])); assert.deepEqual(bozze(), []);
});
test("con modifiche non salvate la scheda non si esporta: uscirebbe quella di prima", async () => {
  await apri(); const voce = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && n.attr.role === "menuitem" && n.textContent.trim() === t), spenta = (t) => voce(t).disabled === true || voce(t).attr.disabled !== undefined;
  const guarda = async () => { await premi("Altro"); voce("Esporta").gesto("click"); await p.quieto(50); const r = ["Scheda in CSV", "Scheda in JSON", "Storico in CSV"].map(spenta); await premi("Altro"); return r; };
  assert.deepEqual(await guarda(), [false, false, false]); nome().scrive("Non salvata"); await p.quieto(); assert.deepEqual(await guarda(), [true, true, false]); await premi("Salva"); await p.quieto(150); assert.deepEqual(await guarda(), [false, false, false]);
});
test("ripetizioni con la virgola: la cella resta segnata, come nella seduta, e non si arrotonda", async () => {
  await conPanca(); const c = () => p.radice.tutti.find((n) => n.attr?.["data-cella"] && /^Serie|^Ripetizioni/.test(n.attr["aria-label"] ?? "")); assert.ok(c()); const era = structuredClone(panca()), n = p.quante("training.programs.save"); nome().scrive("Altro nome"); await p.quieto();
  await batte(c, "8,5"); await lascia(c); assert.equal(c().value, "8,5"); assert.equal(c().attr["aria-invalid"], "true"); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n); assert.match(p.radice.textContent, /non è intero|not whole/);
  await batte(c, "9,0"); await lascia(c); await premi("Salva"); await p.quieto(150); assert.equal(p.quante("training.programs.save"), n + 1); assert.notDeepEqual(panca(), era);
});
