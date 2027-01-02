// La guida, i totali importati e il piano: due modifiche vicine valgono entrambe, e non si scrive partendo da ciò che non si è letto.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina, lento } from "./dom-finto.mjs";

Object.assign(globalThis, { innerWidth: 1280, innerHeight: 800 });
const OGGI = new Date().toLocaleDateString("sv-SE"), valori = {}, stati = {}; let digiuno, avvisi, rotto, attesa = 0, tot = [], totE = [], ritardo = 0;
const scrive = async (fai) => { if (attesa) await lento(attesa); fai(); return {}; };
const p = pagina({ "settings.get": ({ key }) => { if (rotto === key) throw new Error("Archivio occupato."); return { value: valori[key] ?? null }; }, "settings.set": ({ key, value }) => scrive(() => { valori[key] = value; }), "privacy.get": () => ({ choices: [] }), "nutrition.goals.get": () => null,
  "training.state.get": ({ key }) => ({ value: stati[key] ?? null }), "training.state.set": ({ key, value }) => scrive(() => { stati[key] = value; }),
  "nutrition.fast.get": () => ({ ...digiuno }), "nutrition.fast.set": (a) => scrive(() => { digiuno = a.off ? { ...digiuno, enabled: false } : { ...digiuno, ...a, enabled: true }; }),
  "settings.reminders.list": () => avvisi.map((r) => ({ ...r })), "settings.reminders.get": ({ id }) => ({ ...avvisi.find((r) => r.id === id) }), "settings.reminders.save": (a) => scrive(() => { const v = avvisi.find((r) => r.id === a.id); if (v) Object.assign(v, a); else avvisi.push({ id: avvisi.length + 1, ...a }); }),
  "nutrition.totals.list": async (a) => { if (a.from && ritardo) await lento(ritardo); return tot; }, "nutrition.totals.save": (a) => { tot = [a]; return {}; }, "training.totals.days": () => [], "training.totals.list": async () => { if (ritardo) await lento(ritardo); return totE; }, "training.totals.save": (a) => { totE = [a]; return {}; } });
const { html, render, useReducer } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), G = await import("../../ui/viste/benvenuto-guida.js"), T = await import("../../ui/viste/totali.js");
let vista = null; function Vista() { const [, d] = useReducer((x) => x + 1, 0); N.alDisegno(d); return vista(); }
const testo = () => p.radice.textContent, mostra = async (v) => { render(null, p.radice); vista = v; render(html`<${Vista} />`, p.radice); await p.quieto(80); };
const premi = async (t, q = 80) => { const n = p.trova(t) ?? p.radice.tutti.findLast((x) => x.nodeName === "button" && x.textContent.trim() === t); assert.ok(n, `manca «${t}» in: ${testo().slice(0, 400)}`); await n.gesto("click"); await p.quieto(q); };
const apri = async (passo, prima = false) => { globalThis.localStorage = { getItem: (k) => (k === "guide.step" ? passo : null), setItem() {}, removeItem() {} }; render(null, p.radice); G.apriGuida(prima); await mostra(() => html`<${G.Guida} />`); };
const leva = (nome) => p.radice.tutti.find((n) => n.attr?.role === "switch" && n.attr["aria-label"] === nome), gira = (nome, v) => { const x = leva(nome); assert.ok(x, "manca " + nome); x.checked = v; x.gesto("change"); };
const invia = async () => { p.radice.tutti.findLast((n) => n.nodeName === "button" && n.textContent.trim() === "Salva").gesto("click"); await p.quieto(150); };
beforeEach(async () => { for (const o of [valori, stati]) for (const k in o) delete o[k]; digiuno = { enabled: true, from: "12:00", to: "20:00", remind: true }; avvisi = []; rotto = null; attesa = ritardo = 0; tot = []; totE = []; N.stato.errore = null; render(null, p.radice); N.aggiorna(); await p.quieto(30); });

