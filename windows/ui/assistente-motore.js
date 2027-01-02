// Le conversazioni con la propria IA (mac/App/AssistantTalk.swift e AITurn.swift): una conversazione viva tiene da sé tutto ciò che serve a un turno,
// così una risposta continua mentre la persona è in un'altra sezione. I programmi, il cancello delle scritture e i file stanno nel nucleo di Windows
// (windows/ponte/src/assistente.rs): qui arrivano le novità e partono le decisioni. Le conversazioni restano in file accanto all'archivio di questo
// computer: non si sincronizzano e si possono eliminare.
import { aggiorna, calcola, leggi, controllaCambi, notifica, ricordo, nellApp } from "./nucleo.js";
import { s, f, nucleo } from "./lingua.js";
import { oggi, adesso } from "./formati.js";
import { annuncia } from "./annuncio.js";
import { primaDiChiudere, chiediPrimaDiChiudere } from "./chiusura.js";
import { ia, PROGRAMMI, alCambioIA, programma, modelli, etichetta, uguale, impara } from "./viste/impostazioni-ia-modelli.js";
import { AREE, NOMI, PAGINE, PROPONI, confronta, consentita, impronta, istruzioni, letture, permessi, permessiAdesso, strumenti } from "./assistente-pagine.js";
import { CONFRONTO, PARERI, areeDi, areeToccate, bastano, buona, cerca, chiusa, inCorso, limiti, perIlConfronto, perLaFinale, racconto } from "./assistente-ricerca.js";
import { elimina as eliminaDavvero, righe as righeDi, scheda as schedaDi } from "./assistente-modifiche.js";
import { Flusso, senzaSegni } from "./assistente-testo.js";
import { parole as paroleGuasto } from "./assistente-guasti.js";

const uuid = () => crypto.randomUUID(), J = (x) => JSON.parse(JSON.stringify(x)), sorella = (l, k) => l.find((x) => x.id === k);
/** Adesso, in millisecondi. Nel banco segue il giorno fermo dei dati inventati. */
const ora = () => { const d = new Date(); if (!nellApp) { const [a, m, g] = oggi().split("-").map(Number), [h, k] = adesso().split(":").map(Number); d.setFullYear(a, m - 1, g); d.setHours(h, k); } return +d; };
const intoppo = (tipo, testo = "") => ({ tipo, testo });
export const PER_VOLTA = 3, ALLEGATI = 5;   // quante sezioni rispondono insieme: ognuna è un programma in funzione
const LIMITE = 20_000_000, INCERTA = "Il collegamento si è chiuso mentre scrivevo. Controlla la pagina prima di riprovare.", ANNULLATE = "La persona ha annullato le modifiche confermate poco fa: non ci sono più.";
/** Ciò che può contenere Salute o il Diario: da lì in poi il ragionamento non si mostra. */
const delicato = (t, p) => /^(health_|mind_|sleep_)/.test(t) || (["today_day", "notes_list", "context_list", "context_resolve", "chats_search", "chats_read"].includes(t) && (p.ha("health", "read") || p.ha("mind", "read")));

// ── Le novità dei turni. Nell'app un avviso dice quando leggerle; nel banco si chiede e si aspetta, solo finché c'è qualcosa in corso.
const PAGINA = window.__TAURI__?.window?.getCurrentWindow?.().label ?? "banco";
const ascolta = new Map(), richieste = new Map();   // turno → chi lo segue; richiesta → la scheda che ne aspetta l'esito
let ultimo = 0, leggendo = false, ancora = false;
// Una pagina riaperta non segue più i turni di prima: si fermano, e si riparte dalla prossima novità.
const pronta = calcola("assistente.riparti", { pagina: PAGINA }).then((r) => { ultimo = r.data?.ultimo ?? 0; });
if (nellApp) window.__TAURI__.event?.listen("assistente", () => preleva());
async function preleva() {
  if (leggendo) { ancora = true; return; }
  leggendo = true;
  do {
    ancora = false;
    const r = await calcola("assistente.novita", { pagina: PAGINA, da: ultimo, ...(nellApp ? {} : { attesa: 5000 }) });
    if (!r.ok) { if (!nellApp) await new Promise((x) => setTimeout(x, 1000)); }
    else { ultimo = r.data.ultimo; for (const v of r.data.novita) try { if (v.tipo === "esito") { const x = richieste.get(v.id); richieste.delete(v.id); x?.(v); } else ascolta.get(v.turno)?.(v); } catch (e) { console.error(e); } }
  } while (ancora || (!nellApp && (ascolta.size || richieste.size)));
  leggendo = false;
}
async function avvia(turno, segue, dati) {
  await pronta; ascolta.set(turno, segue);
  const r = await calcola("assistente.avvia", { turno, pagina: PAGINA, ...dati });
  if (!r.ok) { ascolta.delete(turno); return segue({ tipo: "fine", guasto: r.error.code === "core" ? intoppo("server") : intoppo("other", r.error.message) }); }
  preleva();
}
const ferma = (turno) => calcola("assistente.ferma", { turno });

/** Una domanda sola a uno dei programmi, senza conversazione: per i pareri e per «Riordina». Il programma vede solo ciò che riceve, legge e basta,
 *  e alla fine la sua copia si toglie. `dati`: {testo, sistema, strumenti, file, conversazione}. `finita(guasto|null)`. */
export class Domanda {
  constructor(chi, { cresce = () => {}, finita = () => {} } = {}) { this.chi = chi; this.testo = ""; this.letti = []; this.aperta = false; this.cresce = cresce; this.finita = finita; this.turno = uuid(); }
  chiedi(dati) { return avvia(this.turno, (v) => this.novita(v), { sola: true, programma: this.chi.kind, modello: this.chi.model, impegno: this.chi.effort ?? null, sessione: null, ...dati }); }
  ferma() { ferma(this.turno); }
  novita(v) {
    if (v.tipo === "pezzo") { if (!this.aperta) { this.aperta = true; if (this.testo) this.testo += "\n\n"; } this.testo += v.testo; this.cresce(this.testo); }
    else if (v.tipo === "testo") { if (!this.aperta && v.testo) { this.testo += (this.testo ? "\n\n" : "") + v.testo; this.cresce(this.testo); } this.aperta = false; }
    // Ciò che ha detto prima di guardare non fa parte del risultato.
    else if (v.tipo === "strumento") { if (!this.letti.includes(v.nome)) this.letti.push(v.nome); this.testo = ""; this.aperta = false; }
    else if (v.tipo === "fine") { ascolta.delete(this.turno); this.testo = this.testo.trim(); this.finita(v.guasto ?? (this.testo ? null : intoppo("server"))); }
  }
}

// ── Una conversazione viva.
class Chat {
  constructor(chat) {
    Object.assign(this, { chat, id: chat.id, bozza: "", correzione: null, file: [], prepara: 0, rifiuto: null, fila: [], corre: false, strumento: null, riprova: false, guasto: null, leggeva: null, inFondo: true, domande: [], poi: [], fermata: false, intera: false,
      turno: null, richiesta: null, viva: null, lavoro: null, da: 0, chi: null, ritentato: false, rifiuta: false, fatti: [], regole: null, via: false, scelta: false, invece: null, aperte: new Set() });
    this.flusso = new Flusso();
    // L'ultimo messaggio senza risposta: WellCraft si è chiusa a metà.
    if (chat.messages.at(-1)?.author === "person") this.guasto = intoppo("interrupted");
  }
  get vuota() { return !this.chat.messages.length; }
  /** C'è un testo, una correzione o un allegato non inviato, anche ancora in preparazione: sta solo in memoria. */
  get aMeta() { return !!this.bozza.trim() || this.file.length > 0 || this.prepara > 0 || !!this.corretto; }
  /** La correzione aperta, se dice qualcosa di diverso dal messaggio. */
  get corretto() { const t = this.corregge; return t?.trim() && t !== this.chat.messages[this.ultimaDomanda].text ? t : ""; }
  /** Il testo con cui si sta correggendo l'ultimo messaggio, o null. Resta qui cambiando sezione; se l'ultimo messaggio è un altro non vale più. */
  get corregge() { const x = this.correzione; return x && this.chat.messages[this.ultimaDomanda]?.id === x.id ? x.testo : null; }
  correggi(testo) { this.correzione = testo === null ? null : { id: this.chat.messages[this.ultimaDomanda]?.id, testo }; notifica(); }
  /** Niente da perdere chiudendola: non risponde e non ha messaggi in fila, una bozza o allegati. */
  get quieta() { return !this.corre && !this.fila.length && !this.aMeta; }
  /** La scheda che aspetta la persona. */
  get aspetta() { return this.chat.messages.findLast((m) => m.card?.state === "waiting")?.id ?? null; }
  /** Sta scrivendo la risposta, o un pezzo di risposta: il blocco del lavoro si ripiega. */
  get scrive() { return this.viva !== null; }

