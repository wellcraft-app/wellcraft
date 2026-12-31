// Il documento degli esami e il CSV (LabExport in mac/App/MacLabs.swift). Il PDF si scrive qui, senza librerie: pagine A4, testo vero, caratteri di base.
// I referti originali vanno in coda: le foto come immagini, i PDF con le loro pagine così come sono.
import { leggi, sistema, nellApp } from "../nucleo.js";
import { s, f, locale } from "../lingua.js";
import { oggi } from "../formati.js";
import { scalaEsami, valoreEsame, unitaScritta, scrittoIntero } from "./salute-esami.js";
import { giorno, lunga, unisci, SALUTE, fileQui } from "./salute-comune.js";
import { byte, inBase64 } from "./documenti-coda.js";

const L = 595, A = 842, M = 44, RIGA = 19;
const numerico = (r) => r.sign == null && r.value != null;

export function csv(voci) {
  const cella = (t) => { t = String(t ?? ""); const rischia = /^[=+\-@\t\r]/.test(t) && Number.isNaN(Number(t.replace(",", "."))); return `"${((rischia ? "'" : "") + t).replace(/"/g, '""')}"`; };
  return [["Esame", "Data", "Valore", "Unità", "Laboratorio", "Referto", "Nota"].map((t) => s(t)), ...voci.flatMap((x) => x.rows.map((r) => [x.name, r.date, r.value_text, r.unit, r.lab, r.document_title, r.note]))].map((r) => r.map(cella).join(";")).join("\r\n") + "\r\n";
}
/** Vero se è salvato, `false` se la persona ha chiuso la finestra, altrimenti il motivo. */
export async function esporta(tipo, voci, x) {
  const nome = `${s("Esami del sangue")} ${oggi()}.${tipo}`; let dati;
  try { dati = tipo === "csv" ? { testo: csv(voci) } : { base64: inBase64(await pdf(voci, x)) }; } catch (e) { console.warn(e); return "Non riesco a creare il PDF."; }
  const r = await sistema("salva_file", { nome, ...dati }); if (!r.ok) return r.error?.code === "solo_app" ? r.error.message : "Non riesco a salvare il file in quella cartella."; if (!r.data) return false;
  if (tipo === "pdf") await leggi("health.access_log.add", { event: "pdf_exported", what: "Esami del sangue", detail: "PDF creato" });
  return true;
}

