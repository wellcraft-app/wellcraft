// Dove suonano i promemoria che non sono del Diario (MacReminderPlace): Impostazioni, il modulo, la guida, e il telefono che arriva o se ne va.
import { test } from "node:test"; import assert from "node:assert/strict";
import { pagina } from "./dom-finto.mjs";
let illeggibile = false, dove = { rings: true, others: false }, rotto = false, stato = { link: { state: "unlinked", phone: false }, arrived: 0, erased: 0 }; const valori = {};
const r = { id: 1, kind: "training", title: "Allenamento", time: "18:30", weekdays: "1,3", body: null, lead_days: null, enabled: 1 };
const p = pagina({ "settings.get": ({ key }) => ({ value: valori[key] ?? null }), "settings.reminders.list": () => [r], "settings.reminders.get": () => { if (illeggibile) throw new Error("Archivio occupato"); return { ...r }; }, "settings.reminders.save": () => ({ id: 1 }), "privacy.get": () => ({ choices: [] }),
  "settings.reminders.on_computer": () => { if (rotto) throw new Error("Archivio occupato"); return dove; }, "sincro.stato": () => structuredClone(stato), "system.data_version": () => ({ version: 1 }) });
Object.assign(globalThis, { innerWidth: 1200, innerHeight: 800 });
const { html, render } = await import("../../ui/terze/preact-htm.js"), N = await import("../../ui/nucleo.js"), { avvisi, doveSuonano } = await import("../../ui/avvisi.js"), { rileggi } = await import("../../ui/sincro.js");
const P = await import("../../ui/viste/impostazioni-preferenze.js"), { scegliLingua } = await import("../../ui/lingua.js");
let vista = null; const disegna = () => vista && render(vista(), p.radice); N.alDisegno(disegna);
const mostra = async (v) => { render(null, p.radice); vista = v; N.aggiorna(); disegna(); await p.quieto(); await p.quieto(); }, testo = () => p.radice.textContent;
const MODULO = () => html`<${P.ModuloAvviso} id=${1} />`, LISTA = () => html`<${P.Avvisi} />`;
const QUI = /suonano su questo (?:PC|Mac)\. Se colleghi un telefono, suonano lì|go off on this (?:PC|Mac)\. If you connect a phone/, TEL = /suonano sul telefono collegato, non su questo (?:PC|Mac)|go off on your connected phone, not on this (?:PC|Mac)/, OGNI = /suonano su ogni computer collegato|go off on every connected computer/;

test("Impostazioni: senza telefono suonano qui, con il telefono là, con due computer su tutti", async () => {
  await mostra(LISTA); assert.match(testo(), QUI); assert.doesNotMatch(testo(), TEL);
  dove = { rings: true, others: true }; N.aggiorna(); await p.quieto(300); assert.match(testo(), OGNI); assert.doesNotMatch(testo(), QUI);
  dove = { rings: false, others: true }; N.aggiorna(); await p.quieto(300); assert.match(testo(), TEL); assert.doesNotMatch(testo(), OGNI); dove = { rings: true, others: false };
});
test("spenti, o bloccati da Windows: lo dice al posto di «suonano qui»", async () => {
  valori["reminders.enabled"] = "false"; await mostra(LISTA); assert.match(testo(), /Spento, non arriva nessun avviso|When off, no notifications arrive/); assert.doesNotMatch(testo(), QUI); delete valori["reminders.enabled"];
  avvisi.spenti = true; await mostra(LISTA); assert.match(testo(), /spente su questo (?:PC|Mac)|off on this (?:PC|Mac)/); assert.doesNotMatch(testo(), QUI); assert.ok(p.trova("Apri le impostazioni") ?? p.trova("Open settings"));
  dove = { rings: false, others: false }; await mostra(LISTA); assert.match(testo(), TEL, "se suona sul telefono, il blocco di questo PC non conta"); avvisi.spenti = false; dove = { rings: true, others: false };
});
test("il modulo dice dove suona quel promemoria", async () => {
  await mostra(MODULO); assert.match(testo(), /Questo promemoria suona su questo (?:PC|Mac)|This reminder goes off on this (?:PC|Mac)/);
  dove = { rings: false, others: false }; await mostra(MODULO); assert.match(testo(), /Questo promemoria suona sul telefono collegato|This reminder goes off on your connected phone/); dove = { rings: true, others: false };
});
test("se non si sa dove suonano, non si dice niente di sbagliato", async () => {
  rotto = true; await mostra(LISTA); assert.equal(doveSuonano(), null); assert.doesNotMatch(testo(), QUI); assert.doesNotMatch(testo(), TEL); rotto = false;
});
test("un telefono collegato o scollegato fa rifare gli avvisi, una volta; uno stato uguale no", async () => {
  let giri = 0; N.alCambio(() => { giri++; }); await rileggi(); assert.equal(giri, 0, "la prima lettura non è un cambio");
  stato = { ...stato, link: { state: "linked", phone: true } }; await rileggi(); assert.equal(giri, 1); await rileggi(); assert.equal(giri, 1);
  stato = { ...stato, link: { state: "linked", phone: true, last_sync_at: "2027-01-01T10:00:00" } }; await rileggi(); assert.equal(giri, 1, "uno scambio senza novità non li tocca");
  stato = { ...stato, link: { state: "unlinked", phone: false } }; await rileggi(); assert.equal(giri, 2);
});
test("un promemoria che non si legge: lo si dice e il modulo si chiude, invece di restare vuoto", async () => {
  await mostra(LISTA); illeggibile = true; (p.trova("Modifica il promemoria") ?? p.trova("Edit reminder")).gesto("click"); await p.quieto(150); assert.ok(N.stato.errore); illeggibile = false; N.stato.errore = null;
  (p.trova("Modifica il promemoria") ?? p.trova("Edit reminder")).gesto("click"); await p.quieto(150); assert.ok(p.radice.tutti.some((n) => n.value === "18:30"), "riaperto, si legge"); assert.equal(N.stato.errore, null);
});
