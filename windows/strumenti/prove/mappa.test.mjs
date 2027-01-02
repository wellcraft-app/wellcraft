// La mappa di una corsa (ui/viste/attivita-cardio.js): si rifà quando cambiano i tratti, non a ogni disegno. MapLibre è finto.
import { test } from "node:test";
import assert from "node:assert/strict";
import * as moduli from "node:module";
import { pagina } from "./dom-finto.mjs";
moduli.registerHooks?.({ load: (url, c, poi) => (url.endsWith("/terze/maplibre-gl.js") ? { format: "module", shortCircuit: true, source: `
  const niente = () => {}; export const setWorkerUrl = niente, addProtocol = niente;
  export class Map { constructor(o) { this.o = o; globalThis.mappe.push(this); this.touchZoomRotate = this.keyboard = { disableRotation: niente }; } on() {} remove() { this.via = true; } }` } : poi(url, c)) });
globalThis.mappe = [];
let tratti = [[{ lat: 41.9, lon: 12.4 }, { lat: 41.91, lon: 12.41 }]];
const p = pagina({ "system.data_version": () => ({ version: 1 }), "cardio.get": () => ({ id: 1, sport: "run", has_route: true, started_at: "2026-12-04T08:00:00", duration_s: 1800, distance_m: 5000 }),
  "training.run.summary": () => ({ splits_s: [], segments: tratti }), "training.run.map.get": () => ({ enabled: true }) });
globalThis.getComputedStyle = () => ({ getPropertyValue: () => "#3050C0" }); Object.defineProperty(Object.getPrototypeOf(p.radice), "isConnected", { get: () => true });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Dettaglio } = await import("../../ui/viste/attivita-cardio.js");
test("corretta la corsa, la mappa mostra il percorso nuovo", { skip: !moduli.registerHooks && "serve Node 22.15" }, async () => {
  const disegna = () => render(html`<${Dettaglio} id=${1} />`, p.radice), bordi = () => mappe.at(-1).o.bounds[1]; N.alDisegno(disegna); disegna(); await p.quieto(200);
  assert.equal(mappe.length, 1); assert.deepEqual(bordi(), [12.41, 41.91]); disegna(); N.aggiorna(); await p.quieto(200); assert.equal(mappe.length, 1, "gli stessi tratti non la rifanno");
  tratti = [[...tratti[0], { lat: 41.95, lon: 12.45 }]]; N.aggiorna(); await p.quieto(200); assert.equal(mappe.length, 2); assert.ok(mappe[0].via); assert.deepEqual(bordi(), [12.45, 41.95]);
});
