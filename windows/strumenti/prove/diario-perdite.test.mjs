// Check-in e notte: niente si perde senza dirlo, e «Annulla» non copre ciò che è stato scritto dopo (ui/viste/checkin.js, notte.js).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { sposta } from "./giorni.mjs";

const oggi = new Date().toLocaleDateString("sv-SE"), ieri = sposta(oggi, -1), LA_NOTTE = { date: oggi, start_at: ieri + "T23:00:00", end_at: oggi + "T07:00:00", minutes: 480, source: "phone" };
let notte, c, rotto = null, aspetta = null; const disco = () => { const e = new Error("Disco pieno"); throw e; };
const p = pagina({ "sleep.list": () => (notte ? [notte] : []), "sleep.save": (a) => { if (rotto) disco(); notte = { start_at: null, end_at: null, source: "manual", ...a }; return {}; }, "sleep.delete": () => { if (rotto) disco(); notte = null; return { deleted: true }; }, "trash.forget": () => ({}),
  "mind.checkin.get": () => ({ checkin: c }), "mind.checkin.save": async (a) => { await aspetta; c = { ...c, ...a }; return {}; }, "mind.checkin.delete": () => { c = null; return {}; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { ModuloMisura } = await import("../../ui/viste/salute-moduli.js"), { Checkin, eliminaCheckin } = await import("../../ui/viste/checkin.js"), { BarraAnnulla, chiudi } = await import("../../ui/annulla.js"), { togli } = await import("../../ui/viste/diario-parole.js");
let vista = null, modifica = true; const disegna = () => vista && render(html`<div>${vista()}<${BarraAnnulla} /></div>`, p.radice); N.alDisegno(disegna);
const testo = () => p.radice.textContent, mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, scrive = async (n, t) => { p.trova(n).scrive(t); await p.quieto(50); }, tasto = (n) => p.radice.tutti.find((x) => x.nodeName === "button" && x.textContent.trim() === n), premi = async (n) => { assert.ok(tasto(n), "manca " + n); tasto(n).gesto("click"); await p.quieto(200); }, errore = () => N.stato.errore?.message ?? "";
const annulla = async () => { const b = p.radice.tutti.find((x) => x.attr?.class === "annulla" || x.className === "annulla"); assert.ok(b, "manca «Annulla»"); b.tutti.find((x) => x.nodeName === "button").gesto("click"); await p.quieto(200); };
const checkin = () => mostra(() => html`<${Checkin} giorno=${oggi} modifica=${modifica} setModifica=${(v) => { modifica = v; disegna(); }} />`);
beforeEach(async () => { await chiudi(); vista = null; render(null, p.radice); notte = { ...LA_NOTTE }; c = { date: oggi, mood: 3, note: "Prima", created_at: oggi + "T08:00:00" }; rotto = aspetta = null; modifica = true; nav.bozzeMente = {}; N.stato.errore = null; N.aggiorna(); await p.quieto(50); });

test("una notte arrivata mentre il modulo era aperto non perde gli orari senza dirlo; si salva dopo averla vista", async () => {
  for (const apre of [checkin, () => mostra(() => html`<${ModuloMisura} che="sleep" chiudi=${() => {}} />`)]) {
    notte = null; nav.bozzeMente = {}; modifica = true; N.aggiorna(); await p.quieto(50); await apre(); const campo = apre === checkin ? "Ore di sonno, ore" : "Ore", salva = async () => { if (apre === checkin) return premi("Salva check-in"); p.radice.tutti.find((n) => n.nodeName === "form").gesto("submit"); await p.quieto(200); };
    await scrive(campo, "4"); notte = { ...LA_NOTTE }; await salva(); assert.equal(notte.minutes, 480); assert.match(errore(), /questa notte è cambiata/); assert.match(testo(), /Gli orari di questa notte non tornano/); assert.equal(p.trova(campo).value, "4");
    N.stato.errore = null; await salva(); assert.equal(notte.minutes, 240); render(null, p.radice); vista = null;
  }
});
test("svuotare le ore lo dice prima, e «Annulla» rimette la notte intera", async () => {
  await checkin(); await scrive("Ore di sonno, ore", ""); assert.ok(!/questa notte si toglie/.test(testo())); await scrive("Ore di sonno, minuti", ""); assert.match(testo(), /questa notte si toglie dal Diario, orari compresi/);
  await premi("Salva check-in"); assert.equal(notte, null); await annulla(); assert.deepEqual(notte, LA_NOTTE);
});
test("tolti insieme check-in e notte, «Annulla» rimette tutti e due", async () => {
  await checkin(); await scrive("Nota del check-in", ""); p.trova("Umore, 3 su 5").gesto("click"); await p.quieto(50); await scrive("Ore di sonno, ore", ""); await scrive("Ore di sonno, minuti", ""); await premi("Salva check-in");
  assert.deepEqual([c, notte], [null, null]); await annulla(); assert.equal(c.note, "Prima"); assert.equal(c.mood, 3); assert.deepEqual(notte, LA_NOTTE);
});
test("«Annulla» non copre un check-in o una notte scritti dopo", async () => {
  await mostra(() => html`<i />`); await eliminaCheckin(c, oggi); await p.quieto(100); c = { date: oggi, note: "Nuova" }; await annulla(); assert.equal(c.note, "Nuova"); assert.match(errore(), /un altro check-in/);
  await togli({ tipo: "sonno", nome: "Sonno", riga: LA_NOTTE }, oggi); await p.quieto(100); notte = { date: oggi, minutes: 300, source: "manual" }; await annulla(); assert.equal(notte.minutes, 300); assert.match(errore(), /altre ore/);
});
test("le ore che vengono da Salute non si tolgono in silenzio", async () => {
  notte = { ...LA_NOTTE, source: "health" }; await checkin(); await scrive("Ore di sonno, ore", ""); await scrive("Ore di sonno, minuti", ""); await premi("Salva check-in"); assert.match(errore(), /vengono da Salute/); assert.equal(p.quante("sleep.delete") > 0 && !notte, false);
});
test("salvato a metà: si dice che il check-in c'è, e restano da salvare solo le ore", async () => {
  await checkin(); await scrive("Nota del check-in", "Dopo"); await scrive("Ore di sonno, minuti", "30"); rotto = true; await premi("Salva check-in");
  assert.equal(errore(), "Il check-in è aggiornato, le ore di sonno no: Disco pieno"); assert.equal(c.note, "Dopo"); const k = nav.bozzeMente[oggi]; assert.equal(k.base.nota, "Dopo"); assert.equal(k.bozza.minuti, "30");
  const prima = p.quante("mind.checkin.save"); rotto = null; await premi("Salva check-in"); assert.equal(p.quante("mind.checkin.save"), prima); assert.equal(notte.minutes, 510); assert.equal(nav.bozzeMente[oggi], undefined);
});
test("solo le ore, non salvate: il motivo e basta", async () => { await checkin(); await scrive("Ore di sonno, minuti", "30"); rotto = true; await premi("Salva check-in"); assert.equal(errore(), "Disco pieno"); });
test("mentre si salva «Annulla» è fermo", async () => {
  await checkin(); await scrive("Nota del check-in", "Dopo"); let va; aspetta = new Promise((f) => { va = f; }); tasto("Salva check-in").gesto("click"); await p.quieto(50); const b = tasto("Annulla"); assert.ok(b.disabled || b.attr.disabled !== undefined); va(); await p.quieto(200); assert.equal(c.note, "Dopo");
});
test("le risposte già salvate si leggono anche senza vederle", async () => {
  modifica = false; await mostra(() => html`<${Checkin} giorno=${oggi} modifica=${false} setModifica=${() => {}} cella=${{ dentro: 600, alta: 600 }} />`); assert.match(testo(), /Umore, 3 su 5/); assert.match(testo(), /Energia: senza risposta/); assert.ok(p.radice.tutti.filter((x) => x.nodeName === "b" && /^[1-5]$/.test(x.textContent)).every((x) => x.attr["aria-hidden"] === "true"));
});
test("svuotate le ore di una notte che intanto è cambiata, non si toglie: si vede quella nuova e si salva di nuovo", async () => {
  await checkin(); await scrive("Ore di sonno, ore", ""); await scrive("Ore di sonno, minuti", ""); const nuova = { ...LA_NOTTE, start_at: ieri + "T22:30:00", end_at: oggi + "T06:30:00" }; notte = { ...nuova };
  await premi("Salva check-in"); assert.deepEqual(notte, nuova); assert.match(errore(), /questa notte è cambiata, e non è stata tolta/); assert.match(testo(), /questa notte si toglie dal Diario/);
  N.stato.errore = null; await premi("Salva check-in"); assert.equal(notte, null); await annulla(); assert.deepEqual(notte, nuova);
});
test("anche dall'elenco del giorno: la riga vecchia non toglie la notte nuova", async () => {
  await togli({ tipo: "sonno", nome: "Ore di sonno", riga: { ...LA_NOTTE, minutes: 300 } }, oggi); await p.quieto(50); assert.deepEqual(notte, LA_NOTTE); assert.match(errore(), /non è stata tolta/);
});
test("e dalle misure di Salute: cambiata intanto, la notte resta; uguale, si toglie e «Annulla» la rimette", async () => {
  const { ElencoMisure } = await import("../../ui/viste/salute-elenchi.js"); document.getElementById = () => null; await mostra(() => html`<${ElencoMisure} voce="sleep" chiedi=${() => {}} />`);
  const elimina = async () => { const b = p.radice.tutti.find((n) => n.nodeName === "button" && (n.attr["aria-label"] ?? n.textContent).startsWith("Elimina")); assert.ok(b, "la notte si vede"); b.gesto("click"); await p.quieto(200); };
  const nuova = { ...LA_NOTTE, minutes: 450 }; notte = { ...nuova }; await elimina(); assert.deepEqual(notte, nuova); assert.match(errore(), /non è stata tolta/); N.stato.errore = null; await p.quieto(200);
  Object.assign(nuova, { start_at: ieri + "T22:00:00", end_at: oggi + "T05:30:00" }); notte = { ...nuova }; await elimina(); assert.deepEqual(notte, nuova, "stessa durata, altri orari"); assert.match(errore(), /non è stata tolta/); N.stato.errore = null; await p.quieto(200); await elimina(); assert.equal(notte, null); await annulla(); assert.deepEqual(notte, nuova);
});
test("cambiati gli orari mentre si accorciava la notte, non si perdono senza averli visti, anche se pure quelli di prima si perdevano", async () => {
  const altra = { ...LA_NOTTE, start_at: ieri + "T22:00:00", end_at: oggi + "T06:00:00" }; await checkin(); await scrive("Ore di sonno, ore", "4"); notte = { ...altra }; await premi("Salva check-in"); assert.deepEqual(notte, altra); assert.match(errore(), /questa notte è cambiata/);
  N.stato.errore = null; await premi("Salva check-in"); assert.equal(notte.minutes, 240);
});
test("un check-in cambiato da un'altra finestra non si elimina senza averlo visto, e una risposta non toccata non si riscrive", async () => {
  await checkin(); const vecchio = { ...c }; c = { ...c, note: "Dopo" }; assert.equal(await eliminaCheckin(vecchio, oggi), false); assert.equal(c?.note, "Dopo"); assert.match(errore(), /questo check-in è cambiato/); N.stato.errore = null; await p.quieto(150);
  await scrive("Nota del check-in", "Mia"); c = { ...c, mood: 5 }; await premi("Salva check-in"); assert.equal(c.mood, 5); assert.equal(c.note, "Mia"); assert.equal(await eliminaCheckin({ ...c }, oggi), true); assert.equal(c, null); await chiudi();
});
test("una notte cambiata altrove non si riscrive senza averla vista, anche se non ha orari", async () => {
  notte = { date: oggi, start_at: null, end_at: null, minutes: 420, source: "manual" }; N.aggiorna(); await checkin(); await scrive("Ore di sonno, minuti", "10"); notte = { ...notte, minutes: 480 }; await premi("Salva check-in"); assert.equal(notte.minutes, 480); assert.match(errore(), /questa notte è cambiata\. Controlla/);
  N.stato.errore = null; await premi("Salva check-in"); assert.equal(notte.minutes, 430);
});
