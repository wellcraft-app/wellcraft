// Un file si toglie dal disco solo se non serve a nessuno (ui/custode.js), e un documento lo legge una finestra per volta (ui/viste/documenti-coda.js).
import { test, beforeEach, mock } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

// Il segno del browser comune alle finestre, quanto basta: `ifAvailable` non aspetta, e il segno cade quando `fai` finisce.
const tenuti = new Set();
Object.defineProperty(globalThis.navigator ?? (globalThis.navigator = {}), "locks", { configurable: true, value: { request: async (nome, opz, fai) => { if (typeof opz === "function") return opz({}); if (tenuti.has(nome)) return fai(null); tenuti.add(nome); try { return await fai({}); } finally { tenuti.delete(nome); } } } });

let cestino = null, coda = [], legge = null, rotta = false, butta = {}; const nativi = [], SI = { "mcp.enabled": "1", "mcp.allow.training": "1" };
const risponde = {
  "labs.queue.list": ({ area }) => coda.filter((d) => d.area === area), "labs.queue.set": ({ id, ...v }) => { const d = coda.find((x) => x.id === id); if (!d) throw new Error("Non c'è"); Object.assign(d, v); return {}; },
  "labs.queue.drop": ({ id }) => { const d = coda.find((x) => x.id === id); coda = coda.filter((x) => x !== d); return { file_path: d.file_path }; }, "labs.queue.undo": ({ preview }) => { if (preview) return { docs: 0, values: 0, kept: 0 }; const files = coda.map((d) => d.file_path); coda = []; return { docs: 0, values: 0, kept: 0, files }; },
  "labs.queue.twin": () => null, "labs.queue.add": () => { if (rotta) throw new Error("Disco pieno"); return { id: 9 }; },
  "trash.delete": () => { if (cestino) throw Object.assign(new Error("Motivo inventato"), { code: cestino }); return { trash_id: 4 }; }, "trash.forget": () => butta, "trash.list": () => [{ id: 1, title: "Referto", what: "Documento", at: "2026-12-04T10:00:00", client: "IA", area: "health", cmd: "health.documents.delete" }], "trash.empty": () => butta,
  "settings.get": ({ key }) => ({ key, value: SI[key] ?? null }), "settings.all": () => SI, "privacy.get": () => ({ choices: [] }),
};
const p = pagina(risponde);
window.__TAURI__ = { core: { invoke: async (nome, a) => {
  if (nome === "chiama") { p.chiamate.push({ cmd: a.cmd, args: a.args }); try { return { ok: true, data: structuredClone((await risponde[a.cmd]?.(a.args)) ?? null) }; } catch (e) { return { ok: false, error: { code: e.code ?? "store", message: e.message } }; } }
  nativi.push([nome, a]);
  if (nome === "leggi_documento") return new Promise((_, no) => { legge = () => no("chiuso"); });   // la lettura resta a metà finché la prova non la chiude
  if (nome === "leggi_dati") return btoa("testo inventato"); if (nome === "aggiungi_documento") return { file: "copia.txt", tipo: "text" }; if (nome === "controlla_file") return null;
  return [];
} }, event: { listen: async () => () => {} } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), C = await import("../../ui/viste/documenti-coda.js"), { lettura, puoLeggere } = await import("../../ui/viste/documenti-ia.js");
const altra = await import("../../ui/viste/documenti-coda.js?altra-finestra"), { elimina, chiudi } = await import("../../ui/annulla.js"), { Cestino } = await import("../../ui/viste/impostazioni-privacy.js"), { custode } = await import("../../ui/custode.js"), { sincro } = await import("../../ui/sincro.js"), { ia } = await import("../../ui/viste/impostazioni-ia-modelli.js");
const memoria = new Map(); globalThis.localStorage = { getItem: (k) => memoria.get(k) ?? null, setItem: (k, v) => memoria.set(k, v), removeItem: (k) => memoria.delete(k) };
const collega = async () => { ia.usa("claude"); N.aggiorna(); for (let i = 0; i < 40 && !puoLeggere("training"); i++) await p.quieto(25); assert.ok(puoLeggere("training")); };
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const suiFile = () => nativi.filter(([n]) => ["togli_file", "controlla_file"].includes(n)), doc = (id, v = {}) => ({ id, area: "training", batch: "b", state: "new", title: "Scheda " + id, original: id + ".pdf", file_path: id + ".pdf", file_type: "pdf", ...v });
const CONTROLLO = [["controlla_file", { chiesti: [] }]];
beforeEach(async () => { vista = null; render(null, p.radice); coda = []; butta = {}; rotta = false; legge = null; await p.quieto(); nativi.length = 0; p.chiamate.length = 0; N.stato.errore = null; });

