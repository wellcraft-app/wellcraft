// La chat con la propria IA, nel pannello a destra (mac/App/AssistantPanel.swift): la colonna, la testata, il campo, chi risponde e le conversazioni passate.
import { useDettatura, TastoDetta, VoceSotto } from "./dettatura.js";
import { html, useEffect, useLayoutEffect, useReducer, useRef, useState } from "./terze/preact-htm.js";
import { alCambio, nellApp, notifica, sistema } from "./nucleo.js";
import { s, f, locale } from "./lingua.js";
import { piatto } from "./formati.js";
import { nav, areaDi, CASA, TITOLI, VISTE } from "./nav.js";
import { Icona, Tasto, MenuTasto, Foglio } from "./componenti.js";
import { anima, tempo, Presenza } from "./movimento.js";
import { ia, PROGRAMMI, etichetta, impegno, modelli, vociImpegno, vociModelli, vociPareri } from "./viste/impostazioni-ia-modelli.js";
import { NOMI, PAGINE, consentita, permessi } from "./assistente-pagine.js";
import { titoloDi } from "./assistente-ricerca.js";
import { motore, siAllega } from "./assistente-motore.js";
import { Allegato, Filo, cresce, invio } from "./assistente-filo.js";

export const assistente = {
  get disponibile() { return motore.disponibile; },
  /** Apre la chat con quel testo nel campo; lo invia la persona. Falso se il campo non c'è: chi ha passato il testo lo tiene. */
  chiedi: (testo = "", luogo) => motore.chiedi(testo, PAGINE[luogo] ? luogo : areaDi(nav.vista)),
};

/** «Rileggi con la tua IA»: c'è solo se la tua IA è collegata e può leggere il Diario. */
export const rileggeIA = () => (motore.disponibile && permessi().ha("mind", "read") ? () => motore.chiedi("", "mind") : null);

/** Lo spazio che la pagina tiene per sé accanto al pannello: due colonne comode. Con meno, il pannello le sta sopra e si apre solo a richiesta. */
const ACCANTO = 640;
/** Quanto toglie il pannello alla pagina, in pixel. */
export function usaColonna() {
  const [, su] = useReducer((x) => x + 1, 0); useEffect(() => { addEventListener("resize", su); return () => removeEventListener("resize", su); }, []);
  const ci_sta = innerWidth - (nav.stretta ? 84 : 224) >= motore.largo + ACCANTO; useLayoutEffect(() => { motore.posta(ci_sta); }, [ci_sta]);
  const su_ = motore.aperto(nav.area); return { su: su_, spazio: ci_sta && su_ ? motore.largo : 0 };
}
/** Dal generale al particolare: area, parte, singola voce. Solo ciò che si vede già nella testata. */
function punto() {
  const v = nav.vista, a = areaDi(v); if (!PAGINE[a] || v === CASA[a]) return null;
  return v === "trainExercises" ? [TITOLI[a], VISTE.trainStrength[1]].map(s).concat(document.querySelector(".pagina-esercizi .dettaglio-esercizio h2")?.textContent || []).join(", ") : [TITOLI[a], VISTE[v][1]].map(s).join(", ");
}
/** Nella barra: «aspetta» o «risponde» in una sezione che non si vede. */
export const segnoIA = (area) => { const x = nav.area !== area && PAGINE[area] && motore.segno(area); return x ? { tipo: x, testo: s(x === "aspetta" ? "La tua IA aspetta la tua conferma" : "La tua IA sta rispondendo") } : null; };

