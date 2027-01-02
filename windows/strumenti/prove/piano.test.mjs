// Registrare un pasto del piano (ui/viste/nutrizione-piano.js): le voci previste che escono si dicono prima, e ciò che resta fuori si dice dopo.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
import { sposta } from "./giorni.mjs";

const oggi = new Date().toLocaleDateString("sv-SE"), voce = (id, name, food_id, grams, meal = "Cena") => ({ id, date: oggi, meal, time: null, name, food_id, grams }), nel = (food_id, name, grams, status = "planned", altro = {}) => ({ id: food_id * 10, food_id, name, grams, status, planned: status === "planned", ...altro });
let pranzo = [], piano, diario, risposta, guasto, registrati, dopo = null, attesa = null;
const p = pagina({ "nutrition.plan.get": async (a) => { await attesa?.(a); return ({ has_plan: true, enabled: true, author: "Inventato", items: piano }); }, "nutrition.diary.day": () => { if (guasto) throw guasto; const r = { meals: [{ meal: "Pranzo", items: pranzo }, { meal: "Cena", items: diario }] }; if (dopo) { diario = dopo; dopo = null; } return r; }, "nutrition.plan.log": (a) => { if (risposta instanceof Error) throw risposta; registrati.push(a); return risposta; } });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Piano, escono } = await import("../../ui/viste/nutrizione-piano.js");
let aperta = false; const disegna = () => aperta && render(html`<${Piano} />`, p.radice); N.alDisegno(disegna);
const tasto = (n) => p.radice.tutti.find((x) => x.nodeName === "button" && x.textContent.trim() === n), premi = async (n) => { tasto(n).gesto("click"); await p.quieto(150); }, testo = () => p.radice.textContent;
const registra = async () => { aperta = true; N.aggiorna(); disegna(); await p.quieto(150); p.radice.tutti.find((x) => x.attr?.role === "option").gesto("click"); await p.quieto(50); await premi("Registra fra i pasti"); };
beforeEach(async () => { aperta = false; render(null, p.radice); piano = [voce(1, "Riso", 1, 80), voce(2, "Quinoa inventata", null, 60)]; diario = []; pranzo = []; risposta = { logged: 1, skipped: [] }; guasto = null; registrati = []; N.stato.errore = null; await p.quieto(50); });

