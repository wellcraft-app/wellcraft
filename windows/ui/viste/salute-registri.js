// Farmaci, «Su di te», composizione corporea e «Da prendere oggi» (mac/App/MacRecords.swift, MacDoses.swift, apple/App/MedicineText.swift).
// Si mostra ciò che la persona ha scritto: nessun controllo su dosi o interazioni, nessun intervallo di riferimento.
import { html, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, impostazione, accesa, attende } from "../nucleo.js";
import { s, f, italiano, specie } from "../lingua.js";
import { avvisi } from "../avvisi.js";
import { dataAnno, dataCorta, oggi, adesso, ora, n, numero, scritto, sposta, formatta, maiuscola, dueCifre } from "../formati.js";
import { Data, Gettone, Icona, Interruttore, Menu, Riquadro, Segmenti, Tasto, Testo, useBozza, Attesa, Guasto } from "../componenti.js";
import { Presenza, useTrapasso } from "../movimento.js";
import { Colonne } from "../colonne.js";
import { Grafico, punti } from "../grafico.js";
import { elimina } from "../annulla.js";
import { mese, giornoCorto, unisci, detto, Elenco, Linea, Comando, Ancora, ModuloSalute, campo, Misurato, Lungo, NotaModulo, pieno, conQuello } from "./salute-comune.js";
import { Invito } from "./salute-riquadri.js";
import { VuotoSalute } from "./salute-elenchi.js";
import { scalaEsami } from "./salute-esami.js";

// ── Farmaci a parole (MedicineText)
const TIPI = { medicine: "Farmaco", supplement: "Integratore" }, nomeGiorno = (d) => formatta(sposta("2026-11-30", d - 1), { weekday: "long" }), corto3 = (d) => maiuscola(nomeGiorno(d)).slice(0, 3);
const quantita = (d, u) => { d = (d ?? "").trim(); u = (u ?? "").trim(); return !d ? u : !u || d.toLowerCase().includes(u.toLowerCase()) ? d : `${d} ${u}`; };
export const dose = (m) => unisci(quantita(m.dose, m.unit), m.taken);
const altriGiorni = (m) => (m.other_days ?? []).map((o) => `${(o.days ?? []).map(nomeGiorno).join(", ")}: ${unisci(quantita(o.dose, m.unit), o.taken)}`).join("; ");
export const periodo = (m) => (m.status === "never" ? s("Mai iniziato") : m.starts && m.ends ? f("Dal %@ al %@", dataAnno(m.starts), dataAnno(m.ends)) : m.starts ? f("Dal %@", dataAnno(m.starts)) : m.ends ? f("Fino al %@", dataAnno(m.ends)) : "");
const campanella = (m) => { const g = m.remind_days ?? []; return m.remind && m.active ? f("Promemoria: %@", (m.remind_times ?? []).join(", ")) + (g.length && g.length < 7 ? ` (${g.map(nomeGiorno).join(", ")})` : "") : ""; };
export const farmaci = () => get("health.medicines.list", { today: oggi() }) ?? [];
export const nomeTipo = (m) => s(TIPI[m.kind] ?? "Farmaco");

