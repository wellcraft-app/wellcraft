// Credenza (ui/viste/nutrizione-credenza.js): si conferma ciò che si vede, e niente di ciò che si scrive o che arriva dopo si perde.
import { test, beforeEach, after } from "node:test";
import assert from "node:assert/strict";
import { pagina, statoFinto, lento } from "./dom-finto.mjs";

let riso = 500, attesa = 0, lettura = 0, rotta = false, rifiuta = false, aggiunti = [], porzioni = 1;
const p = pagina({ ...statoFinto(), "pantry.list": () => { if (rotta) throw new Error("Archivio occupato"); return { items: riso > 0 ? [{ id: 1, ids: [1], name: "Riso", place: "Dispensa", unit: "g", qty: riso }] : [] }; }, "pantry.adjust": async (a) => { const q = a.set ?? riso + a.delta; await lento(attesa); riso = q; return {}; },
  "pantry.parse": async ({ text }) => { await lento(lettura); return { items: text.split("\n").map((t) => ({ name: "Riso", raw: t, qty: parseFloat(t), unit: "g", place: "Dispensa", issues: [] })) }; }, "pantry.add_text": ({ text }) => { if (rifiuta) throw new Error("disco pieno"); aggiunti.push(text); return {}; }, "trash.forget": () => ({}), "pantry.shopping": () => ({ items: [], recipes: [{ id: 5, servings: porzioni }] }), "nutrition.recipes.list": () => [{ id: 5, name: "Zuppa inventata" }], "nutrition.shopping.set_recipe": async (a) => { await lento(60); if (rifiuta) throw new Error("disco pieno"); porzioni = a.servings; return {}; } });
Object.assign(globalThis, { innerWidth: 1280, innerHeight: 800 }); globalThis.ResizeObserver ??= class { observe() {} unobserve() {} disconnect() {} }; document.getElementById ??= () => null;
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { Credenza, Spesa } = await import("../../ui/viste/nutrizione-credenza.js"), { BarraAnnulla, chiudi } = await import("../../ui/annulla.js");
let aperta = false; const disegna = () => aperta && render(html`<div><${Credenza} /><${BarraAnnulla} /></div>`, p.radice); N.alDisegno(disegna);
const tasto = (t) => p.radice.tutti.find((x) => x.nodeName === "button" && x.textContent.trim() === t), fermo = (x) => x.disabled === true || x.attr.disabled !== undefined, campo = () => p.trova("Quantità"), annulla = async () => { p.radice.tutti.find((x) => (x.attr?.class ?? x.className) === "annulla").tutti.find((x) => x.nodeName === "button").gesto("click"); await p.quieto(150); };
const sceglie = async () => { p.radice.tutti.find((x) => x.attr?.role === "option").gesto("click"); await p.quieto(100); assert.ok(campo(), "si vede la quantità"); };
beforeEach(async () => { await chiudi(); aperta = false; render(null, p.radice); riso = 500; attesa = lettura = 0; rotta = false; aggiunti = []; N.stato.errore = null; N.aggiorna(); aperta = true; disegna(); await p.quieto(150); });
after(async () => { await chiudi(); aperta = false; render(null, p.radice); });

test("finché non arriva la lettura del testo nuovo non si conferma; poi si vede e parte quello", async () => {
  tasto("Aggiungi alla credenza").gesto("click"); await p.quieto(100); const t = () => p.trova("Alimenti da aggiungere"), va = () => tasto("Aggiungi 1 alimento"); t().scrive("500 g riso"); await p.quieto(300); assert.ok(!fermo(va())); assert.match(p.radice.textContent, /500 g/);
  lettura = 250; t().scrive("900 g riso"); await p.quieto(220); assert.ok(fermo(va()), "si vede ancora 500"); va().gesto("click"); await p.quieto(300); assert.deepEqual(aggiunti.filter((x) => x !== "900 g riso"), []); assert.ok(!fermo(va())); assert.match(p.radice.textContent, /900 g/);
});
test("la quantità scritta mentre si salva resta; se no segue l'archivio", async () => {
  await sceglie(); attesa = 120; campo().scrive("600"); await p.quieto(20); tasto("Salva").gesto("click"); await p.quieto(30); campo().scrive("750"); await p.quieto(300); assert.equal(riso, 600); assert.equal(campo().value, "750"); assert.ok(tasto("Salva"));
  attesa = 0; tasto("Salva").gesto("click"); await p.quieto(150); assert.equal(riso, 750); assert.ok(!tasto("Salva")); riso = 40; N.aggiorna(); await p.quieto(150); assert.equal(campo().value, "40");
});
test("«È finito» e «Annulla»: torna quella di prima solo se intanto non ne è entrata altra", async () => {
  await sceglie(); tasto("È finito").gesto("click"); await p.quieto(150); assert.equal(riso, 0); await annulla(); assert.equal(riso, 500); N.aggiorna(); await p.quieto(150);
  await sceglie(); tasto("È finito").gesto("click"); await p.quieto(150); riso = 1000; await annulla(); assert.equal(riso, 1000); assert.match(N.stato.errore?.message ?? "", /resta quella nuova/);
});
test("se la quantità non si legge, «È finito» non la azzera", async () => { await sceglie(); rotta = true; tasto("È finito").gesto("click"); await p.quieto(150); assert.equal(riso, 500); assert.ok(N.stato.errore); });
test("un doppio clic su «Aggiungi» registra una volta sola; se non riesce si riprova", async () => {
  tasto("Aggiungi alla credenza").gesto("click"); await p.quieto(100); const c = p.trova("Alimenti da aggiungere"), va = () => tasto("Aggiungi 1 alimento"); c.scrive("500 g riso"); await p.quieto(300); rifiuta = true; va().gesto("click"); await p.quieto(150); assert.deepEqual(aggiunti, []);
  rifiuta = false; const b = va(); b.gesto("click"); b.gesto("click"); await p.quieto(200); assert.deepEqual(aggiunti, ["500 g riso"]);
});
test("due clic rapidi su «Più porzioni» ne aggiungono due; se non riesce si riparte da quelle vere", async () => {
  aperta = false; render(html`<${Spesa} />`, p.radice); N.alDisegno(() => !aperta && render(html`<${Spesa} />`, p.radice)); await p.quieto(200); const piu = () => p.trova("Più porzioni di Zuppa inventata"), meno = () => p.trova("Meno porzioni di Zuppa inventata");
  piu().gesto("click"); piu().gesto("click"); await p.quieto(300); assert.equal(porzioni, 3); piu().gesto("click"); meno().gesto("click"); meno().gesto("click"); await p.quieto(700); assert.equal(porzioni, 2);
  rifiuta = true; piu().gesto("click"); await p.quieto(200); rifiuta = false; piu().gesto("click"); await p.quieto(200); assert.equal(porzioni, 3); render(null, p.radice); aperta = true;
});
