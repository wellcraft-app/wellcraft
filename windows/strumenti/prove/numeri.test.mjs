// I numeri scritti a mano (ui/formati.js): il punto delle migliaia in italiano, la virgola delle migliaia in inglese. E i campi fuori dai limiti si segnano.
import { test } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
const scritte = []; let valore = null;
const p = pagina({ "system.data_version": () => ({ version: 1 }), "settings.all": () => ({}), "settings.set": (a) => { scritte.push(a); return {}; }, "nutrition.steps.list": () => [], "nutrition.steps.save": (a) => { scritte.push(a); return {}; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), F = await import("../../ui/formati.js"), { italiano } = await import("../../ui/lingua.js");
const { ModuloMisura } = await import("../../ui/viste/salute-moduli.js"), { CampoImpostazione } = await import("../../ui/viste/pesistica-comune.js"), { Cifra, cifra } = await import("../../ui/viste/nutrizione-pagine.js"), { pianoDa } = await import("../../ui/viste/documenti.js");
const casi = (it, l) => { for (const [t, v] of Object.entries(l)) assert.equal(F.aNumero(t, it), v, `«${t}»`); };

test("italiano: il punto con tre cifre divide le migliaia, la virgola è decimale", () => casi(true, {
  "1.850": 1850, "12.500": 12500, "1.234.567": 1234567, "1.850,5": 1850.5, "-1.850": -1850, "1.5": 1.5, "1.85": 1.85, "0.125": 0.125, "2,5": 2.5, "1,850": 1.85, "12,500": 12.5, "2200": 2200, "1850.5": 1850.5, "0.500": 0.5, "1.8500": 1.85, " 7 ": 7, "": null, "abc": null, "1.85.0": null, "1.850.5": null, "1,2,3": null, "Infinity": null, "1e3": null, "0x10": null, ",5": 0.5, "5,": 5, "-": null }));
test("inglese: la virgola con tre cifre divide le migliaia, il punto è decimale", () => casi(false, {
  "1,850": 1850, "12,500": 12500, "1,234,567": 1234567, "1,850.5": 1850.5, "1.850": 1.85, "12.500": 12.5, "1.5": 1.5, "0.125": 0.125, "0,125": 0.125, "1,5": 1.5, "2200": 2200, "": null, "abc": null, "1,2,3": null }));
test("chilometri e miglia: tre cifre dopo il punto o la virgola restano decimali", () => { for (const [t, v] of [["1.850", 1.85], ["1,850", 1.85], ["10.500", 10.5], ["42,195", 42.195], ["5", 5], ["", null], ["1.850,5", null], ["x", null], ["1e3", null]]) assert.equal(F.decimale(t), v, `«${t}»`); });
test("un numero ambiguo ha due letture, una per lingua", () => {
  assert.deepEqual(F.dubbio("36.612", true), ["36612", "36,612"]); assert.deepEqual(F.dubbio("36,612", false), ["36612", "36.612"]);
  assert.deepEqual(F.dubbio("+36.612", true), ["+36612", "+36,612"], "il + davanti non toglie il dubbio");
  for (const [t, it] of [["36,612", true], ["36.612", false], ["36.6", true], ["0.125", true], ["1.850,5", true], ["", true]]) assert.equal(F.dubbio(t, it), null, `«${t}»`);
});
test("una misura di Salute ambigua si chiede, non si salva; con una risposta sì", async () => {
  const salvate = () => p.chiamate.filter((c) => c.cmd === "health.measurements.save"), campo = () => p.trova("Valore"), salva = async () => { p.trova("Salva").gesto("click"); p.radice.tutti.find((n) => n.nodeName === "form")?.gesto("submit"); await p.quieto(120); };
  await mostra(() => html`<${ModuloMisura} che="temperature" chiudi=${() => {}} />`);
  campo().scrive(italiano ? "36.612" : "36,612"); await p.quieto(); assert.match(p.radice.textContent, /Scegli, poi salva|Choose, then save/); await salva(); assert.equal(salvate().length, 0);
  p.radice.tutti.find((n) => n.nodeName.toLowerCase() === "button" && n.textContent.trim() === (italiano ? "36,612" : "36.612")).gesto("click"); await p.quieto(); assert.equal(campo().value, italiano ? "36,612" : "36.612"); assert.doesNotMatch(p.radice.textContent, /Scegli, poi salva|Choose, then save/); await salva(); assert.equal(salvate()[0]?.args.value, 36.612);
});
test("un valore mostrato si rilegge uguale", () => { for (const v of [0.125, 1.85, 1850, 12500.5, 1.234, 0]) assert.equal(F.numero(F.scritto(v, 3), undefined, 3), v); assert.equal(F.numero(F.scritto(1.23456, 3), 1.23456, 3), 1.23456); });

const mostra = async (v) => { const disegna = () => render(v(), p.radice); N.alDisegno(disegna); disegna(); await p.quieto(); };
test("fuori dai limiti il campo si segna e non si salva", async () => {
  await mostra(() => html`<${CampoImpostazione} chiave="training.bar_kg" base="20" massimo=${100} nome="Peso" />`);
  const campo = () => p.trova("Peso"), scrive = async (t) => { campo().scrive(t); await p.quieto(); campo().gesto("blur"); await p.quieto(); };
  await scrive(italiano ? "1.850" : "1,850"); assert.equal(campo().attr["aria-invalid"], "true"); assert.equal(scritte.length, 0);
  await scrive("abc"); assert.equal(campo().attr["aria-invalid"], "true"); assert.equal(p.quante("settings.delete"), 0, "non torna al predefinito"); await scrive(""); assert.equal(campo().attr["aria-invalid"], undefined);
  await scrive("17,5"); assert.equal(campo().attr["aria-invalid"], undefined); assert.deepEqual(scritte.pop(), { key: "training.bar_kg", value: "17.5" });
});
test("ciò che non è un numero si segna, un campo vuoto no", async () => {
  valore = cifra(0); await mostra(() => html`<${Cifra} nome="Grassi" c=${valore} cambia=${(c) => { valore = c; }} />`);
  for (const [t, male] of [["1.8.5", true], ["", false], ["70", false]]) { valore = { ...valore, testo: t }; await mostra(() => html`<${Cifra} nome="Grassi" c=${valore} cambia=${() => {}} />`); assert.equal(p.trova("Grassi").attr["aria-invalid"] === "true", male, `«${t}»`); }
});
test("«fuori» segna ciò che non è un numero o passa i limiti, non un campo vuoto", () => {
  const mille = italiano ? "1.850" : "1,850"; for (const [t, si] of [[mille, true], ["80", false], ["", false], ["  ", false], [null, false], ["-1", true], ["abc", true], ["1000", false]]) assert.equal(F.fuori(t, 1000), si ? "true" : null, `«${t}»`); assert.equal(F.fuori("-5", 1000, -1000), null);
});
test("anche i grammi di un piano riordinato seguono la regola", () => {
  const { voci } = pianoDa([["giorno", "pasto", "alimento", "grammi"], ["lunedì", "Pranzo", "Riso", "80 g"], ["lunedì", "Cena", "Brodo", italiano ? "1.200" : "1,200"]], "2026-12-28", 1); assert.deepEqual(voci.map((v) => v.grams).sort((a, b) => a - b), [80, 1200]);
});
