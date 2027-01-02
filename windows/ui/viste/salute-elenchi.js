// Gli elenchi completi di Salute: misure, agenda, note, documenti (mac/App/MacHealthSheets.swift, MacHealthExtra.swift).
//   voce         la voce da mostrare già aperta · chiedi(foglio)  apre un modulo sopra l'elenco
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, sistema } from "../nucleo.js";
import { s, f, specie } from "../lingua.js";
import { oggi, ora, quanti, maiuscola } from "../formati.js";
import { Icona, Tasto, Menu, MenuTasto, Testo, Filo, Vuoto, usePausa } from "../componenti.js";
import { Grafico, punti, stessaUnita } from "../grafico.js";
import { elimina, offri, chiudi as chiudiAnnulla } from "../annulla.js";
import { Presenza, useTrapasso } from "../movimento.js";
import { tipo, serie, valore, intero, quandoUltimo, righePerGrafico, Scintilla, agenda, aperte, inOrdine, delGiorno, visita, dettaglio, giorno, giornoInFrase, lunga, timbro, giornoEOra, mese, unisci, detto, iconaDocumento, fileQui, apriFile, mostraFile, SALUTE, useLasciati, Elenco, Linea, Comando, Ancora, Altro, Gruppo, usePorta, pieno } from "./salute-comune.js";
import { Mese, Legenda, TestaGiorno, GiornoVuoto } from "./salute-mese.js";
import { togliNotte } from "./notte.js";
import { InAttesa } from "./documenti-coda.js";
import { promemoriaVisita, NotaQuando, scegliDocumento } from "./salute-moduli.js";

export const VuotoSalute = ({ testo, azione, fai }) => html`<div class="vuoto-salute"><p>${s(testo)}</p>${azione && html`<${Tasto} onClick=${fai}>${azione}<//>`}</div>`;
/** Quante righe si vedono: poche, poi cinquanta alla volta; sempre fino alla voce aperta. */
function useQuante(poche, l, aperta) { const [q, set] = useState(poche), i = aperta ? l.findIndex((x) => x.id === aperta) : -1, n = Math.max(q, i + 1); return [n, () => set(n + 50)]; }

