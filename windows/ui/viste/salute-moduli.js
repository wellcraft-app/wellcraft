// I moduli di Salute: misura, visita, scadenza, nota, documento (mac/App/MacHealthEdit.swift).
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, scrivi, prova, sistema, nellApp, mostraErrore, impostazione, attende } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, adesso, numero, scritto, sposta, dueCifre } from "../formati.js";
import { Data, Icona, Interruttore, Menu, Passo, Tasto, Testo, useBozza, Attesa } from "../componenti.js";
import { avvisi } from "../avvisi.js";
import { TIPI, tipo, intero, notte, data, ModuloSalute, campo, Misurato, Lungo, NotaModulo, pieno, conQuello, TIPI_SCADENZA, TIPI_DOCUMENTO, ESTENSIONI, estensione, senzaEstensione, fileQui, SALUTE, useLasciati } from "./salute-comune.js";

const conOra = (t) => String(t || `${oggi()}T${adesso()}`).slice(0, 16), coiSecondi = (t) => (t.length === 16 ? t + ":00" : t);
/** Dove arriva l'avviso, o che Windows lo blocca (HealthReminderNote). */
export const NotaAvviso = () => html`<div class="nota-avviso"><p class="nota-modulo">${s(avvisi.spenti ? "Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare." : "L’avviso arriva su questo Mac. Se hai Salute anche sul telefono, arriva anche lì.")}</p>${avvisi.spenti && html`<${Tasto} tipo="collega" onClick=${() => avvisi.impostazioni()}>Apri le impostazioni<//>`}</div>`;

export function ModuloMisura({ riga, che = "", chiudi }) {
  const nuova = !riga, [k, setK] = useState(che || "pressure"), t = tipo(k), n0 = riga?.notte;
  const testo = (v) => (v == null ? "" : scritto(v, 3)), [v, setV] = useState(nuova ? "" : n0 !== undefined ? String(Math.floor(n0 / 60)) : testo(riga.value)), [w, setW] = useState(nuova ? "" : n0 !== undefined ? String(n0 % 60) : testo(riga.value2));
  const [quando, setQuando] = useState(riga ? (t.da === "salute" ? conOra(riga.at) : riga.at.slice(0, 10)) : conOra()), [nota, setNota] = useState(riga?.note ?? "");
  useBozza({ k, v, w, quando, nota });
  const unita = riga?.unit || t.unita, sonno = t.da === "sonno", doppia = k === "pressure", giorno = quando.slice(0, 10);
  const a = numero(v, riga?.value, 3), b = numero(w, riga?.value2, 3), ore = pieno(v) ? (/^\d+$/.test(v.trim()) ? +v : NaN) : 0, min = pieno(w) ? (/^\d+$/.test(w.trim()) ? +w : NaN) : 0, tot = ore * 60 + min;
  const gia = sonno && nuova ? (get("sleep.list", { from: giorno, to: giorno }) ?? []).find((x) => x.date === giorno) : null;
  const buono = (x) => Number.isFinite(x) && x > 0, pronto = !!giorno && giorno <= oggi() && (sonno ? ore <= 24 && min <= 59 && tot >= 1 && tot <= 1440 : buono(a) && (!doppia || buono(b)) && (k !== "body_fat" || a <= 100)) && (t.da !== "salute" || quando <= conOra());
  const salva = async () => {
    const id = riga ? { id: riga.id } : {}, r = sonno ? await scrivi("sleep.save", { date: giorno, minutes: tot }) : t.da === "corpo" ? await scrivi("training.body.save", { kind: k, value: a, unit: unita, date: giorno, ...id })
      : await scrivi("health.measurements.save", { kind: k, value: a, ...(doppia && { value2: b }), unit: unita, at: riga && conOra(riga.at) === quando ? riga.at : coiSecondi(quando), note: nota.trim(), source: riga?.source || "manual", ...id });
    if (r !== null) chiudi();
  };
  const cambia = (x) => { setK(x); setV(""); setW(""); const ora = tipo(x).da === "salute"; setQuando(ora ? (quando.length > 10 ? quando : giorno === oggi() ? conOra() : giorno + "T12:00") : giorno); };
  return html`<${ModuloSalute} titolo=${nuova ? "Nuova misura" : "Modifica misura"} pronto=${pronto} salva=${salva} chiudi=${chiudi}>
    ${campo("Misura", nuova ? html`<${Menu} valore=${k} cambia=${cambia} voci=${TIPI.map((x) => [x.id, s(x.nome)])} />` : html`<b>${s(t.nome)}</b>`)}
    ${sonno ? [campo("Ore", html`<${Misurato} valore=${v} cambia=${setV} unita="h" nome="Ore" />`), campo("Minuti", html`<${Misurato} valore=${w} cambia=${setW} unita="min" nome="Minuti" />`)]
      : [campo(doppia ? "Massima" : "Valore", html`<${Misurato} valore=${v} cambia=${setV} unita=${unita} nome=${doppia ? "Massima" : "Valore"} />`, { chiave: "v" }), doppia && campo("Minima", html`<${Misurato} valore=${w} cambia=${setW} unita=${unita} nome="Minima" />`)]}
    ${sonno && !nuova ? html`<p key="notte">${f("Notte finita il %@", data(giorno))}</p>` : campo(sonno ? "Giorno del risveglio" : "Data", html`<${Data} valore=${t.da === "salute" ? quando : giorno} tipo=${t.da === "salute" ? "datetime-local" : "date"} max=${t.da === "salute" ? conOra() : oggi()} cambia=${(x) => x && setQuando(x)} />`, { chiave: "quando" })}
    ${t.da === "salute" && campo("Nota", html`<${Lungo} valore=${nota} cambia=${setNota} da=${1} />`, { blocco: true })}
    ${gia && html`<${NotaModulo} key="gia">${f("Per questa notte c’è già %@. Se salvi, il valore nuovo prende il suo posto.", notte(gia.minutes))}<//>`}
    ${sonno && html`<${NotaModulo} key="diario">È lo stesso sonno che vedi nel Diario.<//>`}<//>`;
}

