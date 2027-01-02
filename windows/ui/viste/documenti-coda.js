// Documenti in arrivo, tanti insieme (mac/App/DocQueue.swift): la stessa coda per Allenamento, Nutrizione e Salute.
// L'originale non si tocca: WellCraft ne tiene una copia. La lettura con la propria IA, solo per Allenamento e Nutrizione, sta in documenti-ia.js.
import { html } from "../terze/preact-htm.js";
import { get, leggi, scrivi, prova, sistema, notifica, aggiorna, mostraErrore } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, dueCifre } from "../formati.js";
import { Tasto } from "../componenti.js";
import { custode } from "../custode.js";
import { SALUTE, AREA, ESTENSIONI, estensione, senzaEstensione } from "./salute-comune.js";

export const cartella = (area) => (area === "health" ? SALUTE : AREA);
export const LIMITE = 40_000_000;   // come `files::LIMIT` e il Mac
const TESTI = ["txt", "csv"];
/** Che cos'è un file, dal nome. In Salute niente testi: come per un documento solo. */
export const genere = (nome, area) => { const e = estensione(nome); return e === "pdf" ? "pdf" : ESTENSIONI.includes(e) ? "image" : area !== "health" && TESTI.includes(e) ? "text" : null; };
export const estensioniDi = (area) => (area === "health" ? ESTENSIONI : [...ESTENSIONI, ...TESTI]);

// ── Date e tipi: una data incerta resta vuota, non si indovina.
export function dataScritta(t) {
  const q = String(t).trim().split(/[/\-. ]+/).filter(Boolean); if (q.length !== 3 || q.some((x) => !/^\d+$/.test(x))) return null;
  const [a, b, c] = q.map(Number), [y, m, d] = q[0].length === 4 ? [a, b, c] : [q[2].length === 2 ? 2000 + c : c, b, a], k = `${String(y).padStart(4, "0")}-${dueCifre(m)}-${dueCifre(d)}`, v = new Date(y, m - 1, d);
  return y >= 1920 && v.getFullYear() === y && v.getMonth() === m - 1 && v.getDate() === d && k <= oggi() ? k : null;
}
export const dataMostrata = (k) => { const p = String(k ?? "").split("-"); return p.length === 3 ? `${p[2]}/${p[1]}/${p[0]}` : k ?? ""; };
const NASCITA = /nasc|\bnat[oa]\b|birth|\bborn\b|\bdob\b/i, DATA = "(\\d{1,2}[/.-]\\d{1,2}[/.-]\\d{2,4})";
/** Una data di nascita: lo dicono le parole che la precedono sulla riga o, quando l'etichetta è solo «Data», quelle della riga prima. */
function nascita(testo, fino, sopra) {
  const righe = testo.slice(0, fino).split(/\r?\n/).filter((r) => r.trim() !== ""), riga = righe.at(-1) ?? "", i = riga.search(/\d(?=\D*$)/); let parole = i < 0 ? riga : riga.slice(i + 1);
  if (sopra && i < 0 && righe.length > 1 && !new RegExp(DATA).test(righe.at(-2))) parole = righe.at(-2) + " " + parole;
  return NASCITA.test(parole);
}
/** La data scritta nel testo, solo se è una: prima quella del prelievo, poi quella del documento. */
export function trovaData(testo) {
  for (const e of ["data\\s+(?:del\\s+)?prelievo", "prelievo\\s+del", "data\\s+(?:del\\s+)?(?:referto|documento|visita|emissione|esame)", "\\bdata\\b", "\\bdate\\b"]) {
    const sola = e.startsWith("\\b"), tutte = new Set();
    for (const m of testo.matchAll(new RegExp(e + (sola ? "[ \\t]*[:.–-]?[ \\t]*" : "[^0-9\\n]{0,12}") + DATA, "gi"))) { const k = !nascita(testo, m.index + m[0].length - m[1].length, sola) && dataScritta(m[1]); if (k) tutte.add(k); }
    if (tutte.size) return tutte.size === 1 ? [...tutte][0] : null;
  }
  return null;
}
/** Il tipo, solo se una parola lo dice da sola. Altrimenti resta da scegliere. */
export function tipoDa(testo) {
  const t = testo.toLowerCase(), l = [["Prescrizione", ["prescrizione", "ricetta medica", "impegnativa"]], ["Certificato", ["certificato"]], ["Vaccino", ["vaccinazion", "vaccino"]], ["Fattura", ["fattura", "ricevuta fiscale"]], ["Referto", ["referto"]]].filter(([, p]) => p.some((x) => t.includes(x)));
  return l.length === 1 ? l[0][0] : null;
}
/** «Referto_marzo-def.pdf» → «Referto marzo def». */
export const titoloDa = (nome) => senzaEstensione(nome).replace(/_/g, " ").split(/\s+/).filter(Boolean).join(" ") || nome;

