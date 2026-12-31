// Gli avvisi di questo computer (MacHealthAlerts, JournalReminders): che cosa suona lo decide windows/ponte/src/avvisi.rs, li tiene Windows.
//   avvisi.spenti            vero se Windows non li lascia passare
//   avvisi.rifai()           dopo una scrittura parte da sé: serve solo dove si vuole aspettare
//   avvisi.impostazioni()    apre le notifiche di Windows
import { sistema, nellApp, daFuori, alCambio, notifica } from "./nucleo.js";
import { lingua } from "./lingua.js";

let attesa, riprova, pausa = 15000;
export const avvisi = {
  spenti: false,
  async rifai() {
    if (!nellApp) return;
    const r = await sistema("avvisi", { lingua });
    // Una lettura non riuscita o un avviso rifiutato da Windows: si riprova fra poco, più di rado se continua.
    clearTimeout(riprova);
    if (!r.ok || r.data.da_rifare) riprova = setTimeout(() => avvisi.rifai(), (pausa = Math.min(pausa * 2, 1800000))); else pausa = 15000;
    if (r.ok && r.data.spenti !== this.spenti) { this.spenti = r.data.spenti; notifica(); }
  },
  impostazioni: () => sistema("impostazioni_avvisi"),
  /** Dati cancellati o sostituiti: via anche gli avvisi già sullo schermo. */
  async dimentica() { await sistema("dimentica_avvisi"); return this.rifai(); },
};
export function avviaAvvisi() {
  if (!nellApp) return;
  const presto = (ms) => { clearTimeout(attesa); attesa = setTimeout(() => avvisi.rifai(), ms); };
  presto(3000); alCambio(() => presto(1500)); addEventListener("focus", () => presto(300));
  window.__TAURI__.event.listen("dati", (e) => daFuori(e.payload));   // un'altra finestra ha scritto, o «Preso» toccato in un avviso
}
