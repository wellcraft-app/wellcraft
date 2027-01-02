// Il registro dell'IA non nasconde modifiche diverse (ui/viste/impostazioni-registro.js), e una scadenza dice se i suoi avvisi sono spenti (salute-moduli.js).
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { oggi, sposta } from "./giorni.mjs";

const valori = {}, p = pagina({ "settings.get": ({ key }) => ({ value: valori[key] ?? null }) });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { righeIA } = await import("../../ui/viste/impostazioni-registro.js"), { NotaQuando } = await import("../../ui/viste/salute-moduli.js");
const ch = (id, s, command, client = "Claude") => ({ id, at: `2027-01-02T10:00:0${s}`, client, command, summary: "Modifica: " + command }), voce = (id, s, client = "Claude") => ({ id, at: `2027-01-02T10:00:0${s}`, client, what: "Misura", title: "Peso", new: true, undoable: true });
const resta = (c, v) => righeIA(c, v).map((l) => l.id).filter((x) => !String(x).startsWith("v")).sort();

test("una voce annotata nasconde la sua chiamata, non quelle vicine", () => {
  const c = [ch(1, 0, "health.metrics.save"), ch(2, 1, "mind.journal.save")]; assert.deepEqual(resta(c, [voce(1, 0)]), [2]); assert.deepEqual(resta(c, [voce(1, 0), voce(2, 1)]), []);
  assert.deepEqual(resta([ch(1, 2, "health.metrics.save")], [voce(1, 0)]), []); assert.deepEqual(resta([ch(1, 0, "health.metrics.save", "ChatGPT")], [voce(1, 0)]), [1]);
});
test("più voci di una chiamata sola non nascondono quella dopo", () => { assert.deepEqual(resta([ch(1, 0, "health.metrics.save_many"), ch(2, 1, "mind.journal.save")], [voce(1, 0), voce(2, 0)]), [2]); });
test("due modifiche nello stesso secondo, due voci: nessun doppione", () => { assert.deepEqual(resta([ch(1, 0, "health.metrics.save"), ch(2, 0, "mind.journal.save")], [voce(1, 0), voce(2, 0)]), []); });
test("con gli avvisi delle scadenze spenti la scadenza lo dice, la visita no", async () => {
  const d = sposta(oggi(), 20) + "T00:00", vede = async (scadenza) => { render(null, p.radice); const disegna = () => render(html`<${NotaQuando} inizio=${d} avvisa=${900} scadenza=${scadenza} />`, p.radice); N.alDisegno(disegna); disegna(); await p.quieto(80); return p.radice.textContent; };
  assert.doesNotMatch(await vede(true), /scadenze sono spenti/); valori["reminders.deadlines"] = "false"; N.aggiorna(); assert.match(await vede(true), /Gli avvisi delle scadenze sono spenti in Impostazioni/); assert.doesNotMatch(await vede(false), /scadenze sono spenti/);
});
