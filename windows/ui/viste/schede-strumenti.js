// Gli strumenti delle schede: scegliere un esercizio, la tabella delle settimane, importare ed esportare, le domande in mezzo alla finestra
// (mac/App/MacPrograms.swift · MacExercisePicker, mac/App/MacProgramTools.swift).
import { html, useState, useEffect } from "../terze/preact-htm.js";
import { get, prova, scrivi, sistema, mostraErrore } from "../nucleo.js";
import { s, f, nucleo, specie } from "../lingua.js";
import { Icona, Tasto, Testo, Spunta, Foglio, Comandi, useBozza } from "../componenti.js";
import { attrezzo, nomeEsercizio } from "./pesistica-comune.js";

/** Una domanda in mezzo alla finestra (confirmationDialog). voci: [testo, fai, "primo" | "pericolo" | ""]. Due voci stanno affiancate, tre una sotto l'altra; con `colonna` anche due, e il testo sta a sinistra. */
export const Chiede = ({ titolo, testo, voci, chiudi, colonna }) => html`<${Foglio} titolo=${titolo} senzaTesta classe=${"chiede" + (colonna ? " a-sinistra" : "")} chiudi=${chiudi}><b>${s(titolo)}</b>${testo && html`<p>${s(testo)}</p>`}
  <div class=${colonna || voci.length > 2 ? "in-colonna" : ""}>${voci.map(([t, fai, tipo]) => html`<button type="button" key=${t} class=${tipo} autofocus=${tipo === "primo" || (voci.length < 3 && !tipo)} onClick=${fai}>${s(t)}</button>`)}</div><//>`;

