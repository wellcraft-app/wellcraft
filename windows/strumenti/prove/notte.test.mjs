// Una notte ha una riga sola: riscriverne la durata non fa perdere gli orari senza dirlo.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { sposta } from "./giorni.mjs";

const oggi = new Date().toLocaleDateString("sv-SE"), ieri = sposta(oggi, -1), LA_NOTTE = { date: oggi, start_at: ieri + "T23:30:00", end_at: oggi + "T07:00:00", minutes: 450, source: "phone" };
let notte = LA_NOTTE, guasto = null, salvata = null, sotto = null;
const p = pagina({ "sleep.list": () => { if (guasto) throw guasto; return notte ? [notte] : []; }, "sleep.delete": () => { notte = sotto; return {}; }, "sleep.save": (a) => { salvata = a; return { ...a }; }, "mind.checkin.get": () => ({ checkin: null }), "mind.checkin.save": () => ({}) });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { ModuloMisura } = await import("../../ui/viste/salute-moduli.js"), { Checkin } = await import("../../ui/viste/checkin.js");
let vista = null, chiuso = 0; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, avviso = () => /Gli orari di questa notte non tornano/.test(p.radice.textContent), scrive = async (n, t) => { p.trova(n).scrive(t); await p.quieto(50); }, premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(150); }, invia = async () => { p.radice.tutti.find((n) => n.nodeName.toLowerCase() === "form").gesto("submit"); await p.quieto(150); };
beforeEach(async () => { vista = null; render(null, p.radice); notte = LA_NOTTE; guasto = null; salvata = null; chiuso = 0; nav.bozzeMente = {}; N.stato.errore = null; N.aggiorna(); await p.quieto(50); });
const nuova = () => mostra(() => html`<${ModuloMisura} che="sleep" chiudi=${() => chiuso++} />`), checkin = () => mostra(() => html`<${Checkin} giorno=${oggi} modifica=${true} setModifica=${() => {}} />`);

test("una notte nuova dove ce n'è già una tiene gli orari, se la durata torna", async () => {
  await nuova(); await scrive("Ore", "7"); await scrive("Minuti", "0"); assert.ok(!avviso()); await invia();
  assert.deepEqual(salvata, { date: oggi, minutes: 420, start_at: LA_NOTTE.start_at, end_at: LA_NOTTE.end_at }); assert.equal(chiuso, 1);
});
test("se la durata non torna lo dice prima, e restano solo le ore", async () => {
  await nuova(); await scrive("Ore", "4"); assert.ok(avviso()); await invia(); assert.deepEqual(salvata, { date: oggi, minutes: 240 });
});
test("anche correggendo la notte: con la stessa durata resta anche da dove viene", async () => {
  await mostra(() => html`<${ModuloMisura} che="sleep" riga=${{ at: oggi, notte: 450 }} chiudi=${() => chiuso++} />`); await invia();
  assert.deepEqual(salvata, { date: oggi, minutes: 450, start_at: LA_NOTTE.start_at, end_at: LA_NOTTE.end_at, source: "phone" });
  await scrive("Ore", "4"); assert.ok(avviso());
});
test("se la notte di prima non si legge non si scrive, e il modulo resta", async () => {
  await nuova(); await scrive("Ore", "7"); guasto = { code: "db", message: "Archivio occupato." }; await invia(); assert.equal(salvata, null); assert.equal(chiuso, 0); assert.ok(N.stato.errore);
});
test("senza una notte, o senza orari, si salva la durata e non si avvisa", async () => {
  for (const n of [null, { date: oggi, minutes: 450, start_at: null, end_at: null, source: "manual" }]) { notte = n; N.aggiorna(); await nuova(); await scrive("Ore", "4"); assert.ok(!avviso()); await invia(); assert.deepEqual(salvata, { date: oggi, minutes: 240 }); render(null, p.radice); }
});
test("«Annulla» rimette la notte anche se sotto ce n'è una di Salute, e mai sopra una notte nuova", async () => {
  const { togliNotte } = await import("../../ui/viste/notte.js"), mia = { date: oggi, minutes: 400, start_at: null, end_at: null, source: "manual" };
  notte = mia; sotto = { ...mia, minutes: 420, source: "health" }; await (await togliNotte(oggi, mia))(); assert.deepEqual(salvata, { date: oggi, minutes: 400, source: "manual" });
  notte = mia; salvata = null; const rimetti = await togliNotte(oggi, mia); notte = { ...mia, minutes: 300 }; await rimetti(); assert.equal(salvata, null); assert.ok(N.stato.errore); sotto = null;
});
test("dal Diario vale lo stesso", async () => {
  await checkin(); await scrive("Ore di sonno, ore", "8"); assert.ok(!avviso()); await premi("Salva check-in"); assert.equal(salvata.start_at, LA_NOTTE.start_at);
  await checkin(); await scrive("Ore di sonno, ore", "4"); assert.ok(avviso()); await premi("Salva check-in"); assert.equal(salvata.minutes, 270); assert.ok(!("start_at" in salvata));
});
