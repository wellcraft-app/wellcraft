// «Altro» come muscolo, tipo o reparto in inglese è «Other»; «More» è solo il menu. E una seduta senza nome nel file si legge «Workout 1».
import test from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

const esercizio = (v = {}) => ({ id: 1, name: "Invented press", muscle: "Altro", secondary: "Altro, Petto", equipment: "Altro", kind: "strength", ...v }), giorno = (name) => ({ name, exercises: [] });
const p = pagina({
  "training.exercises.mine": () => [esercizio()], "training.exercises.list": () => [esercizio()], "training.exercises.facets": () => ({ muscles: [{ name: "Altro", count: 3 }, { name: "Petto", count: 2 }], equipment: [] }),
  "training.muscles": () => [{ muscle: "Altro", sets: 4 }], "training.exercises.get": () => esercizio(), "training.exercises.replacements": () => ({ suggestions: [], from: {} }),
  "training.import.parse": () => ({ name: "Invented", rows_ok: 0, rows_error: 0, days: ["Seduta 1", "Seduta 2", "Seduta 9", "Seduta 1 mia", "Spinta A"].map(giorno) }),
  "pantry.shopping": () => ({ items: [{ name: "Invented soap", department: "Altro", quantity: 1, unit: "pz", checked: false }] }),
});
// La figura si disegna su una tela finta che accetta tutto.
const nulla = function () {}, tela = new Proxy(nulla, { get: (_, k) => (k === Symbol.toPrimitive ? () => 0 : tela), set: () => true, apply: () => tela, construct: () => tela });
Object.assign(globalThis, { devicePixelRatio: 1, Path2D: nulla }); Object.assign(p.radice.constructor.prototype, { getContext: () => tela });
globalThis.location.search = "?lingua=en"; await (await import("../../ui/lingua.js")).caricaLingua();
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { s, specie, elenco, nucleo } = await import("../../ui/lingua.js");
const { Libreria } = await import("../../ui/viste/pesistica-libreria.js"), { TuttiGliEsercizi } = await import("../../ui/viste/pesistica-esercizi.js"), { Spesa } = await import("../../ui/viste/nutrizione-credenza.js");
const { Importa } = await import("../../ui/viste/schede-strumenti.js"), { Sostituisci } = await import("../../ui/viste/seduta-pannelli.js");
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { render(null, p.radice); vista = v; disegna(); await p.quieto(150); return p.radice.textContent; };

test("il tipo è Other, il menu resta More", () => {
  assert.equal(specie("Altro"), "Other"); assert.equal(s("Altro"), "More"); assert.equal(specie("Petto"), "Chest"); assert.equal(elenco("Altro, Petto"), "Other, Chest");
  assert.match(nucleo("Nessun esercizio per «Altro» con l'attrezzatura scelta."), /Other/);
});
test("sostituzione: muscolo e filtro dicono Other", async () => {
  const t = await mostra(() => html`<${Sostituisci} w=${{ id: 1, exercises: [] }} e=${{ id: 1, nome: "Invented press", muscolo: "Altro", serie: [], lavoro: [], json: {} }} escludi=${[]} chiudi=${() => {}} />`);
  assert.match(t, /Other/); assert.doesNotMatch(t, /More/);
});
test("elenco, filtro degli esercizi e reparto della spesa dicono Other", async () => {
  for (const [nome, V, quante] of [["libreria", Libreria, 2], ["esercizi", TuttiGliEsercizi, 1], ["spesa", Spesa, 1]]) {
    const t = await mostra(() => html`<${V} />`); assert.ok((t.match(/Other(?! accessories)/g) ?? []).length >= quante, `${nome}: ${t.slice(0, 900)}`);
    if (nome === "spesa") assert.match(t, /Quantity|Add/);
  }
});
test("le sedute senza nome si leggono in inglese, i nomi scritti nel file restano com'erano", async () => {
  const t = await mostra(() => html`<${Importa} righe=${[["x"]]} titolo="Invented" fatto=${() => {}} />`);
  for (const x of ["Workout 1", "Workout 2", "Seduta 9", "Seduta 1 mia", "Push A"]) assert.ok(t.includes(x), `${x}: ${t}`);
  assert.doesNotMatch(t, /Workout 9|Seduta 2/);
});
