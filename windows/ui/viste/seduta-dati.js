// Che cosa si legge di una seduta (apple/App/TrainingASession.swift · TASessionData, TAOrder; TrainingARir.swift; TrainingAFinish.swift · TAFinish).
// Nessun calcolo di carichi: quelli arrivano dal nucleo. Qui ci sono solo i testi e l'ordine.
import { leggi, prova } from "../nucleo.js";
import { primaDiChiudere, chiediPrimaDiChiudere } from "../chiusura.js";
import { s, f, italiano } from "../lingua.js";
import { n } from "../formati.js";

export const num = (v) => n(v, 2);
/** Minuti e secondi, anche oltre l'ora, come nella seduta del Mac. */
export const minuti = (x) => { x = Math.max(0, Math.floor(x || 0)); return `${Math.floor(x / 60)}:${String(x % 60).padStart(2, "0")}`; };
const fascia = (a, b) => (a === b ? `${a}` : `${a}–${b}`);
export const fasciaDi = (g) => fascia(g?.reps_min ?? 8, g?.reps_max ?? 8);
/** «2», oppure «2, 1» quando ogni serie ha la sua riserva. */
export const riserve = (g) => { const l = (g?.list ?? []).map((x) => x.rir ?? 0); return new Set(l).size > 1 ? l.join(", ") : g?.rir ?? "—"; };

const NOMI = { normal: "working", drop: "drop_set", myo: "myo_reps" }, SEGNI = { backoff: "B", drop_set: "D", myo_reps: "M", rest_pause: "P", failure: "C", partials: "½" };
export const TIPI = [["working", "Serie di lavoro", "Conta nel volume e nella progressione."], ["warmup", "Riscaldamento", "Serie leggera per prepararti: non conta nel volume."],
  ["backoff", "Back-off", "Serie di lavoro più leggera dopo la serie principale."], ["myo_reps", "Myo-reps", "Stesso peso, mini-serie con pause brevi."],
  ["drop_set", "Drop set", "Subito dopo un’altra serie, con meno peso, per continuare oltre."], ["rest_pause", "Rest-pause", "Pause brevi dentro la stessa serie per aggiungere ripetizioni."],
  ["failure", "A cedimento", "Serie portata fino a non riuscire a fare un’altra ripetizione."], ["partials", "Parziali", "Ripetizioni a escursione ridotta, di solito a fine serie."]];

