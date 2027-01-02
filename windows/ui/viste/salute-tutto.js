// «Tutti i miei dati» (mac/App/MacHealthAll.swift): ogni cosa registrata in Salute, con l'ultimo valore e la strada per lo storico.
import { html, useState } from "../terze/preact-htm.js";
import { get } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, specie } from "../lingua.js";
import { n } from "../formati.js";
import { Icona } from "../componenti.js";
import { serie, valore, intero, agenda, aperte, dettaglio, giorno, mese, unisci, Elenco, Linea, Comando } from "./salute-comune.js";
import { serieEsami, scrittoIntero } from "./salute-esami.js";
import { farmaci, dose, periodo, rilevazioni, inRiga, voceTipo, quandoVoce } from "./salute-registri.js";
import { VuotoSalute } from "./salute-elenchi.js";

const quantiV = (q) => (q === 1 ? s("1 valore") : f("%lld valori", q));
export function Tutto({ chiedi, elenco }) {
  const [q, setQ] = useState(""), peso = (get("training.body.list") ?? []).filter((x) => x.kind === "weight").sort((a, b) => (a.date < b.date ? 1 : -1)), voci = agenda(), poi = aperte(voci);
  const riga = (id, nome, quando, ultimo, quante, storico, aggiorna, parola = "Aggiorna", conto) => ({ id, nome, quando: quando ? giorno(quando) : "", ultimo, conto: conto ?? (quante ? quantiV(quante) : ""), storico, aggiorna, parola });
  const inAgenda = (visita) => poi.filter((x) => x.visita === visita).map((x) => ({ ...riga(x.id, x.titolo, x.mese ? "" : x.quando, x.mese && x.quando ? unisci(mese(x.quando), dettaglio(x)) : dettaglio(x), 0, () => elenco("agenda", x.id), () => chiedi(visita ? { cosa: "visit", voce: get("health.appointments.get", { id: x.j.id }) ?? x.j } : { cosa: "deadline", voce: x.j }), "Modifica") }));
  const gruppi = [
    ["Misure", [...serie().map((x) => riga(x.id, s(x.tipo.nome), x.righe[0].at, intero(x.righe[0]), x.righe.length, () => elenco("measures", x.id), () => chiedi({ cosa: "measure", kind: x.id }))), ...(peso.length ? [{ ...riga("peso", s("Peso"), peso[0].date, `${n(peso[0].value, 2)} ${peso[0].unit ?? "kg"}`, peso.length, () => nav.mostra("nutHome"), () => nav.chiedi("weight")), parola: "Aggiorna in Nutrizione" }] : [])]],
    ["Esami del sangue", serieEsami().map((x) => riga(x.key, x.name, x.rows.at(-1).date, scrittoIntero(x.rows.at(-1)), x.rows.length, () => elenco("labs", x.key), () => chiedi({ cosa: "lab", serie: { name: x.name, unit: x.unit ?? "" } })))],
    ["Visite", inAgenda(true)], ["Scadenze", inAgenda(false)],
    ["Documenti", (get("health.documents.list") ?? []).map((d) => riga(d.id, d.title, d.date, unisci(specie(d.kind ?? ""), d.facility), 0, () => elenco("documents"), () => chiedi({ cosa: "document", id: d.id }), "Modifica"))],
    ["Note", (get("health.journal.list") ?? []).map((x) => riga(x.id, x.text.split("\n")[0].slice(0, 90), x.at, "", 0, () => elenco("notes"), () => chiedi({ cosa: "note", voce: x }), "Modifica"))],
    ["Farmaci e integratori", farmaci().map((m) => riga(m.id, m.name, m.starts, dose(m), 0, () => elenco("medicines"), () => chiedi({ cosa: "medicine", id: m.id }), "Modifica", periodo(m)))],
    ["Su di te", (get("health.about.list") ?? []).map((x) => riga(x.id, x.text, x.date?.length === 10 ? x.date : "", voceTipo(x.kind)[0], 0, () => elenco("about"), () => chiedi({ cosa: "aboutItem", voce: x }), "Modifica", x.date && x.date.length < 10 ? quandoVoce(x.date) : ""))],
    ["Composizione corporea", rilevazioni().map((r) => riga(r.id, r.method || s("Metodo non indicato"), r.date, inRiga(r), 0, () => elenco("composition"), () => chiedi({ cosa: "reading", voce: r }), "Modifica"))],
  ];
  const cerca = q.trim().toLowerCase(), visti = gruppi.map(([t, l]) => [t, l.filter((x) => !cerca || `${x.nome} ${x.ultimo}`.toLowerCase().includes(cerca))]).filter(([, l]) => l.length), niente = !gruppi.some(([, l]) => l.length);
  return html`<${Elenco} titolo="Tutti i miei dati" classe="tutto">${niente ? html`<${VuotoSalute} testo="Ancora niente. Registra una misura, aggiungi una visita, un documento o un esame: qui li ritrovi tutti." />` : html`<label class="cerca-salute larga"><input type="text" placeholder=${s("Cerca fra i tuoi dati")} aria-label=${s("Cerca fra i tuoi dati")} value=${q} onInput=${(e) => setQ(e.currentTarget.value)} /></label>
    ${!visti.length && html`<p class="sub primo">${s("Niente con queste parole.")}</p>`}${visti.map(([t, l]) => html`<div key=${t}><h3 class="gruppo-salute sub">${s(t)}</h3><div class="linee">${l.map((x) => html`<${Linea} key=${x.id} larga=${110} righe=${1} guida=${html`<span class="sub">${x.quando}</span>`} titolo=${x.nome} dettaglio=${unisci(x.ultimo, x.conto)} comandi=${html`<${Comando} testo="Storico" nome=${x.nome} fai=${x.storico} /><${Comando} testo=${x.parola} nome=${x.nome} fai=${x.aggiorna} />`} />`)}</div></div>`)}`}<//>`;
}
