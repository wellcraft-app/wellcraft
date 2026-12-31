// Documenti in arrivo, tanti insieme (mac/App/DocQueue.swift): la stessa coda per Allenamento, Nutrizione e Salute.
// L'originale non si tocca: WellCraft ne tiene una copia. La lettura con la propria IA, solo per Allenamento e Nutrizione, sta in documenti-ia.js.
import { html } from "../terze/preact-htm.js";
import { get, leggi, scrivi, prova, sistema, notifica, aggiorna } from "../nucleo.js";
import { s, f } from "../lingua.js";
import { oggi, dueCifre } from "../formati.js";
import { Tasto } from "../componenti.js";
import { SALUTE, AREA, ESTENSIONI, estensione, senzaEstensione } from "./salute-comune.js";

export const cartella = (area) => (area === "health" ? SALUTE : AREA);
export const LIMITE = 40 * 1024 * 1024;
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
const blocchi = {}, stato = { rifiutati: [], prende: false };
export const coda = {
  /** Il documento che la tua IA sta leggendo adesso, e come fermarla (documenti-ia.js). */
  legge: null, ferma: () => {},
  adesso: async (area) => (await leggi("labs.queue.list", { area, batch: blocchi[area] ?? "" })) ?? [],
  get rifiutati() { return stato.rifiutati; }, get prende() { return stato.prende; },
  elenco: (area) => get("labs.queue.list", { area, batch: blocchi[area] ?? "" }) ?? [],
  /** Chi ha chiuso il programma a metà lettura riparte da lì: quei documenti tornano da leggere. */
  async riprendi(area) { for (const d of (await leggi("labs.queue.list", { area, batch: blocchi[area] ?? "" })) ?? []) if (d.state === "reading" && d.id !== this.legge) await scrivi("labs.queue.set", { id: d.id, state: "new" }); },
  async prendi(file, area) {
    if (stato.prende || !file.length) return;
    stato.prende = true; notifica(); const no = [];
    try { for (const x of file) { if (estensione(x.nome) === "zip") no.push(...(await apriZip(x, area))); else { const w = await uno(x, area); if (w) no.push(w); } } }
    finally { stato.rifiutati = no; stato.prende = false; aggiorna(); notifica(); }
  },
  controlla: (id) => scrivi("labs.queue.check", { id }),
  async togli(id, area) { if (id === this.legge) return; const r = await scrivi("labs.queue.drop", { id }); if (r) await via([r.file_path], area); },
  /** Che cosa uscirebbe annullando, senza toccare niente. */
  async conto(area) { const t = { docs: 0, values: 0, kept: 0 }; for (const b of new Set(this.elenco(area).map((d) => d.batch))) { const r = await prova("labs.queue.undo", { batch: b, preview: true }); if (r.ok) for (const k in t) t[k] += r.data[k] ?? 0; } return t; },
  async annulla(area) { this.ferma(); for (const b of new Set(this.elenco(area).map((d) => d.batch))) { const r = await scrivi("labs.queue.undo", { batch: b }); if (r) await via(r.files ?? [], area); } this.finito(area); },
  finito(area) { delete blocchi[area]; stato.rifiutati = []; notifica(); },
};
const via = (file, area) => { const l = file.filter(Boolean).map((x) => `${cartella(area)}/${x}`); return l.length ? sistema("togli_file", { files: l }) : null; };
const byte = (b64) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const inBase64 = (b) => { let t = ""; for (let i = 0; i < b.length; i += 32768) t += String.fromCharCode(...b.subarray(i, i + 32768)); return btoa(t); };
export { byte, inBase64 };
/** Il contenuto deve essere quello che il nome promette. */
const mostrabile = (b) => new Promise((si) => { const u = URL.createObjectURL(new Blob([b])), i = new Image(); i.onload = () => { URL.revokeObjectURL(u); si(true); }; i.onerror = () => { URL.revokeObjectURL(u); si(false); }; i.src = u; });
const VERE = [[0xff, 0xd8], [0x89, 0x50], [0x47, 0x49], [0x42, 0x4d], [0x49, 0x49], [0x4d, 0x4d]];
/** HEIC e TIFF non si aprono nella pagina: per loro si guarda come comincia il file. */
const immagine = async (b) => (await mostrabile(b)) || (["heic", "heix", "mif1", "msf1", "hevc"].includes(String.fromCharCode(...b.subarray(8, 12))) || VERE.slice(4).some((v) => v.every((x, i) => b[i] === x)));
async function uno(x, area, contenuto) {
  const g = genere(x.nome, area), nome = x.nome; if (!g) return f("«%@» non è un PDF o una foto.", nome);
  if ((contenuto?.length ?? x.byte ?? 0) > LIMITE) return f("«%@» è troppo grande: il limite è 40 MB.", nome);
  let b = contenuto; if (!b) { const r = await sistema("leggi_dati", { percorso: x.percorso }); if (!r.ok) return f("«%@» non si apre.", nome); b = byte(r.data); }
  if (!b.length) return f("«%@» è vuoto.", nome);
  const vero = g === "pdf" ? String.fromCharCode(...b.subarray(0, 1024)).includes("%PDF") : g === "image" ? await immagine(b) : !b.includes(0);
  if (!vero) return f("«%@» non si apre: il contenuto non è quello che dice il nome.", nome);
  const digest = [...new Uint8Array(await crypto.subtle.digest("SHA-256", b))].map((q) => q.toString(16).padStart(2, "0")).join(""), gemello = await prova("labs.queue.twin", { area, digest });
  if (gemello.ok && gemello.data?.title) return f("«%@» c'è già: è «%@».", nome, gemello.data.title);
  const r = await sistema("aggiungi_documento", contenuto ? { cartella: cartella(area), nome, base64: inBase64(b) } : { cartella: cartella(area), percorso: x.percorso }); if (!r.ok) return f("Non riesco a salvare «%@».", nome);
  const letto = g === "pdf" ? await sistema("testo_pdf", { cartella: cartella(area), file: r.data.file }) : null, testo = g === "text" ? new TextDecoder().decode(b) : letto?.ok ? letto.data : "", d = trovaData(testo.slice(0, 20000)), k = area === "health" && tipoDa(nome + " " + testo.slice(0, 3000));
  const messo = await prova("labs.queue.add", { area, batch: (blocchi[area] ??= crypto.randomUUID()), original: nome, title: titoloDa(nome), file_path: r.data.file, file_type: r.data.tipo ?? g, digest, device: "Windows", ...(d && { date: d }), ...(k && { kind: k }) });
  if (!messo.ok) { await via([r.data.file], area); return f("Non riesco a salvare «%@».", nome); }
  aggiorna(); return null;
}

