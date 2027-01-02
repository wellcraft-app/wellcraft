// «Importa ed esporta» e «I tuoi dati» (mac/App/MacDataCards.swift, apple/App/MoreDataScreens.swift, FileKeeper.swift). L'archivio intero, le copie e la cancellazione li fa windows/ponte/src/archivio.rs.
import { controllaResti } from "../resti.js";
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { get, calcola, leggi, prova, scrivi, sistema, accesa, imposta, aggiorna, mostraErrore } from "../nucleo.js";
import { s, f, nucleo } from "../lingua.js";
import { oggi, adesso, quanti, dataAnno } from "../formati.js";
import { Tasto, MenuTasto, Apribile, Glifo, Foglio, useChiudi } from "../componenti.js";
import { Presenza } from "../movimento.js";
import { avvisi } from "../avvisi.js";
import { custode } from "../custode.js";
import { megabyte } from "../dettatura.js";
import { NotaDisco } from "../disco.js";
import { sincro, fai as faiSincro, ripulisci } from "../sincro.js";
import { accendiOnline, onlineAcceso } from "./nutrizione-online.js";
import { Chiede, Corpo, Etichetta, Lista, NotaImp, Passo, Pulsante, Riga, RigaLeva, Leva, peso, quando } from "./impostazioni-parti.js";

export const NOMI_AREE = { training: "Allenamento", nutrition: "Nutrizione", health: "Salute", settings: "Impostazioni", today: "Oggi", catalog: "Catalogo alimenti", mind: "Diario", pantry: "Credenza", brain: "Il tuo profilo", context: "Abitudini e note", privacy: "Permessi e informativa", pro: "Professionisti", trash: "Eliminato dalla tua IA", docs: "Documenti di Allenamento e Nutrizione", labs: "Esami del sangue", notes: "Note veloci", sleep: "Sonno", reflections: "Riflessioni", cardio: "Cardio", plans: "I programmi", sync: "Sincronizzazione", other: "Altri dati" };
const nomeFile = (p) => String(p).split(/[\\/]/).pop();
const marca = () => `${oggi()}-${adesso().replace(":", "")}`;
/** L'uscita di un file resta nel registro: la vede chi apre «Registro delle uscite». */
const uscita = async (summary) => { const r = await calcola("settings.mcp_log.add", { client: "Tu", command: "file.export", summary, at: `${oggi()}T${adesso()}:00` }); if (r.ok) aggiorna(); return r.ok ? null : s("Il file è salvato, ma non è stato scritto nel Registro delle uscite."); };
/** Per chi non ha altro da dire. */
const segnaUscita = async (summary) => { const m = await uscita(summary); if (m) mostraErrore({ code: "log", message: m }); };

