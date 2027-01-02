// Registrare o correggere un'attività (apple/App/CardioForm.swift, MacCardioSheet): si sceglie lo sport e il modulo mostra solo i suoi campi. Serve soltanto la durata.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, calcola, attende } from "../nucleo.js";
import { elimina } from "../annulla.js";
import { s, f } from "../lingua.js";
import { scritto, aNumero, decimale } from "../formati.js";
import { Tasto, Menu, useNonSalvato, useChiudi, useEsci } from "../componenti.js";
import { SPORT, sportDi, daRegistrare, miglia, MIGLIO, andatura, titoloAttivita, istante, marca } from "./attivita-comune.js";
import { nomePiano, dopoRegistrato, domandaPiano, DomandaPiano } from "./attivita-piani.js";

const leggiNumero = (t) => aNumero(t), leggiStrada = (t, corta) => (corta ? aNumero : decimale)(t);
const sbagliato = (t, max, v = leggiNumero(t)) => String(t).trim() !== "" && !(v !== null && v >= 0 && v <= max);
const VUOTI = { minuti: "", lontano: "", suo: "", battito: "" };
/** I campi come si riempiono da un'attività salvata: ciò che non si tocca torna con tutte le sue cifre. */
function riempiti(e) {
  if (!e) return VUOTI;
  const x = sportDi(e.sport), corta = x.distanza === "corta";
  return { minuti: scritto((e.duration_s ?? 0) / 60, 2), lontano: e.distance_m != null ? scritto(corta ? e.distance_m : e.distance_m / (miglia() ? MIGLIO : 1000), corta ? 0 : 3) : "", suo: scritto(e[x.suo[0]], 1), battito: scritto(e.avg_bpm, 0) };
}

