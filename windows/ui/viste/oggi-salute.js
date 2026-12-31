// Salute in Oggi (mac/App/MacTodayHealth.swift): in arrivo, di recente e, se avanza posto, due azioni. Solo nomi e date, mai un valore: lo schermo di Oggi lo vedono anche altri.
import { html, useRef } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { nav } from "../nav.js";
import { s } from "../lingua.js";
/** Le misure di Salute (HealthUI.measures). */
export const MISURE = { weight: "Peso", pressure: "Pressione", sleep: "Sonno", heart_rate: "Frequenza cardiaca", glucose: "Glicemia", temperature: "Temperatura", spo2: "Saturazione" };
import { oggi, adesso, dataCorta, dataBreve, formatta } from "../formati.js";
import { Riquadro, Icona, useAltezza } from "../componenti.js";

const breve = (d) => (d.slice(0, 10) === oggi() ? s("Oggi") : dataBreve(d));
/** Visite e scadenze aperte da adesso in poi, in ordine di data. */
function inArrivo() {
  const v = (get("health.appointments.list") ?? []).filter((x) => !["done", "cancelled", "missed"].includes(x.status) && x.starts_at).map((x) => ({ tipo: "appointment", icona: "calendar", id: x.id, titolo: x.title, quando: x.starts_at, visita: true }));
  const d = (get("health.deadlines.list") ?? []).filter((x) => !x.done_at && !x.done && x.due).map((x) => ({ tipo: "deadline", icona: "flag", id: x.id, titolo: x.title, quando: x.due, mese: x.precision === "month" }));
  return [...v, ...d].filter((x) => { const g = x.quando.slice(0, 10); if (x.mese) return g.slice(0, 7) >= oggi().slice(0, 7); return g > oggi() || (g === oggi() && (!x.visita || x.quando.length < 16 || x.quando.slice(11, 16) >= adesso())); }).sort((a, b) => (a.quando < b.quando ? -1 : 1));
}
function diRecente() {
  const o = [], passata = (d) => d && d.slice(0, 10) <= oggi(), metti = (l, at, x) => { const e = l.filter((r) => passata(r[at])).reduce((a, b) => (!a || b[at] > a[at] ? b : a), null); if (e) o.push({ at: e[at].slice(0, 10), ...x(e) }); };
  metti(get("labs.list") ?? [], "date", () => ({ icona: "flask", titolo: s("Esami del sangue"), apri: { apri: "esami" } }));
  metti(get("health.documents.list") ?? [], "date", (d) => ({ icona: "doc", titolo: d.title, apri: { apri: "documento", id: d.id } }));
  const m = [], due = o; const ordine = Object.keys(MISURE); metti([...(get("health.measurements.latest") ?? [])].filter((x) => x.kind !== "weight").sort((a, b) => ordine.indexOf(a.kind) - ordine.indexOf(b.kind)), "at", (x) => ({ icona: "health", titolo: s(MISURE[x.kind] ?? x.kind), apri: { apri: "misura", id: x.kind } }));
  return due.sort((a, b) => (a.at > b.at ? -1 : 1)).map((x) => ({ ...x, quando: breve(x.at) }));
}
export const saluteCe = () => inArrivo().length > 0 || diRecente().length > 0;
const quando = (x) => (x.mese ? formatta(x.quando.slice(0, 7) + "-01", { month: "long", year: "numeric" }) : x.quando.slice(0, 10) !== oggi() ? dataCorta(x.quando) : x.visita && x.quando.length >= 16 ? `${s("Oggi")}, ${x.quando.slice(11, 16)}` : s("Oggi"));
const RIGA = 40, AZIONE = 54, TESTA = 28;
/** Quante righe stanno in `posto`, nell'ordine: in arrivo, di recente, azioni. Senza `posto`, quelle che il riquadro chiede per sé (al massimo cinque voci). */
function piano(na, nb, lato, posto) {
  const p = { a: 0, b: 0, c: 0 }, alto = (q) => { const h = q.a && q.b ? TESTA : 0, z = AZIONE * q.c; return !lato ? (q.a + q.b) * RIGA + h * 2 + z : !q.a || !q.b ? Math.max((q.a + q.b) * RIGA, z) : Math.max(q.a * RIGA, q.b * RIGA + z) + h; };
  const cresci = (k, max) => { while (p[k] < max) { p[k]++; if (posto == null ? !lato && p.a + p.b > 5 : alto(p) > posto + 0.5) { p[k]--; return; } } };
  cresci("a", na); cresci("b", nb); if (posto != null) cresci("c", 2);
  return { ...p, alto: alto(p) };
}
const AZIONI = [["calendar", "Aggiungi una visita", "Data, luogo e che cosa portare", () => nav.chiedi("visit")], ["doc", "Aggiungi un documento", "Un PDF o una foto", () => nav.chiedi("salute", { apri: "documento", id: 0 })]];
export function SaluteOggi({ c }) {
  const d = useRef(), h = useAltezza(d), arrivo = inArrivo().slice(0, 4), recente = diRecente(), lato = c.dentro > 560, sua = piano(arrivo.length, recente.length, lato).alto, p = piano(arrivo.length, recente.length, lato, Math.max(h, sua)), titoli = p.a > 0 && p.b > 0;
  const riga = (x, q, fn) => html`<li><button type="button" class="riga" onClick=${fn} title=${x.titolo}><${Icona} nome=${x.icona} lato=${19} /><b>${x.titolo}</b><small>${q}</small></button></li>`;
  const a = arrivo.slice(0, p.a).map((x) => riga(x, quando(x), () => nav.chiedi(x.tipo, x.id))), b = recente.slice(0, p.b).map((x) => riga(x, x.quando, () => nav.chiedi("salute", x.apri)));
  const z = AZIONI.slice(0, p.c).map(([ic, t, che, fn]) => html`<li><button type="button" class="riga alta" onClick=${fn}><${Icona} nome=${ic} lato=${19} /><span><b>${s(t)}</b><small>${s(che)}</small></span><${Icona} nome="chev" lato=${14} /></button></li>`);
  const blocco = (t, l) => l.length > 0 && html`<div>${t && html`<h3>${s(t)}</h3>`}<ul class="righe">${l}</ul></div>`;
  return html`<${Riquadro} icona="health" titolo="Salute" area="health" azione=${["Apri", "Apri Salute", () => nav.mostra("healthOverview")]}><div class="salute-oggi" ref=${d} style=${{ minHeight: sua + "px" }}><div class=${lato ? "affianca pari" : ""}>${titoli ? html`${blocco("In arrivo", a)}${blocco("Di recente", [...b, ...z])}` : lato ? html`${blocco(null, [...a, ...b])}${blocco(null, z)}` : blocco(null, [...a, ...b, ...z])}</div></div><//>`;
}
