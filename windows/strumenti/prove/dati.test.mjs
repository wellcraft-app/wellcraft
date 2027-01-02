// «Importa ed esporta» e i dati di prova (ui/viste/impostazioni-dati.js), come dentro l'app: con i comandi di Windows finti e un file vero sul disco.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pagina } from "./dom-finto.mjs";
const cartella = mkdtempSync(join(tmpdir(), "wellcraft-")), sciolto = join(cartella, "sciolto.pdf"); writeFileSync(sciolto, "inventato"); const vero = statSync(sciolto);
let impostazioni, esporta, registro, scambio; const p = pagina({}), fatti = [];
const nucleo = { "archivio.stato": () => ({ file: 3 }), "archivio.esporta": () => esporta, "archivio.togli_prova": () => ({}), "archivio.cancella": () => ({ restano: [], scollegato: true }), "archivio.resti": () => ({ restano: [] }), "settings.get": ({ key }) => ({ value: impostazioni[key] ?? null }), "settings.storage": () => ({ total_bytes: 10, areas: [] }), "settings.mcp_log.add": () => registro(), "archivio.leggi": () => ({ tipo: "archivio", nome: "wellcraft.json", righe: 3 }), "archivio.importa": () => ({ mancano: ["Referto A"] }), "sincro.stato": () => scambio, "sincro.ora": () => scambio };
// Come files::keep: il momento in millisecondi, preso dal file.
const windows = { avvisi: () => ({ spenti: false, programmati: 0, da_rifare: 0 }), controlla_file: () => ({ held: { why: "loose", count: 1, files: [{ path: "Documenti/sciolto.pdf", created: Math.trunc(vero.birthtimeMs), size: vero.size }] }, stuck: 0 }), scegli_cartella: () => join(cartella, "copia"), leggi_documento: () => "aW52", salva_file: () => ({ percorso: join(cartella, "fuori.pdf") }), scegli_file: () => [{ percorso: join(cartella, "wellcraft.json") }] };
window.__TAURI__ = { core: { invoke: async (nome, args) => { if (nome !== "chiama") { fatti.push([nome, args]); return windows[nome]?.(args) ?? null; } fatti.push([args.cmd, args.args]); try { return { ok: true, data: nucleo[args.cmd]?.(args.args) ?? null }; } catch (e) { return { ok: false, error: { code: "store", message: e.message } }; } } }, event: { listen: async () => () => {} } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), D = await import("../../ui/viste/impostazioni-dati.js"), { dataAnno } = await import("../../ui/formati.js");
let vista = null; const disegna = () => render(vista?.() ?? null, p.radice); N.alDisegno(disegna); const mostra = async (v) => { vista = v; disegna(); await p.quieto(120); };
const ultimo = (c) => fatti.filter((x) => x[0] === c).at(-1)?.[1];
beforeEach(async () => { await mostra(null); impostazioni = {}; registro = () => ({}); scambio = { link: { state: "unlinked" } }; esporta = { file: 3, nome: "copia", mancano: [] }; fatti.length = 0; N.stato.errore = null; N.aggiorna(); });