// ── Testo: i caratteri di base di ogni lettore PDF. Ciò che non hanno si scrive con i segni che ci sono.
const CP = { "€": 128, "‚": 130, "„": 132, "…": 133, "†": 134, "‰": 137, "‹": 139, "‘": 145, "’": 146, "“": 147, "”": 148, "•": 149, "–": 150, "—": 151, "™": 153, "›": 155, "Œ": 140, "œ": 156, "Š": 138, "š": 154, "Ž": 142, "ž": 158, "Ÿ": 159 };
const ALTRI = { "⁻": "^-", "μ": "µ", "−": "-", "≤": "<=", "≥": ">=", "⁰": "^0", "⁴": "^4", "⁵": "^5", "⁶": "^6", "⁹": "^9", "\u00a0": " ", "\u202f": " " };
const codici = (t) => [...String(t)].map((c) => ALTRI[c] ?? c).join("").normalize("NFC").replace(/[^\u0000-\u00ff]/gu, (c) => (CP[c] ? String.fromCharCode(CP[c]) : c.normalize("NFD")[0] <= "\u00ff" ? c.normalize("NFD")[0] : "?"));
const stringa = (t) => "(" + codici(t).replace(/[\\()]/g, "\\$&").replace(/[\r\n]/g, " ") + ")";
let tela; const largo = (t, corpo, forte) => { tela ??= document.createElement("canvas").getContext("2d"); tela.font = `${forte ? "bold " : ""}${corpo * 10}px Arial, Helvetica, sans-serif`; return tela.measureText(t).width / 10; };
const taglia = (t, w, corpo, forte) => { t = String(t ?? ""); if (largo(t, corpo, forte) <= w) return t; while (t && largo(t + "…", corpo, forte) > w) t = t.slice(0, -1); return t + "…"; };
const aCapo = (t, w, corpo) => { const out = [""]; for (const p of String(t).split(/\s+/)) { const q = out.at(-1) ? out.at(-1) + " " + p : p; if (largo(q, corpo) <= w || !out.at(-1)) out[out.length - 1] = q; else out.push(p); } return out; };
const num = (v) => +v.toFixed(2);
/** Un foglio: coordinate dall'alto, come si disegna sullo schermo. */
class Foglio {
  op = [];
  testo(t, x, y, corpo = 10.5, { forte, grigio = 0, destra } = {}) { const w = destra ? largo(t, corpo, forte) : 0; this.op.push(`BT ${grigio} g /${forte ? "F2" : "F1"} ${corpo} Tf ${num(x - w)} ${num(A - y)} Td ${stringa(t)} Tj ET`); }
  filo(x1, y1, x2, y2, spesso = 0.5, grigio = 0.88) { this.op.push(`${grigio} G ${spesso} w ${num(x1)} ${num(A - y1)} m ${num(x2)} ${num(A - y2)} l S`); }
  linea(p, spesso = 1.6) { if (p.length > 1) this.op.push(`0 G ${spesso} w 1 J 1 j ` + p.map(([x, y], i) => `${num(x)} ${num(A - y)} ${i ? "l" : "m"}`).join(" ") + " S"); }
  punto(x, y, r = 2.4) { const k = r * 0.5523, Y = A - y, c = (...a) => a.map(num).join(" ") + " c "; this.op.push(`0 g ${num(x + r)} ${num(Y)} m ` + c(x + r, Y + k, x + k, Y + r, x, Y + r) + c(x - k, Y + r, x - r, Y + k, x - r, Y) + c(x - r, Y - k, x - k, Y - r, x, Y - r) + c(x + k, Y - r, x + r, Y - k, x + r, Y) + "f"); }
}
const inTesta = (grafico, fuori) => 26 + 20 + 22 + (grafico ? 138 : 0) + (fuori ? 30 : 0);
/** Come si dividono gli esami sulle pagine: uno va a capo solo se non ci sta; una tabella lunga continua con la sua intestazione. */
export function impagina(voci) {
  const posto = A - M * 2 - 24, pagine = [[]]; let resta = posto - 92;
  for (const x of voci) {
    let righe = [...x.rows].reverse(), prima = true;
    while (righe.length) {
      const grafico = prima && x.rows.some(numerico), fuori = prima && x.rows.some((r) => !numerico(r)), testa = inTesta(grafico, fuori);
      if (resta < testa + RIGA * Math.min(3, righe.length)) { pagine.push([]); resta = posto; continue; }
      const q = Math.min(righe.length, Math.max(1, Math.floor((resta - testa) / RIGA)));
      pagine.at(-1).push({ x, righe: righe.slice(0, q), grafico, fuori, continua: !prima }); resta -= testa + RIGA * q; righe = righe.slice(q); prima = false;
    }
  }
  return pagine.filter((p) => p.length);
}
function disegnaGrafico(g, x, y0) {
  const r = x.rows, num0 = r.filter(numerico), [min, max] = scalaEsami(num0.map((q) => q.value)), scrive = new Intl.NumberFormat(locale, { maximumFractionDigits: 2 }), tacche = [min, (min + max) / 2, max].map((v) => [v, scrive.format(v)]), destra = L - M, sinistra = M + Math.max(...tacche.map(([, t]) => largo(t, 8.5))) + 8, su = y0 + 6, giu = y0 + 112;
  const Y = (v) => giu - ((v - min) / (max - min || 1)) * (giu - su), t = (d) => new Date(d + "T12:00").getTime(), a = t(num0[0].date), b = t(num0.at(-1).date), X = (d) => (a === b ? (sinistra + destra) / 2 : sinistra + 6 + ((t(d) - a) / (b - a)) * (destra - sinistra - 12));
  for (const [v, testo] of tacche) { g.filo(sinistra, Y(v), destra, Y(v)); g.testo(testo, sinistra - 6, Y(v) + 3, 8.5, { grigio: 0.45, destra: true }); }
  let giro = []; for (const q of r) { if (numerico(q)) giro.push([X(q.date), Y(q.value)]); else { g.linea(giro); giro = []; } } g.linea(giro); for (const q of num0) g.punto(X(q.date), Y(q.value));
  const primo = lunga(num0[0].date);
  if (a === b) return g.testo(primo, X(num0[0].date) - largo(primo, 8.5) / 2, y0 + 126, 8.5, { grigio: 0.45 });
  g.testo(primo, sinistra, y0 + 126, 8.5, { grigio: 0.45 }); g.testo(lunga(num0.at(-1).date), destra, y0 + 126, 8.5, { grigio: 0.45, destra: true });
}
function disegnaPagina(blocchi, i, di, x, periodo) {
  const g = new Foglio(); let y = M;
  if (!i) {
    g.testo(s("Esami del sangue nel tempo"), M, y + 18, 20, { forte: true }); y += 30;
    g.testo(taglia(unisci(x.nome.trim(), f("dal %@ al %@", lunga(periodo[0]), lunga(periodo[1])), f("creato il %@", lunga(oggi()))), L - M * 2, 11), M, y + 10, 11); y += 20;
    aCapo(s("Valori trascritti dalla persona, come scritti sui referti. Nessuna interpretazione. Gli intervalli di riferimento sono nei referti originali."), L - M * 2, 10).forEach((t, k) => g.testo(t, M, y + 9 + k * 13, 10, { grigio: 0.35 })); y = M + 92;
  }
  for (const b of blocchi) {
    const u = unitaScritta(b.x.unit); g.testo(taglia(b.x.name + (u ? ` (${u})` : "") + (b.continua ? " · " + s("continua") : ""), L - M * 2, 13, true), M, y + 15, 13, { forte: true }); y += 26;
    if (b.grafico) { disegnaGrafico(g, b.x, y); y += 138; }
    if (b.fuori) { g.testo(taglia(f("Non nel grafico: %@", b.x.rows.filter((r) => !numerico(r)).map((r) => `${valoreEsame(r)} (${giorno(r.date)})`).join(", ")), L - M * 2, 10), M, y + 12, 10, { grigio: 0.35 }); y += 30; }
    const colonne = (a, v, c, testa) => { const o = testa ? { grigio: 0.4 } : {}; g.testo(taglia(a, 124, 10.5), M, y + 13, 10.5, o); g.testo(taglia(v, 124, 10.5, !testa), M + 130, y + 13, 10.5, { ...o, forte: !testa }); g.testo(taglia(c, L - M * 2 - 260, 10.5), M + 260, y + 13, 10.5, o); };
    colonne(s("Data"), s("Valore"), s("Laboratorio"), true); y += 20;
    for (const r of b.righe) { g.filo(M, y, L - M, y); colonne(lunga(r.date), scrittoIntero(r), r.lab ?? ""); y += RIGA; }
    y += 22;
  }
  g.testo("WellCraft", M, A - M + 4, 9, { grigio: 0.45 }); g.testo(f("Pagina %lld di %lld", i + 1, di), L - M, A - M + 4, 9, { grigio: 0.45, destra: true });
  return g.op.join("\n");
}

