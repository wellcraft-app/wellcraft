// Ciò che si scrive mentre il testo di prima si salva non si cancella (ui/viste/salute-elenchi.js: la preparazione di una visita, una sua voce, a chi si è dato un documento).
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

const st = statoFinto(); let prep = [], dati = []; const visita = { id: 1, title: "Visita di prova", starts_at: "2099-01-10T10:00:00", status: "scheduled" };
const p = pagina({ ...st, "health.appointments.list": () => [visita], "health.appointments.get": () => ({ ...visita, prep }), "health.deadlines.list": () => [], "health.documents.list": () => [], "health.documents.get": () => ({ id: 1, title: "Referto inventato", kind: "other", date: "2027-01-01", shares: dati.map((recipient, id) => ({ id, recipient, channel: "Email", at: "2027-01-01" })) }),
  "health.prep.add": async (a) => { await lento(80); prep = [...prep, { id: prep.length + 1, kind: a.kind, text: a.text, done: 0 }]; return {}; }, "health.prep.update": async (a) => { await lento(80); prep = prep.map((x) => (x.id === a.id ? { ...x, text: a.text } : x)); return {}; }, "health.shares.add": async (a) => { await lento(80); dati = [...dati, a.recipient]; return {}; } });
globalThis.ResizeObserver = class { constructor(f) { this.f = f; } observe() { setTimeout(() => this.f([{ contentRect: { width: 900, height: 600 } }]), 1); } unobserve() {} disconnect() {} }; document.getElementById = () => null;
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { ElencoAgenda, Condivisioni } = await import("../../ui/viste/salute-elenchi.js");
let vista = null; const disegna = () => render(vista && vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, invia = (c) => { let n = c; while (n && n.nodeName.toLowerCase() !== "form") n = n.parentNode; n.gesto("submit"); };
beforeEach(async () => { prep = []; dati = []; await mostra(null); N.aggiorna(); }); after(() => mostra(null));

test("nella preparazione di una visita resta ciò che si scrive mentre la voce di prima si salva; se no il campo si svuota", async () => {
  await mostra(() => html`<${ElencoAgenda} voce="v1" chiedi=${() => {}} />`); const c = () => p.trova("Che cosa vuoi ricordare?");
  c().scrive("Chiedere degli esami"); await p.quieto(); invia(c()); await p.quieto(20); c().scrive("Portare la prescrizione"); await p.quieto(200); assert.deepEqual(prep.map((x) => x.text), ["Chiedere degli esami"]); assert.equal(c().value, "Portare la prescrizione");
  invia(c()); await p.quieto(200); assert.equal(prep.length, 2); assert.equal(c().value, "");
});
test("la voce che si corregge resta aperta se si scrive ancora mentre si salva; se no si chiude", async () => {
  prep = [{ id: 1, kind: "question", text: "Prima", done: 0 }]; N.aggiorna(); await mostra(() => html`<${ElencoAgenda} voce="v1" chiedi=${() => {}} />`); const c = () => p.radice.tutti.find((x) => x.attr?.["aria-label"] === "Testo");
  p.trova("Modifica, Prima").gesto("click"); await p.quieto(50); c().scrive("Seconda"); await p.quieto(); invia(c()); await p.quieto(20); c().scrive("Seconda e terza"); await p.quieto(200); assert.equal(c()?.value, "Seconda e terza"); assert.equal(prep[0].text, "Seconda");
  invia(c()); await p.quieto(200); assert.ok(!c()); assert.equal(prep[0].text, "Seconda e terza");
});
test("anche «A chi» resta, se intanto si scrive un altro nome", async () => {
  await mostra(() => html`<${Condivisioni} id=${1} chiudi=${() => {}} chiedi=${() => {}} />`); const c = () => p.trova("A chi");
  c().scrive("Primo"); await p.quieto(); invia(c()); await p.quieto(20); c().scrive("Secondo"); await p.quieto(200); assert.deepEqual(dati, ["Primo"]); assert.equal(c().value, "Secondo"); invia(c()); await p.quieto(200); assert.deepEqual(dati, ["Primo", "Secondo"]); assert.equal(c().value, "");
});
