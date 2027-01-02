// Ciò che non si è letto non si salva (voce rapida), gli obiettivi fuori dai limiti, il referto sostituito.
import { test, beforeEach, mock } from "node:test";
import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let rotta = false, profilo = null, obiettivi = () => ({ date_from: "2026-12-01", kcal: 2000, protein: 120, carbs: 220, fat: 60 }); const nativi = [], documento = { id: 3, title: "Referto inventato", kind: "Referto", date: "2026-12-04", file_path: "vecchio.pdf" };
const risponde = { "system.data_version": () => ({ version: 1 }), "settings.all": () => ({}), "nutrition.diary.quick_get": () => { if (rotta) throw new Error("Archivio occupato"); return { id: 7, meal: "Cena", label: "Pizza", kcal: 800, protein: 30, carbs: 90, fat: 25 }; },
  "nutrition.goals.get": () => obiettivi(), "nutrition.profile.get": () => { if (rotta) throw new Error("Archivio occupato"); return profilo; }, "health.documents.get": () => documento, "health.documents.save": () => ({ id: 3 }) };
const p = pagina(risponde);
window.__TAURI__ = { core: { invoke: async (nome, a) => { if (nome !== "chiama") { nativi.push([nome, a]); return nome === "elenca_file" ? ["Salute/Documenti/vecchio.pdf"] : nome === "aggiungi_documento" ? { file: "nuovo.pdf", tipo: "pdf" } : []; } p.chiamate.push({ cmd: a.cmd, args: a.args }); try { return { ok: true, data: (await risponde[a.cmd]?.(a.args)) ?? null }; } catch (e) { return { ok: false, error: { code: "store", message: e.message } }; } } }, event: { listen: async () => () => {} } };
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { VoceRapida } = await import("../../ui/viste/nutrizione-pasti.js"), { Obiettivi } = await import("../../ui/viste/nutrizione-obiettivi.js"), { ModuloDocumento, ModuloVisita, ModuloScadenza, alleNove, muto } = await import("../../ui/viste/salute-moduli.js");
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { vista = v; disegna(); await p.quieto(150); disegna(); await p.quieto(); }, premi = async (n) => { p.trova(n).gesto("click"); await p.quieto(150); };
beforeEach(async () => { vista = null; render(null, p.radice); await p.quieto(); p.chiamate.length = 0; nativi.length = 0; rotta = false; N.aggiorna(); });

