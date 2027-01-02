// Ciò che si scrive nel check-in mentre si salva non si perde (ui/viste/checkin.js).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

let rotto = false, c, aspetta, modifica, versione = 1;
const p = pagina({ "system.data_version": () => ({ version: versione }), "mind.checkin.get": () => ({ checkin: c }), "sleep.list": () => [], "mind.checkin.save": async (a) => { await aspetta; if (rotto) throw new Error("Disco pieno"); c = { ...c, ...a }; versione++; return {}; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { oggi } = await import("../../ui/formati.js"), { Checkin } = await import("../../ui/viste/checkin.js");
let vista = false; const disegna = () => vista && render(html`<${Checkin} giorno=${oggi()} modifica=${modifica} setModifica=${(v) => { modifica = v; disegna(); }} />`, p.radice); N.alDisegno(disegna);
const nota = () => p.trova("Nota del check-in"), salva = () => p.radice.tutti.find((x) => x.nodeName === "button" && x.textContent.trim() === "Salva check-in"), lascia = () => { let va; aspetta = new Promise((f) => { va = f; }); return va; };
beforeEach(async () => { vista = false; render(null, p.radice); nav.bozzeMente = {}; c = null; rotto = false; aspetta = null; modifica = true; N.aggiorna(); vista = true; disegna(); await p.quieto(150); });

test("scritto altro mentre si salva: resta nel campo, e si salva dopo", async () => {
  const va = lascia(); nota().scrive("Prima"); await p.quieto(50); salva().gesto("click"); await p.quieto(50); nota().scrive("Prima e dopo"); await p.quieto(50); va(); await p.quieto(200);
  assert.equal(c.note, "Prima"); assert.equal(nota().value, "Prima e dopo"); assert.equal(nav.bozzeMente[oggi()].bozza.nota, "Prima e dopo"); assert.equal(modifica, true);
  salva().gesto("click"); await p.quieto(200); assert.equal(c.note, "Prima e dopo"); assert.equal(nav.bozzeMente[oggi()], undefined); assert.equal(modifica, false);
});
test("tornati al testo di partenza mentre si salva: resta da salvare, e non vince quello di mezzo", async () => {
  c = { note: "Di partenza", mood: 3 }; versione++; N.aggiorna(); await p.quieto(150); const va = lascia(); nota().scrive("Di mezzo"); await p.quieto(50); salva().gesto("click"); await p.quieto(50);
  nota().scrive("Di partenza"); await p.quieto(50); assert.equal(nav.bozzeMente[oggi()]?.bozza.nota, "Di partenza"); va(); await p.quieto(400);
  assert.equal(c.note, "Di mezzo"); assert.equal(nota().value, "Di partenza"); assert.ok(!salva().disabled && salva().attr.disabled === undefined); salva().gesto("click"); await p.quieto(400); assert.equal(c.note, "Di partenza"); assert.equal(c.mood, 3); assert.equal(nav.bozzeMente[oggi()], undefined);
});
test("se non si salva la bozza resta, e si può riprovare; tornati com'era non resta niente", async () => {
  rotto = true; nota().scrive("Da riprovare"); await p.quieto(50); salva().gesto("click"); await p.quieto(150); assert.equal(c, null); assert.equal(nota().value, "Da riprovare"); rotto = false; salva().gesto("click"); await p.quieto(200); assert.equal(c.note, "Da riprovare");
  modifica = true; rotto = true; const va = lascia(); disegna(); await p.quieto(150); nota().scrive("Altro"); await p.quieto(50); salva().gesto("click"); await p.quieto(50); nota().scrive("Da riprovare"); await p.quieto(50); va(); await p.quieto(150); assert.equal(nav.bozzeMente[oggi()], undefined);
});
test("senza altro scritto il modulo si chiude e la bozza si toglie", async () => {
  const va = lascia(); nota().scrive("Solo questa"); await p.quieto(50); salva().gesto("click"); await p.quieto(50); va(); await p.quieto(200); assert.equal(nav.bozzeMente[oggi()], undefined); assert.equal(modifica, false);
});