// ── Misure
export function ElencoMisure({ voce, chiedi }) {
  const tutte = serie(), [su, setSu] = useState(voce ?? null), griglia = useRef(), [w, setW] = useState(0), aperta = tutte.find((x) => x.id === su);
  useEffect(() => { const o = new ResizeObserver(([e]) => setW(e.contentRect.width)); if (griglia.current) o.observe(griglia.current); return () => o.disconnect(); }, [tutte.length > 0]);
  usePorta(voce && "valori-" + voce, "nearest");
  const stanno = Math.min(tutte.length, Math.max(2, Math.floor(w / 176))), righe = Math.ceil(tutte.length / (stanno || 1)), per = Math.ceil(tutte.length / (righe || 1)), gruppi = w ? Array.from({ length: righe }, (_, i) => tutte.slice(i * per, (i + 1) * per)) : [];
  return html`<${Elenco} titolo="Ultime misure" comandi=${html`<${Comando} testo="Registra" fai=${() => chiedi({ cosa: "measure" })} />`}>
    ${!tutte.length ? html`<${VuotoSalute} testo="Qui trovi le misure che registri, ognuna con la sua data." azione="Registra una misura" fai=${() => chiedi({ cosa: "measure" })} />` : html`<div class="griglia-misure" ref=${griglia}>${gruppi.map((g) => html`<div class="riga-misure" style=${{ gridTemplateColumns: `repeat(${per}, minmax(0, 1fr))` }}>${g.map((x) => html`<div key=${x.id}><button type="button" aria-expanded=${su === x.id} class=${su === x.id ? "su" : ""} aria-label=${[s(x.tipo.nome), intero(x.righe[0]), quandoUltimo(x)].join(", ")} onClick=${() => setSu(su === x.id ? null : x.id)}><small>${s(x.tipo.nome)}</small><span><b>${valore(x.righe[0])}</b>${x.tipo.da !== "sonno" && html`<small>${x.righe[0].unit}</small>`}</span><small>${quandoUltimo(x)}</small>${x.righe.length > 1 && html`<${Scintilla} punti=${punti(righePerGrafico(x, 12), { data: (r) => r.at, secondo: "value2" })} />`}</button></div>`)}</div>`)}</div>
    <${Presenza} su=${!!aperta} tipo="opacita">${aperta && html`<${Valori} key=${aperta.id} x=${aperta} chiudi=${() => setSu(null)} chiedi=${chiedi} />`}<//>`}<//>`;
}
/** La scala come la sceglie il Mac: fra i passi tondi, quello che lascia il numero di righe più vicino a cinque. */
function scalaRada(righe) {
  const v = righe.flatMap((r) => [r.value, r.value2]).filter((x) => x != null && x !== 0), a = Math.min(...v), b = Math.max(...v); if (!(b > a)) return undefined;
  const p = 10 ** Math.floor(Math.log10((b - a) / 4)), scelte = [1, 2, 5, 10].map((k) => { const d = k * p, giu = Math.floor(a / d + 1e-9) * d, su = Math.ceil(b / d - 1e-9) * d; return [giu, su, Math.round((su - giu) / d) + 1]; });
  return scelte.sort((x, y) => Math.abs(x[2] - 5) - Math.abs(y[2] - 5))[0].slice(0, 2);
}
function Valori({ x, chiudi, chiedi }) {
  const [q, piu] = useQuante(8, x.righe), nome = s(x.tipo.nome), unita = x.righe[0].unit, doppia = x.id === "pressure", grafico = righePerGrafico(x, 120), sonno = x.tipo.da === "sonno";
  const togli = async (r) => {
    const che = `${nome}, ${timbro(r.at)}`; if (!sonno) return elimina(x.tipo.da === "corpo" ? "training.body.delete" : "health.measurements.delete", { id: r.id }, che);
    // Le notti non passano dal cestino: si tiene la riga com'era e, se serve, si riscrive.
    await chiudiAnnulla(); const rimetti = await togliNotte(r.at.slice(0, 10), { minutes: r.notte, start_at: r.start_at, end_at: r.end_at, source: r.source }); if (rimetti) offri(che, rimetti);
  };
  return html`<section class="valori-misura" id=${"valori-" + x.id}><header><h3>${nome}</h3><${Comando} testo="Registra" nome=${nome} fai=${() => chiedi({ cosa: "measure", kind: x.id })} /><${Comando} testo="Chiudi" nome=${nome} fai=${chiudi} /></header>
    ${x.righe.length > 1 && html`<${Grafico} alto=${doppia ? 152 : 160} punti=${punti(grafico, { data: (r) => r.at, secondo: "value2" })} nome=${doppia ? s("Massima") : nome} secondoNome=${doppia ? s("Minima") : null} unita=${unita} cifre=${sonno ? 1 : 2} scala=${scalaRada(grafico)} />`}
    ${x.righe.some((r) => r.unit !== unita) && html`<p class="sub nota-piccola">${f("Nel grafico solo le misure in %@.", unita)}</p>`}${x.righe.length > 120 && html`<p class="sub nota-piccola">${f("Nel grafico le ultime %lld misure.", 120)}</p>`}
    <div class="linee">${x.righe.slice(0, q).map((r) => html`<${Linea} key=${r.id} larga=${190} guida=${html`<span class="sub">${timbro(r.at)}</span>`} titolo=${intero(r)} dettaglio=${unisci(r.note, r.source === "apple_health" ? s("Da Apple Salute") : r.source === "phone" && s("Dal telefono"))}
      comandi=${html`<${Comando} testo="Modifica" nome=${`${nome}, ${timbro(r.at)}`} fai=${() => chiedi({ cosa: "measure", kind: x.id, riga: r })} />${!(sonno && r.source === "health") && html`<${Comando} testo="Elimina" nome=${`${nome}, ${timbro(r.at)}`} pericolo fai=${() => togli(r)} />`}`} />`)}</div><${Ancora} restano=${x.righe.length - q} fai=${piu} /></section>`;
}

