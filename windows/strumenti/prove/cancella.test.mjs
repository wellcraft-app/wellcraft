// La prova di «Cancella tutto» (strumenti/sistema.mjs, prova-sistema.ps1) non può toccare un archivio vero. Il programma qui è finto: tiene il conto di ciò che gli arriva.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const leggi = (n) => readFileSync(new URL("../" + n, import.meta.url), "utf8");
/** Una porta di controllo finta, con quei farmaci nell'archivio. → { esce, chiamate, visite } */
async function prova(farmaci, ambiente) {
  const chiamate = []; let visite = 0;
  const server = createServer((q, r) => { visite++; r.end(JSON.stringify([{ type: "page", url: "http://tauri.localhost/", webSocketDebuggerUrl: `ws://127.0.0.1:${server.address().port}/w` }])); });
  server.on("upgrade", (q, filo) => {
    filo.on("error", () => {}); filo.write(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${createHash("sha1").update(q.headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64")}\r\n\r\n`);
    filo.on("data", (b) => {
      if ((b[0] & 15) !== 1) return; let n = b[1] & 127, i = 2; if (n === 126) { n = b.readUInt16BE(2); i = 4; } const m = b.subarray(i, i + 4), t = Buffer.from(b.subarray(i + 4, i + 4 + n)).map((x, k) => x ^ m[k % 4]), { id, params } = JSON.parse(t.toString());
      chiamate.push(params.expression ?? ""); const r = Buffer.from(JSON.stringify({ id, result: { result: { value: /medicines\.list/.test(params.expression) ? { ok: true, data: farmaci } : null } } }));
      filo.write(Buffer.concat([r.length < 126 ? Buffer.from([129, r.length]) : Buffer.from([129, 126, r.length >> 8, r.length & 255]), r]));
    });
  });
  await new Promise((f) => server.listen(0, "127.0.0.1", f));
  const { GITHUB_ACTIONS, WC_ARCHIVIO_PROVA, ...resto } = process.env, p = spawn(process.execPath, [fileURLToPath(new URL("../sistema.mjs", import.meta.url)), String(server.address().port), "cancella"], { env: { ...resto, ...ambiente } });
  const esce = await new Promise((f) => p.on("exit", f)); server.closeAllConnections(); server.close(); return { esce, visite, cancella: chiamate.some((x) => /archivio\.cancella/.test(x)) };
}
const nostro = [{ name: "Farmaco inventato" }];

test("fuori da GitHub, senza un archivio nato dalla prova, non si collega nemmeno", async () => assert.deepEqual(await prova(nostro, {}), { esce: 1, visite: 0, cancella: false }));
test("con dati che non sono della prova, o senza i suoi, non cancella", async () => {
  for (const f of [[], [{ name: "Altro" }], [...nostro, { name: "Altro" }]]) for (const a of [{ GITHUB_ACTIONS: "true" }, { WC_ARCHIVIO_PROVA: "x" }]) { const r = await prova(f, a); assert.equal(r.esce, 1); assert.equal(r.cancella, false); }
});
test("sull'archivio della prova e su GitHub cancella", async () => { for (const a of [{ GITHUB_ACTIONS: "true" }, { WC_ARCHIVIO_PROVA: "x" }]) { const r = await prova(nostro, a); assert.deepEqual([r.esce, r.cancella], [0, true]); } });
test("negli script il controllo viene prima di ogni scrittura", () => {
  for (const [n, prima] of [["prova-sistema.ps1", ["$env:WC_ARCHIVIO_PROVA = $mio", "New-Item", "Copy-Item", "Set-Content", "WriteAllText", "Pagina 9"]], ["prova-app.ps1", ["$env:WC_ARCHIVIO_PROVA = $dati", "Start-Process", "Set-Content", "Passo 'prima'", "Sistema\n"]]]) {
    const t = leggi(n), dove = t.indexOf(prima[0]); assert.ok(dove > 0, n); for (const x of prima.slice(1)) assert.ok(t.indexOf(x) > dove, `${n}: ${x}`);
  }
  assert.ok(/^[\x00-\x7f]*$/.test(leggi("prova-sistema.ps1")), "la 5.1 vuole solo ASCII");
});
test("negli script si guarda anche se ci sono foto o documenti senza archivio, e i percorsi reggono gli spazi", () => {
  for (const [n, d] of [["prova-sistema.ps1", "$mio"], ["prova-app.ps1", "$dati"]]) { const t = leggi(n), dove = t.indexOf(`if (Occupata ${d}) { throw`); assert.ok(dove > t.indexOf("function Occupata"), n); assert.ok(dove < t.indexOf(`$env:WC_ARCHIVIO_PROVA = ${d}`), n); for (const x of ["Foto", "Salute", "Documenti", "Copie", "Conversazioni"]) assert.ok(t.slice(t.indexOf("function Occupata"), dove).includes(`'${x}'`), x); }
  assert.ok(leggi("prova-sistema.ps1").includes('-ArgumentList "`"$qui\\sistema.mjs`"",'));
});