test("un file sciolto vero si vede, con la sua data", async () => {
  await mostra(() => html`<${D.Trasferimento} />`); assert.match(p.radice.textContent, /Accanto all'archivio ci sono file/); assert.ok(p.radice.textContent.includes(dataAnno(new Date(vero.birthtimeMs))));
});
test("«Togli i dati di prova» non passa dalla cancellazione che toglie anche le copie", async () => {
  impostazioni["demo.loaded"] = "true"; await mostra(() => html`<${D.DatiDiProva} />`);
  p.radice.tutti.find((n) => n.nodeName === "button" && n.textContent.includes("Togli i dati di prova")).gesto("click"); await p.quieto(); p.trova("Cancella tutto").gesto("click"); await p.quieto(120);
  assert.ok(ultimo("archivio.togli_prova")); assert.equal(ultimo("archivio.cancella"), undefined);
});
test("i dati di prova spariscono da un'altra finestra: la conferma si chiude e non torna da sola", async () => {
  impostazioni["demo.loaded"] = "true"; N.aggiorna(); await mostra(() => html`<${D.DatiDiProva} />`); await premi("Togli i dati di prova"); assert.ok(p.trova("Cancella tutto"));
  delete impostazioni["demo.loaded"]; N.aggiorna(); await p.quieto(300); assert.ok(!p.trova("Cancella tutto"));
  impostazioni["demo.loaded"] = "true"; N.aggiorna(); await p.quieto(300); assert.ok(!p.trova("Cancella tutto")); assert.equal(ultimo("archivio.togli_prova"), undefined);
});
test("il registro e l'esito dicono i file esportati davvero", async () => {
  esporta = { file: 1, nome: "copia", mancano: ["Referto A", "Referto B"] }; const r = await D.esportaTutto(); assert.equal(r.file, 1);
  assert.match(ultimo("settings.mcp_log.add").summary, /con 1 file/); assert.match(N.stato.errore.message, /senza 2/);
});
const premi = async (n) => { (p.trova(n) ?? p.radice.tutti.find((x) => x.nodeName === "button" && (x.textContent.includes(n) || x.attr["aria-label"]?.startsWith(n)))).gesto("click"); await p.quieto(120); };
test("un file sciolto esportato entra nel registro; se il registro non si scrive, lo si dice", async () => {
  await mostra(() => html`<${D.Trasferimento} />`); await premi("Esporta…"); assert.match(ultimo("settings.mcp_log.add").summary, /Esportato un file/); assert.equal(N.stato.errore, null);
  registro = () => { throw new Error("Archivio occupato"); }; await premi("Esporta…"); assert.match(N.stato.errore.message, /non è stato scritto nel Registro/);
  N.stato.errore = null; esporta.mancano = ["Referto A"]; assert.ok(await D.esportaTutto()); assert.match(N.stato.errore.message, /senza 1 .*Registro delle uscite/);
});
test("gli allegati che mancano si dicono anche senza una cartella accanto", async () => {
  await mostra(() => html`<${D.Trasferimento} />`); await premi("Importa da un file…"); await premi("Sostituisci i miei dati"); assert.match(p.radice.textContent, /Non ho trovato 1 tra foto e documenti: Referto A/);
});
test("uno scambio che non parte non lascia il pulsante spento, e l'errore si vede", async () => {
  const S = await import("../../ui/sincro.js"), { SchedaSincro } = await import("../../ui/viste/impostazioni-sincro.js"); scambio = { link: { state: "paused" }, busy: false }; await S.rileggi();
  const guasto = () => { throw new Error("Manca la chiave di questo dispositivo: collegalo di nuovo."); }; nucleo["sincro.riprendi"] = guasto; nucleo["sincro.indirizzi"] = () => []; await mostra(() => html`<${SchedaSincro} />`); await premi("Ricollega e ricevi i dati");
  assert.equal(S.sincro.inCorso, false); assert.match(p.radice.textContent, /Manca la chiave di questo dispositivo/);
  scambio = { link: { state: "linked" }, busy: false }; await S.rileggi(); const buono = nucleo["sincro.ora"]; nucleo["sincro.ora"] = guasto; S.sincronizza(); assert.equal(S.sincro.inCorso, true); await p.quieto(120);
  assert.equal(S.sincro.inCorso, false); assert.match(N.stato.errore.message, /Manca la chiave/); nucleo["sincro.ora"] = buono;
});
test("cancellato da un altro dispositivo: via anche gli avvisi di Windows, e si rilegge", async () => {
  const { rileggi } = await import("../../ui/sincro.js"); scambio = { link: { state: "linked" }, erased: 0, arrived: 0 }; await rileggi(); await p.quieto(120); fatti.length = 0; const prima = N.revisione;
  scambio = { ...scambio, erased: 1 }; await rileggi(); await p.quieto(120); const via = fatti.findIndex(([c]) => c === "dimentica_avvisi"); assert.ok(via >= 0); assert.ok(N.revisione > prima);
  assert.ok(fatti.findIndex(([c]) => c === "archivio.finita") > via, "il ponte toglie il segno solo dopo che la pagina ha fatto la sua parte");
});
test("lo scambio non riesce, ma qualcosa era arrivato: si rilegge, e l'errore resta", async () => {
  const S = await import("../../ui/sincro.js"); scambio = { link: { state: "linked" }, erased: 0, arrived: 0 }; await S.rileggi(); await p.quieto(120); let prima = N.revisione, avvisati = 0; N.alCambio(() => avvisati++);
  scambio = { ...scambio, failed: true, message: { testo: "Casella non raggiungibile", valori: [] } }; await S.rileggi(); await p.quieto(120); assert.equal(N.revisione, prima, "niente di nuovo: non si rilegge");
  scambio = { ...scambio, arrived: 1 }; await S.rileggi(); await p.quieto(120); assert.ok(N.revisione > prima); assert.ok(avvisati > 0, "gli avvisi si rifanno da qui"); assert.match(S.sincro.nota, /Casella non raggiungibile/);
});
test("ciò che resta fermo dice il motivo vero, in Sincronizzazione e in Oggi", async () => {
  const S = await import("../../ui/sincro.js"), nota = async (held, inOggi) => { scambio = { link: { state: "linked", held } }; await S.rileggi(); await mostra(() => html`<${S.NotaTrattenuti} inOggi=${inOggi} />`); return p.radice.textContent; };
  const v = (purpose, m) => ({ purpose, revoked: false, renew: false, elsewhere: false, ...(m && { [m]: true }) }), altrove = v("server", "elsewhere"), cambiato = /testo del permesso è cambiato/, acceso = /acceso su un altro dispositivo/, manca = /Manca il tuo permesso/;
  assert.match(await nota([altrove, v("daily", "elsewhere")]), acceso); assert.match(await nota([altrove], true), acceso);
  for (const m of [null, "renew", "revoked"]) { const t = await nota([altrove, v("daily", m)]); assert.match(t, manca); assert.doesNotMatch(t, acceso); assert.doesNotMatch(t, cambiato); }
  assert.match(await nota([v("server", "renew")]), cambiato); assert.match(await nota([v("server", "revoked")]), /Hai tolto il permesso/);
  assert.equal(await nota([{ ...altrove, revoked: true }], true), "", "tolto qui: in Oggi non si insiste"); assert.match(await nota([{ ...altrove, revoked: true }]), acceso);
});
