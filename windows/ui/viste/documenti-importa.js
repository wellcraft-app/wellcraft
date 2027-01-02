// «Importa documenti» (mac/App/MacDocsBulk.swift): tanti file, una schermata. A sinistra l'elenco, a destra l'originale e i suoi dati.
// Nessun passaggio, nessuna finestra sopra: ogni documento si guarda e si conferma con un tocco solo.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { useTrapasso } from "../movimento.js";
import { get, aggiorna, leggi as chiedi, prova, sistema, nellApp, mostraErrore } from "../nucleo.js";
import { s, f, specie } from "../lingua.js";
import { Gira } from "../assistente-filo.js";
import { ia } from "./impostazioni-ia-modelli.js";
import { Avviso, HO_CONTROLLATO, TestoRiordinato, lettura, puoLeggere } from "./documenti-ia.js";
import { quanti, dataAnno } from "../formati.js";
import { Foglio, Icona, Menu, MenuTasto, Segmenti, Tasto, useLarga } from "../componenti.js";
import { annuncia } from "../annuncio.js";
import { rimandata } from "../rimandata.js";
import { primaDiChiudere, chiediPrimaDiChiudere } from "../chiusura.js";
import { coda, cartella, estensioniDi, dataScritta, dataMostrata, firma } from "./documenti-coda.js";
import { FileVisto } from "./documenti-vista.js";
import { TIPI_DOCUMENTO, fileQui, useLasciati, pieno, conQuello, apriFile } from "./salute-comune.js";
import { scegliDocumento } from "./salute-moduli.js";

// ── Le correzioni a mano, per documento. Restano qui finché non sono scritte, anche cambiando documento o chiudendo la schermata; quelle che non si possono
// usare (senza nome, o con una data che non è una data) restano anche dopo, perché nell'archivio c'è ancora il valore di prima.
const correzioni = new Map(), NON_LETTI = "Non riesco a leggere i documenti in arrivo: la correzione non è salvata. Riprova.";
/** Che cosa impedisce di usare ciò che è scritto. In Salute una data vuota non è un errore: il documento aspetta. */
const sbagliata = (v) => (!pieno(v.titolo) ? "Scrivi un nome per il documento." : pieno(v.data) && !dataScritta(v.data) ? "La data del documento non è valida." : null);
const campiDi = (d) => ({ titolo: d.title ?? "", tipo: d.kind ?? "", data: dataMostrata(d.date), autore: d.author ?? "", testo: d.text ?? "" });
/** Ciò che si vede di un documento, per accorgersi se intanto è cambiato. */
const visibile = (v) => JSON.stringify([v.titolo.trim(), v.tipo, dataScritta(v.data), v.autore.trim()]);
const VIA = "Questo documento non è più fra quelli da controllare.", ALTRI_DATI = "Questo documento è cambiato in un’altra finestra: guardalo e conferma di nuovo.";
/** `null` se non si è scritta: l'errore è già a schermo. «via» se il documento non è più in coda, «altro» se un campo non toccato qui era cambiato altrove. */
async function scriviCorrezione(k) {
  const c = correzioni.get(k); if (!c) return true; const { v, area, era, toccati } = c;
  // Il suo numero può essere passato a un altro documento: si guarda che sia ancora lui. Se non c'è più, non c'è niente da correggere.
  const l = await chiedi("labs.queue.list", { area }), d = l?.find((x) => firma(x) === k && x.state !== "done"); if (!l) { mostraErrore({ code: "store", message: NON_LETTI }); return null; } if (!d) { correzioni.delete(k); return "via"; }
  // Solo i campi cambiati qui, e solo se si possono usare: una data a metà non è una data tolta. Gli altri possono essere stati corretti in un'altra finestra.
  const cambiati = Object.keys(v).filter((q) => toccati.has(q) && v[q] !== era[q]), suoi = { titolo: pieno(v.titolo) && { title: v.titolo }, tipo: { kind: v.tipo }, data: (!pieno(v.data) || dataScritta(v.data)) && { date: dataScritta(v.data) }, autore: { author: v.autore }, testo: c.testo && { text: v.testo } };
  const a = Object.assign({}, ...cambiati.map((q) => suoi[q] || {}));
  let ora = campiDi(d); if (Object.keys(a).length) { const r = await prova("labs.queue.set", { id: d.id, ...a }); if (!r.ok) { mostraErrore(r.error); return null; } ora = r.data?.id ? campiDi(r.data) : { ...ora, ...Object.fromEntries(cambiati.filter((q) => suoi[q]).map((q) => [q, v[q]])) }; }
  // Ciò che è nell'archivio non è più «toccato»: da qui segue di nuovo le altre finestre, salvo ciò che intanto si è riscritto. Ciò che si è scritto resta com'è a schermo.
  const c2 = correzioni.get(k) ?? c, nuovi = {};
  for (const q of Object.keys(ora)) {
    const mio = cambiati.includes(q); if ((mio && !suoi[q]) || c2.v[q] !== v[q]) { if (mio && suoi[q]) era[q] = ora[q]; continue; }
    if (!mio && ora[q] !== era[q]) nuovi[q] = ora[q]; era[q] = ora[q]; toccati.delete(q);
  }
  const altro = Object.keys(nuovi).length > 0; if (altro) { c2.v = { ...c2.v, ...nuovi }; c2.segui(nuovi); }
  if (correzioni.get(k) === c && !sbagliata(c.v)) correzioni.delete(k); return altro ? "altro" : true;
}
const salvaCorrezioni = async () => { for (const k of [...correzioni.keys()]) if ((await scriviCorrezione(k)) === null) return null; return true; };
primaDiChiudere(salvaCorrezioni);
chiediPrimaDiChiudere(() => [...correzioni.values()].some((c) => sbagliata(c.v)) && "In un documento importato c’è una correzione che non si può salvare.");

