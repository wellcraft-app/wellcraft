// La fila della chat (ui/assistente-motore.js): che cosa esce verso la tua IA, e a chi, quando un messaggio aspetta il suo turno.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { iaFinta, conMemoria } from "./ia-finta.mjs";

const AREE = ["training", "nutrition", "health", "mind"], tutti = () => Object.fromEntries([["mcp.enabled", "1"], ...AREE.map((a) => ["mcp.allow." + a, "1"])]), SI = tutti(), privacy = [];
const finta = iaFinta(SI, privacy), { avviati } = finta, p = pagina(finta.comandi), memoria = conMemoria();
memoria.set("assistant.kind", "claude"); for (const k of ["claude", "chatgpt"]) memoria.set("assistant.checked." + k, "sì");
const N = await import("../../ui/nucleo.js"), { motore } = await import("../../ui/assistente-motore.js"), { ia } = await import("../../ui/viste/impostazioni-ia-modelli.js"), { permessi } = await import("../../ui/assistente-pagine.js"), { saluta } = await import("../../ui/chiusura.js");
const finche = async (si, perche) => { for (let i = 0; i < 80 && !si(); i++) await p.quieto(10); assert.ok(si(), perche); };
const testi = () => avviati.map((a) => a.testo.split("\n").at(-1)), chat = (pagina) => motore.parla(pagina), scrive = (pagina, t) => { motore.vai(pagina); chat(pagina).manda(t); };
/** Tre sezioni rispondono, che è il massimo: il messaggio del Diario aspetta. */
const piena = async () => { for (const a of ["training", "nutrition", "today"]) scrive(a, "Domanda " + a); await finche(() => avviati.length === 3, "tre risposte insieme"); scrive("mind", "In fila"); await p.quieto(); assert.equal(chat("mind").fila.length, 1); };
beforeEach(async () => {
  finta.guasta = false; for (const a of avviati) finta.risponde(a); await p.quieto(150); motore.azzera(); motore.caricate = true; motore.avanzo = null; motore.doppie.clear(); motore.consiglieri.clear(); avviati.length = 0;
  Object.assign(SI, tutti()); privacy.length = 0; privacy.push(...["ai_read", "mind_read"].map((purpose) => ({ purpose, granted: true }))); for (const k of ["claude", "chatgpt"]) memoria.set("assistant.checked." + k, "sì");
  ia.usa("claude"); N.aggiorna(); permessi(); await ia.guarda(); await p.quieto(); permessi(); await p.quieto(); motore.segui(); N.stato.errore = null;
});
after(async () => { for (const a of avviati) finta.risponde(a); await p.quieto(100); });   // o il banco aspetterebbe le risposte per sempre

