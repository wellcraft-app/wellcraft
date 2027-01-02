// Uno ZIP di documenti (ui/viste/documenti-coda.js), letto a pezzi: limiti, impronta, file rovinati. Contenuti inventati.
import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { deflateRawSync } from "node:zlib";
import { pagina } from "./dom-finto.mjs";
const p = pagina({}), pezzi = [], messi = []; let zip, prima = 0;
const PEZZO = 41_000_000, sbagliato = () => { throw { code: "file", message: "Il file finisce prima." }; };
// Come files::read_piece. `prima`: byte vuoti davanti, per uno ZIP enorme che non si tiene in memoria.
const leggi = ({ da, lungo }) => { pezzi.push(lungo); if (lungo > PEZZO || da + lungo > prima + zip.length) sbagliato(); const b = Buffer.alloc(lungo); if (da + lungo > prima) zip.copy(b, Math.max(0, prima - da), Math.max(0, da - prima), da + lungo - prima); return b.toString("base64"); };
window.__TAURI__ = { core: { invoke: async (nome, a) => {
  if (nome === "leggi_pezzo") return leggi(a); if (nome === "aggiungi_documento") { messi.push([a.nome, Buffer.from(a.base64, "base64").toString()]); return { file: "x" + messi.length + ".txt", tipo: "text" }; }
  return nome === "chiama" ? { ok: true, data: a.cmd === "labs.queue.list" ? [] : {} } : null;
} }, event: { listen: async () => () => {} } };
const { coda, impronta } = await import("../../ui/viste/documenti-coda.js");
/** Uno ZIP piccolo. `segno` e `dice` cambiano l'impronta e la misura dichiarate. */
function fai(voci) {
  const corpi = [], elenco = []; let da = prima;
  for (const { nome, testo, come = 8, segno, dice, bandiere = 0 } of voci) {
    const b = Buffer.from(testo), c = come ? deflateRawSync(b) : b, n = Buffer.from(nome), h = Buffer.alloc(30), e = Buffer.alloc(46);
    h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(come, 8); h.writeUInt16LE(n.length, 26);
    e.writeUInt32LE(0x02014b50, 0); e.writeUInt16LE(bandiere, 8); e.writeUInt16LE(come, 10); e.writeUInt32LE(segno ?? impronta(b), 16); e.writeUInt32LE(c.length, 20); e.writeUInt32LE(dice ?? b.length, 24); e.writeUInt16LE(n.length, 28); e.writeUInt32LE(da, 42);
    corpi.push(h, n, c); elenco.push(e, n); da += 30 + n.length + c.length;
  }
  const d = Buffer.concat(elenco), f = Buffer.alloc(22); f.writeUInt32LE(0x06054b50, 0); f.writeUInt16LE(voci.length, 10); f.writeUInt32LE(d.length, 12); f.writeUInt32LE(da, 16);
  return Buffer.concat([...corpi, d, f]);
}
const prendi = async (byte = prima + zip.length) => { await coda.prendi([{ nome: "Referti.zip", percorso: "C:/Referti.zip", byte }], "training"); return coda.rifiutati; };
beforeEach(() => { prima = 0; pezzi.length = messi.length = 0; });

test("l'impronta è quella degli ZIP", () => { assert.equal(impronta(Buffer.from("123456789")), 0xcbf43926); assert.equal(impronta(Buffer.alloc(0)), 0); });
test("i file compressi e quelli interi entrano", async () => {
  zip = fai([{ nome: "a/uno.txt", testo: "ciao ".repeat(50) }, { nome: "due.txt", testo: "intero", come: 0 }, { nome: "no.exe", testo: "x" }]);
  assert.deepEqual(await prendi(), []); assert.deepEqual(messi, [["uno.txt", "ciao ".repeat(50)], ["due.txt", "intero"]]);
});
test("un file con l'impronta sbagliata è rovinato, gli altri entrano", async () => {
  zip = fai([{ nome: "rotto.txt", testo: "cambiato", come: 0, segno: 7 }, { nome: "stretto.txt", testo: "cambiato", segno: 7 }, { nome: "gonfio.txt", testo: "abcdef", dice: 3 }, { nome: "buono.txt", testo: "buono" }]);
  const no = await prendi(); assert.equal(no.length, 3); for (const t of no) assert.match(t, /dentro lo ZIP, è rovinato|inside the ZIP, is damaged/); assert.deepEqual(messi, [["buono.txt", "buono"]]);
});
test("uno ZIP di 450 MB si legge a pezzi; oltre 500 MB si dice che è troppo grande", async () => {
  prima = 450_000_000; zip = fai([{ nome: "uno.txt", testo: "in fondo" }]); assert.deepEqual(await prendi(), []); assert.deepEqual(messi, [["uno.txt", "in fondo"]]); assert.ok(Math.max(...pezzi) < 100_000);
  pezzi.length = 0; const [t] = await prendi(500_000_001); assert.match(t, /è troppo grande\.|is too large\./); assert.equal(pezzi.length, 0);
});
test("i nomi accentati si leggono, che siano in UTF-8 o con i caratteri del DOS", async () => {
  const dos = Buffer.from([0x41, 0x74, 0x74, 0x69, 0x76, 0x69, 0x74, 0x85, 0x20, 0x8a, 0x2e, 0x74, 0x78, 0x74]); zip = fai([{ nome: dos, testo: "a" }, { nome: "Perché.txt", testo: "b", bandiere: 0x800 }, { nome: "Più.txt", testo: "c" }]);
  assert.deepEqual(await prendi(), []); assert.deepEqual(messi.map((m) => m[0]), ["Attività è.txt", "Perché.txt", "Più.txt"]);
});
test("uno ZIP tagliato non si apre", async () => { zip = fai([{ nome: "uno.txt", testo: "ciao" }]).subarray(0, -30); const no = await prendi(); assert.equal(no.length, 1); assert.match(no[0], /non si apre|doesn’t open/); assert.equal(messi.length, 0); });
test("i limiti sono quelli del ponte e del Mac", () => {
  const n = (t, r) => +t.match(r)[1].replaceAll("_", ""), qui = readFileSync(new URL("../../ui/viste/documenti-coda.js", import.meta.url), "utf8"), ponte = readFileSync(new URL("../../ponte/src/files.rs", import.meta.url), "utf8"), mac = readFileSync(new URL("../../../mac/App/ZipReader.swift", import.meta.url), "utf8");
  assert.equal(n(qui, /INTERO = ([\d_]+)/), n(ponte, /ZIP: u64 = ([\d_]+)/)); assert.equal(n(qui, /INTERO = ([\d_]+)/), n(mac, /whole = ([\d_]+)/)); assert.equal(n(qui, /TANTO = ([\d_]+)/), n(mac, /total = ([\d_]+)/)); assert.equal(n(qui, /MOLTI = ([\d_]+)/), n(mac, /most = ([\d_]+)/));
});