  scegli(p) {
    if (JSON.stringify(p) === JSON.stringify(this.chat.pick)) return;
    this.chat.pick = p; if (["model", "limit", "missing", "loggedOut"].includes(this.guasto?.tipo)) this.guasto = null;
    if (!this.vuota) this.salva(); notifica();
  }
  rinomina(x) { x = x.trim(); this.chat.name = x ? x.slice(0, 120) : null; this.salva(false); }

  // Allegati. `x`: {nome, byte, dati() → Blob}.
  async allega(l) {
    this.rifiuto = null; this.prepara++;
    try {
      for (const x of l) {
        if (this.file.length >= ALLEGATI) { this.troppi(); break; }
        const r = await prendi(this.id, x); if (this.via) return;
        if (r.ok) this.file.push(r.data); else this.rifiuto = r.perche;
        notifica();
      }
    } finally { this.prepara--; notifica(); }
  }
  troppi() { this.rifiuto = f("Puoi allegare fino a %lld file per messaggio.", ALLEGATI); }
  stacca(x) { this.file = this.file.filter((y) => y.id !== x.id); calcola("assistente.togli_allegato", { id: this.id, stored: x.stored }); notifica(); }

  // Un turno. Mentre risponde, il messaggio si mette in fila e si può togliere.
  manda(testo) {
    testo = testo.trim(); if ((!testo && !this.file.length) || this.via) return;
    if (this.prepara > 0) return;   // un allegato non è ancora pronto: partendo adesso finirebbe nel messaggio dopo
    // Togliendo messaggi dalla fila gli allegati si sommano: oltre il limite sceglie la persona quali tenere, o i primi non partirebbero senza dirlo.
    if (this.file.length > ALLEGATI) { this.troppi(); return notifica(); }
    // Chi dà un parere si fissa adesso: quando tocca a questo messaggio può essere aperta un'altra chat, con altri modelli.
    this.fila.push({ id: uuid(), testo, file: this.file, punto: motore.punto, pareri: motore.chiedePareri ? motore.coppia.map((x) => ({ ...x })) : null, intera: this.intera });
    Object.assign(this, { bozza: "", file: [], rifiuto: null, intera: false }); notifica(); this.pompa();
  }
  togli(q) { if (!this.fila.includes(q)) return; this.fila = this.fila.filter((x) => x !== q); this.bozza = [q.testo, this.bozza].filter(Boolean).join("\n"); this.file = [...this.file, ...q.file]; notifica(); }
  /** Fa partire il primo in fila, se tocca a lui: una risposta per conversazione, e poche in tutto. */
  pompa() {
    if (this.corre || !this.fila.length || !motore.posto) return;
    // Mentre aspettava la persona può aver spento la sua IA, o quel programma: il messaggio torna nel campo, non parte.
    const no = (this.fila[0].pareri ?? [this.chat.pick]).find((x) => !ia.ammesso(x.kind)); if (no) return this.trattieni(no);
    this.vai(this.fila.shift());
  }
  trattieni(chi) { this.tieni(); if (ia.scelta) this.rifiuto = f("Il messaggio non è partito: %@ non è attivo in WellCraft. Scegli un altro modello qui sotto.", programma(chi.kind).nome); notifica(); }
  /** L'ultimo messaggio, messo nella conversazione e non partito, torna nel campo con i suoi allegati. */
  ritira() {
    const m = this.chat.messages, i = this.ultimaDomanda;
    if (i >= 0 && i === m.length - 1) { const [q] = m.splice(i, 1); this.bozza = [q.text, this.bozza].filter(Boolean).join("\n"); this.file = [...(q.files ?? []), ...this.file]; if (m.at(-1)?.author === "line" && m.at(-1).text === f("Da qui risponde %@", etichetta(this.chat.pick))) m.pop(); }
    this.corre = false; this.chi = null; this.tieni(); this.salva(); if (this.vuota) motore.passate = motore.passate.filter((x) => x.id !== this.id); notifica(); motore.prossimi();
  }
  vai(q) {
    // Una correzione lasciata aperta non vale più per l'ultimo messaggio: il suo testo torna nel campo.
    if (this.corretto) this.bozza = [this.corretto, this.bozza].filter(Boolean).join("\n"); this.correzione = null;
    const prima = this.chat.messages.findLast((m) => m.by)?.by;
    if (!q.pareri && prima && !uguale(prima, this.chat.pick)) this.riga(f("Da qui risponde %@", etichetta(this.chat.pick)));
    this.chat.messages.push({ id: uuid(), author: "person", text: q.testo, at: ora(), files: q.file.length ? q.file : null, point: q.punto });
    this.ritentato = false; this.inFondo = true; this.salva(); if (q.pareri) this.pareri(q.intera, q.pareri); else this.comincia();
  }
  riga(x, dove = this.chat.messages.length) { this.chat.messages.splice(dove, 0, { id: uuid(), author: "line", text: x, at: ora() }); }
  get ultimaDomanda() { return this.chat.messages.findLastIndex((m) => m.author === "person"); }
  /** Riprova l'ultimo messaggio della persona, dopo un intoppo. */
  ritenta() { if (this.corre || this.ultimaDomanda < 0) return; this.ritentato = false; this.comincia(); }
  /** L'ultimo scambio si può rifare o correggere solo se non ha scritto niente: ciò che è scritto resta, e la conversazione deve dirlo. */
  get siRifa() { const i = this.ultimaDomanda; return !this.corre && i >= 0 && this.chat.messages.slice(i).every((m) => !m.card || ["declined", "editing", "expired"].includes(m.card.state)); }
  /** Un'altra risposta allo stesso messaggio, anche da un altro modello. */
  rifai(p) {
    if (!this.siRifa) return;
    this.taglia(this.ultimaDomanda + 1); if (p) this.chat.pick = p;
    this.fatti.push("La persona chiede un'altra risposta a questo stesso messaggio: non tenere conto di quella di prima.");
    this.ritentato = false; this.salva(); this.comincia();
  }
  /** Corregge l'ultimo messaggio e lo rimanda. */
  rimanda(testo) {
    testo = testo.trim(); if (!this.siRifa || !testo) return; this.correzione = null;
    const i = this.ultimaDomanda, era = this.chat.messages[i]; this.taglia(i);
    this.fatti.push("La persona ha corretto il suo ultimo messaggio: vale questo, non quello di prima.");
    this.chat.messages.push({ id: uuid(), author: "person", text: testo, at: ora(), files: era.files, point: motore.punto });
    this.ritentato = false; this.salva(); const tutta = this.intera; this.intera = false; if (motore.chiedePareri) this.pareri(tutta, motore.coppia.map((x) => ({ ...x }))); else this.comincia();
  }
  taglia(da) {
    // Con lo scambio se ne va anche la prova di che cosa si era letto. Le sessioni che l'hanno visto si lasciano qui, prima di perderla:
    // se quell'area è chiusa, o si chiude più tardi, nessuno le riprende.
    const m = this.chat.messages, via = m.slice(da), resto = areeToccate({ ...this.chat, messages: m.slice(0, da) });
    if (chiusa(this.chat, permessi()) || [...areeDi(via)].some((a) => !resto.has(a))) {
      for (const [k, v] of Object.entries(this.chat.known)) calcola("assistente.dimentica", { programma: k, sessione: v.session, id: this.id });
      this.chat.known = {};
    }
    const fuori = new Set(via.map((x) => x.id)); for (const v of Object.values(this.chat.known)) if (fuori.has(v.seen)) v.seen = da > 0 ? m[da - 1].id : null;
    this.chat.messages = m.slice(0, da);
  }
  /** Si guarda che cosa c'è adesso: il programma, il server e i permessi. null: non si parte, e il perché è già detto. */
  async controlla(k, chi = [this.chat.pick]) {
    const [t, p] = await Promise.all([calcola("assistente.trova"), permessiAdesso(), pronta]);
    if (this.via) return null;
    if (t.ok) motore.trovati = t.data;
    if (this.fermata) { this.corre = false; this.chi = null; this.tieni(); notifica(); motore.prossimi(); return null; }
    // Spenta, o l'area chiusa, mentre si guardava o mentre il messaggio era in fila.
    if (!chi.every((x) => ia.ammesso(x.kind)) || !consentita(this.chat.page, p)) { this.ritira(); return null; }
    const no = !t.ok ? "server" : k && !t.data[k] ? "missing" : !t.data.server ? "server" : null;
    if (no) { this.blocca(intoppo(no)); return null; }
    return p;
  }