const iconaDi = (d) => (d.file_type === "image" ? "photo" : d.file_type === "text" ? "note" : "doc");
export function Importa({ area, chiudi, file }) {
  const [scelto, setScelto] = useState(null), [annulla, setAnnulla] = useState(null), [d, w] = useLarga(), l = coda.elenco(area), restano = l.filter((x) => x.state !== "done"), stretta = w > 0 && w < 820, salute = area === "health";
  const ora = l.find((x) => x.id === scelto && x.state !== "done") ?? (stretta ? null : restano.find((x) => x.state === "ready") ?? restano[0]), sopra = useLasciati((q) => coda.prendi(q, area));
  // Solo quando sceglie la persona: `withAnimation(DeskMotion.pop) { chosen = … }` (MacDocs.swift:118, MacDocsBulk.swift:116 e 179).
  useTrapasso(() => d.current, scelto, "pop", { sfuma: ":scope .controlla" });
  // Una cartella da guardare, solo se la persona la sceglie: si guarda ogni volta che si apre questa schermata.
  const [guardata, setGuardata] = useState(null), nuovi = async () => { if (coda.prende) return; const r = await sistema("file_nuovi", { area, estensioni: [...estensioniDi(area), "zip"] }); if (r.ok && r.data?.length) await coda.prendi(r.data, area); };
  const guarda = async () => { const r = await sistema("guarda_cartella", { area, titolo: s("Guarda questa cartella") }); if (r.ok && r.data) { setGuardata(r.data); nuovi(); } else if (!r.ok) mostraErrore(r.error); }, smetti = async () => { const r = await sistema("non_guardare", { area }); if (r.ok) setGuardata(null); else mostraErrore(r.error); };
  useEffect(() => { (async () => { coda.riprendi(area); if (file?.length) await coda.prendi(file, area); if (!nellApp) return; const r = await sistema("cartella_guardata", { area }); if (r.ok && r.data) { setGuardata(r.data); await nuovi(); } else if (!r.ok) mostraErrore(r.error); })(); }, []);
  const sfoglia = async () => { const q = await scegliDocumento([...estensioniDi(area), "zip"], true); if (q.length) coda.prendi(q, area); };
  const cosi = restano.filter((x) => x.state === "new" && (!salute || x.date)), pronti = restano.filter((x) => x.state === "ready").length, inAttesa = restano.some((x) => ["new", "failed"].includes(x.state)), legge = lettura.area === area, puo = puoLeggere(area);
  /** Con una correzione che non si può usare ci si ferma lì: entrerebbe, o si leggerebbe, il valore di prima, e ciò che è scritto andrebbe perso. */
  const ferma = (lista) => { for (const x of lista) { const c = correzioni.get(firma(x)), no = c && sbagliata(c.v); if (no) { setScelto(x.id); mostraErrore({ code: "invalid_argument", message: no }); return true; } } return false; };
  const leggi = async (uno) => { const scelti = uno ? [uno] : restano.filter((x) => ["new", "failed"].includes(x.state)); if (ferma(scelti) || (await salvaCorrezioni()) === null) return;
    for (const x of scelti) correzioni.delete(firma(x));   // da qui vale ciò che torna dalla lettura
    lettura.leggi(area, scelti, !!uno); };
  const conto = [quanti(l.length, "1 documento", "%lld documenti"), pronti > 0 && f("%lld da controllare", pronti), l.length > restano.length && f("%lld fatti", l.length - restano.length)].filter(Boolean).join(" · ");
  const tutti = async () => {
    if (ferma(cosi)) return; const visti = new Map(cosi.map((x) => [firma(x), visibile(correzioni.get(firma(x))?.v ?? campiDi(x))])); if ((await salvaCorrezioni()) === null) return;
    // Vale ciò che si vede: se uno è cambiato in un'altra finestra non entra nessuno, lo si mostra e si chiede di confermare di nuovo.
    const l = (await coda.adesso(area)).filter((x) => visti.has(firma(x)) && x.state === "new" && (!salute || x.date)), altro = l.find((x) => visibile(campiDi(x)) !== visti.get(firma(x)));
    if (altro) { setScelto(altro.id); mostraErrore({ code: "stale", message: s(ALTRI_DATI) }); aggiorna(); return; }
    for (const x of l) await coda.controlla(x, area);
    setScelto(null);
  }, chiediAnnullo = async () => setAnnulla(await coda.conto(area));
  const stato = (x) => ({ done: ["check", s("Controllato")], reading: ["clessidra", s("Sta leggendo…")], ready: ["occhio", s("Da controllare")], failed: ["alert", f("Non riuscito: %@", s(x.trouble ?? ""))] }[x.state] ?? [iconaDi(x), s(!x.date && salute ? "Manca la data" : "In attesa")]);
  return html`<section ref=${d} class=${`importa area-${area}${sopra ? " sopra" : ""}`}><header><div><h2>${s("Importa documenti")}</h2>${l.length > 0 && html`<small>${conto}</small>`}</div>
      ${restano.length > 0 && (legge ? html`<${Gira} mini /><${Tasto} onClick=${() => lettura.ferma()}>Ferma<//>` : puo && inAttesa && html`<${Tasto} tipo="primario" onClick=${() => leggi()}>Riordina con la tua IA<//>`)}${l.length > 0 && cosi.length > 0 && !legge && html`<${Tasto} onClick=${tutti}>${cosi.length === 1 ? "Aggiungi 1 documento così com’è" : f("Aggiungi %lld documenti così come sono", cosi.length)}<//>`}<${MenuTasto} testo="Altro" classe="tasto normale" destra voci=${[{ testo: "Aggiungi file…", fai: sfoglia }, guardata ? { testo: f("Non guardare più «%@»", guardata), fai: smetti } : { testo: "Guarda una cartella…", fai: guarda }, ...(l.length ? [null, { testo: "Annulla importazione…", pericolo: true, fai: chiediAnnullo }] : [])]} /><${Tasto} onClick=${chiudi}>Chiudi<//></header>
    ${inAttesa && !legge && puo && html`<p class="sub nota-piccola">${s(ia.scelta === "claude" ? "I documenti che fai riordinare arrivano ad Anthropic, col tuo abbonamento." : "I documenti che fai riordinare arrivano a OpenAI, col tuo abbonamento.")}</p>`}${restano.some((x) => x.state === "ready" && pieno(x.read_by)) && html`<${Avviso} />`}${inAttesa && salute && html`<p class="sub nota-piccola">${s("Controlla nome, tipo e data di ogni documento. Ciò che non si capisce dal file resta vuoto.")}</p>`}${coda.rifiutati.map((t) => html`<p class="nota-piccola" role="alert">${t}</p>`)}${coda.prende && html`<div class="barra-attesa" aria-hidden="true" />`}
    ${!l.length ? html`<div class="pannello-bianco centro"><span class="tinta-area"><${Icona} nome="importa-pila" lato=${40} /></span><b class="grande">${s("Trascina qui i tuoi documenti")}</b><p class="sub">${s(salute ? "PDF, foto o uno ZIP, anche tanti insieme. Gli originali restano dove sono." : "PDF, foto, testi o uno ZIP, anche tanti insieme. Gli originali restano dove sono.")}</p><${Tasto} tipo="primario" onClick=${sfoglia}>Scegli i file…<//></div>`
      : !restano.length ? html`<${Finito} area=${area} l=${l} annulla=${chiediAnnullo} fatto=${() => { coda.finito(area); chiudi(); }} />`
      : html`<div class=${"parti-importa" + (stretta ? " una" : "")}>${(!stretta || !ora) && html`<div class="pannello-bianco elenco-file">${l.map((x) => { const [ic, che] = stato(x), su = x.id === ora?.id, sotto = `${x.date ? dataAnno(x.date) : x.original} · ${che}`; return html`<button type="button" key=${x.id} class=${su ? "su" : ""} aria-pressed=${su} disabled=${x.state === "done"} aria-label=${`${x.title}, ${sotto}`} onClick=${() => setScelto(x.id)}>${lettura.id === x.id ? html`<${Gira} mini />` : html`<${Icona} nome=${ic} lato=${18} />`}<span><b>${x.title}</b><small>${sotto}</small></span></button>`; })}</div>`}
        ${ora && html`<${Controlla} key=${`${firma(ora)}-${ora.state}`} doc=${ora} area=${area} rileggi=${puo ? leggi : null} larga=${w > 1080} indietro=${stretta ? () => setScelto(null) : null} fatto=${() => { annuncia(f("«%@» è fra i documenti", ora.title)); setScelto(restano.find((x) => x.state === "ready" && x.id !== ora.id)?.id ?? null); }} />`}</div>`}
    ${annulla && html`<${Foglio} titolo="Annullare l’importazione?" chiudi=${() => setAnnulla(null)} nuda classe="scelta-agenda"><p>${paroleAnnullo(annulla)}</p><div class="scelte-verticali"><${Tasto} pericolo alto pieno onClick=${async () => { const visto = annulla; setAnnulla(null); setScelto(null); const altro = await coda.annulla(area, visto); if (altro) setAnnulla(altro); }}>Annulla importazione<//><${Tasto} alto pieno onClick=${() => setAnnulla(null)}>Non ora<//></div><//>`}</section>`;
}
function paroleAnnullo({ docs: d, values: v, kept: k }) {
  return [d === 0 ? s("I file in attesa escono da WellCraft.") : d === 1 ? s("Esce da WellCraft anche 1 documento già aggiunto.") : f("Escono da WellCraft anche %lld documenti già aggiunti.", d), v > 0 && (v === 1 ? s("Con lui 1 valore negli esami.") : f("Con loro %lld valori negli esami.", v)),
    k > 0 && (k === 1 ? s("1 documento già aggiunto resta fra i documenti: non è certo che sia di questa importazione. Se non ti serve, eliminalo da lì.") : f("%lld documenti già aggiunti restano fra i documenti: non è certo che siano di questa importazione. Se non ti servono, eliminali da lì.", k)), s("Gli originali restano dove sono.")].filter(Boolean).join(" ");
}
/** Che cosa è entrato davvero: si conta sull'archivio, così il conto torna anche dopo un'uscita a metà. */
function Finito({ area, l, annulla, fatto }) {
  const id = new Set(l.map((x) => x.doc_id)), righe = l.flatMap((x) => x.items ?? []), salute = area === "health", valori = salute ? (get("labs.list") ?? []).filter((r) => r.source === "ai" && id.has(r.document_id)).length : 0, doppi = righe.filter((r) => r.twin).length, vuote = salute ? righe.filter((r) => !pieno(r.name) || !pieno(r.value_text)).length : 0;
  return html`<div class="pannello-bianco centro"><span class="tinta-area"><${Icona} nome="fatto" lato=${34} /></span><b class="grande">${l.length === 1 ? s("1 documento aggiunto") : f("%lld documenti aggiunti", l.length)}</b>${valori > 0 && html`<p class="sub">${valori === 1 ? s("1 valore è negli esami del sangue.") : f("%lld valori sono negli esami del sangue.", valori)}</p>`}${doppi > 0 && html`<p class="sub">${doppi === 1 ? s("1 valore era già registrato: non è stato scritto due volte.") : f("%lld valori erano già registrati: non sono stati scritti due volte.", doppi)}</p>`}${vuote > 0 && html`<p class="sub">${vuote === 1 ? s("1 riga vuota è rimasta fuori.") : f("%lld righe vuote sono rimaste fuori.", vuote)}</p>`}<div class="fila"><${Tasto} onClick=${annulla}>Annulla importazione…<//><${Tasto} tipo="primario" onClick=${fatto}>Fatto<//></div></div>`;
}
function Controlla({ doc, area, rileggi, larga, indietro, fatto }) {
  const salute = area === "health", k = firma(doc), salvato = campiDi(doc), [x, setX] = useState(() => correzioni.get(k)?.v ?? salvato),
    { era, toccati } = useRef(correzioni.get(k) ?? { era: { ...salvato }, toccati: new Set() }).current, copiato = doc.state === "ready" && pieno(doc.read_by), occupato = doc.state === "reading" || lettura.id === doc.id, [originale, setOriginale] = useState(!copiato), iso = dataScritta(x.data), qui = fileQui(doc.file_path);
  // Ogni correzione si tiene subito: chi esce a metà, o passa a un altro documento, riprende da qui.
  const mio = useRef(), scritto = (mio.current ??= rimandata(() => scriviCorrezione(k), 250)), [invia, setInvia] = useState(false);
  const tieni = (v) => { for (const q in v) if (v[q] !== x[q]) toccati.add(q); correzioni.set(k, { id: doc.id, area, v, era, toccati, testo: copiato && !salute, segui: (nuovi) => setX((v) => ({ ...v, ...nuovi })) }); scritto.metti(v); }, set = (v) => { setX(v); tieni(v); };   // subito, senza aspettare il disegno: la finestra può chiudersi prima
  // I campi che qui non si sono toccati seguono ciò che si corregge in un'altra finestra.
  useEffect(() => { const nuovi = Object.fromEntries(Object.entries(salvato).filter(([q, v]) => !toccati.has(q) && v !== era[q])); if (Object.keys(nuovi).length) { Object.assign(era, nuovi); const c = correzioni.get(k); if (c) c.v = { ...c.v, ...nuovi }; setX((v) => ({ ...v, ...nuovi })); } }, [JSON.stringify(salvato)]);
  useEffect(() => () => { scritto.subito(); }, []);
  /** Il documento entra solo con i dati che si vedono: se le correzioni non si salvano ci si ferma, e lo dice l'errore. */
  const aggiungi = async (e) => { e.preventDefault(); if (!pronto || invia || occupato) return; setInvia(true); tieni(x);
    let r = await scritto.subito(); if (r === true) r = await coda.controlla(doc, area);
    if (r === "via" || r === "altro") { mostraErrore({ code: "stale", message: s(r === "via" ? VIA : ALTRI_DATI) }); aggiorna(); } else if (r !== null) return fatto(); setInvia(false); };
  const pronto = !sbagliata(x) && (!salute || !!iso), casella = (nome, k, segno) => html`<label class="casella"><small>${s(nome)}</small><input type="text" value=${x[k]} placeholder=${segno && s(segno)} onInput=${(e) => set({ ...x, [k]: e.currentTarget.value })} /></label>`;
  return html`<div class="controlla">${(indietro || !larga) && html`<div class="fila tra">${indietro ? html`<${Tasto} tipo="collega" icona="back" onClick=${indietro}>Tutti i documenti<//>` : html`<span />`}${!larga && html`<${Segmenti} voci=${[["1", "Originale"], ["0", copiato ? "Da controllare" : "Dati"]]} scelta=${originale ? "1" : "0"} cambia=${(v) => setOriginale(v === "1")} nome="Che cosa vedi" />`}</div>`}
    <div class="affiancati">${(larga || originale) && html`<div class="pannello-bianco vista" aria-label=${s("Originale")}>${qui && nellApp ? html`<${FileVisto} file=${doc.file_path} cartella=${cartella(area)} titolo=${doc.title} apri=${() => apriFile(doc.file_path, cartella(area))} />` : html`<div class="file-muto"><p class="sub">${s("Il file non è su questo Mac.")}</p></div>`}</div>`}
      ${(larga || !originale) && html`<form class=${"pannello-bianco dati" + (larga ? " fissi" : "")} onSubmit=${aggiungi}><fieldset class="scorre-salute" disabled=${occupato}>${doc.state === "failed" && html`<p><b>${s(doc.trouble ?? "")}</b></p>`}<div class="caselle">${casella("Nome", "titolo")}<div class="corta">${casella("Data", "data", "gg/mm/aaaa")}</div></div>
          ${pieno(x.data) && !iso ? html`<p class="nota-piccola">${s("Scrivila come 09/06/2026. Non può essere nel futuro.")}</p>` : !pieno(x.data) && html`<p class="sub nota-piccola">${s(salute ? "Nel file non si capisce: scrivila guardando l’originale." : "Facoltativa.")}</p>`}
          <div class="caselle">${salute && html`<label class="casella stretta"><small>${s("Tipo")}</small><${Menu} valore=${x.tipo} cambia=${(tipo) => set({ ...x, tipo })} voci=${conQuello([["", s("Da scegliere")], ...TIPI_DOCUMENTO.map((t) => [t, specie(t)])], x.tipo, specie(x.tipo))} /></label>`}${casella(salute ? "Struttura" : "Chi l'ha scritto", "autore", "Facoltativo")}</div>${copiato && !salute && html`<${TestoRiordinato} testo=${x.testo} cambia=${(testo) => set({ ...x, testo })} />`}</fieldset>
        <footer><${Tasto} tipo="collega" pericolo disabled=${occupato} aria-label=${f("Togli dall’elenco, %@", doc.title)} onClick=${async () => { scritto.lascia(); if ((await coda.togli(doc, area)) === null) return; correzioni.delete(k); indietro?.(); }}>Togli<//>${rileggi && !occupato && html`<${Tasto} disabled=${lettura.area !== null} onClick=${() => rileggi(doc)}>${copiato ? "Rileggi" : "Riordina"}<//>`}<span class="spazio" />${occupato ? html`<${Gira} mini /><small>${s("Sta leggendo…")}</small>` : html`<button type="submit" class="tasto primario" disabled=${!pronto || invia}>${copiato ? HO_CONTROLLATO() : s("Aggiungi")}</button>`}</footer></form>`}</div></div>`;
}
