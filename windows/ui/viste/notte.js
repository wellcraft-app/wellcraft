// La notte è una riga sola: chi ne riscrive la durata tiene gli orari, se tornano ancora (SleepTimes, apple/App/JournalPage.swift).
import { aggiorna, calcola, scrivi, mostraErrore } from "../nucleo.js";
import { s } from "../lingua.js";

// Come il nucleo: gli orari sono senza fuso, e nella notte del cambio dell'ora la durata può differire di un'ora.
const tornano = (era, minuti) => { const a = Date.parse(era?.start_at + "Z"), b = Date.parse(era?.end_at + "Z"); return Math.abs(minuti - Math.trunc((b - a) / 60000)) <= 61; };
/** Vero se salvando questa durata gli orari si perdono: va detto prima. */
export const siPerdono = (era, minuti) => minuti > 0 && !!era?.start_at && !!era?.end_at && !tornano(era, minuti);
export const ORARI_PERSI = "Gli orari di questa notte non tornano con la durata nuova: se salvi, restano solo le ore.";
const ALTRA = "Nel frattempo questa notte è cambiata, e non è stata tolta. Controlla quella nuova, poi toglila di nuovo.", CAMBIATA = "Nel frattempo questa notte è cambiata, e i suoi orari non tornano con la durata nuova. Controlla, poi salva di nuovo.", RISCRITTA = "Nel frattempo questa notte è cambiata. Controlla quella nuova, poi salva di nuovo.", DA_SALUTE = "Queste ore vengono da Salute: qui non si possono togliere.";
export const NOTTE_TOLTA = "Se salvi, questa notte si toglie dal Diario, orari compresi.";
/** La notte com'è adesso nell'archivio; `undefined` se non c'è, `null` se non si legge (e lo si dice). */
async function adesso(giorno) { const l = await calcola("sleep.list", { from: giorno, to: giorno }); if (!l.ok) { mostraErrore(l.error); return null; } return l.data?.find((x) => x.date === giorno); }
/** Salva la durata. La notte si rilegge adesso: se non si legge non si scrive, o gli orari andrebbero persi senza dirlo. `mostrata`: quella che la persona aveva davanti.
 *  Se intanto ne è arrivata un'altra non si scrive: la pagina mostra quella nuova e l'avviso, e si salva di nuovo. */
export async function salvaNotte(giorno, minuti, mostrata) {
  const era = await adesso(giorno); if (era === null) return null;
  if (era && !uguale(era, mostrata)) { aggiorna(); mostraErrore({ code: "changed", message: s(siPerdono(era, minuti) ? CAMBIATA : RISCRITTA) }); return null; }
  const a = { date: giorno, minutes: minuti };
  if (tornano(era, minuti)) { a.start_at = era.start_at; a.end_at = era.end_at; if (era.minutes === minuti && era.source === "phone") a.source = "phone"; }
  return scrivi("sleep.save", a);
}
/** Durata, orari e provenienza: due notti diverse possono durare lo stesso. */
const uguale = (a, b) => !!b && ["minutes", "start_at", "end_at", "source"].every((k) => !(k in b) || (a[k] || null) === (b[k] || null));
/** Toglie la notte, solo se è ancora quella che la persona aveva davanti (`mostrata`): se intanto ne è arrivata un'altra la si mostra, e si chiede di nuovo. Risponde con la funzione che la rimette com'era, orari compresi, o `null` se non si è tolta. */
export async function togliNotte(giorno, mostrata) {
  const era = await adesso(giorno); if (era === null) return null; if (!era) return () => {};
  if (era.source === "health") { mostraErrore({ code: "not_allowed", message: s(DA_SALUTE) }); return null; }
  if (!uguale(era, mostrata)) { aggiorna(); mostraErrore({ code: "changed", message: s(ALTRA) }); return null; }
  if ((await scrivi("sleep.delete", { date: giorno })) === null) return null;
  return () => rimettiNotte(era);
}
/** Solo se intanto non ne è arrivata un'altra: quella più recente resta. */
export async function rimettiNotte(era) {
  const ora = await adesso(era.date); if (ora === null) return null;
  if (ora && ora.source !== "health") { mostraErrore({ code: "changed", message: s("Intanto per questa notte sono state scritte altre ore: restano quelle.") }); return null; }
  return scrivi("sleep.save", Object.fromEntries(["date", "minutes", "start_at", "end_at", "source"].filter((k) => era[k] != null).map((k) => [k, era[k]])));
}
