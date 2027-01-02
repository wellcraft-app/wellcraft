// La seduta in corso (ui/viste/seduta*.js), con la pagina vera e un nucleo finto.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(); let w, guasta = false, attesa = 0, altrove = false, dopoLento = 0;
const serie = () => w.exercises.flatMap((e) => e.sets), nuova = () => ({ id: 1, name: "Spinta A", elapsed_s: 0, sets_done: 0, sets_total: 2, volume_kg: 0, exercises: [{ exercise_id: 1, name: "Esercizio di prova", muscle: "Petto", rest_s: 90, goal: { reps_min: 8, reps_max: 8, rir: 2 }, previous: [], sets: [1, 2].map((id) => ({ id, set_type: "working", load_kg: 60, reps: 8, rir: null, done: 0, target_reps: 8, target_rir: 2 })) }] });
let nonSiLegge = false, palestra = false, riscaldo = null, recuperoRotto = false; const p = pagina({ ...st, "training.gyms.list": () => (palestra ? [{ id: 1, name: "Casa", active: true, equipment: [] }] : []), "training.gyms.check": () => [{ exercise_id: 1, name: "Primo", alternative: { exercise_id: 9, name: "Altro" } }], "training.state.get": (a) => { if (recuperoRotto && a.key === "rest") throw new Error("Archivio occupato"); return st["training.state.get"](a); }, "system.data_version": () => ({ version: 1 }), "training.workout.active": () => { if (nonSiLegge) throw new Error("Archivio occupato"); return w; }, "training.workout.warmup": () => { if (typeof riscaldo === "string") throw new Error(riscaldo); return riscaldo; }, "training.workout.plan_changes": () => ({ changes: [{ kind: "sets", name: "Esercizio di prova", from: 3, to: 2 }], plan: { x: 1 } }),
  "training.set.update": async ({ id, ...a }) => { if (guasta) throw new Error("disco pieno"); if (attesa) await lento(attesa); for (const x of serie()) if (x.id === id || (a.propagate && x.id > id && !x.done)) Object.assign(x, x.id === id ? { ...a, done: +(a.done ?? x.done) } : { load_kg: a.load_kg }); w.sets_done = serie().filter((x) => x.done).length; return {}; },
  "training.workout.after_set": async ({ set_id }) => { if (dopoLento) await lento(dopoLento); const e = w.exercises.find((y) => y.sets.some((x) => x.id === set_id)), q = e.sets.some((x) => !x.done) ? e : w.exercises.find((y) => y.sets.some((x) => !x.done)); return { rest_s: 90, next: q ? { exercise_id: q.exercise_id } : null }; },
  // Come il nucleo: propone solo se la riserva è scritta, sulle serie dopo non fatte; dice quante ne ha cambiate.
  "training.progression.adapt": ({ set_id }) => { const e = w.exercises.find((y) => y.sets.some((x) => x.id === set_id)), x = e.sets.find((y) => y.id === set_id), l = e.sets.filter((y) => y.id > set_id && !y.done); return x.rir >= 4 && l.length ? { action: "increase", reason: "Motivo.", changes: l.map((y) => ({ set_id: y.id, from: { load_kg: y.load_kg, reps: y.reps }, to: { load_kg: x.load_kg + 5, reps: y.reps } })) } : { action: "keep", changes: [] }; },
  "training.progression.adapt_apply": ({ changes }) => { if (altrove) return { applied: 0 }; for (const c of changes) Object.assign(serie().find((x) => x.id === c.set_id), c.to); return { applied: changes.length }; },
  "training.progression.adapt_undo": ({ changes }) => { for (const c of changes) Object.assign(serie().find((x) => x.id === c.set_id), c.from); return { applied: changes.length }; }, "training.workout.finish": () => { const r = { ...w, duration_s: 60 }; w = null; return r; }, "training.workout.plan_apply": async () => { await lento(80); return { items: [] }; } });
const nulla = new Proxy(function () {}, { get: (_, k) => (k === Symbol.toPrimitive ? () => 0 : nulla), apply: () => nulla, construct: () => nulla, set: () => true });
Object.assign(globalThis, { devicePixelRatio: 1, innerWidth: 1280, innerHeight: 800, Path2D: nulla, history: { replaceState() {} } }); Object.assign(p.radice.constructor.prototype, { getContext: () => nulla, scrollTo() {} });
const tasti = new Set(); globalThis.addEventListener = (t, g) => { if (t === "keydown") tasti.add(g); }; globalThis.removeEventListener = (t, g) => { tasti.delete(g); };
const { italiano } = await import("../../ui/lingua.js"), { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Seduta } = await import("../../ui/viste/seduta.js"), { recupero } = await import("../../ui/viste/seduta-recupero.js"), { campi } = await import("../../ui/viste/seduta-dati.js");
let aperta = false; const disegna = () => aperta && render(html`<${Seduta} />`, p.radice); N.alDisegno(disegna);
const spunta = (i = 0) => p.radice.tutti.filter((x) => x.nodeName === "input" && /per spuntarla/.test(x.attr["aria-label"] ?? ""))[i], segna = async () => { const x = spunta(); x.checked = true; x.gesto("change"); await p.quieto(200); };
beforeEach(async () => { aperta = false; render(null, p.radice); recupero.salta(); await p.quieto(); campi.restano?.([]); w = nuova(); guasta = altrove = false; attesa = dopoLento = 0; p.chiamate.length = 0; N.aggiorna(); aperta = true; disegna(); await p.quieto(150); });
after(() => { aperta = false; render(null, p.radice); recupero.salta(); });   // il battito della pagina terrebbe acceso Node