  async comincia() {
    Object.assign(this, { guasto: null, strumento: null, riprova: false, rifiuta: false, viva: null, fermata: false });
    this.chat.messages = this.chat.messages.filter((m) => !(m.id === this.lavoro && !m.work.steps.length)); this.lavoro = null;
    const chi = { ...this.chat.pick }, k = chi.kind, turno = (this.turno = uuid());
    this.corre = true; this.chi = chi; notifica();
    const p = await this.controlla(k); if (!p || this.turno !== turno) return;
    const m = this.chat.messages; let i = this.ultimaDomanda;
    // Che cosa manca a questo programma: tutto, se è appena arrivato; altrimenti ciò che si è detto senza di lui. Codex tiene le istruzioni con cui la
    // conversazione è cominciata: se nel frattempo sono cambiate (una versione nuova, un permesso), se ne apre una nuova con il racconto di ciò che si è
    // detto. Claude le riceve da capo a ogni messaggio. Lo stesso vale per tutti se nel frattempo si è chiusa un'area di cui si è parlato.
    const sistema = istruzioni(this.chat.page, p), segno = impronta(sistema), serrata = chiusa(this.chat, p), vecchia = this.chat.known[k];
    if (vecchia && vecchia.rules !== segno && (k === "chatgpt" || serrata)) { delete this.chat.known[k]; calcola("assistente.dimentica", { programma: k, sessione: vecchia.session, id: this.id }); }
    this.regole = segno;
    const nota = this.chat.known[k], da = nota ? m.findIndex((x) => x.id === nota.seen) + 1 : 0, fino = Math.min(i, serrata?.da ?? i), persi = da < fino ? m.slice(da, fino) : [], { testo: storia, restano, file: vecchi } = racconto(persi);
    // Si dice quando il programma non sa davvero qualcosa che c'è sopra.
    const tenute = m.slice(Math.min(i, Math.max(da, fino)), i).some((x) => x.author !== "line") ? serrata?.aree ?? [] : [];
    if (restano > 0) this.riga(f("%@ riceve gli ultimi messaggi: i primi %lld restano fuori.", etichetta(chi), restano), i++);
    if (tenute.length) this.riga(f("%@ non riceve ciò che riguarda %@: adesso è chiuso.", etichetta(chi), tenute.map(s).join(", ")), i++);
    const q = m[i], timbro = `[WellCraft: oggi è ${oggi()}, ore ${adesso()}.${q.point ? ` La persona è in: ${q.point}.` : ""}${this.fatti.length ? " " + this.fatti.join(" ") : ""}]\n\n`;
    const file = [...vecchi, ...(q.files ?? [])].slice(-ALLEGATI);
    // I pareri già raccolti su questa domanda: chi risponde li legge senza nomi e decide.
    let pareri = ""; const n = m.findLastIndex((x) => x.pair);
    if (n > i && bastano(m[n].pair) && !this.sigillata(n, p)) { pareri = perLaFinale(m[n].pair.sides); m[n].pair.decided = false; }
    this.da = Date.now(); this.aperte = new Set(p.aperte); this.permessi = p;
    const w = { id: uuid(), author: "ai", text: "", at: ora(), by: chi, work: { steps: [], seconds: 0, over: false, quiet: this.taciturna } }; m.push(w); this.lavoro = w.id;
    const buco = tenute.length ? `[WellCraft: una parte della conversazione riguardava ${tenute.join(", ")}, che ora è chiusa, e qui non c'è. Se serve, dillo alla persona.]\n\n` : "";
    notifica();
    avvia(turno, (v) => { if (this.turno === turno) this.novita(v); }, { programma: k, conversazione: this.id, strumenti: strumenti(p), modello: chi.model, impegno: chi.effort ?? null, sessione: nota?.session ?? null, sistema, testo: storia + buco + pareri + timbro + (q.text || "Guarda gli allegati."), file });
  }