const RIPETE = [[0, "Non si ripete"], [6, "Ogni 6 mesi"], [12, "Ogni anno"], [24, "Ogni 2 anni"], [60, "Ogni 5 anni"]], AVVISA = [[0, "Nessun avviso"], [1, "Il giorno prima"], [7, "Una settimana prima"], [14, "Due settimane prima"], [30, "Un mese prima"]];
const tradotte = (l) => l.map(([k, t]) => [k, s(t)]);
export function ModuloScadenza({ voce: j, chiudi }) {
  const [x, set] = useState({ titolo: j?.title ?? "", tipo: j?.kind || "Controllo", ha: j ? !!j.due : true, quando: j?.due?.slice(0, 10) || oggi(), mese: j?.precision === "month", ripete: j?.repeat_months ?? 0, avvisa: j?.remind_days ?? 0, nota: j?.note ?? "" }), m = (y) => set({ ...x, ...y });
  useBozza(x);
  const salva = async () => { const r = await scrivi("health.deadlines.save", { title: x.titolo.trim(), kind: x.tipo, note: x.nota.trim(), due: x.ha ? x.quando : "", ...(x.ha && { repeat_months: +x.ripete || null, remind_days: +x.avvisa || null, ...(x.mese && { precision: "month" }) }), ...(j && { id: j.id }) }); if (r !== null) chiudi(); };
  return html`<${ModuloSalute} titolo=${j ? "Modifica scadenza" : "Nuova scadenza"} pronto=${pieno(x.titolo) && (!x.ha || !!x.quando)} salva=${salva} chiudi=${chiudi}>
    ${campo("Titolo", html`<${Testo} valore=${x.titolo} cambia=${(titolo) => m({ titolo })} />`)}
    ${campo("Tipo", html`<${Menu} valore=${x.tipo} cambia=${(v) => m({ tipo: v })} voci=${conQuello(TIPI_SCADENZA.map((t) => [t, s(t)]), x.tipo, s(x.tipo))} />`)}
    <${Interruttore} key="ha" titolo="Ha una data" acceso=${x.ha} cambia=${(ha) => m({ ha })} />
    ${x.ha && [campo("Data", html`<${Data} valore=${x.quando} cambia=${(quando) => m({ quando })} />`), html`<${Interruttore} key="mese" titolo="Conta solo il mese" acceso=${x.mese} cambia=${(mese) => m({ mese })} />`,
      campo("Ripetizione", html`<${Menu} valore=${x.ripete} cambia=${(v) => m({ ripete: +v })} voci=${conQuello(tradotte(RIPETE), x.ripete, f("Ogni %lld mesi", x.ripete))} />`), campo("Promemoria", html`<${Menu} valore=${x.avvisa} cambia=${(v) => m({ avvisa: +v })} voci=${conQuello(tradotte(AVVISA), x.avvisa, f("%lld giorni prima", x.avvisa))} />`),
      x.avvisa > 0 && html`<${NotaAvviso} key="dove" />`]}
    ${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => m({ nota })} />`, { blocco: true })}<//>`;
}
/** Quando avvisa una visita: lo stesso elenco nel modulo e nella visita aperta. */
export const promemoriaVisita = (v) => conQuello(tradotte([[0, "Nessun avviso"], [30, "30 minuti prima"], [60, "1 ora prima"], [120, "2 ore prima"], [-1, "Il giorno prima alle 18:00"], [1440, "1 giorno prima, alla stessa ora"]]), v, f("%lld minuti prima", v));

