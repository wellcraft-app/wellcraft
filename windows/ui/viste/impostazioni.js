// «Impostazioni»: la tua IA, i tuoi dati, l'app (mac/App/MacSettingsHome.swift). La griglia è quella delle altre pagine, ma ferma: qui niente si sposta e niente si nasconde.
// Le voci si aprono nel loro riquadro; pagina propria solo per il Registro e le Preferenze.
import { html, useLayoutEffect, useRef, useState } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { nav, useRichiesta } from "../nav.js";
import { s, f } from "../lingua.js";
import { quanti } from "../formati.js";
import { Apribile, Glifo, Icona, Riquadro, Tasto, useChiudi } from "../componenti.js";
import { apertura } from "../apertura.js";
import { riquadro } from "../griglia.js";
import { Bacheca, Pagina } from "../bacheca.js";
import { sincro, fai } from "../sincro.js";
import { RIQUADRI } from "./impostazioni-elenco.js";
import { Scambia, peso, usaLarga } from "./impostazioni-parti.js";
import { TabellaPermessi } from "./impostazioni-permessi.js";
import { ia, PROGRAMMI, programma } from "./impostazioni-ia-modelli.js";
import { Collega, Predefiniti } from "./impostazioni-ia.js";
import { Cestino, NoteIA, Permessi, Profilo } from "./impostazioni-privacy.js";
import { DatiDiProva, Trasferimento, TuoiDati, Uscite, fraseUscite } from "./impostazioni-dati.js";
import { SchedaSincro } from "./impostazioni-sincro.js";
import { CondizioniAncora, Fonti, Librerie } from "./impostazioni-info.js";
import { Preferenze } from "./impostazioni-preferenze.js";
import { Registro, Scritto } from "./impostazioni-registro.js";
import { apriGuida, riassunto } from "./benvenuto-guida.js";

const GRIGLIA = [riquadro("permits", ["big"]), riquadro("program", ["high"]), riquadro("trash", ["small"]), riquadro("notes", ["small"]), riquadro("profile", ["small"]), riquadro("sync", ["wide"]), riquadro("settings", ["small"]), riquadro("privacy", ["full"]), riquadro("transfer", ["wide"]), riquadro("about", ["small"])];
const VOCI = Object.fromEntries(RIQUADRI.map(([id, titolo, icona]) => [id, { titolo, icona }])), NOMI = { permits: "Che cosa può fare la tua IA", settings: "Preferenze" }, nome = (id) => s(NOMI[id] ?? VOCI[id].titolo);
const Sotto = ({ children }) => html`<p class="sub imp-detto">${s(children)}</p>`;
/** Una parte di un riquadro largo: che cos'è, come sta adesso, che cosa si può fare. */
const Parte = ({ titolo, dettaglio, azione, voce, run }) => html`<div><b>${s(titolo)}</b><small title=${s(dettaglio)}>${s(dettaglio)}</small><${Tasto} tipo="collega" etichetta=${s(voce ?? azione)} onClick=${run}>${azione}<//></div>`;

