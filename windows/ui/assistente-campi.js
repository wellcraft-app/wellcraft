// I campi che le parole di una voce non dicono (mac/App/AssistantFields.swift): si aggiungono in fondo, con il loro nome.
// Così nella scheda da confermare niente si scrive senza comparire.
import { s, f } from "./lingua.js";
import { n, dataCorta, durata, oggi } from "./formati.js";
import { impostazione } from "./nucleo.js";

// I valori come li legge il Mac: un testo, un intero o un numero; un vero/falso è 1 o 0.
const uno = (v) => (v === true ? 1 : v === false ? 0 : v);
/** Il testo, oppure null se manca o non è un valore semplice. */
export const T = (v) => { v = uno(v); return typeof v === "string" ? v : typeof v === "number" ? String(v) : null; };
export const S = (v) => T(v) ?? "";
export const D = (v) => { v = uno(v); if (typeof v === "number") return v; if (typeof v !== "string" || !v.trim() || Number.isNaN(+v)) return null; return +v; };
export const I = (v) => { v = uno(v); return typeof v === "number" ? Math.trunc(v) : typeof v === "string" && /^[+-]?\d+$/.test(v) ? +v : null; };
export const vero = (v) => D(v) !== null && D(v) !== 0;
export const unisci = (...x) => x.flat().filter(Boolean).join(", ");
const cifra = (v) => ["number", "boolean"].includes(typeof v);