// ── Il riquadro comune ai tre registri e l'elenco
function RiquadroRegistro({ c, id, icona, titolo, aggiungi: nome, righe, totale, vuoto, elenco, chiedi, modulo }) {
  const due = c.dentro > 560, stanno = (c.span === "wide" ? 5 : Math.max(1, c.righe(50, 30))) * (due ? 2 : 1), viste = righe.slice(0, stanno), meta = Math.ceil(viste.length / 2), apri = () => elenco(id);
  const colonna = (l) => html`<ul class="fili">${l.map((r) => html`<li key=${r.id}><button type="button" class="riga-registro" aria-label=${[r.titolo, r.nota, r.lato].filter(Boolean).join(", ")} onClick=${apri}><span><b>${r.titolo}</b>${r.nota && html`<small>${r.nota}</small>`}</span>${r.lato && html`<small>${r.lato}</small>`}</button></li>`)}</ul>`;
  return html`<${Riquadro} icona=${icona} titolo=${titolo} area="health" azione=${["Aggiungi", nome, () => chiedi({ cosa: modulo })]}><div class="corpo-riquadro">${!viste.length ? html`<p class="sub">${s(vuoto)}</p>` : due ? html`<div class="affianca-30">${colonna(viste.slice(0, meta))}${colonna(viste.slice(meta))}</div>` : colonna(viste)}<${Tasto} tipo="collega" onClick=${apri}>${totale > viste.length ? f("Mostra tutto (%lld)", totale) : "Apri l’elenco"}<//></div><//>`;
}
export const FarmaciRiquadro = (p) => { const l = farmaci(); return html`<${RiquadroRegistro} ...${p} id="medicines" modulo="medicine" icona="list" titolo="Farmaci e integratori" aggiungi="Aggiungi un farmaco o un integratore" totale=${l.length} vuoto="Niente in corso." righe=${l.filter((m) => m.active).map((m) => ({ id: m.id, titolo: m.name, nota: dose(m), lato: m.starts ? f("Dal %@", dataAnno(m.starts)) : "" }))} />`; };
export const SuDiTeRiquadro = (p) => { const l = get("health.about.list") ?? []; return html`<${RiquadroRegistro} ...${p} id="about" modulo="aboutItem" icona="person" titolo="Su di te" aggiungi="Aggiungi una voce su di te" totale=${l.length} vuoto="Niente in corso." righe=${l.map((x) => ({ id: x.id, titolo: x.text, nota: voceTipo(x.kind)[0], lato: quandoVoce(x.date) }))} />`; };
const Registro = ({ titolo, chiedi, modulo, testata, gruppi, vuoto, larga = 130 }) => html`<${Elenco} titolo=${titolo} comandi=${html`<${Comando} testo="Aggiungi" nome=${s(titolo)} fai=${() => chiedi({ cosa: modulo })} />`}>${testata}${!gruppi.some(([, l]) => l.length) ? html`<${VuotoSalute} testo=${vuoto[0]} azione=${vuoto[1]} fai=${() => chiedi({ cosa: modulo })} />` : gruppi.map(([t, l]) => l.length > 0 && html`<div key=${t}>${t && html`<h3 class="gruppo-salute sub">${s(t)}</h3>`}<div class="linee">${l.map((r) => html`<${Linea} key=${r.id} larga=${larga} guida=${html`<span class="sub">${r.lato}</span>`} titolo=${r.titolo} dettaglio=${r.nota} comandi=${html`${r.storico && html`<${Comando} testo="Storico" nome=${r.titolo} fai=${r.storico} />`}<${Comando} testo="Modifica" nome=${r.titolo} fai=${r.modifica} /><${Comando} testo="Elimina" nome=${r.titolo} pericolo fai=${r.togli} />`} />`)}</div></div>`)}<//>`;
export function ElencoFarmaci({ chiedi }) {
  const riga = (m) => ({ id: m.id, titolo: m.name, lato: periodo(m), nota: unisci(nomeTipo(m), dose(m), altriGiorni(m), m.prescriber && f("Prescritto da %@", m.prescriber), campanella(m), m.note), storico: () => chiedi({ cosa: "marks", id: m.id }), modifica: () => chiedi({ cosa: "medicine", id: m.id }), togli: () => elimina("health.medicines.delete", { id: m.id }, m.name) }), l = farmaci();
  return html`<${Registro} titolo="Farmaci e integratori" modulo="medicine" chiedi=${chiedi} vuoto=${["Scrivi che cosa prendi, con le tue parole.", "Aggiungi il primo"]} gruppi=${[["In corso", l.filter((m) => m.active).map(riga)], ["Conclusi", l.filter((m) => !m.active).map(riga)]]} testata=${html`<p class="sub nota-piccola primo">${s("WellCraft mostra ciò che hai scritto: non controlla dosi e interazioni. Per ogni dubbio chiedi al medico o al farmacista.")}</p>`} />`;
}

