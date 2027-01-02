// «Preferenze» (MacSettingsView in mac/App/MacMore.swift): aspetto, lingua, aree visibili, promemoria, nome, contatti. Ogni scelta si salva subito.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, calcola, mostraErrore, scrivi, imposta, impostazione, accesa, sistema, nellApp } from "../nucleo.js";
import { ritorno, titoloDi } from "../nav.js";
import { chiusura } from "../chiusura.js";
import { s, f, lingueScelte, linguaScelta, specie } from "../lingua.js";
import { adesso } from "../formati.js";
import { Pagina } from "../bacheca.js";
import { applicaTema } from "../tema.js";
import { elimina } from "../annulla.js";
import { avvisi, doveSuonano } from "../avvisi.js";
import { RiquadroAggiornamenti } from "../aggiornamenti.js";
import { apertura } from "../apertura.js";
import { Apribile, Scheda, Segmenti, Tasto, Menu, Testo, Data, Campo, Modulo, Gettone, Passo, Interruttore, Comandi, Foglio, useBozza, useChiudi, useLarga } from "../componenti.js";
import { Avviso, Leva, NotaImp, Pulsante, Riga, copia } from "./impostazioni-parti.js";

export const POSTA = "contatti@wellcraft.eu", GIORNI = ["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"];
const TIPI = [["training", "Allenamento"], ["nutrition", "Nutrizione"], ["appointment", "Appuntamento"], ["backup", "Copia dei dati"], ["custom", specie("Altro")]];
const scelti = (l) => String(l ?? "").split(",").map(Number).filter((x) => x >= 1 && x <= 7).sort((a, b) => a - b);
/** «1,3,5» → «Lun, Mer, Ven»; tutti i giorni → «ogni giorno». */
const giorni = (l) => { const d = scelti(l); return d.length === 7 ? s("ogni giorno") : d.map((x) => s(GIORNI[x - 1])).join(", "); };
export const mettiTema = (v) => { imposta("appearance.scheme", v); applicaTema(v); };

const RigaPref = ({ titolo, children }) => html`<div class="imp-pref"><span>${s(titolo)}</span>${children}</div>`;
const Acceso = ({ titolo, chiave }) => html`<${RigaPref} titolo=${titolo}><${Leva} acceso=${accesa(chiave)} etichetta=${titolo} cambia=${(v) => imposta(chiave, v)} /><//>`;
const Scelta = ({ titolo, chiave, voci, base, cambia = (v) => imposta(chiave, v) }) => html`<${RigaPref} titolo=${titolo}><${Menu} aria-label=${s(titolo)} valore=${impostazione(chiave) || base} voci=${voci} cambia=${cambia} /><//>`;

/** Il testo di un'impostazione: si salva con Invio o quando si esce dal campo. Vuoto torna al predefinito. */
export function TestoImpostazione({ chiave, titolo, segno, classe = "" }) {
  const vero = impostazione(chiave) ?? "", [v, setV] = useState(null), ora = useRef(); ora.current = { v, vero };
  const salva = () => { const { v, vero } = ora.current; if (v === null) return; const t = v.trim(); setV(null); if (t !== vero) (t ? imposta(chiave, t) : scrivi("settings.delete", { key: chiave })); };
  useEffect(() => () => { const { v, vero } = ora.current; if (v !== null && v.trim() !== vero) (v.trim() ? imposta(chiave, v.trim()) : scrivi("settings.delete", { key: chiave })); }, []);
  return html`<input type="text" class=${classe} aria-label=${s(titolo)} placeholder=${segno && s(segno)} value=${v ?? vero} onInput=${(e) => setV(e.currentTarget.value)} onBlur=${salva} onKeyDown=${(e) => { if (e.key === "Enter") salva(); }} />`;
}