// ── Agenda
export function ElencoAgenda({ voce, chiedi }) {
  const tutte = agenda(), quella = tutte.find((x) => x.id === voce), [scelto, setMese] = useState(quella?.quando?.slice(0, 7) || null), m = scelto ?? oggi().slice(0, 7), [g, setGiorno] = useState(null), [su, setSu] = useState(voce ?? null), [passate, setPassate] = useState(false), scatola = useRef(), [w, setW] = useState(0);
  useEffect(() => { const o = new ResizeObserver(([e]) => setW(e.contentRect.width)); o.observe(scatola.current); return () => o.disconnect(); }, []);
  usePorta(voce, "center");
  const poi = aperte(tutte), chiuse = tutte.filter((x) => x.chiusa).sort((a, b) => -inOrdine(a, b)), conData = poi.filter((x) => x.quando && !x.mese), delMese = poi.filter((x) => x.quando && x.mese), senza = poi.filter((x) => !x.quando);
  const vediPassate = passate || chiuse.some((x) => x.id === su), [q, piu] = useQuante(8, conData, su), [qp, piuP] = useQuante(8, chiuse, su);
  const riga = (x) => html`<${VoceAperta} key=${x.id} x=${x} su=${su === x.id} gira=${() => setSu(su === x.id ? null : x.id)} chiedi=${chiedi} />`;
  useTrapasso(() => scatola.current?.querySelector(".elenco-salute"), `${vediPassate}|${g}`, "content", { sfuma: ":scope > :not(header)", sposta: ":scope > :not(header)" });
  const nascondi = () => { if (vediPassate && chiuse.some((x) => x.id === su)) setSu(null); setPassate(!vediPassate); };
  const delG = g ? delGiorno(g, tutte) : [], largo = w > 720;
  // La chiave rifà la scatola quando le colonne cambiano: la bacheca si accorge così che l'altezza è un'altra.
  return html`<div ref=${scatola}>${w > 0 && html`<div key=${largo} class=${"agenda-larga" + (largo ? " accanto" : "")}><div class="lato-mese"><${Mese} voci=${tutte} mese=${m} cambia=${setMese} giorno=${g} scegli=${setGiorno} riga=${40} /><${Legenda} /></div>
    <${Elenco} titolo="In agenda" comandi=${!g && chiuse.length > 0 && html`<${Comando} testo=${vediPassate ? "Nascondi passate" : "Mostra passate"} fai=${nascondi} />`}>${g ? html`<${TestaGiorno} giorno=${g} indietro=${() => setGiorno(null)} />${delG.length ? html`<div class="linee">${delG.map(riga)}</div>` : html`<${GiornoVuoto} aggiungi=${() => chiedi({ cosa: "visit", giorno: g })} />`}` : html`
      ${!poi.length && html`<${VuotoSalute} testo="Niente in programma. Le visite e le scadenze che aggiungi stanno qui, in ordine di data." azione="Aggiungi una visita" fai=${() => chiedi({ cosa: "visit" })} />`}
      <div class="linee">${conData.slice(0, q).map(riga)}</div><${Ancora} restano=${conData.length - q} fai=${piu} />
      ${vediPassate && chiuse.length > 0 && html`<h3 class="gruppo-salute largo">${s("Passate")}</h3><div class="linee">${chiuse.slice(0, qp).map(riga)}</div><${Ancora} restano=${chiuse.length - qp} fai=${piuP} />`}`}
      ${[["Entro il mese", delMese], ["Da fissare", senza]].map(([t, l]) => l.length > 0 && html`<h3 class="gruppo-salute largo">${s(t)}</h3><div class="linee">${l.map(riga)}</div>`)}<//></div>`}</div>`;
}
function VoceAperta({ x, su, gira, chiedi }) {
  const j = x.j, sotto = x.visita ? ora(x.quando) : x.quando && !x.mese ? s("entro") : "", fatta = () => (x.visita ? scrivi("health.appointments.status", { id: j.id, status: "done" }) : scrivi("health.deadlines.done", { id: j.id, date: oggi() }));
  return html`<div class="voce-aperta" id=${x.id}><${Linea} larga=${96} guida=${html`<b>${x.quando ? (x.mese ? mese(x.quando) : giorno(x.quando)) : ""}</b>${sotto && html`<small>${sotto}</small>`}`} titolo=${x.titolo} dettaglio=${dettaglio(x)} onClick=${gira}
      comandi=${html`${x.visita ? x.passata && html`<${Comando} testo="Segna fatta" nome=${x.titolo} fai=${fatta} />` : x.chiusa ? html`<${Comando} testo="Riapri" nome=${x.titolo} fai=${() => scrivi("health.deadlines.reopen", { id: j.id })} />` : html`<${Comando} testo="Segna fatta" nome=${x.titolo} fai=${fatta} />`}<${Comando} testo=${su ? "Chiudi" : "Apri"} nome=${x.titolo} fai=${gira} aria-expanded=${su} />`} />
    <${Presenza} su=${su} tipo="opacita">${su && html`<div class="dentro-voce">${x.visita ? html`<${VisitaAperta} x=${x} chiedi=${chiedi} />` : html`<${ScadenzaAperta} x=${x} chiedi=${chiedi} />`}</div>`}<//></div>`;
}
const PRIMA = { 1: "il giorno prima", 7: "una settimana prima", 14: "due settimane prima", 30: "un mese prima", 31: "un mese prima" };
const ScadenzaAperta = ({ x, chiedi }) => html`<div class="scadenza-aperta">${x.j.remind_days > 0 && !x.chiusa && html`<p>${f("Avviso %@, alle 9:00", PRIMA[x.j.remind_days] ? s(PRIMA[x.j.remind_days]) : f("%lld giorni prima", x.j.remind_days))}</p>`}${x.j.note && html`<p class="testo a-capo">${x.j.note}</p>`}
  <div class="fila"><${Comando} testo="Modifica" nome=${x.titolo} fai=${() => chiedi({ cosa: "deadline", voce: x.j })} /><${Comando} testo="Elimina" nome=${x.titolo} pericolo fai=${() => elimina("health.deadlines.delete", { id: x.j.id }, x.titolo)} /></div></div>`;