/** La colonna a destra della pagina. */
export function Colonna({ su }) {
  const a = nav.area; useLayoutEffect(() => { if (PAGINE[a]) motore.vai(a); }, [a]);
  useEffect(() => { motore.prepara(); ia.guarda().then(() => motore.assesta()); return alCambio(() => motore.segui()); }, []);
  // Tornando nell'app: Claude Code può essersi aggiornato nel frattempo. Al massimo ogni venti secondi, come sul Mac.
  useEffect(() => { const torna = () => { if (ia.scelta) motore.rilegge20(); }; addEventListener("focus", torna); return () => removeEventListener("focus", torna); }, []);
  useEffect(() => { if (su) motore.guarda(); }, [su]);
  // Anche dopo un clic o un tasto: l'esercizio aperto cambia dentro la pagina, senza che la colonna si ridisegni.
  const segui = () => { const x = punto(); if (x !== motore.punto) { motore.punto = x; notifica(); } }; useEffect(segui);
  useEffect(() => { const dopo = () => setTimeout(segui); addEventListener("click", dopo); addEventListener("keyup", dopo); return () => { removeEventListener("click", dopo); removeEventListener("keyup", dopo); }; }, []);
  return html`<${Presenza} su=${su} tipo="lato" ritmo="sheet" classe="ia-colonna"><aside class=${"ia-pannello area-" + motore.pagina} style=${{ width: motore.largo + "px" }} aria-label=${s(PAGINE[motore.pagina].titolo)}><${Bordo} /><${Pannello} /></aside><//>`;
}
/** Il bordo che si trascina per allargare o stringere il pannello. La larghezza resta. */
function Bordo() {
  const da = useRef(null), [preso, set] = useState(false), w = motore.largo;
  return html`<div class=${"ia-bordo" + (preso ? " preso" : "")} role="separator" aria-orientation="vertical" tabindex="0" aria-label=${s("Larghezza del pannello")} aria-valuenow=${w} aria-valuemin="360" aria-valuemax="640"
    onPointerDown=${(e) => { if (e.button) return; e.preventDefault(); e.currentTarget.setPointerCapture(e.pointerId); da.current = [e.clientX, w]; set(true); }} onPointerMove=${(e) => { if (da.current) motore.larghezza(da.current[1] - (e.clientX - da.current[0])); }}
    onLostPointerCapture=${() => { if (!da.current) return; da.current = null; set(false); motore.larghezza(motore.largo, true); }}
    onKeyDown=${(e) => { const d = { ArrowLeft: 40, ArrowUp: 40, ArrowRight: -40, ArrowDown: -40 }[e.key]; if (d) { e.preventDefault(); motore.larghezza(w + d, true); } }}><i /></div>`;
}
/** Si dà il cambio ciò che contiene, senza spostarsi (DeskMotion.turn): il vecchio esce in 0,09 s, poi entra il nuovo. */
function Cambio({ chi, classe = "", children }) {
  const l = useRef([]), d = useRef(), [, su] = useReducer((x) => x + 1, 0), u = l.current.at(-1);
  if (!u || u.k !== chi) l.current = [...(u && tempo("turnEsce") ? [{ ...u, via: true }] : []), { k: chi, c: children, nuovo: !!u }]; else u.c = children;
  useLayoutEffect(() => {
    const x = l.current.at(-1); if (!x.nuovo) return; x.nuovo = false; const e = d.current.lastElementChild, v = d.current.children.length > 1 ? d.current.firstElementChild : null;
    anima(e, [{ opacity: 0 }, { opacity: 1 }], "turnEntra", { delay: tempo("turnEsce") });
    if (v) anima(v, [{ opacity: 1 }, { opacity: 0 }], "turnEsce", { resta: true }).then(() => { if (l.current.at(-1) === x) { l.current = [x]; su(); } });
  }, [chi]);
  return html`<div class=${"ia-cambio " + classe} ref=${d}>${l.current.map((x) => html`<div key=${x.k} class=${x.via ? "via" : ""} inert=${!!x.via}>${x.c}</div>`)}</div>`;
}
const TastoIcona = ({ icona, nome, fai, lato = 18 }) => html`<button type="button" class="tasto tondo" aria-label=${s(nome)} title=${s(nome)} onClick=${fai}><${Icona} nome=${icona} lato=${lato} /></button>`;

