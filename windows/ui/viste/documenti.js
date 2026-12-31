// «Documenti» di Allenamento e di Nutrizione (mac/App/MacDocs.swift): schede, piani e appunti di prima. Restano come sono e non cambiano quelli di oggi.
import { html, useEffect, useState } from "../terze/preact-htm.js";
import { useTrapasso } from "../movimento.js";
import { get, leggi, scrivi, sistema, nellApp, accesa } from "../nucleo.js";
import { nav, titoloDi, ritorno } from "../nav.js";
import { s, f } from "../lingua.js";
import { oggi, sposta, lunedi, dataAnno } from "../formati.js";
import { Pagina, TastoTestata, CercaTestata } from "../bacheca.js";
import { Apribile, Campo, Data, Icona, Interruttore, MenuTasto, Passo, Segmenti, Tasto, Testo, useBozza, useLarga, usePausa, Attesa } from "../componenti.js";
import { apertura } from "../apertura.js";
import { elimina } from "../annulla.js";
import { unisci, fileQui, apriFile, mostraFile, AREA, useLasciati, senzaEstensione, estensione, pieno, ModuloSalute, campo, Lungo } from "./salute-comune.js";
import { genere, estensioniDi, LIMITE, InAttesa } from "./documenti-coda.js";
import { PannelloRiordino, chiediSu, puoLeggere, riordino } from "./documenti-ia.js";
import { FileVisto, Riordinato, tabellaUtile, ILLEGGIBILE } from "./documenti-vista.js";
import { Importa } from "./documenti-importa.js";
import { Importa as ImportaScheda } from "./schede-strumenti.js";
import { scegliDocumento } from "./salute-moduli.js";

