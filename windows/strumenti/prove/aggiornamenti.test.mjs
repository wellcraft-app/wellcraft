// Il controllo degli aggiornamenti (ui/aggiornamenti.js): quando parte, quando no, e che cosa dice.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let seduta = null, sito, chiesti = [], aperti = [];
const p = pagina({ "system.data_version": () => ({ version: 1 }), "training.workout.active": () => seduta });
const memoria = {}; globalThis.localStorage = { getItem: (k) => memoria[k] ?? null, setItem: (k, v) => { memoria[k] = String(v); }, removeItem: (k) => { delete memoria[k]; } };
window.__TAURI__ = { core: { invoke: async (cmd, a) => {
  if (cmd === "cerca_aggiornamenti") { chiesti.push(1); if (sito === "guasto") throw { code: "rete", message: "x" }; return sito; }
  if (cmd === "apri_indirizzo") return void aperti.push(a.url);
  return cmd === "plugin:app|version" ? "1.0.0" : { ok: true, data: a.cmd === "training.workout.active" ? seduta : null };
} } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { aggiornamenti: A, Novita, RiquadroAggiornamenti, PulsanteAggiorna } = await import("../../ui/aggiornamenti.js");
const disegna = () => render(html`<div><${Novita} /><${PulsanteAggiorna} /><${RiquadroAggiornamenti} /></div>`, p.radice); N.alDisegno(disegna);
const testo = () => p.radice.textContent, premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(); };
beforeEach(async () => { Object.assign(A, { pronta: null, novita: false, nota: null, inCorso: false, detta: null, attivo: true }); A.accendi(false); chiesti = []; aperti = []; seduta = null; sito = null; N.ricordo.scrivi("desk.aggiornamenti.spento", null); disegna(); await p.quieto(); });
const NUOVA = { versione: "0.2.0", pagina: "https://wellcraft.eu/scarica.html" };

test("spento non parte nessuna richiesta; «Controlla ora» sì, perché la chiede la persona", async () => {
  A.accendi(false); await A.cerca(); assert.equal(chiesti.length, 0); await premi("Controlla ora"); assert.equal(chiesti.length, 1); assert.match(testo(), /Hai già l'ultima versione/);
});
test("prima dell'avvio, con i dati di prova o in una finestra in più, non parte niente", async () => { A.attivo = false; await A.cerca(); await A.cerca(true); assert.equal(chiesti.length, 0); });
test("un file che manca non disturba; chi l'ha chiesto lo sa", async () => {
  sito = "guasto"; await A.cerca(); await p.quieto(); assert.equal(chiesti.length, 1); assert.equal(A.nota, null); assert.equal(A.novita, false); await premi("Controlla ora"); assert.match(testo(), /Non riesco a sapere/);
});
test("una versione nuova si dice una volta, poi resta il pulsante che apre la pagina", async () => {
  sito = NUOVA; await A.cerca(); await p.quieto(); assert.match(testo(), /È disponibile un nuovo aggiornamento/); await premi("Più tardi"); assert.doesNotMatch(testo(), /È disponibile/);
  await A.cerca(); await p.quieto(); assert.doesNotMatch(testo(), /È disponibile/); assert.match(testo(), /C'è la versione 0.2.0/); assert.equal(aperti.length, 0); await A.apri(); assert.deepEqual(aperti, [NUOVA.pagina]);
});
test("durante un allenamento non si chiede e non si avvisa", async () => {
  sito = NUOVA; seduta = { id: 1 }; await A.cerca(); assert.equal(chiesti.length, 0); await A.cerca(true); assert.equal(chiesti.length, 0); assert.match(A.nota, /allenamento in corso/);
});