  // Pareri di altri modelli: chi risponde e da uno a tre altri rispondono alla stessa domanda, ognuno per conto suo. Leggono e basta.
  /** La conversazione ha toccato Salute o il Diario: a chi dà un parere va solo la domanda, salvo che la persona dica altro per quella volta. */
  get delicata() { const a = areeToccate(this.chat); return !this.vuota && (a.has("health") || a.has("mind")); }
  /** Il turno conta come uno solo. Le risposte stanno in un messaggio; le sessioni si tolgono subito, e chi continua riceve il racconto. */
  async pareri(tutta, chi) {
    Object.assign(this, { guasto: null, strumento: null, fermata: false, corre: true }); const turno = (this.turno = uuid()); notifica();
    const p = await this.controlla(null, chi); if (!p || this.turno !== turno) return;
    const m = this.chat.messages, i = this.ultimaDomanda, q = m[i], prima = m.slice(0, i), delicata = prima.length > 0 && this.delicata;
    // Prima di passare qualcosa si guardano i permessi di adesso: ciò che riguarda un'area chiusa non parte, per nessuno.
    const passato = prima.slice(0, Math.min(i, chiusa(this.chat, p)?.da ?? i)), { testo: storia, restano, file: vecchi } = racconto(passato), sola = delicata && !tutta && chi.length > 1;
    const timbro = `[WellCraft: oggi è ${oggi()}, ore ${adesso()}.${q.point ? ` La persona è in: ${q.point}.` : ""}]\n\n`, lettere = "ABCD".slice(0, chi.length).split("");
    for (let a = lettere.length - 1; a > 0; a--) { const b = crypto.getRandomValues(new Uint32Array(1))[0] % (a + 1); [lettere[a], lettere[b]] = [lettere[b], lettere[a]]; }
    const due = { id: uuid(), author: "ai", text: "", at: ora(), open: p.aperte, pair: { sides: chi.map((x, k) => ({ by: x, letter: lettere[k], text: "", read: [], running: true })), alone: sola || null } }, lati = due.pair.sides;
    if (restano > 0) this.riga(f("Ricevono gli ultimi messaggi: i primi %lld restano fuori.", restano));
    m.push(due); this.salva();
    const sistema = istruzioni(this.chat.page, p), dati = letture(this.chat.page, p);
    this.domande = chi.map((x, k) => new Domanda(x, { cresce: (t) => { lati[k].text = t; notifica(); }, finita: (g) => this.finitoUno(due, k, g) }));
    this.poi = this.domande.map((d, k) => async () => {
      const cieca = sola && k > 0; lati[k].queued = null;   // chi risponde in questa chat la conversazione la conosce già
      // Mentre aspettava il suo posto la persona può aver fermato tutto, spento quel programma o chiuso un'area: la richiesta era pronta con i permessi di prima.
      const ora = await permessiAdesso(), no = this.fermata || this.via ? { tipo: "stopped" } : this.revocata(chi[k], cieca ? [] : passato, dati, p, ora); if (no) return this.finitoUno(due, k, no);
      d.chiedi({ conversazione: this.id, testo: (cieca ? "" : storia) + timbro + (q.text || "Guarda gli allegati."), sistema: sistema + limiti(cieca), strumenti: dati, file: [...(cieca ? [] : vecchi), ...(q.files ?? [])].slice(-ALLEGATI) });
    });
    const subito = Math.max(1, PER_VOLTA - [...motore.vive.values()].filter((x) => x !== this && x.corre).length);
    lati.forEach((x, k) => { if (k >= subito) x.queued = true; });
    for (let k = 0; k < Math.min(subito, chi.length); k++) this.poi.shift()(); notifica();
  }
  /** Perché una richiesta preparata con i permessi `p` adesso non può più partire; null se può. Conta ciò che porta con sé: la pagina, i messaggi e gli strumenti. */
  revocata(chi, messaggi, dati, p, ora) {
    if (!ia.ammesso(chi.kind)) return { tipo: "closed", detto: f("Non partita: %@ non è attivo in WellCraft", programma(chi.kind).nome) };
    const chiuse = AREE.filter(([a]) => p.ha(a, "read") && !ora.ha(a, "read")); if (!chiuse.length) return null;
    const toccate = areeToccate({ page: this.chat.page, carried: messaggi.length ? this.chat.carried : [], messages: messaggi }), restano = letture(this.chat.page, ora);
    return consentita(this.chat.page, ora) && !chiuse.some(([a]) => toccate.has(a)) && dati.every((t) => restano.includes(t)) ? null : { tipo: "closed", detto: f("Non partita: adesso è chiuso %@", chiuse.map((x) => s(x[1])).join(", ")) };
  }
  finitoUno(due, k, g) {
    const x = due.pair.sides[k], d = this.domande[k]; x.running = false;
    if (d) { x.read = d.letti; if (!g) x.text = d.testo; }
    if (g) x.failed = g.detto ?? (g.tipo === "stopped" ? s("Fermata") : paroleGuasto(g, x.by).titolo);
    if (!this.fermata) this.poi.shift()?.(); notifica();
    if (inCorso(due.pair)) return;
    if (!this.fermata && !this.via && bastano(due.pair) && ia.finaleSempre && !this.sigillata(this.chat.messages.indexOf(due), permessi())) { this.domande = []; this.salva(); return this.comincia(); }
    this.finito(s("Le risposte sono pronte"));
  }
  /** Le aree lette da quelle risposte che adesso sono chiuse, con il loro nome. Nessuna: si possono rimandare. */
  sigillata(i, p) { return chiusa({ page: this.chat.page, messages: [this.chat.messages[i]] }, p)?.aree.map(s).join(", ") ?? null; }
  /** La risposta finale quando la chiede la persona. Vale solo sull'ultima domanda. */
  decidi(id) {
    const n = this.chat.messages.findIndex((m) => m.id === id); if (this.corre || n < 0 || !bastano(this.chat.messages[n].pair) || this.ultimaDomanda > n) return;
    const chiuse = this.sigillata(n, permessi()); if (chiuse) { this.riga(f("La risposta finale non parte: i pareri riguardano %@, e adesso è chiuso.", chiuse)); this.salva(); return; }
    this.ritentato = false; this.comincia();
  }
  finito(detto) { this.domande = []; if (!this.via) this.salva(); if (motore.corrente === this) annuncia(detto); this.corre = false; notifica(); motore.prossimi(); }
  /** Un terzo turno, a chi risponde di solito: concordanze e differenze, senza un vincitore. */
  paragona(id) {
    const i = this.chat.messages.findIndex((m) => m.id === id), p = this.chat.messages[i]?.pair; if (this.corre || !p || !bastano(p)) return;
    // Le risposte ripartono intere: se una ha letto un'area che adesso è chiusa, il confronto non parte.
    const chiuse = this.sigillata(i, permessi()); if (chiuse) { this.riga(f("Il confronto non parte: le risposte riguardano %@, e adesso è chiuso.", chiuse)); this.salva(); return; }
    const chi = { ...this.chat.pick }, x = { by: chi, text: "", read: [], running: true }; p.compared = x; this.corre = true; this.fermata = false; notifica();
    const d = new Domanda(chi, { cresce: (t) => { x.text = t; notifica(); }, finita: (g) => {
      // Fermato o non riuscito: si può richiedere, e le due risposte restano.
      if (g?.tipo === "stopped") p.compared = null; else { x.running = false; if (g) x.failed = paroleGuasto(g, chi).titolo; else x.text = d.testo; }
      this.finito(s("Il confronto è pronto"));
    } });
    this.domande = [d]; d.chiedi({ conversazione: this.id, testo: perIlConfronto(this.chat.messages.slice(0, i).findLast((m) => m.author === "person")?.text ?? "", p.sides.filter(buona)), sistema: CONFRONTO, strumenti: ["system_ping"], file: [] });
  }
  /** Da qui risponde lui, e conosce la sua risposta. */
  continua(id, x) { if (this.corre) return; sorella(this.chat.messages, id).pair.keptSide = x.letter; motore.chiedePareri = false; motore.scegli(x.by); this.salva(); }

  blocca(g) { this.guasto = g; this.corre = false; this.chi = null; this.tieni(); notifica(); motore.prossimi(); }

  novita(v) {
    if (!this.corre || !this.chi) return;
    const k = this.chi.kind;
    switch (v.tipo) {
      case "sessione": {
        // Il programma ha appena detto quale versione risponde: lo dicono anche la riga e la risposta.
        if (k === "claude") {
          impara(this.chi.model, v.modello ?? "", v.versione ?? "");
          const n = modelli("claude").find((x) => x.id === this.chi.model)?.name;
          if (n && n !== this.chi.name) { this.chi.name = n; if (this.chat.pick.kind === "claude" && this.chat.pick.model === this.chi.model) this.chat.pick = { ...this.chat.pick, name: n }; }
        }
        const c = this.chat.known[k]; if (c?.session !== v.id || c?.rules !== this.regole) this.chat.known[k] = { session: v.id, seen: c?.seen ?? null, rules: this.regole };
        break;
      }
      case "pezzo": this.riprova = false; this.strumento = null; if (v.testo) { this.risponde(); this.flusso.aggiungi(v.testo); this.parla(); } return;
      case "testo": this.riprova = false; if (v.testo) { this.risponde(); this.flusso.metti(v.testo); this.flusso.finisci(); this.parla(); } this.posa(); break;
      case "pensa": this.posa(); this.riprova = false; break;
      case "pensiero": this.pensa(v.testo); break;
      case "strumento": {
        this.posa(); this.riprova = false; this.strumento = v.nome; const w = this.lavora;
        if (w && delicato(v.nome, this.permessi)) { w.quiet = true; w.steps = w.steps.filter((x) => x.tool); }
        if (w && v.nome !== PROPONI) { w.over = false; w.steps.push({ id: uuid(), tool: v.nome, done: false, call: v.id }); }
        break;
      }
      case "strumento_finito": { const x = this.lavora?.steps.findLast((y) => y.call === v.id && !y.done); if (x) x.done = true; if (!this.lavora?.steps.some((y) => y.tool && !y.done)) this.strumento = null; break; }
      case "attesa": this.riprova = true; break;
      case "riassunta": this.posa(); this.riga(s("La parte più vecchia è riassunta per fare posto al resto")); break;
      case "richiesta": this.chiede(v); break;
      case "lettura": this.cerca(v); break;
      case "fine":
        ascolta.delete(this.turno);
        if (v.guasto?.tipo === "sessionLost" && !this.ritentato && this.chat.known[k]) {
          // Il programma non ha più la conversazione: si ricomincia, raccontando ciò che è stato detto.
          this.ritentato = true; this.chiudi(); delete this.chat.known[k];
          if (this.ultimaDomanda >= 0) this.riga(s("Riparte da un riassunto di ciò che vi siete detti"), this.ultimaDomanda);
          this.comincia(); return;
        }
        this.termina(v.guasto ?? null); return;
    }
    notifica();
  }

