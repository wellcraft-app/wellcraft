// La scheda della sincronizzazione (mac/App/MacSync.swift). Lo scambio, il codice e la chiave li tiene windows/ponte/src/sincro: qui si sceglie e si legge.
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, prova } from "../nucleo.js";
import { s, f, nucleo } from "../lingua.js";
import { Scheda, Segmenti, Tasto, Menu } from "../componenti.js";
import { sincro, fai, rileggi, condivise, NotaFermo, NotaTrattenuti, DomandaRiquadri } from "../sincro.js";
import { Chiede, Leva, copia } from "./impostazioni-parti.js";

const Nota = ({ children, male }) => html`<small class=${male ? "imp-male-testo" : ""}>${typeof children === "string" ? s(children) : children}</small>`;
const errore = (r) => nucleo(r.error?.message ?? "Non è riuscito");

/** «Stessi riquadri su tutti i dispositivi» (mac/App/DeskShared.swift). */
export const Condivisi = () => html`<div class="imp-condivisi"><label><span><b>${s("Stessi riquadri su tutti i dispositivi")}</b><small>${s("Ordine, formato e riquadri nascosti cambiano insieme. Se lo spegni, questo dispositivo tiene i suoi.")}</small></span><${Leva} acceso=${condivise.accese} cambia=${(v) => condivise.accendi(v)} /></label><${DomandaRiquadri} scheda=${false} /></div>`;

/** Il codice contiene la chiave: negli appunti resta tre minuti. */
let pulizia = 0;
async function copiaPerPoco(testo) {
  if (!(await copia(testo))) return; clearTimeout(pulizia);
  pulizia = setTimeout(async () => { try { if ((await navigator.clipboard.readText()) !== testo) return; } catch { /* senza il permesso di leggere non si sa: si toglie comunque, contiene la chiave */ } copia(""); }, 180e3);
}
function Codice({ codice, server, nascondi }) {
  const [qr, setQr] = useState(null);
  useEffect(() => { if (!server) fai("qr", { testo: codice }).then((r) => r.ok && setQr(r.data)); }, [codice]);
  return html`<div class="imp-codice"><hr />${server ? html`<${Nota}>Copia il codice e incollalo quando il server lo chiede. Il server tiene la chiave e può leggere i tuoi dati: gli serve per mostrarli a Claude.<//>`
      : html`<${Nota}>Sull'iPhone apri Impostazioni › Sincronizzazione › Collega e inquadra il QR, oppure incolla il codice.<//><div class="imp-qr">${qr && html`<svg viewBox=${`0 0 ${qr.lato} ${qr.lato}`} role="img" aria-label=${s("Codice QR per collegare l'iPhone")} shape-rendering="crispEdges"><path d=${qr.d} /></svg>`}</div>`}
    ${sincro.codice && html`<${Nota}>${html`${sincro.codice}`}<//>`}<div><${Tasto} onClick=${() => copiaPerPoco(codice)}>Copia il codice<//></div>
    <${Nota}>${html`${f("Il codice contiene la chiave: dallo solo al %@ e poi chiudilo.", server ? "server" : s("tuo iPhone"))}`}<//><div><${Tasto} tipo="collega" onClick=${nascondi}>Nascondi<//></div></div>`;
}

