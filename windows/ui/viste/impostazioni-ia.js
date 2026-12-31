// «Con quale IA parli» (mac/App/AssistantDefaults.swift e AssistantConnect.swift). Qui si sceglie e si controlla; l'accesso si fa nel programma ufficiale, mai in WellCraft.
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { sistema, nellApp } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { annuncia } from "../annuncio.js";
import { Scheda, Tasto, Segmenti, Spunta, Icona, MenuTasto } from "../componenti.js";
import { Presenza } from "../movimento.js";
import { ia, PROGRAMMI, SEZIONI, programma, modelli, breve, etichetta, uguale, impegno, vociModelli, vociImpegno, vociPareri } from "./impostazioni-ia-modelli.js";
import { copia, usaLarga } from "./impostazioni-parti.js";
import { guidaIA, comando, configurazione } from "./impostazioni-ia-testi.js";

const apri = (url) => (nellApp ? sistema("apri_indirizzo", { url }) : null);
export const Rimando = ({ url, children }) => html`<a class="tasto collega imp-rimando" href=${url} target="_blank" rel="noreferrer" onClick=${(e) => { if (nellApp) { e.preventDefault(); apri(url); } }}>${s(children)}</a>`;
const T = ({ children, sub, classe = "" }) => html`<p class=${`imp-ia-testo${sub ? " sub" : ""} ${classe}`}>${typeof children === "string" ? s(children) : children}</p>`;
/** Un titolo che apre e chiude ciò che sta sotto (DisclosureGroup). */
export function Svela({ titolo, aperto = false, children }) {
  const [su, set] = useState(aperto);
  return html`<div class="imp-svela"><button type="button" aria-expanded=${su} onClick=${() => set(!su)}><span class=${"freccia" + (su ? " su" : "")}><${Icona} nome="chev" lato=${9} /></span>${s(titolo)}</button><${Presenza} su=${su} ritmo="fade">${su && html`<div class="imp-svelato">${children}</div>`}<//></div>`;
}

// ── Per le nuove chat: programma, modello e impegno.
function RigaModello({ pagina, titolo }) {
  const propria = pagina ? ia.propria(pagina) : null, p = propria ?? ia.ricordata(ia.scelta ?? "claude"), m = modelli(p.kind).find((x) => x.id === p.model), nome = titolo ? s(titolo) : s("Tutte le sezioni"), pari = !!pagina && !propria, metti = (x) => ia.preferisci(x, pagina);
  return html`<div class="imp-modello"><div><span>${nome}</span>
    <${MenuTasto} classe="tasto normale imp-menu" etichetta=${f("Modello, %@", nome) + ": " + (pari ? s("Uguale per tutte") : etichetta(p))} testo=${pari ? "Uguale per tutte" : etichetta(p)} voci=${[...(pagina ? [{ testo: "Uguale per tutte", scelto: pari, fai: () => ia.preferisci(null, pagina) }, null] : []), ...vociModelli(pari ? null : p, metti)]} />
    ${!pari && m?.efforts.length > 0 && html`<${MenuTasto} classe="tasto normale imp-menu" etichetta=${f("Impegno, %@", nome)} testo=${f("Impegno: %@", p.effort ? impegno(p.effort).toLowerCase() : s("predefinito"))} voci=${vociImpegno(m, p.effort, (e) => metti({ ...p, effort: e }))} />`}</div>
    ${!pari && p.kind === "claude" && m && breve(m) && html`<${T} sub classe=${pagina ? "rientra" : ""}>Sempre l’ultima versione.<//>`}</div>`;
}
export function Predefiniti() {
  useEffect(() => { ia.guarda().then(() => ia.rileggi()); }, []);
  const accese = ia.pareri;
  return html`<div class="imp-predefiniti"><${Scheda} titolo="Per le nuove chat"><${RigaModello} />
      <${Svela} titolo="Un modello diverso per sezione" aperto=${SEZIONI.some(([k]) => ia.propria(k))}>${SEZIONI.map(([k, t]) => html`<${RigaModello} key=${k} pagina=${k} titolo=${t} />`)}<//>
      <${T} sub>Se cambi modello dentro una chat, vale solo per quella.<//><//>
    ${ia.scelte.length > 0 && html`<${Scheda} titolo="Pareri di altri modelli"><div class="imp-modello"><div><span>${s("Di solito a")}</span><${MenuTasto} classe="tasto normale imp-menu" etichetta="A chi chiedere un parere" testo=${accese.length ? accese.map(etichetta).join(", ") : "L’altro programma"} voci=${vociPareri(ia.scelte, accese, (x, si) => { ia.pareri = [...accese.filter((y) => !uguale(x, y)), ...(si ? [x] : [])]; })} /></div></div>
      <${Spunta} titolo="Scrivi sempre la risposta finale" acceso=${ia.finaleSempre} cambia=${(v) => { ia.finaleSempre = v; }} />
      <${T} sub>Nella chat scegli «Chiedi un parere anche a…». Ogni modello risponde per conto suo; poi chi risponde in quella chat li legge e scrive la risposta finale. Con un parere partono 3 richieste, con due 4, con tre 5.<//><//>`}</div>`;
}

