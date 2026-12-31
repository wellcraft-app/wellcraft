// La nota veloce nella testata (mac/App/DeskNote.swift, apple/App/QuickNote.swift): si scrive, si salva com'è e si riordina dopo. Nel Diario è un pensiero libero.
import { html, useEffect, useRef, useState } from "./terze/preact-htm.js";
import { get, scrivi, prova, mostraErrore, ricordo, notifica, accesa } from "./nucleo.js";
import { s, f } from "./lingua.js";
import { oggi, adesso, dataBreve, ora } from "./formati.js";
import { Icona, Tasto, Foglio, MenuTasto, Gettone } from "./componenti.js";
import { elimina, offri, chiudi as chiudiAnnulla } from "./annulla.js";
import { annuncia } from "./annuncio.js";
import { assistente } from "./assistente.js";

const INVITI = { today: "Scrivi o detta quello che vuoi ricordare", training: "Com’è andata? Per esempio: panca 3 serie da 8 con 70 kg", nutrition: "Che cosa hai mangiato? Per esempio: riso, pollo e due biscotti", health: "Per esempio: devo prenotare il controllo della vista", mind: "Un pensiero libero" };
const PROPRIA = { training: "training", nutrition: "nutrition", health: "health" };
export const NOMI = { training: "Allenamento", nutrition: "Nutrizione", health: "Salute" };
const nomeArea = (a) => s(NOMI[a] ?? "Decidi dopo");
const FRASE = "Leggi le mie note da riordinare in WellCraft. Per ognuna dimmi che cosa hai capito e che cosa vuoi registrare; scrivi solo dopo il mio sì. Se una nota non è chiara, chiedimelo.";
const salvando = new Set(), bozze = {};   // solo in memoria: cambiando pagina il testo resta
let aperta = ricordo.leggi("desk.note") === "1", vuole = false;
export const notaAperta = () => aperta;
function apri(si) { aperta = si; vuole = si; ricordo.scrivi("desk.note", si ? "1" : null); notifica(); }
const inAttesa = (l) => (l === "mind" ? 0 : PROPRIA[l] ? (get("notes.list", { area: PROPRIA[l], sorted: "open", limit: 1000 })?.notes ?? []).length : get("notes.list")?.open ?? 0);
const scelte = () => [[null, "Decidi dopo"], ["training", "Allenamento"], ["nutrition", "Nutrizione"], ["health", "Salute"]].filter(([a]) => !a || accesa("areas." + a));

