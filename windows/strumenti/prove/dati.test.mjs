// «Importa ed esporta» e i dati di prova (ui/viste/impostazioni-dati.js), come dentro l'app: con i comandi di Windows finti e un file vero sul disco.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pagina } from "./dom-finto.mjs";
const cartella = mkdtempSync(join(tmpdir(), "wellcraft-")), sciolto = join(cartella, "sciolto.pdf"); writeFileSync(sciolto, "inventato"); const vero = statSync(sciolto);
let impostazioni, esporta; const p = pagina({}), fatti = [];
const nucleo = { "archivio.stato": () => ({ file: 3 }), "archivio.esporta": () => esporta, "archivio.togli_prova": () => ({}), "archivio.cancella": () => ({ restano: [], scollegato: true }), "archivio.resti": () => ({ restano: [] }), "settings.get": ({ key }) => ({ value: impostazioni[key] ?? null }), "settings.storage": () => ({ total_bytes: 10, areas: [] }), "settings.mcp_log.add": () => ({}) };
// Come files::keep: il momento in millisecondi, preso dal file.
const windows = { avvisi: () => ({ spenti: false, programmati: 0, da_rifare: 0 }), controlla_file: () => ({ held: { why: "loose", count: 1, files: [{ path: "Documenti/sciolto.pdf", created: Math.trunc(vero.birthtimeMs), size: vero.size }] }, stuck: 0 }), scegli_cartella: () => join(cartella, "copia") };
window.__TAURI__ = { core: { invoke: async (nome, args) => { if (nome !== "chiama") { fatti.push([nome, args]); return windows[nome]?.(args) ?? null; } fatti.push([args.cmd, args.args]); return { ok: true, data: nucleo[args.cmd]?.(args.args) ?? null }; } }, event: { listen: async () => () => {} } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), D = await import("../../ui/viste/impostazioni-dati.js"), { dataAnno } = await import("../../ui/formati.js");
let vista = null; const disegna = () => render(vista?.() ?? null, p.radice); N.alDisegno(disegna); const mostra = async (v) => { vista = v; disegna(); await p.quieto(120); };
const ultimo = (c) => fatti.filter((x) => x[0] === c).at(-1)?.[1];
beforeEach(async () => { await mostra(null); impostazioni = {}; esporta = { file: 3, nome: "copia", mancano: [] }; fatti.length = 0; N.stato.errore = null; N.aggiorna(); });

test("un file sciolto vero si vede, con la sua data", async () => {
  await mostra(() => html`<${D.Trasferimento} />`); assert.match(p.radice.textContent, /Accanto all'archivio ci sono file/); assert.ok(p.radice.textContent.includes(dataAnno(new Date(vero.birthtimeMs))));
});
test("«Togli i dati di prova» non passa dalla cancellazione che toglie anche le copie", async () => {
  impostazioni["demo.loaded"] = "true"; await mostra(() => html`<${D.DatiDiProva} />`);
  p.radice.tutti.find((n) => n.nodeName === "button" && n.textContent.includes("Togli i dati di prova")).gesto("click"); await p.quieto(); p.trova("Cancella tutto").gesto("click"); await p.quieto(120);
  assert.ok(ultimo("archivio.togli_prova")); assert.equal(ultimo("archivio.cancella"), undefined);
});
test("il registro e l'esito dicono i file esportati davvero", async () => {
  esporta = { file: 1, nome: "copia", mancano: ["Referto A", "Referto B"] }; const r = await D.esportaTutto(); assert.equal(r.file, 1);
  assert.match(ultimo("settings.mcp_log.add").summary, /con 1 file/); assert.match(N.stato.errore.message, /senza 2/);
});