// ── Collegare la propria IA: nel primo avvio e qui.
export function Collega({ largo }) {
  const [chi, setChi] = useState(ia.scelta ?? "claude"), [stato, setStato] = useState("checking"), [giro, setGiro] = useState(0), [nota, setNota] = useState(null), [percorsi, setPercorsi] = useState(undefined);
  const p = programma(chi), controllato = ia.controllato(chi), larga = usaLarga(), due = largo ?? larga >= 760;
  useEffect(() => { let vivo = true; setStato("checking"); ia.stato(chi).then((x) => vivo && setStato(x)); return () => { vivo = false; }; }, [chi, giro]);
  useEffect(() => { sistema("percorsi_ia").then((r) => setPercorsi(r.ok && r.data.server && r.data.archivio ? r.data : !nellApp ? { server: "C:\\Programmi\\WellCraft\\wellcraft-mcp.exe", archivio: "C:\\Utenti\\prova\\WellCraft\\wellcraft.db" } : null)); }, []);
  const detto = (t) => { setNota(s(t)); annuncia(s(t)); }, copiato = async (t, fatto) => detto((await copia(t)) ? fatto : "Non riesco a copiare il testo.");
  const ancora = html`<${Tasto} tipo="collega" onClick=${() => setGiro(giro + 1)}>Controlla di nuovo<//>`;
  return html`<div class=${"imp-colonne imp-collega" + (due ? " due" : "")}>
    <${Scheda} titolo="Parla con la tua IA in WellCraft"><${T} sub>Usi l’abbonamento che hai già. Prima di scrivere ti mostra che cosa cambia e aspetta la tua conferma.<//>
      <${Segmenti} voci=${PROGRAMMI.map((x) => [x.id, x.nome])} scelta=${chi} cambia=${setChi} nome="Con quale IA parli" />
      <div class="imp-ia-stato" aria-live="polite">${stato === "checking" ? html`<p class="imp-ia-testo sub"><i class="imp-gira" />${s("Controllo…")}</p>` : stato === "ready" ? html`<p class="imp-ia-testo"><${Icona} nome="tick" lato=${16} />${f("%@ è installato e collegato al tuo account", p.programma)}</p>`
        : stato === "missing" ? html`<${T}>${f(percorsi ? "Non trovo %@, il programma ufficiale che serve qui. Installalo dal sito, oppure copia il testo qui sotto e fatti guidare." : "Non trovo %@, il programma ufficiale che serve qui. Installalo dal sito.", p.programma)}<//><div class="fila"><${Rimando} url=${p.sito}>Apri il sito ufficiale<//>${ancora}</div>`
          : html`<${T}>${f("%@ c’è, ma non è collegato al tuo account. Apri il Terminale, scrivi «%@» e segui i passaggi.", p.programma, p.accesso)}<//><div class="fila"><${Tasto} tipo="collega" onClick=${() => copiato(p.accesso, "Comando copiato: incollalo nel Terminale.")}>Copia il comando<//>${ancora}</div>`}</div>
      <hr />
      <div class="imp-ia-gruppo"><${T}>${chi === "claude" ? "I tuoi messaggi, gli allegati e ciò che Claude legge per risponderti arrivano ad Anthropic." : "I tuoi messaggi, gli allegati e ciò che ChatGPT legge per risponderti arrivano a OpenAI."}<//>
        <${T} sub>Se cambi programma a metà di una conversazione, il nuovo riceve anche ciò che vi siete già detti, tranne le aree che nel frattempo hai chiuso.<//>
        <${T} sub>Con «Chiedi un parere anche a…» ogni modello scelto riceve la domanda e la conversazione, con gli allegati. Se avete toccato Salute o il Diario riceve solo la domanda. Consumi gli abbonamenti di tutti.<//></div>
      <div class="imp-ia-gruppo largo"><${T}>Se usi un piano personale, controlla che i tuoi dati non servano ad addestrare i modelli.<//>
        ${chi === "chatgpt" && html`<${T} sub>In ChatGPT: Impostazioni, Controlli dei dati, spegni «Migliora il modello per tutti». In Codex spegni anche «Include environments».<//>`}
        <div class="fila larga"><${Rimando} url=${chi === "claude" ? "https://claude.ai/settings/data-privacy-controls" : "https://chatgpt.com/"}>Apri le impostazioni<//><${Spunta} titolo="Ho controllato" acceso=${controllato} cambia=${(v) => ia.segnaControllato(chi, v)} /></div>
        <${T} sub>WellCraft non può vedere questa scelta: la controlli tu.<//></div>
      ${ia.scelta === chi ? html`<div class="fila">${stato === "ready" && html`<b class="imp-attiva"><${Icona} nome="tick" lato=${16} />${s("Attiva in WellCraft")}</b>`}<span class="spazio" /><${Tasto} tipo="collega" onClick=${() => ia.usa(null)}>Non usarla più qui<//></div>`
        : stato === "ready" && html`<div><${Tasto} tipo="primario" disabled=${!controllato} onClick=${() => ia.usa(chi)}>${f("Usa %@ in WellCraft", p.nome)}<//></div>${!controllato && html`<${T} sub>Segna «Ho controllato» per continuare.<//>`}`}<//>
    <${Scheda} titolo="Usala anche dalla sua app">
      ${percorsi === null ? html`<${T} sub>In questa copia dell'app manca il collegamento: scarica di nuovo WellCraft.<//>` : percorsi && html`<${T} sub>Copia questo testo e incollalo in una chat nuova di Claude o ChatGPT. Ti guida lei, un passo alla volta.<//>
        <div class="fila larga"><${Tasto} tipo=${stato === "ready" ? "normale" : "primario"} onClick=${() => copiato(guidaIA(percorsi), "Testo copiato: incollalo in una chat nuova.")}>Copia il testo<//></div>${nota && html`<p class="imp-ia-testo sub" role="status">${nota}</p>`}`}
      <${Svela} titolo="Altre IA"><${T} sub>Muse e altri programmi possono leggere e scrivere in WellCraft dalla loro finestra. «Chiedi», qui dentro, funziona con Claude e ChatGPT.<//>
        <${T} sub>In Muse scrivi /settings e spegni «Contributor mode» prima di collegarlo: finché è acceso, le sue condizioni vietano di inviare dati personali.<//>
        ${percorsi && html`<div class="fila larga"><${Tasto} tipo="collega" onClick=${() => copiato(comando(percorsi), "Comando copiato: incollalo nel Terminale.")}>Copia per Claude Code<//><${Tasto} tipo="collega" onClick=${() => copiato(configurazione(percorsi), "Configurazione copiata: incollala nelle impostazioni MCP dell'app.")}>Copia per altre app<//></div>`}<//><//></div>`;
}
