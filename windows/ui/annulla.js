// «Annulla» dopo un'eliminazione (apple/App/UndoBar.swift): otto secondi, poi non si torna indietro.
//   elimina("nutrition.diary.delete", { id }, "Riso")   passa dal cestino del nucleo
//   offri("Nota", () => …, "Nota modificata")            per ciò che non passa dal cestino
import { html } from "./terze/preact-htm.js";
import { calcola, prova, scrivi, notifica, mostraErrore } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { annuncia } from "./annuncio.js";
import { Presenza } from "./movimento.js";
import { custode } from "./custode.js";

let voce = null, tempo = 0;
export async function elimina(cmd, args, nome) {
  await chiudi();
  const r = await prova("trash.delete", { cmd, args, client: "", preview: false });
  // Tocca anche dati che il recupero non copre, o non c'è niente da conservare: resta l'eliminazione semplice. Con ogni altro errore (il disco pieno, per
  // esempio) la voce resta: eliminarla sarebbe per sempre.
  if (!r.ok && !["not_allowed", "not_found"].includes(r.error?.code)) { mostraErrore(r.error); return false; }
  if (!r.ok || r.data?.trash_id == null) return (await scrivi(cmd, args)) !== null;
  offri(nome, () => scrivi("trash.restore", { id: r.data.trash_id })); return true;
}
export function offri(nome, rimetti, detto) { clearTimeout(tempo); voce = { detto: detto ? s(detto) : f("Eliminato: %@", nome), rimetti }; tempo = setTimeout(chiudi, 8000); annuncia(voce.detto); notifica(); }
export async function chiudi() {
  clearTimeout(tempo); if (voce) { voce = null; notifica(); }
  const r = await calcola("trash.forget"); if (r.ok && ["documents", "area_docs", "photos"].some((k) => r.data?.[k]?.length)) custode.controlla();   // i file li ha segnati l'eliminazione
}
export const BarraAnnulla = () => html`<${Presenza} su=${!!voce} tipo="sotto" classe="posto-annulla">${voce && html`<div class="annulla" role="status"><span>${voce.detto}</span><button type="button" onClick=${() => { const v = voce; voce = null; clearTimeout(tempo); notifica(); v.rimetti(); }}>${s("undo.action")}</button></div>`}<//>`;