export function ModuloVisita({ voce: j, giorno, chiudi }) {
  const dopo = () => { const d = new Date(`${oggi()}T${adesso()}`); d.setHours(d.getHours() + 1, 0); return `${d.getFullYear()}-${dueCifre(d.getMonth() + 1)}-${dueCifre(d.getDate())}T${dueCifre(d.getHours())}:00`; };
  const [x, set] = useState({ titolo: j?.title ?? "", chi: j?.professional ?? "", dove: j?.place ?? "", quando: j ? conOra(j.starts_at) : giorno && giorno !== oggi() ? giorno + "T09:00" : dopo(), minuti: j?.minutes ?? 30, avvisa: j?.reminder_min ?? 0, nota: j?.note ?? "" }), m = (y) => set({ ...x, ...y });
  useBozza(x);
  const salva = async () => { const r = await scrivi("health.appointments.save", { title: x.titolo.trim(), professional: x.chi.trim(), place: x.dove.trim(), starts_at: j && conOra(j.starts_at) === x.quando ? j.starts_at : coiSecondi(x.quando), minutes: x.minuti, note: x.nota.trim(), reminder_min: +x.avvisa || null, ...(j && { id: j.id }) }); if (r !== null) chiudi(); };
  return html`<${ModuloSalute} titolo=${j ? "Modifica visita" : "Nuova visita"} pronto=${pieno(x.titolo) && !!x.quando} salva=${salva} chiudi=${chiudi}>
    ${campo("Titolo", html`<${Testo} valore=${x.titolo} cambia=${(titolo) => m({ titolo })} />`)}${campo("Con chi", html`<${Testo} valore=${x.chi} cambia=${(chi) => m({ chi })} />`)}${campo("Dove", html`<${Testo} valore=${x.dove} cambia=${(dove) => m({ dove })} />`)}
    ${campo("Quando", html`<${Data} tipo="datetime-local" valore=${x.quando} cambia=${(quando) => m({ quando })} />`)}
    <div key="durata" class="campo passo-intero"><${Passo} nome="Durata" valore=${x.minuti} cambia=${(minuti) => m({ minuti })} passo=${5} min=${5} max=${480} testo=${f("Durata: %lld min", x.minuti)} /></div>
    ${campo("Promemoria", html`<${Menu} valore=${x.avvisa} cambia=${(v) => m({ avvisa: +v })} voci=${promemoriaVisita(x.avvisa)} />`)}${x.avvisa !== 0 && html`<${NotaAvviso} key="dove" />`}
    ${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => m({ nota })} />`, { blocco: true })}<//>`;
}

export function ModuloNota({ voce: j, chiudi }) {
  const [quando, setQuando] = useState(conOra(j?.at)), [testo, setTesto] = useState(j?.text ?? ""); useBozza({ quando, testo });
  const salva = async () => { if ((await scrivi("health.journal.save", { text: testo.trim(), at: j && conOra(j.at) === quando ? j.at : coiSecondi(quando), ...(j && { id: j.id }) })) !== null) chiudi(); };
  return html`<${ModuloSalute} titolo=${j ? "Modifica nota" : "Nuova nota"} pronto=${pieno(testo) && !!quando} salva=${salva} chiudi=${chiudi}>
    ${campo("Data", html`<${Data} tipo="datetime-local" valore=${quando} cambia=${setQuando} />`)}${campo("Nota", html`<${Lungo} valore=${testo} cambia=${setTesto} da=${5} a=${14} segno="Cosa vuoi annotare?" primo />`, { blocco: true })}<//>`;
}