/** Le righe prendono l'aria più grande che ci sta (ViewThatFits: 28, 22, 16, 12). */
function Programma({ apri }) {
  const d = useRef(), [aria, setAria] = useState(12), p = programma(ia.scelta);
  useLayoutEffect(() => {
    const e = d.current, posto = e.closest(".posto"), box = e.closest(".riquadro"); if (!posto || !box) return;
    const prova = () => { const righe = [...e.querySelectorAll(".imp-linea")], ora = parseFloat(e.style.getPropertyValue("--aria")), senza = e.getBoundingClientRect().bottom - box.getBoundingClientRect().top + 16 - righe.length * 2 * ora, spazio = parseFloat(posto.style.height); setAria([28, 22, 16, 12].find((a) => senza + righe.length * 2 * a <= spazio) ?? 12); };
    prova(); const o = new ResizeObserver(prova); o.observe(posto); return () => o.disconnect();
  }, [ia.scelta]);
  const linea = (t, dett, run) => html`<button type="button" class="imp-linea" key=${t} onClick=${run}><span><b>${s(t)}</b><small>${s(dett)}</small></span><${Icona} nome="chev" lato=${16} /></button>`;
  return html`<div class="imp-programma" ref=${d} style=${{ "--aria": aria + "px" }}><b class="grande">${p?.nome ?? s("Nessuna")}</b><small>${s(p ? "Attiva in WellCraft, con il tuo abbonamento." : "Collega Claude o ChatGPT con il tuo abbonamento.")}</small>
    ${PROGRAMMI.filter((x) => x.id !== ia.scelta).map((x) => linea(x.nome, "Puoi passare a questa quando vuoi", apri))}${linea("Usala anche dalla sua app", "Claude, ChatGPT o un altro programma", apri)}${linea("Registro della tua IA", "Ogni lettura e ogni modifica, con «Annulla»", () => nav.mostra("aiLog"))}</div>`;
}
/** Che cosa dice un riquadro chiuso. */
function Chiuso({ id, apri }) {
  switch (id) {
    case "program": return html`<${Programma} apri=${apri} />`;
    case "trash": { const n = get("trash.list")?.length ?? 0; return html`<${Sotto}>${n === 0 ? "Niente da recuperare" : quanti(n, "1 voce da recuperare", "%lld voci da recuperare")}<//>`; }
    case "notes": { const n = (get("context.list")?.notes ?? []).filter((x) => x.status === "proposed").length; return html`<${Sotto}>${n === 0 ? "Ciò che ricorda di te" : f("%lld da confermare", n)}<//>`; }
    case "profile": return html`<${Sotto}>Obiettivi e punti fermi, per la tua IA<//>`;
    case "sync": { const viva = sincro.collegata && !sincro.inPausa;
      return html`<div class="imp-parti"><${Parte} titolo=${sincro.titolo} dettaglio=${sincro.collegata ? sincro.ultimo : "Telefono e Mac si scambiano i dati, cifrati."} azione=${viva ? "Sincronizza ora" : sincro.inPausa ? "Rivedi" : "Collega"} run=${() => (viva ? fai("ora") : apri())} />
        ${sincro.collegata && html`<${Parte} titolo="Un altro dispositivo" dettaglio="Si collega con un codice." azione="Collega" voce="Collega un altro dispositivo" run=${apri} />`}</div>`; }
    case "privacy": { const n = (get("privacy.get")?.choices ?? []).filter((c) => c.kind === "consent" && c.granted).length;
      return html`<div class="imp-parti"><${Parte} titolo="Permessi e informativa" dettaglio=${n === 0 ? "Nessun permesso dato" : quanti(n, "1 permesso dato", "%lld permessi dati")} azione="Rivedi" voce="Rivedi permessi e informativa" run=${apri} />
        <${Parte} titolo="I tuoi dati" dettaglio=${`${peso(get("settings.storage")?.total_bytes ?? 0)} ${s("su questo Mac")} · ${fraseUscite()}`} azione="Rivedi" voce="Rivedi i tuoi dati" run=${apri} /></div>`; }
    case "transfer": return html`<div class="imp-parti"><${Parte} titolo="Esporta" dettaglio="Una copia di tutto, o una sola area." azione="Scegli" voce="Scegli che cosa esportare" run=${apri} /><${Parte} titolo="Importa" dettaglio="Da una copia o da un file di sedute." azione="Scegli" voce="Scegli che cosa importare" run=${apri} /></div>`;
    default: return html`<${Sotto}>Da dove vengono dati, esercizi e formule<//>`;
  }
}