test("«Non usarla più qui»: il messaggio in fila non parte e torna nel campo", async () => {
  await piena(); ia.usa(null); motore.segui(); await p.quieto(200);
  assert.ok(!testi().includes("In fila")); assert.equal(chat("mind").bozza, "In fila"); assert.equal(chat("mind").fila.length, 0);
});
test("cambiato il programma, ciò che era in fila per quello di prima non parte", async () => {
  await piena(); ia.segnaControllato("claude", false); ia.usa("chatgpt"); motore.segui(); await p.quieto(200);
  assert.ok(!testi().includes("In fila")); assert.equal(chat("mind").bozza, "In fila");
});
test("chiusa l'area mentre aspettava, il messaggio non parte e non resta nella conversazione", async () => {
  await piena(); SI["mcp.allow.mind"] = "0"; finta.risponde(avviati[0]); await p.quieto(200);
  assert.ok(!testi().includes("In fila")); assert.equal(chat("mind").bozza, "In fila"); assert.equal(chat("mind").corre, false); assert.equal(chat("mind").chat.messages.length, 0);
});
test("i pareri vanno ai modelli scelti in quella chat, non a quelli della chat aperta adesso", async () => {
  scrive("training", "Prima"); await finche(() => avviati.length === 1); const [uno, due] = ia.scelte.filter((x) => x.kind === "chatgpt"), suo = chat("training").chat.pick;
  motore.consiglia(uno, true); assert.ok(motore.chiedePareri); chat("training").manda("Confronta"); assert.equal(chat("training").fila.length, 1);
  motore.vai("nutrition"); motore.scegli(due); finta.risponde(avviati[0]); await finche(() => avviati.length === 3, "due pareri");
  assert.deepEqual(avviati.slice(1).map((a) => [a.programma, a.modello]), [[suo.kind, suo.model], ["chatgpt", "g-uno"]]);
});
test("tolto dalla fila mentre se ne scrive un altro, nessuno dei due testi si perde", async () => {
  scrive("training", "Prima"); await finche(() => avviati.length === 1); const c = chat("training"); c.manda("In fila"); c.bozza = "Nuovo"; c.togli(c.fila[0]); assert.equal(c.bozza, "In fila\nNuovo");
});
test("se la conversazione non si salva lo si dice, si riprova, e la finestra non si chiude come se fosse salva", async () => {
  finta.guasta = true; scrive("training", "Da non perdere"); await p.quieto(150); const id = chat("training").id;
  assert.match(motore.avanzo ?? "", /Non riesco a salvare/); assert.equal(await saluta(), false);
  finta.guasta = false; assert.equal(await saluta(), true); assert.equal(finta.salvate[id].messages[0].text, "Da non perdere");
});
test("con messaggi in fila la finestra non si chiude in silenzio", async () => {
  const { chiusura } = await import("../../ui/chiusura.js"); chiusura.mostrata = true; try {
    await piena(); await chiusura.chiudi(); assert.match(chiusura.domanda?.perche.join(" ") ?? "", /in fila/); assert.equal(chiusura.domanda.riprova, false); assert.equal(chat("mind").fila.length, 1, "resta in fila"); chiusura.resta();
    chat("mind").togli(chat("mind").fila[0]); await chiusura.chiudi(); assert.match(chiusura.domanda?.perche.join(" ") ?? "", /non inviato/, "tornato nel campo, è ancora da inviare"); chat("mind").bozza = ""; await chiusura.chiudi(); assert.equal(chiusura.domanda, null);
  } finally { chiusura.mostrata = false; chiusura.domanda = null; }
});
test("una conversazione nuova con un testo o un allegato non si perde aprendone un'altra, e si ritrova", async () => {
  scrive("training", "Prima"); await finche(() => avviati.length === 1); finta.risponde(avviati[0]); await p.quieto(150); const vecchia = chat("training"); motore.fresca(); const nuova = chat("training"); assert.ok(nuova !== vecchia && nuova.vuota);
  nuova.bozza = "Messaggio lungo"; nuova.file = [{ id: "a", stored: "a" }]; motore.fresca(); assert.equal(chat("training"), nuova, "«nuova» su una ancora vuota resta quella"); const n = p.quante("assistente.elimina"); motore.apri(vecchia.chat);
  assert.equal(p.quante("assistente.elimina"), n); assert.deepEqual(motore.sospese?.map((c) => c.id), [nuova.id]); motore.apri(motore.sospese[0]); assert.equal(chat("training").bozza, "Messaggio lungo"); assert.equal(chat("training").file.length, 1);
  nuova.bozza = ""; nuova.file = []; motore.apri(vecchia.chat); assert.equal(p.quante("assistente.elimina"), n + 1, "senza niente dentro si toglie, come prima"); assert.deepEqual(motore.sospese, []);
});
test("i file dei messaggi rimasti fuori dal racconto non partono, né per chi risponde né per i pareri", async () => {
  const nomi = (a) => a.file.map((x) => x.name), lungo = "x".repeat(7900), detto = (id, author, text, files) => ({ id, author, text, at: "2027-01-02T08:00:00", ...(files && { files: files.map((name) => ({ id: name, name, stored: name, kind: "pdf" })) }) });
  for (const pareri of [false, true]) {
    avviati.length = 0; motore.fresca(); const c = chat("training");
    c.chat.messages = [detto("a", "person", lungo, ["escluso.pdf"]), ...Array.from({ length: 7 }, (_, i) => detto("m" + i, i % 2 ? "person" : "ai", lungo)), detto("z", "ai", "Ultima"), detto("y", "person", "Con file", ["incluso.pdf"]), detto("w", "ai", "Visto"), detto("q", "person", "Domanda", ["adesso.pdf"])];
    const chi = [{ kind: "claude" }, { kind: "chatgpt" }]; if (pareri) c.pareri(true, chi); else c.comincia();
    await finche(() => avviati.length === (pareri ? 2 : 1), "partiti"); for (const a of avviati) { assert.match(a.testo, /tolti i primi [1-9]/); assert.doesNotMatch(a.testo, /escluso\.pdf/); assert.deepEqual(nomi(a), ["incluso.pdf", "adesso.pdf"]); }
    for (const a of avviati) finta.risponde(a); await p.quieto(150);
  }
});
test("un testo o un allegato nel campo della chat: chiudendo la finestra si chiede", async () => {
  const { chiusura } = await import("../../ui/chiusura.js"); chiusura.mostrata = true; try {
    for (const [campo, pieno, vuoto] of [["bozza", "Da inviare", ""], ["file", [{ id: "a", stored: "a" }], []]]) { chat("training")[campo] = pieno; await chiusura.chiudi(); assert.match(chiusura.domanda?.perche.join(" ") ?? "", /non inviato/, campo); chiusura.resta(); chat("training")[campo] = vuoto; await chiusura.chiudi(); assert.equal(chiusura.domanda, null); }
  } finally { chiusura.mostrata = false; chiusura.domanda = null; }
});

