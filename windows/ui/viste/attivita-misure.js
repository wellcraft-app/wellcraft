// Misure del corpo (MacBodyMeasuresView in mac/App/MacTraining.swift), con le foto dei progressi (MacPhotos.swift) e, se Salute è accesa, la composizione corporea (BodyFromHealth in MacRecords.swift).
import { html, useEffect, useRef, useState } from "../terze/preact-htm.js";
import { get, scrivi, prova, sistema, nellApp, accesa, mostraErrore } from "../nucleo.js";
import { ritorno } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, dataAnno, dataBreve, formatta, n, numero, dubbio } from "../formati.js";
import { Menu, Data, Tasto, Icona, Scheda, Apribile } from "../componenti.js";
import { apertura } from "../apertura.js";
import { elimina } from "../annulla.js";
import { Presenza } from "../movimento.js";
import { Grafico, punti, stessaUnita } from "../grafico.js";
import { GraficiCorpo, inRiga } from "./salute-registri.js";
import { Chiarisci } from "./salute-moduli.js";
import { Cerchio } from "./pesistica-comune.js";
import { PaginaPiena, TabellaScelta } from "./attivita-tabella.js";

const MISURE = [["weight", "Peso", "kg"], ["waist", "Vita", "cm"], ["chest", "Torace", "cm"], ["hips", "Fianchi", "cm"], ["arm", "Braccio", "cm"], ["thigh", "Coscia", "cm"], ["body_fat", "Grasso corporeo", "%"]];
const nome = (k) => s(MISURE.find((x) => x[0] === k)?.[1] ?? k);
const COLONNE = [{ id: "data", titolo: "Data", peso: 110, testo: (r) => dataAnno(r.date) }, { id: "misura", titolo: "Misura", peso: 120, testo: (r) => nome(r.kind) }, { id: "valore", titolo: "Valore", peso: 90, testo: (r) => n(r.value, 2) }, { id: "unita", titolo: "Unità", peso: 60, testo: (r) => r.unit }, { id: "fonte", titolo: "Fonte", peso: 90, sub: true, testo: (r) => (r.source === "manual" ? s("A mano") : r.source) }];

export function Misure() {
  const letta = get("training.body.list"), tutte = letta ?? [], [quale, setQuale] = useState("weight"), [giorno, setData] = useState(null), data = giorno ?? oggi(), [testo, setTesto] = useState(""), [scelte, setScelte] = useState(new Set()), [chiede, setChiede] = useState(false), d = useRef();
  const unita = MISURE.find((x) => x[0] === quale)[2], v = numero(testo, undefined, 3), incerta = !!dubbio(testo), buona = !incerta && v > 0 && !(quale === "body_fat" && v > 100), puo = buona && data && data <= oggi(), { righe, unita: scritta, miste } = stessaUnita(tutte.filter((x) => x.kind === quale).reverse()), p = punti(righe, { valore: "value" });
  const aggiungi = async () => { if (puo && (await scrivi("training.body.save", { date: data, kind: quale, value: v, unit: unita }))) setTesto((t) => (t === testo ? "" : t)); };
  const scegli = (id, piu) => { setChiede(false); setScelte((o) => { if (!piu) return new Set([id]); const q = new Set(o); if (q.has(id)) q.delete(id); else q.add(id); return q; }); };
  const togli = async () => { setChiede(false); for (const id of scelte) if (!(await scrivi("training.body.delete", { id }))) break; setScelte(new Set()); };
  useEffect(() => { if (chiede) d.current?.querySelector("button")?.focus(); }, [chiede]);
  const domanda = f("Eliminare %@?", scelte.size === 1 ? s("la misura") : f("%lld misure", scelte.size));
  return html`<${PaginaPiena} titolo="Misure del corpo" indietro=${ritorno("trainMeasures")}><section class="pagina-misure">
    <form class="nuova-misura" onSubmit=${(e) => { e.preventDefault(); aggiungi(); }}><${Menu} valore=${quale} cambia=${setQuale} voci=${MISURE} aria-label=${s("Misura")} /><${Data} valore=${data} cambia=${setData} max=${oggi()} aria-label=${s("Data")} /><input type="text" inputmode="decimal" class="destra" placeholder=${s("Valore")} aria-label=${`${s("Valore")} (${unita})`} aria-invalid=${testo.trim() !== "" && !buona && !incerta ? "true" : null} value=${testo} onInput=${(e) => setTesto(e.currentTarget.value)} /><span class="sub">${unita}</span><${Tasto} disabled=${!puo} onClick=${aggiungi}>Aggiungi<//><span class="spazio" />
      <${Tasto} pericolo disabled=${!scelte.size} onClick=${() => setChiede(true)}><${Icona} nome="trash" lato=${17} />${s("Elimina")}<//></form>${incerta && html`<div class="misura-incerta"><${Chiarisci} testo=${testo} cambia=${setTesto} /></div>`}
    <${Presenza} su=${chiede} tipo="pop" classe="chiede-misure"><div role="alertdialog" aria-label=${domanda} ref=${d} onKeyDown=${(e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); setChiede(false); } }}><b>${domanda}</b><${Tasto} onClick=${() => setChiede(false)}>Annulla<//><${Tasto} pericolo onClick=${togli}>Elimina<//></div><//>
    ${p.length > 1 && html`<div class="grafico-misura"><${Grafico} key=${quale} punti=${p} nome=${nome(quale)} unita=${scritta} cifre=${2} alto=${170} /></div>`}${p.length > 1 && miste && html`<small class="nota-unita">${f("Nel grafico solo le misure in %@.", scritta)}</small>`}
    <${Foto} />${accesa("areas.health") && html`<${DaSalute} />`}
    <${TabellaScelta} nome="Misure del corpo" piu righe=${tutte} colonne=${COLONNE} scelte=${scelte} scegli=${scegli} destro=${(id) => { if (!scelte.has(id)) setScelte(new Set([id])); setChiede(true); }} vuota=${letta && html`<${Cerchio} icona="ruler" titolo="Nessuna misura">Peso e misure del corpo registrati compaiono qui.<//>`} /></section><//>`;
}

