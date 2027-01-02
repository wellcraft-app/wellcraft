// Spesa e Credenza (mac/App/MacPantry.swift): la lista nasce dai pasti previsti e dalle ricette; ciò che si è preso passa in casa, e da casa si scala.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, erroreDi, calcola, prova, scrivi, mostraErrore } from "../nucleo.js";
import { nav } from "../nav.js";
import { s, f, specie } from "../lingua.js";
import { oggi, sposta, dataAnno, dataCorta, n, scritto, numero, fuori } from "../formati.js";
import { Scheda, Tasto, Icona, Segmenti, Menu, Spunta, Data, Apribile, useBozza, usePausa } from "../componenti.js";
import { TastoTestata, MenuTestata, CercaTestata } from "../bacheca.js";
import { Colonne } from "../colonne.js";
import { elimina, chiudi as scordaAnnulla, offri } from "../annulla.js";
import { LUOGHI, quantita, scade, passoDi, vociAltro, num } from "./nutrizione-comune.js";
import { Scala } from "./nutrizione-pasti.js";
import { Lascia } from "./nutrizione-scelta.js";
import { PaginaAlta, Elenco, Niente, conInvio, useUltimo } from "./nutrizione-pagine.js";

const VOCI_LUOGO = LUOGHI.map((l) => [l, l]);

