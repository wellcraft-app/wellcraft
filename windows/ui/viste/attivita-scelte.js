// «Che cosa alleni?» (TrainChoices in mac/App/TrainAreas.swift): le parti e gli sport, accesi e spenti. Sta in «Personalizza» e al primo avvio (`primo`),
// mai in Impostazioni.
import { html, useState } from "../terze/preact-htm.js";
import { imposta } from "../nucleo.js";
import { PARTI, sportAcceso } from "../nav.js";
import { s, f } from "../lingua.js";
import { Glifo, Tasto, Spunta, Filo } from "../componenti.js";
import { Presenza } from "../movimento.js";
import { SPORT, sportAccesi, partiAccese } from "./attivita-comune.js";

export function SceltaParti({ primo }) {
  const [ultima, setUltima] = useState(null), su = partiAccese().map((p) => p[0]), sport = sportAccesi();
  // L'ultima cosa spenta, per dire dove si riaccende e rimetterla subito.
  const metti = async (chiave, si, nome) => { await imposta(chiave, si ? "true" : "false"); setUltima(si ? null : { chiave, nome }); };
  return html`<div class="scelta-parti area-training">${!primo && html`<h2>${s("Che cosa alleni?")}</h2><small>${s("Una parte spenta sparisce da qui, ma i suoi dati restano: lo Storico li mostra e riaccendendola torna tutto.")}</small>`}
    <div>${PARTI.map(([id, titolo, icona, , che], i) => { const acceso = su.includes(id), sola = acceso && su.length === 1, nome = s(titolo), gira = (si) => metti("training.area." + id, si, nome);
      return html`${i > 0 && html`<${Filo} />`}<div class="linea-parte" key=${id}><span class=${acceso ? "" : "spento"}><${Glifo} nome=${icona} area="training" lato=${32} /></span><p><b>${nome}</b><small>${s(sola ? "Almeno una parte resta accesa." : che)}</small></p>
        ${acceso ? html`<input type="checkbox" role="switch" checked disabled=${sola} aria-label=${nome} onChange=${() => gira(false)} />` : html`<${Tasto} aria-label=${`${s("Aggiungi")}, ${nome}`} onClick=${() => gira(true)}>Aggiungi<//>`}</div>
        ${id === "cardio" && acceso && html`<div class="sport-accesi">${SPORT.filter((x) => x.id !== "other").map((x) => { const si = sportAcceso(x.id); return html`<${Spunta} key=${x.id} titolo=${x.nome} acceso=${si} disabled=${si && sport.length === 1} cambia=${(v) => metti("training.sport." + x.id, v, s(x.nome))} />`; })}</div>`}`; })}</div>
    <${Presenza} su=${!!ultima} ritmo="pop">${ultima && html`<div class="rimetti"><p>${f(primo ? "%@: spento. Lo riaccendi quando vuoi da Allenamento, in «Personalizza»." : "%@: spento. Si riaccende da qui.", ultima.nome)}</p><${Tasto} tipo="collega" onClick=${async () => { await imposta(ultima.chiave, "true"); setUltima(null); }}>undo.action<//></div>`}<//></div>`;
}
