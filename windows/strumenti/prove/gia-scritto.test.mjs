// «Ciò che avevi già scritto» (GiaScritto, ui/viste/diario-parti.js): togliere un campo del piano non tocca gli altri.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, lento } from "./dom-finto.mjs";

const VUOTO = { early_signals: "", what_helps: "", what_to_avoid: "", first_steps: "", evening_routine: "" };
let piano, rotta = false, attesa = 0;
const p = pagina({ "mind.plan.get": () => { if (rotta) throw new Error("Archivio occupato"); return { plan: { ...piano }, contacts: [] }; }, "mind.plan.save": async (a) => { await lento(attesa); piano = { ...VUOTO, ...a }; return {}; }, "trash.forget": () => ({}) });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { GiaScritto } = await import("../../ui/viste/diario-parti.js"), { BarraAnnulla, chiudi } = await import("../../ui/annulla.js");
let su = false; const disegna = () => su && render(html`<div><${GiaScritto} solo /><${BarraAnnulla} /></div>`, p.radice); N.alDisegno(disegna);
const elimina = (i) => p.radice.tutti.filter((x) => x.nodeName === "button" && /^(Elimina|Delete), /.test(x.attr["aria-label"] ?? ""))[i], annulla = () => p.radice.tutti.find((x) => x.attr?.class === "annulla" || x.className === "annulla").tutti.find((x) => x.nodeName === "button").gesto("click");
beforeEach(async () => { await chiudi(); su = false; render(null, p.radice); piano = { ...VUOTO, early_signals: "uno", what_helps: "due", first_steps: "tre" }; rotta = false; attesa = 0; N.stato.errore = null; p.chiamate.length = 0; N.aggiorna(); su = true; disegna(); await p.quieto(100); });
after(async () => { await chiudi(); su = false; render(null, p.radice); });

test("un campo cambiato altrove e non ancora riletto resta com'è, e «Annulla» rimette solo il suo", async () => {
  piano.what_helps = "due, cambiato altrove"; elimina(0).gesto("click"); await p.quieto(150); assert.deepEqual(piano, { ...VUOTO, what_helps: "due, cambiato altrove", first_steps: "tre" });
  piano.first_steps = "tre, cambiato dopo"; annulla(); await p.quieto(150); assert.deepEqual(piano, { ...VUOTO, early_signals: "uno", what_helps: "due, cambiato altrove", first_steps: "tre, cambiato dopo" });
});
test("«Annulla» non copre ciò che intanto è stato scritto in quel campo", async () => {
  elimina(0).gesto("click"); await p.quieto(150); piano.early_signals = "scritto altrove"; annulla(); await p.quieto(150); assert.equal(piano.early_signals, "scritto altrove"); assert.match(N.stato.errore?.message ?? "", /resta quello/);
});
test("se il piano non si legge non si scrive niente, e lo si dice", async () => {
  rotta = true; elimina(0).gesto("click"); await p.quieto(150); assert.equal(p.quante("mind.plan.save"), 0); assert.equal(piano.what_helps, "due"); assert.match(N.stato.errore?.message ?? "", /Archivio occupato/);
});
test("due campi tolti di fila se ne vanno tutti e due", async () => {
  attesa = 60; const [a, b] = [elimina(0), elimina(1)]; a.gesto("click"); b.gesto("click"); await p.quieto(350); assert.deepEqual(piano, { ...VUOTO, first_steps: "tre" });
});
