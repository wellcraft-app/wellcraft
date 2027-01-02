// «Chiudi» con modifiche non salvate chiede come Esc (ui/apertura.js), nel riquadro e nella finestra; dopo un salvataggio no.
import { test, beforeEach, mock } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
Object.assign(globalThis, { innerHeight: 800 }); const p = pagina({ "system.data_version": () => ({ version: 1 }), "settings.all": () => ({}), "cardio.list": () => [], "plans.get": () => ({}), "training.run.plan.get": () => ({}), "cardio.save": () => ({}) });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), A = await import("../../ui/apertura.js"), { Registra } = await import("../../ui/viste/attivita-registra.js"), { Testo } = await import("../../ui/componenti.js"), { useState } = await import("../../ui/terze/preact-htm.js");
let aperto = null, dentro = null, modo = {}; const disegna = () => render(html`<${A.Posto.Provider} value=${modo.dentro ? { pagina: "prova", tile: "uno", larga: 900 } : null}><${A.Apribile} ...${modo} aperto=${aperto} titolo="Prova" chiudi=${() => { aperto = null; disegna(); }} pannello=${() => dentro()}><i /><//><//>`, p.radice);
N.alDisegno(disegna); A.apertura.ascolta?.(disegna);
// L'ultimo con quel nome: nella finestra c'è anche la ✕, qui conta il tasto del modulo.
const premi = async (n) => { p.radice.tutti.filter((x) => x.nodeName === "button" && x.textContent.trim() === n).at(-1).gesto("click"); disegna(); await p.quieto(); }, mostra = async (m, v) => { modo = m; dentro = v; aperto = "uno"; disegna(); await p.quieto(150); disegna(); await p.quieto(); };
beforeEach(async () => { aperto = null; render(null, p.radice); await p.quieto(); });
function Interno() { const [t, set] = useState(""), esci = A.useEsci(); A.useBozza(t); return html`<${Testo} valore=${t} cambia=${set} aria-label="Dentro" /><button onClick=${esci}>Chiudi dentro</button>`; }
function Esterno() { const [su, setSu] = useState(null), esci = A.useEsci(); return html`<button onClick=${esci}>Chiudi fuori</button><button onClick=${() => setSu("x")}>Apri dentro</button><${A.Apribile} aperto=${su} titolo="Dentro" sotto chiudi=${() => setSu(null)} pannello=${() => html`<${Interno} />`}><i /><//>`; }

for (const [nome, m] of [["nel riquadro", { dentro: true }], ["sotto una riga", { sotto: true }], ["nella finestra", {}]]) {
  test(`il cardio, ${nome}: senza modifiche si chiude, con modifiche chiede`, async () => {
    const modulo = () => html`<${Registra} voce=${null} />`;
    await mostra(m, modulo); await premi("Chiudi"); assert.equal(aperto, null);
    await mostra(m, modulo); p.trova("Durata (minuti)").scrive("45"); await p.quieto(); await premi("Chiudi"); assert.equal(aperto, "uno"); assert.ok(p.trova("Scarta"));
    await premi("Continua a scrivere"); assert.equal(p.trova("Scarta"), undefined); assert.equal(p.trova("Durata (minuti)").value, "45");
    await premi("Chiudi"); await premi("Scarta"); assert.equal(aperto, null);
  });
  test(`il cardio, ${nome}: «Salva» chiude senza chiedere`, async () => {
    await mostra(m, () => html`<${Registra} voce=${null} />`); p.trova("Durata (minuti)").scrive("45"); await p.quieto(); p.radice.tutti.find((n) => n.nodeName === "form").gesto("submit"); await p.quieto(150); assert.equal(p.quante("cardio.save") > 0, true); assert.equal(aperto, null);
  });
}
test("nel cardio «1.850» km è 1 km e 850 m", async () => {
  await mostra({}, () => html`<${Registra} voce=${null} />`); p.trova("Durata (minuti)").scrive("10"); await p.quieto(); p.trova("Distanza (km)").scrive("1.850"); await p.quieto(); p.radice.tutti.find((n) => n.nodeName === "form").gesto("submit"); await p.quieto(150);
  assert.equal(p.chiamate.filter((c) => c.cmd === "cardio.save").at(-1).args.distance_m, 1850);
});
test("cambiando sport la distanza resta solo se l'unità è la stessa", async () => {
  await mostra({}, () => html`<${Registra} voce=${null} />`); p.trova("Distanza (km)").scrive("5"); await p.quieto(); await premi("Ciclismo"); assert.equal(p.trova("Distanza (km)").value, "5");
  await premi("Nuoto"); assert.equal(p.trova("Distanza (m)").value, ""); p.trova("Distanza (m)").scrive("800"); await p.quieto(); await premi("Corsa"); assert.equal(p.trova("Distanza (km)").value, "");
});
test("chiudendo da fuori si chiede anche per ciò che si scrive in un passaggio più interno", async () => {
  await mostra({ dentro: true }, () => html`<${Esterno} />`); await premi("Apri dentro"); await p.quieto(120); p.trova("Dentro").scrive("ciao"); await p.quieto();
  await premi("Chiudi fuori"); assert.equal(aperto, "uno"); assert.ok(p.trova("Scarta")); await premi("Scarta"); assert.equal(aperto, null);
});
test("senza toccare «Quando» l'attività è finita quando si è aperto il modulo; toccato, vale ciò che si scrive", async () => {
  const invia = async () => { p.radice.tutti.find((n) => n.nodeName === "form").gesto("submit"); await p.quieto(150); return p.chiamate.filter((c) => c.cmd === "cardio.save").at(-1).args.started_at; };
  mock.timers.enable({ apis: ["Date"], now: new Date(2026, 11, 4, 18, 0, 20) });
  try {
    await mostra({}, () => html`<${Registra} voce=${null} />`); p.trova("Durata (minuti)").scrive("45"); await p.quieto(); mock.timers.setTime(new Date(2026, 11, 4, 18, 10).getTime()); assert.equal(await invia(), "2026-12-04T17:15:20");
    await mostra({}, () => html`<${Registra} voce=${null} />`); p.trova("Durata (minuti)").scrive("45"); const q = p.radice.tutti.find((n) => n.attr.type === "datetime-local" || n.type === "datetime-local"); q.scrive("2026-12-04T18:10"); await p.quieto(); assert.equal(await invia(), "2026-12-04T18:10:00");
  } finally { mock.timers.reset(); }
});
