// Il disco del PC non è cifrato: si dice in Oggi finché la persona non lo toglie. Sul Mac non c'è: lì la cifratura è accesa di serie.
//   <${NotaDisco} sempre />   nelle Impostazioni, anche dopo averlo tolto da Oggi
import { html } from "./terze/preact-htm.js";
import { sistema, nellApp, notifica, ricordo } from "./nucleo.js";
import { s } from "./lingua.js";
import { Tasto } from "./componenti.js";
import { Avviso } from "./sincro.js";

const TOLTO = "desk.disco.visto", finto = !nellApp && new URLSearchParams(location.search).has("disco");
export const disco = {
  scoperto: finto,
  get daDire() { return this.scoperto && ricordo.leggi(TOLTO) !== "1"; },
};
export function NotaDisco({ sempre }) {
  if (!(sempre ? disco.scoperto : disco.daDire)) return null;
  return html`<${Avviso}><b>${s("Il disco di questo PC non è cifrato")}</b><small>${s("Chi prende il PC può leggere i dati di WellCraft anche senza la tua password. Puoi accendere la crittografia nelle impostazioni di Windows, se la tua versione la prevede.")}</small>
    <span class="riga-tasti"><${Tasto} tipo="collega" onClick=${() => sistema("impostazioni_disco")}>${s("Apri le impostazioni di Windows")}<//>${!sempre && html`<${Tasto} tipo="collega" onClick=${() => { ricordo.scrivi(TOLTO, "1"); notifica(); }}>${s("Non mostrare più")}<//>`}</span><//>`;
}
/** Dopo l'avvio, una volta: la risposta di Windows richiede qualche secondo. */
export function avviaDisco() {
  if (nellApp) setTimeout(async () => { const r = await sistema("disco_cifrato"); if (r.ok && r.data === false) { disco.scoperto = true; notifica(); } }, 5000);
}