/** Chi è la riga, quando e da chi è stata scritta: li segna WellCraft, non li sceglie nessuno. L'ordine si vede da quello delle righe. */
const SERVIZIO = new Set(["id", "gid", "hlc", "origin", "updated_at", "created_at", "created", "updated", "sorted_at", "done_at", "tidied_at", "applied_at", "received_at", "device", "written_by", "review", "tidied_by", "position", "sort"]);
/** Quando una voce cambia, questi invece contano: la scadenza fatta, il documento usato, il posto nell'elenco. */
export const FERMI = new Set([...SERVIZIO].filter((k) => !["position", "done_at", "applied_at"].includes(k)));
/** Detti a metà dalle parole della voce («3 posizioni», «con valori propri»): qui per intero. */
const BREVI = new Set(["program_exercises.custom", "program_targets.weeks", "program_targets.set_list", "stretch_routines.items", "plan_meta.enabled"]);
const SEGNI = new Set(["active", "planned", "done", "custom", "favorite", "estimated", "enabled", "completed", "unilateral", "per_side", "in_library", "deload", "available", "remind", "remind_name", "weight_own", "fat_own", "accepted", "corrected", "share_diary", "confirmed", "undone", "forgotten", "made"]);
const CODICI = new Set(["kind", "status", "set_type", "source", "area", "place", "bucket", "sorted", "sex", "structured"]);
const UNITA = {
  grams: "g", protein: "g", carbs: "g", fat: "g", fiber: "g", sugar: "g", salt: "g", saturated: "g", alcohol: "g", portion_g: "g", kcal: "kcal", load_kg: "kg", start_kg: "kg", target_kg: "kg", end_kg: "kg", weekly_kg: "kg",
  from_kg: "kg", to_kg: "kg", weekly_change_kg: "kg", height_cm: "cm", minutes: "min", reminder_min: "min", ml: "ml", elevation_m: "m", pool_m: "m", fat_kg: "kg", lean_kg: "kg", lean_pct: "%", muscle_kg: "kg", water_l: "l",
  water_pct: "%", phase_deg: "°", cell_kg: "kg", cell_pct: "%", bone_kg: "kg", bmr_kcal: "kcal", max_kg: "kg", volume_kg: "kg",
};
/** Nell'ordine in cui si leggono. */
const NOMI = {
  position: "posizione", done_at: "fatto il", applied_at: "usato il", name: "nome", title: "titolo", label: "nome", key: "voce", value: "valore", value2: "secondo valore", value_text: "valore", unit: "unità", kind: "tipo",
  date: "giorno", at: "quando", started_at: "inizio", start_at: "inizio", starts_at: "inizio", ended_at: "fine", end_at: "fine", date_from: "dal", start_date: "dal", ended_on: "chiuso il", valid_from: "vale dal",
  valid_to: "vale fino al", due: "entro", time: "ora", weekday: "giorno della settimana", weekdays: "giorni della settimana", meal: "pasto", food_id: "alimento", exercise_id: "esercizio", item_id: "voce della dispensa",
  recipe_id: "ricetta", program_id: "scheda", day_id: "giorno della scheda", program_day_id: "giorno della scheda", workout_id: "seduta", gym_id: "palestra", run_plan_id: "corsa del piano", appointment_id: "visita",
  document_id: "documento", batch_id: "preparazione", from_exercise_id: "da", to_exercise_id: "a", reflection_id: "riflessione", entry_id: "pagina", sport: "sport", distance_m: "distanza", duration_s: "durata", minutes: "minuti",
  avg_bpm: "battito medio", level: "livello", effort: "sforzo", feel: "com'è andata", elevation_m: "dislivello", pool_m: "vasca", stroke_rate: "colpi al minuto", splits: "parziali", route: "percorso", paused_s: "in pausa",
  paused_at: "in pausa dalle", week: "settimana", set_index: "serie", set_type: "tipo di serie", sets: "serie", reps: "ripetizioni", reps_min: "ripetizioni minime", reps_max: "ripetizioni massime",
  target_reps: "ripetizioni previste", load_kg: "carico", rir: "RIR", target_rir: "RIR previsto", rest_s: "pausa", work_s: "lavoro", rounds: "giri", mode: "modo", config: "impostazioni", per_side: "per lato",
  superset: "superserie", custom: "valori propri", weeks: "settimane", set_list: "serie una per una", slot: "posto", goal: "obiettivo", days_per_week: "giorni a settimana", cycles: "settimane",
  rep_scheme: "ripetizioni nelle settimane", deload: "scarico", deload_at: "quando lo scarico", rir_weeks: "RIR nelle settimane", rir_sets: "RIR nelle serie", active: "attiva", in_library: "in libreria", color: "colore",
  icon: "icona", short: "nome breve", muscle: "muscolo", secondary: "secondario", equipment: "attrezzi", unilateral: "un lato per volta", instructions: "istruzioni", code: "codice", synonyms: "altri nomi", items: "contiene",
  grams: "quantità", qty: "quantità", quantity: "quantità", delta: "differenza", count: "quanti", ml: "acqua", kcal: "energia", protein: "proteine", carbs: "carboidrati", fat: "grassi", saturated: "saturi", sugar: "zuccheri",
  fiber: "fibre", salt: "sale", alcohol: "alcol", brand: "marca", barcode: "codice a barre", portion_g: "porzione", portion_name: "nome della porzione", portions: "porzioni", servings: "porzioni", favorite: "fra i preferiti",
  estimated: "valori stimati", planned: "previsto", status: "stato", visible: "in vista", enabled: "acceso", share_diary: "diario condiviso", place: "luogo", expires: "scade il", bucket: "dove", prepared_on: "preparato il",
  storage_since: "conservato dal", discarded_at: "buttato il", for_date: "per il", closed_at: "chiuso il", reason: "motivo", ref: "riferimento", available: "disponibile", start_kg: "partenza", target_kg: "traguardo",
  end_kg: "arrivo", weekly_kg: "ogni settimana", weekly_change_kg: "ogni settimana", from_kg: "da", to_kg: "a", height_cm: "altezza", birth_year: "anno di nascita", sex: "sesso", activity: "attività", target_m: "distanza",
  target_s: "durata", professional: "con", facility: "struttura", lab: "laboratorio", printed: "nome sul documento", sign: "segno", reminder_min: "promemoria", remind_days: "giorni di promemoria", lead_days: "giorni prima",
  repeat_months: "si ripete ogni mesi", precision: "precisione della data", cancel_reason: "motivo dell'annullamento", done: "fatto", completed: "finita", accepted: "accettata", confirmed: "confermato", corrected: "corretto",
  mood: "umore", energy: "energia", stress: "stress", sleep: "sonno", mental_load: "pensieri per la testa", prompt: "domanda", text: "testo", body: "testo", tidied: "testo riordinato", tags: "etichette", area: "area",
  sorted: "riordino", refs: "collegamenti", author: "autore", source: "fonte", file_path: "file", file_type: "tipo di file", path: "file", phone: "telefono", role: "ruolo", goals: "obiettivi", non_negotiables: "punti fermi",
  context: "contesto", structured: "dettagli", scope: "dove vale", recurrence: "ripetizione", exceptions: "eccezioni", priority: "priorità", confidence: "sicurezza", review_by: "da rivedere entro",
  source_ref: "riferimento della fonte", dose: "dose", taken: "quando si prende", other_days: "giorni diversi", starts: "dal", ends: "al", prescriber: "prescritto da", remind: "promemoria", remind_times: "orari del promemoria",
  remind_name: "nome nella notifica", remind_on: "dove suona", method: "metodo", weight_id: "peso", fat_id: "grasso corporeo", fat_kg: "massa grassa", lean_kg: "massa magra", lean_pct: "massa magra in %",
  muscle_kg: "massa muscolare", water_l: "acqua corporea", water_pct: "acqua corporea in %", phase_deg: "angolo di fase", cell_kg: "massa cellulare", cell_pct: "massa cellulare in %", bone_kg: "massa ossea",
  bmr_kcal: "metabolismo basale", max_kg: "carico più alto", volume_kg: "volume", seconds: "secondi", micros: "altri valori", note: "nota",
};
/** Le parole con cui il nucleo segna uno stato o un tipo. */
const PAROLE = {
  eaten: "mangiato", planned: "previsto", scheduled: "in programma", done: "fatto", cancelled: "annullato", active: "in corso", manual: "scritto a mano", warmup: "riscaldamento", normal: "normale", working: "di lavoro",
  drop: "a scalare", failure: "a esaurimento", strength: "forza", run: "corsa", cardio: "cardio", training: "Allenamento", nutrition: "Nutrizione", health: "Salute", mind: "Diario", rest: "riposo", kcal: "calorie", macros: "macro",
  protein: "proteine", carbs: "carboidrati", fat: "grassi", weight: "peso", bars: "barre", fridge: "frigo", freezer: "congelatore", pantry: "dispensa", available: "disponibile", reserved: "messo da parte", open: "da riordinare",
  male: "uomo", female: "donna", habit: "abitudine", preference: "preferenza", constraint: "vincolo", event: "evento", routine: "routine", note: "nota", proposed: "proposta", confirmed: "confermata", "true": "sì", "false": "no",
};
/** Le tabelle che non hanno parole proprie. */
export const TABELLE = {
  steps: "Passi", settings: "Preferenza", nutri_prefs: "Preferenza di Nutrizione", profile: "Dati per il fabbisogno", athlete_profile: "Il tuo profilo", run_plan: "Corsa del piano", load_changes: "Cambio di carico",
  reminders: "Promemoria", area_docs: "Documento", lab_results: "Esame", context_notes: "Nota di contesto", context_health_notes: "Nota di contesto di Salute", gym_equipment: "Attrezzo", pantry_batches: "Preparazione",
  pantry_batch_items: "Ingrediente della preparazione", pantry_batch_moves: "Movimento della preparazione", pantry_reservations: "Messo da parte", pantry_skips: "Avviso della dispensa saltato", mind_plan: "Il tuo piano",
  mind_contacts: "Contatto", mind_reflections: "Riflessione", mind_reflection_refs: "Pagina collegata a una riflessione", today_modules: "Riquadro di Oggi", today_checklist: "Cosa da fare oggi",
  substitute_feedback: "Risposta su un esercizio sostituito", progress_photos: "Foto", rest_done: "Riposo fatto",
};