test("una voce rapida che non si legge non si salva a zero: errore e «Riprova»", async () => {
  rotta = true; await mostra(() => html`<${VoceRapida} giorno="2026-12-04" voce=${{ quick_id: 7 }} chiudi=${() => {}} />`); assert.match(p.radice.textContent, /Archivio occupato/); assert.equal(p.trova("Salva"), undefined);
  rotta = false; await premi("Riprova"); await premi("Salva"); const a = p.chiamate.find((c) => c.cmd === "nutrition.diary.quick_save").args; assert.deepEqual([a.id, a.kcal, a.protein, a.carbs, a.fat], [7, 800, 30, 90, 25]);
});
const campoKcal = () => p.radice.tutti.find((x) => x.nodeName === "label" && x.textContent.trim() === "kcal").tutti.find((x) => x.nodeName === "input");
test("tolte le kcal da una voce con dell'alcol, il nucleo riceve anche quello; con le kcal no", async () => {
  const era = risponde["nutrition.diary.quick_get"], salvati = () => p.chiamate.filter((c) => c.cmd === "nutrition.diary.quick_save").map((c) => c.args), v = () => html`<${VoceRapida} giorno="2026-12-04" voce=${{ quick_id: 7 }} chiudi=${() => {}} />`;
  risponde["nutrition.diary.quick_get"] = () => ({ ...era(), alcohol: 12 });
  try {
    await mostra(v); await premi("Salva"); assert.ok(!("alcohol" in salvati()[0])); vista = null; render(null, p.radice);
    await mostra(v); campoKcal().scrive(""); await p.quieto(); await premi("Salva"); assert.ok(!("kcal" in salvati()[1])); assert.equal(salvati()[1].alcohol, 12);
  } finally { risponde["nutrition.diary.quick_get"] = era; }
});
test("i numeri non toccati di una voce rapida tornano con tutte le loro cifre", async () => {
  const era = risponde["nutrition.diary.quick_get"]; risponde["nutrition.diary.quick_get"] = () => ({ ...era(), kcal: 812.3456, protein: 30.126, fat: 25.004 });
  try { await mostra(() => html`<${VoceRapida} giorno="2026-12-04" voce=${{ quick_id: 7 }} chiudi=${() => {}} />`); p.radice.tutti.find((x) => x.nodeName === "label" && x.textContent.trim() === "Carboidrati (g)").tutti.find((x) => x.nodeName === "input").scrive("95"); await p.quieto(); await premi("Salva");
    const a = p.chiamate.find((c) => c.cmd === "nutrition.diary.quick_save").args; assert.deepEqual([a.kcal, a.protein, a.carbs, a.fat], [812.3456, 30.126, 95, 25.004]); } finally { risponde["nutrition.diary.quick_get"] = era; }
});
test("i grammi che non si salvano restano scritti, e si riprova; Invio e poi l'uscita scrivono una volta", async () => {
  const { Grammi } = await import("../../ui/viste/nutrizione-pasti.js"), mandati = []; let riesce = false, g = 80; const campo = () => p.trova("Grammi");
  await mostra(() => html`<${Grammi} grammi=${g} nome="Grammi" salva=${async (v) => { mandati.push(v); await p.quieto(50); if (riesce) { g = v; disegna(); } return riesce ? {} : null; }} />`);
  campo().scrive("95"); await p.quieto(); campo().gesto("blur"); await p.quieto(120); assert.equal(campo().value, "95", "non salvato: resta"); assert.deepEqual(mandati, [95]);
  riesce = true; campo().gesto("keydown", { key: "Enter" }); campo().gesto("blur"); await p.quieto(120); assert.deepEqual(mandati, [95, 95]); assert.equal(g, 95); assert.equal(campo().value, "95");
  campo().scrive("100"); await p.quieto(10); campo().gesto("blur"); await p.quieto(10); campo().scrive("110"); await p.quieto(120); assert.equal(g, 100); assert.equal(campo().value, "110", "scritto intanto: resta");
  campo().scrive("120"); await p.quieto(10); campo().gesto("blur"); await p.quieto(10); campo().scrive("100"); campo().gesto("blur"); await p.quieto(200); assert.equal(g, 100, "vale l'ultimo scritto");
});
test("un doppio clic su «Salva» fa una voce rapida sola", async () => {
  await mostra(() => html`<${VoceRapida} giorno="2026-12-04" chiudi=${() => {}} />`); campoKcal().scrive("300"); await p.quieto(); const b = p.trova("Salva"); b.gesto("click"); b.gesto("click"); await p.quieto(150); assert.equal(p.quante("nutrition.diary.quick_save"), 1);
});
test("gli obiettivi non letti non si salvano: i macro andrebbero a zero", async () => {
  const buoni = obiettivi, spento = () => { const b = p.trova("Salva da oggi"); return !!(b.disabled || b.attr.disabled !== undefined); }; let arriva;
  try {
    obiettivi = () => new Promise((f) => { arriva = f; }); N.aggiorna(); await mostra(() => html`<${Obiettivi} key="lenta" />`); p.trova("Energia").scrive("2100"); await p.quieto(); assert.ok(spento(), "la lettura non è finita");
    p.trova("Energia").gesto("keydown", { key: "Enter" }); await p.quieto(); assert.equal(p.quante("nutrition.goals.set"), 0);
    arriva(buoni()); await p.quieto(150); assert.ok(!spento()); await premi("Salva da oggi"); const a = p.chiamate.find((c) => c.cmd === "nutrition.goals.set").args; assert.deepEqual([a.kcal, a.protein, a.carbs, a.fat], [2100, 120, 220, 60]);
    obiettivi = () => { throw new Error("Archivio occupato"); }; N.aggiorna(); await mostra(() => html`<${Obiettivi} key="rotta" />`); p.trova("Energia").scrive("2100"); await p.quieto(); assert.ok(spento()); assert.match(p.radice.textContent, /Archivio occupato/); assert.doesNotMatch(p.radice.textContent, /Nessun obiettivo impostato/);
    obiettivi = () => null; await premi("Riprova"); await p.quieto(300); assert.ok(!spento(), "nessun obiettivo è una lettura riuscita"); assert.doesNotMatch(p.radice.textContent, /Archivio occupato/);
  } finally { obiettivi = buoni; }
});
test("oltre 10000 kcal gli obiettivi non si salvano", async () => {
  await mostra(() => html`<${Obiettivi} />`); const c = p.trova("Energia"), spento = () => { const b = p.trova("Salva da oggi"); return !!(b.disabled || b.attr.disabled !== undefined); };
  c.scrive("12000"); await p.quieto(); assert.equal(c.attr["aria-invalid"], "true"); assert.ok(spento()); c.scrive("10000"); await p.quieto(); assert.ok(!spento()); c.scrive("499"); await p.quieto(); assert.ok(spento());
});
test("un profilo che non si legge non si salva con i valori di partenza", async () => {
  profilo = { height_cm: 180, birth_year: 1990, sex: "F", activity: 1.4, weekly_change_kg: 0 }; rotta = true; N.aggiorna(); await mostra(() => html`<${Obiettivi} key="profilo" />`); const b = p.trova("Salva il profilo"); assert.ok(!b || b.disabled || b.attr.disabled !== undefined); assert.match(p.radice.textContent, /Archivio occupato/);
  rotta = false; await premi("Riprova"); await p.quieto(300); assert.equal(p.trova("Altezza").value, "180"); profilo = null;
});
test("«Togli il file» passa dal controllo dei file: può usarlo un'altra voce", async () => {
  await mostra(() => html`<${ModuloDocumento} id=${3} chiudi=${() => {}} />`); await premi("Togli il file"); p.radice.tutti.find((n) => n.nodeName === "form")?.gesto("submit"); await premi("Salva");
  assert.deepEqual(nativi.filter(([n]) => n.startsWith("togli") || n === "controlla_file"), [["controlla_file", { chiesti: [] }]]);
});
test("il referto sostituito non si toglie da qui: lo decide il controllo dei file", async () => {
  await mostra(() => html`<${ModuloDocumento} id=${3} file=${{ nome: "nuovo.pdf", percorso: "C:/nuovo.pdf" }} chiudi=${() => {}} />`); p.radice.tutti.find((n) => n.nodeName === "form")?.gesto("submit"); await premi("Salva");
  assert.deepEqual(nativi.filter(([n]) => n.startsWith("togli") || n === "controlla_file"), [["controlla_file", { chiesti: [] }]]);
});
const IMP = {}; risponde["settings.get"] = ({ key }) => ({ key, value: IMP[key] ?? null });
const SILENZIO = /Con le tue ore di silenzio questo avviso non può suonare\./, PASSATO = /L’ora di questo avviso è già passata: non suonerà\./, SPENTI = /I promemoria sono spenti in Impostazioni: questo resta salvato ma non suona\./, ARRIVA = /L’avviso arriva su/;
const visita = (quando) => ({ id: 1, title: "Visita inventata", starts_at: quando, minutes: 30, reminder_min: 60 });
let n = 0; const modulo = async (voce) => { const k = ++n; await mostra(() => html`<${ModuloVisita} key=${k} voce=${voce} chiudi=${() => {}} />`); };
const solo = (che) => { for (const r of [SILENZIO, PASSATO, SPENTI, ARRIVA]) assert.equal(r.test(p.radice.textContent), r === che, String(r)); };
// Adesso è venerdì 4 dicembre 2026. Silenzio dalle 22 alle 8.
const alle = async (h, m, fai) => { mock.timers.enable({ apis: ["Date"], now: new Date(2026, 11, 4, h, m) }); try { await fai(); } finally { mock.timers.reset(); } };
test("perché un avviso di una visita non suona", () => alle(23, 0, () => {
  assert.equal(muto("2026-12-05T07:30", 60), "silenzio", "finisce dopo la visita, comincia già passato");
  assert.equal(muto("2026-12-05T08:00", 30), "silenzio", "finisce quando la visita comincia");
  assert.equal(muto("2026-12-05T08:20", 60), "", "alle 8, venti minuti prima: tardi ma suona");
  assert.equal(muto("2026-12-06T07:30", 60), "", "suona alle 21:59 del giorno prima");
  assert.equal(muto("2026-12-05T10:00", 60), "", "fuori dal silenzio");
  assert.equal(muto("2026-12-05T07:30", 0), "", "senza avviso");
  assert.equal(muto("2026-12-05T07:30", -1), "passato", "chiesto alle 18 di oggi");
  assert.equal(muto("2026-12-05T10:00", 690), "", "chiesto alle 22:30, il silenzio lo tiene fino alle 8");
}));
test("una scadenza avvisa alle 9 di tanti giorni prima, e il modulo dice se non suona", () => alle(23, 0, async () => {
  const q = (giorno, giorni) => muto(giorno + "T00:00", alleNove(giorni)); assert.equal(q("2026-12-05", 1), "passato", "le 9 di oggi"); assert.equal(q("2026-12-06", 1), "", "le 9 di domani"); assert.equal(q("2026-12-11", 7), "passato");
  const apri = async (voce) => { const k = ++n; await mostra(() => html`<${ModuloScadenza} key=${k} voce=${voce} chiudi=${() => {}} />`); }, voce = (due) => ({ id: 1, title: "Scadenza inventata", kind: "Controllo", due, remind_days: 1 });
  await apri(voce("2026-12-06")); solo(ARRIVA); await apri(voce("2026-12-05")); solo(null);
  const m = p.radice.tutti.filter((e) => e.nodeName.toLowerCase() === "select").at(-1); m.scrive("7"); m.gesto("change"); await p.quieto(); solo(PASSATO);
  IMP["reminders.enabled"] = "false"; N.aggiorna(); try { await apri(voce("2026-12-06")); solo(SPENTI); } finally { delete IMP["reminders.enabled"]; }
}));
test("il modulo della visita dice se l'avviso non suona, e si salva lo stesso", () => alle(23, 0, async () => {
  await modulo(visita("2026-12-05T10:00:00")); solo(ARRIVA);
  // Riaperta senza cambiare l'avviso: può aver già suonato alle 21:59, quindi non si dice nulla.
  await modulo(visita("2026-12-05T07:30:00")); solo(null);
  const m = p.radice.tutti.find((e) => e.nodeName === "select" || e.nodeName === "SELECT"); m.scrive("30"); m.gesto("change"); await p.quieto(); solo(SILENZIO);
  const b = p.trova("Salva"); assert.ok(!b.disabled && b.attr.disabled === undefined);
  m.scrive("-1"); m.gesto("change"); await p.quieto(); solo(PASSATO);
  await modulo({ ...visita("2026-12-05T07:30:00"), reminder_min: -1 }); solo(null);
  IMP["reminders.enabled"] = "false"; N.aggiorna(); try { await modulo(visita("2026-12-05T10:00:00")); solo(SPENTI); } finally { delete IMP["reminders.enabled"]; }
}));
test("profilo cambiato altrove: i campi non toccati seguono, quello scritto resta", async () => {
  profilo = { height_cm: 180, birth_year: 1990, sex: "M", activity: 1.4, weekly_change_kg: -0.25 }; N.aggiorna(); await mostra(() => html`<${Obiettivi} />`);
  p.trova("Altezza").scrive("182"); await p.quieto(); profilo = { ...profilo, birth_year: 1991, sex: "F", weekly_change_kg: 0.5 }; N.aggiorna(); await p.quieto(400); assert.equal(p.trova("Altezza").value, "182");
  await premi("Salva il profilo"); assert.deepEqual(p.chiamate.find((c) => c.cmd === "nutrition.profile.set").args, { height_cm: 182, activity: 1.4, weekly_change_kg: 0.5, sex: "F", birth_year: 1991 }); profilo = null;
});
const { RiquadroPasti } = await import("../../ui/viste/nutrizione-pasti.js"), { ElencoMisure } = await import("../../ui/viste/salute-elenchi.js"), { LIMITE } = await import("../../ui/viste/documenti-coda.js");
const cibi = () => [1, 2, 3].map((id) => ({ id, name: "Cibo " + id, grams: 100, kcal: 100, planned: 1, status: "planned" }));
test("più voci insieme: al primo errore ci si ferma, e quelle non fatte restano scelte", async () => {
  const items = cibi(), fatte = []; let male = 2; risponde["nutrition.diary.day"] = () => ({ meals: [{ meal: "Pranzo", items, planned_kcal: 300, eaten_kcal: 0 }], goal: null, totals: {} });
  risponde["nutrition.diary.update"] = ({ id }) => { if (id === male) throw new Error("Disco pieno"); fatte.push(id); Object.assign(items[id - 1], { planned: 0, status: "eaten" }); return {}; };
  await mostra(() => html`<${RiquadroPasti} giorno="2026-12-04" c=${{ dentro: 700, larga: 740, span: "full" }} preso=${() => {}} />`);
  await premi("Mangiato, Pranzo"); assert.deepEqual(fatte, [1]); assert.equal(N.stato.errore.message, "Disco pieno");
  Object.assign(items[0], { planned: 1, status: "planned" }); fatte.length = 0; N.aggiorna(); await p.quieto(300); await premi("Seleziona"); await premi("Tutte"); await premi("Segna come mangiate"); await p.quieto(300);
  assert.deepEqual(fatte, [1]); assert.match(p.radice.textContent, /2 selezionate/); male = 0; await premi("Segna come mangiate"); await p.quieto(300); assert.deepEqual(fatte, [1, 2, 3]); assert.match(p.radice.textContent, /Seleziona le voci/); N.stato.errore = null;
});
test("una notte che non si legge non si elimina", async () => {
  const notte = { date: "2026-12-03", minutes: 420, hours: 7, bed: "23:00", wake: "06:00" }; let guasta = false, chiesta = 0;
  risponde["sleep.list"] = (a) => { if (a.from === "2026-12-03" && a.to === a.from) { chiesta++; if (guasta) throw new Error("Archivio occupato"); } return [notte]; }; risponde["sleep.delete"] = () => ({});
  document.getElementById = () => null; await mostra(() => html`<${ElencoMisure} voce="sleep" chiedi=${() => {}} />`); const elimina = p.radice.tutti.find((n) => n.nodeName === "button" && (n.attr["aria-label"] ?? n.textContent).startsWith("Elimina")); assert.ok(elimina, "la notte si vede");
  guasta = true; elimina.gesto("click"); await p.quieto(150); assert.equal(chiesta, 1); assert.equal(p.quante("sleep.delete"), 0); assert.equal(N.stato.errore.message, "Archivio occupato");
  guasta = false; N.stato.errore = null; elimina.gesto("click"); await p.quieto(150); assert.equal(p.quante("sleep.delete"), 1);
});
test("il limite di un documento è quello del ponte", async () => { const { readFileSync } = await import("node:fs"); assert.equal(LIMITE, +readFileSync(new URL("../../ponte/src/files.rs", import.meta.url), "utf8").match(/LIMIT: u64 = ([\d_]+)/)[1].replaceAll("_", "")); });
test("il sale ha due cifre decimali, gli altri valori una", async () => {
  const { RiquadroGiorno } = await import("../../ui/viste/nutrizione-riquadri.js"), { Alimenti } = await import("../../ui/viste/nutrizione-alimenti.js"), testo = () => p.radice.textContent.replaceAll(",", ".");
  const giorno = { totals: { kcal: 500 }, nutrients: [{ key: "fiber", label: "Fibre", grams: 4.26 }, { key: "salt", label: "Sale", grams: 1.256 }] };
  await mostra(() => html`<${RiquadroGiorno} giorno=${giorno} titolo="Oggi" eOggi=${true} c=${{ dentro: 700, span: "large" }} />`); assert.match(testo(), /4\.3 g/); assert.match(testo(), /1\.26 g/);
  risponde["nutrition.foods.list"] = () => [{ id: 4, name: "Pane inventato", kcal: 250 }]; risponde["nutrition.foods.get"] = () => ({ id: 4, name: "Pane inventato", kcal: 250, protein: 8.26, salt: 0.126 });
  Object.assign(globalThis, { innerHeight: 600, innerWidth: 1200, history: { replaceState() {} } }); N.aggiorna(); await mostra(() => html`<${Alimenti} />`); const riga = p.radice.tutti.find((x) => x.attr?.role === "option" || x.attr?.["data-k"]); riga.gesto("click"); await p.quieto(200);
  assert.match(testo(), /8\.3 g/); assert.match(testo(), /0\.13 g/);
});
test("con le calorie nascoste non si leggono in Oggi né nell'intestazione del pasto", async () => {
  const { Calorie, Giornata } = await import("../../ui/viste/oggi.js"), voce = { id: 1, name: "Riso inventato", grams: 80, kcal: 412, status: "eaten" };
  const meals = [{ meal: "Pranzo", items: [voce], eaten_kcal: 412, planned_kcal: 0 }, { meal: "Cena", items: [{ ...voce, id: 2, planned: 1, status: "planned" }], eaten_kcal: 0, planned_kcal: 633 }, { meal: "Spuntini", items: [], eaten_kcal: 0, planned_kcal: 0 }];
  const tutto = () => p.radice.textContent + " " + p.radice.tutti.map((n) => [n.attr?.["aria-label"], n.attr?.title, n.title].filter(Boolean).join(" ")).join(" ");
  for (const [visible, si] of [["kcal macros", true], ["macros", false]]) {
    risponde["nutrition.diary.day"] = () => ({ meals, goal: { kcal: 2000, visible }, totals: { kcal: 412 } }); N.aggiorna();
    for (const v of [() => html`<${Calorie} c=${{ span: "large", dentro: 700, alto: true }} />`, () => html`<${Calorie} c=${{ span: "tall", dentro: 300, alto: true }} />`, () => html`<${RiquadroPasti} giorno="2026-12-04" c=${{ dentro: 700, span: "large" }} />`]) {
      await mostra(v); assert.match(tutto(), /Pranzo/); assert.equal(/412|633/.test(tutto()), si, visible);
      if (v.toString().includes("Calorie")) for (const t of ["Registrato", "Nel tuo piano"]) assert.equal(tutto().includes(t), !si, t);
    }
    risponde["today.day"] = () => ({ timeline: [{ kind: "meal", title: "Pranzo", time: "13:00", kcal: 412 }] }); N.aggiorna();
    await mostra(() => html`<${Giornata} pag=${{ done: [{ kind: "meal", area: "nutrition", title: "Pranzo", time: "13:00" }], later: [{ kind: "meal", area: "nutrition", title: "Cena", planned: true }] }} si=${new Set()} c=${{ dentro: 700, interno: 300 }} />`);
    assert.match(tutto(), /13:00/); assert.match(tutto(), /Nel tuo piano/); assert.equal(/412/.test(tutto()), si, "fra le cose fatte");
  }
});