export function TastiNota({ luogo }) {
  const n = inAttesa(luogo), nome = s(luogo === "mind" ? "Pensiero libero" : "Nota"), conta = n && (n === 1 ? s("1 nota da riordinare") : f("%lld note da riordinare", n));
  return html`<button type="button" class=${"sulla-testata" + (aperta ? " principale" : "")} aria-expanded=${aperta} aria-label=${[nome, conta].filter(Boolean).join(", ")} title=${[s(aperta ? "Chiudi il campo della nota" : "Scrivi o detta una nota"), conta].filter(Boolean).join(" · ")} onClick=${() => apri(!aperta)}><${Icona} nome="note" lato=${17} /><span>${nome} +</span>${n > 0 && html`<em aria-hidden="true">${n > 99 ? "99+" : n}</em>`}</button>
    ${assistente.disponibile && html`<button type="button" class="sulla-testata" title=${s("Chiedi alla tua IA")} aria-label=${s("Chiedi alla tua IA")} onClick=${() => { const t = aperta ? bozze[luogo]?.testo ?? "" : ""; if (assistente.chiedi(t, luogo) && t) { delete bozze[luogo]; notifica(); } }}><${Icona} nome="mind" lato=${16} /><span>${s("Chiedi")}</span></button>`}`;
}
export function CampoNota({ luogo }) {
  const [salvata, setSalvata] = useState(false), [elenco, setElenco] = useState(null), d = useRef();
  const b = bozze[luogo] ?? { testo: "", area: null }, piena = b.testo.trim() !== "";
  useEffect(() => { if (aperta && vuole) { vuole = false; d.current?.focus(); } });
  useEffect(() => { const e = d.current; if (e) { e.style.height = "auto"; e.style.height = Math.min(e.scrollHeight, 132) + "px"; } }, [b.testo, aperta, luogo]);
  if (!aperta && !elenco) return null;
  const metti = (x) => { bozze[luogo] = { ...b, ...x }; if (x.testo) setSalvata(false); notifica(); };
  const n = inAttesa(luogo), fatte = luogo !== "mind" && n === 0 && (get("notes.list", PROPRIA[luogo] ? { area: PROPRIA[luogo], sorted: "done" } : { sorted: "done" })?.notes ?? []).length > 0;
  // Un salvataggio alla volta: due Invio vicini valgono uno. Ciò che si scrive intanto resta nel campo.
  const salva = async () => {
    const b = bozze[luogo], testo = b?.testo.trim(); if (!testo || salvando.has(luogo)) return;
    const at = `${oggi()}T${adesso()}:00`; salvando.add(luogo);
    try {
      const r = await scrivi(...(luogo === "mind" ? ["mind.entries.save", { kind: "thought_dump", body: testo, date: oggi(), at }] : ["notes.save", { text: testo, area: PROPRIA[luogo] ?? b.area ?? null, at, device: "Windows" }]));
      if (!r) return;
      if (bozze[luogo]?.testo === b.testo) delete bozze[luogo];
      setSalvata(true); annuncia(s("Salvata")); setTimeout(() => setSalvata(false), 2500); notifica();
    } finally { salvando.delete(luogo); }
  };
  return html`<div class=${"nota-veloce area-" + (luogo === "today" ? "today" : luogo)}>
    ${aperta && html`<div class="campo-nota"><${Icona} nome="pencil" /><textarea ref=${d} rows="1" placeholder=${s(INVITI[luogo])} aria-label=${s(luogo === "mind" ? "Pensiero libero" : "Nota veloce")} value=${b.testo} onInput=${(e) => metti({ testo: e.currentTarget.value })}
      onKeyDown=${(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); salva(); } else if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); apri(false); } }} />${piena && html`<${Tasto} tipo="primario" onClick=${salva}>Salva<//>`}</div>
    <div class="sotto-nota">${salvata ? html`<b>✓ ${s("Salvata")}</b>` : n > 0 ? html`<button type="button" onClick=${() => setElenco("open")}>${s("Apri le note da riordinare")}</button>` : fatte && html`<button type="button" onClick=${() => setElenco("done")}>${s("Note già riordinate")}</button>`}
      ${luogo === "today" && piena && html`<span role="group" aria-label=${s("Area")}>${scelte().map(([a, t]) => html`<button type="button" class="capsula" aria-pressed=${b.area === a} onClick=${() => metti({ area: a })}>${s(t)}</button>`)}</span>`}</div>`}
    ${elenco && html`<${Note} inizio=${elenco} area=${PROPRIA[luogo] ?? "all"} chiudi=${() => setElenco(null)} />`}</div>`;
}
function Note({ inizio, area: da, chiudi }) {
  const [stato, setStato] = useState(inizio), [filtro, setFiltro] = useState(da), [modifica, setModifica] = useState(null), [testo, setTesto] = useState(""), [copiata, setCopiata] = useState(false);
  const di = (x) => get("notes.list", { sorted: x, limit: 1000 })?.notes ?? [], vecchie = stato === "done", tutte = di(stato), fatte = di("done");
  const passa = (n, a = filtro) => a === "all" || (a === "later" ? !n.area : n.area === a), lista = tutte.filter((n) => passa(n));
  const titolo = (a) => (a === "all" ? s("Tutte") : nomeArea(a === "later" ? null : a));
  // Ciò che si stava correggendo si salva prima di passare ad altro. Un testo svuotato torna com'era.
  const tieni = async () => {
    const n = tutte.find((x) => x.id === modifica), nuovo = testo.trim();
    if (n && nuovo && nuovo !== n.text) { await chiudiAnnulla(); if (!(await scrivi("notes.update", { id: n.id, text: nuovo }))) return false; offri("", () => scrivi("notes.update", { id: n.id, text: n.text }), "Nota modificata"); }
    setModifica(null); return true;
  };
  const fai = async (cmd, n, detto, contro, args = {}) => { await chiudiAnnulla(); if (await scrivi(cmd, { id: n.id, ...args })) offri("", contro, detto); };
  return html`<${Foglio} titolo=${vecchie ? "Note riordinate" : "Note da riordinare"} chiudi=${async () => { if (await tieni()) chiudi(); }}>
    ${tutte.length > 0 && html`<div class="gettoni" role="group" aria-label=${s("Area")}>${["all", "training", "nutrition", "health", "later"].filter((a) => a === "all" || a === filtro || tutte.some((n) => passa(n, a))).map((a) => html`<${Gettone} key=${a} su=${filtro === a} onClick=${async () => { if (await tieni()) setFiltro(a); }}>${titolo(a)} ${tutte.filter((n) => passa(n, a)).length}<//>`)}</div>`}
    ${!vecchie && lista.length > 0 && html`<p class="sub">${s("Chiedi alla tua IA di riordinarle. Copia la frase e incollala nella chat.")}</p><p><${Tasto} tipo="primario" onClick=${() => { navigator.clipboard?.writeText(s(FRASE)); setCopiata(true); }}>${copiata ? "Frase copiata" : "Copia la frase"}<//></p>`}
    ${!lista.length && html`<div class="vuoto centro"><b>${tutte.length ? f("Nessuna nota in «%@».", titolo(filtro)) : s(vecchie ? "Qui trovi le note dopo averle riordinate." : "Non c’è niente da riordinare.")}</b>${!tutte.length && !vecchie && html`<p>${s("Quando scrivi o detti una nota, la ritrovi qui.")}</p>`}${tutte.length > 0 && html`<${Tasto} tipo="collega" onClick=${() => setFiltro("all")}>Mostra tutte<//>`}</div>`}
    <ul class="righe">${lista.map((n) => html`<li key=${n.id} class=${"nota-riga area-" + (n.area ?? "today")}>${modifica === n.id
      ? html`<textarea rows="3" autofocus aria-label=${s("Nota veloce")} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} /><span class="fila"><${Tasto} tipo="collega" disabled=${!testo.trim()} onClick=${tieni}>Salva<//><${Tasto} tipo="collega" onClick=${() => setModifica(null)}>Annulla<//></span>`
      : html`<p class="testo">${n.text}</p><small>${nomeArea(n.area)} · ${dataBreve(n.at)}, ${ora(n.at)}</small>${(n.refs ?? []).map((r) => html`<small class="tinta">✓ ${r}</small>`)}
        <span class="fila">${vecchie ? html`<${Tasto} tipo="collega" onClick=${() => fai("notes.reopen", n, "Nota da riordinare", () => scrivi("notes.sort", { id: n.id }))}>Rimetti fra quelle da riordinare<//>` : html`<${Tasto} tipo="collega" onClick=${() => fai("notes.sort", n, "Nota riordinata", () => scrivi("notes.reopen", { id: n.id }))}>Segna riordinata<//><${Tasto} tipo="collega" onClick=${async () => { if (await tieni()) { setTesto(n.text); setModifica(n.id); } }}>Modifica<//>
          <${MenuTasto} testo="Sposta in" classe="tasto collega" voci=${scelte().filter(([a]) => a !== (n.area ?? null)).map(([a, t]) => ({ testo: t, fai: () => fai("notes.update", n, f("Nota spostata in «%@»", nomeArea(a)), () => scrivi("notes.update", { id: n.id, area: n.area ?? null }), { area: a }) }))} />`}
          <span class="spazio" /><${Tasto} tipo="tondo" icona="trash" etichetta="Elimina" onClick=${() => elimina("notes.delete", { id: n.id }, s("Nota"))} /></span>`}</li>`)}</ul>
    ${(fatte.length > 0 || vecchie) && html`<p><${Tasto} tipo="collega" onClick=${async () => { if (await tieni()) { setStato(vecchie ? "open" : "done"); setFiltro("all"); } }}>${vecchie ? "Torna a quelle da riordinare" : f("Già riordinate: %lld", fatte.length)}<//></p>`}<//>`;
}