test("Invio e poi l'uscita dal campo scrivono una volta sola, e ciò che si scrive intanto resta", async () => {
  const c = p.trova("Serie 1, Carico (kg)"); attesa = 60; c.scrive("65"); await p.quieto(); c.gesto("keydown", { key: "Enter" }); c.gesto("blur"); await p.quieto(20); c.scrive("67"); await p.quieto(200);
  assert.equal(p.quante("training.set.update"), 1); assert.deepEqual(serie().map((x) => x.load_kg), [65, 65]); assert.equal(c.value, "67");
});
test("un carico fuori dai limiti si segna e non si scrive", async () => {
  const c = p.trova("Serie 1, Carico (kg)"), lascia = async (t) => { c.scrive(t); await p.quieto(); c.gesto("blur"); await p.quieto(150); };
  await lascia(italiano ? "1.850" : "1,850"); assert.equal(p.quante("training.set.update"), 0); assert.equal(c.attr["aria-invalid"], "true");
  await lascia(italiano ? "62,5" : "62.5"); assert.equal(serie()[0].load_kg, 62.5); assert.equal(c.attr["aria-invalid"], undefined);
});
test("la serie fatta avvia il recupero; se non si salva resta «Riprova»", async () => {
  guasta = true; await segna(); assert.equal(w.sets_done, 0); assert.equal(recupero.fine, null); assert.ok(p.trova("Riprova"));
  guasta = false; p.trova("Riprova").gesto("click"); await p.quieto(250); assert.equal(w.sets_done, 1); assert.ok(recupero.restano() > 80); assert.equal(st.v.rest.total, 90); assert.ok(!p.trova("Riprova"));
});
test("un recupero salvato che non si legge si riprova, e poi torna", async () => {
  recuperoRotto = true;
  const R = await import("../../ui/viste/seduta-recupero.js?da-capo"), fine = Date.now() / 1000 + 60; st.v.rest = { end: fine, total: 90, body: "" };
  await R.recupero.riprendiSalvato(); assert.equal(R.recupero.fine, null); recuperoRotto = false; await R.recupero.riprendiSalvato(); assert.equal(R.recupero.fine, fine); R.recupero.salta(); await p.quieto(50);
});
test("chiusa la seduta il riepilogo resta, anche se la scheda si salva con calma", async () => {
  await segna(); p.trova("Termina la seduta").gesto("click"); await p.quieto(150); p.trova("Sì").gesto("click"); await p.quieto(); p.trova("Termina e salva").gesto("click"); await p.quieto(400);
  assert.equal(p.quante("training.workout.plan_apply"), 1); assert.match(p.radice.textContent, /Seduta salvata/);
  assert.equal((await import("../../ui/nav.js")).nav.vista === "trainHome", false);
});
test("senza una risposta la scheda resta com'è", async () => {
  await segna(); p.trova("Termina la seduta").gesto("click"); await p.quieto(150); p.trova("Termina e salva").gesto("click"); await p.quieto(300); assert.equal(p.quante("training.workout.plan_apply"), 0); assert.match(p.radice.textContent, /Seduta salvata/);
});

// ── Vista concentrata
const esercizio = (id, nome, tipi = ["working", "working"]) => ({ ...nuova().exercises[0], exercise_id: id, name: nome, sets: tipi.map((set_type, i) => ({ ...nuova().exercises[0].sets[0], id: id * 10 + i, set_type })) });
const tocca = async (t, ms = 150) => { const c = p.trova(t); assert.ok(c, `manca «${t}»`); c.gesto("click"); await p.quieto(ms); }, tasto = async (key, altro = {}) => { for (const g of [...tasti]) g({ key, preventDefault() {}, ...altro }); await p.quieto(100); };
const classe = (c) => p.radice.tutti.find((x) => (x.attr?.class ?? x.className ?? "").split(" ").includes(c)), titolo = () => classe("centro-concentrata").tutti.find((x) => x.nodeName === "h2").textContent, spenta = (t) => p.trova(t).attr["aria-disabled"] === "true", proposta = () => classe("proposta-concentrata")?.textContent ?? null, tipo = (x) => p.chiamate.filter((c) => /update|adapt_|after_set|state\.(set|clear)/.test(c.cmd)).length;
const concentra = async (...l) => { w = { ...nuova(), exercises: l }; N.aggiorna(); await p.quieto(100); p.trova("Altro").gesto("click"); await p.quieto(); await tocca("Vista concentrata"); p.chiamate.length = 0; };
const QUATTRO = "4 o più ripetizioni in riserva", tre = () => [esercizio(1, "Primo"), esercizio(2, "Secondo"), esercizio(3, "Terzo")];

