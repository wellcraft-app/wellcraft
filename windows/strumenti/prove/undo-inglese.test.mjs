// «Annulla» in inglese: «Undo» dove rimette com'era, «Cancel» dove chiude senza salvare e per le visite. In italiano resta «Annulla».
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto } from "./dom-finto.mjs";

const scheda = { id: 1, name: "Invented plan", days: [{ name: "Day A", exercises: [] }] }, parti = {};
const p = pagina({ ...statoFinto(),
  "settings.mcp_log.list": () => [], "health.ai.list": () => [{ id: 7, at: "2027-01-02T08:00:00", client: "Invented AI", new: true, what: "Misura", title: "Invented value", undoable: true }],
  "settings.get": ({ key }) => ({ value: parti[key] ?? null }), "settings.set": ({ key, value }) => { parti[key] = value; return {}; }, "settings.all": () => parti,
  "training.programs.list": () => [{ id: 1, name: scheda.name, days: 1, active: true }], "training.programs.get": () => scheda, "trash.forget": () => ({}) });
globalThis.location.search = "?lingua=en"; const L = await import("../../ui/lingua.js"); await L.caricaLingua();
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js");
const { offri, chiudi, BarraAnnulla } = await import("../../ui/annulla.js"), { Proposta } = await import("../../ui/viste/seduta-proposte.js"), { SceltaParti } = await import("../../ui/viste/attivita-scelte.js");
const { Registro } = await import("../../ui/viste/impostazioni-registro.js"), { Programmi } = await import("../../ui/viste/schede.js"), { Filo } = await import("../../ui/assistente-filo.js"), { Chiede } = await import("../../ui/viste/impostazioni-parti.js");
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { render(null, p.radice); vista = v; disegna(); await p.quieto(150); }, tasti = () => p.radice.tutti.filter((n) => n.nodeName === "button").flatMap((n) => [n.textContent.trim(), n.attr["aria-label"]]).filter(Boolean);
const rimette = (dove) => { const t = tasti(); assert.ok(t.includes("Undo"), `${dove}: ${t}`); assert.ok(!t.some((x) => /Cancel|Annulla|undo\./.test(x)), `${dove}: ${t}`); };
after(() => { vista = null; render(null, p.radice); });

test("dopo un'eliminazione la barra dice Undo", async () => { await mostra(() => html`<${BarraAnnulla} />`); offri("Rice", () => {}); await p.quieto(50); rimette("barra"); await chiudi(); });
test("le serie adattate si rimettono con Undo", async () => { await mostra(() => html`<${Proposta} chiave="1/0" proposte=${{ di: () => ({ applicata: true }), annulla() {}, chiudi() {} }} />`); rimette("proposta"); });
test("una parte di Allenamento appena spenta si riaccende con Undo", async () => {
  await mostra(() => html`<${SceltaParti} />`); p.radice.tutti.find((n) => n.nodeName === "input" && (n.attr.role ?? n.role) === "switch").gesto("change"); await p.quieto(200); rimette("parti");
});
test("il registro della tua IA dice Undo, come il testo sopra", async () => { await mostra(() => html`<${Registro} />`); assert.match(p.radice.textContent, /Undo/); rimette("registro"); });
test("la freccia indietro della scheda si legge Undo", async () => { await mostra(() => html`<${Programmi} />`); rimette("scheda"); });
test("la ricevuta nella chat: il comando è Undo, e dopo dice Undone", async () => {
  const card = { rows: [{ id: 1, area: "health", kind: "add", title: "Invented value", sub: "" }], state: "done", flip: [{}], undoable: true };
  const c = { chat: { messages: [{ id: 1, author: "ai", card }], area: "health" }, righe: [], fila: [], bozza: "", annulla() {}, ripristina() {} };
  await mostra(() => html`<${Filo} c=${c} />`); rimette("ricevuta");
  card.state = "undone"; await mostra(() => html`<${Filo} c=${c} />`); assert.match(p.radice.textContent, /Undone/); assert.doesNotMatch(p.radice.textContent, /Cancell?ed|undo\./);
});
test("chiudere senza salvare resta Cancel, e una visita si cancella", async () => {
  await mostra(() => html`<${Chiede} titolo="x" fatto="Elimina" fai=${() => {}} chiudi=${() => {}} />`); const t = tasti(); assert.ok(t.includes("Cancel") && !t.includes("Undo"), t.join());
  assert.equal(L.s("Annulla la visita"), "Cancel the appointment"); assert.match(L.s("Annullata"), /^Cancell?ed$/);
});
test("in italiano le due voci dicono Annulla e Annullato", async () => {
  const { default: w } = await import("../../ui/lingue/windows.js"); assert.deepEqual([w.it["undo.action"], w.it["undo.done"], w.en["undo.action"], w.en["undo.done"]], ["Annulla", "Annullato", "Undo", "Undone"]);
});
