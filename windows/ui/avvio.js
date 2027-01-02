import { html, render } from "./terze/preact-htm.js";
import { caricaLingua, s } from "./lingua.js";
import { sistema, nellApp, controllaCambi, controllaGiorno, leggi } from "./nucleo.js";
import { applicaTema } from "./tema.js";
import { avviaChiusura } from "./chiusura.js";

await caricaLingua(); avviaChiusura();
const { Guscio } = await import("./guscio.js"), { nav, VISTE } = await import("./nav.js"), { avviaSincro, alloScambio, ripulisci } = await import("./sincro.js"), { avviaAvvisi } = await import("./avvisi.js"), { avviaDisco } = await import("./disco.js"), { avviaAggiornamenti } = await import("./aggiornamenti.js"), { custode } = await import("./custode.js"), { controllaResti } = await import("./resti.js");
const radice = document.getElementById("app"), apertura = nellApp ? await sistema("apertura") : { ok: true, data: { prova: false } };
if (apertura.ok) await controllaCambi();   // prima di ogni lettura: una modifica arrivata subito dopo si vede
if (apertura.data?.ripresa) await ripulisci();   // «Cancella tutto» interrotto, finito adesso dal ponte
applicaTema(apertura.ok ? (await leggi("settings.get", { key: "appearance.scheme" }))?.value : null);
if (!apertura.ok) {
  // Archivio non aperto: si dice perché e non si lascia scrivere nulla.
  render(html`<div class="chiuso" role="alert"><h2>${s("L'archivio non si apre")}</h2><p>${s(apertura.error.message)}</p><p>${s("I tuoi dati non sono stati cambiati. Chiudi WellCraft e riprova.")}</p></div>`, radice);
} else {
  const v = location.hash.slice(1); if (VISTE[v]) nav.vista = v;
  const prova = apertura.data.prova, { condizioniDovute, guidaDovuta } = await import("./viste/benvenuto-stato.js");
  // Finché le condizioni non sono accettate c'è solo quella schermata: niente scambi, avvisi o controlli.
  if (condizioniDovute(prova)) { const { Cancello } = await import("./viste/benvenuto.js"); await new Promise((entra) => render(html`<${Cancello} entra=${entra} />`, radice)); }
  const sola = new URLSearchParams(location.search).has("sola");
  render(html`<${Guscio} prova=${prova} sola=${sola} />`, radice);
  avviaSincro(); avviaAvvisi(); avviaDisco(); custode.avvia(); alloScambio(() => custode.avvia()); controllaResti();
  if (!prova && !sola) avviaAggiornamenti();
  if (await guidaDovuta(prova)) (await import("./viste/benvenuto-guida.js")).apriGuida(true);
  addEventListener("focus", controllaCambi); document.addEventListener("visibilitychange", () => { if (!document.hidden) controllaCambi(); });
  for (const e of ["pointerdown", "keydown", "click"]) addEventListener(e, controllaGiorno, true);
  setInterval(() => { if (!document.hidden) controllaCambi(); }, 3000);
}