const PARTI = [["question", "Domande da fare"], ["symptom", "Sintomi da riferire"], ["document", "Documenti da portare"], ["medication", "Farmaci"]];
function VisitaAperta({ x, chiedi }) {
  const v = visita(x.j.id), prep = v.prep ?? [], [che, setChe] = useState("question"), [testo, setTesto] = useState(""), [toccato, setToccato] = useState(false), documenti = (get("health.documents.list") ?? []).filter((d) => !prep.some((p) => p.document_id === d.id)).slice(0, 30), prossima = !x.chiusa && !x.passata, stato = (status) => scrivi("health.appointments.status", { id: x.j.id, status });
  const aggiungi = async (e) => { e?.preventDefault(); if (pieno(testo) && (await scrivi("health.prep.add", { appointment_id: x.j.id, kind: che, text: testo.trim() })) !== null) setTesto((t) => (t === testo ? "" : t)); };   // ciò che si scrive mentre si salva resta
  return html`<div class="visita-aperta"><p class="sub">${unisci(x.quando && giornoEOra(x.quando), v.professional && f("Con %@", v.professional), v.place, v.minutes && f("%lld min", v.minutes))}</p>${v.note && html`<p class="testo a-capo">${v.note}</p>`}
    ${prossima && html`<div class="pila-6"><div class="fila"><b>${s("Promemoria")}</b><${Menu} valore=${v.reminder_min ?? 0} aria-label=${s("Promemoria")} cambia=${(m) => { setToccato(true); scrivi("health.appointments.reminder", { id: x.j.id, ...(+m !== 0 && { reminder_min: +m }) }); }} voci=${promemoriaVisita(v.reminder_min ?? 0)} /></div>${(v.reminder_min ?? 0) !== 0 && html`<${NotaQuando} inizio=${v.starts_at} avvisa=${v.reminder_min} salvato=${!toccato} />`}</div>`}
    ${PARTI.map(([k, t]) => { const l = prep.filter((p) => p.kind === k); return l.length > 0 && html`<div key=${k} class="pila-4"><b>${s(t)}</b>${l.map((p) => html`<${DaPreparare} key=${p.id} p=${p} />`)}</div>`; })}
    ${!x.chiusa && html`<div class="pila-8"><b>${s("Prepara la visita")}</b><form class="fila prepara" onSubmit=${aggiungi}><${Menu} valore=${che} cambia=${setChe} aria-label=${s("Tipo")} voci=${[["question", s("Domanda")], ["symptom", s("Sintomo")], ["medication", s("Farmaco")]]} /><${Testo} valore=${testo} cambia=${setTesto} segno="Che cosa vuoi ricordare?" aria-label=${s("Che cosa vuoi ricordare?")} /><button type="submit" class="tasto normale" disabled=${!pieno(testo)}>${s("Aggiungi")}</button></form>
      <${MenuTasto} testo="Porta un documento…" classe="tasto normale" voci=${[{ testo: "Nuovo documento…", fai: () => chiedi({ cosa: "document", visita: x.j.id }) }, documenti.length > 0 && null, ...documenti.map((d) => ({ testo: d.title, fai: () => scrivi("health.prep.add", { appointment_id: x.j.id, kind: "document", text: d.title, document_id: d.id }) }))].filter((q) => q !== false)} /></div>`}
    <div class="fila"><${Comando} testo="Modifica" nome=${x.titolo} fai=${() => chiedi({ cosa: "visit", voce: v.id ? v : x.j })} />${x.chiusa ? html`<${Comando} testo="Rimetti in programma" nome=${x.titolo} fai=${() => stato("scheduled")} />` : html`${!x.passata && html`<${Comando} testo="Segna fatta" nome=${x.titolo} fai=${() => stato("done")} />`}<${Comando} testo="Annulla la visita" nome=${x.titolo} fai=${() => stato("cancelled")} />`}<${Comando} testo="Elimina" nome=${x.titolo} pericolo fai=${() => elimina("health.appointments.delete", { id: x.j.id }, x.titolo)} /></div></div>`;
}
function DaPreparare({ p }) {
  const [corregge, setCorregge] = useState(null), file = p.document_id ? get("health.documents.get", { id: p.document_id })?.file_path : null, salva = async () => { if (pieno(corregge) && (await scrivi("health.prep.update", { id: p.id, text: corregge.trim() })) !== null) setCorregge((t) => (t === corregge ? null : t)); };
  if (corregge !== null) return html`<form class="fila prepara" onSubmit=${(e) => { e.preventDefault(); salva(); }} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); setCorregge(null); } }}><${Testo} valore=${corregge} cambia=${setCorregge} aria-label=${s("Testo")} autofocus /><button type="submit" class="tasto normale" disabled=${!pieno(corregge)}>${s("Salva")}</button><${Tasto} onClick=${() => setCorregge(null)}>Annulla<//></form>`;
  return html`<div class=${"da-preparare" + (p.done ? " fatta" : "")}><label class="spunta"><input type="checkbox" checked=${!!p.done} onChange=${() => scrivi("health.prep.toggle", { id: p.id })} /><span>${p.text}</span></label>${p.document_id ? fileQui(file) && html`<${Comando} testo="Apri" nome=${p.text} fai=${() => apriFile(file)} />` : html`<button type="button" class="tasto tondo piccolo" aria-label=${detto("Modifica", p.text)} title=${s("Modifica")} onClick=${() => setCorregge(p.text)}><${Icona} nome="pencil" lato=${14} /></button>`}<button type="button" class="tasto tondo piccolo" aria-label=${detto("Togli", p.text)} title=${s("Togli")} onClick=${() => elimina("health.prep.delete", { id: p.id }, p.text)}><${Icona} nome="x" lato=${13} /></button></div>`;
}

