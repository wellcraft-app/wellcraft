// «Come va oggi?» (mac/App/MacJournalPage.swift, MacJournalTiles.swift): cinque domande da 1 a 5, ore di sonno e nota. Registra e mostra: nessun voto, soglia o commento.
import { html, useRef } from "../terze/preact-htm.js";
import { aggiorna, get, leggi, calcola, scrivi, notifica, mostraErrore, stato } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, dataLunga, ora } from "../formati.js";
import { Riquadro, Scheda, Tasto } from "../componenti.js";
import { offri, chiudi } from "../annulla.js";
import { annuncia } from "../annuncio.js";
import { useCambio } from "../movimento.js";
import { chiediPrimaDiChiudere } from "../chiusura.js";
import { siPerdono, ORARI_PERSI, NOTTE_TOLTA, salvaNotte, togliNotte } from "./notte.js";

export const SCALE = [["mood", "Umore"], ["energy", "Energia"], ["stress", "Stress"], ["sleep", "Come hai dormito"], ["mental_load", "Pensieri per la testa"]];
export const sonnoDi = (g) => get("sleep.list", { from: g, to: g, limit: 1 })?.[0] ?? null;
export const durataSonno = (m) => { const h = Math.floor(m / 60), q = m % 60; return h ? (q ? `${h} h ${q} min` : `${h} h`) : `${q} min`; };
const uguali = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const daSalvato = (c, z) => ({ risposte: Object.fromEntries(SCALE.map(([k]) => [k, c?.[k] ?? null])), nota: c?.note ?? "", ore: z?.minutes != null ? String(Math.floor(z.minutes / 60)) : "", minuti: z?.minutes != null ? String(z.minutes % 60) : "" });
/** Il salvato è cambiato altrove: resta ciò che la persona ha toccato, il resto segue. */
const unisci = (d, era, nuovo) => ({ risposte: Object.fromEntries(SCALE.map(([k]) => [k, d.risposte[k] === era.risposte[k] ? nuovo.risposte[k] : d.risposte[k]])), nota: d.nota === era.nota ? nuovo.nota : d.nota, ...(d.ore === era.ore && d.minuti === era.minuti ? { ore: nuovo.ore, minuti: nuovo.minuti } : { ore: d.ore, minuti: d.minuti }) });
const vuota = (d) => SCALE.every(([k]) => d.risposte[k] == null) && !d.nota.trim();
const minutiDi = (d) => { const h = d.ore.trim() === "" ? 0 : +d.ore, m = d.minuti.trim() === "" ? 0 : +d.minuti, t = h * 60 + m; return (d.ore + d.minuti).trim() === "" || !(h >= 0 && h <= 24 && m >= 0 && m <= 59 && t >= 1 && t <= 1440) ? null : t; };
/** «Umore 4 · Stress 2 · Ore di sonno 7 h 30 min» */
export const rigaCheckin = (c, z) => [...SCALE.filter(([k]) => c?.[k] != null).map(([k, t]) => `${s(t)} ${c[k]}`), z?.minutes != null ? `${s("Ore di sonno")} ${durataSonno(z.minutes)}` : ""].filter(Boolean).join(" · ");

chiediPrimaDiChiudere(() => Object.keys(nav.bozzeMente).length > 0 && "C’è un check-in non ancora salvato.");

