// Scegliere un alimento e la sua quantità (ui/viste/nutrizione-scelta.js): cambiare unità non cambia i grammi.
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
const p = pagina({ "system.data_version": () => ({ version: 1 }), "nutrition.foods.list": () => [{ id: 1, name: "Riso", kcal: 350, default_g: 100 }], "nutrition.foods.get": () => ({ id: 1, name: "Riso", default_g: 100 }),
  "nutrition.foods.units": () => [{ unit: "g", label: "g", grams: 1 }, { unit: "porzione", label: "Porzione", grams: 300 }] });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { SceltaAlimenti } = await import("../../ui/viste/nutrizione-scelta.js");

test("i grammi restano quelli veri finché non si tocca il numero", async () => {
  let mandati; const disegna = () => render(html`<${SceltaAlimenti} aggiungi=${async (x) => { mandati = x; return false; }} />`, p.radice); N.alDisegno(disegna); disegna(); await p.quieto(120);
  p.radice.tutti.find((n) => n.nodeName === "button" && n.attr["aria-label"]?.startsWith("Riso,")).gesto("click"); await p.quieto(150);
  const quanto = () => p.trova("Quantità, Riso"), unita = async (v) => { const m = p.trova("Unità, Riso"); m.value = v; m.gesto("change"); await p.quieto(); }, manda = async () => { p.trova("Aggiungi 1 alimento").gesto("click"); await p.quieto(); return mandati[0].grammi; };
  assert.equal(quanto().value, "100"); await unita("porzione"); assert.match(quanto().value, /^0[.,]33$/); assert.equal(await manda(), 100);
  await unita("g"); assert.equal(quanto().value, "100"); await unita("porzione"); quanto().scrive("0,5"); await p.quieto(); assert.equal(await manda(), 150);
});
