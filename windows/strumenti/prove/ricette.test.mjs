// Ricette e pasti salvati (ui/viste/nutrizione-ricette.js): le modifiche non salvate non spariscono e non finiscono altrove.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let pasti; const p = pagina({ "system.data_version": () => ({ version: 1 }), "nutrition.recipes.list": () => [], "nutrition.meals.list": () => pasti.map((x) => ({ id: x.id, name: x.name, names: ["Riso"], kcal: 100 })),
  "nutrition.meals.get": ({ id }) => pasti.find((x) => x.id === id), "nutrition.meals.save": (a) => { Object.assign(pasti.find((x) => x.id === a.id), { ...a, items: a.items.map((x) => ({ ...x, name: "Riso" })) }); return { id: a.id }; }, "nutrition.meals.add_to_diary": () => ({ count: 1 }) });
Object.assign(globalThis, { history: { replaceState() {} } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { nav } = await import("../../ui/nav.js"), { Ricette } = await import("../../ui/viste/nutrizione-ricette.js");
let aperta = false; const disegna = () => aperta && render(html`<${Ricette} />`, p.radice); N.alDisegno(disegna);
const premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(); }, nome = () => p.trova("Nome del pasto"), grammi = () => p.trova("Grammi, Riso"), riga = (id) => p.radice.tutti.find((n) => n.attr?.id === "riga-" + id);
beforeEach(async () => { aperta = false; render(null, p.radice); await p.quieto(); pasti = [1, 2].map((id) => ({ id, name: "Pasto " + id, items: [{ food_id: 1, name: "Riso", grams: 80 }] })); p.chiamate.length = 0; nav.vista = "nutSaved"; N.aggiorna(); aperta = true; disegna(); await p.quieto(); await premi("Pasti salvati"); for (let i = 0; i < 100 && !grammi(); i++) await p.quieto(20); });
const cambiaRiga = async (id) => { riga(id).gesto("click"); await p.quieto(); };

test("con quantità non salvate non si aggiunge al diario; salvate, sì", async () => {
  assert.equal(nome().value, "Pasto 1"); await premi("Aggiungi"); assert.equal(p.quante("nutrition.meals.add_to_diary"), 1);
  grammi().scrive("120"); await p.quieto(); await premi("Aggiungi"); assert.equal(p.quante("nutrition.meals.add_to_diary"), 1); assert.match(p.radice.textContent, /Salva le modifiche/);
  await premi("Salva"); await p.quieto(); assert.equal(pasti[0].items[0].grams, 120); await premi("Aggiungi"); assert.equal(p.quante("nutrition.meals.add_to_diary"), 2);
});
test("cambiando riga con modifiche non salvate decide la persona", async () => {
  grammi().scrive("120"); await p.quieto(); await cambiaRiga(2); assert.equal(nome().value, "Pasto 1"); assert.equal(grammi().value, "120");
  await premi("Continua a scrivere"); assert.equal(p.trova("Scarta"), undefined); assert.equal(grammi().value, "120");
  await cambiaRiga(2); await premi("Scarta"); await p.quieto(); assert.equal(nome().value, "Pasto 2"); assert.equal(pasti[0].items[0].grams, 80);
  await cambiaRiga(1); assert.equal(nome().value, "Pasto 1", "senza modifiche non si chiede"); assert.equal(grammi().value, "80");
});
test("anche andando in un'altra pagina si chiede", async () => {
  nome().scrive("Altro nome"); await p.quieto(); const va = nav.mostra("nutHome"); await p.quieto(); assert.equal(nav.vista, "nutSaved"); await premi("Scarta"); await va; assert.equal(nav.vista, "nutHome");
});
test("cambiando giorno le modifiche restano, e restano protette", async () => {
  grammi().scrive("120"); await p.quieto(); nav.passo(-1); await p.quieto(); assert.equal(nav.giorno, -1); assert.equal(grammi().value, "120"); nav.oggi(); await p.quieto(); assert.equal(nav.giorno, 0);
  await cambiaRiga(2); assert.ok(p.trova("Scarta")); assert.equal(nome().value, "Pasto 1");
});
test("rimesso com'era, non c'è niente da salvare", async () => {
  grammi().scrive("120"); await p.quieto(); grammi().scrive("80"); await p.quieto(); await cambiaRiga(2); assert.equal(nome().value, "Pasto 2");
});