// ── Scrivere il file. Tutto in testo a un byte per carattere, poi si misura e si chiude.
const inTesto = (b) => { let t = ""; for (let i = 0; i < b.length; i += 32768) t += String.fromCharCode(...b.subarray(i, i + 32768)); return t; };
export async function pdf(voci, x) {
  const date = voci.flatMap((v) => v.rows.map((r) => r.date)).sort(), pagine = impagina(voci), oggetti = [null, null, null, null, null], figli = [], nuovo = (t) => oggetti.push(t) - 1;   // 1 catalogo, 2 pagine, 3 e 4 caratteri
  oggetti[3] = "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>"; oggetti[4] = "<</Type/Font/Subtype/Type1/BaseFont/Helvetica-Bold/Encoding/WinAnsiEncoding>>";
  const flusso = (t, che = "") => nuovo(`<<${che}/Length ${t.length}>>stream\n${t}\nendstream`), pagina = (contenuto, risorse) => figli.push({ id: nuovo(`<</Type/Page/Parent 2 0 R/MediaBox[0 0 ${L} ${A}]/Resources<<${risorse}>>/Contents ${contenuto} 0 R>>`), quante: 1 });
  pagine.forEach((p, i) => pagina(flusso(disegnaPagina(p, i, pagine.length, x, x.periodo ?? [date[0], date.at(-1)])), "/Font<</F1 3 0 R/F2 4 0 R>>"));
  if (x.originali) for (const q of await originali(voci)) {
    if (q.pdf) figli.push(await accoda(q.pdf, oggetti));
    else { const k = Math.min((L - 40) / q.w, (A - 40) / q.h), w = q.w * k, h = q.h * k, im = flusso(inTesto(q.jpeg), `/Type/XObject/Subtype/Image/Width ${q.w}/Height ${q.h}/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode`); pagina(flusso(`q ${num(w)} 0 0 ${num(h)} ${num((L - w) / 2)} ${num((A - h) / 2)} cm /I Do Q`), `/XObject<</I ${im} 0 R>>`); }
  }
  oggetti[1] = "<</Type/Catalog/Pages 2 0 R>>"; oggetti[2] = `<</Type/Pages/Kids[${figli.map((k) => k.id + " 0 R").join(" ")}]/Count ${figli.reduce((a, k) => a + k.quante, 0)}>>`; const info = nuovo(`<</Title ${stringa(s("Esami del sangue"))}>>`);
  const pezzi = ["%PDF-1.7\n%\xe2\xe3\xcf\xd3\n"], posti = []; let lungo = pezzi[0].length; const metti = (t) => { pezzi.push(t); lungo += t.length; };
  oggetti.forEach((o, i) => { if (!i || o == null) return; posti[i] = lungo; metti(`${i} 0 obj\n${o}\nendobj\n`); });
  const inizio = lungo; metti(`xref\n0 ${oggetti.length}\n0000000000 65535 f \n`); for (let i = 1; i < oggetti.length; i++) metti(posti[i] === undefined ? "0000000000 65535 f \n" : String(posti[i]).padStart(10, "0") + " 00000 n \n");
  metti(`trailer\n<</Size ${oggetti.length}/Root 1 0 R/Info ${info} 0 R>>\nstartxref\n${inizio}\n%%EOF\n`);
  const b = new Uint8Array(lungo); let k = 0; for (const p of pezzi) for (let i = 0; i < p.length; i++) b[k++] = p.charCodeAt(i) & 255; return b;
}
/** I referti dei valori scelti, dal più vecchio, solo se il file è su questo computer. */
async function originali(voci) {
  const id = [...new Set(voci.flatMap((v) => v.rows.map((r) => r.document_id)).filter(Boolean))], d = (await Promise.all(id.map((q) => leggi("health.documents.get", { id: q })))).filter((q) => q?.file_path && fileQui(q.file_path)).sort((a, b) => (a.date < b.date ? -1 : 1)), out = [];
  for (const q of nellApp ? d : []) {
    const r = await sistema("leggi_documento", { cartella: SALUTE, file: q.file_path }); if (!r.ok) throw new Error("leggi_documento"); const b = byte(r.data);
    if (q.file_type === "pdf" || /\.pdf$/i.test(q.file_path)) { out.push({ pdf: b }); continue; }
    const u = URL.createObjectURL(new Blob([b])); try { const i = new Image(); await new Promise((si, no) => { i.onload = si; i.onerror = no; i.src = u; }); const c = document.createElement("canvas"); c.width = i.naturalWidth; c.height = i.naturalHeight; const p = c.getContext("2d"); p.fillStyle = "white"; p.fillRect(0, 0, c.width, c.height); p.drawImage(i, 0, 0); out.push({ w: c.width, h: c.height, jpeg: new Uint8Array(await (await new Promise((si) => c.toBlob(si, "image/jpeg", 0.92))).arrayBuffer()) }); } finally { URL.revokeObjectURL(u); }
  }
  return out;
}

