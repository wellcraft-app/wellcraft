// In inglese non resta una parola d'italiano negli errori delle righe importate: la scheda (schede-strumenti.js) e lo storico (impostazioni-dati.js).
import test from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

const errori = ["Manca nel ciclo 2", "Manca il ciclo 3", "Ciclo 4: ripetizioni o RIR non leggibili", "Serie per serie non valide", "Settimane non valide", "Serie non valide", "Più valori che colonne: un numero con la virgola va tra virgolette"];
const inglese = ["Missing in cycle 2", "Cycle 3 is missing", "Cycle 4: reps or RIR not readable", "Set by set not valid", "Weeks not valid", "Invalid sets", "More values than columns: a number with a comma needs quotation marks"];
const p = pagina({
  "training.import.parse": () => ({ name: "Invented", rows_ok: 0, rows_error: 1, days: [{ name: "A", exercises: [{ exercise_name: "Invented press", exercise_id: 1, sets: 3, reps_min: 8, reps_max: 10, ok: false, blocked: true, errors: errori }] }] }),
});
globalThis.location.search = "?lingua=en"; await (await import("../../ui/lingua.js")).caricaLingua();
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nucleo } = await import("../../ui/lingua.js"), { Importa } = await import("../../ui/viste/schede-strumenti.js");

test("gli errori di una scheda importata si leggono in inglese", async () => {
  const vista = () => render(html`<${Importa} righe=${[["x"]]} titolo="Invented" fatto=${() => {}} />`, p.radice); N.alDisegno(vista); vista(); await p.quieto(150);
  const t = p.radice.textContent; assert.ok(t.includes(inglese.join(", ")), t);
  for (const e of errori) assert.ok(!t.includes(e), e);
});
test("le righe saltate dello storico passano dagli stessi modelli", () => {
  assert.equal(nucleo("Manca l’unità del carico: «stone»"), "Load unit missing: “stone”");
  assert.equal(nucleo("Attività senza serie: da qui si importano solo i pesi"), "Activity without sets: only strength workouts are imported from here");
});