export function SchedaSincro() {
  const [reti, setReti] = useState([]), [rete, setRete] = useState(""), [porta, setPorta] = useState("7077"), [remoto, setRemoto] = useState(""), [token, setToken] = useState(""), [dove, setDove] = useState("mac");
  const [codice, setCodice] = useState(null), [guasto, setGuasto] = useState(null), [lavora, setLavora] = useState(false), [chiede, setChiede] = useState(null), vivo = useRef(true);
  useEffect(() => { rileggi(); fai("indirizzi").then((r) => { if (vivo.current && r.ok) { setReti(r.data); setRete((x) => x || r.data[0]?.ip || ""); } }); return () => { vivo.current = false; }; }, []);
  const adulto = get("privacy.get")?.choices?.some((c) => c.purpose === "adult" && c.granted), l = sincro.dati.link ?? {}, casella = sincro.dati.host ?? {}, prova_ = sincro.dati.summary?.demo_present, altrove = dove !== "mac", numero = Number(porta), portaOk = Number.isInteger(numero) && numero > 0 && numero < 65536;
  const lancia = async (cmd, args, server) => { setLavora(true); setGuasto(null); const r = await fai(cmd, args); if (r.ok) { setCodice({ testo: r.data.codice, server }); setToken(""); } else setGuasto(errore(r)); setLavora(false); };
  const scambia = async (cmd) => { setGuasto(null); const r = await fai(cmd); if (!r.ok) setGuasto(errore(r)); };
  const crea = async () => {
    // L'età si chiede una volta sola, prima del primo collegamento.
    if (!adulto) { const r = await prova("privacy.set", { purpose: "adult", granted: true }); if (!r.ok) return setGuasto(errore(r)); }
    lancia("crea", altrove ? { qui: false, remoto: remoto.trim(), token } : { qui: true, indirizzo: rete, porta: numero }, false);
  };
  const nuovo = (server) => { setCodice(null); lancia("codice", { per: server ? "server" : "iphone" }, server); };
  const altri = Math.max(0, (casella.devices ?? []).filter((d) => d.label !== l.new_access?.label).length - 1), aperte = sincro.versioni.filter((v) => v.aperta);
  const demo = prova_ && html`<${Nota}>Ci sono dati di prova su questo Mac: restano qui e non vengono mai inviati.<//>`;

  const daCollegare = () => html`<p class="imp-corpo">${s("Collega l'iPhone a questo Mac. I dati passano cifrati: chi li trasporta non può leggerli.")}</p>
    <div><${Segmenti} voci=${[["mac", "Su questo Mac"], ["altro", "Sul tuo server"]]} scelta=${dove} cambia=${setDove} nome="Sincronizzazione" /></div>
    ${altrove ? html`<input type="text" placeholder=${s("Indirizzo della casella (http://…)")} aria-label=${s("Indirizzo della casella (http://…)")} value=${remoto} onInput=${(e) => setRemoto(e.currentTarget.value)} /><input type="password" autocomplete="off" placeholder=${s("Token del proprietario")} aria-label=${s("Token del proprietario")} value=${token} onInput=${(e) => setToken(e.currentTarget.value)} />
        <${Nota}>Per chi ha un server proprio sempre acceso. Il token è quello che il server mostra creando la casella.<//>`
      : reti.length === 0 ? html`<${Nota}>Non trovo né Tailscale né una rete di casa. Collega il Mac a una rete e riprova.<//>`
      : html`<div class="imp-rete"><${Menu} aria-label=${s("Rete")} valore=${rete} cambia=${setRete} voci=${reti.map((r) => [r.ip, `${r.nome} · ${r.ip}`])} /></div><label class="imp-rete"><span>${s("Porta")}</span><input type="text" inputmode="numeric" placeholder="7077" value=${porta} onInput=${(e) => setPorta(e.currentTarget.value.trim())} /></label>
        <${Nota}>Telefono e Mac si scambiano i dati quando il Mac è acceso con WellCraft aperto. La casella ascolta solo su questa rete, mai su tutte. Nessun accesso da Internet.<//>`}${demo}
    <div><${Tasto} tipo="primario" disabled=${lavora || (altrove ? !token || !remoto.trim() : !rete || !portaOk)} onClick=${crea}>${lavora ? "Preparo…" : adulto ? "Crea il collegamento" : "Ho almeno 18 anni, crea il collegamento"}<//></div>`;

  const collegato = () => html`<div class="imp-stato-sincro"><b>${sincro.titolo}</b><small>${sincro.inPausa ? "" : sincro.ultimo}</small></div>
    ${sincro.compagno && html`<${Nota}>${html`${sincro.compagno}`}<//>`}${sincro.attesa && html`<${Nota}>${html`${sincro.attesa}`}<//>`}<${NotaFermo} />${sincro.inPausa ? html`<${Nota}>${html`${sincro.pausa}`}<//>` : html`<${NotaTrattenuti} />`}
    ${l.last_error && !sincro.inPausa && !sincro.guasto && html`<${Nota} male>${html`${f("Avviso dell'ultimo scambio: %@", nucleo(l.last_error))}`}<//>`}
    ${l.waiting > 0 && !sincro.inPausa && html`<${Nota} male>${html`${l.waiting === 1 ? s("Una voce ricevuta non si può ancora mostrare.") : f("%lld voci ricevute non si possono ancora mostrare.", l.waiting)}`}<//>`}
    ${casella.running && html`<${Nota}>${html`${f("Casella accesa su %@. Altri dispositivi: %lld.", casella.listen ?? "", altri)}`}<//>`}${!sincro.inPausa && demo}
    <div class="fila">${sincro.inPausa ? html`<${Tasto} tipo="primario" disabled=${sincro.inCorso} onClick=${() => scambia("riprendi")}>Ricollega e ricevi i dati<//>`
      : html`<${Tasto} tipo="primario" disabled=${sincro.inCorso} onClick=${() => scambia("ora")}>${sincro.inCorso ? "Sto sincronizzando…" : "Sincronizza"}<//><${Tasto} disabled=${lavora} onClick=${() => nuovo(false)}>Codice per l'iPhone<//><${Tasto} disabled=${lavora} onClick=${() => setChiede("ia")}>Codice per il server<//>`}</div>
    <${Condivisi} /><div><${Tasto} tipo="collega" pericolo onClick=${() => setChiede("scollega")}>Scollega questo Mac<//></div>`;

  const versioni = () => html`<hr /><b>${f("Versioni diverse da rivedere (%lld)", aperte.length)}</b><${Nota}>Quando la stessa voce è cambiata in modo diverso su due dispositivi, vince la modifica più recente. L'altra versione resta qui.<//>
    ${aperte.slice(0, 5).map((v) => html`<div class="imp-versione" key=${v.id}><b>${v.titolo ? `${v.cosa}: ${v.titolo}` : v.cosa}</b><small>${v.perche}</small>${v.versione && html`<small>${v.versione}</small>`}<div><${Tasto} tipo="collega" onClick=${async () => { const r = await fai("ripristina", { id: v.id }); if (!r.ok) setGuasto(errore(r)); }}>Ripristina questa versione<//></div></div>`)}${aperte.length > 5 && html`<${Nota}>${html`${f("E altre %lld.", aperte.length - 5)}`}<//>`}`;

  const legato = sincro.collegata || sincro.inPausa;
  return html`<${Scheda} classe="imp-sincro">${legato ? collegato() : daCollegare()}${codice && html`<${Codice} codice=${codice.testo} server=${codice.server} nascondi=${() => setCodice(null)} />`}${legato && aperte.length > 0 && versioni()}
    ${guasto && html`<small class="imp-male-testo" role="alert">${guasto}</small>`}${sincro.nota && html`<small class=${sincro.fallita ? "imp-male-testo" : ""} role="status">${sincro.nota}</small>`}
    ${chiede === "ia" && html`<${Chiede} titolo="Codice per la tua IA" pericolo=${false} testo="Se una IA è già collegata, il codice nuovo la scollega e cancella la sua copia sul server. Per riaverla bisogna chiedere a chi gestisce il server." fatto="Crea il codice" fai=${() => nuovo(true)} chiudi=${() => setChiede(null)} />`}
    ${chiede === "scollega" && html`<${Chiede} titolo="Scollegare questo Mac?" testo="I dati restano qui. Il Mac smette di scambiare dati e la casella si spegne. Per ricollegare l'iPhone serve un nuovo codice." fatto="Scollega" fai=${async () => { setCodice(null); const r = await fai("scollega"); if (!r.ok) setGuasto(errore(r)); }} chiudi=${() => setChiede(null)} />`}<//>`;
}
