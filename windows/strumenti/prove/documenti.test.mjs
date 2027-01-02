// «Importa documenti» (ui/viste/documenti-importa.js), con la pagina vera e un nucleo finto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

let coda = [], guasto = false, anteprima = () => ({ docs: 0, values: 0, kept: 0 }), annullati = [];
const p = pagina({
  "labs.queue.list": () => coda, "labs.queue.set": ({ id, ...v }) => { if (guasto) throw new Error("Disco pieno"); return { ...Object.assign(coda.find((d) => d.id === id), v) }; },
  "labs.queue.check": ({ id }) => { coda.find((d) => d.id === id).state = "done"; return {}; },
  "labs.queue.undo": ({ batch, preview }) => { if (preview) return anteprima(batch); annullati.push(batch); coda = coda.filter((d) => d.batch !== batch); return {}; },
});
Object.assign(globalThis, { innerWidth: 1200, innerHeight: 800 });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Importa } = await import("../../ui/viste/documenti-importa.js"), { saluta } = await import("../../ui/chiusura.js");
let aperta = false; const disegna = () => aperta && render(html`<${Importa} area="health" chiudi=${() => {}} />`, p.radice); N.alDisegno(disegna);
const chiudi = async () => { aperta = false; render(null, p.radice); await p.quieto(); };
const campo = (nome) => p.radice.tutti.find((n) => n.nodeName === "input" && n.parentNode.textContent === nome), modulo = () => p.radice.tutti.find((n) => n.nodeName === "form");
const riga = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && n.attr["aria-label"]?.startsWith(t));
beforeEach(async () => { await chiudi(); guasto = false; annullati = []; anteprima = () => ({ docs: 0, values: 0, kept: 0 }); coda = [1, 2].map((id) => ({ id, state: "new", title: "Referto " + id, kind: "Referto", date: "2026-11-0" + id, author: "", original: id + ".pdf", file_path: id + ".pdf", batch: "b" })); N.aggiorna(); N.stato.errore = null; aperta = true; disegna(); await p.quieto(); });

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
test("chiudendo la finestra appena scritto, la correzione è già salvata", async () => {
  campo("Nome").scrive("Alt F4"); await saluta(); assert.equal(coda[0].title, "Alt F4");
  await chiudi(); const n = p.quante("labs.queue.set"); await saluta(); assert.equal(p.quante("labs.queue.set"), n, "a schermata chiusa non resta registrata");
});
test("«Aggiungi così come sono» porta anche ciò che si è appena corretto", async () => {
  campo("Nome").scrive("Appena corretto"); await p.quieto(30); p.radice.tutti.find((n) => n.nodeName === "button" && /così come sono/.test(n.textContent)).gesto("click"); await p.quieto(150);
  assert.deepEqual(coda.map((d) => [d.title, d.state]), [["Appena corretto", "done"], ["Referto 2", "done"]]); assert.equal(N.stato.errore, null);
});
const bottone = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && t.test(n.textContent)), scritto = () => p.radice.textContent;
test("«Aggiungi così come sono» si ferma se ciò che si vede non si può usare", async () => {
  for (const [nome, v, perche] of [["Nome", "", /nome/], ["Data", "40/13/2026", /data/]]) {
    campo(nome).scrive(v); await p.quieto(30); N.stato.errore = null; bottone(/così come sono/).gesto("click"); await p.quieto(150);
    assert.deepEqual(coda.map((d) => d.state), ["new", "new"]); assert.match(N.stato.errore?.message ?? "", perche); campo(nome).scrive(nome === "Nome" ? "Referto 1" : "01/11/2026"); await p.quieto(30);
  }
});
test("«Aggiungi così come sono» non porta dentro un documento arrivato dopo il clic", async () => {
  bottone(/così come sono/).gesto("click"); coda.push({ ...coda[0], id: 3, title: "Arrivato dopo", file_path: "3.pdf", state: "new" }); await p.quieto(150); assert.deepEqual(coda.map((d) => d.state), ["done", "done", "new"]);
});
test("«Aggiungi così come sono» si ferma se un documento è cambiato in un'altra finestra; visto, al secondo clic entra", async () => {
  for (const mio of [false, true]) {
    coda.forEach((d) => { d.state = "new"; }); N.aggiorna(); await p.quieto(150); if (mio) { campo("Nome").scrive("Corretto qui"); await p.quieto(30); }
    N.stato.errore = null; Object.assign(coda[0], { date: mio ? "2026-10-06" : "2026-10-05" }); bottone(/così come sono/).gesto("click"); await p.quieto(200);
    assert.deepEqual(coda.map((d) => d.state), ["new", "new"]); assert.match(N.stato.errore?.message ?? "", /altra finestra/); assert.equal(campo("Data").value, mio ? "06/10/2026" : "05/10/2026");
    N.stato.errore = null; bottone(/così come sono/).gesto("click"); await p.quieto(200); assert.deepEqual(coda.map((d) => d.state), ["done", "done"]); assert.equal(N.stato.errore, null); if (mio) assert.equal(coda[0].title, "Corretto qui");
  }
});
test("se la correzione non si scrive cambiando documento, tornando c'è ancora, e si riprova", async () => {
  campo("Nome").scrive("Da non perdere"); await p.quieto(30); guasto = true; riga("Referto 2").gesto("click"); await p.quieto(150); assert.equal(N.stato.errore.message, "Disco pieno"); assert.equal(coda[0].title, "Referto 1");
  assert.equal(await saluta(), false, "la finestra lo sa"); riga("Referto 1").gesto("click"); await p.quieto(100); assert.equal(campo("Nome").value, "Da non perdere"); guasto = false; assert.notEqual(await saluta(), false); assert.equal(coda[0].title, "Da non perdere");
});
const annulla = async () => { const m = p.radice.tutti.find((n) => n.nodeName === "button" && /^Altro/.test(n.textContent)); m.gesto("click"); await p.quieto(150); bottone(/^Annulla importazione…$/).gesto("click"); await p.quieto(120); };
test("se un conto non si riesce a fare non si chiede di annullare con un numero sbagliato", async () => {
  coda[1].batch = "c"; N.aggiorna(); await p.quieto(100); anteprima = (b) => { if (b === "c") throw new Error("Archivio occupato"); return { docs: 0, values: 0, kept: 0 }; };
  await annulla(); assert.ok(!bottone(/^Annulla importazione$/)); assert.equal(N.stato.errore.message, "Archivio occupato"); assert.deepEqual(annullati, []);
});
test("se dopo la domanda è arrivato altro si chiede di nuovo, e non si tocca niente", async () => {
  await annulla(); assert.match(scritto(), /I file in attesa escono/); coda.push({ ...coda[0], id: 3, batch: "c", file_path: "3.pdf" }); anteprima = () => ({ docs: 1, values: 0, kept: 0 });
  bottone(/^Annulla importazione$/).gesto("click"); await p.quieto(150); assert.deepEqual(annullati, []); assert.match(scritto(), /documenti già aggiunti/); bottone(/^Annulla importazione$/).gesto("click"); await p.quieto(150); assert.deepEqual(annullati, ["b", "c"]);
});
test("correggere il nome non riscrive l'autore corretto in un'altra finestra, e i campi non toccati seguono", async () => {
  campo("Nome").scrive("Titolo mio"); coda[0].author = "Corretto là"; await p.quieto(400); assert.equal(coda[0].title, "Titolo mio"); assert.equal(coda[0].author, "Corretto là");
  N.aggiorna(); await p.quieto(100); assert.equal(campo("Struttura").value, "Corretto là"); assert.equal(campo("Nome").value, "Titolo mio"); coda[0].title = "Titolo di là"; campo("Data").scrive("02/11/2026"); await p.quieto(400); assert.equal(coda[0].date, "2026-11-02"); assert.equal(coda[0].title, "Titolo di là"); assert.equal(coda[0].author, "Corretto là");
});
test("una data lasciata a metà non cancella quella di prima, e chiudendo si chiede; una data tolta sì", async () => {
  const { chiusura } = await import("../../ui/chiusura.js"); campo("Data").scrive("12/"); await p.quieto(400); assert.equal(coda[0].date, "2026-11-01"); campo("Nome").scrive("Altro nome"); await p.quieto(400); assert.equal(coda[0].title, "Altro nome"); assert.equal(coda[0].date, "2026-11-01");
  riga("Referto 2").gesto("click"); await p.quieto(150); chiusura.mostrata = true; try { await chiusura.chiudi(); assert.match(chiusura.domanda?.perche.join(" ") ?? "", /correzione/); } finally { chiusura.resta(); chiusura.mostrata = false; }
  riga("Altro nome").gesto("click"); await p.quieto(150); assert.equal(campo("Data").value, "12/"); campo("Data").scrive(""); await p.quieto(400); assert.equal(coda[0].date, null); campo("Data").scrive("03/11/2026"); await p.quieto(400); assert.equal(coda[0].date, "2026-11-03");
});
test("se il documento non è più in coda non entra quello che ne ha preso il numero", async () => {
  const altro = () => ({ ...coda[0], title: "Un altro", file_path: "altro.pdf", created_at: "dopo" }), n = p.quante("labs.queue.check");
  for (const scrive of [true, false]) { if (scrive) campo("Nome").scrive("Nome corretto"); coda[0] = altro(); modulo().gesto("submit"); await p.quieto(150); assert.equal(p.quante("labs.queue.check"), n); assert.equal(coda[0].title, "Un altro"); assert.equal(coda[0].state, "new"); assert.match(N.stato.errore?.message ?? "", /non è più fra quelli da controllare/); N.stato.errore = null; coda[0] = { ...coda[0], title: "Referto 1", file_path: "1.pdf", created_at: undefined }; N.aggiorna(); await p.quieto(100); }
});
test("un campo già salvato segue di nuovo le altre finestre, e quello che si scrive non cambia sotto le dita", async () => {
  campo("Nome").scrive("Titolo mio"); await p.quieto(400); assert.equal(coda[0].title, "Titolo mio"); coda[0].title = "Titolo di là"; N.aggiorna(); await p.quieto(100); assert.equal(campo("Nome").value, "Titolo di là");
  campo("Data").scrive("2/11/26"); await p.quieto(400); assert.equal(coda[0].date, "2026-11-02"); assert.equal(campo("Data").value, "2/11/26"); campo("Data").scrive("2/11/2026"); await p.quieto(400); assert.equal(campo("Data").value, "2/11/2026");
  modulo().gesto("submit"); await p.quieto(150); assert.equal(coda[0].state, "done"); assert.equal(coda[0].title, "Titolo di là"); assert.equal(coda[0].date, "2026-11-02");
});
test("cambiato altrove un attimo prima di confermare: si vede, e si conferma solo dopo", async () => {
  coda[0].author = "Corretto là"; modulo().gesto("submit"); await p.quieto(150); assert.equal(coda[0].state, "new"); assert.match(N.stato.errore?.message ?? "", /cambiato in un’altra finestra/); assert.equal(campo("Struttura").value, "Corretto là");
  modulo().gesto("submit"); await p.quieto(150); assert.equal(coda[0].state, "done");
});
