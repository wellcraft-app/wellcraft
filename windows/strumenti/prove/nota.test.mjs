// La nota veloce (ui/nota.js): un salvataggio alla volta, e ciò che si scrive intanto resta.
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina, lento } from "./dom-finto.mjs";
const note = []; const p = pagina({ "notes.list": () => ({ notes: [], open: 0 }), "notes.save": async (a) => { await lento(60); note.push(a.text); return { id: note.length }; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { TastiNota, CampoNota } = await import("../../ui/nota.js");
const disegna = () => render(html`<div><${TastiNota} luogo="today" /><${CampoNota} luogo="today" /></div>`, p.radice); N.alDisegno(disegna);
const campo = () => p.trova("Nota veloce"), invio = () => campo().gesto("keydown", { key: "Enter" });
test("due Invio vicini salvano una nota sola, e ciò che si scrive intanto resta", async () => {
  disegna(); await p.quieto(); p.radice.tutti.find((n) => n.nodeName === "button").gesto("click"); await p.quieto();
  campo().scrive("Panca 3x8"); await p.quieto(); invio(); invio(); await p.quieto(20); campo().scrive("Panca 3x8, poi corsa"); await p.quieto(200);
  assert.deepEqual(note, ["Panca 3x8"]); assert.equal(campo().value, "Panca 3x8, poi corsa");
  invio(); await p.quieto(200); assert.deepEqual(note, ["Panca 3x8", "Panca 3x8, poi corsa"]); assert.equal(campo().value, "");
});
