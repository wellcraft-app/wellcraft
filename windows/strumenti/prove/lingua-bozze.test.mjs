// Cambiare lingua ricarica la pagina: prima si salva ciò che si può e si chiede per il resto, come chiudendo la finestra (ui/chiusura.js).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { iaFinta, conMemoria } from "./ia-finta.mjs";

const SI = {}, finta = iaFinta(SI, []), p = pagina({ ...finta.comandi, "mind.checkin.get": () => ({ checkin: null }), "sleep.list": () => [], "settings.reminders.list": () => [] }), memoria = conMemoria(); memoria.set("lingua", "it");
let ricariche = 0; location.reload = () => { ricariche++; };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { oggi } = await import("../../ui/formati.js"), { chiusura, primaDiChiudere } = await import("../../ui/chiusura.js");
const { DomandaChiusura } = await import("../../ui/chiusura-domanda.js"), { Checkin } = await import("../../ui/viste/checkin.js"), { Preferenze } = await import("../../ui/viste/impostazioni-preferenze.js"), { motore } = await import("../../ui/assistente-motore.js");
let vista = null; const disegna = () => vista && render(html`<div>${vista()}<${DomandaChiusura} /></div>`, p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, tasto = (n) => p.radice.tutti.find((x) => ["button", "label"].includes(x.nodeName) && x.textContent.trim() === n), premi = async (n) => { assert.ok(tasto(n), "manca " + n); tasto(n).gesto("click"); await p.quieto(150); }, chiede = () => /Cambiare lingua senza salvare\?/.test(p.radice.textContent);
beforeEach(async () => { vista = null; render(null, p.radice); nav.bozzeMente = {}; motore.chat = {}; chiusura.resta(); N.stato.errore = null; memoria.set("lingua", "it"); ricariche = 0; await p.quieto(50); });
const preferenze = () => mostra(() => html`<${Preferenze} />`);

test("senza niente in sospeso la lingua cambia subito", async () => { await preferenze(); await premi("English"); assert.equal(ricariche, 1); assert.equal(memoria.get("lingua"), "en"); });
test("con un check-in a metà si chiede: «Annulla» lo tiene, lingua compresa; poi si può scartare", async () => {
  await mostra(() => html`<${Checkin} giorno=${oggi()} modifica=${true} setModifica=${() => {}} />`); p.trova("Nota del check-in").scrive("Da non perdere"); await p.quieto(50);
  await preferenze(); await premi("English"); assert.ok(chiede()); assert.match(p.radice.textContent, /un check-in non ancora salvato/); assert.equal(ricariche, 0);
  await premi("Annulla"); assert.ok(!chiede()); assert.equal(memoria.get("lingua"), "it"); assert.equal(nav.bozzeMente[oggi()].bozza.nota, "Da non perdere");
  await premi("English"); await premi("Cambia senza salvare"); assert.equal(ricariche, 1); assert.equal(memoria.get("lingua"), "en");
});
test("con un messaggio in fila si chiede", async () => { await preferenze(); motore.chat.training = { fila: [{}], aMeta: false }; await chiusura.cambiaLingua("en"); await p.quieto(50); assert.ok(chiede()); assert.match(p.radice.textContent, /messaggi in fila/); assert.equal(ricariche, 0); });
test("si aspetta ciò che si sta scrivendo; se non si scrive, «Riprova» cambia la lingua e non chiude", async () => {
  let va = false, scritto = 0; const togli = primaDiChiudere(async () => { await new Promise((f) => setTimeout(f, 30)); if (!va) return false; scritto++; assert.equal(ricariche, 0); });
  try { await preferenze(); await premi("English"); assert.ok(chiede()); assert.equal(ricariche, 0); va = true; await premi("Riprova"); assert.equal(scritto, 1); assert.equal(ricariche, 1); assert.equal(p.quante("chiudi_ora"), 0); } finally { togli(); }
});
test("chiudere la finestra con un check-in a metà chiede, con le parole della chiusura", async () => {
  nav.bozzeMente = { [oggi()]: { bozza: {}, base: {} } }; await preferenze(); await chiusura.chiudi(); await p.quieto(50); assert.match(p.radice.textContent, /Chiudere senza salvare\?/); assert.ok(!chiede()); await premi("Annulla");
});