  // Il testo e il lavoro che si vedono.
  get lavora() { return sorella(this.chat.messages, this.lavoro)?.work ?? null; }
  get secondi() { return Math.round((Date.now() - this.da) / 1000); }
  risponde() {
    if (this.viva !== null) return;
    this.posa(); const w = this.lavora; if (w) { w.seconds = this.secondi; w.over = true; }
    const m = { id: uuid(), author: "ai", text: "", at: ora(), by: this.chi }; this.flusso.comincia(m.id); this.viva = m.id; this.chat.messages.push(m); notifica();
  }
  /** In Salute e nel Diario, e dopo averli letti, si vedono solo i passi: un riassunto del ragionamento potrebbe commentare ciò che ha letto. */
  get taciturna() { return ["health", "mind"].includes(this.chat.page) || this.chat.messages.some((m) => m.work?.quiet); }
  pensa(t) {
    const w = this.lavora; if (!w || w.quiet || !t) return;
    this.riprova = false; this.strumento = null; const u = w.steps.at(-1);
    if (u && !u.tool && this.flusso.id === u.id && !u.done) return this.flusso.aggiungi(t);
    this.posa(); const x = { id: uuid(), text: "", done: false }; w.over = false; w.steps.push(x); this.flusso.comincia(x.id); this.flusso.aggiungi(t);
  }
  /** Il testo arrivato finora entra nella conversazione; quello sullo schermo finisce di scorrere da solo. */
  posa() {
    const id = this.flusso.id; if (!id) return;
    if (this.viva === id) { const m = sorella(this.chat.messages, id); if (m) m.text = this.flusso.tutto; }
    else { const x = this.lavora?.steps.find((y) => y.id === id && !y.done); if (x) { x.text = this.flusso.tutto.trim(); x.done = true; } }
    this.viva = null; this.flusso.finisci();
  }
  /** Chi ascolta lo schermo riceve le frasi intere, una dopo l'altra. */
  parla() { if (motore.corrente === this) { const x = this.flusso.frasi(); if (x) annuncia(senzaSegni(x)); } }
  chiudi() { this.turno = null; this.richiesta = null; const m = sorella(this.chat.messages, this.aspetta); if (m) m.card.state = "expired"; }
  termina(g) {
    this.posa(); this.chiudi(); this.strumento = null; this.riprova = false;
    const w = this.lavora; if (w && !w.over) { w.seconds = this.secondi; w.over = true; }
    this.chat.messages = this.chat.messages.filter((m) => !((m.id === this.lavoro && !m.work?.steps.length) || (m.author === "ai" && !m.card && !m.work && !m.pair && !m.text))); this.lavoro = null;
    const m = this.chat.messages, k = this.chi?.kind, bene = !g || g.tipo === "stopped";
    // Dopo un intoppo il programma può non aver ricevuto il messaggio: al prossimo glielo si racconta.
    if (bene && this.chat.known[k]) this.chat.known[k].seen = m.at(-1)?.id ?? null;
    if (!g) this.fatti = [];
    // Un permesso può essere cambiato mentre rispondeva: contano le aree aperte all'inizio e quelle aperte adesso.
    const aperte = [...new Set([...this.aperte, ...permessi().aperte])].sort();
    for (let n = m.length - 1; n >= 0 && m[n].author !== "person"; n--) if (m[n].author === "ai" && !m[n].pair) m[n].open = aperte;
    const due = m.findLast((x) => x.pair?.decided === false); if (due) due.pair.decided = g ? null : true;
    this.chi = null; this.guasto = g?.tipo === "stopped" ? null : g; if (!this.via) this.salva();
    controllaCambi(); this.parla(); if (g) this.tieni(); this.corre = false; notifica(); motore.prossimi();
  }
  /** Dopo uno stop o un intoppo la fila non parte da sola: torna nel campo, da rileggere. */
  tieni() { if (!this.fila.length) return; this.bozza = [...this.fila.map((q) => q.testo), this.bozza].filter(Boolean).join("\n"); this.file = [...this.file, ...this.fila.flatMap((q) => q.file)]; this.fila = []; }
  ferma() {
    this.tieni();   // anche se non sta rispondendo: «Non usarla più qui» vale pure per chi aspetta il suo turno
    if (!this.corre) return notifica();
    if (this.richiesta) this.rispondi("no");
    this.fermata = true; if (this.turno) ferma(this.turno);
    // Chi è ancora in fila non è mai partito: si chiude qui.
    if (this.poi.length) { this.poi = []; for (const x of this.chat.messages.findLast((m) => m.pair && inCorso(m.pair))?.pair.sides ?? []) if (x.queued) Object.assign(x, { queued: null, running: false, failed: s("Fermata") }); }
    this.domande.forEach((d) => d.ferma()); notifica();
  }
  /** Eliminata: il turno si ferma e ciò che arriva dopo non riscrive il file. */
  fine() { this.via = true; this.fila = []; this.ferma(); ascolta.delete(this.turno); this.chiudi(); this.corre = false; this.chi = null; }

  // Le altre conversazioni, per chi risponde.
  async cerca(v) {
    const turno = this.turno, p = await permessiAdesso(), { risultato, aree } = cerca(v.look, v.args ?? {}, motore.tutte, this.id, p);
    if (aree.length) this.chat.carried = [...new Set([...(this.chat.carried ?? []), ...aree])];
    calcola("assistente.letto", { turno, richiesta: v.id, risultato });
  }

