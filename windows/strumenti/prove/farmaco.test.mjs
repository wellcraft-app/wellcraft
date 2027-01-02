// Il modulo di un farmaco dice che cosa dirà l'avviso (MacRecords.swift, `said` e `quiet`), e il registro delle uscite dice a chi è andato un documento.
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
const p = pagina({}); let log = []; const impostazioni = { "reminders.quiet_from": "22:00", "reminders.quiet_to": "08:00" };
const farmaco = { id: 1, kind: "medicine", name: "Farmaco inventato", dose: "2", unit: "gocce", status: "current", remind: true, remind_name: false, remind_on: "both", remind_times: ["01:30", "09:00", "23:00"], remind_days: [] };
const nucleo = { "settings.get": ({ key }) => ({ value: impostazioni[key] ?? null }), "health.medicines.get": () => farmaco, "health.access_log.list": () => log, "settings.mcp_log.list": () => [] };
window.__TAURI__ = { core: { invoke: async (nome, a) => (nome === "chiama" ? { ok: true, data: nucleo[a.cmd]?.(a.args) ?? null } : nome === "avvisi" ? { spenti: false, programmati: 0, da_rifare: 0 } : null) }, event: { listen: async () => () => {} } };
localStorage.getItem = (k) => (k === "lingua" ? "it" : null); await (await import("../../ui/lingua.js")).caricaLingua();
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { ModuloFarmaco } = await import("../../ui/viste/salute-registri.js"), { Uscite } = await import("../../ui/viste/impostazioni-dati.js"), { avvisi } = await import("../../ui/avvisi.js");
let vista = null; const disegna = () => render(vista?.() ?? null, p.radice); N.alDisegno(disegna); const mostra = async (v) => { vista = null; disegna(); N.aggiorna(); vista = v; disegna(); await p.quieto(150); return p.radice.textContent; };
const modulo = () => mostra(() => html`<${ModuloFarmaco} id=${1} chiudi=${() => {}} />`);

test("senza il nome l'avviso dice solo l'ora; con il nome dice quello, mai la dose", async () => {
  assert.ok((await modulo()).includes("La notifica dirà solo l’ora: «Promemoria dell’1:30». Niente nome né dose."));
  farmaco.remind_times = ["09:00", "23:00"]; assert.ok((await modulo()).includes("«Promemoria delle 09:00»"));
  farmaco.remind_name = true; assert.ok((await modulo()).includes("La notifica dirà: «Farmaco inventato». La può leggere chi vede il tuo schermo."));
});
test("gli orari nel silenzio stanno in una frase sola", async () => {
  farmaco.remind_times = ["07:00", "09:00", "23:00"]; assert.ok((await modulo()).includes("07:00, 23:00 è nelle ore di silenzio: arriva alle 08:00."));
});
test("notifiche spente: si dice, ma non se suona solo sul telefono", async () => {
  const frase = /notifiche di WellCraft sono spente su questo PC/; assert.doesNotMatch(await modulo(), frase); avvisi.spenti = true; assert.match(await modulo(), frase);
  farmaco.remind_on = "phone"; assert.doesNotMatch(await modulo(), frase); avvisi.spenti = false;
});
test("il registro dice a chi, e senza destinatario non inventa", async () => {
  const e = (id, event, who) => ({ id, event, who, what: "Referto inventato", at: "2026-12-20T10:00", detail: "" });
  log = [e(1, "document_shared", "Rossi inventato"), e(2, "share_revoked", "Rossi inventato"), e(3, "document_shared", "Copy sent")]; const t = await mostra(() => html`<${Uscite} indietro=${() => {}} />`);
  assert.ok(t.includes("Hai inviato «Referto inventato» a Rossi inventato") && t.includes("Hai revocato «Referto inventato» a Rossi inventato")); assert.ok(!t.includes("Copy sent"));
});
