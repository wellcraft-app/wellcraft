// Le regole di ui/nucleo.js senza browser: giorno nuovo, modifiche esterne, cambio di minuto, ordine delle scritture.
//   node --test "windows/strumenti/prove/*.test.mjs"
import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

mock.timers.enable({ apis: ["Date"], now: new Date(2026, 11, 4, 23, 59, 20) });
globalThis.window = globalThis; globalThis.location = { search: "" };
let versione = 7, finite = [], ritarda = () => 0, acqua = { "2026-12-04": 500 };
globalThis.fetch = async (_, { body }) => {
  const { cmd, args } = JSON.parse(body);
  const attesa = ritarda(cmd, args); if (attesa) await new Promise((f) => setTimeout(f, attesa));
  finite.push({ cmd, args });
  const data = cmd === "system.data_version" ? { version: versione } : cmd === "nutrition.water.day" ? { ml: acqua[args.date] ?? 0 } : cmd === "nutrition.water.add" ? ((acqua[args.date] = (acqua[args.date] ?? 0) + args.ml), {}) : { ora: args.now ?? null };
  return { json: async () => (cmd === "rotto" ? { ok: false, error: { code: "store", message: "x" } } : { ok: true, data }) };
};
const N = await import("../../ui/nucleo.js"), { oggi, adesso } = await import("../../ui/formati.js");
const quieto = () => new Promise((f) => setTimeout(f, 30));

// Una pagina minima: si ridisegna quando il nucleo avvisa, e il suo comando tiene la data dell'ultimo disegno, come fanno le viste.
let mostrato, giornata, piu;
const disegna = () => { const giorno = oggi(); mostrato = N.get("nutrition.water.day", { date: giorno })?.ml; giornata = N.get("today.day", { date: giorno, now: adesso() }); piu = () => N.scrivi("nutrition.water.add", { date: giorno, ml: 250 }); };
N.alDisegno(disegna);

