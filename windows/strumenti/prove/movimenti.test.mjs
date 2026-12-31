// I tempi e le molle di ui/movimento.js sono quelli scritti nel codice Swift della Desk: se da una parte cambia un valore, questa prova lo dice.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const leggi = (p) => readFileSync(new URL("../../../" + p, import.meta.url), "utf8");
const desk = leggi("mac/App/DeskMotion.swift"), apre = leggi("mac/App/DeskUnfold.swift"), craft = leggi("apple/App/DesignSystem.swift"), disegno = leggi("apple/App/DrawIn.swift"), qui = leggi("windows/ui/movimento.js");
const numeri = (testo, re) => { const m = testo.match(re); assert.ok(m, "non trovato nel codice: " + re); return m.slice(1).map(Number); };
const molla = (k) => numeri(qui, new RegExp(`\\b${k}: \\[([\\d.]+), ([\\d.]+)\\]`)), curva = (k) => numeri(qui, new RegExp(`\\b${k}: \\[([\\d.]+), (?:ESCE|ENTRA_ESCE)\\]`));

test("le molle della Desk", () => {
  for (const k of ["page", "sheet", "pop"]) assert.deepEqual(molla(k), numeri(desk, new RegExp(`static var ${k}: Animation\\? \\{ spring\\(([\\d.]+), ([\\d.]+)\\)`)), k);
  for (const k of ["room", "reflow", "unfold"]) assert.deepEqual(molla(k), molla("sheet"), k);
});
test("le molle comuni con l'iPhone", () => {
  for (const k of ["tap", "section", "content", "number"]) assert.deepEqual(molla(k), numeri(craft, new RegExp(`case \\.${k}: return \\.spring\\(response: ([\\d.]+), dampingFraction: ([\\d.]+)\\)`)), k);
  assert.deepEqual(curva("fade"), numeri(craft, /case \.fade: return \.easeOut\(duration: ([\d.]+)\)/));
});
test("le durate", () => {
  const [calmo, swap] = numeri(desk, /static var swap:.*calm \? ([\d.]+) : ([\d.]+)/); assert.equal(calmo, 0.15); assert.deepEqual(curva("swap"), [swap]);
  assert.deepEqual(curva("slide"), numeri(desk, /slideTime = ([\d.]+)/));
  const [a, c] = numeri(apre, /opening \? ([\d.]+) : ([\d.]+)/); assert.deepEqual([...curva("apre"), ...curva("chiude")], [a, c]);
  const [e, , v] = numeri(desk, /easeOut\(duration: ([\d.]+) \* slow\)\.delay\(([\d.]+) \* slow\)\), removal: \.opacity\.animation\(\.easeOut\(duration: ([\d.]+)/); assert.deepEqual([...curva("turnEntra"), ...curva("turnEsce")], [e, v]);
  assert.deepEqual(curva("disegno"), numeri(disegno, /\.easeOut\(duration: ([\d.]+)\)/));
});