/** `rirBase`: la riserva delle Impostazioni, per gli esercizi che non ne hanno una nella scheda. */
export const eserciziDi = (w, rirBase = 2) => (w?.exercises ?? []).map((e) => {
  const prima = (e.previous ?? []).filter((x) => x.set_type !== "warmup").sort((a, b) => (a.set_index ?? 0) - (b.set_index ?? 0)), g = e.goal, una = g?.list ?? []; let k = 0;
  const serie = (e.sets ?? []).map((x) => {
    const tipo = NOMI[x.set_type] ?? (x.set_type || "working"), calda = tipo === "warmup"; if (!calda) k++;
    const era = calda ? null : prima[k - 1];
    return { id: x.id, tipo, calda, nome: calda ? s("R") : `${k}${SEGNI[tipo] ?? ""}`, prima: era ? `${num(era.load_kg)} × ${era.reps ?? 0}` : null, kg: x.load_kg, rip: x.reps, rir: x.rir, fatta: !!x.done,
      miraRip: x.target_reps, miraRir: x.target_rir, miraFascia: !calda && una[k - 1] ? fasciaDi(una[k - 1]) : null };
  });
  const capo = (e.sets ?? []).find((x) => x.set_type !== "warmup") ?? e.sets?.[0], rir = g?.rir ?? capo?.target_rir ?? rirBase, lato = !!e.unilateral, rirs = una.map((x) => x.rir ?? 0);
  const rip = fascia(g?.reps_min ?? capo?.target_reps ?? 0, g?.reps_max ?? capo?.target_reps ?? 0);
  return { id: e.exercise_id, nome: s(e.name ?? ""), muscolo: e.muscle ?? "", lato, recupero: e.rest_s ?? 90, insieme: e.superset || null, fascia: rip, rir, propostoKg: e.suggested_kg, chiediPeso: !!e.ask_load, stima: stima(e.estimate), serie, lavoro: serie.filter((x) => !x.calda),
    mira: f("Obiettivo: %@ rip.%@, RIR %@", rip, lato ? s(" per lato") : "", new Set(rirs).size > 1 ? rirs.join(", ") : `${rir}`), json: e };
});
function stima(e) {
  if (e?.kg == null) return null;
  const peso = e.per_hand ? f("%@ kg per manubrio", num(e.kg)) : `${num(e.kg)} kg`, da = `${num(e.from_kg)} kg × ${e.from_reps ?? 0}`, nome = s(e.from ?? "");
  return { kg: e.kg, testo: e.kind === "own" ? f("Oggi le ripetizioni cambiano: circa %@, dal tuo %@.", peso, da)
    : e.kind === "personal" ? f("Per cominciare circa %@: da «%@» (%@) e dal rapporto che hai già mostrato fra i due.", peso, nome, da) : f("Per cominciare circa %@: stima da «%@» (%@). La prima serie la corregge.", peso, nome, da) };
}
/** «62,5 kg × 8», senza peso «8 rip.». */
export const quantita = (x) => (x.kg != null ? `${num(x.kg)} kg × ` : "") + (x.rip ?? 0) + (x.kg == null ? s(" rip.") : "");
/** «62,5 kg × 8 rip. · 2 in riserva»; senza carico, solo le ripetizioni. */
export const comeAndata = (x) => (x.kg > 0 ? `${num(x.kg)} kg × ` : "") + f("%lld rip.", x.rip ?? 0) + (x.rir == null || x.calda ? "" : ` · ${f("%@ in riserva", nomeRir(x.rir))}`);
/** «serie 3 · 62,5 kg × 8 rip.» */
const descrivi = (x, e) => { const peso = x.kg != null ? `${num(x.kg)} kg × ` : ""; return x.calda ? s("riscaldamento · ") + peso + f("%lld rip.", x.rip ?? 0) : f("serie %@ · %@%lld rip.%@", x.nome, peso, x.rip ?? 0, e.lato ? s(" per lato") : ""); };
/** Peso proposto, ripetizioni e riserva voluta. Fatta la serie, il peso resta quello proposto. */
export function obiettivo(x, e) {
  const rip = x.miraFascia ?? (!e.fascia || new Set(e.lavoro.map((y) => y.miraRip)).size > 1 ? `${x.miraRip ?? "—"}` : e.fascia), kg = x.fatta ? e.propostoKg ?? x.kg : x.kg ?? e.propostoKg;
  return { riga: (kg != null ? `${num(kg)} kg × ` : "") + rip, conPeso: kg != null, rir: x.miraRir ?? e.rir };
}
/** Le serie accanto, dello stesso gruppo (riscaldamento o lavoro): al loro posto ci si può spostare. */
export const vicine = (x, e) => { const g = e.serie.filter((y) => y.calda === x.calda), i = g.findIndex((y) => y.id === x.id); return { prima: g[i - 1]?.id, dopo: g[i + 1]?.id }; };
export function testoRiscaldamento(r) { const noto = r.work_load_kg != null; return (r.sets ?? []).map((x) => (noto ? `${num(x.load_kg)} kg × ${x.reps ?? 0}` : f("%lld rip.", x.reps ?? 0))).join(" · ") + (noto ? "" : s("\nIl peso si compila quando scrivi quello della prima serie.")); }
/** La serie che viene dopo: `con` mette davanti «Poi: ». */
export function prossima(lista, ora, salta, con = true) {
  const da = (e) => e.serie.find((x) => !x.fatta && x.id !== salta), e = lista.find((x) => x.id === ora && da(x)) ?? lista.find(da); if (!e) return s("Seduta completa: puoi terminare");
  const t = (e.id === ora ? "" : `${e.nome} · `) + descrivi(da(e), e); return con ? f("Poi: %@", t) : t;
}
/** Le serie uguali si scrivono una volta. Il motivo lo scrive il nucleo, solo in italiano. */
export function testoAdatta(a) {
  const l = (a.changes ?? []).map((c) => (c.to?.load_kg != null ? `${num(c.to.load_kg)} kg × ` : "") + (c.to?.reps ?? 0)), poi = f("Prossime serie: %@ rip.", (new Set(l).size === 1 ? [l[0]] : l).join(" · "));
  return italiano ? `${a.reason ?? ""} ${poi}` : poi;
}