test("togliere dalla coda o annullare l'importazione: decide il controllo dei file", async () => {
  coda = [doc(1), doc(2)]; N.aggiorna(); await C.coda.adesso("training"); C.coda.elenco("training"); await p.quieto();
  await C.coda.togli(doc(1), "training"); assert.deepEqual(suiFile(), CONTROLLO);
  nativi.length = 0; C.coda.elenco("training"); await p.quieto(); await C.coda.annulla("training", await C.coda.conto("training")); assert.equal(coda.length, 0); assert.deepEqual(suiFile(), CONTROLLO);
});
test("«Togli»: se il numero è passato a un altro documento non si toglie niente; se è cambiato il numero si toglie quello giusto", async () => {
  const mio = doc(1, { digest: "a", created_at: "10:00" }), altro = doc(1, { digest: "b", created_at: "10:05", file_path: "altro.pdf" });
  coda = [altro]; assert.equal(await C.coda.togli(mio, "training"), "via"); assert.deepEqual(coda, [altro]); assert.equal(p.quante("labs.queue.drop"), 0); assert.deepEqual(suiFile(), []);
  coda = [altro, { ...mio, id: 7 }]; await C.coda.togli(mio, "training"); assert.deepEqual(coda, [altro]);
  coda = [{ ...mio, state: "done" }]; assert.equal(await C.coda.togli(mio, "training"), "via"); assert.equal(coda.length, 1, "entrato altrove fra i documenti: resta");
  const elenco = risponde["labs.queue.list"]; coda = [mio]; risponde["labs.queue.list"] = () => { throw new Error("Archivio occupato"); };
  try { assert.equal(await C.coda.togli(mio, "training"), null); assert.equal(coda.length, 1); assert.ok(N.stato.errore); } finally { risponde["labs.queue.list"] = elenco; }
});
test("un file appena copiato e mai salvato si toglie subito", async () => {
  rotta = true; await C.coda.prendi([{ nome: "nota.txt", percorso: "C:/nota.txt", byte: 15 }], "training");
  assert.deepEqual(suiFile(), [["togli_file", { files: ["Documenti/copia.txt"] }]]); assert.equal(C.coda.rifiutati.length, 1);
});
test("dalla cartella guardata un file non salvato torna la prossima volta, uno importato no", async () => {
  const nota = { nome: "nota.txt", percorso: "C:/Referti/nota.txt", byte: 15, segno: "nota.txt|1" }, visti = () => nativi.filter(([n]) => n === "file_visto").map(([, a]) => a);
  rotta = true; await C.coda.prendi([nota], "training"); assert.deepEqual(visti(), []);
  rotta = false; await C.coda.prendi([nota], "training"); assert.deepEqual(visti(), [{ area: "training", percorso: nota.percorso, segno: nota.segno }]);
  nativi.length = 0; await C.coda.prendi([{ ...nota, nome: "programma.exe" }], "training"); assert.equal(visti().length, 1, "un file che non va bene non si ripropone ogni volta");
  nativi.length = 0; await C.coda.prendi([{ ...nota, segno: undefined }], "training"); assert.deepEqual(visti(), [], "scelto a mano: niente da segnare");
});
test("si salvano gli stessi byte di cui si è presa l'impronta, non il file riletto", async () => {
  await C.coda.prendi([{ nome: "nota.txt", percorso: "C:/nota.txt", byte: 15 }], "training"); const [, a] = nativi.find(([n]) => n === "aggiungi_documento"); assert.equal(a.percorso, undefined); assert.equal(atob(a.base64), "testo inventato"); assert.equal(a.nome, "nota.txt");
});
test("un secondo gruppo di file trascinato durante un'importazione aspetta il suo turno", async () => {
  const f = (n) => ({ nome: n, percorso: "C:/" + n, byte: 15 }), uno = C.coda.prendi([f("uno.txt"), f("due.exe")], "training"), due = C.coda.prendi([f("tre.txt"), f("quattro.exe")], "nutrition"); await Promise.all([uno, due]);
  assert.deepEqual(p.chiamate.filter((c) => c.cmd === "labs.queue.add").map((c) => [c.args.original, c.args.area]), [["uno.txt", "training"], ["tre.txt", "nutrition"]]); assert.equal(C.coda.rifiutati.length, 2); assert.equal(C.coda.prende, false);
});
test("finito il tempo di «Annulla» i file dell'eliminato passano dal controllo; senza file niente", async () => {
  butta = { deleted: 1, documents: [], photos: [], area_docs: [] }; await elimina("nutrition.diary.delete", { id: 1 }, "Riso"); await chiudi(); assert.deepEqual(suiFile(), []);
  butta = { deleted: 1, documents: ["a.pdf"], photos: [], area_docs: [] }; await chiudi(); assert.deepEqual(suiFile(), CONTROLLO);
});
test("svuotando il cestino i file si dicono per nome, e decide il controllo", async () => {
  butta = { deleted: 3, documents: ["a.pdf"], area_docs: ["b.pdf"], photos: ["Foto/c.jpg", "d.jpg"] }; N.aggiorna(); vista = () => html`<${Cestino} />`; disegna(); await p.quieto(150);
  p.trova("Svuota").gesto("click"); await p.quieto(150); p.trova("Elimina").gesto("click"); await p.quieto(200);
  assert.deepEqual(suiFile(), [["controlla_file", { chiesti: ["Salute/Documenti/a.pdf", "Documenti/b.pdf", "Foto/c.jpg", "Foto/d.jpg"] }]]);
});
test("durante uno scambio il controllo aspetta, e parte appena finisce", async () => {
  const prima = Object.getOwnPropertyDescriptor(sincro, "inCorso"); let occupato = true; Object.defineProperty(sincro, "inCorso", { configurable: true, get: () => occupato }); mock.timers.enable({ apis: ["setInterval"] });
  try { assert.equal(await custode.controlla(), false); assert.deepEqual(suiFile(), []); occupato = false; mock.timers.tick(5000); await p.quieto(); assert.deepEqual(suiFile(), CONTROLLO); }
  finally { mock.timers.reset(); Object.defineProperty(sincro, "inCorso", prima); }
});
test("un'altra finestra non rimette da leggere ciò che si sta leggendo, e non lo legge due volte", async () => {
  coda = [doc(1), doc(2, { state: "reading" })]; await collega(); lettura.leggi("training", structuredClone(coda.slice(0, 1))).catch(() => {}); for (let i = 0; i < 40 && !legge; i++) await p.quieto(25);
  assert.ok(legge, "la lettura è partita"); assert.equal(coda[0].state, "reading"); assert.equal(altra.coda.legge, null, "l'altra finestra non lo sa da sé");
  await altra.coda.riprendi("training"); assert.equal(coda[0].state, "reading", "lo tiene la prima finestra"); assert.equal(coda[1].state, "new", "questo non lo leggeva nessuno");
  let letto = false; await altra.daSolo(1, () => { letto = true; }); assert.equal(letto, false);
  // Finita la lettura il segno cade: se lo stato fosse rimasto «in lettura», adesso si riprende.
  legge(); for (let i = 0; i < 40 && lettura.area; i++) await p.quieto(25); assert.equal(lettura.area, null); assert.notEqual(coda[0].state, "reading"); assert.equal(tenuti.size, 0);
  coda[0].state = "reading"; await altra.coda.riprendi("training"); assert.equal(coda[0].state, "new");
});
test("ciò che un'altra finestra ha appena finito di leggere non si legge di nuovo", async () => {
  coda = [doc(1)]; await collega(); const vera = risponde["labs.queue.list"]; let volte = 0; risponde["labs.queue.list"] = (a) => { const r = structuredClone(vera(a)); if (++volte === 1) coda[0].state = "ready"; return r; };
  try { await lettura.leggi("training", structuredClone(coda)); } finally { risponde["labs.queue.list"] = vera; }
  assert.equal(coda[0].state, "ready"); assert.equal(legge, null);
});
test("se la copia per «Annulla» non si scrive, la voce resta; si elimina senza copia solo dove il cestino non arriva", async () => {
  const tolte = () => p.chiamate.filter((c) => c.cmd === "nutrition.diary.delete").length, prova = async (code) => { cestino = code; N.stato.errore = null; const r = await elimina("nutrition.diary.delete", { id: 1 }, "Riso"); await p.quieto(); return r; };
  try {
    assert.equal(await prova("store"), false); assert.equal(tolte(), 0, "eliminarla sarebbe per sempre"); assert.equal(N.stato.errore.message, "Motivo inventato");
    assert.equal(await prova("not_allowed"), true); assert.equal(tolte(), 1); assert.equal(await prova("not_found"), true); assert.equal(tolte(), 2);
  } finally { cestino = null; await chiudi(); }
});