test("allenamento: due interruttori toccati di fila restano tutti e due", async () => {
  await apri("training"); await premi("Altre opzioni"); attesa = 40; gira("Recupero automatico", false); gira("Nascondi il riscaldamento fatto", true); await p.quieto(200);
  assert.equal(stati.settings.auto_rest, false); assert.equal(stati.settings.hide_warm_done, true);
});
test("allenamento: due tocchi vicini sul recupero si sommano", async () => {
  await apri("training"); await premi("Altre opzioni"); attesa = 30; const piu = p.trova("Recupero fra le serie: più"); piu.gesto("click"); piu.gesto("click"); await p.quieto(200); assert.equal(valori["training.rest_s"], "120");
});
test("digiuno: le due ore cambiate di fila restano; dopo averlo spento un'ora non lo riaccende", async () => {
  await apri("nutrition"); await premi("Altre opzioni"); attesa = 40; const ore = () => p.radice.tutti.filter((n) => n.nodeName === "input" && n.attr.type === "time"), cambia = (i, t) => { const x = ore()[i]; x.value = t; x.gesto("change"); };
  cambia(0, "13:00"); cambia(1, "21:00"); await p.quieto(200); assert.deepEqual([digiuno.from, digiuno.to, digiuno.remind], ["13:00", "21:00", true]);
  const x = ore()[0]; gira("Digiuno a finestra", false); x.value = "10:00"; x.gesto("change"); await p.quieto(200); assert.equal(digiuno.enabled, false); assert.equal(digiuno.from, "13:00");
});
test("promemoria: l'ora rimessa com'era mentre si salva quella nuova vale", async () => {
  avvisi = [{ id: 1, kind: "nutrition", title: "Pasti", time: "13:00", enabled: 1 }]; N.aggiorna(); await apri("reminders"); attesa = 60; const x = p.trova("Ora, Pasti"); x.scrive("14:00"); await p.quieto(5); x.gesto("blur"); await p.quieto(20); x.scrive("13:00"); await p.quieto(5); x.gesto("blur"); await p.quieto(250);
  assert.equal(avvisi[0].time, "13:00");
});
test("promemoria: acceso due volte di fila ne nasce uno", async () => {
  await apri("reminders"); attesa = 40; gira("Pasti", true); gira("Pasti", true); await p.quieto(250); assert.equal(avvisi.filter((r) => r.kind === "nutrition").length, 1);
});
test("Salute non si spegne se non si riesce a leggere com'è; riletta, la guida si chiude", async () => {
  await apri("reminders", true); valori["areas.health"] = "true"; rotto = "areas.health"; const esce = p.radice.tutti.find((n) => n.nodeName === "button" && n.textContent.trim() === "Finisco dopo");
  await esce.gesto("click"); await p.quieto(80); assert.equal(valori["areas.health"], "true"); assert.ok(N.stato.errore); assert.match(testo(), /Passo 7/); rotto = null; await esce.gesto("click"); await p.quieto(80); assert.equal(valori["areas.health"], "true");
});
test("totale di un giorno: con l'elenco non ancora arrivato non si sostituisce quello che c'è", async () => {
  await mostra(() => html`<${T.TotaliGiorni} />`); tot = [{ date: OGGI, source: "manual", kcal: 1900 }]; ritardo = 80; await premi("Aggiungi un totale", 20); p.trova("Calorie (kcal)").scrive("2000"); await p.quieto(5); await invia(); await p.quieto(200);
  assert.equal(p.quante("nutrition.totals.save"), 0); assert.equal(tot[0].kcal, 1900); assert.match(testo(), /Questo giorno ha già un totale/);
});
test("totale di un esercizio: lo stesso, e se non si legge non si scrive", async () => {
  await mostra(() => html`<${T.TotaliEsercizi} />`); totE = [{ date: OGGI, source: "manual", name: "Panca", reps: 30 }]; ritardo = 80; await premi("Aggiungi un totale", 20); p.radice.tutti.filter((n) => n.nodeName === "input")[1].scrive("Panca"); p.trova("Ripetizioni").scrive("40"); await p.quieto(5); await invia(); await p.quieto(200);
  assert.equal(p.quante("training.totals.save"), 0); assert.equal(totE[0].reps, 30);
});
test("ripetizioni con la virgola in un totale: si segnano e non si salva", async () => {
  await mostra(() => html`<${T.TotaliEsercizi} />`); await premi("Aggiungi un totale", 20); p.radice.tutti.filter((n) => n.nodeName === "input")[1].scrive("Panca"); const r = p.trova("Ripetizioni"); r.scrive("40,5"); await p.quieto(10); assert.equal(p.trova("Ripetizioni").attr["aria-invalid"], "true"); await invia(); assert.equal(p.quante("training.totals.save"), 0);
  p.trova("Ripetizioni").scrive("40"); await p.quieto(10); await invia(); assert.equal(totE[0].reps, 40);
});