const posti = Object.fromEntries(Object.keys(NOMI).map((k, i) => [k, i]));
const inOrdine = (a, b) => (posti[a] ?? 999) - (posti[b] ?? 999) || (a < b ? -1 : a > b ? 1 : 0);
const chiavi = (r) => Object.keys(r).filter((k) => !SERVIZIO.has(k)).sort(inOrdine);
/** Il nome dell'alimento, dell'esercizio o del contenitore è già nella riga. */
const collegato = (k, c) => (["day_id", "program_id", "workout_id", "recipe_id", "appointment_id"].includes(k) && T(c.about) !== null) || (["food_id", "exercise_id", "item_id"].includes(k) && T(c.name) !== null);
/** Il valore che ha ogni voce nuova: non dice niente. null: si mostra sempre. */
function solito(tab, k) {
  if (k === "source") return "manual";
  if (k === "status") return tab === "workouts" ? "done" : tab === "appointments" ? "scheduled" : "eaten";
  if (k === "kind" && ["workouts", "exercises"].includes(tab)) return "strength";
  if (k === "kind" && tab === "program_days") return "training";
  if (k === "set_type") return "normal";
  if (["rep_scheme", "rir_weeks", "rir_sets"].includes(k)) return "fixed";
  const uso = { deload_at: "last", bucket: "available", sorted: "open", slot: "1", in_library: "1", available: "1", paused_s: "0", alcohol: "0", priority: "0" }[k];
  if (uso) return uso;
  if (["reminders.enabled", "today_modules.visible", "workout_sets.done", "athlete_profile.confirmed", "foods.custom", "exercises.custom", "stretch_routines.custom"].includes(tab + "." + k)) return "1";
  return SEGNI.has(k) ? "0" : null;
}

