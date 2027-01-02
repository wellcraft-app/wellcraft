// La finestra: barra laterale con le aree, pagina, avvisi (mac/App/MacShell.swift).
import { html, useEffect, useLayoutEffect, useReducer, useRef, useState } from "./terze/preact-htm.js";
import { stato, mostraErrore, alDisegno, impostazione, get, scrivi } from "./nucleo.js";
import { nav, aree, TITOLI, CASA } from "./nav.js";
import { s, f } from "./lingua.js";
import { AREE, Icona, Logo, Tasto, Foglio } from "./componenti.js";
import { PAGINE } from "./mappa.js";
import { BarraAnnulla, chiudi as chiudiAnnulla } from "./annulla.js";
import { applicaTema } from "./tema.js";
import { ElencoTasti, TASTI } from "./tasti.js";
import { Cerca } from "./cerca.js";
import { sincro, sincronizza, ripulisci } from "./sincro.js";
import { avvisi } from "./avvisi.js";
import { Palco } from "./palco.js";
import { anima, scorri } from "./movimento.js";
import { PulsantiFinestra, StrisciaFinestra } from "./finestra.js";
import { PillolaTimer } from "./viste/timer.js";
import { controllaResti } from "./resti.js";
import { Novita, PulsanteAggiorna } from "./aggiornamenti.js";
import { Colonna, segnoIA, usaColonna } from "./assistente.js";
import { Guida } from "./viste/benvenuto-guida.js";
import { DomandaChiusura } from "./chiusura-domanda.js";

function Barra() {
  const d = useRef(), stretta = nav.stretta, lista = aree(), [fuoco, setFuoco] = useState(-1);
  // Un solo anello per la tastiera, che scorre da una voce all'altra e sparisce di colpo (MacShell.swift:440-441 e 483-484).
  const segui = (e) => { const b = e.target.closest?.(".area"); setFuoco(b?.matches(":focus-visible") ? [...d.current.querySelectorAll(".area")].indexOf(b) : -1); };
  const muovi = (e) => { const m = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!m) return; e.preventDefault(); const b = [...d.current.querySelectorAll(".area")]; b[Math.max(0, Math.min(b.length - 1, b.indexOf(document.activeElement) + m))]?.focus(); };
  const nome = s(stretta ? "Apri la barra laterale" : "Riduci la barra laterale");
  return html`<nav class="barra-laterale" aria-label=${s("Barra laterale")}>
    <div class="marchio" data-tauri-drag-region><${Logo} />${!stretta && html`<b>WellCraft</b>`}<button type="button" class="tasto tondo" aria-label=${nome} title=${`${nome} (${TASTI.barra.tasto})`} onClick=${() => nav.barra()}><${Icona} nome="sidebar" lato=${18} /></button></div>
    <div class="aree" ref=${d} onKeyDown=${muovi} onfocusin=${segui} onfocusout=${() => setFuoco(-1)}>${fuoco >= 0 && html`<i class="anello-area" style=${{ transform: `translateY(${fuoco * 47}px)` }} />`}<i class="fondo-area" style=${{ transform: `translateY(${Math.max(0, lista.indexOf(nav.area)) * 47}px)` }} />${lista.map((a) => { const ia = segnoIA(a); return html`<button type="button" key=${a} class=${"area" + (nav.area === a ? " su" : "")} aria-current=${nav.area === a ? "page" : null} aria-label=${[s(TITOLI[a]), ia?.testo].filter(Boolean).join(", ")} title=${ia?.testo ?? (stretta ? s(TITOLI[a]) : null)} onClick=${() => (nav.vista === CASA[a] ? scorri(document.querySelector(".strato:last-child"), 0) : nav.vai(a))}><${Icona} nome=${AREE[a][1]} />${!stretta && html`<span>${s(TITOLI[a])}</span>`}${ia && html`<i class=${`segno-ia area-${a} ${ia.tipo === "aspetta" ? "aspetta" : "ia-gira mini"}`} />`}</button>`; })}</div>
    <${PulsanteAggiorna} stretta=${stretta} /><button type="button" class=${"sincro" + (sincro.fallita || sincro.guasto ? " ferma" : "")} disabled=${sincro.inCorso} aria-label=${[s("Sincronizza"), sincro.stato, sincro.attesa].filter(Boolean).join(". ")} title=${stretta ? f("Sincronizza: %@", sincro.stato) : s(sincro.collegata ? "Scambia i dati con l'iPhone (⇧⌘S)" : "Collega l'iPhone")} onClick=${sincronizza} onContextMenu=${(e) => { e.preventDefault(); nav.chiedi("impostazione", "sync"); }}>
      ${sincro.inCorso ? html`<i class="gira" />` : html`<${Icona} nome="sync" />`}${!stretta ? html`<span><b>${s(sincro.inCorso ? "Sincronizzo…" : "Sincronizza")}</b><small>${sincro.stato}</small>${sincro.attesa && html`<small>${sincro.attesa}</small>`}</span>` : (sincro.fallita || sincro.guasto) && html`<i class="segno" />`}</button></nav>`;
}
/** Una richiesta arrivata con la sincronizzazione non cancella da sola: decide la persona (EraseAsked, apple/App/MorePrivacyAI.swift). */
export async function rispondiCancella(si) {
  const r = await scrivi(si ? "sync.erase.confirm" : "sync.erase.refuse");
  if (r?.erased) { ripulisci(); controllaResti(); }
}
const CancellaQui = () => html`<${Foglio} titolo="Cancellare tutto anche qui?" nuda chiudi=${() => {}}><p>${s("Un altro dispositivo collegato ha chiesto di cancellare tutti i tuoi dati. Se non sei stato tu, tieni i dati e controlla i dispositivi collegati in Sincronizzazione.")}</p>
  <footer class="comandi"><${Tasto} pericolo onClick=${() => rispondiCancella(true)}>${s("Cancella tutto qui")}<//><${Tasto} tipo="primario" autofocus onClick=${() => rispondiCancella(false)}>${s("Tieni i dati")}<//></footer><//>`;
