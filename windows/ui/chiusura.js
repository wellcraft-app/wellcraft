// Chiudere la finestra senza perdere ciò che si sta scrivendo. Il programma (`src/main.rs`) ferma la chiusura e lo dice alla pagina. La pagina risponde subito
// che c'è (`aspetta_chiusura`), scrive, e chiude lei. Se non risponde entro due secondi può essere bloccata, e il programma chiede alla persona se aspettare.
// Se qualcosa non si scrive, o ci mette troppo, la finestra resta aperta e decide la persona (chiusura-domanda.js).
import { scegliLingua } from "./lingua.js";
import { nellApp, sistema, scritte, stato, mostraErrore, notifica } from "./nucleo.js";

const prima = new Set();
/** `fai`: che cosa scrivere prima che la finestra si chiuda. `null` o `false`: non ci è riuscita. Risponde con la funzione che la toglie. */
export const primaDiChiudere = (fai) => { prima.add(fai); return () => prima.delete(fai); };
/** `dice`: a che cosa si rinuncerebbe chiudendo, `true` o le parole da aggiungere alla domanda, o niente. È per ciò che solo la persona può salvare: un modulo aperto
 *  (apertura.js), i messaggi in fila (assistente-motore.js). Risponde con la funzione che la toglie. */
const aMeta = new Set();
export const chiediPrimaDiChiudere = (dice) => { aMeta.add(dice); return () => aMeta.delete(dice); };
const inSospeso = () => [...aMeta].map((dice) => dice()).filter(Boolean);
/** Uscire dal campo chiude la cella a metà, e in molte pagine è ciò che la salva. Falso se qualcosa non si è scritto. */
export async function saluta() {
  const era = stato.errore;
  document.activeElement?.blur?.();
  const r = await Promise.allSettled([...prima].map(async (fai) => fai())); await scritte();
  return r.every((x) => x.status === "fulfilled" && x.value !== null && x.value !== false) && (!stato.errore || stato.errore === era);
}
/** Anche cambiare lingua ricarica la pagina: vale la stessa strada, con la sua domanda (`lingua`). */
/** `domanda`: { perche, riprova, lingua } mentre si chiede che cosa fare; `perche` è un elenco, e riprovare serve solo se una scrittura non è riuscita. `mostrata`: c'è chi la disegna; senza, si chiude come prima. */
export const chiusura = { domanda: null, mostrata: false, pazienza: 5000, corso: false, lingua: null,
  /** Chiudere vince su un cambio di lingua che sta ancora scrivendo. */
  chiudi() { sistema("aspetta_chiusura"); this.lingua = null; return this.prepara(); },
  cambiaLingua(v) { if (this.corso) return; this.lingua = v; return this.prepara(); },
  async prepara() {
    if (this.corso) return;
    this.corso = true; this.domanda = null; notifica(); let tardi;
    const esito = await Promise.race([saluta().catch(() => false), new Promise((f) => { tardi = setTimeout(() => f(false), this.pazienza); })]); clearTimeout(tardi); this.corso = false;
    const restano = inSospeso(); if ((esito && !restano.length) || !this.mostrata) return this.esci();
    this.domanda = { perche: [...(esito ? [] : [stato.errore?.message]), ...restano].filter((t) => typeof t === "string"), riprova: !esito, lingua: this.lingua !== null }; if (esito) notifica(); else mostraErrore(null);
  },
  esci() { const v = this.lingua; if (v === null) return sistema("chiudi_ora"); this.domanda = null; this.lingua = null; scegliLingua(v); },
  riprova() { return this.lingua === null ? this.chiudi() : this.prepara(); },
  resta() { this.domanda = null; this.lingua = null; notifica(); },
};
export function avviaChiusura() {
  if (!nellApp) return; const io = window.__TAURI__.window.getCurrentWindow().label;
  window.__TAURI__.event.listen("chiudi", (e) => { if (e.payload === io) chiusura.chiudi(); });
}