// ── Note
export function ElencoNote({ chiedi }) {
  const l = get("health.journal.list") ?? [], [q, piu] = useQuante(6, l), [intere, setIntere] = useState([]), altrove = Object.fromEntries((get("notes.list", { area: "health", limit: 1000 })?.notes ?? []).map((n) => [n.id, n.refs ?? []]));
  return html`<${Elenco} titolo="Note" comandi=${html`<${Comando} testo="Scrivi" fai=${() => chiedi({ cosa: "note" })} />`}>${!l.length ? html`<${VuotoSalute} testo="Qui trovi ciò che annoti, anche dal campo in alto." azione="Scrivi" fai=${() => chiedi({ cosa: "note" })} />` : html`<div class="linee">${l.slice(0, q).map((x) => {
    const lunghissima = x.text.length > 280 || x.text.split("\n").length > 6, su = intere.includes(x.id), nome = x.text.slice(0, 40);
    return html`<article class="nota-intera" key=${x.id}><div><p class=${"testo a-capo" + (lunghissima && !su ? " cinque" : "")}>${x.text}</p><small>${unisci(timbro(x.at), x.sorted === "open" && s("Da riordinare"))}</small>${(altrove["s" + x.id] ?? []).map((r) => html`<small class="riferimento"><${Icona} nome="tick" lato=${13} />${r}</small>`)}${lunghissima && html`<div><${Comando} testo=${su ? "Mostra meno" : "Mostra tutto"} fai=${() => setIntere(su ? intere.filter((i) => i !== x.id) : [...intere, x.id])} /></div>`}</div>
      <${Altro} nome=${nome} voci=${[{ testo: "Modifica", fai: () => chiedi({ cosa: "note", voce: x }) }, x.sorted === "open" && { testo: "Segna riordinata", fai: () => scrivi("notes.sort", { id: "s" + x.id }) }, x.sorted === "done" && { testo: "Rimetti fra quelle da riordinare", fai: () => scrivi("notes.reopen", { id: "s" + x.id }) }, { testo: "Elimina", pericolo: true, fai: () => elimina("health.journal.delete", { id: x.id }, s("Nota")) }].filter(Boolean)} /></article>`; })}</div><${Ancora} restano=${l.length - q} fai=${piu} />`}<//>`;
}