const icona = (d) => (d.file_type === "image" ? "photo" : d.file_type === "text" ? "note" : "doc");
export function Documenti({ area }) {
  const vista = area === "training" ? "trainDocs" : "nutDocs", [testo, setTesto] = useState(""), q = usePausa(testo.trim()), [scelto, setScelto] = useState(null), [importa, setImporta] = useState(null), [problema, setProblema] = useState(""), [d, w] = useLarga(), [alto, setAlto] = useState(600);
  const tutti = get("docs.list", { area }), l = q ? get("docs.list", { area, q }) ?? [] : tutti ?? [], stretta = w > 0 && w < 760, ora = l.find((x) => x.id === scelto) ?? (stretta ? null : l[0]);
  // Solo quando sceglie la persona: `withAnimation(DeskMotion.pop) { chosen = … }` (MacDocs.swift:118, MacDocsBulk.swift:116 e 179).
  useTrapasso(() => d.current, scelto, "pop", { sfuma: ":scope .dettaglio-documento" });
  useEffect(() => { const misura = () => d.current && setAlto(Math.max(420, innerHeight - d.current.getBoundingClientRect().top - 24)); misura(); addEventListener("resize", misura); return () => removeEventListener("resize", misura); }, [importa === null, tutti?.length > 0]);
  const aggiungi = async (x) => {
    setProblema(""); if (!genere(x.nome, area)) return setProblema(f("«%@» non è un PDF, una foto o un testo.", x.nome)); if ((x.byte ?? 0) > LIMITE) return setProblema(f("«%@» è troppo grande: il limite è 40 MB.", x.nome));
    const c = await sistema("aggiungi_documento", { cartella: AREA, percorso: x.percorso }); if (!c.ok) return setProblema(s("Non riesco a salvare il documento."));
    const r = await scrivi("docs.save", { area, title: senzaEstensione(x.nome), file_path: c.data.file, file_type: c.data.tipo, device: "Windows" });
    if (r === null) { sistema("togli_file", { files: [`${AREA}/${c.data.file}`] }); return setProblema(s("Non riesco a salvare il documento.")); }
    setTesto(""); setScelto(r.id);
  };
  const prendi = (file) => { if (!file.length) return; if (file.length > 1 || estensione(file[0].nome) === "zip") apertura.lascia(() => setImporta(file)); else apertura.lascia(() => aggiungi(file[0])); };
  const sfoglia = async () => prendi(await scegliDocumento([...estensioniDi(area), "zip"], true)), sopra = useLasciati(prendi, importa === null), scegli = (id) => apertura.lascia(() => setScelto(id));
  const avviso = html`<${InAttesa} area=${area} riprendi=${() => setImporta([])} />`;
  const testata = html`<${CercaTestata} valore=${testo} cambia=${setTesto} segno="Cerca nei documenti" />${importa === null && html`<${TastoTestata} aria-label=${s("Importa tanti documenti insieme")} onClick=${() => apertura.lascia(() => setImporta([]))}>Importa…<//><${TastoTestata} aria-label=${s("Aggiungi un documento")} onClick=${sfoglia}>Aggiungi…<//>`}`;
  const corpo = importa !== null ? html`<div class="importa-pagina"><${Importa} area=${area} file=${importa} chiudi=${() => setImporta(null)} /></div>` : tutti === undefined ? html`<${Attesa} />`
    : !tutti?.length ? html`<div class="documenti-vuoti"><span class="tinta-area"><${Icona} nome="folder" lato=${36} /></span><b class="grande">${s(area === "training" ? "Le schede e gli appunti di prima" : "I piani e gli appunti di prima")}</b><p class="sub">${s(area === "training" ? "Aggiungi le schede che hai seguito in passato: PDF, foto o testi. Restano come sono, e la scheda di oggi non cambia." : "Aggiungi i piani che hai ricevuto nel tempo: PDF, foto o testi. Restano come sono, e il piano di oggi non cambia.")}</p><${Tasto} tipo="primario" onClick=${sfoglia}>Scegli i file…<//><small class="sub">${s("Oppure trascinali qui.")}</small>${avviso}${problema && html`<p role="alert">${problema}</p>`}</div>`
    : html`<div class=${"documenti-area" + (stretta ? " una" : "")}>${(!stretta || !ora) && html`<div class="lista-documenti" style=${{ width: stretta ? null : Math.min(360, Math.max(260, w * 0.32)) + "px" }}>${avviso}${problema && html`<p class="nota-piccola" role="alert">${problema}</p>`}<div class="pannello-bianco elenco-file">${!l.length && html`<p class="sub">${s("Nessun documento con queste parole.")}</p>`}${l.map((x) => { const su = x.id === ora?.id, sotto = unisci(x.date ? dataAnno(x.date) : s("Senza data"), x.author, x.has_tidied > 0 && s("Riordinato")); return html`<button type="button" key=${x.id} class=${su ? "su" : ""} aria-pressed=${su} aria-label=${`${x.title}, ${sotto}`} onClick=${() => scegli(x.id)}><${Icona} nome=${icona(x)} lato=${18} /><span><b>${x.title}</b><small>${sotto}</small></span></button>`; })}</div></div>`}
        ${ora && html`<${Dettaglio} key=${ora.id} id=${ora.id} area=${area} indietro=${stretta ? () => scegli(null) : null} />`}</div>`;
  return html`<${Pagina} area=${area} titolo=${titoloDi(vista)} indietro=${ritorno(vista)} luogo=${null} larga=${100000} coda=${testata}><div ref=${d} class=${"pagina-documenti area-" + area + (sopra && importa === null ? " sopra" : "")} style=${{ height: alto + "px" }}>${corpo}</div><//>`;
}