test("una voce prevista che il piano non rimette si dice prima; con «Annulla» non si scrive niente", async () => {
  diario = [nel(1, "Riso", 80), nel(2, "Pane", 50), nel(3, "Mela", 150, "skipped"), nel(0, "Veloce", null, "planned", { quick: true })]; await registra();
  assert.match(testo(), /queste voci previste escono dai pasti: Pane 50 g \([^)]*\d[^)]*, Cena\)\./); assert.equal(registrati.length, 0); await premi("Annulla"); assert.equal(registrati.length, 0); assert.doesNotMatch(testo(), /escono dai pasti/);
  await premi("Registra fra i pasti"); await premi("Registra e togli"); assert.deepEqual(registrati, [{ date: oggi, meal: "Cena" }]); assert.match(testo(), /Registrati 1 alimenti|Registrato 1 alimento/);
});
test("se il piano rimette tutto uguale non si chiede", async () => { diario = [nel(1, "Riso", 80)]; await registra(); assert.equal(registrati.length, 1); });
test("doppioni, grammi diversi e voci già mangiate si contano come nel nucleo", () => {
  const r = [voce(1, "Riso", 1, 80)], q = (...d) => escono(d, r).length;
  assert.equal(q(nel(1, "Riso", 80), nel(1, "Riso", 80)), 1); assert.equal(q(nel(1, "Riso", 90)), 1); assert.equal(q(nel(1, "Riso", 80), nel(1, "Riso", 80, "eaten")), 1); assert.equal(q(nel(1, "Riso", 80, "eaten")), 0);
  assert.equal(escono([nel(2, "Pane", 50)], [voce(2, "Quinoa inventata", null, 60)]).length, 0);   // senza alimenti in catalogo il nucleo non tocca il pasto
});
test("ciò che resta fuori si dice per nome, e non passa per già registrato", async () => {
  risposta = { logged: 0, skipped: ["Quinoa inventata"] }; await registra(); assert.match(testo(), /Non registrati, perché non sono in catalogo: Quinoa inventata\./); assert.doesNotMatch(testo(), /già registrati/);
});
test("più voci: in ordine alfabetico; quelle uguali insieme, con quante sono", async () => {
  diario = [nel(2, "Pane", 50), nel(4, "Avena", 40), nel(2, "Pane", 50)]; risposta = { logged: 0, skipped: ["Quinoa inventata", "Amaranto inventato", "Quinoa inventata"] }; await registra();
  assert.match(testo(), /escono dai pasti: Avena 40 g \([^)]*\), Pane 50 g \([^)]*\) × 2\./); await premi("Registra e togli"); assert.match(testo(), /in catalogo: Amaranto inventato, Quinoa inventata\./);
});
test("cambiata settimana, o cambiato il piano, Maiusc+clic prende solo la riga toccata", async () => {
  const righe = () => p.radice.tutti.filter((x) => x.attr?.role === "option"), scelte = () => righe().filter((x) => String(x.attr["aria-selected"]) === "true").length, tre = (da) => [0, 1, 2].map((i) => voce(da + i, "Riso " + i, 1, 80));
  piano = tre(1); aperta = true; N.aggiorna(); disegna(); await p.quieto(150); righe()[0].gesto("click"); await p.quieto(50); righe()[2].gesto("click", { shiftKey: true }); await p.quieto(50); assert.equal(scelte(), 3);
  piano = tre(1); p.trova("Settimana successiva").gesto("click"); N.aggiorna(); await p.quieto(200); righe()[2].gesto("click", { shiftKey: true }); await p.quieto(50); assert.equal(scelte(), 1);
  piano = tre(11); N.aggiorna(); await p.quieto(200); righe()[2].gesto("click", { shiftKey: true }); await p.quieto(50); assert.equal(scelte(), 1);
  const { nav } = await import("../../ui/nav.js"); nav.settimana = 0;
});
test("«già registrati» solo se è vero", async () => { risposta = { logged: 0, skipped: [] }; await registra(); assert.match(testo(), /Quei pasti sono già registrati/); });
test("se i pasti non si leggono o la scrittura non riesce si vede l'errore, senza «già registrati»", async () => {
  guasto = new Error("Archivio occupato."); await registra(); assert.equal(registrati.length, 0); assert.ok(N.stato.errore);
  guasto = null; N.stato.errore = null; risposta = new Error("Archivio occupato."); await premi("Registra fra i pasti"); assert.ok(N.stato.errore); assert.doesNotMatch(testo(), /già registrati/);
});
test("se fra la domanda e la conferma i pasti cambiano, si chiede di nuovo con ciò che esce adesso", async () => {
  diario = [nel(2, "Pane", 50)]; dopo = [nel(2, "Pane", 50), nel(4, "Avena", 40)]; await registra(); assert.match(testo(), /escono dai pasti: Pane 50 g \(/); await premi("Registra e togli");
  assert.equal(registrati.length, 0); assert.match(testo(), /escono dai pasti: Avena 40 g \([^)]*\), Pane 50 g \(/); await premi("Registra e togli"); assert.equal(registrati.length, 1);
});
test("una riga scelta che il piano non ha più non conta: né nel numero, né nei comandi; chi ascolta sa dov'è", async () => {
  const righe = () => p.radice.tutti.filter((x) => x.attr?.role === "option"), lista = () => p.radice.tutti.find((x) => x.attr?.role === "listbox"), fermo = (n) => tasto(n).disabled === true || tasto(n).attr.disabled !== undefined;
  aperta = true; N.aggiorna(); disegna(); await p.quieto(150); righe()[1].gesto("click"); await p.quieto(50); assert.match(testo(), /1 selezionata/); assert.equal(lista().attr["aria-activedescendant"], righe()[1].attr.id ?? righe()[1].id);
  piano = [voce(1, "Riso", 1, 80), { ...voce(2, "Altro", 5, 60), date: sposta(oggi, 1) }]; N.aggiorna(); await p.quieto(200);
  assert.doesNotMatch(testo(), /selezionata/); assert.ok(fermo("Registra fra i pasti")); assert.ok(fermo("Sostituisci…")); assert.equal(lista().attr["aria-activedescendant"], undefined);
});
test("mentre arriva un'altra settimana le righe di prima non si toccano; una conferma conta le voci della sua settimana", async () => {
  const { nav } = await import("../../ui/nav.js"), righe = () => p.radice.tutti.filter((x) => x.attr?.role === "option"), fermo = (n) => tasto(n).disabled === true || tasto(n).attr.disabled !== undefined, avanti = () => p.radice.tutti.find((x) => x.attr?.["aria-label"] === "Settimana successiva");
  const qui = sposta(oggi, 35); nav.settimana = 5;   // una settimana che le altre prove non hanno già letto
  let arriva; attesa = (a) => (a.date === qui ? null : new Promise((f) => { arriva = f; })); aperta = true; N.aggiorna(); disegna(); await p.quieto(150); righe()[0].gesto("click"); await p.quieto(50); assert.ok(!fermo("Registra fra i pasti"));
  avanti().gesto("click"); await p.quieto(100); assert.ok(righe().length, "si vedono ancora le righe di prima"); righe()[0].gesto("click"); righe()[0].gesto("dblclick"); righe()[0].gesto("contextmenu", { clientX: 1, clientY: 1 }); await p.quieto(50);
  assert.ok(fermo("Registra fra i pasti")); assert.ok(fermo("Sostituisci…")); assert.doesNotMatch(testo(), /Sostituisci l'alimento/); assert.equal(registrati.length, 0);
  arriva(); await p.quieto(150); righe()[0].gesto("click"); await p.quieto(50); assert.ok(!fermo("Registra fra i pasti")); attesa = null; nav.settimana = 0;
});
test("se la voce che esce passa a un altro pasto, o è un'altra riga uguale, si chiede di nuovo e si dice quale pasto", async () => {
  piano = [voce(1, "Riso", 1, 80, "Pranzo"), voce(2, "Riso", 1, 80)]; pranzo = [nel(2, "Pane", 50)]; aperta = true; N.aggiorna(); disegna(); await p.quieto(150);
  const righe = p.radice.tutti.filter((x) => x.attr?.role === "option"); righe[0].gesto("click"); await p.quieto(50); righe[1].gesto("click", { ctrlKey: true }); await p.quieto(50); await premi("Registra fra i pasti"); assert.match(testo(), /Pane 50 g \([^)]*, Pranzo\)/);
  diario = pranzo; pranzo = []; await premi("Registra e togli"); assert.equal(registrati.length, 0); assert.match(testo(), /Pane 50 g \([^)]*, Cena\)/); diario = [{ ...diario[0], id: 99 }]; await premi("Registra e togli"); assert.equal(registrati.length, 0); await premi("Registra e togli"); assert.equal(registrati.length, 2);
});
test("Maiusc e frecce allargano e restringono la scelta dalla riga di partenza, anche dopo Maiusc+clic", async () => {
  globalThis.requestAnimationFrame ??= (f) => setTimeout(f, 0); piano = [1, 2, 3, 4].map((i) => voce(i, "Riso " + i, 1, 80)); aperta = true; N.aggiorna(); disegna(); await p.quieto(150);
  const righe = () => p.radice.tutti.filter((x) => x.attr?.role === "option"), scelte = () => righe().map((x, i) => (String(x.attr["aria-selected"]) === "true" ? i + 1 : 0)).filter(Boolean).join(), premuto = async (key, shiftKey = true) => { p.radice.tutti.find((x) => x.attr?.role === "listbox").gesto("keydown", { key, shiftKey }); await p.quieto(50); };
  righe()[1].gesto("click"); await p.quieto(50); await premuto("ArrowDown"); await premuto("ArrowDown"); assert.equal(scelte(), "2,3,4"); await premuto("ArrowUp"); assert.equal(scelte(), "2,3"); await premuto("ArrowUp"); await premuto("ArrowUp"); assert.equal(scelte(), "1,2");
  righe()[3].gesto("click", { shiftKey: true }); await p.quieto(50); assert.equal(scelte(), "2,3,4"); await premuto("ArrowUp"); assert.equal(scelte(), "2,3"); await premuto("ArrowDown", false); assert.equal(scelte(), "4"); await premuto("ArrowUp"); assert.equal(scelte(), "3,4");
});