// ── Documenti
export function ElencoDocumenti({ cerca, chiedi, lasciati }) {
  const [vede, setVede] = useState(!!cerca), [testo, setTesto] = useState(""), q = usePausa(testo.trim()), tutti = get("health.documents.list") ?? [], l = q ? get("health.documents.list", { q }) ?? [] : tutti, [quante, piu] = useQuante(6, l), sopra = useLasciati(() => {}, false);
  // Le visite che portano già un documento, e quelle a cui si può ancora portare.
  const visite = agenda().filter((x) => x.visita && !x.chiusa).sort(inOrdine).slice(0, 30), legami = visite.flatMap((v) => (visita(v.j.id).prep ?? []).filter((p) => p.document_id).map((p) => ({ v, p })));
  const chiudiCerca = () => { setVede(false); setTesto(""); };
  return html`<${Elenco} titolo="Documenti" comandi=${html`${vede ? html`<label class="cerca-salute"><input type="text" autofocus placeholder=${s("Cerca un documento")} aria-label=${s("Cerca un documento")} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); chiudiCerca(); } }} /></label><${Comando} testo="Chiudi la ricerca" fai=${chiudiCerca} />` : tutti.length > 0 && html`<${Comando} testo="Cerca" fai=${() => setVede(true)} aria-label=${s("Cerca un documento")} />`}<${Comando} testo="Importa…" fai=${() => chiedi({ cosa: "bulk" })} aria-label=${s("Importa tanti documenti insieme")} />`}>
    <${InAttesa} area="health" riprendi=${() => chiedi({ cosa: "bulk" })} />
    ${!tutti.length && html`<p class="sub primo">${s("Ancora nessun documento.")}</p>`}${q && !l.length && html`<p class="sub primo">${f("Nessun documento con «%@».", q)}</p>`}
    <div class="linee documenti">${l.slice(0, quante).map((d) => {
      const suoi = legami.filter((x) => x.p.document_id === d.id), qui = fileQui(d.file_path), primo = suoi[0], libere = visite.filter((v) => !suoi.some((x) => x.v.id === v.id));
      const sotto = unisci(primo ? f("Per: %@, %@", primo.v.titolo, giornoInFrase(primo.v.quando)) + (suoi.length === 2 ? " " + s("e un’altra visita") : suoi.length > 2 ? " " + f("e altre %lld visite", suoi.length - 1) : "") : [specie(d.kind ?? ""), d.facility], !d.file_path ? s("Senza file") : !qui && s("Il file è su un altro dispositivo"), d.shared > 0 && s("Condiviso"));
      const voci = [{ testo: "Modifica", fai: () => chiedi({ cosa: "document", id: d.id }) }, libere.length > 0 && { testo: "Porta a una visita", sotto: libere.map((v) => ({ testo: `${v.titolo}, ${giorno(v.quando)}`, fai: () => scrivi("health.prep.add", { appointment_id: v.j.id, kind: "document", text: d.title, document_id: d.id }) })) }, ...suoi.map((x) => ({ testo: f("Togli da «%@»", x.v.titolo), fai: () => elimina("health.prep.delete", { id: x.p.id }, d.title) })), qui && { testo: "Mostra nel Finder", fai: () => mostraFile(d.file_path) }, { testo: "A chi l’hai dato…", fai: () => chiedi({ cosa: "shares", id: d.id }) }, null, { testo: "Elimina", pericolo: true, fai: () => elimina("health.documents.delete", { id: d.id }, d.title) }].filter((x) => x !== false);
      return html`<${Linea} key=${d.id} larga=${26} guida=${html`<span class="tinta-area"><${Icona} nome=${iconaDocumento(d)} lato=${22} /></span>`} titolo=${d.title} dettaglio=${sotto} comandi=${html`<small class="sub">${giorno(d.date)}</small>${qui && html`<${Comando} testo="Apri" nome=${d.title} fai=${() => apriFile(d.file_path)} />`}<${Altro} nome=${d.title} voci=${voci} />`} />`; })}</div><${Ancora} restano=${l.length - quante} fai=${piu} />
    <button type="button" class=${"zona-file" + (lasciati ? " sopra" : "")} onClick=${async () => { const [x] = await scegliDocumento(); if (x) chiedi({ cosa: "document", file: x }); else if (!window.__TAURI__) chiedi({ cosa: "document" }); }}>${s("Trascina qui un PDF o una foto, oppure scegli un file")}</button><//>`;
}