/** Il modello della dettatura pesa: chi non la usa più lo toglie da qui. */
function TogliVoce() {
  const [v, setV] = useState(null), leggiV = (cmd) => calcola(cmd).then((r) => (r.ok ? setV(r.data) : mostraErrore(r.error))); useEffect(() => { leggiV("voce.stato"); }, []);
  return v?.pronto && html`<${Lista}><${Riga} densa icona="mic" titolo="Dettatura" dettaglio=${f("%lld MB su questo PC. La voce non esce mai da qui.", megabyte(v.peso))} valore="Togli" freccia=${false} fai=${() => leggiV("voce.togli")} /><//>`;
}
const elencati = (l) => l.slice(0, 8).join(" · ") + (l.length > 8 ? " · …" : "");
/** Un file .json, o una cartella se ci sono foto e documenti. Torna { nome, file } se è stato salvato. */
export async function esportaTutto() {
  const st = await calcola("archivio.stato"); if (!st.ok) { mostraErrore(st.error); return null; }
  const file = st.data.file ?? 0, nome = "wellcraft-" + marca(), d = await sistema(file ? "scegli_cartella" : "scegli_destinazione", { nome: file ? nome : nome + ".json" });
  if (!d.ok) { mostraErrore(d.error); return null; } if (!d.data) return null;
  const r = await calcola("archivio.esporta", { percorso: d.data }); if (!r.ok) { mostraErrore(r.error); return null; }
  const usciti = r.data.file ?? 0;   // quelli scritti davvero: uno che non si legge non è uscito
  const avvisi = [await uscita(file ? f("Esportati tutti i dati, con %lld %@", usciti, usciti === 1 ? "file" : s("file tra foto e documenti")) : "Esportati tutti i dati in un file")];
  if (r.data.mancano?.length) avvisi.unshift(f("Esportato, ma senza %lld tra foto e documenti: su questo PC il file manca o non si legge. %@", r.data.mancano.length, elencati(r.data.mancano)));
  if (avvisi.some(Boolean)) mostraErrore({ code: "files", message: avvisi.filter(Boolean).join(" ") });
  return { nome: nomeFile(d.data), file: usciti };
}
/** Dopo aver sostituito o cancellato l'archivio: avvisi, disposizioni e letture ripartono. */
async function rinato(cancellato) { if (cancellato) ripulisci(); else avvisi.dimentica(); aggiorna(); custode.controlla(); }
export const caricaProva = async () => { const r = await prova("archivio.prova"); if (!r.ok) mostraErrore(r.error); else rinato(false); };
/** Come `resetAll` sul Mac: via i dati, restano le copie e i file, che servono per tornare indietro. */
const togliProva = async () => { const r = await prova("archivio.togli_prova"); if (!r.ok) { mostraErrore(r.error); aggiorna(); } else rinato(false); };
const cancella = async (ovunque) => { const r = await prova("archivio.cancella", { ovunque }); if (!r.ok) { mostraErrore(r.error); return false; } await rinato(true); if (r.data?.scollegato === false) daScollegare(); else controllaResti(); return true; };
/** Cancellato qui, ma il collegamento è rimasto: gli scambi sono fermi (windows/ponte/src/sync.rs) e si può riprovare. */
function daScollegare() { mostraErrore({ code: "sync", message: "I dati su questo PC sono cancellati, ma non è riuscito a scollegarsi dagli altri dispositivi. La sincronizzazione resta ferma, così i dati non tornano. Tocca «Riprova» per scollegarlo.", riprova: async () => { const r = await prova("sincro.scollega"); if (!r.ok) daScollegare(); else controllaResti(); } }); }

