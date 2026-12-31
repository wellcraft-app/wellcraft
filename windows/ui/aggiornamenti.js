// C'è una versione nuova? (mac/App/MacUpdates.swift) Sul Mac si scarica e si installa; qui per ora si avvisa e si apre la pagina da cui scaricarla.
// Mai prima che le condizioni d'uso siano accettate, mai con i dati di prova, mai durante un allenamento. Se la persona spegne il controllo non parte nessuna richiesta.
import { html, useEffect } from "./terze/preact-htm.js";
import { sistema, nellApp, notifica, ricordo, leggi } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { Foglio, Icona, Scheda, Tasto } from "./componenti.js";
import { Leva } from "./viste/impostazioni-parti.js";

const SPENTO = "desk.aggiornamenti.spento", ORA = 3600e3;
export const aggiornamenti = {
  /** { versione, pagina } quando ce n'è una; `novita` finché l'avviso è da mostrare; `nota` è la risposta a «Controlla ora». */
  pronta: null, novita: false, nota: null, inCorso: false, mia: null, detta: null, ultima: 0, attivo: false,
  get acceso() { return ricordo.leggi(SPENTO) !== "1"; },
  accendi(si) { ricordo.scrivi(SPENTO, si ? null : "1"); notifica(); if (si) this.cerca(); },
  async cerca(chiesto = false) {
    if (this.inCorso || !this.attivo || (!chiesto && !this.acceso)) return;
    this.inCorso = true; this.nota = null; notifica();
    try {
      if (await leggi("training.workout.active")) { if (chiesto) this.nota = s("C'è un allenamento in corso: aggiorna quando l'hai finito."); return; }
      const r = await sistema("cerca_aggiornamenti"); this.ultima = Date.now();
      // Un file che manca o non si legge non è un problema della persona: si dice solo a chi l'ha chiesto.
      if (!r.ok) { if (chiesto) this.nota = s("Non riesco a sapere se c'è una versione nuova. Riprova più tardi."); return; }
      this.pronta = r.data; if (!r.data) { if (chiesto) this.nota = s("Hai già l'ultima versione."); return; }
      // Una volta per versione a ogni apertura, e mai sopra un foglio aperto: il pulsante nella barra resta comunque.
      if (!chiesto && this.detta !== r.data.versione && !document.querySelector("dialog[open]")) { this.detta = r.data.versione; this.novita = true; }
    } finally { this.inCorso = false; notifica(); }
  },
  apri() { this.novita = false; notifica(); return sistema("apri_indirizzo", { url: this.pronta.pagina }); },
};
/** Dopo l'avvio, e poi una volta al giorno se l'app resta aperta. Un controllo rimandato per un allenamento si riprova entro un'ora. */
export function avviaAggiornamenti() {
  if (!nellApp) return;
  aggiornamenti.attivo = true;
  setTimeout(() => aggiornamenti.cerca(), 4000);
  setInterval(() => { if (Date.now() - aggiornamenti.ultima >= 24 * ORA) aggiornamenti.cerca(); }, ORA);
}

/** «È disponibile un nuovo aggiornamento». Invio sceglie «Più tardi», come sul Mac. */
export function Novita() {
  const a = aggiornamenti; if (!a.novita) return null;
  const poi = () => { a.novita = false; notifica(); };
  return html`<${Foglio} titolo="È disponibile un nuovo aggiornamento" nuda classe="imp-domanda" chiudi=${poi}><p>${f("Puoi scaricare la versione %@ dalla pagina di WellCraft. I tuoi dati restano dove sono.", a.pronta.versione)}</p>
    <footer class="comandi"><${Tasto} onClick=${() => a.apri()}>Apri la pagina<//><${Tasto} tipo="primario" autofocus onClick=${poi}>Più tardi<//></footer><//>`;
}
/** In fondo alla barra laterale, solo quando c'è una versione nuova. */
export function PulsanteAggiorna({ stretta }) {
  const v = aggiornamenti.pronta?.versione; if (!v) return null;
  const detto = f("C'è la versione %@", v);
  return html`<button type="button" class="sincro nuova-versione" aria-label=${`${s("Scarica l'aggiornamento")}. ${detto}`} title=${detto} onClick=${() => aggiornamenti.apri()}><${Icona} nome="giu-tondo" />${!stretta && html`<span><b>${s("Scarica l'aggiornamento")}</b><small>${detto}</small></span>`}</button>`;
}
export function RiquadroAggiornamenti() {
  const a = aggiornamenti;
  useEffect(() => { if (!a.mia) sistema("plugin:app|version").then((r) => { a.mia = r.ok ? r.data : "—"; notifica(); }); }, []);
  return html`<${Scheda} titolo="Aggiornamenti" icona="giu-tondo"><div class="imp-pref"><span>${s("Cerca aggiornamenti all'apertura")}</span><${Leva} acceso=${a.acceso} etichetta="Cerca aggiornamenti all'apertura" cambia=${(v) => a.accendi(v)} /></div>
    <small>${s("WellCraft chiede a wellcraft.eu se c'è una versione nuova e te lo dice: non scarica niente da sola. Il sito riceve indirizzo di rete, ora e versione dell'app, mai ciò che scrivi.")}</small>
    <div class="imp-pref"><span><small>${f("Versione %@", a.mia ?? "—")}</small></span>${a.pronta ? html`<${Tasto} tipo="primario" onClick=${() => a.apri()}>Scarica l'aggiornamento<//>` : html`<${Tasto} tipo="collega" disabled=${a.inCorso || !a.attivo} onClick=${() => a.cerca(true)}>Controlla ora<//>`}</div>
    <div role="status">${a.nota ? html`<small>${a.nota}</small>` : a.pronta && html`<small>${f("C'è la versione %@", a.pronta.versione)}</small>`}</div><//>`;
}