// ── Mettere in coda un PDF altrui: si copiano i suoi oggetti con numeri nuovi e si aggancia il suo albero delle pagine al nostro.
const sgonfia = async (t) => { const b = Uint8Array.from(t, (c) => c.charCodeAt(0)), r = new Blob([b]).stream().pipeThrough(new DecompressionStream("deflate")).getReader(), out = []; for (;;) { try { const { done, value } = await r.read(); if (done) break; out.push(inTesto(value)); } catch { break; } } return out.join(""); };
/** Rinumera i riferimenti, saltando i testi fra parentesi. */
const rinumera = (t, salto) => t.replace(/\((?:\\[\s\S]|[^\\()]|\((?:\\[\s\S]|[^\\()])*\))*\)|(\d+)\s+\d+\s+R\b/g, (m, q) => (q ? `${+q + salto} 0 R` : m));
export async function accoda(b, oggetti) {
  const t = inTesto(b), suoi = new Map(), re = /(?:^|\s)(\d+)\s+(\d+)\s+obj\b/g; let m, radice = null;
  if (/\/Encrypt\s+\d+\s+\d+\s+R/.test(t)) throw new Error("PDF protetto");
  const lunghezza = (d) => { const q = d.match(/\/Length\s+(\d+)(\s+\d+\s+R)?/); if (!q) return null; if (!q[2]) return +q[1]; const o = t.match(new RegExp(`(?:^|\\s)${q[1]}\\s+\\d+\\s+obj\\s+(\\d+)`)); return o ? +o[1] : null; };
  while ((m = re.exec(t))) {
    const da = m.index + m[0].length, fine = t.indexOf("endobj", da), pezzo = t.slice(da, fine < 0 ? undefined : fine), fl = pezzo.match(/>>\s*stream\r?\n/);
    if (!fl) { suoi.set(+m[1], { testa: pezzo.trim() }); if (fine > 0) re.lastIndex = fine + 6; continue; }
    const testa = pezzo.slice(0, fl.index + 2).trim(), inizio = da + fl.index + fl[0].length; let n = lunghezza(testa);
    if (n == null || !/^\s*endstream/.test(t.slice(inizio + n, inizio + n + 20))) { n = t.indexOf("endstream", inizio) - inizio; if (n < 0) throw new Error("PDF rovinato"); }
    suoi.set(+m[1], { testa, corpo: t.slice(inizio, inizio + n) }); re.lastIndex = inizio + n;
  }
  for (const o of [...suoi.values()]) {
    if (/\/Type\s*\/XRef\b/.test(o.testa)) { const q = o.testa.match(/\/Root\s+(\d+)/); if (q) radice = +q[1]; continue; }
    if (o.corpo === undefined || !/\/Type\s*\/ObjStm\b/.test(o.testa)) continue;
    const d = /FlateDecode/.test(o.testa) ? await sgonfia(o.corpo) : o.corpo, primo = +o.testa.match(/\/First\s+(\d+)/)[1], n = d.slice(0, primo).trim().split(/\s+/).map(Number);
    for (let i = 0; i + 1 < n.length; i += 2) if (!suoi.has(n[i])) suoi.set(n[i], { testa: d.slice(primo + n[i + 1], i + 3 < n.length ? primo + n[i + 3] : undefined).trim() });
  }
  for (const q of t.matchAll(/trailer[\s\S]*?\/Root\s+(\d+)/g)) radice = +q[1];
  if (radice == null) for (const [k, o] of suoi) if (/\/Type\s*\/Catalog\b/.test(o.testa)) radice = k;
  const albero = +(suoi.get(radice)?.testa.match(/\/Pages\s+(\d+)/)?.[1] ?? NaN), cima = suoi.get(albero), quante = +(cima?.testa.match(/\/Count\s+(\d+)/)?.[1] ?? 0); if (!quante) throw new Error("PDF senza pagine");
  const salto = oggetti.length;
  for (const [k, o] of suoi) {
    if (/\/Type\s*\/(XRef|ObjStm)\b/.test(o.testa)) continue; let testa = rinumera(o.testa, salto);
    if (k === albero) testa = testa.replace(/\/Parent\s+\d+\s+0\s+R/, "").replace(/>>\s*$/, "/Parent 2 0 R>>");
    if (o.corpo !== undefined) testa = testa.replace(/\/Length\s+\d+(\s+\d+\s+R)?/, `/Length ${o.corpo.length}`);
    oggetti[k + salto] = o.corpo === undefined ? testa : `${testa}stream\n${o.corpo}\nendstream`;
  }
  return { id: albero + salto, quante };
}