// ── «Da prendere oggi»
export const dosiDelGiorno = (g = oggi()) => get("health.medicines.day", { date: g }) ?? [];
const segna = (m, quando, orario) => scrivi("health.medicines.mark", { id: m.id, date: quando, today: quando > oggi() ? quando : oggi(), taken_at: `${oggi()}T${adesso()}:00`, ...(orario && { time: orario }) }), leva = (k) => scrivi("health.medicines.unmark", { mark_id: k });
/** Il nucleo dà già una riga per orario; senza orario si segna quando si vuole, anche più volte. */
export const righeDosi = (l) => l.map((m) => (m.time ? { m, ora: m.time, segno: m.marks?.[0] } : { m, segni: m.marks ?? [] }));
export function DosiRiquadro({ c, chiedi, elenco, quando = oggi(), chiuso }) {
  const [tutte, setTutte] = useState(false), l = dosiDelGiorno(quando), r = righeDosi(l), massimo = c.span === "wide" ? 16 : 8, viste = tutte || chiuso ? r : r.slice(0, massimo), due = c.dentro > 560, meta = due ? Math.ceil(viste.length / 2) : viste.length, attivi = farmaci().some((m) => m.active);
  const lista = useRef(); useTrapasso(() => lista.current, tutte, "content", { sfuma: ".dosi > li", sposta: ".dosi > li, :scope > .fila" });
  const colonna = (q) => html`<ul class="fili dosi">${q.map((x, i) => html`<li key=${x.m.id + (x.ora ?? "") + i}>${x.ora ? html`<${Dose} x=${x} quando=${quando} />` : html`<${SenzaOrario} x=${x} quando=${quando} />`}</li>`)}</ul>`;
  return html`<${Riquadro} icona="check" titolo="Da prendere oggi" area="health" azione=${["Aggiungi", "Aggiungi un farmaco o un integratore", () => chiedi({ cosa: "medicine" })]}><div class="corpo-riquadro" ref=${lista}>
    ${!r.length ? (attivi ? html`<p class="sub">${s("Per oggi non c’è niente di scritto.")}</p>` : html`<${Invito} testo="Scrivi che cosa prendi, con le tue parole." detto="Aggiungi un farmaco o un integratore" fai=${() => chiedi({ cosa: "medicine" })} />`) : due ? html`<div class="affianca-30">${colonna(viste.slice(0, meta))}${colonna(viste.slice(meta))}</div>` : colonna(viste)}
    <div class="fila stretta">${r.length > massimo && html`<${Tasto} tipo="collega" onClick=${() => setTutte(!tutte)}>${tutte ? "Mostra meno" : f("Mostra tutto (%lld)", r.length)}<//>`}<${Tasto} tipo="collega" onClick=${() => chiedi({ cosa: "marks" })}>Giorni e orari segnati<//></div></div><//>`;
}
const sotto = (m) => unisci(nomeTipo(m), dose(m));
function Dose({ x, quando }) {
  const k = x.segno, preso = !!k, alle = preso ? ora(k.taken_at) || x.ora : "00:00";
  return html`<button type="button" class=${"dose" + (preso ? " presa" : "")} aria-pressed=${preso} aria-label=${[x.m.name, sotto(x.m), x.ora, preso && f("Preso alle %@", alle)].filter(Boolean).join(", ")} onClick=${() => (preso ? leva(k.id) : segna(x.m, quando, x.ora))}><i><${Icona} nome="tick" lato=${14} /></i><span><b>${x.m.name}</b><small>${sotto(x.m)}</small></span><span class="quando"><b>${x.ora}</b><small class=${preso ? "" : "vuoto-posto"} aria-hidden=${!preso}>${f("Preso alle %@", alle)}</small></span></button>`;
}
const SenzaOrario = ({ x, quando }) => { const qui = useRef(); useTrapasso(() => qui.current, x.segni.map((k) => k.id).join(), "content", { sfuma: ".pillola:not(.tinta-piena)" }); return html`<div class="dose-libera" ref=${qui}><b>${x.m.name}</b><small>${sotto(x.m)}</small><div><button type="button" class="pillola tinta-piena" aria-label=${detto("Preso ora", x.m.name)} onClick=${() => segna(x.m, quando)}><${Icona} nome="plus" lato=${13} />${s("Preso ora")}</button>${x.segni.map((k) => html`<button key=${k.id} type="button" class="pillola" aria-label=${detto("Togli", ora(k.taken_at))} onClick=${() => leva(k.id)}>${ora(k.taken_at)}<${Icona} nome="x" lato=${11} /></button>`)}</div></div>`; };
/** Giorni e orari già segnati: solo ciò che la persona ha toccato, senza conti né percentuali. */
export function StoricoDosi({ id, chiudi }) {
  const l = farmaci(), [quale, setQuale] = useState(id ?? l[0]?.id), [q, setQ] = useState(30), dati = quale ? get("health.medicines.history", { id: quale }) : [], segni = Array.isArray(dati) ? dati : dati?.marks ?? [], m = l.find((x) => x.id === +quale), per = {};
  for (const k of segni) (per[(k.date ?? k.taken_at).slice(0, 10)] ??= []).unshift(k);
  const chiavi = Object.keys(per).sort(), da = chiavi.length ? (chiavi.at(-1) > oggi() ? chiavi.at(-1) : oggi()) : null, giorni = []; for (let g = da; g && g >= chiavi[0]; g = sposta(g, -1)) giorni.push(g);
  const parole = (k, g) => { const alle = ora(k.taken_at), altro = k.taken_at?.slice(0, 10) !== g, t = altro ? f("preso il %@ alle %@", dataCorta(k.taken_at), alle) : f("preso alle %@", alle); return k.time ? `${k.time} · ${t}` : maiuscola(t); };
  return html`<section class="storico-dosi area-health"><h2 class="grande">${s("Giorni e orari segnati")}</h2>${l.length > 1 ? campo("Voce", html`<${Menu} valore=${quale} cambia=${(v) => { setQuale(+v); setQ(30); }} voci=${l.map((x) => [x.id, x.name])} />`) : html`<b>${m?.name ?? ""}</b>`}
    <div class="giorni-segnati">${!chiavi.length ? html`<p class="sub">${s("Quando segni «Preso», qui restano il giorno e l’orario.")}</p>` : giorni.slice(0, q).map((g) => html`<div key=${g}><span class="sub">${giornoCorto(g)}</span><span>${(per[g] ?? []).map((k) => html`<span>${parole(k, g)}</span>`)}</span></div>`)}${giorni.length > q && html`<${Tasto} tipo="collega" onClick=${() => setQ(q + 60)}>Mostra altri giorni<//>`}</div>
    <footer class="comandi"><span class="spazio" /><${Tasto} onClick=${chiudi}>Chiudi<//></footer></section>`;
}