function Pannello() {
  const p = motore.pagina, g = PAGINE[p], c = motore.corrente, puo = consentita(p, permessi()), elenco = motore.elenco, accetta = puo && !elenco && siAllega(p), [sopra, setSopra] = useState(false), entrate = useRef(0), d = useRef();
  const mostraElenco = (si) => { motore.elenco = si; notifica(); }, accetta_ = useRef(); accetta_.current = accetta ? c : null;
  // Nell'app i file lasciati arrivano da Windows, con il punto in cui stanno; nel browser dalla pagina.
  useEffect(() => {
    const T = nellApp && window.__TAURI__.event; if (!T) return; const dentro = (x, y) => { const r = d.current.getBoundingClientRect(), k = devicePixelRatio || 1; return x / k >= r.left && x / k <= r.right && y / k >= r.top && y / k <= r.bottom; };
    const via = [T.listen("file_lasciati", ({ payload: x }) => { setSopra(false); if (accetta_.current && Array.isArray(x.file) && dentro(x.x, x.y)) accetta_.current.allega(x.file.map(delComputer)); }),
      T.listen("tauri://drag-over", ({ payload: x }) => setSopra(!!accetta_.current && dentro(x.position.x, x.position.y))), T.listen("tauri://drag-leave", () => setSopra(false))];
    return () => via.forEach((x) => x.then((u) => u()));
  }, []);
  const web = nellApp ? {} : { onDragEnter: (e) => { e.preventDefault(); entrate.current++; setSopra(accetta); }, onDragOver: (e) => e.preventDefault(), onDragLeave: () => { if (--entrate.current <= 0) { entrate.current = 0; setSopra(false); } }, onDrop: (e) => { e.preventDefault(); entrate.current = 0; setSopra(false); if (accetta) c.allega([...e.dataTransfer.files].map(delBrowser)); } };
  return html`<div class="ia-dentro" ref=${d} ...${web} onKeyDown=${(e) => { if (e.key === "Escape" && !e.defaultPrevented) { e.preventDefault(); e.stopPropagation(); if (elenco) mostraElenco(false); else motore.mostra(false); } }}>
    <header class="ia-testata"><${Cambio} chi=${p + elenco}><h2><i />${s(elenco ? "Conversazioni" : g.titolo)}</h2><p>${s(elenco ? "Restano solo su questo Mac" : g.sotto)}</p><//>
      ${elenco ? html`<${TastoIcona} icona="back" nome="Torna alla conversazione" fai=${() => mostraElenco(false)} />` : html`${[...motore.sospese, ...motore.passate].some((x) => x.page === p) && html`<${TastoIcona} icona="doc" nome="Conversazioni" fai=${() => mostraElenco(true)} />`}${!c.vuota && html`<${TastoIcona} icona="plus" nome="Nuova conversazione" fai=${() => motore.fresca()} />`}`}
      <${TastoIcona} icona="x" nome="Chiudi la tua IA" fai=${() => motore.mostra(false)} /></header>
    <${Cambio} classe="ia-corpo" chi=${`${p}${elenco}${puo}${c.id}`}>${elenco ? html`<${Passate} />` : !puo ? html`<${Chiusa} p=${p} />` : html`<${Filo} c=${c} />`}<//>
    ${puo && !elenco && html`<${Scrivi} c=${c} key=${c.id} />`}
    ${sopra && html`<div class="ia-lascia" aria-hidden="true" />`}
    ${motore.avanzo && html`<${Foglio} titolo="Conversazioni" nuda chiudi=${() => { motore.avanzo = null; notifica(); }}><p>${motore.avanzo}</p><footer class="comandi"><${Tasto} tipo="primario" autofocus onClick=${() => { motore.avanzo = null; notifica(); }}>Va bene<//></footer><//>`}</div>`;
}
const delBrowser = (x) => ({ nome: x.name, byte: x.size, dati: async () => x });
const delComputer = (x) => ({ nome: x.nome, byte: x.byte, dati: async () => { const r = await sistema("leggi_dati", { percorso: x.percorso }); if (!r.ok) throw r.error; return new Blob([Uint8Array.from(atob(r.data), (y) => y.charCodeAt(0))]); } });
const permessiVai = () => nav.mostra("moreHome");
/** Lettura spenta: si dice che cosa manca e si va dove si accende. */
const Chiusa = ({ p }) => html`<div class="ia-chiusa"><${Icona} nome="lock" lato=${24} /><h3>${p === "today" ? s("La tua IA non può ancora leggere niente") : f("La tua IA non può leggere %@", s(NOMI[p]))}</h3><p>${s("Scegli tu, area per area, che cosa può leggere e che cosa può scrivere.")}</p><${Tasto} tipo="primario" onClick=${permessiVai}>Apri i permessi<//></div>`;