// ── Leggere la coda
/** Il segno di chi legge un documento, comune a tutte le finestre: si tiene per tutta la lettura, e se la finestra si chiude cade da solo.
 *  Se ce l'ha già qualcun altro, `fai` non parte e la risposta è `undefined`. */
export const daSolo = (id, fai) => (globalThis.navigator?.locks ? navigator.locks.request("wellcraft.lettura." + id, { ifAvailable: true }, (mio) => (mio ? fai() : undefined)) : fai());
/** L'identità di un documento in arrivo. Il numero no: quello di un documento tolto passa al prossimo che arriva. */
export const firma = (d) => [d.batch, d.file_path, d.digest, d.created_at].join("|");
const blocchi = {}, stato = { rifiutati: [], prende: false };
const NON_CONTATI = "Non riesco a leggere i documenti in arrivo: non ho tolto niente. Riprova.";
export const coda = {
  /** Il documento che la tua IA sta leggendo adesso, e come fermarla (documenti-ia.js). */
  legge: null, ferma: () => {},
  adesso: async (area) => (await leggi("labs.queue.list", { area, batch: blocchi[area] ?? "" })) ?? [],
  get rifiutati() { return stato.rifiutati; }, get prende() { return stato.prende; },
  elenco: (area) => get("labs.queue.list", { area, batch: blocchi[area] ?? "" }) ?? [],
  /** Chi ha chiuso il programma a metà lettura riparte da lì: quei documenti tornano da leggere. Non quelli che un'altra finestra sta leggendo adesso. */
  async riprendi(area) {
    // Con il testo di una lettura di prima torna da controllare, non da leggere: «così com'è» lo farebbe entrare senza che nessuno l'abbia visto.
    const fermo = (d) => d.id !== this.legge && (d.state === "reading" || (["new", "failed"].includes(d.state) && !!d.read_by));
    for (const x of (await this.adesso(area)).filter(fermo)) await daSolo(x.id, async () => {
      const d = (await this.adesso(area)).find((y) => firma(y) === firma(x)); if (d && fermo(d)) await scrivi("labs.queue.set", { id: d.id, state: d.read_by ? "ready" : "new", trouble: null });   // può essere finita intanto
    });
  },
  async prendi(file, area) {
    if (!file.length) return;
    // Altri file trascinati mentre si importa: aspettano il loro turno.
    arrivi.push(...file.map((x) => [x, area])); if (!stato.prende) presa = this.svuota(); return presa;
  },
  async svuota() {
    stato.prende = true; notifica(); const no = [];
    try {
      for (let y; (y = arrivi.shift());) {
        const [x, area] = y;
        let manca = false; const poi = () => { manca = true; };
        if (estensione(x.nome) === "zip") no.push(...(await apriZip(x, area, poi))); else { const w = await uno(x, area, null, poi); if (w) no.push(w); }
        // Dalla cartella guardata: si segna come visto solo adesso. Se non si è potuto aprire o salvare si propone di nuovo la prossima volta.
        if (x.segno && !manca) await sistema("file_visto", { area, percorso: x.percorso, segno: x.segno });
      }
    }
    finally { stato.rifiutati = no; stato.prende = false; aggiorna(); notifica(); }
  },
  /** Il documento entra fra gli altri. Si riconosce dalla firma: il suo numero può essere passato a un altro. «via» se non è più da controllare, `null` se non si è potuto. */
  async controlla(d, area) {
    const l = await leggi("labs.queue.list", { area }); if (!l) { mostraErrore({ code: "store", message: s("Non riesco a leggere i documenti in arrivo. Riprova.") }); return null; }
    const x = l.find((y) => firma(y) === firma(d) && y.state !== "done"); return x ? scrivi("labs.queue.check", { id: x.id }) : "via";
  },
  /** Anche qui dalla firma: «via» se non è più in coda, e allora non si toglie niente. */
  async togli(d, area) {
    const l = await leggi("labs.queue.list", { area }); if (!l) { mostraErrore({ code: "store", message: NON_CONTATI }); return null; }
    const x = l.find((y) => firma(y) === firma(d) && y.state !== "done"); if (!x) { aggiorna(); return "via"; } if (x.id === this.legge) return null;
    const r = await scrivi("labs.queue.drop", { id: x.id }); if (r?.file_path) await custode.controlla(); return r;
  },
  /** Che cosa uscirebbe annullando, senza toccare niente. `null` se anche un solo blocco non si è potuto contare: il conto direbbe meno del vero. */
  async conto(area) {
    const l = await leggi("labs.queue.list", { area, batch: blocchi[area] ?? "" }); if (!l) { mostraErrore({ code: "store", message: NON_CONTATI }); return null; }
    const t = { docs: 0, values: 0, kept: 0, blocchi: [...new Set(l.map((d) => d.batch))], file: l.map((d) => firma(d) + (d.state === "done")).sort() };
    for (const b of t.blocchi) { const r = await prova("labs.queue.undo", { batch: b, preview: true }); if (!r.ok) { mostraErrore(r.error); return null; } for (const k of ["docs", "values", "kept"]) t[k] += r.data[k] ?? 0; }
    return t;
  },
  /** Toglie ciò che la persona ha visto nella domanda, e basta. Se nel frattempo è cambiato qualcosa non tocca niente e risponde con il conto nuovo, da chiedere ancora. */
  async annulla(area, visto) {
    this.ferma(); const ora = await this.conto(area); if (!ora) return null;
    if (JSON.stringify(ora) !== JSON.stringify(visto)) return ora;
    for (const b of visto.blocchi) { const r = await scrivi("labs.queue.undo", { batch: b }); if (!r) return null; if (r.files?.length) await custode.controlla(); }
    this.finito(area); return null;
  },
  finito(area) { delete blocchi[area]; stato.rifiutati = []; notifica(); },
};
let presa = null; const arrivi = [];
/** Solo per un file appena copiato e mai salvato: nessuno può averlo ancora nominato. Per gli altri decide `custode`. */
const via = (file, area) => { const l = file.filter(Boolean).map((x) => `${cartella(area)}/${x}`); return l.length ? sistema("togli_file", { files: l }) : null; };
const byte = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const inBase64 = (b) => { let t = ""; for (let i = 0; i < b.length; i += 32768) t += String.fromCharCode(...b.subarray(i, i + 32768)); return btoa(t); };
export { byte, inBase64 };
/** Il contenuto deve essere quello che il nome promette. */
const mostrabile = (b) => new Promise((si) => { const u = URL.createObjectURL(new Blob([b])), i = new Image(); i.onload = () => { URL.revokeObjectURL(u); si(true); }; i.onerror = () => { URL.revokeObjectURL(u); si(false); }; i.src = u; });
const VERE = [[0xff, 0xd8], [0x89, 0x50], [0x47, 0x49], [0x42, 0x4d], [0x49, 0x49], [0x4d, 0x4d]];
/** HEIC e TIFF non si aprono nella pagina: per loro si guarda come comincia il file. */
const immagine = async (b) => (await mostrabile(b)) || (["heic", "heix", "mif1", "msf1", "hevc"].includes(String.fromCharCode(...b.subarray(8, 12))) || VERE.slice(4).some((v) => v.every((x, i) => b[i] === x)));
/** `poi()`: non è colpa del file (occupato, disco pieno), e riprovare può bastare. */
async function uno(x, area, contenuto, poi) {
  const g = genere(x.nome, area), nome = x.nome; if (!g) return f("«%@» non è un PDF o una foto.", nome);
  if ((contenuto?.length ?? x.byte ?? 0) > LIMITE) return f("«%@» è troppo grande: il limite è 40 MB.", nome);
  let b = contenuto; if (!b) { const r = await sistema("leggi_dati", { percorso: x.percorso }); if (!r.ok) { poi(); return f("«%@» non si apre.", nome); } b = byte(r.data); }
  if (!b.length) return f("«%@» è vuoto.", nome);
  const vero = g === "pdf" ? String.fromCharCode(...b.subarray(0, 1024)).includes("%PDF") : g === "image" ? await immagine(b) : !b.includes(0);
  if (!vero) return f("«%@» non si apre: il contenuto non è quello che dice il nome.", nome);
  const digest = [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((q) => q.toString(16).padStart(2, "0")).join(""), gemello = await prova("labs.queue.twin", { area, digest });
  if (gemello.ok && gemello.data?.title) return f("«%@» c'è già: è «%@».", nome, gemello.data.title);
  const r = await sistema("aggiungi_documento", { cartella: cartella(area), nome, base64: inBase64(b) });   // gli stessi byte controllati: il file, intanto, può cambiare
  if (!r.ok) { poi(); return f("Non riesco a salvare «%@».", nome); }
  const letto = g === "pdf" ? await sistema("testo_pdf", { cartella: cartella(area), file: r.data.file }) : null, testo = g === "text" ? new TextDecoder().decode(b) : letto?.ok ? letto.data : "", d = trovaData(testo.slice(0, 20000)), k = area === "health" && tipoDa(nome + " " + testo.slice(0, 3000));
  const messo = await prova("labs.queue.add", { area, batch: (blocchi[area] ??= crypto.randomUUID()), original: nome, title: titoloDa(nome), file_path: r.data.file, file_type: r.data.tipo ?? g, digest, device: "Windows", ...(d && { date: d }), ...(k && { kind: k }) });
  if (!messo.ok) { poi(); await via([r.data.file], area); return f("Non riesco a salvare «%@».", nome); }
  aggiorna(); return null;
}

// ── ZIP: si leggono solo i nomi e i contenuti che servono (mac/App/ZipReader.swift, con gli stessi limiti). L'archivio non si carica mai intero:
// prima la fine, con l'elenco, poi un file per volta (`files::read_piece`).
const MOLTI = 300, TANTO = 400_000_000, INTERO = 500_000_000, CODA = 65_557;
const TAVOLA = Uint32Array.from({ length: 256 }, (_, i) => { for (let k = 0; k < 8; k++) i = i & 1 ? 0xedb88320 ^ (i >>> 1) : i >>> 1; return i; });
/** L'impronta che lo ZIP dichiara per ogni file (CRC-32). */
export const impronta = (b) => { let c = -1; for (let i = 0; i < b.length; i++) c = TAVOLA[(c ^ b[i]) & 255] ^ (c >>> 8); return ~c >>> 0; };
/** I nomi senza il segno «UTF-8» sono scritti con i caratteri del DOS (pagina 850, quella di Windows in Italia). Molti programmi però usano UTF-8 senza dirlo:
 *  se i byte lo sono davvero vale quello. */
const DOS = "ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜø£Ø×ƒáíóúñÑªº¿®¬½¼¡«»░▒▓│┤ÁÂÀ©╣║╗╝¢¥┐└┴┬├─┼ãÃ╚╔╩╦╠═╬¤ðÐÊËÈıÍÎÏ┘┌█▄¦Ì▀ÓßÔÒõÕµþÞÚÛÙýÝ¯´\u00AD±‗¾¶§÷¸°¨·¹³²■\u00A0";
const nomeZip = (b, utf8) => { try { return new TextDecoder("utf-8", { fatal: !utf8 }).decode(b); } catch { return Array.from(b, (c) => (c < 128 ? String.fromCharCode(c) : DOS[c - 128])).join(""); } };
async function apriZip(x, area, poi) {
  const nome = x.nome, no = [], peso = x.byte ?? 0; if (peso > INTERO) return [f("«%@» è troppo grande.", nome)];
  const pezzo = async (da, lungo) => { const r = await sistema("leggi_pezzo", { percorso: x.percorso, da, lungo }); if (!r.ok) { poi(); throw 0; } const b = byte(r.data); return [b, new DataView(b.buffer)]; };
  try {
    const inizio = Math.max(0, peso - CODA), [, c] = await pezzo(inizio, peso - inizio); let p = c.byteLength - 22; while (p >= 0 && c.getUint32(p, true) !== 0x06054b50) p--; if (p < 0) throw 0;
    const voci = c.getUint16(p + 10, true), elenco = c.getUint32(p + 16, true); if (voci > MOLTI * 4) return [f("«%@» contiene troppi file: al massimo %lld.", nome, MOLTI)]; if (elenco > inizio + p) throw 0;
    const [b, v] = await pezzo(elenco, inizio + p - elenco); let q = 0, presi = 0, tot = 0;
    const l = []; for (let i = 0; i < voci; i++) {
      if (v.getUint32(q, true) !== 0x02014b50) throw 0;
      const n = v.getUint16(q + 28, true), intero = nomeZip(b.subarray(q + 46, q + 46 + n), v.getUint16(q + 8, true) & 0x800), corto = intero.split(/[/\\]/).at(-1);
      if (corto && !corto.startsWith(".") && !intero.startsWith("__MACOSX") && genere(corto, area)) l.push({ corto, chiuso: v.getUint16(q + 8, true) & 1, come: v.getUint16(q + 10, true), segno: v.getUint32(q + 16, true), stretto: v.getUint32(q + 20, true), largo: v.getUint32(q + 24, true), da: v.getUint32(q + 42, true) });
      q += 46 + n + v.getUint16(q + 30, true) + v.getUint16(q + 32, true);
    }
    if (l.length > MOLTI) return [f("«%@» contiene troppi file: al massimo %lld.", nome, MOLTI)];
    if (l.some((e) => e.chiuso)) return [f("«%@» è protetto da una password: aprilo tu e trascina i file.", nome)];
    for (const e of l) {
      tot += e.largo; if (tot > TANTO) return [...no, f("«%@» è troppo grande.", nome)];
      if (e.largo > LIMITE) { no.push(f("«%@» è troppo grande: il limite è 40 MB.", e.corto)); presi++; continue; }
      let c; try {
        const [, t] = await pezzo(e.da, 30); if (t.getUint32(0, true) !== 0x04034b50) throw 0; const [grezzo] = await pezzo(e.da + 30 + t.getUint16(26, true) + t.getUint16(28, true), e.stretto);
        c = e.come === 0 ? grezzo : e.come === 8 ? await sciogli(grezzo, e.largo) : null; if (!c || c.length !== e.largo || impronta(c) !== e.segno) throw 0;
      } catch { no.push(f("«%@», dentro lo ZIP, è rovinato.", e.corto)); presi++; continue; }
      const w = await uno({ nome: e.corto }, area, c, poi); if (w) no.push(w); presi++;
    }
    return presi || no.length ? no : [f("In «%@» non ci sono PDF o foto.", nome)];
  } catch { return [...no, f("«%@» non si apre: forse è rovinato.", nome)]; }
}
/** Mai oltre la misura dichiarata: uno ZIP può gonfiarsi senza fine. */
async function sciogli(b, largo) {
  const out = new Uint8Array(largo), r = new Blob([b]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader(); let n = 0;
  for (;;) { const { done, value } = await r.read(); if (done) return n === largo ? out : null; if (n + value.length > largo) { r.cancel(); return null; } out.set(value, n); n += value.length; }
}

/** Il richiamo nelle pagine: c'è qualcosa a metà, e si riprende da lì (DocsWaiting). */
export const quantiInAttesa = (area) => (get("labs.queue.list", { area }) ?? []).filter((d) => d.state !== "done").length;
export const InAttesa = ({ area, riprendi }) => { const n = quantiInAttesa(area); return n > 0 && html`<div class="in-attesa"><span>${n === 1 ? s("Hai 1 documento in attesa.") : f("Hai %lld documenti in attesa.", n)}</span><${Tasto} onClick=${riprendi} aria-label=${s("Riprendi l’importazione")}>Riprendi<//></div>`; };
