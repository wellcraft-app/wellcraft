// «Permessi e informativa», ciò che la tua IA ha eliminato, le note che propone e il profilo (apple/App/MorePrivacyAI.swift, ContextNotesView.swift, AthleteBrain.swift).
// I testi dei consensi vengono dal nucleo, che ne registra versione e impronta: qui non si riscrivono.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, leggi, prova, scrivi, nellApp, mostraErrore } from "../nucleo.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi } from "../formati.js";
import { annuncia } from "../annuncio.js";
import { Icona, Tasto, useNonSalvato } from "../componenti.js";
import { Presenza } from "../movimento.js";
import { sincro, fai as faiSincro } from "../sincro.js";
import { motore } from "../assistente-motore.js";
import { custode } from "../custode.js";
import { Avviso, Chiede, Corpo, Etichetta, Leva, Lista, NotaImp, Pulsante, Riga, quando, sito, usaLarga } from "./impostazioni-parti.js";
import { Rimando } from "./impostazioni-ia.js";
import { caselle, puo, accendi, spegni } from "./impostazioni-permessi.js";

export const INFORMATIVA = sito("https://wellcraft.eu/informativa-app.html", "https://wellcraft.eu/privacy-en.html");
const GRUPPI = [["I tuoi dispositivi", ["daily", "server", "journal"]], ["La tua IA", ["ai_read", "ai_write", "mind_read", "mind_write"]], ["Se la IA legge da un tuo server", ["ai_claude", "ai_chatgpt"]]];
/** Chi non può leggere non può nemmeno scrivere. */
export const SERVE = { ai_write: "ai_read", mind_write: "mind_read" };
/** Il consenso c'è, ma la tabella dei permessi è spenta. */
const chiuso = (scopo) => { const c = caselle(scopo); return !!c && !c.some(([a, o]) => puo(a, o)); };

async function metti(scopo, si) {
  const c = caselle(scopo);
  if (c) {   // la stessa scelta della tabella: cambiano insieme
    if (si) return accendi([c[0]]);
    for (const [a, o] of c) await spegni(a, o);
    if ((await leggi("privacy.get"))?.choices.some((x) => x.purpose === scopo && x.granted)) await scrivi("privacy.set", { purpose: scopo, granted: false });
    return;
  }
  if ((await scrivi("privacy.set", { purpose: scopo, granted: si })) === null) return;
  if (["server", "daily", "journal"].includes(scopo) && sincro.collegata) faiSincro("ora", { dopo: true });   // la scelta vale subito
}