// ── Riserva (RIR): il numero è sempre scritto, il colore è un aiuto in più. 0–1 rosso, 2–3 ambra, 4–5 verde, 6 o più blu.
export const RIR_MAX = 6;
/** Nella vista concentrata i pulsanti della riserva sono cinque, e l'ultimo vale «4 o più». */
export const RIR_TASTI = 4;
export const nomeRir = (r) => (r == null ? "?" : r >= RIR_MAX ? "6+" : `${r}`);
export const classeRir = (r) => "pallino-rir" + (r == null ? "" : ` rir-${r <= 1 ? 0 : r <= 3 ? 1 : r <= 5 ? 2 : 3}`);
export const dettoRir = (r) => (r == null ? s("riserva non indicata") : r >= RIR_MAX ? s("6 o più ripetizioni in riserva") : r === 1 ? s("1 ripetizione in riserva") : f("%lld ripetizioni in riserva", r));

// ── Ordine a blocchi: una superserie si muove intera e nessuno le finisce in mezzo.
function blocchi(l) { const o = []; let u = null; for (const e of l) { if (e.insieme && e.insieme === u) o.at(-1).push(e.id); else o.push([e.id]); u = e.insieme; } return o; }
/** Il nucleo riconosce gli esercizi dal solo numero: con uno inserito due volte rifiuta l'ordine nuovo, e una superserie unirebbe i due. Allora non si sposta niente. */
export const ripetuti = (l) => new Set(l.map((e) => e.id)).size < l.length;
/** Un posto prima o dopo: si scavalca il blocco vicino intero. Nullo se è già in fondo. */
export function unPosto(l, id, di) { if (ripetuti(l)) return null; const b = blocchi(l), i = b.findIndex((x) => x.includes(id)); if (i < 0 || !b[i + di]) return null; [b[i], b[i + di]] = [b[i + di], b[i]]; return b.flat(); }
/** Rilascio sull'esercizio `su`: se è in un'altra superserie si va al suo bordo. */
export function rilascia(l, da, su) {
  if (ripetuti(l)) return null;
  const x = l.findIndex((e) => e.id === da), y = l.findIndex((e) => e.id === su); if (x < 0 || y < 0) return null;
  const posto = y > x ? y + 1 : y, b = blocchi(l), i = b.findIndex((e) => e.includes(da)); let righe = 0, k = b.length;
  for (const [j, e] of b.entries()) { if (posto <= righe) { k = j; break; } if (posto < righe + e.length) { k = j > i ? j + 1 : j; break; } righe += e.length; }
  if (k === i || k === i + 1) return null;
  const [m] = b.splice(i, 1); b.splice(k > i ? k - 1 : k, 0, m); return b.flat();
}