// ── Credenza
export function Credenza() {
  const [luogo, setLuogo] = useState(""), [q, setQ] = useState(""), [scelta, setScelta] = useState(null), [mette, setMette] = useState(false), args = { date: oggi() }, tutto = useUltimo(get("pantry.list", args)), guasto = erroreDi("pantry.list", args), ogni = tutto?.items ?? [], cerca = q.trim().toLowerCase();
  const righe = ogni.filter((v) => (!luogo || v.place === luogo) && (!cerca || s(v.name).toLowerCase().includes(cerca))), voce = ogni.find((v) => (v.ids ?? [v.id]).includes(scelta));
  const coda = html`<${CercaTestata} valore=${q} cambia=${setQ} segno="Cerca nella credenza" /><${TastoTestata} icona="plus" lato=${20} title=${s("Scrivi cosa hai comprato o cosa c'è in casa")} onClick=${() => setMette(true)}>Aggiungi alla credenza<//><${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  const vuoto = guasto ? html`<${Niente} icona="alert" titolo="Non riesco a leggere i dati" testo="Riprova fra poco." />` : tutto && (ogni.length ? html`<${Niente} icona="frigo" titolo="Niente qui" testo="Cambia la ricerca o il luogo." />` : html`<${Niente} icona="frigo" titolo="Qui tieni ciò che hai in casa" testo="Aggiungi cosa c'è nel frigo, nel freezer e in dispensa. Quando registri un pasto puoi scalare ciò che hai usato." />`);
  return html`<${PaginaAlta} vista="nutPantry" classe="due parti-credenza" coda=${coda}>
    <div class="colonna-alta"><div class="barra-elenco"><${Segmenti} nome="Dove sta" voci=${[["", "Tutto"], ...VOCI_LUOGO]} scelta=${luogo} cambia=${setLuogo} /></div>
      <${Elenco} nome="Credenza" righe=${righe} scelta=${voce?.id} scegli=${setScelta} disegna=${(v) => html`<span><b>${s(v.name)}</b><small>${[s(v.place), scade(v.days_left)].filter(Boolean).join(" · ")}</small></span><em>${quantita(v.qty ?? 0, v.unit)}</em>`} vuoto=${vuoto} /></div>
    <aside class="lato-alto"><${Apribile} invece aperto=${mette || null} titolo="Aggiungi alla credenza" chiudi=${() => setMette(false)} pannello=${() => html`<${Metti} chiudi=${() => setMette(false)} />`}>
      <div class="pila-lato"><${Scala} giorno=${oggi()} />${voce ? html`<${InCasa} key=${voce.id} v=${voce} via=${() => setScelta(null)} />` : html`<${Niente} icona="frigo" titolo="Scegli un alimento" testo="Quantità, luogo e scadenza compaiono qui." />`}</div><//></aside><//>`;
}
/** Un alimento: quanto ne resta, dove sta, quando scade. */
function InCasa({ v, via }) {
  const q = v.qty ?? 0, passo = passoDi(v.unit, q), [testo, setTesto] = useState(scritto(q, 1)), [detto, setDetto] = useState(null), visto = useRef(testo), imposta = (a) => scrivi("pantry.set", { id: v.id, ...a });
  // `visto`: il testo mandato, o arrivato dall'archivio. Ciò che si scrive dopo resta, anche se intanto arriva la quantità nuova.
  useEffect(() => { const era = visto.current; visto.current = scritto(q, 1); setTesto((t) => (t === era ? scritto(q, 1) : t)); }, [q]);
  const cambia = async (a) => { visto.current = testo; const r = await prova("pantry.adjust", { id: v.id, ...a }); setDetto(r.ok ? null : r.error.message); };
  const salva = () => { const x = numero(testo, q, 1); if (x === null || x < 0 || x > 100000) setDetto(s("Scrivi un numero, anche zero.")); else cambia({ set: x }); };
  /** La quantità vera, anche se la pagina non ha ancora riletto: 0 se non c'è più, null se non si legge (e lo si dice). */
  const quanta = async () => { const r = await calcola("pantry.list", { date: oggi() }); return r.ok ? r.data?.items?.find((x) => (x.ids ?? [x.id]).includes(v.id))?.qty ?? 0 : (mostraErrore(r.error), null); };
  // «Annulla» la rimette solo se intanto non ne è entrata altra.
  const rimetti = async (q) => { const ora = await quanta(); if (ora === null) return; if (ora > 0) return mostraErrore({ code: "changed", message: s("Intanto in credenza la quantità è cambiata: resta quella nuova.") }); return scrivi("pantry.adjust", { id: v.id, set: q }); };
  const finito = async () => { const q = await quanta(); if (q === null) return;
    if (!(await scrivi("pantry.adjust", { id: v.id, set: 0, reason: "finito" }))) return; await scordaAnnulla(); offri(s(v.name), () => rimetti(q), f("Finito: %@", s(v.name))); via(); };
  return html`<h2 class="grande">${s(v.name)}</h2>
    <${Scheda} titolo="Quanto ne hai" icona="scale" area="nutrition"><div class="fila quanto-ne-hai" onKeyDown=${conInvio(salva)}><${Tasto} tipo="tondo" etichetta="Ne ho meno" disabled=${q <= 0} onClick=${() => cambia({ delta: -Math.min(passo, q) })}><${Icona} nome="meno" lato=${17} /><//><input type="text" inputmode="decimal" class="destra" style=${{ width: "90px" }} aria-label=${s("Quantità")} aria-invalid=${fuori(testo, 100000)} value=${testo} onFocus=${(e) => e.currentTarget.select()} onInput=${(e) => setTesto(e.currentTarget.value)} /><span class="sub">${v.unit}</span><${Tasto} tipo="tondo" etichetta="Ne ho di più" onClick=${() => cambia({ delta: passo })}><${Icona} nome="plus" lato=${17} /><//>${testo !== scritto(q, 1) && html`<${Tasto} onClick=${salva}>Salva<//>`}</div>${detto && html`<small class="scuro" role="alert">${detto}</small>`}<//>
    <${Scheda} titolo="Luogo e scadenza" icona="frigo" area="nutrition"><div class="fila"><span>${s("Dove sta")}</span><span class="spazio" /><${Menu} aria-label=${s("Dove sta")} valore=${v.place} cambia=${(place) => imposta({ place })} voci=${VOCI_LUOGO} /></div>
      <div class="fila riga-scadenza"><${Spunta} titolo="Data di scadenza" acceso=${!!v.expires} cambia=${(si) => imposta({ expires: si ? sposta(oggi(), 7) : "" })} /><span class="spazio" />${v.expires && html`<small>${scade(v.days_left)}</small><${Data} aria-label=${s("Data di scadenza")} valore=${v.expires} cambia=${(expires) => expires && imposta({ expires })} />`}</div><//>
    <div class="fila"><${Tasto} title=${s("Resta nell'elenco dei finiti, non in credenza")} onClick=${finito}>È finito<//><${Tasto} pericolo title=${s("Toglie anche lo storico di questo alimento")} onClick=${async () => { if (await elimina("pantry.remove", { id: v.id }, s(v.name))) via(); }}>Elimina<//></div>`;
}
/** Una riga per alimento, anche incollate: sotto si vede che cosa si è capito, prima di scriverlo. */
function Metti({ chiudi }) {
  const [testo, setTesto] = useState(""), [luogo, setLuogo] = useState(""), [detto, setDetto] = useState(null), pausa = usePausa(testo, 150), scritta = testo.trim() !== "", args = (t) => ({ text: t, date: oggi(), ...(luogo ? { place: luogo } : {}) });
  // Si conferma solo ciò che si vede: finché arriva la lettura di questo testo e di questo luogo resta in vista quella di prima, e il pulsante è fermo.
  const arrivato = get("pantry.parse", args(pausa.trim() ? pausa : testo)), capito = useUltimo(arrivato), righe = scritta ? capito?.items ?? [] : [], intere = pausa === testo && !!arrivato && righe.length > 0 && righe.every((p) => (p.issues ?? []).every((x) => !x.includes("manca") && !x.includes("non valida")));
  useBozza(testo); const va = useRef(false);
  // Un secondo clic mentre si salva aggiungerebbe tutto due volte.
  const salva = async () => { if (va.current) return; va.current = true; const r = await prova("pantry.add_text", { ...args(testo), preview: false }); if (r.ok) return chiudi(); va.current = false; setDetto(r.error.message); };
  return html`<div class="modulo-lato metti-credenza"><h2 class="grande">${s("Aggiungi alla credenza")}</h2><small>${s("Una riga per alimento. Puoi incollare più righe insieme.")}</small><textarea autofocus aria-label=${s("Alimenti da aggiungere")} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} />
    <div class="fila"><span>${s("Dove va")}</span><${Segmenti} nome="Dove va" voci=${[["", "Come capisco"], ...VOCI_LUOGO]} scelta=${luogo} cambia=${setLuogo} /></div>
    ${!scritta ? html`<small>${s("«500 g riso», «6 uova», «latte 1,5 l», «yogurt 4 scade 18/12». Una riga «Frigo:», «Freezer:» o «Dispensa:» cambia il luogo delle righe che seguono.")}</small>` : !righe.length ? capito && html`<small>${s("Non trovo nessun alimento nel testo.")}</small>` : html`<h3 class="nut-testa">${s("Ho capito")}</h3>${righe.map((p, i) => html`<div key=${i} class="capito"><span><b>${s(p.name || p.raw)}</b><small>${[s(p.place) + (p.place_guessed ? s(" (scelto da me)") : ""), p.expires && f("scade %@", dataCorta(p.expires)), ...(p.issues ?? []).map((x) => s(x))].filter(Boolean).join(" · ")}</small></span><em>${quantita(p.qty ?? 0, p.unit)}</em></div>`)}`}
    ${detto && html`<small class="scuro" role="alert">${detto}</small>`}<p class="destra-riga"><${Lascia} chiudi=${chiudi} /><${Tasto} tipo="primario" disabled=${!intere} onClick=${salva}>${righe.length === 1 ? s("Aggiungi 1 alimento") : f("Aggiungi %lld alimenti", righe.length)}<//></p></div>`;
}