function Dettaglio({ id, area, indietro }) {
  const d = get("docs.get", { id }), [vede, setVede] = useState("0"), [modo, setModo] = useState(null); if (!d) return html`<div class="dettaglio-documento" />`;
  const qui = fileQui(d.file_path), riordinato = pieno(d.tidied), tabella = riordinato ? tabellaUtile(d.tidied, area) : null, apri = () => apriFile(d.file_path, AREA);
  const manca = !d.file_path ? s("Questo documento non ha un file.") : d.device && d.device !== "Windows" ? f("Il file è su «%@»: agli altri dispositivi arrivano solo il nome, la data e la versione riordinata.", d.device) : s("Il file è su un altro dispositivo");
  const nata = async (nuova) => { setModo(null); if (nuova && (await scrivi("docs.used", { id, program_id: nuova })) !== null) nav.chiedi("scheda", nuova); };
  return html`<div class="dettaglio-documento">${indietro && html`<${Tasto} tipo="collega" icona="back" onClick=${indietro}>Tutti i documenti<//>`}<${Apribile} invece aperto=${modo} titolo=${modo === "piano" ? "Usa come piano" : modo === "scheda" ? "Usa come scheda" : "Modifica documento"} chiudi=${() => setModo(null)} pannello=${(m) => (m === "piano" ? html`<${UsaPiano} doc=${d} tabella=${tabella} chiudi=${() => setModo(null)} />` : m === "scheda" ? html`<${ImportaScheda} righe=${tabella} titolo=${d.title} fatto=${nata} />` : html`<${ModificaDocumento} d=${d} chiudi=${() => setModo(null)} />`)}>
    <div class="dentro-documento"><div><h2>${d.title}</h2><small class="sub">${unisci(d.date ? dataAnno(d.date) : s("Senza data"), d.author, d.program_id != null ? s("Ne è nata una scheda") : d.applied_at && f("Usato il %@", dataAnno(d.applied_at)))}</small>${d.note && html`<p class="testo a-capo">${d.note}</p>`}</div>
      <div class="fila">${tabella && html`<${Tasto} tipo="primario" onClick=${() => setModo(area === "training" ? "scheda" : "piano")}>${area === "training" ? "Usa come scheda…" : "Usa come piano…"}<//>`}${qui && puoLeggere(area) && html`<${Tasto} disabled=${riordino.corre || riordino.doc !== null} title=${s("La tua IA prepara una versione pulita; l’originale resta")} onClick=${() => riordino.comincia(d, area)}>${riordinato ? "Riordina di nuovo" : "Riordina"}<//><${Tasto} onClick=${() => chiediSu(d, area)}>Chiedi alla tua IA<//>`}${qui && html`<${Tasto} aria-label=${s("Apri il file originale")} onClick=${apri}>Apri<//>`}<${Tasto} onClick=${() => setModo("modifica")}>Modifica<//><${MenuTasto} testo="Altro" classe="tasto normale" voci=${[qui && { testo: "Mostra nel Finder", fai: () => mostraFile(d.file_path, AREA) }, { testo: "Elimina", pericolo: true, fai: () => elimina("docs.delete", { id }, d.title) }].filter(Boolean)} /><span class="spazio" />${riordinato && html`<${Segmenti} voci=${[["0", "Originale"], ["1", "Riordinato"]]} scelta=${vede} cambia=${setVede} nome="Quale versione vedi" />`}</div>
      <div class="pannello-bianco vista">${riordino.doc === id ? html`<${PannelloRiordino} d=${d} area=${area} salvata=${() => setVede("1")} />` : riordinato && vede === "1" ? html`<div class="file-testo largo" tabindex="0">${d.tidied_by && html`<small class="sub">${f("Riordinato da %@, controllato da te", d.tidied_by)}</small>`}<${Riordinato} testo=${d.tidied} /></div>` : qui && nellApp ? html`<${FileVisto} file=${d.file_path} cartella=${AREA} titolo=${d.title} apri=${apri} />` : html`<div class="file-muto"><p class="sub">${manca}</p></div>`}</div></div><//></div>`;
}
function ModificaDocumento({ d, chiudi }) {
  const [x, set] = useState({ nome: d.title ?? "", ha: !!d.date, data: d.date ?? oggi(), autore: d.author ?? "", nota: d.note ?? "" }), y = (q) => set({ ...x, ...q }); useBozza(x);
  const salva = async () => { if ((await scrivi("docs.save", { id: d.id, title: x.nome.trim(), author: x.autore.trim(), note: x.nota.trim(), date: x.ha ? x.data : null })) !== null) chiudi(); };
  return html`<${ModuloSalute} titolo="Modifica documento" pronto=${pieno(x.nome) && (!x.ha || (!!x.data && x.data <= oggi()))} salva=${salva} chiudi=${chiudi}>${campo("Nome", html`<${Testo} valore=${x.nome} cambia=${(nome) => y({ nome })} />`)}<${Interruttore} key="ha" titolo="Ha una data" acceso=${x.ha} cambia=${(ha) => y({ ha })} />${x.ha && campo("Data del documento", html`<${Data} valore=${x.data} max=${oggi()} cambia=${(v) => y({ data: v })} />`)}${campo("Chi l'ha scritto", html`<${Testo} valore=${x.autore} cambia=${(autore) => y({ autore })} segno="Facoltativo" />`)}${campo("Nota", html`<${Lungo} valore=${x.nota} cambia=${(nota) => y({ nota })} />`, { blocco: true })}<//>`;
}