/** «Annulla» dopo un'eliminazione: solo se intanto per quel giorno non ne è stato scritto un altro, che è più recente e resta. */
async function rimettiCheckin(c, giorno) {
  const r = await calcola("mind.checkin.get", { date: giorno }); if (!r.ok) return mostraErrore(r.error);
  if (r.data?.checkin) return mostraErrore({ code: "changed", message: s("Intanto per questo giorno è stato scritto un altro check-in: resta quello.") });
  return scrivi("mind.checkin.save", { date: giorno, note: c.note ?? "", at: c.created_at, tags: c.tags ?? "", ...Object.fromEntries(SCALE.filter(([k]) => c[k] != null).map(([k]) => [k, c[k]])) });
}
/** Elimina il check-in di un giorno, con «Annulla», solo se è ancora quello che la persona ha davanti (`c`): si rilegge subito prima. */
export async function eliminaCheckin(c, giorno) {
  await chiudi(); const r = await calcola("mind.checkin.get", { date: giorno }), ora = r.data?.checkin; if (!r.ok) return mostraErrore(r.error), false;
  if (ora && [...SCALE.map(([k]) => k), "note", "tags"].some((k) => (ora[k] || null) !== (c[k] || null))) { aggiorna(); mostraErrore({ code: "changed", message: s("Nel frattempo questo check-in è cambiato, e non è stato eliminato. Controlla quello nuovo, poi eliminalo di nuovo.") }); return false; }
  if (!(await scrivi("mind.checkin.delete", { date: giorno }))) return false;
  offri(s("Check-in"), () => rimettiCheckin(ora ?? c, giorno));
  return true;
}
/** `z`: la notte che la persona ha davanti. Sono due scritture: se la seconda non riesce si dice che la prima è fatta, e resta da salvare solo l'altra. */
async function salva(giorno, d, base, c, z) {
  const parte = !uguali(d.risposte, base.risposte) || d.nota !== base.nota, tolto = vuota(d) && !vuota(base) && !!c;
  if (vuota(d) && !vuota(base)) { if (c && !(await eliminaCheckin(c, giorno))) return false; }
  // Si mandano solo le risposte toccate: le altre restano come sono nell'archivio, anche se intanto le ha cambiate un'altra finestra. Una risposta tolta si svuota.
  else if (!uguali(d.risposte, base.risposte) || d.nota !== base.nota) { if (!(await scrivi("mind.checkin.save", { date: giorno, ...(d.nota !== base.nota && { note: d.nota }), ...Object.fromEntries(Object.entries(d.risposte).filter(([k, v]) => v !== base.risposte[k])) }))) return false; }
  if (d.ore !== base.ore || d.minuti !== base.minuti) {
    const m = minutiDi(d); stato.errore = null;
    if (m !== null ? (await salvaNotte(giorno, m, z)) === null : !(await togliOre(giorno, tolto && c, z))) {
      if (parte && stato.errore) mostraErrore({ ...stato.errore, message: f("Il check-in è aggiornato, le ore di sonno no: %@", nucleo(stato.errore.message)) });
      return false;
    }
  }
  return true;
}
/** Le ore svuotate tolgono la notte intera. «Annulla» rimette anche il check-in, se si è tolto insieme. */
async function togliOre(giorno, c, z) {
  const rimetti = await togliNotte(giorno, z); if (!rimetti) return false;
  if (!c) await chiudi();
  offri([c && s("Check-in"), s("Ore di sonno")].filter(Boolean).join(", "), async () => { if (c) await rimettiCheckin(c, giorno); await rimetti(); });
  return true;
}
const Scale = ({ risposte, cambia, bassa, dopo }) => html`<div class=${"scale" + (bassa ? " bassa" : "")}>${SCALE.map(([k, t]) => html`<div role="group" aria-label=${s(t)} key=${k}><span aria-hidden=${cambia ? null : "true"}>${s(t)}</span>${!cambia && html`<em class="nascosto">${risposte[k] == null ? `${s(t)}: ${s("senza risposta")}` : f("%@, %lld su 5", s(t), risposte[k])}</em>`}${[1, 2, 3, 4, 5].map((n) => { const su = risposte[k] === n; return cambia ? html`<button type="button" class=${su ? "su" : ""} aria-pressed=${su} aria-label=${f("%@, %lld su 5", s(t), n)} onClick=${() => cambia({ ...risposte, [k]: su ? null : n })}>${n}</button>` : html`<b class=${su ? "su" : ""} aria-hidden="true">${n}</b>`; })}</div>${k === "sleep" && dopo}`)}</div>`;