// ── Documento
export const soloUno = "Si può allegare un PDF o un'immagine.";
/** Sceglie un PDF o una foto dal computer. */
export async function scegliDocumento(estensioni = ESTENSIONI, multiplo = false) { const r = await sistema("scegli_file", { titolo: s(multiplo ? "Scegli i file…" : "Scegli file…"), estensioni, multiplo }); if (!r.ok) { mostraErrore(r.error); return []; } return r.data ?? []; }
export function ModuloDocumento({ id = 0, file, visita, chiudi, dopo }) {
  const letto = id ? get("health.documents.get", { id }) : {};
  return attende(letto) ? html`<${Attesa} />` : html`<${ModuloDocumentoPieno} key=${id} j=${id ? letto ?? {} : null} file=${file} visita=${visita} chiudi=${chiudi} dopo=${dopo} />`;
}
function ModuloDocumentoPieno({ j, file: dato, visita, chiudi, dopo }) {
  const [x, set] = useState({ titolo: j?.title ?? (dato ? senzaEstensione(dato.nome) : ""), tipo: j?.kind || "Referto", data: j?.date ?? oggi(), dove: j?.facility ?? "", tag: Array.isArray(j?.tags) ? j.tags.join(", ") : j?.tags ?? "", nota: j?.note ?? "" }), m = (y) => set((o) => ({ ...o, ...y }));
  const [nuovo, setNuovo] = useState(dato ?? null), [tolto, setTolto] = useState(false), [errore, setErrore] = useState("");
  useBozza({ x, file: nuovo?.percorso, tolto });
  const era = !tolto ? j?.file_path : null, qui = fileQui(era);
  const metti = (q) => { if (!q) return; if (!ESTENSIONI.includes(estensione(q.nome))) return setErrore(soloUno); setErrore(""); setNuovo(q); setTolto(false); if (!pieno(x.titolo)) m({ titolo: senzaEstensione(q.nome) }); };
  const sopra = useLasciati((l) => metti(l[0]));
  const salva = async () => {
    let copia = null; if (nuovo) { const r = await sistema("aggiungi_documento", { cartella: SALUTE, percorso: nuovo.percorso }); if (!r.ok) return setErrore("Non riesco a leggere il file."); copia = r.data; }
    const r = await scrivi("health.documents.save", { title: x.titolo.trim(), kind: x.tipo, date: x.data, facility: x.dove.trim(), tags: x.tag.trim(), note: x.nota.trim(), ...(copia ? { file_path: copia.file, file_type: copia.tipo } : tolto && { file_path: "", file_type: "" }), ...(j && { id: j.id }) });
    if (r === null) { if (copia) sistema("togli_file", { files: [`${SALUTE}/${copia.file}`] }); return; }
    // Il file di prima si toglie solo quando la riga nuova è al sicuro.
    if (j?.file_path && (copia || tolto)) sistema("togli_file", { files: [`${SALUTE}/${j.file_path}`] });
    if (visita) await scrivi("health.prep.add", { appointment_id: visita, kind: "document", text: x.titolo.trim(), document_id: r.id });
    chiudi(); dopo?.();
  };
  const nome = nuovo?.nome ?? (era ? s(qui ? "File allegato" : "Il file è su un altro dispositivo") : null);
  return html`<${ModuloSalute} titolo=${j ? "Modifica documento" : "Nuovo documento"} pronto=${pieno(x.titolo) && !!x.data && x.data <= oggi()} salva=${salva} chiudi=${chiudi}>
    <div key="file" class="scelta-file"><div class=${"riga-file" + (sopra ? " sopra" : "")}><${Icona} nome="graffetta" lato=${16} /><span title=${nome}>${nome ?? s("Trascina qui un PDF o un'immagine")}</span>${nome && html`<${Tasto} tipo="collega" onClick=${() => { if (nuovo) setNuovo(null); else setTolto(true); setErrore(""); }}>Togli il file<//>`}<${Tasto} onClick=${async () => metti((await scegliDocumento())[0])}>${nome ? "Cambia file…" : "Scegli file…"}<//></div>
      ${errore && html`<p class="errore-campo" role="alert">${s(errore)}</p>`}<${NotaModulo}>${era && !qui && !nuovo ? "Se ne scegli uno qui, il documento non apre più quello sull'altro dispositivo." : "Il file resta su questo Mac: agli altri dispositivi arrivano solo le informazioni scritte qui."}<//></div>
    ${campo("Titolo", html`<${Testo} valore=${x.titolo} cambia=${(titolo) => m({ titolo })} />`)}
    ${campo("Tipo", html`<${Menu} valore=${x.tipo} cambia=${(v) => m({ tipo: v })} voci=${conQuello(TIPI_DOCUMENTO.map((t) => [t, s(t)]), x.tipo, s(x.tipo))} />`)}
    ${campo("Data", html`<${Data} valore=${x.data} max=${oggi()} cambia=${(v) => m({ data: v })} />`)}${campo("Struttura", html`<${Testo} valore=${x.dove} cambia=${(dove) => m({ dove })} />`)}
    ${campo("Etichette (separate da virgola)", html`<${Testo} valore=${x.tag} cambia=${(tag) => m({ tag })} />`)}${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => m({ nota })} />`, { blocco: true })}<//>`;
}