test("una modifica arrivata fra il primo disegno e il primo controllo si vede", async () => {
  await N.controllaCambi();          // avvio.js: prima di disegnare
  disegna(); await quieto(); assert.equal(mostrato, 500);
  acqua["2026-12-04"] = 900; versione++;   // un altro programma scrive
  await N.controllaCambi(); await quieto();
  assert.equal(mostrato, 900);
});
test("una modifica esterna subito dopo una propria scrittura si vede", async () => {
  await piu(); acqua["2026-12-04"] = 100; versione++;
  await quieto(); await N.controllaCambi(); await quieto();
  assert.equal(mostrato, 100);
});
test("al cambio di minuto il dato di prima resta mentre si rilegge", async () => {
  assert.equal(giornata.ora, "23:59");
  mock.timers.setTime(new Date(2026, 11, 4, 23, 59, 50).getTime()); disegna(); assert.ok(giornata);
  ritarda = (c) => (c === "today.day" ? 40 : 0);
  mock.timers.setTime(new Date(2026, 11, 4, 23, 58, 0).getTime());   // un altro minuto dello stesso giorno
  disegna(); assert.ok(giornata, "il riquadro non torna vuoto");
  await new Promise((f) => setTimeout(f, 80)); disegna(); assert.equal(giornata.ora, "23:58"); ritarda = () => 0;
});
test("dopo mezzanotte il primo gesto scrive su oggi, non su ieri", async () => {
  mock.timers.setTime(new Date(2026, 11, 5, 0, 0, 5).getTime());
  const ieri = acqua["2026-12-04"];
  N.controllaGiorno();               // il tocco, prima che arrivi al comando
  await null; await null; await piu(); await quieto();
  assert.equal(acqua["2026-12-04"], ieri); assert.equal(acqua["2026-12-05"], 250); assert.equal(mostrato, 250);
});
test("il giro periodico passa al giorno nuovo da solo", async () => {
  mock.timers.setTime(new Date(2026, 11, 6, 0, 0, 5).getTime());
  await N.controllaCambi(); await quieto(); assert.equal(mostrato, 0);
});
test("due scritture ravvicinate arrivano nell'ordine dei gesti", async () => {
  finite = []; ritarda = (_, a) => (a.v === 1 ? 40 : 0);
  await Promise.all([N.prova("settings.set", { v: 1 }), N.prova("settings.set", { v: 2 })]); ritarda = () => 0;
  assert.deepEqual(finite.filter((c) => c.cmd === "settings.set").map((c) => c.args.v), [1, 2]);
});
test("un errore di lettura si distingue da «niente»", async () => {
  N.get("rotto"); await quieto(); assert.equal(N.erroreDi("rotto").code, "store");
});
test("all'avvio la versione si legge prima di ogni altro dato", () => {
  const t = readFileSync(new URL("../../ui/avvio.js", import.meta.url), "utf8"), v = t.indexOf("await controllaCambi()");
  assert.ok(v > 0 && v < t.indexOf("leggi(\"") && v < t.indexOf("render("));
});
test("una cancellazione interrotta si finisce prima di leggere e di disegnare", () => {
  const t = readFileSync(new URL("../../ui/avvio.js", import.meta.url), "utf8"), v = t.indexOf("await ripulisci()");
  assert.ok(v > t.indexOf("sistema(\"apertura\")") && v < t.indexOf("leggi(\"") && v < t.indexOf("render("));
});
test("al cambio di minuto la finestra ferma si ridisegna da sola", async () => {
  mock.timers.setTime(new Date(2026, 11, 6, 9, 41, 0).getTime()); await N.controllaCambi(); await quieto(); assert.equal(giornata.ora, "09:41");
  mock.timers.setTime(new Date(2026, 11, 6, 9, 42, 0).getTime()); await N.controllaCambi(); await quieto(); assert.equal(giornata.ora, "09:42");
});
test("due finestre dello stesso programma vedono l'una le scritture dell'altra", async () => {
  // Come app/src/main.rs: una sola connessione (la versione non cambia) e l'evento «dati» dopo ogni scrittura riuscita.
  let valore = 1; const ascolta = [], inviati = [];
  globalThis.__TAURI__ = { core: { invoke: async (_, { cmd, args, da }) => { if (cmd === "settings.set") valore = args.value; if (da) { inviati.push(cmd); for (const x of ascolta) x(da); } return { ok: true, data: cmd === "system.data_version" ? { version: 1 } : { value: valore } }; } } };
  const [a, b] = await Promise.all(["a", "b"].map((x) => import("../../ui/nucleo.js?" + x))); delete globalThis.__TAURI__;
  const visto = {}, giri = { a: 0, b: 0 }, viste = (N, k) => { const d = () => { visto[k] = N.get("settings.get", { key: "x" })?.value; }; N.alDisegno(d); N.alCambio(() => giri[k]++); d(); ascolta.push((da) => N.daFuori(da)); };
  viste(a, "a"); viste(b, "b"); await quieto(); assert.deepEqual(visto, { a: 1, b: 1 });
  await a.prova("settings.set", { key: "x", value: 2 }); await quieto();
  assert.deepEqual(visto, { a: 2, b: 2 }); assert.deepEqual(giri, { a: 1, b: 1 }, "chi scrive non rilegge due volte"); assert.deepEqual(inviati, ["settings.set"], "le letture non avvisano nessuno");
});
test("una rilettura più lenta di un quarto di secondo ridisegna quando arriva", async () => {
  disegna(); await quieto(); const prima = mostrato;
  ritarda = (c) => (c === "nutrition.water.day" ? 400 : 0);
  await piu(); await new Promise((f) => setTimeout(f, 500)); ritarda = () => 0;
  assert.equal(mostrato, prima + 250);
});
test("la lingua dell'app va al nucleo dove si leggono quantità scritte a mano, e solo lì", async () => {
  const N = await import("../../ui/nucleo.js"), { lingua } = await import("../../ui/lingua.js"); finite.length = 0;
  const con = ["pantry.parse", "pantry.add_text", "pantry.from_shopping", "nutrition.diary.parse_text", "privacy.get"], senza = ["pantry.list", "pantry.parse_altro", "nutrition.diary.add"];
  for (const cmd of [...con, ...senza]) await N.calcola(cmd, { text: "1.500 g farro" });
  const visti = (l) => l.map((cmd) => finite.find((x) => x.cmd === cmd).args.lang); assert.deepEqual(visti(con), con.map(() => lingua)); assert.deepEqual(visti(senza), senza.map(() => undefined));
  await N.calcola("pantry.parse", { text: "x", lang: "en" }); assert.equal(finite.at(-1).args.lang, "en");
});