// ── Foto dei progressi: i file stanno accanto all'archivio, nella cartella «Foto»; nel nucleo solo la data e il percorso relativo.
const FOTO = ["jpg", "jpeg", "png", "webp", "heic"], lette = new Map();
function useFoto(percorso) {
  const [x, set] = useState(lette.get(percorso) ?? null), tipo = percorso.split(".").pop().toLowerCase();
  useEffect(() => { if (x || !nellApp) return; let vivo = true; sistema("leggi_documento", { cartella: "Foto", file: percorso }).then((r) => { if (!r.ok) return; const u = `data:image/${{ png: "png", webp: "webp" }[tipo] ?? "jpeg"};base64,${r.data}`; lette.set(percorso, u); if (vivo) set(u); }); return () => { vivo = false; }; }, [percorso]);
  return x;
}
const Figura = ({ p, grande }) => { const x = useFoto(p.path); return x ? html`<img src=${x} alt=${grande ? f("Foto del %@", dataAnno(p.date)) : ""} />` : html`<${Icona} nome="photo" lato=${grande ? 40 : 22} />`; };
function Foto() {
  const foto = get("training.photos.list") ?? [], [aperta, setAperta] = useState(null), chiudi = () => setAperta(null);
  const aggiungi = async () => {
    const r = await sistema("scegli_file", { titolo: s("Aggiungi una foto…"), estensioni: FOTO, multiplo: false }); if (!r.ok) return mostraErrore(r.error); const [x] = r.data ?? []; if (!x) return;
    const c = await sistema("aggiungi_documento", { cartella: "Foto", percorso: x.percorso }); if (!c.ok) return mostraErrore({ ...c.error, message: f("La foto non si può leggere: %@", c.error.message) });
    const k = await prova("training.photos.add", { date: oggi(), path: "Foto/" + c.data.file }); if (!k.ok) { sistema("togli_file", { files: ["Foto/" + c.data.file] }); mostraErrore(k.error); }
  };
  const pannello = (p) => html`<div class="foto-aperta"><div><${Figura} p=${p} grande /></div><p>${formatta(p.date, { weekday: "long", day: "numeric", month: "long" }).replace(",", "")}</p><footer><${Tasto} pericolo onClick=${async () => (await elimina("training.photos.delete", { id: p.id }, f("Foto del %@", dataAnno(p.date)))) && chiudi()}>Elimina<//><span class="spazio" /><${Tasto} onClick=${async () => { const r = await sistema("apri_documento", { cartella: "Foto", file: p.path }); if (!r.ok) mostraErrore(r.error); }}>${s("Apri")}<//><${Tasto} onClick=${chiudi}>Chiudi<//></footer></div>`;
  return html`<${Apribile} sotto aperto=${aperta} titolo="Foto dei progressi" chiudi=${chiudi} pannello=${pannello}><section class="foto-progressi"><header><h3>${s("Foto dei progressi")}</h3><small>${foto.length}</small><span class="spazio" /><${Tasto} onClick=${aggiungi}><${Icona} nome="photo-piu" lato=${20} />${s("Aggiungi una foto…")}<//></header>
    ${foto.length ? html`<ul>${foto.map((p) => html`<li key=${p.id}><button type="button" aria-label=${f("Foto del %@", dataAnno(p.date))} onClick=${() => apertura.lascia(() => setAperta(p))}><${Figura} p=${p} /></button><small>${dataAnno(p.date)}</small></li>`)}</ul>` : html`<small>${s("Nessuna foto. Restano su questo Mac, accanto all'archivio.")}</small>`}</section><//>`;
}
/** L'ultima rilevazione e i grafici. Si scrive da Salute. */
function DaSalute() {
  const l = get("health.composition.list") ?? [], r = l[0], [grafici, setGrafici] = useState(false); if (!r) return null;
  return html`<div class="corpo-da-salute"><${Scheda} titolo="Composizione corporea" area="training"><small>${[dataBreve(r.date), r.method].filter(Boolean).join(" · ")}</small><p class="cifre">${inRiga(r)}</p>${l.length > 1 && html`<div><${Tasto} tipo="collega" aria-expanded=${grafici} onClick=${() => setGrafici(!grafici)}>${grafici ? "Nascondi i grafici" : "Mostra i grafici"}<//></div>`}<${Presenza} su=${grafici} ritmo="content"><${GraficiCorpo} /><//><small>${s("Si aggiunge e si corregge in Salute.")}</small><//></div>`;
}
