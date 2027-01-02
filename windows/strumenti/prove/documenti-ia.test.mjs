// La tua IA legge i documenti in arrivo (ui/viste/documenti-ia.js e documenti-coda.js): quale file esce, e dove finisce la risposta.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { iaFinta, conMemoria } from "./ia-finta.mjs";

let coda = [], rotta = false; const SI = { "mcp.enabled": "1", "mcp.allow.training": "1" }, finta = iaFinta(SI, []), { avviati } = finta, aperti = [];
const risponde = { ...finta.comandi, "labs.queue.list": () => coda, "labs.queue.check": ({ id }) => { coda.find((d) => d.id === id).state = "done"; return {}; },
  "labs.queue.set": ({ id, ...v }) => { if (rotta && v.text) throw new Error("Troppo lungo"); const d = coda.find((x) => x.id === id); if (!d) throw new Error("Non c'è"); Object.assign(d, v); return {}; } };
const p = pagina(risponde), memoria = conMemoria(); memoria.set("assistant.kind", "claude"); memoria.set("assistant.checked.claude", "sì");
window.__TAURI__ = { core: { invoke: async (nome, a) => {
  if (nome === "chiama") { p.chiamate.push({ cmd: a.cmd, args: a.args }); try { return { ok: true, data: structuredClone((await risponde[a.cmd]?.(a.args)) ?? null) }; } catch (e) { return { ok: false, error: { code: "store", message: e.message } }; } }
  if (nome === "leggi_documento") { aperti.push(a.file); return btoa("testo inventato"); } return [];
} }, event: { listen: async (n, f) => { if (n === "assistente") finta.avvisa = f; return () => {}; } } };
globalThis.FileReader = class { async readAsDataURL(b) { this.result = "data:;base64," + Buffer.from(await b.arrayBuffer()).toString("base64"); this.onload?.({ target: this }); } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { lettura, puoLeggere } = await import("../../ui/viste/documenti-ia.js"), { coda: C } = await import("../../ui/viste/documenti-coda.js"), { ia } = await import("../../ui/viste/impostazioni-ia-modelli.js"), { Importa } = await import("../../ui/viste/documenti-importa.js");
const doc = (id, v = {}) => ({ id, area: "training", batch: "b", state: "new", title: "Scheda " + id, original: id + ".pdf", file_path: id + ".pdf", file_type: "pdf", digest: "d" + id, created_at: "2027-01-01T10:0" + id, ...v });
const finche = async (si, perche) => { for (let i = 0; i < 80 && !si(); i++) await p.quieto(10); assert.ok(si(), perche); };
let aperta = false; const disegna = () => aperta && render(html`<${Importa} area="training" chiudi=${() => {}} />`, p.radice); N.alDisegno(disegna);
const mostra = async () => { N.aggiorna(); aperta = true; disegna(); await p.quieto(120); }, premi = (t) => p.radice.tutti.find((n) => n.nodeName === "button" && t.test(n.textContent)).gesto("click");
const campo = (nome) => p.radice.tutti.find((n) => n.nodeName === "input" && n.parentNode.textContent === nome);
beforeEach(async () => {
  for (const a of avviati) finta.risponde(a); await p.quieto(); aperta = false; render(null, p.radice); coda = []; rotta = false; avviati.length = aperti.length = 0; N.stato.errore = null;
  ia.usa("claude"); N.aggiorna(); for (let i = 0; i < 40 && !puoLeggere("training"); i++) await p.quieto(25); assert.ok(puoLeggere("training"));
});
const LETTO = "Titolo: Letto\nData: \nAutore: \n\nPanca 3x8";

test("un documento arrivato col numero di uno tolto non esce al suo posto", async () => {
  coda = [doc(1), doc(2)]; await mostra(); premi(/^Riordina con la tua IA$/); await finche(() => avviati.length === 1);
  coda = [coda[0], doc(2, { title: "Un altro", file_path: "altro.pdf", digest: "x", created_at: "dopo" })]; finta.risponde(avviati[0], LETTO); await finche(() => lettura.area === null);
  assert.deepEqual(aperti, ["1.pdf"]); assert.equal(avviati.length, 1); assert.equal(coda[1].state, "new");
});
test("la risposta su un documento tolto non finisce in quello che ne ha preso il numero", async () => {
  coda = [doc(1)]; await mostra(); premi(/^Riordina con la tua IA$/); await finche(() => avviati.length === 1);
  coda = [doc(1, { title: "Un altro", file_path: "altro.pdf", digest: "x", created_at: "dopo" })]; finta.risponde(avviati[0], LETTO); await finche(() => lettura.area === null);
  assert.equal(coda[0].title, "Un altro"); assert.equal(coda[0].text, undefined); assert.equal(coda[0].state, "new");
});
test("si leggono i documenti che si vedevano al clic, non quelli arrivati subito dopo", async () => {
  coda = [doc(1)]; await mostra(); const vera = risponde["labs.queue.list"]; premi(/^Riordina con la tua IA$/); coda.push(doc(2)); await finche(() => avviati.length === 1); finta.risponde(avviati[0], LETTO); await finche(() => lettura.area === null);
  assert.deepEqual(aperti, ["1.pdf"]); assert.equal(coda[1].state, "new"); risponde["labs.queue.list"] = vera;
});
const riletto = async () => { coda = [doc(1, { state: "ready", read_by: "Claude", text: "Testo di prima" })]; await mostra(); premi(/^Rileggi$/); await finche(() => avviati.length === 1); };
test("fermata una rilettura, il testo di prima resta da controllare", async () => {
  await riletto(); lettura.ferma(); await finche(() => lettura.area === null); assert.equal(coda[0].state, "ready"); assert.equal(coda[0].text, "Testo di prima");
});
test("una rilettura non riuscita lo dice, e il testo di prima resta da controllare", async () => {
  await riletto(); finta.guasto(avviati[0], "busy"); await finche(() => lettura.area === null); assert.equal(coda[0].state, "ready"); assert.ok(N.stato.errore);
});
test("un testo letto e mai controllato non resta fra quelli da aggiungere così come sono", async () => {
  coda = [doc(1, { read_by: "Claude", text: "Mai visto" }), doc(2, { state: "reading" }), doc(3)]; await C.riprendi("training"); assert.deepEqual(coda.map((d) => d.state), ["ready", "new", "new"]);
});
test("spenta l'IA mentre legge, la lettura si ferma e nient'altro esce", async () => {
  coda = [doc(1), doc(2)]; await mostra(); premi(/^Riordina con la tua IA$/); await finche(() => avviati.length === 1); ia.usa(null); await p.quieto(30);
  assert.ok(avviati[0].chiuso, "subito"); await finche(() => lettura.area === null); assert.equal(avviati.length, 1); assert.equal(coda[0].state, "new");
});
test("dopo una rilettura si vede il testo nuovo, non la correzione di prima", async () => {
  coda = [doc(1, { state: "ready", read_by: "Claude", text: "Testo di prima" })]; await mostra(); campo("Nome").scrive("Corretto"); await p.quieto(400); premi(/^Rileggi$/); await finche(() => avviati.length === 1);
  finta.risponde(avviati[0], LETTO); await finche(() => lettura.area === null); await p.quieto(150); assert.equal(campo("Nome").value, "Letto");
});
test("con una correzione che non si può usare la lettura non parte, e ciò che è scritto resta", async () => {
  coda = [doc(1, { state: "ready", read_by: "Claude", text: "Testo di prima" })]; await mostra(); campo("Data").scrive("40/13/2026"); await p.quieto(400); premi(/^Rileggi$/); await p.quieto(200);
  assert.equal(avviati.length, 0); assert.match(N.stato.errore?.message ?? "", /data/); assert.equal(campo("Data").value, "40/13/2026");
  coda = [doc(1, { digest: "altra" }), doc(2)]; N.aggiorna(); await p.quieto(150); campo("Nome").scrive(""); await p.quieto(400); N.stato.errore = null; premi(/^Riordina con la tua IA$/); await p.quieto(200); assert.equal(avviati.length, 0); assert.match(N.stato.errore?.message ?? "", /nome/);
  campo("Nome").scrive("Scheda 1"); await p.quieto(400); premi(/^Riordina con la tua IA$/); await finche(() => avviati.length === 1);
  lettura.ferma(); await finche(() => lettura.area === null);
});
