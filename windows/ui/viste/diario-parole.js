// Le parole del Diario (apple/App/JournalPage.swift: JournalScale, JournalPractice, JournalWords, JournalItem). Registra e mostra: nessun voto, soglia, media o commento.
import { get, leggi, scrivi } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { dataAnno, ora, oggi } from "../formati.js";
import { elimina, offri, chiudi } from "../annulla.js";
import { SCALE, durataSonno, eliminaCheckin } from "./checkin.js";

/** Ciò per cui si può chiedere un promemoria: [titolo, chiave di mind.prompts, ora proposta, icona]. L'ora sta fuori dalle ore di silenzio di partenza. */
export const PRATICHE = {
  checkin: ["Check-in", "", "09:00", "mind"], journal: ["Scrittura", "journal.free", "21:30", "pencil"], gratitude: ["Gratitudine", "gratitude.three", "21:00", "sun"], values: ["Cosa voglio", "values.direction", "09:00", "compass"],
  evening: ["Prima di dormire", "evening.close", "21:30", "moon"], day: ["Riepilogo di oggi", "journal.today", "19:00", "calendar"], time: ["Tempo per te", "", "20:00", "week"],
};
export const SCRIVERE = ["journal", "gratitude", "values", "evening", "day"];
const TIPI = { gratitude: "Gratitudine", thought_dump: "Pensiero libero", journal: "Scrittura", breathing: "Respiro", pause: "Pausa", reframe: "Un altro punto di vista" };
const NOMI = { "journal.today": "Riepilogo del giorno", "pause.ground": "Guardati intorno", "breathing.box": "Respira contando fino a 4", "breathing.long_exhale": "Butta fuori l'aria piano", "thought_dump.empty": "Pensiero libero" };
/** Come si chiama una voce: quella di «Scrivi» da cui è nata, o il titolo che le ha dato la persona. */
export function titoloVoce(e) {
  const k = e.prompt ?? "", p = k && SCRIVERE.find((x) => PRATICHE[x][1] === k);
  if (NOMI[k]) return s(NOMI[k]);
  if (p) return s(PRATICHE[p][0]);
  if (e.title) return k ? s(e.title) : e.title;
  return s(TIPI[e.kind] ?? "Voce");
}
export const risposte = (c) => SCALE.filter(([k]) => c?.[k] != null).map(([k, t]) => `${s(t)} ${c[k]}`).join(" · ");
export const minuti = durataSonno;
/** Tutto ciò che c'è in un giorno: il sonno all'inizio, poi gli scritti in ordine di ora, in fondo le riflessioni nate con la propria IA. */
export function vociDelGiorno(o, sonno, riflessioni, giorno) {
  const fuori = [];
  if (sonno?.minutes != null) fuori.push({ tipo: "sonno", id: "sonno", riga: sonno, ora: "", testo: minuti(sonno.minutes), che: s(sonno.source === "health" ? "Ore di sonno, da Salute" : "Ore di sonno"), nome: s("Ore di sonno") });
  const scritti = (o?.today_entries ?? []).map((e) => [e.at ?? "", voce(e)]);
  if (o?.checkin) scritti.push([o.checkin.created_at ?? "", check(o.checkin, giorno)]);
  fuori.push(...scritti.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0)).map((x) => x[1]));
  return [...fuori, ...[...(riflessioni ?? [])].reverse().map((r) => ({ tipo: "riflessione", id: "riflessione-" + r.id, riga: r, ora: ora(r.at), testo: r.text ?? "", che: s("Riflessione, scritta con la tua IA"), nome: s("Riflessione") }))];
}
function voce(e) {
  const titolo = titoloVoce(e), corpo = (e.body ?? "").trim();
  return { tipo: "voce", id: "voce-" + e.id, riga: e, ora: ora(e.at), testo: corpo || titolo, che: [corpo ? titolo : "", e.minutes > 0 ? `${e.minutes} min` : ""].filter(Boolean).join(" · "), nome: titolo };
}
function check(c, giorno) {
  const quando = c.created_at ?? "", stesso = quando.startsWith(giorno);
  return { tipo: "checkin", id: "check-in-" + giorno, riga: c, ora: stesso ? ora(quando) : "", testo: [risposte(c), c.note].filter(Boolean).join("\n"), che: stesso ? s("Check-in") : f("Check-in, scritto il %@", dataAnno(quando)), nome: s("Check-in") };
}
/** Le letture di un giorno, già in ordine. Quello di oggi non ripete il check-in: sta già in «Come va oggi?». `undefined` finché mancano. */
export function giornoLetto(giorno) {
  const o = get("mind.overview", { date: giorno }), z = get("sleep.list", { from: giorno, to: giorno, limit: 1 }), r = get("reflections.list", { from: giorno, to: giorno, limit: 200 });
  if (o === undefined || z === undefined || r === undefined) return { o, voci: undefined };
  return { o, voci: vociDelGiorno(o, z?.[0], Array.isArray(r) ? r : r?.reflections, giorno).filter((v) => !(giorno === oggi() && v.tipo === "checkin")) };
}
/** Per il lettore di schermo: distingue due comandi uguali su righe diverse. */
export const detta = (v) => [v.nome, v.ora].filter(Boolean).join(", ");
/** Le ore di sonno scritte in Salute si leggono soltanto. */
export const siToglie = (v) => !(v.tipo === "sonno" && v.riga.source === "health");
export async function togli(v, giorno) {
  if (v.tipo === "voce") return elimina("mind.entries.delete", { id: v.riga.id }, v.nome);
  if (v.tipo === "riflessione") return elimina("reflections.delete", { id: v.riga.id }, v.nome);
  if (v.tipo === "checkin") return eliminaCheckin(v.riga, giorno);
  await chiudi();
  if (!(await scrivi("sleep.delete", { date: giorno }))) return;
  offri(v.nome, () => scrivi("sleep.save", Object.fromEntries(["date", "minutes", "start_at", "end_at", "source"].filter((k) => v.riga[k] != null).map((k) => [k, v.riga[k]]))));
}
/** Una voce da scrivere (dalla sua chiave) o da rileggere, per l'editor. */
export async function daScrivere(chiave) { const p = (await leggi("mind.prompts"))?.prompts?.find((x) => x.key === chiave); return p && { id: "nuova-" + p.key, kind: p.kind, prompt: p.key, title: p.title, domanda: p.text ?? "", testo: "", minuti: 0 }; }
export async function daRileggere(id) {
  const e = (await leggi("mind.entries.get", { id }))?.entry, p = (await leggi("mind.prompts"))?.prompts?.find((x) => x.key === e?.prompt);
  return e && { id: "voce-" + e.id, voce: e.id, kind: e.kind, prompt: e.prompt ?? "", title: e.title ?? "", domanda: p?.text ?? "", testo: e.body ?? "", minuti: e.minutes ?? 0 };
}