  // La conferma.
  async chiede(r) {
    const turno = this.turno, no = () => calcola("assistente.rispondi", { turno, richiesta: r.id, decisione: "no" });
    if (!this.corre || this.rifiuta || this.richiesta) return no();
    this.richiesta = { ...r, turno };
    const mia = this.richiesta; let righe = [];
    try { righe = await righeDi(r.changes); } catch (e) { console.error(e); }
    if (this.richiesta !== mia) return no();
    // Senza una riga da leggere non c'è niente da confermare.
    if (!righe.length) { this.richiesta = null; return no(); }
    const m = { id: uuid(), author: "ai", text: "", at: ora(), by: this.chi, card: { rows: righe, state: "waiting", undoable: r.undoable, canActivate: r.activates || null, bin: eliminaDavvero(r.steps) || null } };
    this.posa(); this.strumento = null; const w = this.lavora; if (w) { w.seconds = this.secondi; w.over = true; }
    this.chat.messages.push(m); this.salva(); richieste.set(r.id, (v) => this.scritta(m.id, v, mia)); notifica(); if (!nellApp) preleva();
    const n = righe.length === 1 ? s("Una modifica da confermare") : f("%lld modifiche da confermare", righe.length); annuncia(motore.corrente === this ? n : `${s(NOMI[this.chat.page])}: ${n}`);
  }
  scheda(id) { return sorella(this.chat.messages, id)?.card ?? null; }
  cambiaScheda(id, x) { const c = this.scheda(id); if (!c) return; Object.assign(c, x); if (!this.via) this.salva(); notifica(); }
  attiva(id, si) { this.cambiaScheda(id, { activate: si }); }
  conferma() {
    const r = this.richiesta, id = this.aspetta; if (!r || !id) return;
    this.cambiaScheda(id, { state: "writing" });
    motore.scrivi(this, () => {
      if (this.richiesta !== r) return false;
      calcola("assistente.rispondi", { turno: r.turno, richiesta: r.id, decisione: this.scheda(id)?.activate === true && r.activates ? "conferma e attiva" : "conferma" })
        // Nessuno aspettava più quella risposta: l'esito, se arriva, è già partito per conto suo.
        .then((x) => { if (x.data !== true && richieste.has(r.id)) { richieste.delete(r.id); this.scritta(id, { risposta: false, esito: null }, r); } });
      return true;
    });
  }
  /** «Modifica»: niente si scrive, e la persona dice che cosa cambiare. */
  modifica() { this.rispondi("modifica"); motore.chiamaFuoco(); }
  /** «Lascia stare»: niente si scrive, e non serve altro. */
  lascia() { this.rispondi("no"); }
  rispondi(d) {
    const r = this.richiesta, id = this.aspetta; if (!r) return;
    // Una scheda già confermata sta scrivendo: non si torna indietro a parole, l'esito dirà com'è andata.
    if (!id && this.chat.messages.some((m) => m.card?.state === "writing")) return;
    this.rifiuta = true; this.richiesta = null; if (id) this.cambiaScheda(id, { state: d === "modifica" ? "editing" : "declined" });
    calcola("assistente.rispondi", { turno: r.turno, richiesta: r.id, decisione: d });
  }
  /** Com'è finita: le righe vere, per annullare proprio quelle. */
  async scritta(id, v, r) { try { await this.esito(id, v, r); } finally { motore.scritto(this); } }   // comunque vada, chi aspetta di scrivere non resta fermo
  async esito(id, v, r) {
    if (this.richiesta === r) this.richiesta = null;
    const c = this.scheda(id), e = v.esito, x = {}; if (!c) return;
    if (!e) {
      // Senza una risposta partita non può aver scritto niente.
      if (c.state === "writing" && v.risposta) Object.assign(x, { state: "failed", error: s(INCERTA) }); else if (["waiting", "writing"].includes(c.state)) x.state = "expired";
    } else {
      const l = e.changes ?? [], bene = e.ok === true || e.ok === 1; Object.assign(x, { flip: l.length ? e.flip ?? null : null, state: bene ? "done" : "failed", program: schedaDi(l) });
      if (!bene) { x.error = e.error ? nucleo(e.error) : null; if (l.length) try { x.rows = await righeDi(l); } catch (errore) { console.error(errore); } }   // senza, restano le righe della conferma
    }
    this.cambiaScheda(id, x); controllaCambi();
  }
  annulla(id) { const c = this.scheda(id); if (c?.flip && ["done", "failed"].includes(c.state)) this.gira(id, true); }
  /** Rimette le stesse modifiche, senza chiederle di nuovo alla tua IA. */
  ripristina(id) { if (this.scheda(id)?.state === "undone") this.gira(id, false); }
  /** Tutto o niente: se una voce è cambiata nel frattempo il nucleo lo dice e non tocca nulla. */
  async gira(id, indietro) {
    const c = this.scheda(id); if (!c?.flip || c.gira) return; c.gira = true;
    const r = await calcola("trash.flip", { items: c.flip, to: indietro ? "before" : "after" }); delete c.gira;
    if (!r.ok) return this.cambiaScheda(id, { error: r.error.message, ...(r.error.code === "changed" ? { stale: true } : {}) });
    const x = indietro ? { ended: c.state, state: "undone" } : { state: c.ended ?? "done", ended: null };
    // Una riga tolta e rimessa ha un numero nuovo: la scheda si ritrova dal nome.
    if (!indietro && c.program) { const l = (await leggi("training.programs.list")) ?? []; if (!l.some((p) => p.id === c.program)) x.program = l.find((p) => p.name === c.rows[0]?.title)?.id ?? null; }
    this.cambiaScheda(id, { error: null, ...x }); this.fatti.push(indietro ? ANNULLATE : "La persona ha ripristinato le modifiche che aveva annullato: ora ci sono di nuovo.");
    aggiorna(); annuncia(s(indietro ? "undo.done" : "Ripristinato"));
  }
  salva(tocca = true) { if (tocca) this.chat.updated = ora(); motore.conserva(this.chat); }
}

// ── Gli allegati. Una foto si riduce e si ridisegna: perde i dati nascosti, come il luogo dello scatto.
const FOTO = /\.(jpe?g|png|webp|gif|bmp|heic|heif|tiff?|avif)$/i;
const base64 = (b) => new Promise((si, no) => { const r = new FileReader(); r.onload = () => si(String(r.result).split(",")[1] ?? ""); r.onerror = no; r.readAsDataURL(b); });
async function ridotta(b) {
  const i = await createImageBitmap(b, { imageOrientation: "from-image" }), k = Math.min(1, 2200 / Math.max(i.width, i.height)), c = document.createElement("canvas"); c.width = Math.max(1, Math.round(i.width * k)); c.height = Math.max(1, Math.round(i.height * k));
  const g = c.getContext("2d"); g.fillStyle = "#fff"; g.fillRect(0, 0, c.width, c.height); g.drawImage(i, 0, 0, c.width, c.height); i.close();
  return new Promise((si, no) => c.toBlob((x) => (x ? si(x) : no()), "image/jpeg", 0.85));
}
export async function prendi(id, x) {
  const no = (chiave) => ({ ok: false, perche: f(chiave, x.nome) }), tipo = /\.pdf$/i.test(x.nome) ? "pdf" : FOTO.test(x.nome) ? "image" : "text";
  if (x.byte > LIMITE) return no("«%@» è troppo grande: il limite è 20 MB.");
  let dati; try { dati = await x.dati(); } catch { return no("«%@» non è un file che posso allegare."); }
  if (tipo === "image") try { dati = await ridotta(dati); } catch { return no("«%@» non è un'immagine che so leggere."); }
  const r = await calcola("assistente.allega", { id, nome: x.nome, tipo, dati: await base64(dati) }); if (r.ok) return r;
  return no({ big: "«%@» è troppo grande: il limite è 20 MB.", locked: "«%@» non si apre, o è protetto da una password.", image: "«%@» non è un'immagine che so leggere.", kind: "«%@» non è un PDF, una foto o un testo.", long: "«%@» è troppo lungo per un messaggio." }[r.error.code] ?? "«%@» non è un file che posso allegare.");
}
/** Dove si può allegare. In Salute resta spento finché non si decide. */
export const siAllega = (pagina) => pagina !== "health";

/** Una scheda rimasta in attesa quando l'app si è chiusa non si può più confermare. */
function assestata(c) {
  for (const m of c.messages) {
    if (m.card?.state === "waiting") m.card.state = "expired";
    if (m.card?.state === "writing") Object.assign(m.card, { state: "failed", error: s(INCERTA) });
    const p = m.pair; if (!p) continue;
    for (const x of p.sides) if (x.running) Object.assign(x, { running: false, queued: null, failed: s("Interrotta: WellCraft si è chiusa") });
    if (p.decided === false) p.decided = null; if (p.compared?.running) p.compared = null;
  }
  return c;
}
const conEliminati = (c) => c.messages.some((m) => m.card?.flip && m.card.bin), senzaEliminati = (c) => { for (const m of c.messages) if (m.card?.bin) m.card.flip = null; };
/** Il modello scelto che il programma non elenca più. Finché l'elenco non è arrivato non si sa. */
const sparito = (k) => { if (k !== "chatgpt") return null; const m = ricordo.leggi("assistant.model.chatgpt"), l = modelli(k); return m && l[0]?.id && !l.some((x) => x.id === m) ? m : null; };