const Meta = ({ titolo, dettaglio, children }) => html`<section class="imp-meta"><h2>${s(titolo)}</h2><small>${s(dettaglio)}</small>${children}</section>`;
/** Ciò che un passo apre resta nel riquadro, e «Indietro» torna al passo prima. */
function Passi({ base, altri }) {
  const [dove, vai] = useState(null);
  return html`<${Scambia} chi=${dove}>${dove ? altri[dove](() => vai(null)) : base(vai)}<//>`;
}
function Contenuto({ id }) {
  const larga = usaLarga(), due = larga >= 760 ? " due" : "";
  switch (id) {
    case "program": return html`${ia.scelta && html`<${Predefiniti} />`}<${Collega} />`;
    case "trash": return html`<${Cestino} />`;
    case "notes": return html`<${NoteIA} />`;
    case "profile": return html`<${Profilo} />`;
    case "sync": return html`<div class="imp-stretto"><${SchedaSincro} /></div>`;
    case "privacy": return html`<div class=${"imp-colonne imp-meta-privacy" + due}><${Meta} titolo="Permessi e informativa" dettaglio="I testi e le tue scelte"><${Permessi} /><//>
      <${Meta} titolo="I tuoi dati" dettaglio="Dove stanno e che cosa è uscito"><${Passi} base=${(vai) => html`<${TuoiDati} vai=${vai} />`} altri=${{ s3c: (via) => html`<${Uscite} indietro=${via} />` }} /><//></div>`;
    case "transfer": return html`<div class=${"imp-colonne imp-meta-dati" + due}><${Trasferimento} /><${DatiDiProva} /></div>`;
    default: return html`<${CondizioniAncora} /><${Passi} base=${(vai) => html`<${Fonti} vai=${vai} guida=${() => apriGuida()} />`} altri=${{ librerie: (via) => html`<${Librerie} indietro=${via} />` }} />`;
  }
}
/** Un riquadro aperto: titolo, «Chiudi» e il contenuto. */
function Pannello({ id }) {
  const chiudi = useChiudi(), { titolo, icona } = VOCI[id];
  return html`<div class="imp-pannello"><header><${Glifo} nome=${icona} area="today" lato=${32} /><h2>${s(titolo)}</h2><${Tasto} tipo="collega" etichetta=${f("Chiudi %@", s(titolo))} onClick=${chiudi}>Chiudi<//></header><${Contenuto} id=${id} /></div>`;
}

function Impostazioni() {
  const [aperto, setAperto] = useState(null), mostra = (id) => apertura.lascia(() => setAperto(id));
  useRichiesta({ impostazione: (id) => setAperto(VOCI[id] ? id : null) });
  const contenuto = (id) => {
    if (id === "permits") return html`<${Riquadro} icona="lock" titolo=${NOMI.permits}><div class="imp-che-cosa"><${Sotto}>Scegli area per area. Puoi cambiare idea quando vuoi.<//><${TabellaPermessi} righe=${[66, 60, 54, 48]} /></div><//>`;
    if (id === "settings") return html`<${Riquadro} icona="gear" titolo=${NOMI.settings} azione=${["Apri", "Apri Preferenze", () => nav.mostra("settings")]}><div class="imp-due-righe"><${Sotto}>Aspetto, unità, lingua, aree visibili, promemoria<//><${Tasto} tipo="collega" title=${riassunto()} onClick=${() => apriGuida()}>Rifai la guida<//></div><//>`;
    const apri = () => mostra(id);
    return html`<${Apribile} aperto=${aperto === id ? { id } : null} titolo=${VOCI[id].titolo} chiudi=${() => setAperto((x) => (x === id ? null : x))} pannello=${() => html`<${Pannello} id=${id} />`}>
      <${Riquadro} icona=${VOCI[id].icona} titolo=${VOCI[id].titolo} azione=${[id === "program" ? "Cambia" : "Apri", f("Apri %@", s(VOCI[id].titolo)), apri]}><${Chiuso} id=${id} apri=${apri} /><//><//>`;
  };
  return html`<${Pagina} area="more" titolo="Impostazioni" larga=${2600}><div class="imp-casa"><${Bacheca} pagina="impostazioni" riquadri=${GRIGLIA} nome=${nome} fissa riga=${138} contenuto=${contenuto} /></div><//>`;
}

/** Le pagine di questo blocco: vista → componente. */
export const PAGINE = { moreHome: Impostazioni, settings: Preferenze, aiLog: Registro, aiWritten: Scritto };
/** I riquadri che si possono aggiungere a Oggi (vedi oggi-extra.js): nessuno. */
export const EXTRA = [];
