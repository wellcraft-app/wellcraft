// «1 food», non «1 foods»: la parola segue il numero che la precede, nelle due lingue.
import test from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";

pagina({});
const in_ = async (codice) => { globalThis.location.search = "?lingua=" + codice; const l = await import("../../ui/lingua.js?" + codice); await l.caricaLingua(); return l; };
const en = await in_("en"), it = await in_("it");

test("un conteggio di uno è al singolare", () => {
  assert.equal(en.f("%lld alimenti · %@ kcal", 1, "520"), "1 food · 520 kcal");
  assert.equal(en.f("%lld alimenti · %@ kcal", 2, "520"), "2 foods · 520 kcal");
  assert.equal(en.f("%lld alimenti · %@ kcal", 0, "0"), "0 foods · 0 kcal");
  assert.equal(it.f("%lld alimenti · %@ kcal", 1, "520"), "1 alimento · 520 kcal");
  assert.equal(it.f("%lld alimenti · %@ kcal", 3, "520"), "3 alimenti · 520 kcal");
});
test("due conteggi nella stessa frase: ognuno segue il suo numero", () => {
  assert.equal(en.f("Importate %lld serie in %lld sedute.", 5, 1), "Imported 5 sets in 1 workout.");
  assert.equal(en.f("Importate %lld serie in %lld sedute.", 1, 2), "Imported 1 set in 2 workouts.");
  assert.equal(it.f("Restano %lld minuti e %lld secondi", 1, 20), "Resta 1 minuto e 20 secondi");
  assert.equal(it.f("Restano %lld minuti e %lld secondi", 2, 1), "Restano 2 minuti e 1 secondo");
});
test("un numero già scritto come testo vale; un intervallo resta plurale", () => {
  assert.equal(en.f("%@ kg × %@ rip.", "1", "8–10"), "1 kg × 8–10 reps");
  assert.equal(en.f("%@ kg × %@ rip.", "60", "1"), "60 kg × 1 rep");
  assert.equal(en.f("%@ porzioni", "1,5"), "1,5 servings");
});
test("i segni non arrivano mai sullo schermo, e il plurale resta quello del catalogo", async () => {
  const w = (await import("../../ui/lingue/windows.js")).default, cat = { en: (await import("../../ui/lingue/en.js")).default, it: (await import("../../ui/lingue/it.js")).default };
  let quanti = 0;
  for (const [codice, l] of [["en", en], ["it", it]]) for (const [k, v] of Object.entries({ ...cat[codice], ...w[codice] })) {
    // Il catalogo può dare le due frasi intere: una per il singolare e una per il plurale.
    if (typeof v !== "string") { quanti++; const g = v.other.match(/%(lld|@)/g) ?? [], n = g.map((x) => (x === "%lld" ? 1 : "1")); assert.equal(l.f(k, ...n), v.one.replace(/%(lld|@)/g, "1"), k); continue; }
    if ( !/\[[^[\]|]*\|/.test(v)) continue;
    quanti++; const n = (v.match(/%(lld|@)/g) ?? []).length;
    for (const x of [1, 2]) assert.doesNotMatch(l.f(k, ...Array(n).fill(x)), /[[\]|]/, k);
    const prima = cat[codice][k] ?? k; if (/\[[^[\]|]*\|/.test(prima)) continue;
    if (!/Mac/.test(prima) && !/porz\./.test(k)) assert.equal(l.f(k, ...Array(n).fill(2)), prima.replace(/%(lld|@)/g, "2"), k);
  }
  assert.ok(quanti > 100, String(quanti));
});
test("la guida dice dove arrivano gli avvisi: questo PC o il telefono, non «iPhone»", () => {
  const k = "Gli avvisi di allenamento e pasti arrivano sul telefono collegato, non su questo Mac. Quelli del Diario arrivano dove li accendi.";
  assert.match(en.s(k), /on your connected phone, not on this PC\./); assert.match(it.s(k), /sul telefono collegato, non su questo PC\./);
});
