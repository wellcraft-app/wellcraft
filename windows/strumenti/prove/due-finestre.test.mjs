// Due finestre sugli stessi dati, e la chiusura: ciò che si scrive qui non cancella ciò che si è scritto là, e chiudendo non si perde niente.
// Il programma è finto ma c'è (`__TAURI__`), così si vede anche quali comandi avvisano le altre finestre.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(), schede = {}, scritte = [], ascolta = {}; let chiusa = 0, piano = null, lenta = 0, distanza = "km", salvato = null, guasto = null, piani = 0, scrivePiano = false, settimana = null;
const p = pagina({ ...st, "training.state.set": async (a) => { if (guasto) throw new Error(guasto); if (lenta) await lento(lenta); return st["training.state.set"](a); },
  "training.programs.list": () => Object.values(schede).map((x) => ({ id: x.id, name: x.name, days: 1, active: x.id === 1 })), "training.programs.get": ({ id }) => schede[id], "training.programs.save": (a) => { schede[a.id] = a; return { id: a.id }; },
  "system.data_version": () => ({ version: 1 }), "trash.delete": () => ({ trash_id: 7 }), "trash.forget": () => ({}), "plans.get": () => piano, "week.get": () => settimana, "settings.get": ({ key }) => ({ value: key === "units.distance" ? distanza : null }), "plans.save": async (a) => { piani++; if (lenta) await lento(lenta); salvato = a; if (scrivePiano) piano = { ...piano, name: a.name }; return { id: 3 }; }, "training.run.plan.save": () => ({}) });
let attese = 0;
globalThis.__TAURI__ = {
  core: { invoke: async (cmd, a = {}) => { if (cmd === "chiudi_ora") { chiusa++; return null; } if (cmd === "aspetta_chiusura") { attese++; return null; } if (cmd !== "chiama") return null; if (a.da) scritte.push(a.cmd); return (await fetch("/chiama", { body: JSON.stringify(a) })).json(); } },
  event: { listen: async (n, f) => { ascolta[n] = f; return () => {}; } }, window: { getCurrentWindow: () => ({ label: "main", isMaximized: async () => false, onResized: async () => () => {} }) } };