// ── Importa ed esporta
function ImportaSedute({ dati, detto }) {
  const chiudi = useChiudi(), p = dati.r, male = p.bad ?? [], [lavora, setLavora] = useState(false);
  const vai = async () => {
    setLavora(true);
    const c = await calcola("archivio.copia"); if (!c.ok) { detto(s("La copia dei dati attuali non è riuscita: non è stato importato nulla.")); return chiudi(); }
    const r = await scrivi("settings.import.csv_apply", { csv: dati.testo }); if (r) detto(f("Importate %lld serie in %lld sedute.", r.sets ?? 0, r.sessions ?? 0)); chiudi();
  };
  return html`<div class="imp-sedute"><h2>${f("Importa sedute da %@", dati.nome)}</h2><small>${f("%lld serie valide in %lld sedute (%lld righe).", p.sets ?? 0, p.sessions ?? 0, p.rows ?? 0)}</small>
    ${male.length > 0 && html`<b>${f("%lld righe non valide, saltate:", male.length)}</b><div class="imp-male" tabindex="0">${male.slice(0, 30).map((b) => html`<small>${f("Riga %lld · %@: %@", b.line ?? 0, s(b.exercise ?? ""), nucleo(b.reason ?? ""))}</small>`)}</div>`}
    <footer class="comandi"><span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${lavora || !(p.sets > 0)} onClick=${vai}>Importa<//></footer></div>`;
}
/** Foto e documenti senza una voce: si aprono, si esportano, e si tolgono solo con una conferma. Non si vede se non ce ne sono. */
function FileSciolti() {
  const h = custode.trattenuti, [tutti, setTutti] = useState(false), [chiede, setChiede] = useState(null); if (!h?.count) return null;
  const file = h.files ?? [], visti = tutti ? file : file.slice(0, 5), dove = (p) => ({ cartella: p.startsWith("Foto/") ? "Foto" : p.slice(0, p.lastIndexOf("/")), file: p.slice(p.lastIndexOf("/") + 1) });
  const nome = (x) => s(x.path.startsWith("Foto/") ? "Una foto" : x.path.startsWith("Salute/") ? "Documento di Salute" : "Documento"), dett = (x) => [x.created && dataAnno(new Date(x.created)), x.size != null && peso(x.size)].filter(Boolean).join(" · ");
  const esporta = async (x) => { const r = await sistema("leggi_documento", dove(x.path)); if (!r.ok) return mostraErrore(r.error); const q = await sistema("salva_file", { nome: nomeFile(x.path), base64: r.data }); if (!q.ok) return mostraErrore(q.error); if (q.data) segnaUscita(f("Esportato un file: %@", nome(x))); };
  const apri = async (x) => { const r = await sistema("apri_documento", dove(x.path)); if (!r.ok) mostraErrore(r.error); };
  return html`<div class="imp-sciolti"><small>${h.why === "damaged" ? s("L'archivio non supera il controllo: finché è così WellCraft non toglie nessun file dal disco.") : f("Accanto all'archivio ci sono file che nessuna voce usa: %lld. WellCraft non li toglie da solo, perché potrebbero servirti.", h.count)}</small>
    ${visti.map((x) => html`<div key=${x.path}><span><b>${nome(x)}</b><small>${dett(x)}</small></span>${[["Apri", apri], ["Esporta…", esporta], ["Elimina…", (y) => setChiede([y])]].map(([t, fa]) => html`<${Tasto} pericolo=${t === "Elimina…"} aria-label=${`${s(t)}, ${nome(x)}, ${dett(x)}`} onClick=${() => fa(x)}>${t}<//>`)}</div>`)}
    ${visti.length < file.length && html`<${Tasto} tipo="collega" onClick=${() => setTutti(true)}>${f("Mostra tutti: %lld", file.length)}<//>`}
    ${file.length > 1 && visti.length === file.length && html`<div><${Tasto} pericolo onClick=${() => setChiede(file)}>${f("Elimina tutti e %lld i file", file.length)}<//></div>`}
    ${chiede && html`<${Chiede} titolo=${chiede.length === 1 ? "Eliminare questo file?" : f("Eliminare tutti e %lld i file?", chiede.length)} testo="Si toglie da questo dispositivo e non si può annullare. Ciò che serve a una copia dei dati resta finché c'è la copia." fatto=${chiede.length === 1 ? "Elimina" : f("Elimina tutti e %lld i file", chiede.length)} fai=${() => custode.controlla(chiede.map((x) => x.path))} chiudi=${() => setChiede(null)} />`}</div>`;
}
export function Trasferimento() {
  const [detto, setDetto] = useState(null), [sedute, setSedute] = useState(null), [archivio, setArchivio] = useState(null), [annulla, setAnnulla] = useState(null), [lavora, setLavora] = useState(false);
  const st = get("settings.storage"), ultima = get("settings.import.last"), aree = (st?.areas ?? []).filter((a) => a.rows > 0), nome = (a) => NOMI_AREE[a.area] ?? a.area;
  useEffect(() => { custode.controlla(); }, []);
  const tutto = async () => { const r = await esportaTutto(); if (r) setDetto(f(r.file ? "Dati, foto e documenti esportati in %@." : "Esportato in %@.", r.nome)); };
  const tabella = async (t) => { const r = await leggi("settings.export.csv", { table: t }); if (!r) return; const q = await sistema("salva_file", { nome: `wellcraft-${t}-${marca()}.csv`, testo: r.csv }); if (!q.ok) return mostraErrore(q.error); if (q.data) { setDetto(f("Tabella %@ esportata in %@.", t, nomeFile(q.data.percorso))); segnaUscita(f("Esportata la tabella %@", t)); } };
  const importa = async () => {
    const c = await sistema("scegli_file", { titolo: s("Importa da un file…"), estensioni: ["json", "csv", "txt"], multiplo: false }); if (!c.ok) return mostraErrore(c.error); const x = c.data?.[0]; if (!x) return;
    const r = await calcola("archivio.leggi", { percorso: x.percorso }); if (!r.ok) return setDetto(nucleo(r.error.message));
    if (r.data.tipo === "archivio") return setArchivio({ ...r.data, percorso: x.percorso });
    const p = await calcola("settings.import.csv_preview", { csv: r.data.testo }); if (!p.ok) return mostraErrore(p.error);
    setSedute({ id: x.percorso, nome: r.data.nome, testo: r.data.testo, r: p.data });
  };
  const sostituisci = async () => { setLavora(true); const r = await prova("archivio.importa", { percorso: archivio.percorso, impronta: archivio.impronta }); setLavora(false); setArchivio(null); if (!r.ok) return setDetto(nucleo(r.error.message)); await rinato(false); setDetto(r.data?.mancano?.length ? f("Dati importati. Non ho trovato %lld tra foto e documenti: %@", r.data.mancano.length, elencati(r.data.mancano)) : "Importazione completata."); };
  // Vale per l'importazione che si vedeva aprendo la conferma: se intanto ne arriva un'altra, il nucleo si ferma. Una fatta con la 1.0.0 non ha `id`.
  const disfa = async () => { const r = await scrivi("settings.import.undo", annulla.id ? { id: annulla.id } : {}); if (r) setDetto(s("Importazione annullata.") + (r.kept_sets ? f(" Serie tolte: %lld. Serie tue rimaste: %lld.", r.removed_sets ?? 0, r.kept_sets) : "")); };
  return html`<div class="imp-dati"><p class="medio">${f("%@ di dati sul Mac", peso(st?.total_bytes ?? 0, "0 KB"))}</p>
    ${aree.map((a) => html`<p class="imp-area" key=${a.area}><span>${s(nome(a))}</span><span>${peso(a.bytes ?? 0, "0 KB")}</span></p>`)}<hr />
    <div class="fila"><${Tasto} title=${s("Tutti i dati; con foto o documenti, una cartella")} onClick=${tutto}>Esporta tutto…<//>
      <${MenuTasto} classe="tasto normale imp-menu" testo="Esporta un'area (.csv)" voci=${aree.flatMap((a) => [{ titolo: nome(a) }, ...(a.tables ?? []).filter((t) => t.rows > 0).map((t) => ({ testo: `${t.name} · ${f("%lld righe", t.rows)}`, fai: () => tabella(t.name) }))])} /></div>
    <${Apribile} sotto aperto=${sedute} titolo="Importa" chiudi=${() => setSedute(null)} pannello=${(x) => html`<${ImportaSedute} dati=${x} detto=${setDetto} />`}>
      <div class="fila"><${Tasto} title=${s("File .json esportato da WellCraft, oppure .csv di sedute")} onClick=${importa}>Importa da un file…<//>${ultima && html`<${Tasto} onClick=${() => setAnnulla({ id: ultima.id })}>Annulla l'ultima importazione<//>`}</div><//>
    ${detto && html`<small role="status">${s(detto)}</small>`}<${FileSciolti} />
    <small>${s("Prima di ogni importazione si salva una copia dei dati attuali accanto all'archivio.")}</small>
    ${annulla && html`<${Chiede} titolo="Annullare l'ultima importazione?" testo="Le serie importate dal file vengono tolte. Quelle che hai aggiunto o cambiato tu restano." fatto="Annulla l'importazione" fai=${disfa} chiudi=${() => setAnnulla(null)} />`}
    ${archivio && html`<${Foglio} titolo=${f("Importare %@?", archivio.nome)} nuda classe="imp-domanda" chiudi=${() => !lavora && setArchivio(null)}><p>${f("%lld righe. I dati attuali vengono sostituiti da quelli del file. Una copia dei dati attuali resta accanto all'archivio. Se questo Mac è collegato ad altri dispositivi, la sostituzione arriva anche lì.", archivio.righe)}</p>
      <footer class="comandi"><${Tasto} autofocus disabled=${lavora} onClick=${() => setArchivio(null)}>Annulla<//><${Tasto} pericolo disabled=${lavora} onClick=${sostituisci}>Sostituisci i miei dati<//></footer><//>`}</div>`;
}
export function DatiDiProva() {
  const [chiede, setChiede] = useState(null), caricati = accesa("demo.loaded", false);
  // Tolti o sostituiti da un'altra finestra: la conferma parlerebbe di dati che non ci sono più.
  useEffect(() => { if (!caricati) setChiede((c) => (c === "togli" ? null : c)); }, [caricati]);
  return html`<div><${Etichetta}>Per provare l’app<//><${Lista}><${Riga} icona="flask" titolo="Carica i dati di prova" dettaglio="Sostituisce i tuoi dati con dati inventati" freccia=${false} fai=${() => setChiede("carica")} />
      ${caricati && html`<${Riga} icona="trash" titolo="Togli i dati di prova" dettaglio="Cancella tutto e riparte da vuoto" pericolo freccia=${false} fai=${() => setChiede("togli")} />`}<//>
    ${chiede === "carica" && html`<${Chiede} titolo="Caricare i dati di prova?" testo="I dati attuali vengono sostituiti da dati inventati. Una copia dei tuoi dati resta accanto all’archivio." fatto="Sostituisci i miei dati" fai=${caricaProva} chiudi=${() => setChiede(null)} />`}
    ${chiede === "togli" && caricati && html`<${Chiede} titolo="Togliere i dati di prova?" testo="Vengono cancellati tutti i dati, anche quelli che hai aggiunto tu. Non si può annullare." fatto="Cancella tutto" fai=${togliProva} chiudi=${() => setChiede(null)} />`}</div>`;
}

// ── I tuoi dati
const uscite = () => (get("settings.mcp_log.list")?.length ?? 0) + (get("health.access_log.list")?.length ?? 0);
export const fraseUscite = () => { const q = uscite(); return q === 0 ? s("Nessun dato uscito") : quanti(q, "1 uscita registrata", "%lld uscite registrate"); };
const USI = [["train", "training", "Allenamento", ["training", "cardio"]], ["food", "nutrition", "Nutrizione", ["nutrition", "pantry"]], ["health", "health", "Salute", ["health", "labs"]], ["mind", "mind", "Diario", ["mind", "reflections", "sleep"]]];

export function TuoiDati({ vai }) {
  const st = get("settings.storage"), per = Object.fromEntries((st?.areas ?? []).map((a) => [a.area, a.bytes ?? 0])), totale = st?.total_bytes ?? 0, legato = sincro.collegata || sincro.inPausa;
  const usi = USI.map(([icona, area, t, parti]) => ({ icona, area, t, b: parti.reduce((x, k) => x + (per[k] ?? 0), 0) })), resto = Math.max(0, totale - usi.reduce((x, u) => x + u.b, 0)); if (resto > 0) usi.push({ icona: "doc", area: "more", t: "Altri dati", b: resto });
  const [conferma, setConferma] = useState(false), [capito, setCapito] = useState(false), [ultima, setUltima] = useState(null), [parola, setParola] = useState(""), [dopo, setDopo] = useState(null), [rimesse, setRimesse] = useState(null);
  const tolte = get("sync.removed.get")?.count ?? 0;
  const rimetti = async () => { const r = await scrivi("sync.removed.restore"); if (r) setRimesse(f("Voci ripristinate: %lld. Tornano anche sugli altri dispositivi collegati.", r.restored ?? 0) + (r.left ? f(" Non ripristinate: %lld, perché ce n’è già una uguale o manca ciò a cui erano collegate.", r.left) : "")); };
  const via = async (ovunque) => {
    setDopo(null); if (!(await cancella(ovunque))) return; setConferma(false); if (!ovunque) return;
    const r = await faiSincro("ora", { dopo: true });   // si dice «partita» solo se uno scambio cominciato dopo la cancellazione è riuscito davvero
    setDopo(!r.ok || sincro.fallita ? "Cancellato qui. La richiesta parte appena c’è rete: il server cancella quando la riceve, gli altri dispositivi ti chiedono conferma." : "Cancellato qui. La richiesta è partita: il server cancella appena la riceve, gli altri dispositivi ti chiedono conferma.");
  };
  const qui = s("questo Mac"), resta = (legato ? f("«Solo su %@» lo scollega: i dati restano sugli altri dispositivi collegati e sul server. «Su tutti i dispositivi e sul server» li cancella anche dal server; ogni altro dispositivo ti chiede conferma quando riceve la richiesta, uno spento quando si riaccende. ", qui) : "") + s("Restano i file che hai esportato o condiviso, ") + s("i backup del dispositivo e ciò che la tua IA ha già letto.");
  return html`<div class="imp-tuoi"><${NotaDisco} sempre /><${Lista} piena><p class="imp-totale">${totale ? peso(totale) : s("Nessun dato")}</p><p class="imp-sotto">${f("su %@", qui)}</p>
      <div class="imp-misura" aria-hidden="true">${usi.filter((u) => u.b > 0).map((u) => html`<i class=${"area-" + u.area} style=${{ flexGrow: u.b }} />`)}</div>
      <div class="imp-righe">${usi.map((u) => html`<div class="imp-riga" key=${u.t}><${Glifo} nome=${u.icona} area=${u.area} /><span class="nome"><b>${s(u.t)}</b></span><small class="valore">${peso(u.b)}</small></div>`)}</div><//>
    <${Lista}><${Riga} densa icona="doc" titolo="Registro delle uscite" dettaglio=${fraseUscite()} fai=${() => vai("s3c")} /><${RigaLeva} densa icona="barcode" titolo="Cerca alimenti online" acceso=${onlineAcceso()} cambia=${accendiOnline} /><//>
    <${NotaImp}>Cerca alimenti online: i prodotti dei codici a barre e le ricerche «Cerca online» chiedono a Open Food Facts solo il codice o il testo cercato; il servizio vede l’indirizzo di rete. Spento, non parte nulla.<//>
    <${TogliVoce} />
    <${NotaImp}>WellCraft non raccoglie statistiche d’uso e non riceve i tuoi dati.<//>
    <${NotaImp}>Le pagine dell’app sono mostrate da WebView2, un componente di Microsoft. Windows può inviare a Microsoft dati di diagnosi su questo componente, secondo le tue impostazioni in Privacy e sicurezza › Diagnostica e feedback.<//>
    ${tolte > 0 && html`<${Lista}><${Riga} icona="trash" titolo=${f("%lld voci eliminate da un altro dispositivo", tolte)} dettaglio="La copia resta solo qui, per 30 giorni." valore="Ripristina" freccia=${false} fai=${rimetti} /><//>`}
    ${rimesse && html`<${NotaImp}>${rimesse}<//>`}${dopo && html`<${NotaImp}>${dopo}<//>`}
    <div class="imp-piede"><${Pulsante} stile="primario" onClick=${esportaTutto}>Esporta tutto<//><hr />
      ${!conferma && html`<${Pulsante} stile="testo" pericolo onClick=${() => { setCapito(false); setConferma(true); }}>Cancella tutto<//>`}</div>
    <${Presenza} su=${conferma}>${conferma && html`<section class="imp-conferma" role="group" aria-label=${s("Cancellare tutto?")} onKeyDown=${(e) => { if (e.key === "Escape" && !e.defaultPrevented) { e.preventDefault(); e.stopPropagation(); setConferma(false); } }}><h3>${s("Cancellare tutto?")}</h3>
      <${Corpo}>${f("Spariscono da %@ %@: allenamenti, diario, documenti, foto, impostazioni e le copie salvate dall’app. Non si può annullare.", qui, peso(totale))}<//><${Corpo}>${resta}<//>
      <label class="imp-capito"><b>${s("Ho capito che non si recupera")}</b><${Leva} acceso=${capito} cambia=${setCapito} /></label>
      <${Pulsante} stile="primario" onClick=${esportaTutto}>Esporta prima una copia<//>
      ${legato ? html`<${Pulsante} pericolo disabled=${!capito} onClick=${() => setUltima("qui")}>${f("Solo su %@", qui)}<//><${Pulsante} pericolo disabled=${!capito} onClick=${() => { setParola(""); setUltima("ovunque"); }}>Su tutti i dispositivi e sul server<//>` : html`<${Pulsante} pericolo disabled=${!capito} onClick=${() => setUltima("qui")}>Cancella tutto<//>`}
      <${Pulsante} stile="testo" onClick=${() => setConferma(false)}>Annulla<//></section>`}<//>
    ${ultima === "qui" && html`<${Chiede} titolo="Ultima conferma" testo=${f("Tutti i dati di WellCraft su %@ verranno cancellati subito.", qui) + (legato ? s(" Si scollega dalla sincronizzazione: gli altri dispositivi e il server tengono i loro dati.") : "") + s(" Non si può annullare.")} fatto="Cancella tutto" fai=${() => via(false)} chiudi=${() => setUltima(null)} />`}
    ${ultima === "ovunque" && html`<${Chiede} titolo="Cancellare ovunque?" testo=${f("Tutti i dati di WellCraft spariscono da %@ e dal server; gli altri dispositivi collegati ti chiedono conferma. La copia per il recupero, se c’è, va via dal server quando confermi sul telefono. Non si può annullare. Per confermare scrivi CANCELLA.", qui)} fatto="Cancella ovunque" spento=${parola.trim().toUpperCase() !== s("CANCELLA")} fai=${() => via(true)} chiudi=${() => setUltima(null)}><input type="text" placeholder=${s("CANCELLA")} aria-label=${s("CANCELLA")} value=${parola} onInput=${(e) => setParola(e.currentTarget.value)} /><//>`}</div>`;
}

// ── Registro delle uscite
function uscitaSalute(e) {
  const unisci = (...x) => x.filter(Boolean).join(" · "), t = quando(e.at), nessuno = ["", "Copia inviata", "Copy sent"].includes(e.who ?? "");   // senza destinatario il nucleo salva la parola nella lingua di allora
  switch (e.event) {
    case "consent_signed": return [f("Hai dato accesso a %@", e.who), unisci(t, e.what, e.detail)];
    case "consent_changed": return [f("Hai cambiato ciò che vede %@", e.who), unisci(t, e.what)];
    case "consent_revoked": return [f("Hai revocato l’accesso a %@", e.who), unisci(t, e.what)];
    case "document_shared": return [nessuno ? f("Hai inviato «%@»", e.what) : f("Hai inviato «%@» a %@", e.what, e.who), unisci(t, e.detail)];
    case "share_revoked": return [nessuno ? f("Hai revocato «%@»", e.what) : f("Hai revocato «%@» a %@", e.what, e.who), t];
    case "pdf_exported": return [f("Hai esportato «%@»", e.what), unisci(t, e.detail)];
    default: return [e.what || e.event, t];
  }
}
export function Uscite({ indietro }) {
  const [svuota, setSvuota] = useState(false), log = get("settings.mcp_log.list") ?? [], salute = get("health.access_log.list") ?? [];
  const righe = [...log.map((e) => ({ k: "l" + e.id, at: e.at, t: nucleo(e.summary ?? ""), d: `${s(e.client ?? "")} · ${quando(e.at)}` })), ...salute.map((e) => { const [t, d] = uscitaSalute(e); return { k: "s" + e.id, at: e.at, t, d }; })].sort((a, b) => (a.at < b.at ? 1 : -1));
  return html`<${Passo} titolo="Registro delle uscite" indietro=${indietro} piede=${log.length > 0 && html`<${Pulsante} stile="testo" pericolo onClick=${() => setSvuota(true)}>Svuota il registro<//>`}>
    ${righe.length ? html`<${Lista}>${righe.map((r) => html`<${Riga} key=${r.k} titolo=${r.t} dettaglio=${r.d} />`)}<//>` : html`<${Lista} piena><b class="imp-capo">${s("Nessun dato uscito")}</b><${Corpo}>Qui compare ogni volta che dei dati lasciano l’app: un file esportato, una lettura della tua IA. Finora niente.<//><//>`}
    <${NotaImp}>Il registro resta su questo dispositivo.<//>
    ${svuota && html`<${Chiede} titolo="Svuotare il registro?" testo=${salute.length ? "Restano solo i documenti e i PDF di Salute che hai condiviso." : "Le uscite registrate fin qui non si potranno più rileggere."} fatto="Svuota" fai=${() => scrivi("settings.mcp_log.clear")} chiudi=${() => setSvuota(false)} />`}<//>`;
}