// ── Scrivere
const ESTENSIONI = ["pdf", "jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "tif", "tiff", "avif", "txt", "text", "md", "csv", "tsv"];
function Scrivi({ c }) {
  const d = useRef(), file = useRef(), niente = !c.bozza.trim() && !c.file.length, voce = useDettatura(c), scrivi = (t) => { c.bozza = t; notifica(); }, k = c.chat.pick.kind, allega = siAllega(c.chat.page);
  const manda = () => { if (!niente && !voce.viva && !c.prepara) { c.manda(c.bozza); d.current?.focus(); } };
  // Solo se lo ha chiesto la persona; il cursore va in fondo, dopo il testo arrivato dalla nota.
  useEffect(() => { if (!motore.voluto) return; motore.voluto = false; const e = d.current; e.focus(); e.setSelectionRange(e.value.length, e.value.length); }, [motore.fuoco]);
  useLayoutEffect(() => cresce(d.current, 8), [c.bozza, motore.largo]);
  const scegli = async () => { if (!nellApp) return file.current.click(); const r = await sistema("scegli_file", { titolo: s("Allega un file"), estensioni: ESTENSIONI, multiplo: true }); if (r.ok && r.data?.length) c.allega(r.data.map(delComputer)); };
  return html`<div class="ia-scrivi">${motore.punto && html`<div class="ia-punto" title=${s("La tua IA sa che sei qui")} role="img" aria-label=${f("La tua IA sa che sei in: %@", motore.punto)}><${Icona} nome="target" lato=${13} /><span><bdi>${motore.punto}</bdi></span></div>`}
    <div class="ia-scatola">${c.file.length > 0 && html`<div class="ia-allegati">${c.file.map((x) => html`<${Allegato} key=${x.id} x=${x} togli=${() => c.stacca(x)} />`)}<small>${s(motore.chiedePareri && new Set(motore.coppia.map((x) => x.kind)).size > 1 ? "Inviandolo, l’allegato arriva ad Anthropic e a OpenAI." : k === "claude" ? "Inviandolo, l’allegato arriva ad Anthropic, che fornisce Claude." : "Inviandolo, l’allegato arriva a OpenAI, che fornisce ChatGPT.")}</small></div>`}
      <div class="ia-campo"><textarea ref=${d} rows="1" placeholder=${s("Scrivi alla tua IA")} aria-label=${s("Messaggio alla tua IA")} value=${c.bozza} onInput=${(e) => { voce.cambiato(e.currentTarget.value); scrivi(e.currentTarget.value); }} onKeyDown=${(e) => { if (invio(e)) { e.preventDefault(); manda(); } }} />
        ${allega && html`<button type="button" class="ia-graffetta premi" aria-label=${s("Allega un file")} title=${s("Allega un PDF, una foto o un testo")} onClick=${scegli}><${Icona} nome="graffetta" lato=${21} /></button>`}
        ${allega && !nellApp && html`<input type="file" multiple hidden ref=${file} accept=${ESTENSIONI.map((x) => "." + x).join(",")} onChange=${(e) => { c.allega([...e.currentTarget.files].map(delBrowser)); e.currentTarget.value = ""; }} />`}
        <${TastoDetta} voce=${voce} leggi=${() => c.bozza} scrivi=${scrivi} />
        ${c.corre && niente ? html`<button type="button" class="ia-ferma premi" aria-label=${s("Ferma la tua IA")} onClick=${() => c.ferma()}>${s("Ferma")}</button>` : html`<button type="button" class="ia-invia premi" disabled=${niente || voce.viva || c.prepara > 0} aria-label=${s(c.corre ? "Metti in fila" : "Invia")} title=${s(c.corre ? "Metti in fila" : "Invia")} onClick=${manda}><${Icona} nome="send" lato=${18} /></button>`}</div></div>
    ${c.prepara > 0 && html`<p class="ia-sotto" role="status">${s("Preparo l’allegato: potrai inviare appena è pronto.")}</p>`}${c.rifiuto && html`<p class="ia-rifiuto" role="alert"><${Icona} nome="alert" lato=${14} /><span>${c.rifiuto}</span></p>`}<${ChiRisponde} c=${c} /><${VoceSotto} voce=${voce} /></div>`;
}
/** La riga sotto il campo: chi risponde e quanto si impegna. Un clic apre un menu. */
function ChiRisponde({ c }) {
  const p = c.chat.pick, m = modelli(p.kind).find((x) => x.id === p.model), altri = PROGRAMMI.filter((x) => !ia.pronti.has(x.id)), su = motore.chiedePareri, l = su ? motore.pareri : [];
  const scegli = (x) => motore.scegli(x), nome = (x) => html`<span>${x}</span><${Icona} nome="down" lato=${11} />`, forza = p.effort ? impegno(p.effort).toLowerCase() : s("predefinito");
  return html`<div class="ia-scelte"><div><span class="ia-modello" onPointerEnter=${() => motore.rilegge20()}><${MenuTasto} classe="ia-scelta" etichetta=${`${s("Chi risponde")}: ${etichetta(p)}`} aiuto="Scegli chi risponde" voci=${[...vociModelli(p, scegli), ...(altri.length ? [null, ...altri.map((x) => ({ testo: f("Collega %@…", x.nome), fai: permessiVai }))] : []), null, { testo: "Usa per le nuove chat", spento: JSON.stringify(p) === JSON.stringify(ia.preferita(c.chat.page)), fai: () => motore.preferisci(p) }]}>${nome(etichetta(p))}<//></span>
      ${m?.efforts.length > 0 && html`<${MenuTasto} classe="ia-scelta" etichetta=${`${s("Impegno")}: ${forza}`} aiuto="Quanto ragiona prima di rispondere" voci=${vociImpegno(m, p.effort, (e) => scegli({ ...p, effort: e }))}>${nome(f("Impegno: %@", forza))}<//>`}</div>
    ${motore.puoPareri && html`<${MenuTasto} classe=${"ia-scelta" + (su ? " accesa" : "")} destra etichetta=${[s("Chiedi un parere anche a…"), ...l.map(etichetta)].join(" ")} aiuto="Chiedi un parere anche a…" voci=${[...(su ? [{ testo: "Nessun parere", fai: () => { motore.chiedePareri = false; } }, null] : []), ...vociPareri(motore.opzioni, l, (x, si) => motore.consiglia(x, si)), null, { titolo: "Fino a 3. Leggono e basta, ognuno per conto suo; poi risponde chi hai scelto" }]}>${su && html`<${Icona} nome="tick" lato=${12} />`}${nome(s("Chiedi un parere anche a…"))}<//>`}</div>
    ${c.invece && html`<p class="ia-sotto">${f("%@ ora non è disponibile: risponde %@.", c.invece, etichetta(p))}</p>`}
    ${su && html`<div class="ia-sotto"><p>${f("Parere di %@. Partono %lld richieste ai tuoi abbonamenti.", l.map(etichetta).join(", "), motore.quanteRichieste(l.length))}</p>${c.delicata && html`<p>${s(c.intera ? "Questa volta chi dà un parere riceve anche la conversazione, con ciò che riguarda Salute e il Diario." : "Questa conversazione ha toccato Salute o il Diario: chi dà un parere riceve solo la domanda.")}</p><${Tasto} tipo="collega" onClick=${() => { c.intera = !c.intera; notifica(); }}>${c.intera ? "Solo la domanda" : "Passa anche questa conversazione"}<//>`}</div>`}`;
}

// ── Conversazioni passate
function Passate() {
  const [cerca, setCerca] = useState(""), [via, setVia] = useState(null), [nome, setNome] = useState(null), tutte = [...motore.sospese, ...motore.passate].filter((x) => x.page === motore.pagina), q = piatto(cerca), bozza = (c) => (c.messages.length ? "" : [motore.vive.get(c.id)?.bozza, motore.vive.get(c.id)?.fila[0]?.testo].find((t) => t?.trim())?.trim().split("\n")[0] ?? "");
  const trovate = q ? tutte.filter((c) => piatto(titoloDi(c) || bozza(c)).includes(q) || c.messages.some((m) => piatto(m.text).includes(q))) : tutte, quando = new Intl.DateTimeFormat(locale, { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  const salva = (c) => { motore.rinomina(c, nome.x); setNome(null); };
  return html`<div class="ia-passate"><label class="ia-cerca"><${Icona} nome="search" lato=${15} /><input type="text" placeholder=${s("Cerca nelle conversazioni")} aria-label=${s("Cerca nelle conversazioni")} value=${cerca} onInput=${(e) => setCerca(e.currentTarget.value)} /></label>
    <p class="ia-dove">${s("Sono salvate in una cartella del PC, non cifrate: chi usa il tuo account di Windows può leggerle.")}</p>
    <div class="ia-scorre"><ul>${!trovate.length && html`<li class="ia-nessuna">${s(tutte.length ? "Nessuna conversazione con queste parole" : "Nessuna conversazione")}</li>`}${trovate.map((x) => { const viva = motore.vive.get(x.id), c = viva?.chat ?? x, t = titoloDi(c) || bozza(c), stato = viva?.vuota ? s("Non inviato") : viva?.aspetta ? s("Aspetta la tua conferma") : viva?.corre ? s("Sta rispondendo") : null;
      return html`<li key=${c.id} class="ia-passata">${nome?.id === c.id ? html`<${Nome} x=${nome.x} cambia=${(y) => setNome(y === null ? null : { id: c.id, x: y })} salva=${() => salva(c)} />` : html`<button type="button" class="premi piatto" aria-current=${motore.corrente.id === c.id ? "true" : null} onClick=${() => motore.apri(c)}><b>${t || s("Solo allegati")}</b><small>${[quando.format(new Date(c.updated)), stato].filter(Boolean).join(", ")}</small></button>
        ${c.messages.length > 0 && html`<button type="button" class="tasto tondo" aria-label=${f("Rinomina la conversazione «%@»", t)} title=${s("Rinomina")} onClick=${() => setNome({ id: c.id, x: t })}><${Icona} nome="pencil" lato=${16} /></button>`}<button type="button" class="tasto tondo" aria-label=${f("Elimina la conversazione «%@»", t)} title=${s("Elimina")} onClick=${() => setVia(c)}><${Icona} nome="trash" lato=${17} /></button>`}</li>`; })}</ul></div>
    ${via && html`<${Foglio} titolo="Eliminare questa conversazione?" nuda chiudi=${() => setVia(null)}><p>${s("Non si può recuperare. Ciò che hai confermato resta in WellCraft.")}</p><footer class="comandi"><${Tasto} autofocus onClick=${() => setVia(null)}>Annulla<//><${Tasto} pericolo onClick=${() => { const c = via; setVia(null); motore.rimuovi(c); }}>Elimina<//></footer><//>`}</div>`;
}
function Nome({ x, cambia, salva }) {
  const d = useRef(); useEffect(() => { d.current.focus(); d.current.select(); }, []);
  return html`<input ref=${d} type="text" maxlength="120" aria-label=${s("Nome della conversazione")} value=${x} onInput=${(e) => cambia(e.currentTarget.value)} onKeyDown=${(e) => { if (e.key === "Enter") { e.preventDefault(); salva(); } else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); cambia(null); } }} /><${Tasto} onClick=${salva}>Salva<//>`;
}