// ── Spesa
const daDove = (x) => (x.startsWith("Ricetta: ") ? f("Ricetta: %@", s(x.slice(9))) : s(x));
export function Spesa() {
  const [giorni, setGiorni] = useState(7), [nome, setNome] = useState(""), [quanto, setQuanto] = useState(""), [passaggio, setPassaggio] = useState(null), [detto, setDetto] = useState(null), a = sposta(oggi(), giorni - 1), dati = useUltimo(get("pantry.shopping", { from: oggi(), to: a })), voci = dati?.items ?? [], ricette = get("nutrition.recipes.list") ?? [], prese = voci.filter((v) => v.checked).length;
  const reparti = [...new Set(voci.map((v) => v.department))].sort(), porzioni = Object.fromEntries((dati?.recipes ?? []).map((r) => [r.id, r.servings]));
  const aggiungi = async () => { if (nome.trim() && (await scrivi("nutrition.shopping.add", { name: nome, quantity: quanto }))) { setNome((t) => (t === nome ? "" : t)); setQuanto((t) => (t === quanto ? "" : t)); } };
  const proponi = async () => { const r = await prova("pantry.from_shopping", { date: oggi(), to: a, preview: true }); if (r.ok) { setPassaggio(r.data); setDetto(null); } else setDetto(r.error.message); };
  const coda = html`${prese > 0 && html`<${TastoTestata} icona="frigo" lato=${19} title=${s("Metti in credenza ciò che hai preso")} onClick=${proponi}>${f("Metti in credenza (%lld)", prese)}<//>`}<${MenuTestata} testo="Altro" voci=${vociAltro()} />`;
  return html`<${PaginaAlta} vista="nutShopping" classe="una parti-spesa" coda=${coda}>
    <${Apribile} sotto aperto=${passaggio && { id: "passa" }} titolo="Metti in credenza" chiudi=${() => setPassaggio(null)} pannello=${() => passaggio && html`<${Passaggio} p=${passaggio} chiudi=${() => setPassaggio(null)} fallito=${setDetto} />`}>
      <div class="barra-elenco barra-spesa"><${Segmenti} nome="Periodo" voci=${[[3, "3 giorni"], [7, "7 giorni"], [14, "14 giorni"]]} scelta=${giorni} cambia=${setGiorni} /><small>${f("dal %@ al %@", dataAnno(oggi()), dataAnno(a))}</small><span class="spazio" />
        <span class="a-mano" onKeyDown=${conInvio(aggiungi)}><input type="text" style=${{ width: "190px" }} placeholder=${s("Aggiungi a mano")} aria-label=${s("Aggiungi a mano")} value=${nome} onInput=${(e) => setNome(e.currentTarget.value)} /><input type="text" style=${{ width: "90px" }} placeholder=${s("Quantità")} aria-label=${s("Quantità")} value=${quanto} onInput=${(e) => setQuanto(e.currentTarget.value)} /><${Tasto} disabled=${!nome.trim()} onClick=${aggiungi}>Aggiungi<//></span></div><//>
    ${detto && html`<small class="scuro detto-spesa" role="alert">${detto}</small>`}
    ${dati && (!voci.length && !ricette.length ? html`<${Niente} icona="pot" titolo="Niente da comprare" testo="La lista nasce dai pasti previsti e dalle ricette scelte nel periodo." />`
      : html`<div class="scorre-spesa"><${Colonne} minimo=${320}>${reparti.map((d) => html`<${Scheda} key=${d} titolo=${specie(d)} icona="pot" area="nutrition">${voci.filter((v) => v.department === d).map((v) => html`<${DaComprare} key=${v.name} v=${v} />`)}<//>`)}${ricette.length > 0 && html`<${Scheda} key="ricette" titolo="Ricette da cucinare" icona="ricetta" area="nutrition">${ricette.map((r) => html`<${DaCucinare} key=${r.id} r=${r} q=${porzioni[r.id] ?? 0} />`)}<//>`}<//></div>`)}<//>`;
}
function DaComprare({ v }) {
  const fonti = (v.sources ?? []).map(daDove).join(" · "), casa = (v.in_pantry ?? []).map((x) => `${n(x.qty, 0)} ${x.unit} (${s(x.place).toLowerCase()})`).join(", ");
  return html`<div class="da-comprare"><label class="spunta"><input type="checkbox" checked=${!!v.checked} onChange=${(e) => scrivi("nutrition.shopping.check", { name: v.name, checked: e.currentTarget.checked })} /><span><b class=${v.checked ? "presa" : ""}>${s(v.name)}</b>${fonti && html`<small>${fonti}</small>`}${casa && html`<small>${s("In credenza: ")}${casa}</small>`}</span></label><small>${v.manual ? v.quantity : `${num(v.grams)} g`}</small>${!!v.manual && html`<${Tasto} tipo="tondo" aria-label=${f("Togli %@", s(v.name))} title=${f("Togli %@", s(v.name))} onClick=${() => elimina("nutrition.shopping.remove", { name: v.name }, s(v.name))}><${Icona} nome="meno-tondo" lato=${19} /><//>`}</div>`;
}
function DaCucinare({ r, q }) {
  const nome = s(r.name), conto = useRef(null);
  // I clic rapidi si sommano, anche se il primo non è ancora tornato dall'archivio.
  const metti = async (di) => { const mio = (conto.current = { v: Math.min(100, Math.max(0, (conto.current?.v ?? q) + di)) }), via = () => { if (conto.current === mio) conto.current = null; }; if (await scrivi("nutrition.shopping.set_recipe", { id: r.id, servings: mio.v })) setTimeout(via, 300); else via(); };
  return html`<div class="da-cucinare"><span><b>${nome}</b><small>${q === 0 ? s("Non in lista") : q === 1 ? s("1 porzione") : f("%@ porzioni", n(q, 0))}</small></span><${Tasto} tipo="tondo" aria-label=${f("Meno porzioni di %@", nome)} disabled=${q <= 0} onClick=${() => metti(-1)}><${Icona} nome="meno" lato=${17} /><//><${Tasto} tipo="tondo" aria-label=${f("Più porzioni di %@", nome)} onClick=${() => metti(1)}><${Icona} nome="plus" lato=${17} /><//></div>`;
}
/** Che cosa andrebbe in credenza e dove: si scrive solo dopo la conferma. */
function Passaggio({ p, chiudi, fallito }) {
  const si = p.items.filter((x) => x.included), no = p.items.filter((x) => !x.included).map((x) => s(x.name));
  const conferma = async () => { const r = await prova("pantry.from_shopping", { date: oggi(), to: p.to, names: si.map((x) => x.name), preview: false }); chiudi(); if (r.ok) setTimeout(() => nav.mostra("nutPantry")); else fallito(r.error.message); };
  return html`<div class="foglietto passaggio"><h3 class="nut-testa">${s(si.length ? "Mettere in credenza?" : "Niente di nuovo da mettere")}</h3>${si.map((x, i) => html`<div key=${i} class="riga-passaggio"><span>${s(x.name)}</span><small>${quantita(x.qty ?? 0, x.unit)} · ${s(x.place)}</small></div>`)}
    ${no.length > 0 && html`<small>${s("Già passate di recente: ")}${no.join(", ")}.</small>`}${si.length > 0 && html`<small>${s("Il luogo lo scelgo io; lo cambi poi dalla credenza.")}</small>`}<p class="destra-riga"><${Lascia} chiudi=${chiudi} />${si.length > 0 && html`<${Tasto} tipo="primario" onClick=${conferma}>Metti in credenza<//>`}</p></div>`;
}