// ── Tutte le conversazioni: quale si vede in ogni sezione, quali stanno rispondendo, a chi tocca scrivere.
const stretto = (w) => Math.min(640, Math.max(360, Math.round(w)));
const salvando = new Map();
export const motore = {
  // Il pannello. La persona lo vuole aperto: di base sì, e la scelta resta anche riaprendo l'app.
  mostrato: ricordo.leggi("assistant.panel") !== "0", largo: stretto(+(ricordo.leggi("assistant.width") ?? 420) || 420), sopra: false, sta: true, elenco: false,
  larghezza(w, tieni) { this.largo = stretto(w); if (tieni) ricordo.scrivi("assistant.width", String(this.largo)); notifica(); },
  /** La finestra è larga abbastanza da fargli posto. Quando non lo è compare solo se lo si chiede, sopra la pagina. */
  posta(si) { if (si !== this.sta) { this.sta = si; this.sopra = false; notifica(); } },
  aperto(area) { return (this.sta ? this.mostrato : this.sopra) && !!PAGINE[area] && this.disponibile; },
  mostra(si) { this.mostrato = si; ricordo.scrivi("assistant.panel", si ? "1" : "0"); if (!si) this.sopra = false; notifica(); },
  /** Cresce quando tocca alla persona scrivere: il campo prende il fuoco. */
  fuoco: 0, voluto: false,
  chiamaFuoco() { this.voluto = true; this.elenco = false; this.fuoco++; notifica(); },
  /** Il punto in cui si trova la persona. */
  punto: null,

  // Chi risponde. «Chiedi» compare solo con un programma scelto e ancora presente sul computer.
  trovati: {}, caricate: false, avanzo: null, scelto: ia.scelta,
  get disponibile() { return this.caricate && !!ia.scelta && (!!this.trovati[ia.scelta] || [...ia.pronti].some((k) => this.trovati[k])); },
  /** Legge le conversazioni e guarda quali programmi ci sono. Se l'archivio non è ancora aperto si riprova. */
  async prepara() {
    if (this.preparando || this.caricate) return; this.preparando = true;
    const [t, c] = await Promise.all([calcola("assistente.trova"), calcola("assistente.conversazioni"), leggi("privacy.get")]); this.preparando = false;
    if (t.ok) this.trovati = t.data;
    if (!c.ok) return void setTimeout(() => this.prepara(), 2000);
    this.passate = c.data.filter((x) => x.messages?.length).map(assestata);   // vuota: il suo solo messaggio non era partito
     this.caricate = true; notifica();
  },
  async guarda() { const t = await calcola("assistente.trova"); if (t.ok) this.trovati = t.data; await ia.guarda(); this.assesta(); },
  /** Dopo un cambio fatto nelle Impostazioni: un altro programma ferma le risposte di quello di prima, e le chat vuote seguono il predefinito. */
  segui() {
    if (ia.scelta !== this.scelto) { this.fermaTutto(); this.scelto = ia.scelta; if (!ia.scelta) this.sopra = false; else this.guarda(); }
    this.assesta();
  },
  /** Dal menu della chat: vale solo per questa. */
  scegli(p) { const c = this.corrente; c.scelta = true; c.invece = null; c.scegli(p); notifica(); },
  /** «Usa per le nuove chat»: dove la sezione ha una scelta sua cambia quella, altrimenti quella di tutte. */
  preferisci(p) { ia.preferisci(p, ia.propria(this.pagina) ? this.pagina : undefined); this.scelto = ia.scelta; this.assesta(); },
  /** Chi risponde in una chat nuova. Se il predefinito non c'è, il primo disponibile e il nome di chi manca. */
  iniziale(pagina) {
    const p = ia.preferita(pagina), altro = ia.pronti.size && !ia.pronti.has(p.kind) && PROGRAMMI.find((x) => ia.pronti.has(x.id));
    if (altro) return [ia.ricordata(altro.id), etichetta(p)];
    const via = sparito(p.kind); return [p, via && `${programma(p.kind).nome} · ${via}`];
  },
  /** Le chat ancora vuote seguono il predefinito; quelle cominciate, e quelle in cui la persona ha scelto, no. */
  assesta() { let mosso = false; for (const [p, c] of Object.entries(this.chat)) if (c.vuota && !c.scelta) { const [x, invece] = this.iniziale(p); if (JSON.stringify(x) !== JSON.stringify(c.chat.pick) || (invece || null) !== c.invece) { c.chat.pick = x; c.invece = invece || null; mosso = true; } } if (mosso) notifica(); },
  letta: 0, async rilegge20() { if (Date.now() - this.letta < 20_000) return; this.letta = Date.now(); await ia.rileggi(); this.assesta(); },

  // Pareri di altri modelli. Vale per la sezione aperta, finché la persona non lo spegne o continua con uno solo.
  doppie: new Set(), consiglieri: new Map(),
  /** Tutti i modelli dei programmi collegati, tranne quello che risponde. */
  get opzioni() { return ia.scelte.filter((x) => !uguale(x, this.corrente.chat.pick)); },
  get puoPareri() { return confronta(this.pagina) && this.opzioni.length > 0; },
  get chiedePareri() { return this.doppie.has(this.pagina) && this.puoPareri; },
  set chiedePareri(si) { this.doppie[si ? "add" : "delete"](this.pagina); notifica(); },
  /** Chi risponde, per primo, e chi dà un parere. */
  get coppia() { return [this.corrente.chat.pick, ...this.pareri]; },
  get pareri() {
    const l = this.opzioni, voluti = (this.consiglieri.get(this.corrente.id) ?? ia.pareri).map((x) => l.find((y) => uguale(x, y))).filter(Boolean); if (voluti.length) return voluti.slice(0, PARERI);
    // Senza una scelta: il predefinito di un altro programma, altrimenti un altro modello dello stesso.
    const k = this.corrente.chat.pick.kind, altri = l.filter((x) => x.kind !== k), x = altri.find((y) => uguale(y, ia.ricordata(y.kind))) ?? altri[0] ?? l[0]; return x ? [x] : [];
  },
  consiglia(p, si) { let l = this.chiedePareri ? this.pareri : []; l = l.filter((x) => !uguale(x, p)); if (si && l.length < PARERI) l.push(p); this.consiglieri.set(this.corrente.id, l); this.chiedePareri = l.length > 0; },
  /** Quante richieste partono: una per modello, più la risposta finale. */
  quanteRichieste: (n) => n + 1 + (ia.finaleSempre ? 1 : 0),

  // Le conversazioni.
  pagina: "today", chat: {}, vive: new Map(), passate: [],
  /** Tutte, com'è ciascuna adesso, senza quelle eliminate. */
  get tutte() { return this.passate.map((c) => this.vive.get(c.id)?.chat ?? c); },
  /** Le conversazioni mai cominciate in cui è rimasto qualcosa da inviare: non sono fra le passate, ma si devono ritrovare. */
  get sospese() { return [...this.vive.values()].filter((t) => t.vuota && (t.aMeta || t.fila.length > 0) && this.chat[t.chat.page] !== t).map((t) => t.chat); },
  get corrente() { return this.parla(this.pagina); },
  parla(p) {
    if (this.chat[p]) return this.chat[p];
    // Si riprende quella lasciata aperta, di qualunque giorno sia; se non lo si sa, l'ultima.
    const id = ricordo.leggi("assistant.current." + p), mie = this.passate.filter((c) => c.page === p), c = id ? mie.find((x) => x.id === id) : mie[0];
    return (this.chat[p] = c ? this.ravviva(c) : this.nuova(p));
  },
  ravviva(c) { let t = this.vive.get(c.id); if (!t) this.vive.set(c.id, (t = new Chat(c))); return t; },
  nuova(p) { const [chi, invece] = this.iniziale(p), t = new Chat({ id: uuid(), page: p, pick: chi, name: null, known: {}, updated: ora(), messages: [], carried: null }); t.invece = invece || null; this.vive.set(t.id, t); return t; },
  metti(t, p) {
    const era = this.chat[p]; this.chat[p] = t; ricordo.scrivi("assistant.current." + p, t.id);
    if (era && era !== t && era.quieta) { this.vive.delete(era.id); if (era.vuota) calcola("assistente.elimina", { id: era.id, sessioni: {} }); }
  },
  /** Cambiando pagina si vede subito la conversazione di quella pagina, anche mentre un'altra risponde. */
  vai(p) { if (this.pagina !== p) { this.pagina = p; this.elenco = false; notifica(); } },
  /** Apre la chat di quella sezione. Un testo finisce nel suo campo, sotto l'eventuale bozza, e lo invia la persona. Falso se il campo non c'è: la tua IA
   *  non è collegata o non può leggere la sezione. Chi ha passato il testo lo tiene. */
  chiedi(testo = "", pagina = this.pagina) {
    if (!this.disponibile) return false;
    this.mostra(true); if (!this.sta) this.sopra = true; this.vai(pagina); this.chiamaFuoco();
    if (!consentita(pagina, permessi())) return false;
    const c = this.corrente; if (testo.trim()) c.bozza = c.bozza ? c.bozza + "\n" + testo : testo; notifica(); return true;
  },
  fresca() {
    const p = this.pagina, c = this.chat[p];
    // Già vuota: si riparte dal predefinito, come in una nuova. Ciò che è scritto nel campo resta.
    if (c?.vuota && !c.corre && !c.fila.length) { const [x, invece] = this.iniziale(p); c.scelta = false; c.scegli(x); c.invece = invece || null; } else this.metti(this.nuova(p), p);
    this.chiamaFuoco();
  },
  apri(c) { this.metti(this.ravviva(c), c.page); this.pagina = c.page; this.elenco = false; notifica(); },
  rinomina(c, x) { this.ravviva(c).rinomina(x); if (this.chat[c.page]?.id !== c.id && this.vive.get(c.id)?.quieta) this.vive.delete(c.id); notifica(); },
  conserva(c) {
    this.passate = [c, ...this.passate.filter((x) => x.id !== c.id)].sort((a, b) => b.updated - a.updated);
    if (this.chat[c.page]?.id === c.id) ricordo.scrivi("assistant.current." + c.page, c.id);
    this.sulDisco(c); notifica();
  },
  /** Una scrittura per volta per ogni conversazione, e per ultima sempre la più recente. */
  sulDisco(c) {
    const x = salvando.get(c.id); if (x) { x.ancora = true; return; }
    const io = { ancora: true, guasto: false, sveglia: null }; salvando.set(c.id, io);
    io.fatto = (async () => {
      let pausa = 2000;
      while (io.ancora && !io.via) {
        io.ancora = false; const copia = J(c); for (const m of copia.messages) for (const y of m.work?.steps ?? []) delete y.call;
        const r = await calcola("assistente.salva", { conversazione: copia }); io.guasto = !r.ok;
        if (r.ok || io.via) { pausa = 2000; continue; }
        // Sul disco c'è ancora quella di prima: si dice una volta, e si riprova finché non riesce.
        io.ancora = true; if (!this.detto) { this.detto = true; this.avanzo = s("Non riesco a salvare la conversazione su questo PC: forse il disco è pieno. Riprovo da sola. Se chiudi WellCraft adesso, gli ultimi messaggi si perdono."); notifica(); }
        await new Promise((f) => { const t = setTimeout(f, pausa); io.sveglia = () => { clearTimeout(t); f(); }; }); io.sveglia = null; pausa = Math.min(pausa * 2, 60000);
      }
      salvando.delete(c.id); if (!salvando.size) this.detto = false;
    })();
  },
  /** Prima di chiudere: ogni conversazione si prova a scrivere ancora una volta. Falso se una non ci riesce. */
  async alSicuro() {
    for (const io of salvando.values()) { io.guasto = false; io.sveglia?.(); }
    while ([...salvando.values()].some((io) => !io.guasto)) await new Promise((f) => setTimeout(f, 20));
    return !salvando.size;
  },
  async rimuovi(c) {
    const t = this.vive.get(c.id), resta = t && { correzione: t.correzione, bozza: [...t.fila.map((q) => q.testo), t.bozza].filter(Boolean).join("\n"), file: [...t.file, ...t.fila.flatMap((q) => q.file)] };
    c = t?.chat ?? c; t?.fine(); this.vive.delete(c.id);
    const io = salvando.get(c.id); if (io) { io.via = true; io.sveglia?.(); await io.fatto; }
    const sessioni = Object.fromEntries(Object.entries(c.known ?? {}).map(([k, v]) => [k, v.session]));
    this.passate = this.passate.filter((x) => x.id !== c.id); if (this.chat[c.page]?.id === c.id) this.metti(this.nuova(c.page), c.page); notifica();
    const r = await calcola("assistente.elimina", { id: c.id, sessioni });
    if (!r.ok) { this.passate = [c, ...this.passate].sort((a, b) => b.updated - a.updated); this.avanzo = s("Non riesco a eliminare questa conversazione. Riprova."); this.sulDisco(c); if (resta?.correzione || resta?.bozza || resta?.file.length) Object.assign(this.ravviva(c), resta); }   // com'era: ciò che mancava sul disco si riprova a scrivere
    // Anche ogni programma ne tiene una copia: si chiede a lui di toglierla.
    else if (r.data?.resta?.length) this.avanzo = f("Da WellCraft è eliminata. %@ ne tiene una copia sua, che da qui non sono riuscita a togliere: puoi eliminarla da lì.", programma(r.data.resta[0]).programma);
    notifica(); this.prossimi();
  },
  /** Il cestino è stato svuotato: ciò che era eliminato per sempre non resta nemmeno nelle ricevute, comprese quelle delle conversazioni chiuse. */
  svuotato() { for (const c of this.tutte) if (conEliminati(c)) { senzaEliminati(c); this.sulDisco(c); } notifica(); },
  /** Dopo «Cancella tutto»: i file li ha già tolti il nucleo, qui si dimentica il resto. */
  azzera() {
    for (const c of this.vive.values()) c.fine(); salvando.forEach((x) => { x.via = true; x.sveglia?.(); });
    Object.assign(this, { vive: new Map(), chat: {}, passate: [], scrittore: null, codaScrive: [], pagina: "today", elenco: false, sopra: false, scelto: null });
    ricordo.scrivi("assistant.kind", null); PROGRAMMI.forEach((p) => ricordo.scrivi("assistant.checked." + p.id, null)); Object.keys(PAGINE).forEach((p) => ricordo.scrivi("assistant.current." + p, null)); notifica();
  },

  // Più risposte insieme.
  get posto() { return [...this.vive.values()].filter((c) => c.corre).length < PER_VOLTA; },
  prossimi() { for (const c of this.vive.values()) if (!c.corre) c.pompa(); },
  fermaTutto() { for (const c of this.vive.values()) c.ferma(); },
  /** Le sezioni che aspettano una conferma e quelle che stanno rispondendo: un segno nella barra. */
  segno(area) { const l = [...this.vive.values()].filter((c) => c.chat.page === area); return l.some((c) => c.aspetta) ? "aspetta" : l.some((c) => c.corre) ? "risponde" : null; },

  // Le scritture confermate passano una alla volta: la seconda aspetta che la prima sia finita, e il suo «Annulla» conta anche quella.
  scrittore: null, codaScrive: [],
  scrivi(c, vai) { this.codaScrive.push([c, vai]); this.tocca(); },
  scritto(c) { if (this.scrittore === c.id) { this.scrittore = null; this.tocca(); } },
  tocca() { while (this.scrittore === null && this.codaScrive.length) { const [c, vai] = this.codaScrive.shift(); this.scrittore = c.id; if (!vai()) this.scrittore = null; } },
};
alCambioIA(() => motore.segui()); primaDiChiudere(() => motore.alSicuro());
// I messaggi in fila stanno solo in memoria: entrano nella conversazione quando tocca a loro.
chiediPrimaDiChiudere(() => [...motore.vive.values(), ...Object.values(motore.chat)].some((t) => t.fila.length) && "Nella chat ci sono messaggi in fila, non ancora partiti.");
chiediPrimaDiChiudere(() => [...new Set([...motore.vive.values(), ...Object.values(motore.chat)])].some((t) => t.aMeta) && "Nella chat c’è un testo o un allegato non inviato.");