// ── Modulo di un farmaco
export function ModuloFarmaco({ id, chiudi }) { const m = id ? get("health.medicines.get", { id, today: oggi() }) : {}; return attende(m) ? html`<${Attesa} />` : html`<${FarmacoPieno} m=${id ? m : null} chiudi=${chiudi} />`; }
/** Il titolo dell'avviso, con le parole di `dose_title` in ponte/src/avvisi.rs. */
const titoloDose = (t) => f("Promemoria %@", !italiano ? t : t.startsWith("01:") ? "dell’" + t.slice(1) : "delle " + t);
let conta = 0; const conChiave = (x) => ({ k: ++conta, ...x });
function FarmacoPieno({ m, chiudi }) {
  const [x, set] = useState(() => ({ tipo: m?.kind ?? "medicine", nome: m?.name ?? "", dose: m?.dose ?? "", unita: m?.unit ?? "", quando: m?.taken ?? "", altri: (m?.other_days ?? []).flatMap((o) => (o.days ?? []).map((g) => conChiave({ g, dose: o.dose ?? "", quando: o.taken ?? "" }))), haInizio: !!m?.starts, inizio: m?.starts ?? oggi(), haFine: !!m?.ends, fine: m?.ends ?? oggi(), medico: m?.prescriber ?? "", stato: m?.status ?? "current", nota: m?.note ?? "", orari: (m?.remind_times ?? []).map((t) => conChiave({ t })), giorni: m?.remind_days ?? [], avvisa: !!m?.remind, nomeSu: !!m?.remind_name, dove: m?.remind_on || "both" })), y = (q) => set((o) => ({ ...o, ...q }));
  useBozza(x);
  const inCorso = x.stato === "current" && (!x.haFine || x.fine >= oggi()), orari = [...new Set(x.orari.map((o) => o.t).filter(Boolean))].sort();
  const pronto = pieno(x.nome) && (!x.haInizio || !!x.inizio) && (!x.haFine || !!x.fine) && !(x.haInizio && x.haFine && x.fine < x.inizio) && x.altri.every((o) => pieno(o.dose) || pieno(o.quando)) && (!inCorso || !x.avvisa || orari.length > 0);
  const salva = async () => { const r = await scrivi("health.medicines.save", { today: oggi(), kind: x.tipo, name: x.nome.trim(), dose: x.dose.trim(), unit: x.unita.trim(), taken: x.quando.trim(), prescriber: x.medico.trim(), note: x.nota.trim(), status: x.stato, starts: x.haInizio ? x.inizio : null, ends: x.haFine ? x.fine : null, other_days: x.altri.map((o) => ({ days: [+o.g], dose: o.dose.trim(), taken: o.quando.trim() })), remind: inCorso && x.avvisa, ...(inCorso && { remind_times: orari, remind_days: [...x.giorni].sort() }), ...(inCorso && x.avvisa && { remind_name: x.nomeSu, remind_on: x.dove }), ...(m && { id: m.id }) }); if (r !== null) chiudi(); };
  const zitto = impostazione("reminders.quiet_from", "22:00"), voce = impostazione("reminders.quiet_to", "08:00"), tace = (t) => (zitto === voce ? false : zitto > voce ? t >= zitto || t < voce : t >= zitto && t < voce), muti = orari.filter(tace), altro = (k, q) => y({ altri: x.altri.map((o) => (o.k === k ? { ...o, ...q } : o)) });
  const nuovoOrario = () => y({ orari: [...x.orari, conChiave({ t: x.orari.length ? "20:00" : "08:00" })] });
  return html`<${ModuloSalute} titolo=${m ? "Modifica farmaco o integratore" : "Nuovo farmaco o integratore"} pronto=${pronto} salva=${salva} chiudi=${chiudi}>
    ${campo("Tipo", html`<${Menu} valore=${x.tipo} cambia=${(tipo) => y({ tipo })} voci=${Object.entries(TIPI).map(([k, t]) => [k, s(t)])} />`)}${campo("Nome", html`<${Testo} valore=${x.nome} cambia=${(nome) => y({ nome })} />`)}${campo("Dose", html`<${Testo} valore=${x.dose} cambia=${(v) => y({ dose: v })} />`)}
    ${campo("Unità", html`<${Testo} valore=${x.unita} cambia=${(unita) => y({ unita })} segno="compresse, gocce, mg…" />`)}${campo("Quando", html`<${Testo} valore=${x.quando} cambia=${(quando) => y({ quando })} segno="per esempio: a colazione" />`)}
    ${x.altri.map((o) => html`<div key=${"g" + o.k} class="giorno-diverso">${campo("Giorno", html`<${Menu} valore=${o.g} cambia=${(g) => altro(o.k, { g: +g })} voci=${[1, 2, 3, 4, 5, 6, 7].map((g) => [g, maiuscola(nomeGiorno(g))])} />`)}${campo("Dose in quel giorno", html`<${Testo} valore=${o.dose} cambia=${(v) => altro(o.k, { dose: v })} />`)}${campo("Quando in quel giorno", html`<${Testo} valore=${o.quando} cambia=${(quando) => altro(o.k, { quando })} />`)}<div><${Tasto} tipo="collega" onClick=${() => y({ altri: x.altri.filter((q) => q.k !== o.k) })}>Togli questo giorno<//></div></div>`)}
    <div key="diverso"><${Tasto} tipo="collega" onClick=${() => y({ altri: [...x.altri, conChiave({ g: 7, dose: "", quando: "" })] })}>Aggiungi un giorno diverso<//></div>
    <${Interruttore} key="inizio" titolo="Ha una data di inizio" acceso=${x.haInizio} cambia=${(haInizio) => y({ haInizio })} />${x.haInizio && campo("Dal", html`<${Data} valore=${x.inizio} cambia=${(inizio) => y({ inizio })} />`)}
    <${Interruttore} key="fine" titolo="Ha una data di fine" acceso=${x.haFine} cambia=${(haFine) => y({ haFine })} />${x.haFine && campo("Al", html`<${Data} valore=${x.fine} min=${x.haInizio ? x.inizio : null} cambia=${(fine) => y({ fine })} />`)}
    ${campo("Prescritto da", html`<${Testo} valore=${x.medico} cambia=${(medico) => y({ medico })} />`)}${campo("Stato", html`<${Menu} valore=${x.stato} cambia=${(stato) => y({ stato })} voci=${[["current", s("In corso")], ["ended", s("Concluso")], ["never", s("Prescritto, mai iniziato")]]} />`)}${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => y({ nota })} />`, { blocco: true })}
    ${inCorso && html`<div key="orari" class="blocco-orari">${x.orari.map((o, i) => html`<div class="campo" key=${o.k}><span>${i === 0 ? s("Orari") : ""}</span><div class="fila"><${Data} tipo="time" valore=${o.t} aria-label=${s("Orario")} cambia=${(t) => y({ orari: x.orari.map((q) => (q.k === o.k ? { ...q, t } : q)) })} /><${Tasto} tipo="collega" onClick=${() => y({ orari: x.orari.filter((q) => q.k !== o.k) })} aria-label=${f("Togli l’orario %@", o.t)}>Togli<//></div></div>`)}
      ${x.orari.length < 8 && html`<div><${Tasto} tipo="collega" onClick=${nuovoOrario}>Aggiungi un orario<//></div>`}${!x.orari.length && html`<${NotaModulo}>Senza un orario la segni quando vuoi, anche più volte al giorno.<//>`}<${NotaModulo}>Nessun giorno scelto vuol dire ogni giorno.<//><div class="gettoni-salute">${[1, 2, 3, 4, 5, 6, 7].map((g) => html`<${Gettone} key=${g} su=${x.giorni.includes(g)} aria-label=${maiuscola(nomeGiorno(g))} onClick=${() => y({ giorni: x.giorni.includes(g) ? x.giorni.filter((q) => q !== g) : [...x.giorni, g] })}>${html`${corto3(g)}`}<//>`)}</div></div>`}
    ${inCorso && html`<div key="avvisa" class="blocco-orari"><${Interruttore} titolo="Promemoria" acceso=${x.avvisa} cambia=${(avvisa) => y({ avvisa, ...(avvisa && !x.orari.length && { orari: [conChiave({ t: "08:00" })] }) })} />
      <${Presenza} su=${x.avvisa}>${x.avvisa && html`<div class="blocco-orari">${!orari.length && html`<${NotaModulo}>Per il promemoria serve almeno un orario.<//>`}${campo("Dove suona", html`<${Menu} valore=${x.dove} cambia=${(dove) => y({ dove })} voci=${[["phone", s("Solo su iPhone")], ["mac", s("Solo sul Mac")], ["both", s("Su tutti e due")]]} />`)}<${Interruttore} titolo="Mostra il nome nella notifica" acceso=${x.nomeSu} cambia=${(nomeSu) => y({ nomeSu })} />
      <${NotaModulo}>${html`${x.nomeSu && pieno(x.nome) ? f("La notifica dirà: «%@». La può leggere chi vede il tuo schermo.", x.nome.trim()) : f("La notifica dirà solo l’ora: «%@». Niente nome né dose.", titoloDose(x.orari[0]?.t || "08:00"))}`}<//>${muti.length > 0 && html`<${NotaModulo}>${html`${f("%@ è nelle ore di silenzio: arriva alle %@.", muti.join(", "), voce)}`}<//>`}${avvisi.spenti && x.dove !== "phone" && html`<div class="nota-avviso"><${NotaModulo}>Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare.<//><${Tasto} tipo="collega" onClick=${() => avvisi.impostazioni()}>Apri le impostazioni<//></div>`}${!accesa("reminders.enabled") && html`<${NotaModulo}>I promemoria sono spenti in Impostazioni: questo non suona finché non li riaccendi.<//>`}</div>`}<//></div>`}<//>`;
}

// ── Su di te
const VOCI = { allergy: ["Allergia", "Allergie"], intolerance: ["Intolleranza", "Intolleranze"], condition: ["Condizione", "Condizioni"], surgery: ["Intervento o ricovero", "Interventi e ricoveri"], family: ["Familiarità", "Familiarità"], donation: ["Donazione", "Donazioni"], other: [specie("Altro"), specie("Altro")] };
export const voceTipo = (k) => (VOCI[k] ?? VOCI.other).map((t) => s(t));
/** «2019», «Marzo 2019» o il giorno intero. */
export const quandoVoce = (d) => (!d ? "" : d.length === 4 ? d : d.length === 7 ? mese(d + "-01") : dataAnno(d));
export const ElencoSuDiTe = ({ chiedi }) => { const l = get("health.about.list") ?? []; return html`<${Registro} titolo="Su di te" modulo="aboutItem" chiedi=${chiedi} vuoto=${["Allergie, intolleranze, interventi, familiarità: ciò che vuoi ritrovare in un posto solo.", "Aggiungi la prima voce"]} gruppi=${Object.entries(VOCI).map(([k, [, t]]) => [t, l.filter((x) => (VOCI[x.kind] ? x.kind : "other") === k).map((x) => ({ id: x.id, titolo: x.text, lato: quandoVoce(x.date), nota: unisci(x.note, x.document_title), modifica: () => chiedi({ cosa: "aboutItem", voce: x }), togli: () => elimina("health.about.delete", { id: x.id }, x.text) }))])} />`; };
export function ModuloSuDiTe({ voce: v, chiudi }) {
  const d = v?.date ?? "", [x, set] = useState({ tipo: v?.kind ?? "allergy", testo: v?.text ?? "", come: !d ? "none" : d.length === 4 ? "year" : d.length === 7 ? "month" : "day", giorno: d.length === 10 ? d : oggi(), mese: d.length >= 7 ? +d.slice(5, 7) : +oggi().slice(5, 7), anno: d ? +d.slice(0, 4) : +oggi().slice(0, 4), nota: v?.note ?? "", doc: v?.document_id ?? "" }), y = (q) => set({ ...x, ...q }), documenti = get("health.documents.list") ?? [], anni = []; useBozza(x);
  for (let a = +oggi().slice(0, 4); a >= 1920; a--) anni.push([a, a]);
  const quando = { none: null, year: String(x.anno), month: `${x.anno}-${dueCifre(x.mese)}`, day: x.giorno }[x.come];
  const salva = async () => { if ((await scrivi("health.about.save", { kind: x.tipo, text: x.testo.trim(), note: x.nota.trim(), date: quando, document_id: +x.doc || null, ...(v && { id: v.id }) })) !== null) chiudi(); };
  return html`<${ModuloSalute} titolo=${v ? "Modifica voce" : "Nuova voce su di te"} pronto=${pieno(x.testo) && (x.come !== "day" || !!x.giorno)} salva=${salva} chiudi=${chiudi}>
    ${campo("Tipo", html`<${Menu} valore=${x.tipo} cambia=${(tipo) => y({ tipo })} voci=${Object.entries(VOCI).map(([k, [t]]) => [k, s(t)])} />`)}${x.tipo === "family" && html`<${NotaModulo} key="fam">Scrivi solo ciò che serve a te, senza nomi di altre persone.<//>`}${campo("Che cosa", html`<${Testo} valore=${x.testo} cambia=${(testo) => y({ testo })} />`)}
    ${campo("Data", html`<${Menu} valore=${x.come} cambia=${(come) => y({ come })} voci=${[["none", s("Nessuna")], ["year", s("Solo l’anno")], ["month", s("Mese e anno")], ["day", s("Giorno preciso")]]} />`)}
    ${x.come === "day" && campo("Giorno", html`<${Data} valore=${x.giorno} max=${oggi()} cambia=${(giorno) => y({ giorno })} />`)}${x.come === "month" && campo("Mese", html`<${Menu} valore=${x.mese} cambia=${(m) => y({ mese: +m })} voci=${Array.from({ length: 12 }, (_, i) => [i + 1, maiuscola(formatta(`2026-${dueCifre(i + 1)}-01`, { month: "long" }))])} />`)}${["month", "year"].includes(x.come) && campo("Anno", html`<${Menu} valore=${x.anno} cambia=${(a) => y({ anno: +a })} voci=${anni} />`)}
    ${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => y({ nota })} />`, { blocco: true })}${documenti.length > 0 && campo("Documento", html`<${Menu} valore=${x.doc} cambia=${(doc) => y({ doc })} voci=${[["", s("Nessuno")], ...documenti.map((q) => [q.id, q.title])]} />`)}<//>`;
}

// ── Composizione corporea
export const VALORI = [["weight_kg", "Peso", "kg", 700], ["fat_pct", "Massa grassa", "%", 100], ["fat_kg", "Massa grassa", "kg", 500], ["lean_kg", "Massa magra", "kg", 500], ["lean_pct", "Massa magra", "%", 100], ["muscle_kg", "Massa muscolare", "kg", 500], ["water_l", "Acqua corporea", "L", 500], ["water_pct", "Acqua corporea", "%", 100], ["phase_deg", "Angolo di fase", "°", 90], ["cell_kg", "Massa cellulare", "kg", 500], ["cell_pct", "Massa cellulare", "%", 100], ["bone_kg", "Massa ossea", "kg", 100], ["bmr_kcal", "Metabolismo basale", "kcal", 20000]];
const presenti = (r) => VALORI.filter(([k]) => r[k] != null).map(([k, t, u]) => [k, s(t), `${n(r[k], 2)} ${u}`]);
export const inRiga = (r) => presenti(r).map(([, t, v]) => `${t} ${v}`).join(" · ");
export const rilevazioni = () => get("health.composition.list") ?? [];
export function ComposizioneRiquadro({ c, elenco, chiedi }) {
  const l = rilevazioni(), r = l[0], due = c.dentro > 560, tutti = r ? presenti(r) : [], v = c.span === "wide" ? tutti : tutti.slice(0, Math.max(1, c.righe(30, 52)));
  const colonna = (q) => html`<ul class="fili valori-corpo">${q.map(([k, t, w]) => html`<li key=${k}><span>${t}</span><b>${w}</b></li>`)}</ul>`;
  return html`<${Riquadro} icona="body" titolo="Composizione corporea" area="health" azione=${["Aggiungi", "Aggiungi una rilevazione", () => chiedi({ cosa: "reading" })]}><div class="corpo-riquadro otto">${r ? html`<small class="sub">${unisci(dataAnno(r.date), r.method)}</small>${due ? html`<div class="affianca-30">${colonna(v.filter((_, i) => i % 2 === 0))}${colonna(v.filter((_, i) => i % 2))}</div>` : colonna(v)}` : html`<p class="sub">${s("Scrivi i valori come li dà l’apparecchio o il referto.")}</p>`}<${Tasto} tipo="collega" onClick=${() => elenco("composition")}>Rilevazioni e grafici<//></div><//>`;
}
export function ElencoComposizione({ chiedi }) {
  const l = rilevazioni(), [vista, setVista] = useState("list"), nuova = () => chiedi({ cosa: "reading" }), qui = useRef();
  useTrapasso(() => qui.current?.parentElement, vista, "content", { sfuma: ":scope > :not(header, .scelta-vista, .linee)", sposta: ":scope > .linee" });
  return html`<${Elenco} titolo="Composizione corporea" comandi=${html`<${Comando} testo="Aggiungi" nome=${s("Composizione corporea")} fai=${nuova} />`}>${!l.length ? html`<${VuotoSalute} testo="Scrivi i valori come li dà l’apparecchio o il referto." azione="Aggiungi la prima rilevazione" fai=${nuova} />` : html`
    ${l.length > 1 && html`<div class="scelta-vista" ref=${qui}><${Segmenti} voci=${[["list", "Elenco"], ["charts", "Grafici"]]} scelta=${vista} cambia=${setVista} nome="Come vedere le rilevazioni" /></div>`}${vista === "charts" && html`<${GraficiCorpo} /><h3 class="gruppo-salute largo">${s("Rilevazioni")}</h3>`}
    <div class="linee">${l.map((r) => { const nome = `${r.method || s("Rilevazione")}, ${dataAnno(r.date)}`; return html`<${Linea} key=${r.id} larga=${130} guida=${html`<span class="sub">${dataAnno(r.date)}</span>`} titolo=${r.method || s("Rilevazione")} dettaglio=${html`<span class="a-capo">${[inRiga(r), r.note].filter(Boolean).join("\n")}</span>`} comandi=${html`<${Comando} testo="Modifica" nome=${nome} fai=${() => chiedi({ cosa: "reading", voce: r })} /><${Comando} testo="Elimina" nome=${nome} pericolo fai=${() => elimina("health.composition.delete", { id: r.id }, nome)} />`} />`; })}</div>`}<//>`;
}
/** Un grafico per valore e per metodo: due apparecchi non si mettono sulla stessa linea. */
export function GraficiCorpo() {
  const g = (get("health.composition.series") ?? []).flatMap((x) => (x.methods ?? []).filter((m) => m.points.length > 1).map((m) => ({ ...VALORI.find(([k]) => k === x.key)?.reduce((o, v, i) => ({ ...o, [["k", "t", "u", "m"][i]]: v }), {}), metodo: m.method, p: m.points }))).filter((x) => x.k);
  return g.length ? html`<${Colonne} minimo=${340} gap=${24} tra=${28}>${g.map((x) => html`<div class="grafico-corpo" key=${x.k + x.metodo}><b>${s(x.t)} (${x.u})</b><small class="sub">${x.metodo || s("Metodo non indicato")}</small><${Grafico} alto=${170} punti=${punti(x.p, { data: (r) => r.date, valore: "value" })} nome=${s(x.t)} unita=${x.u} cifre=${2} scala=${scalaEsami(x.p.map((r) => r.value))} /></div>`)}<//>` : html`<p class="sub">${s("Per un grafico servono almeno due rilevazioni con lo stesso metodo.")}</p>`;
}
export function ModuloComposizione({ voce: r, chiudi }) {
  const [x, set] = useState({ data: r?.date ?? oggi(), metodo: r?.method ?? "", nota: r?.note ?? "", ...Object.fromEntries(VALORI.map(([k]) => [k, r?.[k] == null ? "" : scritto(r[k], 3)])) }), y = (q) => set({ ...x, ...q }); useBozza(x);
  const letti = VALORI.map(([k, , , max]) => { const v = numero(x[k], r?.[k], 3); return { k, v, ok: !pieno(x[k]) || (v !== null && v > 0 && v <= max) }; });
  const salva = async () => { const valori = Object.fromEntries(letti.filter(({ k, v }) => (r ? v !== (r[k] ?? null) : v !== null)).map(({ k, v }) => [k, v])); if ((await scrivi("health.composition.save", { date: x.data, method: x.metodo.trim(), note: x.nota.trim(), ...valori, ...(r && { id: r.id }) })) !== null) chiudi(); };
  return html`<${ModuloSalute} titolo=${r ? "Modifica rilevazione" : "Nuova rilevazione"} pronto=${!!x.data && x.data <= oggi() && letti.every((q) => q.ok) && letti.some((q) => q.v !== null)} salva=${salva} chiudi=${chiudi}>
    ${campo("Data", html`<${Data} valore=${x.data} max=${oggi()} cambia=${(v) => y({ data: v })} />`)}${campo("Metodo o apparecchio", html`<${Testo} autofocus valore=${x.metodo} cambia=${(metodo) => y({ metodo })} />`)}<${NotaModulo} key="solo">Scrivi solo i valori che hai. Il peso e la percentuale di massa grassa finiscono anche fra le tue misure.<//>
    ${VALORI.map(([k, t, u]) => campo(t, html`<${Misurato} male=${!letti.find((q) => q.k === k).ok} valore=${x[k]} cambia=${(v) => y({ [k]: v })} unita=${u} nome=${t} />`, { chiave: k }))}${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => y({ nota })} da=${1} />`, { blocco: true })}<//>`;
}
