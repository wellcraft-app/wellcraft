// Il primo avvio prima della guida: il benvenuto (apple/App/Welcome.swift) e le condizioni d'uso (mac/App/Terms.swift). Sta al posto dell'app finché non si accetta:
// niente da chiudere, saltare o aggirare. L'archivio è già aperto e resta com'è. Chi ha già dei dati può esportarli anche senza accettare.
import { html, useEffect, useReducer, useRef, useState } from "../terze/preact-htm.js";
import { alDisegno, mostraErrore, stato } from "../nucleo.js";
import { s, linguaScelta, scegliLingua } from "../lingua.js";
import { Foglio, Icona, Logo, Spunta, Tasto } from "../componenti.js";
import { PulsantiFinestra } from "../finestra.js";
import { porta as porta1 } from "../movimento.js";
import { parole } from "./benvenuto-testi.js";
import { accetta, benvenutoVisto, chiesto, haDati, maiAccettato } from "./benvenuto-stato.js";
import { Scambia, sito } from "./impostazioni-parti.js";
import { Rimando } from "./impostazioni-ia.js";
import { esportaTutto } from "./impostazioni-dati.js";

/** Il testo intero. Con le caselle al primo avvio, senza quando si rilegge. */
export function Condizioni({ caselle }) {
  const w = parole, casella = (k, t) => caselle && html`<div class="benv-casella" data-casella=${k}><${Spunta} titolo=${t} acceso=${caselle[k]} cambia=${(v) => caselle.metti(k, v)} /></div>`;
  return html`<div class="benv-testo"><ol>${w.points.map(([capo, t], i) => html`<li key=${i}><span aria-hidden="true">${i + 1}.</span><p><b>${capo}</b> ${t}</p></li>`)}</ol>${casella("condizioni", w.accept)}<h2>${w.limits}</h2><p>${w.limitsText}</p>${casella("limiti", w.acceptLimits)}</div>`;
}
/** Prima di tutto la lingua, con English già scelto: `LanguageFirst` in apple/App/OnboardingFlow.swift. Le parole stanno qui nelle due lingue, fuori dal catalogo. */
export function PrimaLingua({ scegli = scegliLingua }) {
  const [c, setC] = useState("en"), d = useRef();
  const frecce = (e) => { if (!/^Arrow/.test(e.key)) return; e.preventDefault(); const n = c === "en" ? "it" : "en"; setC(n); d.current?.querySelector(`[lang=${n}]`)?.focus(); };
  useEffect(() => { const e = (x) => { if (x.key === "Enter" && !x.repeat && !x.defaultPrevented) { x.preventDefault(); scegli(c); } }; addEventListener("keydown", e); return () => removeEventListener("keydown", e); });
  return html`<div class="benv-pagina"><div class="fascia-today benv-fascia" data-tauri-drag-region><${Logo} largo=${168} /><h1>WellCraft</h1></div>
    <div class="benv-parole benv-lingua"><div id="benv-lingua"><h2 lang="en">Choose your language</h2><p lang="it">Scegli la lingua</p></div>
      <div role="radiogroup" aria-labelledby="benv-lingua" ref=${d} onKeyDown=${frecce}>${[["en", "English"], ["it", "Italiano"]].map(([k, t]) => html`<button type="button" role="radio" key=${k} lang=${k} aria-checked=${c === k} tabindex=${c === k ? 0 : -1} class=${c === k ? "su" : ""} onClick=${() => setC(k)}><span>${t}</span>${c === k && html`<${Icona} nome="tick" lato=${20} />`}</button>`)}</div>
      <button type="button" class="tasto primario" lang=${c} onClick=${() => scegli(c)}>${c === "it" ? "Continua" : "Continue"}</button></div></div>`;
}
function Benvenuto({ inizia }) {
  return html`<div class="benv-pagina"><div class="fascia-today benv-fascia" data-tauri-drag-region><${Logo} largo=${168} /><h1>WellCraft</h1></div>
    <div class="benv-parole"><p class="primo">${s("Allenamento, alimentazione, salute e diario in un posto solo. Registri quello che fai e lo ritrovi quando ti serve.")}</p><p>${s("I tuoi dati stanno sui tuoi dispositivi: decidi tu se sincronizzarli o farli leggere alla tua IA.")}</p><${Tasto} tipo="primario" autofocus onClick=${inizia}>Inizia<//></div></div>`;
}
export function Cancello({ entra }) {
  const [, disegna] = useReducer((x) => x + 1, 0); alDisegno(disegna);
  const [dati, setDati] = useState(null), [benvenuto, setBenvenuto] = useState(chiesto.benvenuto || !benvenutoVisto.si), [si, setSi] = useState({ condizioni: false, limiti: false }), d = useRef(), w = parole;
  useEffect(() => { haDati().then(setDati); }, []);
  useEffect(() => { const e = (x) => { if (x.key === "Escape" && nuovo && !benvenuto && !x.defaultPrevented) { x.preventDefault(); setBenvenuto(true); } }; addEventListener("keydown", e); return () => removeEventListener("keydown", e); });
  if (dati === null) return null;
  // Solo a chi comincia: con dei dati, o con condizioni già accettate una volta, si vedono solo le condizioni.
  const nuovo = chiesto.benvenuto || (maiAccettato() && !dati), tutte = si.condizioni && si.limiti;
  // La scelta ricarica la pagina, che torna qui nella lingua giusta. Chi ne ha già scelta una, o ha già usato l'app, tiene la sua.
  if (nuovo && linguaScelta() === "system") return html`<div class="benv"><${PulsantiFinestra} vista="benvenuto" /><${PrimaLingua} /></div>`;
  const porta = () => { const c = d.current.querySelector(`[data-casella=${si.condizioni ? "limiti" : "condizioni"}]`); porta1(c, "centro", "apre"); c?.querySelector("input").focus({ preventScroll: true }); };
  const chiudiErrore = () => mostraErrore(null);
  return html`<div class="benv"><${PulsantiFinestra} vista="benvenuto" /><${Scambia} chi=${nuovo && benvenuto} classe="benv-scambio">${nuovo && benvenuto ? html`<${Benvenuto} inizia=${() => { benvenutoVisto.segna(); setBenvenuto(false); }} />`
      : html`<div class="benv-condizioni" ref=${d}><div class="benv-scorre" tabindex="0"><div><h1>${w.title}</h1><${Condizioni} caselle=${{ ...si, metti: (k, v) => setSi((x) => ({ ...x, [k]: v })) }} /></div></div>
        <footer><div><button type="button" class="tasto collega benv-manca" disabled=${tutte} aria-hidden=${tutte} onClick=${porta}>${si.condizioni === si.limiti ? w.hint : si.condizioni ? w.missingLimits : w.missingTerms}</button>
          <p><${Rimando} url=${sito("https://wellcraft.eu/informativa-app.html", "https://wellcraft.eu/privacy-en.html")}>${w.privacy}<//>${dati && html`<${Tasto} tipo="collega" onClick=${esportaTutto}>${w.export}<//>`}<span class="spazio" />
            ${nuovo && html`<${Tasto} onClick=${() => setBenvenuto(true)}>Indietro<//>`}<${Tasto} tipo="primario" disabled=${!tutte} onClick=${async () => { await accetta(); entra(); }}>${w.enter}<//></p></div></footer></div>`}<//>
    ${stato.errore && html`<${Foglio} titolo="Non è riuscito" chiudi=${chiudiErrore}><p>${s(stato.errore.message)}</p><footer class="comandi"><${Tasto} tipo="primario" autofocus onClick=${chiudiErrore}>OK<//></footer><//>`}</div>`;
}