const DOVE = {
  tutti: { qui: "Questi promemoria suonano su questo Mac. Se colleghi un telefono, suonano lì.", computer: "Questi promemoria suonano su ogni computer collegato. Se colleghi un telefono, suonano lì.", telefono: "Questi promemoria suonano sul telefono collegato, non su questo Mac." },
  uno: { qui: "Questo promemoria suona su questo Mac. Se colleghi un telefono, suona lì.", computer: "Questo promemoria suona su ogni computer collegato. Se colleghi un telefono, suona lì.", telefono: "Questo promemoria suona sul telefono collegato, non su questo Mac." },
};
/** Dove suonano i promemoria che non sono del Diario, o perché qui non possono (MacReminderPlace). `uno`: sotto il modulo di uno solo. */
function DoveSuona({ uno }) {
  const dove = doveSuonano(), su = accesa("reminders.enabled"), muto = su && dove && dove !== "telefono" && avvisi.spenti; if (su && !dove) return null;
  return html`<div class="imp-spenti"><small>${s(!su ? "Spento, non arriva nessun avviso." : muto ? "Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare." : DOVE[uno ? "uno" : "tutti"][dove])}</small>${muto && html`<${Tasto} tipo="collega" onClick=${() => avvisi.impostazioni()}>Apri le impostazioni<//>`}</div>`;
}
export function ModuloAvviso({ id }) {
  const chiudi = useChiudi(), [b, setB] = useState(id ? null : { kind: "custom", title: "", time: adesso(), giorni: [], body: "", lead: 0, enabled: true }), m = (x) => setB({ ...b, ...x });
  useEffect(() => { if (id) calcola("settings.reminders.get", { id }).then(({ ok, data: r, error }) => { if (!ok) { mostraErrore(error); return chiudi(); } setB({ kind: r.kind, title: r.title ?? "", time: r.time || adesso(), giorni: scelti(r.weekdays), body: r.body ?? "", lead: r.lead_days ?? 0, enabled: !!r.enabled }); }); }, [id]);
  useBozza(b, !!b); if (!b) return null;
  const anticipo = ["appointment", "backup"].includes(b.kind), salva = async () => { if ((await scrivi("settings.reminders.save", { kind: b.kind, title: b.title.trim(), time: b.time, enabled: b.enabled, weekdays: b.giorni.join(","), body: b.body, ...(anticipo ? { lead_days: b.lead } : {}), ...(id ? { id } : {}) })) !== null) chiudi(); };
  return html`<div class="imp-avviso-modulo"><h2>${s(id ? "Modifica promemoria" : "Nuovo promemoria")}</h2><${Modulo}>
      <${Campo} titolo="Tipo"><${Menu} valore=${b.kind} voci=${TIPI} cambia=${(v) => m({ kind: v })} /><//><${Campo} titolo="Titolo"><${Testo} valore=${b.title} cambia=${(v) => m({ title: v })} /><//>
      <${Campo} titolo="Ora"><${Data} tipo="time" valore=${b.time} cambia=${(v) => m({ time: v })} /><//>
      <div class="imp-giorni">${GIORNI.map((g, i) => { const k = i + 1, su = b.giorni.includes(k); return html`<${Gettone} key=${g} su=${su} onClick=${() => m({ giorni: su ? b.giorni.filter((x) => x !== k) : [...b.giorni, k].sort((x, y) => x - y) })}>${g}<//>`; })}<small class=${b.giorni.length ? "nascosta" : ""}>${s("Senza giorni scelti vale ogni giorno.")}</small></div>
      <${Campo} titolo="Testo"><${Testo} righe=${1} segno="Testo" valore=${b.body} cambia=${(v) => m({ body: v })} /><//>
      ${anticipo && html`<div class="imp-pref"><span>${f("Anticipo: %lld giorni", b.lead)}</span><${Passo} nome="Anticipo" valore=${b.lead} min=${0} max=${30} cambia=${(v) => m({ lead: v })} /></div>`}
      <${Interruttore} titolo="Acceso" acceso=${b.enabled} cambia=${(v) => m({ enabled: v })} /><//>
    ${b.enabled && html`<${DoveSuona} uno />`}
    <${Comandi}><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!b.title.trim() || !b.time} onClick=${salva}>Salva<//><//></div>`;
}
export function Avvisi() {
  const [aperto, setAperto] = useState(null), lista = (get("settings.reminders.list") ?? []).filter((r) => !String(r.kind).startsWith("mind_")), apri = (id) => apertura.lascia(() => setAperto(id));
  const sotto = (id, titolo, dentro) => html`<${Apribile} sotto aperto=${aperto === id ? { id: "a" + id } : null} titolo=${titolo} chiudi=${() => setAperto(null)} pannello=${() => html`<${ModuloAvviso} id=${id} />`}>${dentro}<//>`;
  return html`<${Scheda} titolo="Promemoria" icona="bell"><${Acceso} titolo="Promemoria attivi" chiave="reminders.enabled" />
    <${DoveSuona} />
    ${lista.map((r) => html`<div key=${r.id}>${sotto(r.id, "Modifica promemoria", html`<div class="imp-pref avviso"><${Leva} acceso=${!!r.enabled} etichetta=${r.title} cambia=${(v) => scrivi("settings.reminders.set_enabled", { id: r.id, enabled: v })} /><span>${s(r.title)}</span><small>${[r.time, giorni(r.weekdays)].filter(Boolean).join(" · ")}</small>
      <${Tasto} tipo="tondo" icona="pencil" etichetta="Modifica il promemoria" onClick=${() => apri(r.id)} /><${Tasto} tipo="tondo" pericolo icona="meno-tondo" etichetta="Elimina il promemoria" onClick=${() => apertura.lascia(() => { setAperto(null); elimina("settings.reminders.delete", { id: r.id }, s(r.title)); })} /></div>`)}</div>`)}
    ${(aperto === null || aperto === 0) && sotto(0, "Nuovo promemoria", html`<div><${Tasto} icona="plus" onClick=${() => apri(0)}>Nuovo promemoria<//></div>`)}<//>`;
}

