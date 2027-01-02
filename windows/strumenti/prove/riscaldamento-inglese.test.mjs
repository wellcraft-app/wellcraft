// In inglese la sigla del riscaldamento è «W» ovunque: righe della seduta, legenda e storico (che scrive la parola intera). Mai «R».
import test from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

const p = pagina({}); globalThis.location.search = "?lingua=en"; await (await import("../../ui/lingua.js")).caricaLingua();
const { html, render } = await import("../../ui/terze/preact-htm.js"), { s } = await import("../../ui/lingua.js"), { eserciziDi } = await import("../../ui/viste/seduta-dati.js"), { Legenda } = await import("../../ui/viste/seduta-pannelli.js");

test("la sigla del riscaldamento è W", () => {
  const [e] = eserciziDi({ exercises: [{ exercise_id: 1, name: "Panca", sets: [{ id: 1, set_type: "warmup", load_kg: 20, reps: 10 }, { id: 2, set_type: "working", load_kg: 60, reps: 8 }] }] });
  assert.deepEqual(e.serie.map((x) => x.nome), ["W", "1"]);
  render(html`<${Legenda} />`, p.radice); const sigle = p.radice.tutti.filter((n) => n.nodeName === "i").map((n) => n.textContent.trim());
  assert.ok(sigle.includes("W")); assert.ok(!sigle.includes("R")); assert.equal(s("Riscaldamento"), "Warm-up");
});
