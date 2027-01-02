// Foto e documenti rimasti sul disco senza una voce (apple/App/FileKeeper.swift). Decide il nucleo; il confronto sta in windows/ponte/src/files.rs.
//   custode.trattenuti          { why, count, files: [{ path, created, size }] } oppure null: si mostrano in «Importa ed esporta»
//   custode.controlla(chiesti)  confronta e toglie; `chiesti`: i percorsi che la persona ha visto e confermato di togliere
import { sistema, nellApp, mostraErrore, notifica } from "./nucleo.js";

let ultimo = 0, attesa = null;
export const FERMO = "Una foto o un documento eliminato è ancora sul disco: non riesco a toglierlo. Riprovo al prossimo avvio.";
export const custode = {
  trattenuti: null,
  /** C'è uno scambio in corso? Lo dice sincro.js: qui non si importa, perché annulla.js, e con lui le bacheche, passa da questo file. */
  occupato: () => false,
  /** All'avvio e dopo uno scambio, non più di una volta all'ora. Aspetta che lo scambio sia finito. */
  avvia() {
    if (!nellApp || attesa || Date.now() - ultimo < 3600e3) return;
    let giri = 0;
    attesa = setInterval(async () => { if (++giri > 24 || await this.controlla()) { clearInterval(attesa); attesa = null; } }, 5000);
  },
  async controlla(chiesti = []) {
    if (!nellApp) return false;
    if (this.occupato()) { ultimo = 0; this.avvia(); return false; }   // appena lo scambio finisce
    const r = await sistema("controlla_file", { chiesti });
    if (!r.ok) return false;
    ultimo = Date.now();
    if (r.data?.stuck) mostraErrore({ code: "files", message: FERMO });
    this.trattenuti = r.data?.held ?? null; notifica(); return true;
  },
};