/** I filtri del catalogo: attrezzo, lato, la mia palestra (TAExerciseFilters). */
export const filtroVuoto = { attrezzo: "", lato: "", mia: false };
export const argomentiFiltro = (x) => ({ only_gym: x.mia, ...(x.attrezzo ? { equipment: x.attrezzo } : {}), ...(x.lato ? { unilateral: x.lato === "one" } : {}) });
export function FiltriEsercizi({ filtro, cambia }) {
  const attrezzi = get("training.exercises.facets")?.equipment ?? [], una = (k, nome, voci) => html`<label class=${"pastiglia" + (filtro[k] ? " su" : "")}><select aria-label=${s(nome)} value=${filtro[k]} onChange=${(e) => cambia({ ...filtro, [k]: e.currentTarget.value })}>${voci.map(([v, t]) => html`<option key=${v} value=${v} selected=${v === filtro[k]}>${t}</option>`)}</select>
    <span aria-hidden="true">${filtro[k] ? voci.find((v) => v[0] === filtro[k])?.[1] : s(nome)}</span><${Icona} nome="down" lato=${12} /></label>`;
  return html`<div class="filtri-esercizi">${una("attrezzo", "Attrezzo", [["", s("Tutti gli attrezzi")], ...attrezzi.map((a) => [a, attrezzo(a)])])}
    ${una("lato", "Lato", [["", s("Uno o due lati")], ["one", s("Un lato alla volta")], ["two", s("Due lati insieme")]])}
    <button type="button" class=${"pastiglia" + (filtro.mia ? " su" : "")} aria-pressed=${filtro.mia} onClick=${() => cambia({ ...filtro, mia: !filtro.mia })}>${s("La mia palestra")}</button></div>`;
}
const senza = (t) => String(t ?? "").toLowerCase();
/** Cerca nel catalogo e scegli (MacExercisePicker). */
export function ScegliEsercizio({ scegli, chiudi }) {
  const [q, setQ] = useState(""), [filtro, setFiltro] = useState(filtroVuoto), tutti = get("training.exercises.list", argomentiFiltro(filtro)) ?? [], c = senza(q.trim());
  const lista = tutti.filter((e) => !c || [e.name, s(e.name), e.muscle, specie(e.muscle ?? "")].some((x) => senza(x).includes(c))).slice(0, 80);
  const muovi = (e) => { const d = { ArrowDown: 1, ArrowUp: -1 }[e.key]; if (!d) return; const v = [...e.currentTarget.querySelectorAll(".elenco-scelta button")], i = v.indexOf(document.activeElement); if (i < 0 && d < 0) return; e.preventDefault(); if (i + d < 0) e.currentTarget.querySelector("input").focus(); else v[Math.min(v.length - 1, i + d)]?.focus(); };
  return html`<div class="scegli-esercizio" onKeyDown=${muovi}><${Testo} valore=${q} cambia=${setQ} segno="Cerca un esercizio o un muscolo" aria-label=${s("Cerca un esercizio o un muscolo")} />
    <${FiltriEsercizi} filtro=${filtro} cambia=${setFiltro} />
    <div class="elenco-scelta">${lista.map((e) => html`<button type="button" key=${e.id} onClick=${() => scegli(e)}><span>${nomeEsercizio(e)}</span><small>${specie(e.muscle ?? "")}</small></button>`)}</div>
    <small class="centro">${tutti.length > 80 && !c ? f("Primi 80 di %lld: scrivi per cercare.", tutti.length) : f("%lld esercizi", lista.length)}</small>
    ${chiudi && html`<${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><//>`}</div>`;
}

/** Le settimane del ciclo, dal nucleo (MacWeeksTable). */
export function TabellaSettimane({ schema, scarico, x, altro }) {
  const l = get("training.programs.weeks", { rep_scheme: schema, deload: scarico, sets: x.sets ?? 3, reps_min: x.reps_min ?? 8, reps_max: x.reps_max ?? 10, rir: x.rir ?? 2, ...altro }) ?? [];
  return html`<table class="ciclo"><thead><tr>${["Settimana", "Serie", "Ripetizioni", "RIR"].map((t) => html`<th key=${t} scope="col">${s(t)}</th>`)}<th /></tr></thead>
    <tbody>${l.map((w) => { const r = (w.list ?? []).map((y) => y.rir ?? 0); return html`<tr key=${w.week}><td>${w.week}</td><td>${w.sets}</td><td>${w.reps_min}–${w.reps_max}</td><td>${new Set(r).size > 1 ? r.join(", ") : w.rir}</td><td>${w.deload ? s("scarico") : ""}</td></tr>`; })}</tbody></table>`;
}

/** Senza un nome nel file, il nucleo scrive «Seduta» e il posto: solo quel nome si legge nella lingua dell'app. */
const seduta = (x, i) => (x === "Seduta 1" || x === `Seduta ${i + 1}` ? f("Seduta %lld", +x.slice(7)) : s(x));

/** Da un file, o da una tabella già letta (`righe`), a una scheda nuova (MacImportSheet). `fatto(id)` oppure `fatto(null)`. */
export function Importa({ righe, titolo, fatto }) {
  const [testo, setTesto] = useState({ t: "", tipo: "csv", file: "" }), [nome, setNome] = useState(titolo || s("Scheda importata (nome)")), [crea, setCrea] = useState(false), [letta, setLetta] = useState(null), [errore, setErrore] = useState(null), [saltate, setSaltate] = useState(() => new Set());   // le righe da non importare, per posizione: «giorno-riga»
  useBozza([letta?.name, nome, crea, [...saltate].join()], !righe && !!letta);
  const leggi = async (a, n) => { setErrore(null); setSaltate(new Set()); const r = await prova("training.import.parse", { format: a.tipo, name: n, ...(righe ? { rows: righe } : { text: a.t }) }); if (!r.ok) { setLetta(null); setErrore(r.error.message); return; } setLetta(r.data); if (r.data.name) setNome(r.data.name); };
  useEffect(() => { if (righe) leggi({ tipo: "rows" }, nome); }, []);
  const illeggibile = (file) => { setLetta(null); setTesto({ t: "", tipo: "csv", file }); setErrore(s("Questo file non si legge: serve un CSV o un JSON con testo UTF-8.")); };
  const scegli = async () => {
    const r = await sistema("scegli_file", { estensioni: ["csv", "json", "txt"] }); if (!r.ok) { setErrore(r.error.message); return; }
    const p = Array.isArray(r.data) ? r.data[0] : r.data, via = typeof p === "string" ? p : p?.percorso; if (!via) return;
    const file = via.split(/[\\/]/).at(-1), t = await sistema("leggi_testo", { percorso: via }); if (!t.ok || t.data.includes("\uFFFD")) return illeggibile(file);
    const x = { t: t.data, tipo: /\.json$/i.test(file) ? "json" : "csv", file }, n = file.replace(/\.[^.]*$/, ""); setTesto(x); setNome(n); leggi(x, n);
  };
  const importa = async () => {
    const a = { name: nome, goal: letta.goal ?? null, days: (letta.days ?? []).map((d, i) => ({ ...d, exercises: (d.exercises ?? []).map((r, k) => (saltate.has(i + "-" + k) ? { ...r, skip: true } : r)) })), create_missing: crea }; for (const k of ["rep_scheme", "deload", "deload_at", "cycles", "rir_weeks", "rir_sets", "minutes", "color", "icon"]) if (letta[k] != null) a[k] = letta[k];
    const r = await prova("training.import.commit", a); if (r.ok) fatto(r.data.id); else setErrore(r.error.message);
  };
  const ok = letta?.rows_ok ?? 0, no = letta?.rows_error ?? 0;
  // Un numero che non si legge non diventa un altro: quella riga si salta, o si corregge nel file.
  const bloccata = (letta?.days ?? []).some((d, i) => (d.exercises ?? []).some((r, k) => r.blocked && !saltate.has(i + "-" + k))), salta = (q) => setSaltate((l) => { const n = new Set(l); if (!n.delete(q)) n.add(q); return n; });
  return html`<div class="importa-scheda"><h2 class="grande">${s("Importa una scheda")}</h2>
    ${righe ? html`<small>${s("Diventa una scheda nuova. Quella di adesso resta attiva finché non la cambi tu.")}</small>` : html`<p class="scegli-file"><${Tasto} onClick=${scegli}>Scegli un file…<//><small>${testo.file || s("CSV (Giorno; Esercizio; Serie; Ripetizioni; RIR; Carico; Recupero) o JSON di WellCraft")}</small></p>`}
    <${Testo} valore=${nome} cambia=${setNome} aria-label=${s("Nome della scheda")} segno="Nome della scheda" />${errore && html`<small class="errore" role="alert">${errore}</small>`}
    ${letta && html`<small class="medio">${ok === 1 ? f("1 riga riconosciuta, %lld con problemi", no) : f("%lld righe riconosciute, %lld con problemi", ok, no)}</small>
      <div class="righe-lette" tabindex="0" role="group" aria-label=${s("Esercizi")}>${(letta.days ?? []).map((d, i) => html`<b key=${i}>${seduta(d.name, i)}</b>${(d.exercises ?? []).map((r, k) => { const q = i + "-" + k, via = saltate.has(q); return html`<p key=${q}><${Icona} nome=${r.ok ? "fatto" : "alert"} lato=${16} /><span>${r.exercise_name} · ${r.sets ?? 0} × ${r.reps_min ?? 0}–${r.reps_max ?? 0}</span>${r.exercise_id == null && html`<small>${s("non in catalogo")}</small>`}${r.errors?.length > 0 && html`<small>${r.errors.map(nucleo).join(", ")}</small>`}${via && html`<small>${s("Riga saltata")}</small>`}${(via || !r.ok) && html`<${Tasto} tipo="collega" aria-label=${`${s(via ? "Ripristina la riga" : "Salta la riga")}: ${r.exercise_name}`} onClick=${() => salta(q)}>${via ? "Ripristina la riga" : "Salta la riga"}<//>`}</p>`; })}`)}</div>
      <${Spunta} titolo="Crea in libreria gli esercizi che mancano" acceso=${crea} cambia=${setCrea} />`}
    <${Comandi}><${Tasto} onClick=${() => fatto(null)}>Annulla<//><${Tasto} tipo="primario" disabled=${!ok || bloccata} onClick=${importa}>Importa<//><//></div>`;
}
/** Il testo lo scrive il nucleo, il posto lo sceglie la persona (MacExport). */
export async function esporta(cmd, args) { const r = await scrivi(cmd, args); if (!r) return; const x = await sistema("salva_file", { nome: r.filename, testo: r.text }); if (!x.ok) mostraErrore(x.error); }