/** Ciò che di `r` non si legge in `di`: si toglie un campo per volta e si guarda se il testo cambia. */
export function resto(r, c, di, salta = []) {
  const tab = S(c.table), tutto = di(r), legami = c[c.op === "delete" ? "links_before" : "links"] ?? {};
  return chiavi(r).filter((k) => !salta.includes(k) && S(r[k]) !== "" && !["{}", "[]"].includes(S(r[k])) && S(r[k]) !== solito(tab, k) && !collegato(k, c) && (BREVI.has(`${tab}.${k}`) || di({ ...r, [k]: null }) === tutto))
    .map((k) => `${nome(tab, k)}: ${valore(tab, k, r[k], legami)}`).join(", ");
}
/** Lo stesso per una voce che cambia: solo i campi cambiati, com'erano e come sono. */
export function cambiati(c, tutti, salta, di) {
  const tab = S(c.table), prima = c.before ?? {}, ora = c.row ?? {}, tutto = di(ora);
  return tutti.filter((k) => !salta.includes(k)).sort(inOrdine).map((k) => {
    if (!BREVI.has(`${tab}.${k}`) && di({ ...ora, [k]: prima[k] }) !== tutto) return null;
    const t = nome(tab, k), a = valore(tab, k, prima[k], c.links_before ?? {}), b = valore(tab, k, ora[k], c.links ?? {});
    return S(prima[k]) === "" ? `${t}: ${b}` : S(ora[k]) === "" ? `${t}: ${a} → ${s("tolto")}` : `${t}: ${a} → ${b}`;
  }).filter(Boolean).join(", ");
}

function valore(tab, k, v, legami) {
  if (T(legami[k]) !== null) return `«${s(S(legami[k]))}»`;
  const x = S(v);
  if (k.endsWith("_id") || (k === "code" && cifra(v))) return f("numero %@", x);
  if ((SEGNI.has(k) || (tab === "today_modules" && k === "visible")) && cifra(v)) return s(vero(v) ? "sì" : "no");
  if (CODICI.has(k) && PAROLE[x]) return s(PAROLE[x]);
  if (/^[[{]/.test(x)) try { return piano(JSON.parse(x)); } catch { /* non è un elenco: si legge com'è */ }
  if (k === "visible") return x.split(",").filter(Boolean).map((p) => s(PAROLE[p] ?? p)).join(", ");
  if (k.endsWith("_s") && cifra(v)) return tempo(I(v));
  if ((k === "distance_m" || k === "target_m") && D(v) !== null) return metri(D(v));
  if (cifra(v)) return ["birth_year", "code"].includes(k) ? x : n(D(v), 3) + (UNITA[k] ? " " + UNITA[k] : "");
  if (x.length >= 16 && x[10] === "T") return momento(x);
  if (/^\d{4}-\d\d-\d\d$/.test(x)) return giorno(x);
  return x;
}
/** Un elenco o un oggetto in parole: i campi uno dopo l'altro, senza i segni del formato. */
const piano = (j) => (Array.isArray(j) ? j.map(piano).join("; ") : j && typeof j === "object" ? chiavi(j).filter((k) => j[k] !== null).map((k) => `${nome("", k)} ${piano(j[k])}`).join(" ") : S(j));
function nome(tab, k) {
  if (tab === "exercises" && k === "secondary") return s("altri muscoli");
  if ((tab === "foods" || tab === "food_units") && k === "portion_g") return s("porzione");
  return NOMI[k] ? s(NOMI[k]) : k.replaceAll("_", " ");
}

// Numeri e date interi: ciò che si arrotonda qui si confermerebbe senza saperlo.
/** «4 nov», con l'anno se non è questo. */
export const giorno = (x) => (x.length < 10 ? "—" : x.slice(0, 4) === oggi().slice(0, 4) ? dataCorta(x) : `${dataCorta(x)} ${x.slice(0, 4)}`);
export const momento = (x) => (x.length >= 16 ? `${giorno(x)}, ${x.slice(11, 16)}` : giorno(x));
/** I secondi si dicono solo se ci sono. */
export const tempo = (x) => (x < 60 ? `${x} s` : x % 60 === 0 ? durata(x) : `${durata(x)} ${x % 60} s`);
export const metri = (m) => (m >= 400 && impostazione("units.distance", "km") === "mi" ? `${n(m / 1609.344, 3)} mi` : m < 1000 ? `${n(m, 1)} m` : `${n(m / 1000, 3)} km`);