// ── Chiusura
export const COME = [["facile", "Facile"], ["giusta", "Giusta"], ["dura", "Dura"]];
export const DOMANDA = "Vuoi salvare le modifiche anche per i prossimi allenamenti?";
export function conteggi(w) {
  const si = w.sets_done ?? 0, no = Math.max(0, (w.sets_total ?? 0) - si);
  return !si ? s("Nessuna serie fatta: non c’è niente da salvare.") : no ? f("Serie salvate: %lld. Non fatte, che restano fuori: %lld.", si, no) : f("Serie salvate: %lld, tutte.", si);
}
/** In che cosa la seduta è diversa dalla scheda, una riga per voce. */
export function rigaCambio(c) {
  const nome = s(c.name ?? "");
  switch (c.kind) {
    case "added": return f("Aggiunto: %@, %lld serie", nome, c.sets ?? 0);
    case "removed": return f("Tolto: %@", nome);
    case "replaced": return f("%@ al posto di %@", s(c.to ?? ""), s(c.from ?? ""));
    case "sets": return f("%@: da %lld a %lld serie", nome, c.from ?? 0, c.to ?? 0);
    case "order": return f("Ordine: %@", (c.names ?? []).map(s).join(", "));
    default: { const g = (c.groups ?? []).map((x) => x.map(s).join(" + ")); return g.length ? f("Superserie: %@", g.join("; ")) : s("Nessuna superserie"); }
  }
}
/** I numeri scritti in un campo della seduta e non ancora salvati. Chi chiude la seduta o segna una serie passa prima da qui: vale ciò che si vede.
 *  Restano anche se si esce dalla pagina: tornando, il campo li riprende (`riprendi`). Se ne vanno salvandoli, con Esc, o con la loro serie. */
const scritti = new Map();
export const NON_SALVATO = "Un numero scritto in una serie non è salvato: lo trovi segnato nel suo campo.";
export const campi = {
  tieni: (chi, c) => scritti.set(chi, c), lascia: (chi) => scritti.delete(chi),
  /** Il testo rimasto dall'ultima volta che si è vista questa serie, o null. */
  rimasto: (serie, campo) => [...scritti.values()].find((c) => c.serie === serie && c.campo === campo)?.testo() ?? null,
  /** Il campo nuovo prende il posto di quello di prima, che non c'è più. */
  prendi(serie, campo) { for (const [chi, c] of scritti) if (c.serie === serie && c.campo === campo) scritti.delete(chi); },
  /** Salvato: lo lascia anche il campo riaperto mentre si salvava, se non si è scritto altro. */
  salvato(serie, campo, testo) { for (const c of [...scritti.values()]) if (c.serie === serie && c.campo === campo && c.testo() === testo) c.butta(); },
  /** Le serie che ci sono ancora: ciò che era scritto nelle altre non vale più. */
  restano(serie) { for (const [chi, c] of scritti) if (!serie.includes(c.serie)) scritti.delete(chi); },
  /** Riprova a salvarli, tutti o quelli di una serie. Falso al primo che non si salva. */
  async salva(serie) { for (const c of [...scritti.values()]) if ((serie == null || c.serie === serie) && !(await c.salva())) return false; return true; },
  /** Ciò che era rimasto scritto nel campo non vale più. */
  butta(serie, campo) { for (const c of [...scritti.values()]) if (c.serie === serie && c.campo === campo) c.butta(); },
};
primaDiChiudere(async () => { await campi.salva(); }); chiediPrimaDiChiudere(() => scritti.size > 0 && NON_SALVATO);
/** Salva e chiude: { ok, seduta, nota, items } oppure { ok: false, perche }, e la seduta resta aperta. `come` e `nota` sono `null` se non si sono toccate: allora non si salvano, e resta ciò che un’altra finestra può aver scritto. */
export async function chiudiSeduta(w, { come, nota, tieni }, piano) {
  const id = w.id;
  if (come !== null) { const r = await prova("training.workout.feel", { id, feel: come || null }); if (!r.ok) return { ok: false, perche: r.error.message }; }
  if (nota !== null) { const r = await prova("training.workout.note", { id, note: nota }); if (!r.ok) return { ok: false, perche: r.error.message }; }
  const r = await prova("training.workout.finish", { id }); if (!r.ok) return { ok: false, perche: r.error.message };
  if (tieni !== true || piano == null) return { ok: true, seduta: r.data };
  // Dopo la chiusura: se la scheda intanto è cambiata, la seduta è salva lo stesso e si dice che cosa non è riuscito.
  const p = await prova("training.workout.plan_apply", { workout_id: id, plan: piano });
  return p.ok ? { ok: true, seduta: r.data, items: p.data?.items } : { ok: true, seduta: r.data, nota: f("La seduta è salvata, la scheda no: %@", p.error.message) };
}
export const rileggi = () => leggi("training.workout.active");