// ── ZIP: si leggono solo i nomi e i contenuti che servono (mac/App/ZipReader.swift).
const MOLTI = 500, TANTO = 400 * 1024 * 1024;
async function apriZip(x, area) {
  const nome = x.nome, no = [], r = (x.byte ?? 0) > TANTO ? null : await sistema("leggi_dati", { percorso: x.percorso });
  if (!r) return [f("«%@» è troppo grande.", nome)]; if (!r.ok) return [f("«%@» non si apre.", nome)];
  try {
    const b = byte(r.data), v = new DataView(b.buffer); let p = b.length - 22; while (p >= 0 && v.getUint32(p, true) !== 0x06054b50) p--; if (p < 0) throw 0;
    const voci = v.getUint16(p + 10, true); let q = v.getUint32(p + 16, true), presi = 0, tot = 0;
    const l = []; for (let i = 0; i < voci; i++) {
      if (v.getUint32(q, true) !== 0x02014b50) throw 0;
      const n = v.getUint16(q + 28, true), intero = new TextDecoder().decode(b.subarray(q + 46, q + 46 + n)), corto = intero.split(/[/\\]/).at(-1);
      if (corto && !corto.startsWith(".") && !intero.startsWith("__MACOSX") && genere(corto, area)) l.push({ corto, chiuso: v.getUint16(q + 8, true) & 1, come: v.getUint16(q + 10, true), stretto: v.getUint32(q + 20, true), largo: v.getUint32(q + 24, true), da: v.getUint32(q + 42, true) });
      q += 46 + n + v.getUint16(q + 30, true) + v.getUint16(q + 32, true);
    }
    if (l.length > MOLTI) return [f("«%@» contiene troppi file: al massimo %lld.", nome, MOLTI)];
    if (l.some((e) => e.chiuso)) return [f("«%@» è protetto da una password: aprilo tu e trascina i file.", nome)];
    for (const e of l) {
      tot += e.largo; if (tot > TANTO) return [...no, f("«%@» è troppo grande.", nome)];
      if (e.largo > LIMITE) { no.push(f("«%@» è troppo grande: il limite è 40 MB.", e.corto)); presi++; continue; }
      const da = e.da + 30 + v.getUint16(e.da + 26, true) + v.getUint16(e.da + 28, true), grezzo = b.subarray(da, da + e.stretto); let c;
      try { c = e.come === 0 ? grezzo : e.come === 8 ? await sciogli(grezzo, e.largo) : null; if (!c || c.length !== e.largo) throw 0; } catch { no.push(f("«%@», dentro lo ZIP, è rovinato.", e.corto)); presi++; continue; }
      const w = await uno({ nome: e.corto }, area, c); if (w) no.push(w); presi++;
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