export function Guscio({ prova, sola }) {
  const [, disegna] = useReducer((x) => x + 1, 0);
  alDisegno(disegna);
  applicaTema(impostazione("appearance.scheme", "system"));
  const main = useRef(), stretta = nav.stretta, prima = useRef(stretta), chat = usaColonna(), colonna = !sola && chat.su;
  // La pagina prende subito la larghezza finale e scivola al suo posto con la stessa curva della barra: i testi non si ricompongono a ogni fotogramma.
  useLayoutEffect(() => { if (prima.current === stretta || sola) return; prima.current = stretta; anima(main.current, [{ transform: `translateX(${stretta ? 140 : -140}px)` }, { transform: "none" }], "room"); }, [stretta]);
  // Un'area appena spenta non resta aperta.
  useEffect(() => { if (!aree().includes(nav.area)) nav.vai("today"); });
  useEffect(() => { chiudiAnnulla(); }, []);
  const chiudiErrore = () => mostraErrore(null);
  return html`<div class=${"guscio" + (sola ? " sola" : nav.stretta ? " stretto" : "") + (colonna ? " con-chat" : "")}>${!sola && html`<${Barra} />`}
    <main tabindex="-1" ref=${main} style=${{ right: (sola ? 0 : chat.spazio) + "px" }}>${prova && html`<div class="avviso-prova" role="note">${s("Dati di prova, inventati.")}</div>`}<${Palco} vista=${nav.vista} pagine=${PAGINE} /><${StrisciaFinestra} vista=${nav.vista} /></main>${!sola && html`<${Colonna} su=${colonna} />`}
    <${PulsantiFinestra} vista=${nav.vista} /><${BarraAnnulla} /><${PillolaTimer} />${nav.palette && html`<${Cerca} />`}${nav.tasti && html`<${ElencoTasti} />`}<${Guida} /><${Novita} /><${DomandaChiusura} />
    ${get("sync.erase.asked")?.asked && html`<${CancellaQui} />`}
    ${stato.errore && html`<${Foglio} titolo="Non è riuscito" chiudi=${chiudiErrore}><p>${s(stato.errore.message)}</p><footer class="comandi">${stato.errore.riprova && html`<${Tasto} onClick=${() => { const { riprova } = stato.errore; chiudiErrore(); riprova(); }}>Riprova<//>`}<${Tasto} tipo="primario" autofocus onClick=${chiudiErrore}>OK<//></footer><//>`}</div>`;
}