/** `cella`: è un riquadro di bacheca; senza, è la scheda nel foglio di un giorno. `modifica`/`setModifica`: aperto anche se c'è già. */
export function Checkin({ giorno, modifica, setModifica, cella, coda }) {
  const r = get("mind.checkin.get", { date: giorno }), z = sonnoDi(giorno), c = r?.checkin ?? null, base = daSalvato(c, z), eOggi = giorno === oggi(), corpo = useRef(), vista = useRef(); vista.current = base;
  let k = nav.bozzeMente[giorno];
  // `invio`: si sta salvando. Intanto la bozza resta com'è scritta, anche se torna uguale a prima: l'archivio sta cambiando.
  if (k && !k.invio && !uguali(k.base, base)) k = nav.bozzeMente[giorno] = { bozza: unisci(k.bozza, k.base, base), base };
  const d = k?.bozza ?? base, cambiata = !uguali(d, base), modulo = modifica || cambiata || !!k?.invio || (!c && eOggi), sbagliato = (d.ore + d.minuti).trim() !== "" && minutiDi(d) === null;
  useCambio(corpo, modulo);
  const metti = (x) => { const n = { ...d, ...x }, corre = nav.bozzeMente[giorno]?.invio; if (uguali(n, base) && !corre) delete nav.bozzeMente[giorno]; else nav.bozzeMente[giorno] = { bozza: n, base, invio: corre }; notifica(); };
  const largo = cella ? cella.dentro > 480 : false, bassa = cella && cella.alta < 500, puo = cambiata && !sbagliato, persi = d.ore === base.ore && d.minuti === base.minuti ? null : siPerdono(z, minutiDi(d)) ? ORARI_PERSI : z?.start_at && (d.ore + d.minuti).trim() === "" && z.source !== "health" ? NOTTE_TOLTA : null, daSalute = z?.source === "health";
  const fatto = async () => { if (!puo || k.invio) return; nav.bozzeMente[giorno] = { ...k, invio: true }; notifica();
    if (!(await salva(giorno, d, base, c, z))) { const o = nav.bozzeMente[giorno]; if (o) { o.invio = false; if (uguali(o.bozza, o.base)) delete nav.bozzeMente[giorno]; } return notifica(); }
    // Mentre si salvava si può aver scritto altro: quello resta, ancora da salvare.
    const resta = () => { const o = nav.bozzeMente[giorno]; return o && !uguali(o.bozza, d); };
    if (resta()) { // si confronta con ciò che è appena entrato, quando lo vede anche la pagina
      const [x, y] = await Promise.all([leggi("mind.checkin.get", { date: giorno }), leggi("sleep.list", { from: giorno, to: giorno, limit: 1 })]), nuova = x && y ? daSalvato(x.checkin, y[0]) : d;
      for (let i = 0; i < 40 && !uguali(vista.current, nuova); i++) await new Promise((f) => setTimeout(f, 25));
      if (resta()) nav.bozzeMente[giorno] = { bozza: unisci(nav.bozzeMente[giorno].bozza, d, nuova), base: nuova };
    }
    if (!resta()) { delete nav.bozzeMente[giorno]; setModifica(false); }
    annuncia(s("Check-in salvato")); notifica(); };
  const invio = (e) => { if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) { e.preventDefault(); fatto(); } }, cifre = (v) => v.replace(/\D/g, "").slice(0, 2);
  const parola = s(!c ? "Aggiungi" : eOggi ? "Aggiorna" : "Modifica"), titolo = eOggi ? s("Come va oggi?") : f("Com’è andata %@?", dataLunga(giorno).toLowerCase());
  const quando = c?.created_at?.startsWith(giorno) && html`<small>${f("Salvato alle %@", ora(c.created_at))}</small>`;
  const comandi = html`<${Tasto} etichetta=${`${parola}, ${s("Check-in")}`} onClick=${() => setModifica(true)}>${parola}<//>${eOggi && c && html`<${Tasto} tipo="collega" etichetta=${`${s("Elimina")}, ${s("Check-in")}`} onClick=${() => eliminaCheckin(c, giorno)}>Elimina<//>`}`;
  const ore = (quale, nome) => html`<input type="text" inputmode="numeric" aria-label=${s(nome)} value=${d[quale]} onInput=${(e) => metti({ [quale]: (e.currentTarget.value = cifre(e.currentTarget.value)) })} />`, oreH = ore("ore", "Ore di sonno, ore"), oreM = ore("minuti", "Ore di sonno, minuti");
  const nota = (righe) => html`<label class="nota-checkin"><span>${s("Nota")}</span><textarea rows=${righe} placeholder=${s("Se vuoi")} aria-label=${s("Nota del check-in")} value=${d.nota} onInput=${(e) => metti({ nota: e.currentTarget.value })} /></label>`;
  const salvataggio = html`<div class="fila salva-checkin"><${Tasto} tipo="primario" pieno=${cella && !largo} disabled=${!puo} title=${`${s("Salva il check-in")} (Ctrl+${s("Invio")})`} onClick=${fatto}>Salva check-in<//>${(cambiata || (modifica && (c || !eOggi))) && html`<${Tasto} disabled=${!!k?.invio} title=${s("Torna a ciò che è salvato")} onClick=${() => { delete nav.bozzeMente[giorno]; setModifica(false); notifica(); }}>Annulla<//>`}</div>`;
  const spiega = "1 è il minimo, 5 il massimo. Puoi saltare ciò che vuoi.", errore = "Scrivi le ore da 0 a 24 e i minuti da 0 a 59.";
  if (cella) return html`<${Riquadro} icona="mind" titolo=${titolo} area="mind" coda=${coda}><div class="corpo-checkin" ref=${corpo}>${r === undefined ? null : modulo ? html`<div class=${"checkin" + (bassa ? " bassa" : "")} onKeyDown=${invio}><small class=${sbagliato ? "forte" : ""} role=${sbagliato ? "alert" : null}>${s(sbagliato ? errore : spiega)}</small>
      <div class=${largo ? "affianca" : "in-colonna"}><${Scale} risposte=${d.risposte} bassa=${bassa} cambia=${(risposte) => metti({ risposte })} />
        <div class="sonno-nota"><div class="sonno" title=${daSalute ? s("Viene da Salute. Se lo cambi, nel Diario vale quello che scrivi.") : null}><span>${s("Ore di sonno")}${daSalute && html`<small>${s("da Salute")}</small>`}</span>${oreH}<small>h</small>${oreM}<small>min</small></div>${persi && html`<small role="status">${s(persi)}</small>`}${nota(largo ? 5 : 1)}</div></div>${salvataggio}</div>`
    : html`<div class="checkin letto"><div class=${largo ? "affianca" : "in-colonna"}><${Scale} risposte=${base.risposte} /><div class="sonno-nota"><div class="sonno"><span>${s("Ore di sonno")}</span><b>${z?.minutes != null ? durataSonno(z.minutes) : "—"}</b></div>${c?.note && html`<small class="taglia" title=${c.note}>${c.note}</small>`}</div></div><div class="fila">${comandi}<span class="spazio" />${quando}</div></div>`}</div><//>`;
  return html`<${Scheda} titolo=${titolo} area="mind" classe="checkin-giorno" coda=${html`${!modulo && html`${quando}${comandi}`}${coda}`}><div ref=${corpo}>${r === undefined ? null : modulo ? html`<div class="domande" onKeyDown=${invio}><small>${s(spiega)}</small>
      <${Scale} risposte=${d.risposte} cambia=${(risposte) => metti({ risposte })} dopo=${html`<div class="riga-sonno" role="group" aria-label=${s("Ore di sonno")}><span>${s("Ore di sonno")}</span><div><p>${oreH}<span>${s("ore")}</span>${oreM}<span>min</span></p>${sbagliato ? html`<small class="forte" role="alert">${s(errore)}</small>` : persi ? html`<small role="status">${s(persi)}</small>` : daSalute && html`<small>${s("Viene da Salute. Se lo cambi, nel Diario vale quello che scrivi.")}</small>`}</div></div>`} />${nota(1)}${salvataggio}</div>`
    : !c ? html`<p class="sub">${s("In questo giorno non c’è un check-in.")}</p>` : html`<p class="testo">${rigaCheckin(c, z)}</p>${c.note && html`<p class="sub taglia" style=${{ WebkitLineClamp: 2 }}>${c.note}</p>`}`}</div><//>`;
}