/** Senza destinatario il nucleo salva la parola nella lingua di allora: si dice in quella di adesso. */
const aChi = (x) => (["Copia inviata", "Copy sent"].includes(x) ? s("Copia inviata") : x);
/** Un documento e a chi l'hai dato: qui si annota, il file non parte da WellCraft (MacDocumentPanel). */
export function Condivisioni({ id, chiudi, chiedi }) {
  const d = get("health.documents.get", { id }), [chi, setChi] = useState(""), [mezzo, setMezzo] = useState("Email"), [foto, setFoto] = useState(null), qui = fileQui(d?.file_path), tolto = (x) => !!x.revoked_at;
  useEffect(() => { let vale = true; setFoto(null); if (d?.file_type === "image" && qui) sistema("leggi_documento", { cartella: SALUTE, file: d.file_path }).then((r) => vale && r.ok && setFoto(`data:image/${/png$/i.test(d.file_path) ? "png" : "jpeg"};base64,${r.data}`)); return () => { vale = false; }; }, [d?.file_path, qui]);
  if (!d) return null; const lista = d.shares ?? [], attive = lista.filter((x) => !tolto(x)), aggiungi = async (e) => { e.preventDefault(); if (pieno(chi) && (await scrivi("health.shares.add", { document_id: id, recipient: chi.trim(), channel: mezzo })) !== null) setChi((t) => (t === chi ? "" : t)); }, tag = Array.isArray(d.tags) ? d.tags.join(", ") : d.tags;
  return html`<section class="condivisioni area-health"><header><h2 class="grande">${d.title}</h2><p class="sub">${unisci(specie(d.kind ?? ""), lunga(d.date), d.facility)}</p><p class="sub">${unisci(tag && f("Etichette: %@", tag), s(attive.length ? "Condiviso" : "Solo tuo"))}</p></header>
    <div class="scheda-interna"><h3>${s("File allegato")}</h3>${foto && html`<img src=${foto} alt="" onError=${() => setFoto(null)} />`}${qui ? html`<div class="fila"><${Tasto} onClick=${() => apriFile(d.file_path)}>Apri<//><${Tasto} onClick=${() => mostraFile(d.file_path)}>Mostra nel Finder<//><${Tasto} onClick=${() => chiedi({ cosa: "document", id })}>Cambia file…<//></div>` : html`<p class="sub">${s(d.file_path ? "Il file non si trova su questo Mac (forse è sul telefono)." : "Nessun file allegato.")}</p><div><${Tasto} onClick=${() => chiedi({ cosa: "document", id })}>Allega un PDF o un'immagine…<//></div>`}</div>
    <div class="scheda-interna"><h3>${s("Condivisioni")}</h3>${!lista.length && html`<p class="sub">${s("Mai condiviso.")}</p>`}${lista.map((x) => html`<div class="fila tra" key=${x.id}><span><b>${unisci(aChi(x.recipient), specie(x.channel ?? ""))}</b><small>${f("dal %@", lunga(x.at))}${x.expires ? f(" · fino al %@", lunga(x.expires)) : ""}</small></span>${tolto(x) ? html`<small class="sub">${f("revocata il %@", lunga(x.revoked_at))}</small>` : html`<${Comando} testo="Revoca" nome=${aChi(x.recipient)} fai=${() => scrivi("health.shares.revoke", { id: x.id })} />`}</div>`)}${attive.length > 1 && html`<div><${Tasto} onClick=${() => scrivi("health.shares.revoke_all", { document_id: id })}>${f("Revoca tutte (%lld)", attive.length)}<//></div>`}<${Filo} />
      <form class="fila prepara" onSubmit=${aggiungi}><${Testo} valore=${chi} cambia=${setChi} segno="A chi" aria-label=${s("A chi")} /><${Menu} valore=${mezzo} cambia=${setMezzo} aria-label=${s("Mezzo")} voci=${["Email", "Messaggio", "Di persona", "Portale", "Altro"].map((t) => [t, specie(t)])} /><button type="submit" class="tasto normale" disabled=${!pieno(chi)}>${s("Registra")}</button></form><p class="sub nota-piccola">${s("Qui si registra a chi hai dato il documento: il file non parte da WellCraft.")}</p></div>
    <footer class="comandi"><span class="spazio" /><${Tasto} onClick=${chiudi}>Chiudi<//></footer></section>`;
}