Object.assign(globalThis, { innerHeight: 800, history: { replaceState() {} } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Programmi } = await import("../../ui/viste/schede.js"), { elimina } = await import("../../ui/annulla.js"), { avviaChiusura } = await import("../../ui/chiusura.js"), { PlanEditor, daPiano } = await import("../../ui/viste/attivita-editor.js"), bozze = await import("../../ui/viste/schede-bozze.js");
avviaChiusura();
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, K = bozze.chiaveDi(1), copia = (v) => JSON.parse(JSON.stringify(v));
const panca = (kg = 60) => ({ id: 1, name: "Scheda 1", days: [{ name: "Giorno A", exercises: [{ exercise_id: 1, name: "Panca", sets: 3, reps_min: 8, reps_max: 12, rir: 2, rest_s: 120, load_kg: kg }] }] });
beforeEach(async () => { vista = null; render(null, p.radice); await p.quieto(); for (const k in st.v) delete st.v[k]; schede[1] = panca(); scritte.length = 0; chiusa = attese = piani = 0; guasto = null; scrivePiano = false; lenta = 0; distanza = "km"; document.activeElement = null; N.stato.errore = null; N.aggiorna(); await p.quieto(); });

test("eliminare è una scrittura: le altre finestre rileggono", async () => {
  await elimina("nutrition.diary.delete", { id: 1 }, "Riso"); assert.deepEqual(scritte, ["trash.delete"]);
});
test("chiudere subito dopo aver scritto: la cella a metà entra nella bozza, poi la finestra si chiude", async () => {
  await mostra(() => html`<${Programmi} />`); const c = p.trova("Carico (kg), Panca"); c.scrive("72,5"); await p.quieto(10); lenta = 80;
  document.activeElement = { blur: () => c.gesto("blur") }; ascolta.chiudi({ payload: "main" }); await p.quieto(30); assert.equal(chiusa, 0, "aspetta la scrittura");
  await p.quieto(400); assert.equal(st.v[K]?.days[0].exercises[0].load_kg, 72.5); assert.equal(chiusa, 1);
});
test("la chiusura di un'altra finestra non riguarda questa", async () => { ascolta.chiudi({ payload: "vista-1" }); await p.quieto(); assert.equal(chiusa, 0); });
test("la bozza scritta in un'altra finestra non si sostituisce, e si dice", async () => {
  await mostra(() => html`<${Programmi} />`); const altra = { ...panca(90), name: "Scritta là" }; st.v[K] = copia(altra);
  p.trova("Nome della scheda").scrive("Scritta qui"); await p.quieto(1400); assert.deepEqual(st.v[K], altra); assert.ok(p.radice.textContent.includes(bozze.ALTRA));
  await bozze.lascia(K); assert.deepEqual(st.v[K], altra, "e non si toglie");
});
test("la propria bozza si aggiorna e si toglie, anche se il nucleo riordina le voci", async () => {
  assert.ok((await bozze.tieni(K, panca(61))).ok); st.v[K] = Object.fromEntries(Object.entries(st.v[K]).reverse());
  assert.ok((await bozze.tieni(K, panca(62))).ok); assert.equal(st.v[K].days[0].exercises[0].load_kg, 62); await bozze.lascia(K); assert.equal(st.v[K], undefined);
});
const seduta = (id, name) => ({ id, name, sport: "run", intent: null, target_m: 5000, target_s: null, note: "", items: [], weekdays: [1] });
test("cambiata l'unità in un'altra finestra, l'editor aperto resta nella sua: «10» sono ancora 10 km", async () => {
  piano = { id: 3, area: "cardio", name: "Primavera", active: false, sessions: [seduta(1, "Lenta")] };
  for (const [prima, dopo, etichetta, metri] of [["km", "mi", "Distanza (km)", 10000], ["mi", "km", "Distanza (miglia)", 16093.4]]) {
    distanza = prima; N.aggiorna(); await mostra(() => html`<i />`); N.impostazione("units.distance"); await p.quieto(100); const b = daPiano(copia(piano), 3);
    await mostra(() => html`<${PlanEditor} key=${prima} bozza=${b} chiudi=${() => {}} />`); distanza = dopo; N.aggiorna(); N.impostazione("units.distance"); await p.quieto(150); assert.equal(N.impostazione("units.distance"), dopo);
    p.radice.tutti.find((n) => n.nodeName === "input" && n.parentNode.textContent === etichetta).scrive("10"); await p.quieto(); p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(salvato.sessions[0].target_m, metri);
  }
});
test("un piano cambiato altrove non si sovrascrive, uno uguale si salva", async () => {
  for (const id of [3, 0]) {
    const cmd = id ? "plans.save" : "training.run.plan.save", n = p.quante(cmd); let chiuso = 0; N.stato.errore = null;
    piano = { id, area: "cardio", name: "Primavera", active: false, sessions: [seduta(1, "Lenta")] }; const b = daPiano(copia(piano), id);
    await mostra(() => html`<${PlanEditor} key=${id} bozza=${b} chiudi=${() => { chiuso++; }} />`);
    piano.sessions.push(seduta(2, "Aggiunta là")); p.trova("Salva").gesto("click"); await p.quieto(150);
    assert.equal(p.quante(cmd), n); assert.equal(chiuso, 0); assert.match(N.stato.errore.message, /cambiata altrove/);
    piano.sessions.pop(); piano.active = true; N.stato.errore = null; p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(p.quante(cmd), n + 1); assert.equal(chiuso, 1);
  }
});
const corsa = (time = "30") => { const b = daPiano({ area: "cardio", name: "Primavera", sessions: [{ ...seduta(1, "Lenta"), target_s: 1800 }] }, null); b.righe[0].time = time; return b; };
const campo = (etichetta) => p.radice.tutti.find((n) => n.nodeName === "input" && n.parentNode.textContent === etichetta), inerte = () => p.radice.tutti.some((n) => n.inert === true || n.attr.inert !== undefined);
test("due clic su «Salva e attiva» creano una programmazione sola, e mentre si salva i campi sono fermi", async () => {
  let chiuso = 0; lenta = 120; await mostra(() => html`<${PlanEditor} key="doppio" bozza=${corsa()} chiudi=${() => { chiuso++; }} />`); const b = p.trova("Salva e attiva"); b.gesto("click"); b.gesto("click"); await p.quieto(40);
  assert.ok(inerte()); campo("Nome").scrive("Scritto tardi"); await p.quieto(20); assert.equal(campo("Nome").value === "Scritto tardi" && !inerte(), false); await p.quieto(250); assert.equal(piani, 1); assert.equal(chiuso, 1); assert.equal(salvato.name, "Primavera");
});
test("se il salvataggio non riesce l'editor si riapre alle modifiche", async () => {
  let chiuso = 0; piano = { id: 3, area: "cardio", name: "Primavera", active: false, sessions: [seduta(1, "Lenta")] }; const b = daPiano(copia(piano), 3); await mostra(() => html`<${PlanEditor} key="no" bozza=${b} chiudi=${() => { chiuso++; }} />`);
  piano.name = "Altrove"; p.trova("Salva").gesto("click"); await p.quieto(150); assert.equal(chiuso, 0); assert.ok(!inerte()); assert.ok(!p.trova("Salva").disabled);
});
test("una durata che diventerebbe zero, o sotto il minuto, si segna e non si salva", async () => {
  for (const [t, ok] of [["0,001", false], ["0,9", false], ["1", true], ["1440", true], ["1441", false]]) {
    await mostra(() => html`<${PlanEditor} key=${t} bozza=${corsa(t)} chiudi=${() => {}} />`); const no = p.trova("Salva"); assert.equal(!(no.disabled || no.attr.disabled !== undefined), ok, t); assert.equal(campo("Durata (minuti)").attr["aria-invalid"] === "true", !ok, t);
  }
});
test("due finestre salvano la stessa programmazione insieme: la seconda vede che è cambiata", async () => {
  const altra = (await import("../../ui/viste/attivita-editor.js?altra")).PlanEditor; piano = { id: 3, area: "cardio", name: "Primavera", active: false, sessions: [seduta(1, "Lenta")] };
  const [x, y] = [daPiano(copia(piano), 3), daPiano(copia(piano), 3)]; await mostra(() => html`<div><${PlanEditor} key="x" bozza=${x} chiudi=${() => {}} /><${altra} key="y" bozza=${y} chiudi=${() => {}} /></div>`);
  const nomi = p.radice.tutti.filter((n) => n.nodeName === "input" && n.parentNode.textContent === "Nome"); nomi[0].scrive("Di qua"); nomi[1].scrive("Di là"); await p.quieto();
  lenta = 60; scrivePiano = true; salvato = null; p.radice.tutti.filter((n) => n.nodeName === "button" && n.textContent.trim() === "Salva").forEach((b) => b.gesto("click")); await p.quieto(400); scrivePiano = false;
  assert.equal(piani, 1); assert.equal(salvato.name, "Di qua"); assert.match(N.stato.errore?.message ?? "", /cambiata altrove/);
});
test("due finestre scrivono insieme: nessuna bozza e nessuna voce dell'elenco si perde", async () => {
  const altra = await import("../../ui/viste/schede-bozze.js?altra"); lenta = 30; const [a, b] = [bozze.chiaveNuova(), bozze.chiaveNuova()];
  await Promise.all([bozze.tieni(a, panca(1)), altra.tieni(b, panca(2))]); assert.deepEqual([...st.v["program.draft.mac.elenco"]].sort(), [a, b].sort());
  const r = await Promise.all([bozze.tieni(K, panca(3)), altra.tieni(K, panca(4))]); assert.deepEqual(r.map((x) => x.ok), [true, false], "la seconda vede quella della prima"); assert.equal(st.v[K].days[0].exercises[0].load_kg, 3); await bozze.lascia(K); await altra.lascia(K);
});
test("interrotta a metà, una bozza nuova non resta senza il suo nome nell'elenco", async () => {
  const k = bozze.chiaveNuova(), vera = st["training.state.set"]; let n = 0; st["training.state.set"] = (a) => { if (++n > 1) throw new Error("Chiusa a metà"); return vera(a); };
  try { await bozze.tieni(k, panca(5)); } finally { st["training.state.set"] = vera; } assert.ok(!st.v[k] || st.v["program.draft.mac.elenco"]?.includes(k)); await bozze.lascia(k);
});
test("se ciò che si scrive non si salva la finestra resta aperta e chiede; poi si riprova, o si chiude lo stesso", async () => {
  const { DomandaChiusura } = await import("../../ui/chiusura-domanda.js").catch(() => ({ DomandaChiusura: () => null }));
  await mostra(() => html`<div><${Programmi} /><${DomandaChiusura} /></div>`); guasto = "Disco pieno"; p.trova("Nome della scheda").scrive("Da non perdere"); await p.quieto(20);
  ascolta.chiudi({ payload: "main" }); await p.quieto(300); assert.equal(chiusa, 0); assert.equal(attese, 1, "il programma sa che la pagina c'è"); assert.match(p.radice.textContent, /Chiudere senza salvare/);
  p.trova("Riprova").gesto("click"); await p.quieto(300); assert.equal(chiusa, 0); guasto = null; p.trova("Riprova").gesto("click"); await p.quieto(300); assert.equal(chiusa, 1); assert.equal(st.v[K].name, "Da non perdere");
  guasto = "Disco pieno"; p.trova("Nome della scheda").scrive("Altro"); await p.quieto(20); ascolta.chiudi({ payload: "main" }); await p.quieto(300); assert.equal(chiusa, 1); p.trova("Chiudi senza salvare").gesto("click"); await p.quieto(); assert.equal(chiusa, 2); guasto = null; await bozze.lascia(K);
});
test("una scrittura che non finisce mai non tiene chiusa la porta: dopo un po' si chiede", async () => {
  const { chiusura } = await import("../../ui/chiusura.js"), { DomandaChiusura } = await import("../../ui/chiusura-domanda.js"); chiusura.pazienza = 200;
  await mostra(() => html`<div><${Programmi} /><${DomandaChiusura} /></div>`); lenta = 900; p.trova("Nome della scheda").scrive("Lenta"); await p.quieto(20); ascolta.chiudi({ payload: "main" }); await p.quieto(100); assert.equal(chiusa, 0); assert.ok(!p.trova("Riprova"));
  await p.quieto(250); assert.ok(p.trova("Riprova")); p.radice.tutti.findLast((n) => n.nodeName === "button" && n.textContent.trim() === "Annulla").gesto("click"); await p.quieto(); assert.equal(chiusa, 0); assert.ok(!p.trova("Riprova")); chiusura.pazienza = 5000; lenta = 0; await p.quieto(2000);
});
const chiudeChiedendo = async (vista) => { const { DomandaChiusura } = await import("../../ui/chiusura-domanda.js"); await mostra(() => html`<div>${vista()}<${DomandaChiusura} /></div>`); }, chiude = async () => { ascolta.chiudi({ payload: "main" }); await p.quieto(200); }, premi = async (t) => { p.radice.tutti.findLast((n) => n.nodeName === "button" && n.textContent.trim() === t).gesto("click"); await p.quieto(); };
test("con un modulo aperto e non salvato la finestra chiede, e «Annulla» la lascia com'è", async () => {
  const b = corsa(); await chiudeChiedendo(() => html`<${PlanEditor} key="chiude" bozza=${b} chiudi=${() => {}} />`); campo("Nome").scrive("Dieci sedute"); await p.quieto(150); await chiude();
  assert.equal(chiusa, 0); assert.match(p.radice.textContent, /Chiudere senza salvare/); assert.ok(!p.trova("Riprova"), "riprovare non salverebbe niente"); await premi("Annulla"); await p.quieto(100);
  assert.equal(campo("Nome").value, "Dieci sedute"); assert.equal(chiusa, 0); await chiude(); await premi("Chiudi senza salvare"); assert.equal(chiusa, 1);
});
test("la domanda vale per ogni modulo con modifiche, e non resta dopo", async () => {
  const { useBozza } = await import("../../ui/componenti.js"); let testo = "prima", su = true; const Modulo = () => { useBozza(testo); return html`<p>${testo}</p>`; };
  await chiudeChiedendo(() => su && html`<${Modulo} t=${testo} />`); testo = "dopo"; disegna(); await p.quieto(150); await chiude(); assert.equal(chiusa, 0); await premi("Annulla");
  testo = "prima"; disegna(); await p.quieto(150); await chiude(); assert.equal(chiusa, 1, "rimesso com'era"); testo = "dopo"; disegna(); await p.quieto(150); su = false; disegna(); await p.quieto(150); await chiude(); assert.equal(chiusa, 2, "modulo chiuso");
});
test("«Annulla» della distanza rimette solo quella: la seduta aggiunta altrove resta", async () => {
  const { WeekPlan } = await import("../../ui/viste/attivita-settimana.js"), { BarraAnnulla } = await import("../../ui/annulla.js"); piano = { id: 3, area: "cardio", name: "Primavera", active: true, sessions: [seduta(1, "Lenta")] };
  settimana = { days: [{ day: 1, items: [{ area: "cardio", id: 1, index: 0, name: "Lenta", weekdays: [1] }] }], unscheduled: [], tips: [], conflicts: [{ key: "k", rule: "R4", level: "conflict", kept: false, text: "Troppo lunga", reason: "", sessions: [], proposals: [{ kind: "target", area: "cardio", id: 1, target_m: 4000, label: "Porta il lungo a 4 km" }] }] }; N.aggiorna();
  const allunga = async () => { await mostra(() => html`<div><${WeekPlan} fuoco="cardio" chiudi=${() => {}} /><${BarraAnnulla} /></div>`); await premi("Porta il lungo a 4 km"); await p.quieto(150); assert.equal(salvato.sessions[0].target_m, 4000); piano = { ...piano, sessions: copia(salvato.sessions) }; };
  await allunga(); piano.sessions.push({ ...seduta(2, "Nuoto"), sport: "swim" }); await premi("Annulla"); await p.quieto(150); assert.deepEqual(salvato.sessions.map((x) => [x.name, x.target_m]), [["Lenta", 5000], ["Nuoto", 5000]]);
  piano = { ...piano, sessions: [seduta(1, "Lenta")] }; await allunga(); piano.sessions[0].target_m = 7000; const n = piani; await premi("Annulla"); await p.quieto(150); assert.equal(piani, n, "cambiata ancora altrove: non si tocca"); assert.match(N.stato.errore?.message ?? "", /cambiata altrove/); settimana = null;
});
test("una distanza che diventerebbe zero si segna e non si salva", async () => {
  for (const [t, ok] of [["0,00001", false], ["0,0001", true], ["5", true]]) {
    const b = corsa(); b.righe[0].far = t; await mostra(() => html`<${PlanEditor} key=${"d" + t} bozza=${b} chiudi=${() => {}} />`); const no = p.trova("Salva"); assert.equal(!(no.disabled || no.attr.disabled !== undefined), ok, t); assert.equal(campo("Distanza (km)").attr["aria-invalid"] === "true", !ok, t);
  }
});
test("la seconda X non scarta: vale «Continua a scrivere»", async () => {
  const { Foglio, useNonSalvato } = await import("../../ui/apertura.js"); let via = 0; const Modulo = () => { useNonSalvato(true); return html`<p>Scritto</p>`; }, x = async () => { p.trova("Chiudi").gesto("click"); await p.quieto(); };
  await mostra(() => html`<${Foglio} key="ics" titolo="Prova" chiudi=${() => { via++; }}><${Modulo} /><//>`); const chiede = () => /modifiche non salvate/.test(p.radice.textContent);
  await x(); assert.ok(chiede()); await x(); assert.equal(via, 0); assert.ok(!chiede()); await x(); assert.ok(chiede()); await premi("Scarta"); assert.equal(via, 1);
});
test("scartato il riquadro interno, di quello esterno si chiede ancora", async () => {
  const { apertura: a } = await import("../../ui/apertura.js"), chiusi = []; let andati = 0; const due = () => { for (const g of ["fuori", "dentro"]) { a.apri({ gettone: g, pagina: "x", tile: "y", titolo: g, chiudi: () => { chiusi.push(g); a.chiuso(g); } }); a.bozza(g, true); } chiusi.length = 0; };
  due(); a.lascia(() => { andati++; }); assert.equal(a.domanda.gettone, "dentro"); a.scarta(); assert.equal(a.domanda?.gettone, "fuori"); assert.equal(andati, 0); assert.ok(a.mostra("fuori") && !a.mostra("dentro")); a.tieni(); assert.ok(a.mostra("fuori"));
  a.lascia(() => { andati++; }); assert.equal(a.domanda.gettone, "fuori", "è ancora da salvare"); a.scarta(); assert.equal(andati, 1); assert.equal(a.strati.length, 0);
  due(); a.indietro("fuori"); assert.equal(a.domanda.gettone, "dentro"); a.scarta(); assert.equal(a.domanda?.gettone, "fuori"); a.tieni(); assert.ok(!a.mostra("dentro"), "scartato è chiuso, non aperto e senza più domanda"); a.indietro("fuori"); a.scarta(); assert.equal(a.strati.length, 0);
});
test("ogni salvataggio di un piano dice da quale versione parte: fra la lettura e la scrittura guarda il nucleo", async () => {
  const { WeekPlan } = await import("../../ui/viste/attivita-settimana.js"), { BarraAnnulla } = await import("../../ui/annulla.js"); piano = { id: 3, area: "cardio", name: "Primavera", active: true, revision: "r1", sessions: [seduta(1, "Lenta")] };
  await mostra(() => html`<${PlanEditor} key="versione" bozza=${daPiano(copia(piano), 3)} chiudi=${() => {}} />`); campo("Nome").scrive("Estate"); await p.quieto(); await premi("Salva"); await p.quieto(150); assert.equal(salvato.expected, "r1");
  settimana = { days: [{ day: 1, items: [{ area: "cardio", id: 1, index: 0, name: "Lenta", weekdays: [1] }] }], unscheduled: [], tips: [], conflicts: [{ key: "k", rule: "R4", level: "conflict", kept: false, text: "Troppo lunga", reason: "", sessions: [], proposals: [{ kind: "target", area: "cardio", id: 1, target_m: 4000, label: "Porta il lungo a 4 km" }] }] }; N.aggiorna();
  await mostra(() => html`<div><${WeekPlan} fuoco="cardio" chiudi=${() => {}} /><${BarraAnnulla} /></div>`); salvato = null; await premi("Porta il lungo a 4 km"); await p.quieto(150); assert.equal(salvato.expected, "r1"); piano = { ...piano, revision: "r2", sessions: copia(salvato.sessions) };
  await premi("Annulla"); await p.quieto(150); assert.equal(salvato.expected, "r2"); assert.equal(salvato.sessions[0].target_m, 5000); settimana = null;
});
test("«Sì, allunga» non riporta indietro una distanza cambiata intanto", async () => {
  const { PlanProssima } = await import("../../ui/viste/attivita-piani.js"), x = { ...seduta(1, "Lungo"), target_m: 10000 }, n = { plan: { id: 3, name: "Primavera" }, session: x, sessions: [x], grow: { session_id: 1, field: "target_m", from: 10000, to: 11000, text: "Vuoi allungare?" } };
  for (const [ora, scritto] of [[15000, null], [10000, 11000]]) {
    piano = { id: 3, area: "cardio", name: "Primavera", active: true, revision: "r1", sessions: [{ ...x, target_m: ora }] }; salvato = null; N.stato.errore = null; await mostra(() => html`<${PlanProssima} key=${ora} area="cardio" piano=${n} scegli=${() => {}} inizia=${() => {}} />`);
    await premi("Sì, allunga"); await p.quieto(150); assert.equal(salvato?.sessions[0].target_m ?? null, scritto); assert.equal(/proposta non vale più/.test(N.stato.errore?.message ?? ""), !scritto);
  }
});
test("la nota di una seduta si ferma dove si ferma il nucleo", async () => {
  await mostra(() => html`<${PlanEditor} key="nota" bozza=${corsa()} chiudi=${() => {}} />`); assert.equal(p.radice.tutti.find((n) => n.nodeName === "textarea").attr.maxlength, "2000");
});