test("le frecce guardano gli altri esercizi senza scrivere niente e senza fermare il recupero", async () => {
  await concentra(...tre()); recupero.avvia(90, "x"); await p.quieto(); const fine = recupero.fine; p.chiamate.length = 0; assert.equal(titolo(), "Primo"); assert.ok(spenta("Esercizio precedente") && !spenta("Esercizio successivo"));
  await tocca("Esercizio precedente"); assert.equal(titolo(), "Primo"); await tocca("Esercizio successivo"); assert.equal(titolo(), "Secondo"); await tasto("ArrowRight"); assert.equal(titolo(), "Terzo"); assert.ok(spenta("Esercizio successivo")); await tasto("ArrowRight"); assert.equal(titolo(), "Terzo");
  await tasto("ArrowLeft", { ctrlKey: true }); await tasto("ArrowLeft", { target: { closest: () => ({}) } }); assert.equal(titolo(), "Terzo", "in un campo o con un altro tasto la freccia non è nostra"); await tasto("ArrowLeft"); assert.equal(titolo(), "Secondo"); assert.equal(tipo(), 0); assert.equal(recupero.fine, fine);
  await tocca("Esci dalla vista concentrata"); await tasto("ArrowLeft"); assert.ok(!classe("concentrata"));
});
test("«Serie fatta» vale per l'esercizio che si vede; finito, mostra le sue serie e si torna a quello in corso", async () => {
  await concentra(...tre()); await tocca("Esercizio successivo"); await tocca("Serie fatta", 250); assert.deepEqual(serie().filter((x) => x.done).map((x) => x.id), [20]); assert.equal(titolo(), "Secondo", "la seduta prosegue da qui");
  await tocca("Serie fatta", 250); assert.equal(titolo(), "Primo"); await tocca("Esercizio successivo"); assert.equal(titolo(), "Secondo"); assert.match(p.radice.textContent, /Tutte le serie fatte/); assert.match(classe("fatte-concentrata").textContent, /Serie 160 kg × 8 rip\. · 2 in riserva/); assert.doesNotMatch(p.radice.textContent, /Seduta completa/);
  await tocca("Torna all’esercizio in corso"); assert.equal(titolo(), "Primo");
});
test("a seduta completa si può ancora guardare indietro", async () => {
  await concentra(esercizio(1, "Primo", ["working"]), esercizio(2, "Secondo", ["working"])); await tocca("Serie fatta", 250); await tocca("Serie fatta", 250); assert.equal(titolo(), "Seduta completa"); assert.ok(spenta("Esercizio successivo")); await tocca("Esercizio precedente"); assert.equal(titolo(), "Secondo"); assert.ok(p.trova("Torna alla seduta"));
});
test("passati a un altro esercizio mentre la serie si salva, si resta lì", async () => {
  await concentra(...tre()); dopoLento = 200; p.trova("Serie fatta").gesto("click"); await p.quieto(100); await tocca("Esercizio successivo", 300); assert.equal(titolo(), "Secondo");
});
test("lo stesso esercizio due volte: le frecce passano da tutti e due", async () => {
  await concentra(esercizio(1, "Primo"), esercizio(2, "Secondo"), { ...esercizio(3, "Primo"), exercise_id: 1 }); await tocca("Esercizio successivo"); await tocca("Esercizio successivo"); assert.equal(titolo(), "Primo"); assert.ok(spenta("Esercizio successivo")); await tocca("Esercizio precedente"); assert.equal(titolo(), "Secondo");
});
test("la riserva si sceglie anche qui, non per il riscaldamento, e «Serie fatta» premuto subito dopo la tiene", async () => {
  await concentra(esercizio(1, "Primo", ["warmup", "working"])); assert.ok(!p.trova(QUATTRO)); await tocca("Serie fatta", 250); assert.equal(serie()[0].rir, null); assert.equal(p.trova("2 ripetizioni in riserva").attr["aria-pressed"], "true", "quella prevista");
  attesa = 40; p.trova(QUATTRO).gesto("click"); p.trova("Serie fatta").gesto("click"); await p.quieto(350); assert.equal(serie()[1].rir, 4); assert.equal(serie()[1].done, 1); assert.ok(p.chiamate.filter((c) => c.args.rir != null).every((c) => c.args.rir === 4));
});
test("la proposta si vede qui, solo sul suo esercizio, e si applica e si annulla solo col sì", async () => {
  await concentra(...tre()); await tocca(QUATTRO); await tocca("Serie fatta", 250); assert.match(proposta(), /65 kg × 8/); assert.equal(serie()[1].load_kg, 60, "mai applicata da sola"); assert.ok(!classe("avviso-seduta"), "una volta sola");
  await tocca("Esercizio successivo"); assert.equal(proposta(), null); await tocca("Esercizio precedente"); assert.match(proposta(), /65 kg/, "non si perde");
  const b = p.trova("Applica"); b.gesto("click"); b.gesto("click"); await p.quieto(200); assert.equal(p.quante("training.progression.adapt_apply"), 1); assert.equal(serie()[1].load_kg, 65); assert.match(proposta(), /Serie successive adattate/); await tocca("Annulla"); assert.equal(serie()[1].load_kg, 60); assert.equal(proposta(), null);
});
test("la stessa proposta nella seduta; «No» la toglie da tutte e due", async () => {
  await concentra(...tre()); await tocca(QUATTRO); await tocca("Serie fatta", 250); await tocca("Esci dalla vista concentrata"); assert.match(classe("avviso-seduta").textContent, /65 kg × 8/); await tocca("No"); assert.ok(!classe("avviso-seduta")); assert.equal(serie()[1].load_kg, 60);
});
test("cambiati peso o ripetizioni la proposta si rifà; cambiate altrove le serie, non si dice «adattate»", async () => {
  await concentra(...tre()); await tocca(QUATTRO); await tocca("Più, Peso", 200); assert.match(proposta(), /67[.,]5 kg × 8/); await tocca("Serie fatta", 250); const n = p.quante("training.progression.adapt"); await tocca("Più, Ripetizioni", 200); assert.equal(p.quante("training.progression.adapt"), n + 1); assert.match(proposta(), /67[.,]5 kg × 9/);
  altrove = true; await tocca("Applica"); assert.equal(proposta(), null);
});
test("con un esercizio inserito due volte niente si sposta: il nucleo non distingue i due", async () => {
  const { unPosto, rilascia } = await import("../../ui/viste/seduta-dati.js"), l = (...x) => x.map((id) => ({ id, insieme: null }));
  assert.deepEqual(unPosto(l(1, 2, 3), 3, -1), [1, 3, 2]); assert.deepEqual(rilascia(l(1, 2, 3), 3, 1), [3, 1, 2]); assert.equal(unPosto(l(1, 2, 1), 1, 1), null); assert.equal(rilascia(l(1, 2, 1), 2, 1), null);
  const voci = async (...x) => { w = { ...nuova(), exercises: x }; N.aggiorna(); await p.quieto(150); const t = p.radice.tutti.filter((n) => n.attr?.["aria-label"]?.startsWith("Altro, ")).at(-1); t.gesto("click"); await p.quieto(50); const r = ["Sposta prima", "Sposta dopo", "Superserie con…"].map((v) => { const b = p.radice.tutti.find((n) => n.attr?.role === "menuitem" && n.textContent.trim() === v); return b.disabled === true || b.attr.disabled !== undefined; }); t.gesto("click"); await p.quieto(50); return r; };
  assert.deepEqual(await voci(...tre()), [false, false, false]); assert.deepEqual(await voci(esercizio(1, "Primo"), esercizio(2, "Secondo"), { ...esercizio(3, "Primo"), exercise_id: 1 }), [true, true, true]);
});
test("un numero che non si salva resta nel campo, segnato; ridando Invio si riprova", async () => {
  const c = p.trova("Serie 1, Carico (kg)"), r = p.trova("Serie 1, Ripetizioni"); guasta = true; for (const [x, t] of [[c, "65"], [r, "9"]]) { x.scrive(t); await p.quieto(); x.gesto("blur"); await p.quieto(150); assert.equal(x.value, t); assert.equal(x.attr["aria-invalid"], "true"); }
  assert.deepEqual([serie()[0].load_kg, serie()[0].reps], [60, 8]); N.aggiorna(); await p.quieto(150); assert.equal(c.value, "65", "resta anche quando la pagina si rilegge");
  guasta = false; c.gesto("keydown", { key: "Enter" }); await p.quieto(150); assert.equal(serie()[0].load_kg, 65); assert.equal(c.value, "65"); assert.equal(c.attr["aria-invalid"], undefined);
  r.scrive("10"); await p.quieto(); assert.equal(r.attr["aria-invalid"], undefined, "riscritto, non è più quello mancato"); r.gesto("blur"); await p.quieto(150); assert.equal(serie()[0].reps, 10);
});
const termina = async () => { w.sets_done = 1; N.aggiorna(); await p.quieto(150); const T = p.trova("Termina"); assert.ok(T, "il pulsante Termina"); await T.gesto("click"); await p.quieto(250); }, scritte = () => p.chiamate.filter((x) => /workout\.(feel|note)$/.test(x.cmd)).map((x) => [x.cmd.split(".").at(-1), x.args.feel ?? x.args.note ?? null]);
test("chiudendo si salvano solo nota e sensazione toccate qui: quelle cambiate altrove restano, e si vedono", async () => {
  w.note = "di prima"; w.feel = "giusta"; await termina(); w.note = "scritta altrove"; w.feel = "dura"; N.aggiorna(); await p.quieto(150);
  assert.equal(p.trova("Nota sulla seduta").value, "scritta altrove"); await p.trova("Termina e salva").gesto("click"); await p.quieto(200); assert.deepEqual(scritte(), []); assert.equal(p.quante("training.workout.finish"), 1);
});
test("la nota toccata si salva, la sensazione no; riportata com'era non conta come toccata", async () => {
  w.note = "di prima"; w.feel = "giusta"; await termina(); const c = () => p.trova("Nota sulla seduta"); c().scrive("mia"); await p.quieto(); w.feel = "dura"; N.aggiorna(); await p.quieto(150); assert.equal(c().value, "mia");
  await p.trova("Termina e salva").gesto("click"); await p.quieto(200); assert.deepEqual(scritte(), [["note", "mia"]]);
});
test("una nota svuotata e una sensazione tolta si salvano vuote", async () => {
  w.note = "di prima"; w.feel = "giusta"; await termina(); p.trova("Nota sulla seduta").scrive(""); await p.quieto(); await (p.trova("Giusta") ?? p.trova("Just right")).gesto("click"); await p.quieto();
  await p.trova("Termina e salva").gesto("click"); await p.quieto(200); assert.deepEqual(scritte(), [["feel", null], ["note", ""]]);
});
const lascia = async (x, t) => { x.scrive(t); await p.quieto(); x.gesto("blur"); await p.quieto(150); };
test("con un numero non salvato «Termina» riprova: se non riesce si ferma, se riesce chiude con quello", async () => {
  await termina(); guasta = true; await lascia(p.trova("Serie 1, Carico (kg)"), "65"); await p.trova("Termina e salva").gesto("click"); await p.quieto(200);
  assert.equal(p.quante("training.workout.finish"), 0); assert.match(p.radice.textContent, /non è salvato|isn’t saved/); assert.equal(p.trova("Serie 1, Carico (kg)").value, "65");
  guasta = false; await p.trova("Termina e salva").gesto("click"); await p.quieto(200); assert.equal(p.quante("training.workout.finish"), 1);
  const l = p.chiamate.map((x) => x.cmd), u = p.chiamate.filter((x) => x.cmd === "training.set.update").at(-1); assert.equal(u.args.load_kg, 65); assert.ok(l.lastIndexOf("training.set.update") < l.indexOf("training.workout.finish"));
});
test("«Termina» premuto subito dopo aver scritto aspetta il numero; fuori dai limiti si ferma", async () => {
  await termina(); const c = p.trova("Serie 1, Carico (kg)"); c.scrive("5000"); await p.trova("Termina e salva").gesto("click"); await p.quieto(200); assert.equal(p.quante("training.workout.finish"), 0);
  attesa = 60; c.scrive("70"); c.gesto("blur"); await p.trova("Termina e salva").gesto("click"); await p.quieto(300); assert.equal(p.quante("training.workout.finish"), 1); assert.equal(p.quante("training.set.update"), 1, "una scrittura sola");
});
test("la spunta e «Serie fatta» riprovano prima il numero di quella serie", async () => {
  const c = p.trova("Serie 1, Carico (kg)"); guasta = true; await lascia(c, "65"); await segna(); assert.equal(serie()[0].done, 0); assert.match(p.radice.textContent, /La serie non è stata salvata|set wasn.t saved|set was not saved/i);
  await lascia(p.trova("Serie 2, Ripetizioni"), "7"); guasta = false; await segna(); assert.deepEqual([serie()[0].load_kg, serie()[0].done], [65, 1]); assert.equal(serie()[1].reps, 8, "l'altra serie non c'entra"); assert.equal(p.trova("Serie 2, Ripetizioni").value, "7");
});
test("dalla vista concentrata: «Serie fatta» riprova, e con «Più» vale il carico nuovo", async () => {
  guasta = true; await lascia(p.trova("Serie 1, Carico (kg)"), "65"); await concentra(...w.exercises); await tocca("Serie fatta", 200); assert.equal(serie()[0].done, 0);
  guasta = false; await tocca("Più, Peso", 200); assert.equal(serie()[0].load_kg, 62.5); await tocca("Serie fatta", 250); assert.deepEqual([serie()[0].load_kg, serie()[0].done], [62.5, 1]);
});
test("pressioni rapide e alternate su peso e ripetizioni: non se ne perde nessuna", async () => {
  await concentra(...w.exercises); attesa = 60; for (const b of ["Più, Peso", "Più, Ripetizioni", "Più, Peso", "Più, Ripetizioni", "Meno, Ripetizioni"]) p.trova(b).gesto("click"); await p.quieto(500); assert.deepEqual([serie()[0].load_kg, serie()[0].reps], [65, 9]);
});
test("le ripetizioni con la virgola restano scritte e segnate; «9,0» è 9", async () => {
  const c = p.trova("Serie 1, Ripetizioni"), v = italiano ? "," : "."; await lascia(c, `8${v}9`); assert.equal(p.quante("training.set.update"), 0); assert.equal(c.value, `8${v}9`); assert.equal(c.attr["aria-invalid"], "true");
  await segna(); assert.equal(serie()[0].done, 0); await lascia(c, `9${v}0`); assert.equal(serie()[0].reps, 9); assert.equal(c.attr["aria-invalid"], undefined);
});
test("riscaldamento: se il nucleo dice di no si mostra il motivo e non si aggiunge niente; senza carico il piano si vede lo stesso", async () => {
  const chiedi = async () => { N.stato.errore = null; p.trova("Altro, Esercizio di prova").gesto("click"); await p.quieto(150); p.radice.tutti.find((n) => n.nodeName === "button" && /^(Riscaldamento|Warm-up)$/.test(n.textContent.trim())).gesto("click"); await p.quieto(200); };
  riscaldo = "Il riscaldamento c’è già."; await chiedi(); assert.match(N.stato.errore?.message ?? "", /c’è già/); assert.equal(p.quante("training.set.add"), 0);
  riscaldo = { added: false, work_load_kg: null, sets: [{ load_kg: null, reps: 8 }] }; await chiedi(); assert.equal(N.stato.errore, null); assert.equal(p.quante("training.set.add"), 0); assert.match(p.radice.textContent, /Il peso si compila|weight/i);
});
test("più serie di riscaldamento: per chi ascolta ognuna ha il suo numero", async () => {
  const [a] = w.exercises; a.sets.unshift({ id: 8, set_type: "warmup", load_kg: 20, reps: 8, done: 0 }, { id: 9, set_type: "warmup", load_kg: 40, reps: 4, done: 0 }); N.aggiorna(); await p.quieto(150);
  const R = "R"; for (const k of [`${R}1`, `${R}2`, "1"]) assert.ok(p.trova(`Serie ${k}, Carico (kg)`), k); assert.ok(p.radice.tutti.some((n) => n.attr?.["aria-label"]?.includes(`${R}2`) && /per spuntarla/.test(n.attr["aria-label"])));
});
test("togliendo un esercizio che compare due volte prima si dice che se ne vanno tutte le copie; da solo no", async () => {
  const via = async () => { const t = p.radice.tutti.find((n) => n.attr?.["aria-label"]?.startsWith("Altro, ")); t.gesto("click"); await p.quieto(50); p.radice.tutti.find((n) => n.attr?.role === "menuitem" && n.textContent.trim() === "Togli dalla seduta").gesto("click"); await p.quieto(80); }, tasto = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && n.textContent.trim() === t), tolti = () => p.quante("training.workout.remove_exercise");
  w = { ...nuova(), exercises: [esercizio(1, "Primo"), esercizio(2, "Secondo"), { ...esercizio(3, "Primo"), exercise_id: 1 }] }; N.aggiorna(); await p.quieto(150);
  await via(); assert.equal(tolti(), 0); assert.match(p.radice.textContent, /Togliere tutte le copie di «Primo»\?/); tasto("Annulla").gesto("click"); await p.quieto(80); assert.equal(tolti(), 0);
  await via(); tasto("Togli tutte").gesto("click"); await p.quieto(80); assert.equal(tolti(), 1);
  w = { ...nuova(), exercises: tre() }; N.aggiorna(); await p.quieto(150); await via(); assert.equal(tolti(), 2); assert.ok(!tasto("Togli tutte"));
});
test("nella tabella la riserva scelta e la spunta data subito dopo restano tutte e due; «Non indicata» anche", async () => {
  const menu = async (voce) => { p.radice.tutti.find((n) => /^Riserva prevista/.test(n.attr?.["aria-label"] ?? "")).gesto("click"); await p.quieto(50); return p.radice.tutti.find((n) => /^menuitem/.test(n.attr?.role ?? "") && n.textContent.trim() === voce); }, subito = async (voce) => { const v = await menu(voce), x = spunta(); attesa = 40; v.gesto("click"); x.checked = true; x.gesto("change"); await p.quieto(400); attesa = 0; };
  await subito("RIR 4"); assert.deepEqual([serie()[0].rir, serie()[0].done], [4, 1]);
  await subito("Non indicata"); assert.deepEqual([serie()[1].rir, serie()[1].done], [null, 1]);
});
test("sostituendo un esercizio che compare due volte si chiede prima di scegliere; da solo no", async () => {
  const cambia = async () => { p.radice.tutti.find((n) => n.attr?.["aria-label"]?.startsWith("Altro, ")).gesto("click"); await p.quieto(50); p.radice.tutti.find((n) => n.attr?.role === "menuitem" && n.textContent.trim() === "Sostituisci…").gesto("click"); await p.quieto(100); }, tasto = (t) => p.radice.tutti.findLast((n) => n.nodeName === "button" && n.textContent.trim() === t), chiesti = () => p.quante("training.substitute.suggest");
  w = { ...nuova(), exercises: [esercizio(1, "Primo"), esercizio(2, "Secondo"), { ...esercizio(3, "Primo"), exercise_id: 1 }] }; N.aggiorna(); await p.quieto(150);
  await cambia(); assert.match(p.radice.textContent, /Sostituire tutte le copie di «Primo»\?/); assert.equal(chiesti(), 0); tasto("Annulla").gesto("click"); await p.quieto(80); assert.equal(chiesti(), 0);
  await cambia(); tasto("Continua").gesto("click"); await p.quieto(150); assert.ok(chiesti() > 0); assert.match(p.radice.textContent, /Al posto di/);
  w = { ...nuova(), exercises: tre() }; N.aggiorna(); await p.quieto(150); await cambia(); assert.doesNotMatch(p.radice.textContent, /tutte le copie/);
});
test("anche dal foglio «Palestra»: l'esercizio doppio si sostituisce solo dopo il sì", async () => {
  const { PalestraSeduta } = await import("../../ui/viste/seduta-pannelli.js"), fatte = () => p.quante("training.workout.replace_exercise"), premi = async (r) => { const b = p.radice.tutti.findLast((n) => n.nodeName === "button" && r.test(n.textContent.trim())); assert.ok(b, String(r)); b.gesto("click"); await p.quieto(100); };
  aperta = false; palestra = true; N.aggiorna(); const apri = async (...x) => { render(null, p.radice); const v = () => render(html`<${PalestraSeduta} w=${{ id: 1, exercises: x.map((exercise_id) => ({ exercise_id })) }} chiudi=${() => {}} />`, p.radice); N.alDisegno(v); v(); await p.quieto(200); };
  try {
    await apri(1, 2, 1); await premi(/Sostituisci con Altro/); assert.equal(fatte(), 0); assert.match(p.radice.textContent, /Sostituire tutte le copie di «Primo»\?/); await premi(/^Annulla$/); assert.equal(fatte(), 0);
    await premi(/Sostituisci con Altro/); await premi(/^Continua$/); assert.equal(fatte(), 1); await apri(1, 2); await premi(/Sostituisci con Altro/); assert.equal(fatte(), 2);
  } finally { palestra = false; render(null, p.radice); N.alDisegno(disegna); }
});
test("rimesso il numero di prima mentre quello nuovo si salva: vale l'ultimo scritto; se il salvataggio non riesce non si scrive altro", async () => {
  for (const [nome, campo, era, nuovo] of [["Serie 1, Carico (kg)", "load_kg", 60, 65], ["Serie 1, Ripetizioni", "reps", 8, 10]]) {
    const c = p.trova(nome), invio = async (t) => { c.scrive(String(t)); await p.quieto(5); c.gesto("keydown", { key: "Enter" }); await p.quieto(5); }; attesa = 60; p.chiamate.length = 0;
    await invio(nuovo); await invio(era); c.gesto("blur"); await p.quieto(400); assert.equal(serie()[0][campo], era, nome); assert.equal(p.quante("training.set.update"), 2); assert.equal(c.value, String(era));
    await invio(nuovo); await p.quieto(300); assert.equal(serie()[0][campo], nuovo); await invio(era); await p.quieto(300); assert.equal(serie()[0][campo], era);   // e dopo si cambia ancora come sempre
  }
  const c = p.trova("Serie 1, Ripetizioni"); guasta = true; attesa = 0; await lascia(c, "10"); assert.equal(c.attr["aria-invalid"], "true"); guasta = false; p.chiamate.length = 0; await lascia(c, "8"); assert.equal(p.quante("training.set.update"), 0); assert.equal(serie()[0].reps, 8); N.stato.errore = null;
});
test("un testo che non è un numero resta scritto e segnato: la serie non si spunta e la seduta non si chiude; svuotato torna com'era", async () => {
  const c = p.trova("Serie 1, Carico (kg)"); c.scrive("62,,5"); await p.quieto(); c.gesto("blur"); await p.quieto(100); assert.equal(c.value, "62,,5"); assert.equal(c.attr["aria-invalid"], "true");
  await segna(); assert.equal(serie()[0].done, 0); assert.equal(await campi.salva(), false); assert.equal(p.quante("training.set.update"), 0); assert.equal(c.value, "62,,5");
  c.scrive(""); await p.quieto(); c.gesto("blur"); await p.quieto(100); assert.equal(c.value, "60"); assert.equal(c.attr["aria-invalid"] ?? null, null); await segna(); assert.equal(serie()[0].done, 1); assert.equal(serie()[0].load_kg, 60);
});
const esce = async () => { aperta = false; render(null, p.radice); await p.quieto(50); }, torna = async () => { aperta = true; disegna(); await p.quieto(150); };
test("un numero non salvato resta anche uscendo dalla seduta e tornando; salvato, o tolta la serie, non resta", async () => {
  const campo = () => p.trova("Serie 1, Carico (kg)"); guasta = true; campo().scrive("65"); await p.quieto(); campo().gesto("blur"); await p.quieto(150); await esce(); await torna();
  assert.equal(campo().value, "65"); assert.equal(campo().attr["aria-invalid"], "true"); assert.equal(await campi.salva(), false);
  guasta = false; assert.equal(await campi.salva(), true); await p.quieto(150); assert.equal(serie()[0].load_kg, 65); assert.equal(campo().value, "65"); assert.equal(campo().attr["aria-invalid"] ?? null, null); await esce(); await torna(); assert.equal(campi.rimasto(1, "load_kg"), null);
  campo().scrive("70,,"); await p.quieto(); w.exercises[0].sets.shift(); N.aggiorna(); await p.quieto(150); assert.equal(campi.rimasto(1, "load_kg"), null); assert.equal(await campi.salva(), true);
});
test("usciti mentre si salva e tornati subito: salvato il numero, il campo non resta segnato e non si scrive due volte", async () => {
  const campo = () => p.trova("Serie 1, Carico (kg)"); attesa = 250; campo().scrive("65"); await p.quieto(); campo().gesto("blur"); await p.quieto(10); await esce(); aperta = true; disegna(); await p.quieto(60); assert.equal(campo().value, "65"); await p.quieto(450);
  assert.equal(campo().value, "65"); assert.equal(campo().attr["aria-invalid"] ?? null, null); assert.equal(campi.rimasto(1, "load_kg"), null); assert.equal(p.quante("training.set.update"), 1);
});
test("chiudendo WellCraft con un testo che non è un numero lo si dice; senza, si chiude", async () => {
  const { chiusura } = await import("../../ui/chiusura.js"); const c = p.trova("Serie 1, Carico (kg)"); let uscite = 0; const esci = chiusura.esci; chiusura.esci = () => { uscite++; }; chiusura.mostrata = true;
  try { c.scrive("62,,5"); await p.quieto(); await chiusura.prepara(); assert.equal(uscite, 0); assert.match(chiusura.domanda.perche.join(), /non è salvato/); chiusura.resta(); campi.butta(1, "load_kg"); await p.quieto(50); await chiusura.prepara(); assert.equal(uscite, 1); } finally { chiusura.esci = esci; chiusura.mostrata = false; }
});
test("se la seduta non si legge i numeri scritti restano, e non si va via; chiusa davvero, se ne vanno", async () => {
  const { nav } = await import("../../ui/nav.js"), arriva = nav.arriva, campo = () => p.trova("Serie 1, Carico (kg)"); let andate = 0; nav.arriva = () => { andate++; };
  try {
    campo().scrive("65"); guasta = true; await p.quieto(); campo().gesto("blur"); await p.quieto(150); nonSiLegge = true; N.aggiorna(); await p.quieto(200); assert.equal(andate, 0); assert.equal(campi.rimasto(1, "load_kg"), "65");
    nonSiLegge = false; N.aggiorna(); await p.quieto(200); assert.equal(campo().value, "65"); assert.equal(campo().attr["aria-invalid"], "true"); w = null; N.aggiorna(); await p.quieto(200); assert.equal(andate, 1); assert.equal(campi.rimasto(1, "load_kg"), null);
  } finally { nonSiLegge = false; nav.arriva = arriva; }
});
test("mentre si termina tutta la seduta è ferma, tabella compresa; se non si salva torna com'era", async () => {
  await termina(); const fermo = () => { const x = classe("pagina-allenamento"); return x.inert === true || x.attr.inert !== undefined; };
  assert.ok(!fermo()); guasta = true; p.trova("Serie 1, Carico (kg)").scrive("64"); await p.quieto(10); await tocca("Termina e salva"); assert.ok(!fermo(), "non salvata: si riprova"); assert.ok(w);
  attesa = 150; guasta = false; const c = p.trova("Serie 1, Carico (kg)"); c.scrive("65"); await p.quieto(10); p.trova("Termina e salva").gesto("click"); await p.quieto(60); assert.ok(fermo()); await p.quieto(500); assert.match(p.radice.textContent, /Seduta salvata/);
});
test("vista concentrata: il numero rimasto scritto se ne va solo se quello nuovo si salva, e non torna con «Serie fatta»", async () => {
  await concentra(esercizio(1, "Primo")); let testo = "62,,"; const metti = (t) => { testo = t; campi.tieni("prova", { serie: 10, campo: "reps", testo: () => testo, butta: () => { testo = null; campi.lascia("prova"); }, salva: async () => { const r = await N.scrivi("training.set.update", { id: 10, reps: +testo }); return !!r; } }); };
  metti("62,,"); guasta = true; await tocca("Più, Ripetizioni"); assert.equal(campi.rimasto(10, "reps"), "62,,", "non salvato: resta"); guasta = false; await p.quieto(350);
  attesa = 80; p.trova("Più, Ripetizioni").gesto("click"); await p.quieto(20); testo = "11"; await p.quieto(250); assert.equal(campi.rimasto(10, "reps"), "11", "riscritto intanto: resta");
  await p.quieto(300); metti("20"); const prima = serie()[0].reps; p.trova("Più, Ripetizioni").gesto("click"); await p.quieto(20); p.trova("Serie fatta").gesto("click"); await p.quieto(500); assert.equal(serie()[0].reps, prima + 1); assert.equal(serie()[0].done, 1); assert.equal(campi.rimasto(10, "reps"), null); attesa = 0;
});
test("vista concentrata: se il carico nuovo non si salva la serie non si segna, e lo si dice", async () => {
  await concentra(esercizio(1, "Primo")); N.stato.errore = null; const vero = globalThis.fetch; let rotto = true;
  globalThis.fetch = async (u, o) => { const { cmd, args } = JSON.parse(o.body); if (rotto && cmd === "training.set.update" && "load_kg" in args) { await lento(60); return { json: async () => ({ ok: false, error: { code: "store", message: "disco pieno" } }) }; } return vero(u, o); };
  try {
    p.trova("Più, Peso").gesto("click"); p.trova("Più, Ripetizioni").gesto("click"); p.trova("Serie fatta").gesto("click"); await p.quieto(400);
    assert.deepEqual([serie()[0].load_kg, serie()[0].done], [60, 0]); assert.match(N.stato.errore?.message ?? "", /disco pieno/);
    rotto = false; await tocca("Più, Peso", 200); await tocca("Serie fatta", 250); assert.deepEqual([serie()[0].load_kg, serie()[0].done], [62.5, 1]);
  } finally { globalThis.fetch = vero; N.stato.errore = null; }
});
test("finita la seduta, una risposta in ritardo non fa ripartire il recupero", async () => {
  // Come il nucleo vero: di una serie risponde anche a seduta finita.
  const vero = globalThis.fetch; globalThis.fetch = async (u, o) => { if (JSON.parse(o.body).cmd !== "training.workout.after_set") return vero(u, o); await lento(500); return { json: async () => ({ ok: true, data: { rest_s: 90, next: null } }) }; };
  try {
    const x = spunta(); x.checked = true; x.gesto("change"); await p.quieto(150); await tocca("Termina la seduta"); await tocca("Termina e salva", 200); assert.match(p.radice.textContent, /Seduta salvata/);
    await p.quieto(500); assert.equal(recupero.fine, null); assert.equal(st.v.rest ?? null, null);
  } finally { globalThis.fetch = vero; }
});