test("un'eliminazione non riuscita rimette la conversazione com'era, e i messaggi non ancora sul disco si riprovano a scrivere", async () => {
  finta.guasta = true; scrive("training", "Da non perdere"); await finche(() => avviati.length === 1, "parte"); finta.risponde(avviati[0]); await p.quieto(100); const c = chat("training").chat; chat("training").bozza = "Bozza"; chat("training").file = [{ id: "a", name: "a", stored: "a" }];
  const elimina = finta.comandi["assistente.elimina"]; finta.comandi["assistente.elimina"] = () => { throw new Error("Disco pieno"); };
  try { await motore.rimuovi(c); } finally { finta.comandi["assistente.elimina"] = elimina; }
  assert.ok(motore.passate.some((x) => x.id === c.id)); assert.ok(!finta.salvate[c.id]); await p.quieto(50); finta.guasta = false; assert.equal(await motore.alSicuro(), true); assert.equal(finta.salvate[c.id].messages[0].text, "Da non perdere");
  motore.apri(c); assert.equal(chat("training").bozza, "Bozza"); assert.equal(chat("training").file.length, 1);
});
test("un allegato ancora in preparazione tiene viva la sua conversazione", async () => {
  scrive("training", "Vecchia"); await finche(() => avviati.length === 1, "parte"); finta.risponde(avviati[0]); await p.quieto(100); const vecchia = chat("training").chat; motore.fresca(); const nuova = chat("training"); assert.notEqual(nuova.id, vecchia.id);
  globalThis.FileReader ??= class { readAsDataURL(b) { b.arrayBuffer().then((x) => { this.result = "data:;base64," + Buffer.from(x).toString("base64"); this.onload(); }); } };
  let pronto; const attesa = new Promise((f) => { pronto = f; }), finito = nuova.allega([{ nome: "nota.txt", byte: 3, dati: async () => { await attesa; return new Blob(["ciao"]); } }]);
  motore.apri(vecchia); assert.ok(motore.vive.has(nuova.id)); assert.ok(motore.sospese.some((x) => x.id === nuova.id)); pronto(); await finito; assert.equal(nuova.file.length, 1); motore.apri(nuova.chat); assert.equal(chat("training").file[0].name, "nota.txt"); nuova.file = [];
});
test("oltre cinque allegati il messaggio non parte: sceglie la persona", async () => {
  const sei = Array.from({ length: 6 }, (_, i) => ({ id: "f" + i, name: "f" + i, stored: "f" + i })), c = chat("training"); motore.vai("training"); c.file = sei.slice(); c.bozza = "Leggi"; c.manda("Leggi"); await p.quieto(50);
  assert.equal(avviati.length, 0); assert.equal(c.bozza, "Leggi"); assert.equal(c.file.length, 6); assert.match(c.rifiuto, /5 file/); c.stacca(sei[0]); c.manda("Leggi"); await finche(() => avviati.length === 1, "parte"); assert.deepEqual(avviati[0].file.map((x) => x.id), ["f1", "f2", "f3", "f4", "f5"]);
});
for (const [che, cambia, dice] of [["non cambia niente: parte", () => {}, null], ["spenta Salute: non parte e lo dice", () => { SI["mcp.allow.health"] = "0"; }, /Non partita: adesso è chiuso Salute/], ["spento quel programma: non parte e lo dice", () => ia.segnaControllato("chatgpt", false), /Non partita: ChatGPT non è attivo/]])
  test("il quarto parere aspetta il suo posto; " + che, async () => {
    motore.vai("health"); const c = chat("health"), lato = () => c.chat.messages.find((m) => m.pair).pair.sides[3];
    c.chat.messages = [{ id: "q", author: "person", text: "Domanda", at: "2027-01-02T10:00:00" }]; c.pareri(true, [{ kind: "claude" }, { kind: "claude", model: "b" }, { kind: "claude", model: "c" }, { kind: "chatgpt" }]); await finche(() => avviati.length === 3, "i primi tre"); assert.ok(lato().queued);
    cambia(); finta.risponde(avviati[0]); await p.quieto(200);
    if (!dice) { assert.equal(avviati.length, 4); assert.equal(avviati[3].programma, "chatgpt"); } else { assert.equal(avviati.length, 3); assert.match(lato().failed, dice); assert.equal(lato().running, false); }
  });
