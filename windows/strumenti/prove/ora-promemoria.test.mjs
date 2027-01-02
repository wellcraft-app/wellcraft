// L'ora di un promemoria del Diario (ModuloPromemoria, ui/viste/diario-parti.js): si riscrive solo se la persona l'ha toccata.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto } from "./dom-finto.mjs";

let riga, scritte = [], rotto = false;
const p = pagina({ ...statoFinto(), "settings.reminders.list": () => [{ ...riga }], "settings.reminders.save": (a) => { if (rotto) throw new Error("Archivio occupato"); scritte.push(a); riga = { ...riga, ...a, enabled: a.enabled ? 1 : 0 }; return { id: 1 }; } });
Object.assign(globalThis, { innerWidth: 1280, innerHeight: 800 }); globalThis.ResizeObserver ??= class { observe() {} unobserve() {} disconnect() {} }; document.getElementById ??= () => null;
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Campanella } = await import("../../ui/viste/diario-parti.js");
let su = false; const disegna = () => su && render(html`<${Campanella} pratica="time" />`, p.radice); N.alDisegno(disegna);
const ora = () => p.radice.tutti.find((x) => x.nodeName === "input" && x.attr.type === "time"), campana = () => p.radice.tutti.find((x) => x.nodeName === "button" && x.attr["aria-haspopup"] === "dialog"), altrove = async (time) => { riga = { ...riga, time }; N.aggiorna(); await p.quieto(150); }, chiude = async () => { su = false; render(null, p.radice); await p.quieto(150); }, giorno = (g) => p.radice.tutti.find((x) => x.nodeName === "button" && x.attr["aria-label"] === g);
beforeEach(async () => { await chiude(); riga = { id: 1, kind: "mind_time", title: "WellCraft", time: "08:00", weekdays: "1,2", enabled: 1, lead_days: 1 }; scritte = []; rotto = false; N.stato.errore = null; N.aggiorna(); su = true; disegna(); await p.quieto(100); campana().gesto("click"); await p.quieto(100); assert.equal(ora().value, "08:00"); });
after(chiude);

test("cambiata altrove e non toccata qui: si vede quella nuova, e chiudendo non si riscrive", async () => {
  await altrove("21:30"); assert.equal(ora().value, "21:30"); await p.quieto(600); await chiude(); assert.equal(scritte.length, 0); assert.equal(riga.time, "21:30");
});
test("toccata qui: resta e si salva, subito dopo o chiudendo; poi segue di nuovo l'archivio", async () => {
  ora().scrive("09:15"); await altrove("21:30"); assert.equal(ora().value, "09:15"); await p.quieto(600); assert.deepEqual(scritte.map((x) => x.time), ["09:15"]);
  await altrove("22:00"); assert.equal(ora().value, "22:00"); ora().scrive("07:45"); await p.quieto(20); await chiude(); assert.equal(riga.time, "07:45"); assert.equal(scritte.length, 2);
});
test("un giorno cambiato salva anche l'ora toccata, che da lì non conta più come toccata", async () => {
  ora().scrive("09:15"); await p.quieto(20); (giorno("Mercoledì") ?? giorno("Wednesday")).gesto("click"); await p.quieto(150); assert.equal(riga.time, "09:15"); assert.equal(riga.weekdays, "1,2,3");
  await altrove("20:00"); assert.equal(ora().value, "20:00"); (giorno("Giovedì") ?? giorno("Thursday")).gesto("click"); await p.quieto(150); assert.equal(riga.time, "20:00");
});
test("se il salvataggio non riesce l'ora scritta resta, e si riprova chiudendo", async () => {
  rotto = true; ora().scrive("09:15"); await p.quieto(700); assert.equal(riga.time, "08:00"); assert.equal(ora().value, "09:15"); rotto = false; await chiude(); assert.equal(riga.time, "09:15");
});
test("due giorni toccati di fila restano tutti e due, e un giorno subito dopo l'interruttore non lo riaccende", async () => {
  const g = (a, b) => giorno(a) ?? giorno(b), [mer, gio] = [g("Mercoledì", "Wednesday"), g("Giovedì", "Thursday")]; mer.gesto("click"); gio.gesto("click"); await p.quieto(300); assert.equal(riga.weekdays, "1,2,3,4");
  const i = p.radice.tutti.find((x) => x.attr.role === "switch" || (x.nodeName === "input" && x.attr.type === "checkbox")), v = g("Venerdì", "Friday"); i.checked = false; i.gesto("change"); i.gesto("click"); v.gesto("click"); await p.quieto(300); assert.equal(riga.enabled, 0); assert.equal(riga.weekdays, "1,2,3,4,5");
});
