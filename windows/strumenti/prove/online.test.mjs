// «Cerca online» (ui/viste/nutrizione-online.js): spento non esce niente, il sì si chiede una volta, un valore che manca non diventa zero.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let acceso, qui, risposta, esito; const p = pagina({ "system.data_version": () => ({ version: 1 }), "nutrition.foods.list": () => [], "settings.get": ({ key }) => ({ value: key === "privacy.food_online" ? acceso : null }), "settings.set_many": ({ values }) => { acceso = values["privacy.food_online"]; return {}; },
  "nutrition.foods.barcode": () => qui, "online.cerca": () => risposta, "online.codice": () => risposta, "nutrition.foods.save_off": () => esito, "nutrition.foods.get": ({ id }) => ({ id, name: "Trovato", kcal: 100 }), "nutrition.foods.save": () => ({ id: 9 }) });
Object.assign(globalThis, { innerHeight: 600, innerWidth: 1200, history: { replaceState() {} } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Alimenti } = await import("../../ui/viste/nutrizione-alimenti.js");
let aperta = false; const disegna = () => aperta && render(html`<${Alimenti} />`, p.radice); N.alDisegno(disegna);
const calma = async () => { for (let i = 0; i < 8; i++) await p.quieto(20); }, premi = async (t) => { const b = p.radice.tutti.find((n) => n.nodeName === "button" && n.textContent.includes(t)); assert.ok(b, "manca " + t); b.gesto("click"); await calma(); }, cerca = async (t) => { p.trova("Cerca un alimento").scrive(t); await calma(); };
const fuori = () => p.quante("online.cerca") + p.quante("online.codice");
beforeEach(async () => { aperta = false; render(null, p.radice); await p.quieto(); acceso = "false"; qui = null; risposta = []; p.chiamate.length = 0; N.aggiorna(); aperta = true; disegna(); await calma(); });

test("scrivendo non parte niente; spento si chiede prima, e «Non ora» lascia tutto com'è", async () => {
  await cerca("biscotti"); assert.equal(fuori(), 0); await premi("Cerca «biscotti» online"); assert.equal(fuori(), 0); await premi("Non ora"); assert.equal(fuori(), 0); assert.equal(acceso, "false");
});
test("il sì vale anche per la ricerca dopo", async () => {
  await cerca("biscotti"); await premi("Cerca «biscotti» online"); await premi("Accendi e cerca"); assert.equal(fuori(), 1); assert.match(p.radice.textContent, /Nessun prodotto trovato/);
  await cerca("riso"); await premi("Cerca «riso» online"); assert.equal(fuori(), 2); assert.deepEqual(p.chiamate.filter((x) => x.cmd === "online.cerca").map((x) => x.args), [{ testo: "biscotti" }, { testo: "riso" }]);
});
test("un codice che è già qui non esce", async () => {
  acceso = "true"; qui = { id: 5, name: "Mio" }; await cerca("8000000000017"); await premi("online"); assert.equal(fuori(), 0); assert.equal(p.chiamate.at(-1).args.id, 5);
});
test("un valore che manca resta vuoto: non si salva finché non si scrive", async () => {
  acceso = "true"; risposta = { product: { code: "8000000000017", product_name: "Crema" } }; esito = { status: "incomplete", draft: { barcode: "8000000000017", name: "Crema", kcal: 300, protein: null, carbs: 20, fat: 5, salt: 1 } };
  await cerca("8000000000017"); await premi("online"); assert.match(p.radice.textContent, /Completa i valori/);
  await premi("Salva"); assert.equal(p.quante("nutrition.foods.save"), 0);
  p.radice.tutti.filter((n) => n.nodeName === "input" && n.value === "").at(-1).scrive("7"); await calma(); await premi("Salva"); assert.deepEqual(p.chiamate.find((x) => x.cmd === "nutrition.foods.save").args, { name: "Crema", kcal: 300, protein: 7, carbs: 20, fat: 5, barcode: "8000000000017", salt: 1 });
});