// ── «Usa come piano…»: da quando, per quanto, che cosa sostituisce. Niente si scrive prima di «Sostituisci» (DocPlanPanel).
const GIORNI = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"], nudo = (t) => t.normalize("NFD").replace(/[\u0300-\u036f]/g, "");
export function pianoDa(t, dal, settimane) {
  const testa = t[0].map((c) => c.toLowerCase()), cella = (r, k) => (testa.indexOf(k) < 0 ? "" : (r[testa.indexOf(k)] ?? "").trim()), voci = [], fuori = []; let ultimo = "";
  for (const r of t.slice(1)) {
    const cibo = cella(r, "alimento"), pasto = ["Colazione", "Pranzo", "Cena", "Spuntino"].find((p) => cella(r, "pasto").toLowerCase().startsWith(p.toLowerCase())), g = cella(r, "grammi").replace(",", ".").replace("g", "").trim(), grammi = g === "" ? NaN : Number(g), d = cella(r, "giorno").toLowerCase(); if (d) ultimo = d;
    const quali = !ultimo || ultimo.includes("ogni") || ultimo.includes("tutti") ? [0, 1, 2, 3, 4, 5, 6] : GIORNI.flatMap((n, i) => (nudo(ultimo).includes(nudo(n)) ? [i] : []));
    if (!pasto || !(grammi > 0) || !cibo || cibo.includes(ILLEGGIBILE) || !quali.length) { fuori.push(r.filter(Boolean).join(" · ")); continue; }
    for (let w = 0; w < settimane; w++) for (const k of quali) voci.push({ date: sposta(dal, w * 7 + k), meal: pasto, name: cibo, grams: grammi });
  }
  return { voci: voci.sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)), fuori };
}
function UsaPiano({ doc, tabella, chiudi }) {
  const [dal, setDal] = useState(oggi()), [settimane, setSettimane] = useState(1), p = pianoDa(tabella, lunedi(dal), settimane), arg = (preview) => ({ author: pieno(doc.author) ? doc.author : doc.title, items: p.voci, preview }), adesso = get("nutrition.plan.get", { date: oggi() }) ?? {}, vista = p.voci.length ? get("nutrition.plan.import", arg(true)) : null;
  const usa = async () => { if ((await scrivi("nutrition.plan.import", arg(false))) === null) return; await scrivi("docs.used", { id: doc.id }); chiudi(); };
  const elenco = (t, l) => l.length > 0 && html`<div><small><b>${s(t)}</b></small><p class="sub nota-piccola a-capo testo">${l.slice(0, 12).join("\n") + (l.length > 12 ? "\n…" : "")}</p></div>`;
  return html`<section class="usa-piano"><h2 class="grande">${s("Usa come piano")}</h2><div class="fila">${campo("Dalla settimana del", html`<${Data} valore=${dal} cambia=${(v) => v && setDal(v)} />`)}<${Passo} nome="Settimane" valore=${settimane} cambia=${setSettimane} min=${1} max=${12} testo=${settimane === 1 ? s("Per 1 settimana") : f("Per %lld settimane", settimane)} /></div>
    <div class="adesso-dopo"><i /><small><b>${s("Adesso")}</b></small><small><b>${s("Dopo")}</b></small><span class="sub">${s("Piano")}</span><span>${adesso.has_plan ? adesso.author ?? s("Senza autore") : s("Nessuno")}</span><span>${doc.title}</span><span class="sub">${s("Voci")}</span><span>${vista?.replaced ?? 0}</span><span>${p.voci.length}</span><span class="sub">${s("In uso")}</span><span>${s(adesso.enabled ? "Sì" : "No")}</span><span>${s("Sì")}</span></div>
    ${adesso.has_plan && html`<p class="nota-piccola">${s("Il piano di adesso si sostituisce e non si recupera da qui. I pasti già registrati restano.")}</p>`}${elenco("Non sono fra gli alimenti, quindi non contano nelle calorie:", (vista?.unknown ?? []).map((x) => (typeof x === "string" ? x : x.name ?? "")))}${elenco("Restano fuori, perché manca il giorno, il pasto o i grammi:", p.fuori)}
    <footer class="comandi"><span class="spazio" /><${Tasto} onClick=${chiudi}>Annulla<//><${Tasto} tipo="primario" disabled=${!vista} onClick=${usa}>${adesso.has_plan ? "Sostituisci il piano" : "Usa questo piano"}<//></footer></section>`;
}