test("fermati mentre si rileggono i permessi, i pareri non partono", async () => {
  motore.vai("health"); const c = chat("health"); c.chat.messages = [{ id: "q", author: "person", text: "Domanda", at: "2027-01-02T10:00:00" }]; c.pareri(true, [{ kind: "claude" }, { kind: "chatgpt" }]);
  for (let i = 0; i < 400 && !c.chat.messages.some((m) => m.pair); i++) await Promise.resolve().then(() => new Promise((f) => setImmediate(f))); assert.ok(c.chat.messages.some((m) => m.pair)); const gia = avviati.length; c.ferma(); await p.quieto(200);
  assert.equal(avviati.length, gia); assert.equal(c.corre, false); if (!gia) assert.ok(c.chat.messages.find((m) => m.pair).pair.sides.every((x) => !x.running && x.failed));
});
test("con un allegato in preparazione il messaggio non parte e il testo resta; appena è pronto partono insieme", async () => {
  const { html, render } = await import("../../ui/terze/preact-htm.js"), { Colonna } = await import("../../ui/assistente.js");
  motore.voluto = false; const disegna = () => render(html`<${Colonna} su=${true} />`, p.radice); N.alDisegno(disegna); disegna(); await p.quieto(100); const c = motore.corrente;
  let pronto; const attesa = new Promise((f) => { pronto = f; }), finito = c.allega([{ nome: "nota.txt", byte: 3, dati: async () => { await attesa; return new Blob(["ciao"]); } }]); c.bozza = "Leggi la nota"; N.notifica(); await p.quieto(100);
  const campo = p.trova("Messaggio alla tua IA"), invia = () => p.trova("Invia"); assert.ok(campo, "il campo c'è"); assert.ok(invia().disabled === true || invia().attr.disabled !== undefined, "pulsante fermo"); campo.gesto("keydown", { key: "Enter" }); c.manda(c.bozza); await p.quieto(100);
  assert.equal(avviati.length, 0); assert.equal(c.bozza, "Leggi la nota"); assert.equal(c.fila.length, 0); pronto(); await finito; await p.quieto(50); invia().gesto("click"); await finche(() => avviati.length === 1, "parte"); assert.deepEqual(avviati[0].file.map((x) => x.id), ["nota.txt"]); render(null, p.radice); N.alDisegno(() => {});
});
test("se le righe di una modifica non si leggono, chi aspetta di scrivere non resta fermo", async () => {
  const c = chat("training"), altra = chat("nutrition"); let partita = false; c.chat.messages.push({ id: "m1", author: "ai", text: "", card: { rows: [{ title: "Prima" }], state: "writing" } });
  motore.scrivi(c, () => true); motore.scrivi(altra, () => { partita = true; return false; }); assert.equal(partita, false); const errore = console.error; console.error = () => {};
  try { await c.scritta("m1", { risposta: true, esito: { ok: false, error: null, changes: [{ table: "workouts", get op() { throw new Error("riga che non si legge"); } }] } }, null).catch(() => {}); } finally { console.error = errore; }
  assert.equal(partita, true); assert.equal(c.scheda("m1").state, "failed"); assert.deepEqual(c.scheda("m1").rows, [{ title: "Prima" }]);
});
test("la correzione di un messaggio resta cambiando sezione, chiudendo si chiede, e rimandata parte una volta", async () => {
  const { html, render } = await import("../../ui/terze/preact-htm.js"), { Colonna } = await import("../../ui/assistente.js"), { chiusura } = await import("../../ui/chiusura.js"), campi = () => p.radice.tutti.filter((x) => x.nodeName === "textarea"), tasto = (t) => p.radice.tutti.find((x) => x.nodeName === "button" && x.textContent.trim() === t);
  globalThis.ResizeObserver ??= class { observe() {} disconnect() {} }; p.radice.constructor.prototype.setSelectionRange ??= () => {}; p.radice.constructor.prototype.getBoundingClientRect ??= () => ({ top: 0, bottom: 0 });
  scrive("today", "Domanda"); await finche(() => avviati.length === 1, "parte"); finta.risponde(avviati[0]); await p.quieto(150); motore.voluto = false; const disegna = () => render(html`<${Colonna} su=${true} />`, p.radice); N.alDisegno(disegna); disegna(); await p.quieto(100); const c = chat("today"); assert.ok(motore.corrente === c);
  try {
    p.trova("Modifica il messaggio").gesto("click"); await p.quieto(50); assert.equal(c.aMeta, false); const sua = () => campi().find((x) => x.value.startsWith("Domanda")); sua().scrive("Domanda corretta"); await p.quieto(50); assert.equal(c.aMeta, true); assert.equal(c.quieta, false);
    N.alDisegno(() => {}); render(null, p.radice); motore.vai("nutrition"); await p.quieto(50); assert.ok(!sua()); assert.ok(motore.vive.has(c.id)); motore.vai("today"); N.alDisegno(disegna); disegna(); await p.quieto(100); assert.equal(sua()?.value, "Domanda corretta");
    chiusura.mostrata = true; await chiusura.chiudi(); assert.match(chiusura.domanda?.perche.join(" ") ?? "", /non inviato/); chiusura.resta();
    tasto("Rimanda").gesto("click"); await finche(() => avviati.length === 2, "rimandata"); await p.quieto(50); assert.equal(testi()[1], "Domanda corretta"); assert.equal(c.corregge, null); assert.equal(c.aMeta, false); assert.ok(!sua());
  } finally { chiusura.mostrata = false; chiusura.domanda = null; render(null, p.radice); N.alDisegno(() => {}); }
});
test("con una correzione aperta, una domanda nuova non la perde: il suo testo torna nel campo", async () => {
  scrive("training", "Domanda"); await finche(() => avviati.length === 1, "parte"); finta.risponde(avviati[0]); await p.quieto(150); const c = chat("training"); c.correggi("Domanda corretta"); c.manda("Altra"); await finche(() => avviati.length === 2, "parte la nuova");
  assert.equal(testi()[1], "Altra"); assert.equal(c.bozza, "Domanda corretta"); assert.equal(c.correzione, null); assert.equal(c.aMeta, true); finta.risponde(avviati[1]); await p.quieto(150); c.bozza = ""; c.correggi("Altra"); c.manda("Terza"); await finche(() => avviati.length === 3); assert.equal(c.bozza, "", "non cambiata, non torna");
});
test("una chat nuova con un messaggio in fila si ritrova fra le conversazioni, e da lì si può ritirare", async () => {
  await piena(); const c = chat("mind"); motore.vai("mind"); motore.fresca(); assert.ok(chat("mind") !== c); assert.deepEqual(motore.sospese.map((x) => x.id), [c.id]); motore.apri(c.chat); assert.ok(chat("mind") === c); c.togli(c.fila[0]); assert.equal(c.bozza, "In fila");
});
