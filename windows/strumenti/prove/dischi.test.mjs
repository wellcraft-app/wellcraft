// I dischi della palestra scritti in italiano (ui/viste/pesistica-comune.js): la virgola è anche il segno dei decimali.
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
Object.defineProperty(globalThis.navigator, "language", { configurable: true, value: "it-IT" });
const scritte = [], p = pagina({ "system.data_version": () => ({ version: 1 }), "settings.all": () => ({}), "settings.set": (a) => { scritte.push(a); return {}; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), { italiano } = await import("../../ui/lingua.js"), { CampoDischi, leggiDischi } = await import("../../ui/viste/pesistica-comune.js");

test("nel campo «2,5» da solo è un disco da 2,5 kg; un elenco resta un elenco", async () => {
  assert.ok(italiano); const salvati = {};
  for (const t of ["2,5", "20,10", "20,10,5", "25, 20, 2,5", "10; 2,5", "2.5"]) {
    render(null, p.radice); render(html`<${CampoDischi} />`, p.radice); await p.quieto(); scritte.length = 0;
    p.trova("Dischi (kg)").scrive(t); await p.quieto(20); p.trova("Dischi (kg)").gesto("blur"); await p.quieto(); salvati[t] = scritte.find((x) => x.key === "training.plates")?.value;
  }
  render(null, p.radice); assert.deepEqual(salvati, { "2,5": "2.5", "20,10": "20,10", "20,10,5": "20,10,5", "25, 20, 2,5": "25,20,2.5", "10; 2,5": "10,2.5", "2.5": "2.5" });
});
test("nel testo salvato la virgola separa sempre", () => { assert.deepEqual(leggiDischi("10,5"), [10, 5]); assert.deepEqual(leggiDischi("20,10,2.5"), [20, 10, 2.5]); });