function Voce({ titolo, stato, aperta, apri, coda, children }) {
  return html`<div class="imp-voce"><hr /><div class="imp-voce-testa"><button type="button" aria-expanded=${aperta} aria-label=${`${f("Leggi il testo: %@", titolo)}. ${stato}`} onClick=${apri}><span><b>${titolo}</b><small>${stato}</small></span><span class=${"freccia" + (aperta ? " su" : "")}><${Icona} nome="down" lato=${16} /></span></button>${coda}</div>
    <${Presenza} su=${aperta}>${aperta && html`<div class="imp-voce-testo">${children}</div>`}<//></div>`;
}
export function Permessi() {
  const p = get("privacy.get"), [aperte, setAperte] = useState(() => new Set()), [dando, setDando] = useState(null), [storia, setStoria] = useState(false), [scollega, setScollega] = useState(false);
  if (!p) return null;
  const scelte = p.choices ?? [], avviso = scelte.find((c) => c.purpose === "notice") ?? {}, consensi = scelte.filter((c) => c.kind === "consent"), letta = !!avviso.granted;
  const gira = (id, su) => { const x = new Set(aperte); if (su) { x.delete(id); if (dando === id) setDando(null); } else x.add(id); setAperte(x); };
  const nome = (id) => nucleo(scelte.find((c) => c.purpose === id)?.title ?? id);
  const chiesto = get("sync.erase.asked")?.asked, rispondi = async (si) => (await import("../guscio.js")).rispondiCancella(si);
  const taglia = async () => { const r = await prova("privacy.disconnect_all"); if (!r.ok) return mostraErrore(r.error); await faiSincro("scollega_ia"); };
  const scelta = (c) => {
    const id = c.purpose, dato = !!c.granted, spento = chiuso(id), serve = SERVE[id] && consensi.find((x) => x.purpose === SERVE[id]), fermo = !dato && (!letta || (serve && !serve.granted));
    const stato = c.elsewhere ? s("L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.") : dato && spento ? s("Hai dato il consenso, ma nella tabella è spento: la tua IA non può farlo.") : dato ? f("Dato il %@", quando(c.at)) : c.renew ? s("Il testo è cambiato: per continuare serve di nuovo il tuo sì.") : fermo && letta ? f("Prima accendi «%@».", nucleo(serve?.title ?? "")) : s("Non dato");
    return html`<div key=${id}><${Voce} titolo=${nucleo(c.title)} stato=${stato} aperta=${aperte.has(id) || dando === id} apri=${() => gira(id, aperte.has(id) || dando === id)}
        coda=${html`<${Leva} acceso=${dato && !spento} spenta=${fermo} etichetta=${nucleo(c.title)} cambia=${(v) => { if (v) { setDando(id); annuncia(s("Leggi il testo, poi scegli.")); } else { setDando(null); metti(id, false); } }} />`}>
      <${Corpo}>${nucleo(c.text)}<//>${dando === id && !(dato && !spento) && !fermo && html`<div class="imp-scelta"><${Tasto} tipo="primario" onClick=${async () => { await metti(id, true); setDando(null); }}>Do il consenso<//><${Tasto} tipo="collega" onClick=${() => setDando(null)}>Non ora<//></div>`}<//>
      ${dato && spento && html`<div class="imp-togli"><${Pulsante} pericolo onClick=${() => metti(id, false)}>Togli il consenso<//></div>`}</div>`;
  };
  return html`<div class="imp-consensi">
    ${chiesto && html`<${Avviso} prima="Un altro dispositivo chiede di cancellare tutto. " dopo="Qui i dati ci sono ancora: decidi tu." /><${Pulsante} pericolo onClick=${() => rispondi(true)}>Cancella tutto qui<//><${Pulsante} onClick=${() => rispondi(false)}>Tieni i dati<//>`}
    <${Voce} titolo=${nucleo(avviso.title ?? "")} stato=${letta ? f("Letta il %@", quando(avviso.at)) : s("Da leggere")} aperta=${!letta || aperte.has("notice")} apri=${() => gira("notice", !letta || aperte.has("notice"))}><${Corpo}>${nucleo(avviso.text ?? "")}<//><${NotaImp}>Su Windows la mappa della corsa arriva da OpenFreeMap, non da Apple. Se scarichi la dettatura, il file arriva da Hugging Face; la tua voce resta sul PC. Anche questa app chiede a wellcraft.eu se c’è una versione nuova: lo spegni in Impostazioni › Preferenze.<//><div class="imp-link"><${Rimando} url=${INFORMATIVA}>Leggi la pagina completa<//></div>
      ${!letta && html`<${Pulsante} stile="primario" onClick=${() => { metti("notice", true); gira("notice", true); }}>${avviso.renew ? "Ho letto il testo nuovo" : "Ho letto"}<//>`}<//>
    ${!letta && html`<${NotaImp}>Prima leggi «Dove stanno i tuoi dati».<//>`}
    ${(consensi.some((c) => c.granted) || sincro.collegata) && html`<${Pulsante} pericolo onClick=${() => setScollega(true)}>Scollega tutto<//>`}
    ${GRUPPI.map(([t, scopi]) => html`<section key=${t}><${Etichetta}>${t}<//>${scopi.includes("ai_read") && html`<${NotaImp}>Sono le stesse scelte di «Che cosa può fare la tua IA»: se ne cambi una, cambia anche l’altra.<//>`}<div class="imp-stacco" />${scopi.map((x) => consensi.find((c) => c.purpose === x)).filter(Boolean).map(scelta)}</section>`)}
    <${NotaImp}>${f("Riguarda: %@", nucleo(p.covers ?? ""))}<//>
    ${p.erasing && html`<${Avviso} prima="Cancellazione dal server in corso: " forte="si completa alla prossima sincronizzazione" dopo=". Sui tuoi dispositivi non cambia nulla." />`}
    <${NotaImp}>${f("Versione %lld dei testi.", p.version ?? 1)}<//>
    ${p.history?.length > 0 && html`<${Lista}><${Riga} icona="doc" titolo="Le tue scelte" valore=${String(p.history.length)} freccia=${false} fai=${() => setStoria(!storia)} />${storia && p.history.map((h, i) => html`<${Riga} key=${i} titolo=${`${nome(h.purpose)}: ${s(h.purpose === "notice" ? "letta" : h.granted ? "dato" : "tolto")}`} dettaglio=${f("%@ · versione %lld · impronta %@", quando(h.at), h.version ?? 0, String(h.text_hash ?? "").slice(0, 8))} />`)}<//>`}
    ${scollega && html`<${Chiede} titolo="Scollegare tutto?" testo="Gli altri dispositivi e le IA collegate a un tuo server smettono di ricevere i tuoi dati. Ciò che hanno già ricevuto resta a loro. Qui non cambia nulla." fatto="Scollega tutto" fai=${taglia} chiudi=${() => setScollega(false)} />`}</div>`;
}

// ── Eliminato dalla tua IA
export function Cestino() {
  const l = get("trash.list"), [svuota, setSvuota] = useState(false); if (!l) return null;
  const via = async () => {
    const r = await scrivi("trash.empty"); if (r) motore.svuotato(); if (!r || !nellApp) return;
    // Solo adesso si tolgono i file di documenti e foto: finché si potevano ripristinare servivano.
    const file = [...(r.documents ?? []).map((x) => "Salute/Documenti/" + x), ...(r.area_docs ?? []).map((x) => "Documenti/" + x), ...(r.photos ?? []).map((x) => (x.startsWith("Foto/") ? x : "Foto/" + x))];
    // Si dicono per nome: uno eliminato prima che il nucleo li segnasse resterebbe. Se intanto lo usa un'altra voce, il controllo lo lascia.
    if (file.length) custode.controlla(file);
  };
  if (!l.length) return html`<${Lista} piena classe="sotto-testa"><b class="imp-capo">${s("Niente da recuperare")}</b><${Corpo}>Quando la tua IA elimina qualcosa, lo trovi qui e puoi ripristinarlo.<//><//>`;
  const area = (a) => (a === "nutrition" ? ["food", "nutrition"] : a === "health" ? ["health", "health"] : a === "mind" ? ["mind", "mind"] : ["train", "training"]);
  return html`<div><${Lista}>${l.map((t) => html`<${Riga} key=${t.id} icona=${area(t.area)[0]} area=${area(t.area)[1]} titolo=${t.title} dettaglio=${`${s(t.what)} · ${quando(t.at)} · ${t.client}`} valore="Ripristina" freccia=${false} fai=${() => scrivi("trash.restore", { id: t.id })} />`)}<//>
    <${NotaImp}>Ripristinare una voce la riporta su tutti i dispositivi collegati.<//>${l.some((t) => t.cmd === "health.documents.delete") && html`<${NotaImp}>Gli accessi a un documento eliminato restano revocati anche se lo ripristini.<//>`}
    <${Pulsante} stile="testo" pericolo onClick=${() => setSvuota(true)}>Svuota<//>
    ${svuota && html`<${Chiede} titolo="Eliminare per sempre?" testo="Queste voci non si potranno più recuperare." fatto="Elimina" fai=${via} chiudi=${() => setSvuota(false)} />`}</div>`;
}

// ── Abitudini e note
const TIPI = { habit: "Abitudine", preference: "Preferenza", constraint: "Vincolo", event: "Evento", routine: "Routine", note: "Nota" }, AREE_NOTE = { nutrition: "Nutrizione", training: "Allenamento", pantry: "Credenza", health: "Salute", general: "Generale" };
export function NoteIA() {
  const note = get("context.list")?.notes, [per, setPer] = useState(null); if (!note) return null;
  const proposte = note.filter((x) => x.status === "proposed"), attive = note.filter((x) => ["confirmed", "expired"].includes(x.status)), vecchie = note.filter((x) => ["forgotten", "rejected", "superseded"].includes(x.status));
  const decide = (cmd, x) => scrivi(cmd, { id: x.id, version: x.version ?? 1, explicit: true }), dimentica = (x, hard) => scrivi("context.forget", { id: x.id, hard, preview: false, explicit: true });
  const righe = (x, cambia) => [s(TIPI[x.kind] ?? "Nota"), s(AREE_NOTE[x.area] ?? "Generale"), x.status === "proposed" && s(cambia ? "cambia una nota che hai confermato" : String(x.source ?? "").startsWith("agent:") ? "proposta dalla tua IA" : "proposta"), x.status === "rejected" && s("rifiutata"), x.status === "superseded" && s("mai confermata"), x.status === "expired" ? s("scaduta") : x.review_due && s("da rivedere: vale ancora?")].filter(Boolean).join(" · ");
  const Nota1 = (x, tasti, cambia) => html`<${Lista} piena key=${x.id + x.version} classe="imp-nota-ia"><b class="imp-capo">${x.title}</b>${x.body && html`<${Corpo}>${x.body}<//>`}<${NotaImp}>${righe(x, cambia)}<//><div class="imp-scelta">${tasti}</div><//>`;
  if (!note.length || !(proposte.length + attive.length + vecchie.length)) return html`<${Lista} piena><b class="imp-capo">${s("Ancora nessuna nota")}</b><${Corpo}>La tua IA può proporre abitudini e preferenze da ricordare. Valgono solo quelle che confermi tu.<//><//>`;
  return html`<div>${proposte.length > 0 && html`<${Etichetta}>Da confermare<//>${proposte.map((x) => Nota1(x, html`<${Tasto} onClick=${() => decide("context.confirm", x)}>Conferma<//><${Tasto} pericolo onClick=${() => decide("context.reject", x)}>Rifiuta<//>`, attive.some((y) => y.id === x.id)))}`}
    ${attive.length > 0 && html`<${Etichetta}>Confermate<//>${attive.map((x) => Nota1(x, html`<${Tasto} onClick=${() => dimentica(x, false)}>Dimentica<//>`))}<${NotaImp}>Una nota dimenticata non guida più la tua IA. La puoi ripristinare.<//>`}
    ${vecchie.length > 0 && html`<${Etichetta}>Dimenticate e rifiutate<//>${vecchie.map((x) => Nota1(x, html`${x.status === "forgotten" && html`<${Tasto} onClick=${() => scrivi("context.restore", { id: x.id, explicit: true })}>Ripristina<//>`}<${Tasto} pericolo onClick=${() => setPer(x)}>Elimina<//>`))}`}
    ${per && html`<${Chiede} titolo="Eliminare per sempre?" testo=${f("«%@» e la sua storia spariscono da tutti i dispositivi collegati. Non si potrà più recuperare.", per.title)} fatto="Elimina" fai=${() => dimentica(per, true)} chiudi=${() => setPer(null)} />`}</div>`;
}

// ── Il tuo profilo
const CAMPI = [["goals", "I tuoi obiettivi", "Dove vuoi arrivare, con le tue parole. Per esempio una gara, una forza, una costanza."], ["non_negotiables", "Punti fermi", "Ciò che non si tocca: sonno, giorni liberi, orari, cibi che non vuoi."], ["context", "Contesto", "Vita e allenamento: lavoro, palestra, attrezzatura, tempi reali della settimana."]];
export function Profilo() {
  const p = get("brain.profile.get"), [v, setV] = useState(null), era = useRef(null), [toglie, setToglie] = useState(false), larga = usaLarga();
  const carica = (x) => { const c = Object.fromEntries(CAMPI.map(([k]) => [k, x[k] ?? ""])); era.current = c; setV(c); };
  useEffect(() => { if (p && !v) carica(p); }, [!!p]);
  useNonSalvato(!!v && CAMPI.some(([k]) => v[k] !== era.current[k]));
  if (!p || !v) return null;
  const salva = async () => { if ((await scrivi("brain.profile.save", { preview: false, ...v, ...(p.exists ? {} : { interview_at: oggi() }) })) !== null) carica(await leggi("brain.profile.get")); };
  return html`<div class="imp-profilo"><${Lista} piena><h3 class="imp-titolone">${s("Obiettivi, punti fermi, contesto")}</h3><${Corpo}>È ciò che la tua IA legge prima di farti domande, insieme ai fatti degli ultimi 90 giorni. Nessun voto: solo le tue parole. Salute e Diario restano nelle loro sezioni, con i loro permessi.<//>
      ${p.exists && !p.confirmed && html`<${NotaImp}>${f("Scritto da %@, da confermare: leggilo, correggilo se serve, poi conferma.", p.written_by ?? s("la tua IA"))}<//><${Pulsante} stile="primario" onClick=${() => scrivi("brain.profile.confirm")}>Conferma così com'è<//>`}<//>
    <div class=${"imp-campi" + (larga >= 760 ? " tre" : "")}>${CAMPI.map(([k, t, segno]) => html`<div key=${k}><${Etichetta}>${t}<//><${Lista} piena><textarea aria-label=${s(t)} aria-description=${s(segno)} value=${v[k]} onInput=${(e) => setV({ ...v, [k]: e.currentTarget.value })} />${!v[k] && html`<${NotaImp}>${segno}<//>`}<//></div>`)}</div>
    <${Pulsante} stile="primario" onClick=${salva}>${p.exists ? "Salva le modifiche" : "Salva il profilo"}<//>
    <${NotaImp}>Puoi anche dettarlo: chiedi alla tua IA «intervistami e salva il mio profilo». WellCraft le chiede di mostrarti prima l'anteprima e di aspettare la tua conferma; poi lo confermi qui. Puoi chiederle anche di correggerlo o cancellarlo.<//>
    ${p.exists && html`<${Pulsante} stile="testo" onClick=${() => setToglie(true)}>Cancella il profilo<//>`}
    ${toglie && html`<${Chiede} titolo="Cancellare il profilo?" testo="Obiettivi, punti fermi e contesto si cancellano da tutti i dispositivi. Allenamenti e pasti restano." fatto="Cancella" fai=${async () => { if ((await scrivi("brain.profile.delete", { preview: false })) !== null) carica(await leggi("brain.profile.get")); }} chiudi=${() => setToglie(false)} />`}</div>`;
}