// ── Contatti: si scrive qui, poi si apre un'email già compilata. La invia la persona dalla sua posta.
const GENERI = [["idea", "Idea"], ["problem", "Problema"], ["question", "Domanda"]];
function Suggerimento({ chiudi }) {
  const [tipo, setTipo] = useState("idea"), [testo, setTesto] = useState(""), [aperta, setAperta] = useState(null), q = (x) => encodeURIComponent(x).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());
  const manda = async () => { const u = `mailto:${POSTA}?subject=${q("WellCraft: " + s(GENERI.find(([k]) => k === tipo)[1]))}&body=${q(testo.trim().replace(/\r?\n/g, "\r\n"))}`; setAperta(nellApp ? (await sistema("apri_indirizzo", { url: u })).ok : false); };
  return html`<${Foglio} titolo="Hai un suggerimento?" chiudi=${chiudi} classe="imp-suggerimento"><${Segmenti} voci=${GENERI} scelta=${tipo} cambia=${setTipo} nome="Hai un suggerimento?" />
    <textarea rows=${8} placeholder=${s("Che cosa miglioreresti?")} aria-label=${s("Il tuo suggerimento")} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} />
    <${NotaImp}>Si apre un’email con questo testo: la controlli e la invii tu. Non scrivere dati sulla tua salute.<//>
    ${aperta === true && html`<${NotaImp}>Email pronta nella tua app di posta: manca solo l’invio.<//>`}
    ${aperta === false && html`<${Avviso} prima="Non si apre la posta. " forte=${f("Scrivi a %@", POSTA)} dopo="." /><${Pulsante} onClick=${() => copia(testo)}>Copia il testo<//>`}
    <footer class="comandi"><${Tasto} tipo="primario" alto disabled=${!testo.trim()} onClick=${manda}>Inviacelo via mail<//></footer><//>`;
}

export function Preferenze() {
  const [d, larga] = useLarga(), due = larga >= 580, [scrive, setScrive] = useState(false);
  return html`<${Pagina} area="more" titolo=${titoloDi("settings")} indietro=${ritorno("settings")} larga=${1400}><div class=${"imp-preferenze" + (due ? " due" : "")} ref=${d}>
    <${Scheda} titolo="Aspetto e lingua" icona="aspect"><${Scelta} titolo="Tema" chiave="appearance.scheme" base="system" cambia=${mettiTema} voci=${[["system", "Come il sistema"], ["light", "Chiaro"], ["dark", "Scuro"]]} /><${Scelta} titolo="Distanza" chiave="units.distance" base="km" voci=${[["km", "km"], ["mi", "mi"]]} />
      <${RigaPref} titolo="Lingua"><${Segmenti} voci=${lingueScelte} scelta=${linguaScelta()} cambia=${(v) => chiusura.cambiaLingua(v)} nome="Lingua" /><//><//>
    <${Scheda} titolo="Aree visibili" icona="shield"><${Acceso} titolo="Allenamento" chiave="areas.training" /><${Acceso} titolo="Nutrizione" chiave="areas.nutrition" /><${Acceso} titolo="Salute" chiave="areas.health" /><${Acceso} titolo="Diario" chiave="areas.mind" /><small>${s("Valgono anche sul telefono.")}</small><//>
    <${Avvisi} />
    <div class="imp-pila"><${Scheda} titolo="Come ti chiami" icona="person"><${RigaPref} titolo="Nome"><${TestoImpostazione} chiave="profile.name" titolo="Nome" classe="imp-nome" /><//><small>${s("Altezza e anno di nascita si cambiano in Nutrizione › Obiettivi.")}</small><//>
      <${Scheda} titolo="Contatti" icona="busta"><${Riga} densa icona="pencil" titolo="Hai un suggerimento?" dettaglio="Un’idea, un problema, una domanda" fai=${() => setScrive(true)} /><//></div>
    <${RiquadroAggiornamenti} />${scrive && html`<${Suggerimento} chiudi=${() => setScrive(false)} />`}</div><//>`;
}
