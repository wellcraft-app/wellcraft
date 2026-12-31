// Scorciatoie: una tabella sola per la tastiera, la ricerca e l'elenco. Al posto di ⌘ c'è Ctrl; mai Ctrl+Alt, che sulle tastiere italiane è AltGr.
import { html } from "./terze/preact-htm.js";
import { nav, aree, CASA, TITOLI } from "./nav.js";
import { aggiorna, notifica, nellApp, sistema } from "./nucleo.js";
import { s, italiano } from "./lingua.js";
import { Foglio, Tasto } from "./componenti.js";
import { sincronizza } from "./sincro.js";

/** Un'altra finestra con la sola vista aperta (MacStandaloneView): legge e scrive sullo stesso archivio. */
const nuovaFinestra = () => (nellApp ? sistema("nuova_finestra", { vista: nav.vista }) : window.open(`?sola${location.search.includes("finestra") ? "&finestra" : ""}#${nav.vista}`, "_blank", "width=900,height=680"));
const K = (titolo, gruppo, tasto, prova, fai) => ({ titolo, gruppo, tasto, prova, fai });
const c = (k, extra = {}) => (e) => (e.ctrlKey || e.metaKey) && !e.altKey && !!e.shiftKey === !!extra.shift && e.key.toLowerCase() === k;
export const TASTI = {
  cerca: K("Cerca e vai", "Muoversi", "Ctrl+K", c("k"), () => { nav.palette = !nav.palette; notifica(); }),
  prima: K("Giorno o settimana precedente", "Muoversi", "Alt+←", (e) => e.altKey && !e.ctrlKey && e.key === "ArrowLeft", () => nav.passo(-1)),
  dopo: K("Giorno o settimana successiva", "Muoversi", "Alt+→", (e) => e.altKey && !e.ctrlKey && e.key === "ArrowRight", () => nav.passo(1)),
  oggi: K("Torna a oggi", "Muoversi", "Alt+Home", (e) => e.altKey && e.key === "Home", () => nav.oggi()),
  esci: K("Chiudi la schermata aperta", "Muoversi", "Esc", () => false, () => {}),
  nuova: K("Nuova scheda", "Dati", "Ctrl+Shift+N", c("n", { shift: true }), () => aree().includes("training") && nav.chiedi("nuovaScheda")),
  sync: K("Sincronizza ora", "Dati", "Ctrl+Shift+S", c("s", { shift: true }), () => sincronizza()),
  dati: K("Aggiorna i dati", "Dati", "F5", (e) => e.key === "F5" || c("r")(e), aggiorna),
  barra: K("Riduci o apri la barra laterale", "Finestra", "Ctrl+B", c("b"), () => nav.barra()),
  finestra: K("Apri la vista in una finestra", "Finestra", "Ctrl+Shift+O", c("o", { shift: true }), () => nuovaFinestra()),
  impostazioni: K("Impostazioni", "Finestra", "Ctrl+,", c(","), () => nav.vai("more")),
  tasti: K("Scorciatoie da tastiera", "Finestra", "F1", (e) => e.key === "F1", () => { nav.tasti = !nav.tasti; notifica(); }),
};
const LOCALI = [["Salva la scheda", "Schede e pasti", "Ctrl+S"], ["Annulla nella scheda", "Schede e pasti", "Ctrl+Z"], ["Ripeti nella scheda", "Schede e pasti", "Ctrl+Y"], ["Voce rapida nei pasti", "Schede e pasti", "Ctrl+L"]];
addEventListener("keydown", (e) => {
  if (e.defaultPrevented) return;
  const n = (e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && /^[1-6]$/.test(e.key) ? aree()[e.key - 1] : null;
  const t = n ? { fai: () => nav.vai(n) } : Object.values(TASTI).find((x) => x.prova(e));
  if (!t || (document.querySelector("dialog[open]") && t !== TASTI.tasti && !(nav.palette && t === TASTI.cerca))) return;
  e.preventDefault(); t.fai();
});
/** Due colonne, con i gruppi nell'ordine del Mac. */
export function ElencoTasti() {
  const tutte = [...aree().map((a, i) => [TITOLI[a], "Aree", `Ctrl+${i + 1}`]), ...Object.values(TASTI).map((t) => [t.titolo, t.gruppo, t.tasto]), ...LOCALI], chiudi = () => { nav.tasti = false; notifica(); };
  const gruppo = (g) => html`<section key=${g}><h3>${s(g)}</h3>${tutte.filter((t) => t[1] === g).map(([t, , k]) => html`<p><span>${s(t)}</span><kbd>${italiano ? k.replace("Shift", "Maiusc") : k.replace("Invio", s("Invio"))}</kbd></p>`)}</section>`;
  return html`<${Foglio} titolo="Scorciatoie da tastiera" largo nuda chiudi=${chiudi}><div class="gruppi-tasti"><div>${["Muoversi", "Dati", "Finestra"].map(gruppo)}</div><div>${["Aree", "Schede e pasti"].map(gruppo)}</div></div><footer class="comandi"><${Tasto} tipo="primario" autofocus onClick=${chiudi}>Chiudi<//></footer><//>`;
}
