// I file che «Cancella tutto» non è riuscito a togliere (windows/ponte/src/resti.rs): si dice, e si può riprovare. Lo si chiede dopo ogni cancellazione,
// fatta qui o chiesta da un altro dispositivo, e all'avvio.
import { calcola, mostraErrore } from "./nucleo.js";

export async function controllaResti() {
  const r = await calcola("archivio.resti"); if (!r.ok || !r.data?.restano?.length) return true;
  mostraErrore({ code: "files", message: "Alcuni file che hai cancellato sono ancora su questo PC: forse sono aperti in un altro programma. Chiudilo e tocca «Riprova». WellCraft riprova anche al prossimo avvio.", riprova: controllaResti });
  return false;
}
