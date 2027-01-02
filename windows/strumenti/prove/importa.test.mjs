// Importare una scheda con righe che non si leggono (ui/viste/schede-strumenti.js), e annullare proprio l'importazione confermata (impostazioni-dati.js).
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

const riga = (nome, v = {}) => ({ line: 2, exercise_name: nome, exercise_id: 1, sets: 3, reps_min: 8, reps_max: 10, rir: 2, load_kg: 40, rest_s: 120, errors: [], ok: true, ...v });
let ultima = null, rifiuta = false;
const letta = { name: "Inventata", goal: "Massa", rows_ok: 1, rows_error: 2, days: [
  { name: "A", kind: "training", gym: "Casa inventata", weekdays: [1, 4], exercises: [riga("Panca"), riga("Squat", { errors: ["Serie non valide"], ok: false, blocked: true })] },
  { name: "Riposo", kind: "rest", exercises: [] },
  { name: "A", kind: "training", weekdays: [2], exercises: [riga("Ignoto", { exercise_id: null, errors: ["Esercizio non in catalogo"], ok: false })] } ] };
const p = pagina({
  "training.import.parse": () => letta, "training.import.commit": () => ({ id: 5 }), "settings.import.last": () => ultima, "settings.storage": () => ({ total_bytes: 10, areas: [] }),
  "settings.import.undo": () => { if (rifiuta) throw Object.assign(new Error("Nel frattempo c'è stata un'altra importazione. Non ho toccato nulla."), { code: "changed" }); return { removed_sets: 1, kept_sets: 0 }; },
});
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Importa } = await import("../../ui/viste/schede-strumenti.js"), { Trasferimento } = await import("../../ui/viste/impostazioni-dati.js");
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); }, premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(150); }, spento = (n) => { const b = p.trova(n); return !!(b.disabled || b.attr.disabled !== undefined); };
const mandato = (cmd) => p.chiamate.filter((c) => c.cmd === cmd).at(-1)?.args;
beforeEach(async () => { vista = null; render(null, p.radice); await p.quieto(); p.chiamate.length = 0; N.stato.errore = null; rifiuta = false; ultima = null; N.aggiorna(); });

test("una riga bloccata ferma «Importa» finché non si salta", async () => {
  let fatto = null; await mostra(() => html`<${Importa} righe=${[["x"]]} titolo="Inventata" fatto=${(id) => { fatto = id; }} />`);
  assert.match(p.radice.textContent, /Serie non valide/); assert.ok(spento("Importa")); assert.equal(p.trova("Salta la riga: Panca"), undefined, "una riga buona non si salta");
  await premi("Salta la riga: Squat"); assert.match(p.radice.textContent, /Riga saltata/); assert.ok(!spento("Importa"));
  await premi("Ripristina la riga: Squat"); assert.ok(spento("Importa")); await premi("Salta la riga: Squat"); await premi("Importa"); assert.equal(fatto, 5);
  const d = mandato("training.import.commit").days; assert.deepEqual(d.map((x) => x.exercises.map((r) => !!r.skip)), [[false, true], [], [false]]);
  assert.deepEqual(d.map((x) => [x.kind, x.gym ?? null, x.weekdays ?? null]), [["training", "Casa inventata", [1, 4]], ["rest", null, null], ["training", null, [2]]], "palestra, giorni e riposo tornano al nucleo");
});
test("un esercizio fuori catalogo non blocca: si crea o si salta", async () => {
  await mostra(() => html`<${Importa} righe=${[["x"]]} titolo="Inventata" fatto=${() => {}} />`); await premi("Salta la riga: Squat"); assert.ok(!spento("Importa"));
  await premi("Salta la riga: Ignoto"); await premi("Importa"); assert.equal(mandato("training.import.commit").days[2].exercises[0].skip, true);
});
test("«Annulla» vale per l'importazione che si vedeva aprendo la conferma", async () => {
  ultima = { id: "aaa", sets: 1 }; await mostra(() => html`<${Trasferimento} />`); await premi("Annulla l'ultima importazione");
  ultima = { id: "bbb", sets: 9 }; N.aggiorna(); await p.quieto(200); rifiuta = true; await premi("Annulla l'importazione");
  assert.deepEqual(mandato("settings.import.undo"), { id: "aaa" }); assert.match(N.stato.errore.message, /un'altra importazione/); assert.doesNotMatch(p.radice.textContent, /Importazione annullata/);
});
test("un'importazione fatta con la 1.0.0 non ha identificatore e si annulla lo stesso", async () => {
  ultima = { sets: 1 }; N.aggiorna(); await mostra(() => html`<${Trasferimento} />`); await premi("Annulla l'ultima importazione"); await premi("Annulla l'importazione");
  assert.deepEqual(mandato("settings.import.undo"), {}); assert.match(p.radice.textContent, /Importazione annullata/);
});
test("durata, colore e icona della scheda arrivano fino al salvataggio", async () => {
  Object.assign(letta, { minutes: 50, color: "blue", icon: "dumbbell" }); try {
    await mostra(() => html`<${Importa} righe=${[["x"]]} titolo="Inventata" fatto=${() => {}} />`); await premi("Salta la riga: Squat"); await premi("Importa");
    const a = mandato("training.import.commit"); assert.deepEqual([a.minutes, a.color, a.icon], [50, "blue", "dumbbell"]);
  } finally { for (const k of ["minutes", "color", "icon"]) delete letta[k]; }
});
