// «Importa documenti» (ui/viste/documenti-importa.js), con la pagina vera e un nucleo finto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

let coda = [], guasto = false;
const p = pagina({
  "labs.queue.list": () => coda, "labs.queue.set": ({ id, ...v }) => { if (guasto) throw new Error("Disco pieno"); Object.assign(coda.find((d) => d.id === id), v); return {}; },
  "labs.queue.check": ({ id }) => { coda.find((d) => d.id === id).state = "done"; return {}; },
});
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Importa } = await import("../../ui/viste/documenti-importa.js");
let aperta = false; const disegna = () => aperta && render(html`<${Importa} area="health" chiudi=${() => {}} />`, p.radice); N.alDisegno(disegna);
const chiudi = async () => { aperta = false; render(null, p.radice); await p.quieto(); };
const campo = (nome) => p.radice.tutti.find((n) => n.nodeName === "input" && n.parentNode.textContent === nome), modulo = () => p.radice.tutti.find((n) => n.nodeName === "form");
const riga = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && n.attr["aria-label"]?.startsWith(t));
beforeEach(async () => { await chiudi(); guasto = false; coda = [1, 2].map((id) => ({ id, state: "new", title: "Referto " + id, kind: "Referto", date: "2026-11-0" + id, author: "", original: id + ".pdf", file_path: id + ".pdf", batch: "b" })); N.aggiorna(); N.stato.errore = null; aperta = true; disegna(); await p.quieto(); });

test("se le correzioni non si salvano il documento non entra", async () => {
  campo("Nome").scrive("Nome corretto"); await p.quieto(30); guasto = true;
  modulo().gesto("submit"); await p.quieto();
  assert.equal(p.quante("labs.queue.check"), 0); assert.equal(coda[0].state, "new"); assert.equal(N.stato.errore.message, "Disco pieno"); assert.equal(campo("Nome").value, "Nome corretto");
  guasto = false; modulo().gesto("submit"); await p.quieto(); assert.equal(coda[0].title, "Nome corretto"); assert.equal(coda[0].state, "done");
});
test("passando subito a un altro documento la correzione resta", async () => {
  campo("Nome").scrive("Corretto in fretta"); await p.quieto(30); riga("Referto 2").gesto("click"); await p.quieto(120);
  assert.equal(coda[0].title, "Corretto in fretta"); assert.equal(coda[1].title, "Referto 2");
});
test("chiudendo subito la schermata la correzione resta", async () => {
  campo("Nome").scrive("Chiusa in fretta"); await p.quieto(30); await chiudi(); assert.equal(coda[0].title, "Chiusa in fretta");
});
test("«Aggiungi così come sono» porta anche ciò che si è appena corretto", async () => {
  campo("Nome").scrive("Appena corretto"); await p.quieto(30); p.radice.tutti.find((n) => n.nodeName === "button" && /così come sono/.test(n.textContent)).gesto("click"); await p.quieto(150);
  assert.deepEqual(coda.map((d) => [d.title, d.state]), [["Appena corretto", "done"], ["Referto 2", "done"]]); assert.equal(N.stato.errore, null);
});