/** Le letture prima, il modulo quando ci sono: così nasce già pieno. `voce`: l'attività da correggere, nulla per una nuova. */
export function Registra({ voce, parte, seduta, eliminata = () => {} }) {
  const ultima = get("cardio.list", { limit: 1 });
  if (attende(ultima, voce)) return html`<div class="registra" />`;
  return html`<${Modulo} key=${voce?.id ?? "nuova"} voce=${voce} parte=${parte} seduta=${seduta} ultima=${ultima} eliminata=${eliminata} />`;
}
function Modulo({ voce: e, parte, seduta, ultima, eliminata }) {
  const modulo = useRef(), chiudi = useChiudi(), esci = useEsci(), scelte = daRegistrare(parte), pieni = riempiti(e);
  const primo = e ? e.sport : seduta ? seduta.sport ?? "run" : scelte.some((x) => x.id === ultima?.[0]?.sport) ? ultima[0].sport : scelte[0]?.id ?? "run";
  const [c, set] = useState(() => ({ sport: primo, nome: e?.sport === "other" ? e.name : "", ...pieni, nota: e?.note ?? "", quando: (e ? e.started_at : marca(istante())).slice(0, 16), piano: e?.run_plan_id ?? (seduta?.legacy ? seduta.id : 0) }));
  const [chiede, setChiede] = useState(false), metti = (x) => set((v) => ({ ...v, ...x })), x = sportDi(c.sport), corta = x.distanza === "corta";
  const apertaA = useRef(istante()), toccato = useRef(false), com_era = useRef(c); useNonSalvato(!chiede && JSON.stringify(c) !== JSON.stringify(com_era.current));
  const metri = !x.distanza ? null : e?.distance_m != null && c.lontano === pieni.lontano && x.distanza === sportDi(e.sport).distanza ? e.distance_m : leggiStrada(c.lontano, corta) === null ? null : leggiStrada(c.lontano, corta) * (corta ? 1 : miglia() ? MIGLIO : 1000);
  const guaio = sbagliato(c.minuti, 10080) ? "Scrivi la durata in minuti, per esempio 45." : x.distanza && sbagliato(c.lontano, corta ? 100000 : 2000, leggiStrada(c.lontano, corta)) ? "Controlla la distanza." : sbagliato(c.suo, x.suo[2]) ? "Controlla il campo dello sport." : sbagliato(c.battito, 250) ? "Controlla il battito medio." : null;
  const completo = !guaio && (leggiNumero(c.minuti) ?? 0) > 0 && (c.sport !== "other" || c.nome.trim() !== ""), passo = andatura(c.sport, (leggiNumero(c.minuti) ?? 0) * 60, metri ?? 0);
  const segue = c.sport === "run" ? get("plans.get", { area: "cardio" }) : null, sedute = c.sport === "run" && (c.piano !== 0 || segue?.legacy) ? get("training.run.plan.get")?.sessions ?? [] : [];

  async function salva() {
    if (!completo) return;
    const sec = c.minuti === pieni.minuti && e ? e.duration_s : Math.round(leggiNumero(c.minuti) * 60);
    let inizio = e && c.quando === e.started_at.slice(0, 16) ? e.started_at : c.quando + ":00";
    // Senza toccare «Quando», un'attività nuova è finita quando si è aperto il modulo, per quanto ci si metta a scriverla.
    if (!e && !toccato.current) inizio = marca(new Date(apertaA.current - sec * 1000));
    const a = { sport: c.sport, started_at: inizio, duration_s: sec };
    if (e) a.id = e.id;
    if (c.sport === "other") a.name = c.nome; else if (e?.sport === c.sport) a.name = e.name;
    if (c.sport === "run") a.run_plan_id = c.piano;
    if (metri > 0) a.distance_m = metri;
    const suo = e?.sport === c.sport && c.suo === pieni.suo ? e[x.suo[0]] : leggiNumero(c.suo);
    if (suo > 0) a[x.suo[0]] = ["elevation_m", "pool_m"].includes(x.suo[0]) ? suo : Math.round(suo);
    if (leggiNumero(c.battito) > 0) a.avg_bpm = Math.round(leggiNumero(c.battito));
    if (c.nota.trim()) a.note = c.nota;
    const r = await scrivi("cardio.save", a); if (!r) return;   // il motivo è già a schermo e i campi restano pieni
    // Chi parte da una seduta è già legato, se lo sport è rimasto quello; per le altre si chiede.
    if (!e && (c.sport !== "run" || c.piano === 0) && r.id) { await dopoRegistrato(r.id, "cardio", seduta && !seduta.legacy && seduta.sport === c.sport ? seduta.id : null); if (domandaPiano.voce) return setChiede(true); }
    chiudi();
  }
  // Se cambia l'unità la distanza si svuota: «5» chilometri non devono diventare 5 metri.
  const sceglie = (q) => q.id !== c.sport && metti({ sport: q.id, suo: "", ...(q.distanza !== x.distanza && { lontano: "" }) });
  useEffect(() => { if (!e) modulo.current?.querySelector("[data-primo]")?.focus({ preventScroll: true }); }, []);
  const campo = (nome, k, altro = {}) => html`<label class="campo-grande"><span aria-hidden="true">${s(nome)}</span><input type="text" aria-label=${s(nome)} value=${c[k]} onInput=${(v) => metti({ [k]: v.currentTarget.value })} ...${altro} /></label>`, cifre = { inputmode: "decimal" };
  return html`<form class="registra" ref=${modulo} onSubmit=${(v) => { v.preventDefault(); salva(); }}>
    <header><h2 class="grande">${s(chiede ? "Attività salvata" : e ? "Correggi l’attività" : "Che cosa hai fatto?")}</h2><button type="button" class="chiudi-testo" onClick=${esci}>${s("Chiudi")}</button></header>
    ${chiede ? html`<${DomandaPiano} area="cardio" fatto=${chiudi} />` : html`
    ${seduta && html`<p class="sub">${f("Seduta: %@", nomePiano(seduta))}</p>`}
    <div class="sport" role="group" aria-label=${s("Sport")}>${SPORT.filter((q) => q.id === c.sport || scelte.includes(q)).map((q) => html`<button type="button" key=${q.id} class=${q.id === c.sport ? "su" : ""} aria-pressed=${q.id === c.sport} onClick=${() => sceglie(q)}>${s(q.nome)}</button>`)}</div>
    <div class="campi">${c.sport === "other" && campo("Quale sport?", "nome")}${campo("Durata (minuti)", "minuti", { ...cifre, "data-primo": true })}${x.distanza && campo(corta ? "Distanza (m)" : miglia() ? "Distanza (miglia)" : "Distanza (km)", "lontano", cifre)}${campo(x.suo[1], "suo", cifre)}${campo("Battito medio, se lo sai", "battito", cifre)}</div>
    ${sedute.length > 0 && html`<label class="in-riga"><span>${s("Seduta del piano")}</span><${Menu} valore=${c.piano} cambia=${(v) => metti({ piano: +v })} voci=${[[0, "Fuori piano"], ...sedute.map((q) => [q.id, q.name])]} /></label>`}
    <label class="in-riga"><span>${s("Quando")}</span><input type="datetime-local" value=${c.quando} max=${marca(istante()).slice(0, 16)} onInput=${(v) => { if (v.currentTarget.value) { toccato.current = true; metti({ quando: v.currentTarget.value }); } }} /></label>
    <label class="campo-grande"><span aria-hidden="true">${s("Nota, se vuoi")}</span><textarea rows="1" aria-label=${s("Nota, se vuoi")} value=${c.nota} onInput=${(v) => { const t = v.currentTarget; metti({ nota: t.value }); t.style.height = "auto"; t.style.height = Math.min(104, Math.max(44, t.scrollHeight)) + "px"; }} /></label>
    <footer><p class=${guaio ? "" : "tinta"} role="status" aria-label=${guaio ? s(guaio) : passo ? f("Andatura: %@", passo) : ""}>${guaio ? s(guaio) : passo ?? ""}</p><button type="submit" class="salva" disabled=${!completo}>${s("Salva")}</button></footer>`}
    ${e && !chiede && html`<p class="elimina-attivita"><${Tasto} tipo="collega" pericolo onClick=${async () => { if (await elimina("training.workout.delete", { id: e.id }, titoloAttivita(e))) { eliminata(); chiudi(); } }}>Elimina l’attività<//></p>`}</form>`;
}
