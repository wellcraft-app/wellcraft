// Il primo avvio: la lingua prima di tutto e la guida che chiede una scelta.
import { test } from "node:test"; import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let kcal = null, avvisi = []; const valori = {}, scritte = (k) => valori[k] ?? null;
const p = pagina({ "settings.get": ({ key }) => ({ value: scritte(key) }), "settings.set": ({ key, value }) => { valori[key] = value; return {}; }, "privacy.get": () => ({ choices: [] }), "settings.reminders.list": () => avvisi.map((r) => ({ ...r })), "settings.reminders.get": ({ id }) => ({ ...avvisi.find((r) => r.id === id) }), "settings.reminders.save": (a) => { const v = avvisi.find((r) => r.id === a.id), x = { weekdays: null, body: null, lead_days: null, ...a, enabled: a.enabled ? 1 : 0 }; if (v) Object.assign(v, x); else avvisi.push({ ...x, id: avvisi.length + 1 }); return {}; }, "nutrition.goals.get": () => ({ kcal }), "nutrition.water.day": () => ({ goal_ml: 0 }), "nutrition.fast.get": () => ({ enabled: false }), "training.run.map.get": () => ({ enabled: false }) });
const { html, render, useReducer } = await import("../../ui/terze/preact-htm.js"), { aggiorna, alDisegno, imposta } = await import("../../ui/nucleo.js");
const { PrimaLingua } = await import("../../ui/viste/benvenuto.js"), G = await import("../../ui/viste/benvenuto-guida.js");
const testo = () => p.radice.textContent, premi = async (t) => { const n = p.trova(t); assert.ok(n, `manca «${t}» in: ${testo().slice(0, 300)}`); await n.gesto("click"); await p.quieto(); };
const MANCA = "Scegli qualcosa, oppure salta questo passo.";
function Vista() { const [, d] = useReducer((x) => x + 1, 0); alDisegno(d); return html`<${G.Guida} />`; }
const apri = async (passo) => { render(null, p.radice); G.apriGuida(false); render(html`<${Vista} />`, p.radice); await p.quieto(); for (let k = 0; k < 9 && !testo().includes(passo); k++) await premi(p.trova("Salta questo passo") ? "Salta questo passo" : "Continua"); assert.ok(testo().includes(passo)); };

test("la prima schermata ha English già scelto; scelto Italiano, il pulsante cambia lingua e la consegna", async () => {
  let presa = null; render(html`<${PrimaLingua} scegli=${(c) => { presa = c; }} />`, p.radice); await p.quieto();
  assert.equal(p.trova("English").attr["aria-checked"], "true"); assert.equal(p.trova("Italiano").attr["aria-checked"], "false");
  await premi("Continue"); assert.equal(presa, "en");
  await premi("Italiano"); assert.equal(p.trova("Italiano").attr["aria-checked"], "true"); await premi("Continua"); assert.equal(presa, "it");
});
test("aree, allenamento e aspetto hanno già una scelta: niente «Salta»", async () => {
  await apri("Le tue aree"); assert.equal(p.trova("Salta questo passo"), undefined);
  await premi("Continua"); assert.ok(testo().includes("Passo 2 di")); assert.equal(p.trova("Salta questo passo"), undefined);
});
test("senza una scelta «Continua» resta e lo dice; appena c'è, l'invito sparisce e si va avanti", async () => {
  await apri("Passo 3 di"); assert.ok(!testo().includes(MANCA)); await premi("Continua"); assert.ok(testo().includes(MANCA)); assert.ok(testo().includes("Passo 3 di"));
  await imposta("privacy.food_online", "true"); await p.quieto(); assert.ok(!testo().includes(MANCA)); await premi("Continua"); assert.ok(testo().includes("Passo 4 di"));
});
test("un valore già messo in passato conta come scelta; «Salta» va avanti anche senza", async () => {
  await imposta("privacy.food_online", "false"); kcal = 2000; aggiorna(); await apri("Passo 3 di"); await premi("Continua"); assert.ok(testo().includes("Passo 4 di")); assert.ok(!testo().includes(MANCA));
  kcal = null; aggiorna(); await premi("Indietro"); await premi("Continua"); assert.ok(testo().includes(MANCA)); await premi("Salta questo passo"); assert.ok(testo().includes("Passo 4 di")); assert.ok(!testo().includes(MANCA));
});

const passoAvvisi = async (lista) => { avvisi = lista; valori["areas.mind"] = "true"; globalThis.localStorage = { getItem: (k) => (k === "guide.step" ? "reminders" : null), setItem() {}, removeItem() {} }; aggiorna(); await apri("Promemoria attivi"); p.chiamate.length = 0; };
const leva = (nome) => p.radice.tutti.find((n) => n.attr?.role === "switch" && n.attr["aria-label"] === nome), gira = async (nome, v) => { const x = leva(nome); x.checked = v; x.gesto("change"); await p.quieto(); }, scrivi = async (nome, ora) => { const x = p.trova("Ora, " + nome); x.scrive(ora); await p.quieto(); x.gesto("blur"); await p.quieto(); };
test("l'ora di una proposta spenta si cambia senza accenderla, e vale quando si accende", async () => {
  await passoAvvisi([]); assert.equal(p.trova("Ora, Allenamento").value, "18:00"); assert.equal(p.trova("Ora, Pasti").value, "13:00"); assert.equal(p.trova("Ora, Un momento per te").value, "21:00");
  await scrivi("Allenamento", "07:15"); assert.equal(p.quante("settings.reminders.save"), 0); assert.equal(p.trova("Ora, Allenamento").value, "07:15");
  await gira("Allenamento", true); assert.equal(avvisi.length, 1); assert.equal(avvisi[0].time, "07:15"); assert.equal(avvisi[0].enabled, 1); assert.equal(p.trova("Ora, Pasti").value, "13:00");
});
test("di un promemoria salvato cambia solo l'ora, e ogni riga ha la sua", async () => {
  const a = { id: 1, kind: "training", title: "Forza", time: "18:00", weekdays: "1,4", enabled: 0, body: "Testo inventato", lead_days: null }, b = { ...a, id: 2, title: "Corsa", time: "06:30", weekdays: "6" }, m = { id: 3, kind: "mind_time", title: "WellCraft", time: "21:00", weekdays: "2,5", enabled: 1, body: "neutro", lead_days: 2 };
  await passoAvvisi([{ ...a }, { ...b }, { ...m }]); await scrivi("Corsa", "06:45"); await scrivi("Un momento per te", "22:10");
  assert.deepEqual(avvisi.map((r) => ({ ...r, enabled: +r.enabled })), [a, { ...b, time: "06:45" }, { ...m, time: "22:10" }]);
  await gira("Un momento per te", false); assert.deepEqual(avvisi[2], { ...m, time: "22:10", enabled: 0 });
});
test("un'ora lasciata a metà torna quella di prima; ora e interruttore di seguito valgono tutti e due", async () => {
  await passoAvvisi([{ id: 1, kind: "nutrition", title: "Pasti", time: "13:00", weekdays: null, enabled: 0, body: null, lead_days: null }]); await scrivi("Pasti", ""); assert.equal(p.trova("Ora, Pasti").value, "13:00"); assert.equal(p.quante("settings.reminders.save"), 0);
  const x = p.trova("Ora, Pasti"), l = leva("Pasti"); x.scrive("12:20"); x.gesto("blur"); l.checked = true; l.gesto("change"); await p.quieto(120); assert.equal(avvisi[0].time, "12:20"); assert.equal(avvisi[0].enabled, 1);
});
