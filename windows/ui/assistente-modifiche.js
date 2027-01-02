// Dalle righe cambiate nell'archivio, che manda il server, a ciò che la persona legge (mac/App/AssistantChanges.swift). Una tabella che qui non si
// conosce si mostra lo stesso, con i suoi campi: niente si scrive senza comparire.
import { s, f, locale, specie } from "./lingua.js";
import { n, kg, kcal, durata, formatta, dataAnno, mese, quanti } from "./formati.js";
import { leggi } from "./nucleo.js";
import { S, T, D, I, vero, unisci, resto, cambiati, giorno, momento, tempo, metri, FERMI, TABELLE } from "./assistente-campi.js";
import { op } from "./assistente-pagine.js";

const n3 = (v) => n(v, 3), TERNE = { weight: "Peso", waist: "Vita", chest: "Torace", hips: "Fianchi", arm: "Braccio", thigh: "Coscia", body_fat: "Grasso corporeo" };
const MISURE = { weight: "Peso", pressure: "Pressione", sleep: "Sonno", heart_rate: "Frequenza cardiaca", glucose: "Glicemia", temperature: "Temperatura", spo2: "Saturazione" };
const TIMER = { fortime: "For Time", amrap: "AMRAP", emom: "EMOM", tabata: "Tabata", mixed: "Misto" };
const DIARIO = { journal: "Scrittura", thought_dump: "Pensiero libero", gratitude: "Gratitudine", values: "Cosa voglio", evening: "Prima di dormire", breathing: "Respiro", pause: "Pausa" };
const SU_DI_TE = { allergy: "Allergia", intolerance: "Intolleranza", condition: "Condizione", surgery: "Intervento o ricovero", family: "Familiarità", donation: "Donazione", other: specie("Altro") };
const leggiJ = (x) => { try { return JSON.parse(x); } catch { return null; } };
const tab = (c) => S(c.table), raggruppa = (l, k) => { const m = new Map(); for (const x of l) { const v = k(x); if (!m.has(v)) m.set(v, []); m.get(v).push(x); } return m; };

/** Righe di servizio, che accompagnano una voce già mostrata. */
const nascosta = (c) => ["catalog_adopted", "trash", "health_trash"].includes(tab(c)) || (tab(c) === "settings" && c.row?.key === "import.last") || (c.op === "update" && !diversi(c).length);   // solo le colonne che dicono chi ha scritto: per la persona è tutto come prima
/** Di chi è una riga: se il suo contenitore nasce o sparisce con lei, si racconta con lui. */
const DENTRO = { program_days: ["programs", "program_id"], program_exercises: ["program_days", "day_id"], program_targets: ["program_days", "day_id"], workout_sets: ["workouts", "workout_id"],
  recipe_items: ["recipes", "recipe_id"], pantry_moves: ["pantry_items", "item_id"], visit_prep: ["appointments", "appointment_id"], food_units: ["foods", "food_id"] };
const lato = (c) => (c.op === "delete" ? c.before : c.row) ?? {};
function detta(c, tutte) { const su = DENTRO[tab(c)], id = su && I(lato(c)[su[1]]); return c.op !== "update" && !!su && id !== null && tutte.some((x) => tab(x) === su[0] && x.op === c.op && I(x.row_id) === id); }
const sue = (t, c, tutte) => (DENTRO[t] ? tutte.filter((x) => tab(x) === t && x.op === c.op && I(lato(x)[DENTRO[t][1]]) === I(c.row_id)).sort((a, b) => (I(lato(a).position) ?? 0) - (I(lato(b).position) ?? 0)) : []);
const riga = (title, sub, area, kind, altro = {}) => ({ id: crypto.randomUUID(), title, sub, area, kind, ...altro });

/** Un'eliminazione vera, che passa dal cestino: togliere un esercizio da una scheda non lo è. */
export const elimina = (passi) => (passi ?? []).some((x) => op(S(x.command).replaceAll(".", "_")) === "delete");
/** La scheda scritta, se dopo c'è ancora. */
export function scheda(modifiche) {
  const l = modifiche.filter((c) => ["programs", "program_days", "program_exercises", "program_targets"].includes(tab(c)));
  if (l.some((c) => tab(c) === "programs" && c.op === "delete")) return null;
  return I((l.find((c) => tab(c) === "programs" && c.op === "insert") ?? l.find((c) => I(c.row?.active) === 1) ?? l[0])?.program_id);
}

/** Ciò che le parole chiedono al nucleo: i nomi degli alimenti dentro i pasti salvati e l'unità di una voce della dispensa. */
async function contesto(modifiche) {
  const c = { alimenti: {}, unita: {} };
  for (const x of modifiche.filter((m) => tab(m) === "saved_meals")) for (const r of [x.row, x.before]) for (const i of [leggiJ(S(r?.items)) ?? []].flat()) if (!(i.food_id in c.alimenti)) c.alimenti[i.food_id] = S((await leggi("nutrition.foods.get", { id: i.food_id ?? 0 }))?.name);
  if (modifiche.some((m) => tab(m) === "pantry_moves")) for (const v of (await leggi("pantry.list")) ?? []) c.unita[v.id] = S(v.unit);
  return c;
}
/** Le righe della scheda da confermare. */
export async function righe(modifiche) {
  const cx = await contesto(modifiche), serieDi = raggruppa(modifiche.filter((c) => tab(c) === "workout_sets" && c.op === "insert"), (c) => I(c.row?.workout_id) ?? 0), fuori = [], dette = new Set(), spostati = new Set();
  for (const c of modifiche) {
    if (nascosta(c) || detta(c, modifiche)) continue;
    const t = tab(c), cosa = c.op;
    if (t === "programs" && cosa !== "update") { fuori.push(...programma(c, modifiche)); continue; }
    if (t === "program_days" && cosa !== "update") { fuori.push(giornata(c, modifiche, T(c.about))); continue; }
    if (t === "program_exercises" && cosa === "update" && diversi(c).join() === "position") {
      // Spostati perché ne entra o ne esce uno: si vede già. Altrimenti si dice una volta per giorno.
      const g = I(c.row?.day_id); if (g === null || spostati.has(g)) continue;
      spostati.add(g);
      const pari = modifiche.filter((x) => tab(x) === t && I(lato(x).day_id) === g);
      if (pari.some((x) => x.op !== "update")) continue;
      fuori.push(riga(s("Ordine degli esercizi"), pari.filter((x) => diversi(x).includes("position")).map((x) => `${s(S(x.name))}: ${S(x.before?.position)} → ${S(x.row?.position)}`).join("\n"), "training", "change", { about: T(c.about) }));
      continue;
    }
    if (t === "workout_sets" && cosa === "insert" && I(c.row?.workout_id) !== null) {
      const w = I(c.row.workout_id);
      if (modifiche.some((x) => tab(x) === "workouts" && x.op === "insert" && I(x.row_id) === w)) continue;
      if (!dette.has(w)) { dette.add(w); fuori.push(...alzate(serieDi.get(w) ?? [])); }
      continue;
    }
    // Prima la seduta con ciò che la riguarda, poi gli esercizi.
    if (t === "workouts" && cosa === "insert" && serieDi.has(I(c.row_id))) { fuori.push(voce(c, modifiche, cx), ...alzate(serieDi.get(I(c.row_id)))); continue; }
    fuori.push({ ...voce(c, modifiche, cx), page: pagina(c) });
  }
  return fuori;
}
/** La scheda di Nutrizione dove si vede. */
function pagina(c) {
  const t = tab(c);
  if (t.startsWith("pantry")) return "nutPantry"; if (t.startsWith("shopping")) return "nutShopping"; if (t.startsWith("plan_")) return "nutPlan";
  if (t === "nutri_prefs") { const k = S(lato(c).key); return k.startsWith("water") ? "nutHydration" : k.startsWith("fast") ? "nutFast" : "nutGoals"; }
  return { foods: "nutFoods", food_units: "nutFoods", recipes: "nutSaved", recipe_items: "nutSaved", saved_meals: "nutSaved", goals: "nutGoals", goal_days: "nutGoals", water: "nutHydration" }[t] ?? null;
}

/** Una scheda intera: il nome, le settimane e, giorno per giorno, gli esercizi. */
function programma(c, tutte) {
  const giorni = sue("program_days", c, tutte), r = lato(c), w = I(r.cycles) ?? 0, via = c.op === "delete";
  const misura = unisci(w > 0 && quanti(w, "1 settimana", "%lld settimane"), quanti(giorni.length, "1 giorno", "%lld giorni"), s(S(r.goal)));
  const testa = riga(S(r.name), unisci(s("Scheda"), misura, resto(r, c, (x) => `${S(x.name)}|${S(x.cycles)}|${S(x.goal)}`)), "training", via ? "remove" : "add");
  return via ? [testa] : [testa, ...giorni.map((g) => ({ ...giornata(g, tutte, null), kind: null }))];
}
function giornata(c, tutte, about) {
  const esercizi = sue("program_exercises", c, tutte), valori = sue("program_targets", c, tutte), chi = (x) => S(lato(x).exercise_id);
  const l = esercizi.map((x) => unisci(s(S(x.name)), serie(lato(x)), resto(lato(x), x, serie, ["day_id"]), valori.filter((v) => chi(v) === chi(x)).map(dentro)));
  // Valori propri di un esercizio che non è fra le righe nuove del giorno.
  const sciolti = valori.filter((v) => !esercizi.some((x) => chi(x) === chi(v))).map((v) => unisci(s(S(v.name)), dentro(v)));
  const altro = resto(lato(c), c, (r) => S(r.name));
  return riga(s(S(lato(c).name)), [altro, ...(l.length || sciolti.length ? [...l, ...sciolti] : [s("Riposo")])].filter(Boolean).join("\n"), "training", c.op === "delete" ? "remove" : "add", { about });
}
/** Una voce raccontata dentro un'altra, che la nomina già. */
function dentro(x) {
  const t = tab(x), su = DENTRO[t]?.[1] ?? "", r = lato(x), w = parole(t, r, x, VUOTO), di = resto(r, x, (y) => { const p = parole(t, y, x, VUOTO); return `${p[0]}|${p[1]}`; }, [su]);
  if (t === "recipe_items") return unisci(w[0], di);
  if (t === "visit_prep") return unisci(w[0], w[1], di);
  if (t === "pantry_moves") return resto(r, x, (y) => S(y.delta), [su]);
  return unisci(w[1], di);
}
const VUOTO = { alimenti: {}, unita: {} };
/** «4 × 6–8, RIR 2, 70 kg, pausa 120 s». */
function serie(r) {
  const da = I(r.reps_min) ?? 0, a = I(r.reps_max) ?? da, carico = D(r.load_kg) ?? 0;
  return unisci(`${I(r.sets) ?? 0} × ${da === a ? da : `${da}–${a}`}`, I(r.rir) !== null && `RIR ${I(r.rir)}`, carico > 0 && kg(carico), I(r.rest_s) !== null && f("pausa %lld s", I(r.rest_s)));
}
/** Una riga per esercizio: «Panca piana», «3 × 8 con 70 kg». */
function alzate(l) {
  return [...raggruppa(l, (x) => S(x.name))].map(([nome, tutte]) => {
    const r = tutte.map((x) => x.row ?? {}), reps = r.map((x) => I(x.reps) ?? 0), carichi = new Set(r.map((x) => D(x.load_kg) ?? 0)), carico = [...carichi][0] ?? 0;
    const che = new Set(reps).size === 1 && carichi.size === 1 ? (carico > 0 ? f("%lld × %lld con %@", r.length, reps[0], kg(carico)) : `${r.length} × ${reps[0]}`) : r.map((x) => ((D(x.load_kg) ?? 0) > 0 ? `${I(x.reps) ?? 0} × ${kg(D(x.load_kg))}` : `${I(x.reps) ?? 0}`)).join(", ");
    // Il numero della serie si dice solo se non è quello dell'elenco; il resto una volta sola, se è uguale per tutte.
    const piane = r.every((x, i) => (I(x.set_index) ?? 0) === i + 1), di = tutte.map((x) => resto(x.row ?? {}, x, (y) => `${S(y.reps)}|${D(y.load_kg) ?? 0}`, piane ? ["set_index"] : []));
    const poi = new Set(di).size === 1 ? di[0] : di.map((x, i) => x && `${f("serie %lld", i + 1)}: ${x}`).filter(Boolean).join("\n");
    return riga(s(nome), [che, poi].filter(Boolean).join(poi.includes("\n") ? "\n" : ", "), "training", "add", { about: T(tutte[0]?.about) });
  });
}

function voce(c, tutte, cx) {
  const t = tab(c), via = c.op === "delete", about = T(c.about);
  // Un obiettivo già in vigore cambia, anche se nell'archivio è una riga nuova con la sua data.
  const da = via || !(["goals", "goal_days"].includes(t) || c.row?.key === "water_goal_ml") ? null : c.before ?? c.replaces ?? null;
  const ora = parole(t, (via ? c.before : c.row) ?? {}, c, cx, false, da), di = (r) => { const w = parole(t, r, c, cx); return `${w[0]}|${w[1]}`; };
  // Quanto ce n'è sta nei movimenti, che si raccontano con la voce.
  if (t === "pantry_items" && c.op !== "update") { const q = sue("pantry_moves", c, tutte).reduce((a, x) => a + (D(lato(x).delta) ?? 0), 0); if (q > 0) ora[1] = unisci(`${n(q, 2)} ${s(S(lato(c).unit))}`, ora[1]); }
  if (c.op !== "update") {
    const altri = t === "workouts" || (via && t === "pantry_items") ? [] : Object.keys(DENTRO).sort().filter((k) => DENTRO[k][0] === t).flatMap((k) => sue(k, c, tutte)).map(dentro);
    // Di una seduta eliminata si dice quante serie aveva.
    const perse = via && t === "workouts" ? sue("workout_sets", c, tutte).length : 0;
    ora[1] = [unisci(ora[1], resto(lato(c), c, di), perse > 0 && quanti(perse, "1 serie", "%lld serie")), ...altri].filter(Boolean).join("\n");
  }
  if (via) return riga(ora[0], ora[1], ora[2], "remove", { about });
  if (c.op !== "update") return riga(ora[0], ora[1], ora[2], da ? "change" : "add", { about });
  if (riordinata(c)) return riga(s("Segna la nota come riordinata"), `«${S(c.row?.text)}»`, ora[2], "change");
  const era = parole(t, c.before ?? {}, c, cx, true);
  // «2.200 → 2.222 kcal» dice già com'era.
  const prima = da ? "" : [era[0] === ora[0] ? "" : era[0], era[1] === ora[1] ? "" : era[1]].filter(Boolean).join(", ");
  // Un campo che le parole sopra non dicono si mostra in fondo, prima e dopo. Se cambia anche il nome, il nuovo si dice accanto al vecchio; ciò che si perde si dice sempre.
  const mancano = perduti(c), poi = cambiati(c, diversi(c), mancano.map((x) => x[0]), di), adesso = unisci(era[0] === ora[0] ? "" : ora[0], ora[1], mancano.map((x) => x[1]));
  return riga(ora[0], [adesso, poi].filter(Boolean).join("\n"), ora[2], "change", { old: prima || null, about });
}

/** I valori che c'erano e non ci sono più, con le loro parole. Gli altri li dice `cambiati`. */
function perduti(c) {
  const era = c.before ?? {}, ora = c.row ?? {};
  const dice = { rir: "senza RIR", rest_s: "pausa non indicata", superset: "fuori dalla superserie", custom: "senza valori propri", weeks: "senza valori propri", set_list: "senza valori propri", note: "nota tolta", expires: "scadenza tolta",
    load_kg: (D(era.load_kg) ?? 0) === 0 ? null : tab(c) === "program_exercises" ? "carico da scegliere" : "carico tolto" };
  return Object.keys(era).sort().filter((k) => !FERMI.has(k) && S(era[k]) !== "" && (S(ora[k]) === "" || (k === "load_kg" && (D(era[k]) ?? 0) > 0 && (D(ora[k]) ?? 0) === 0)) && dice[k]).map((k) => [k, s(dice[k])]);
}
const riordinata = (c) => ["quick_notes", "journal"].includes(tab(c)) && c.before?.sorted === "open" && c.row?.sorted === "done" && S(c.row.text) === S(c.before.text);
const diversi = (c) => [...new Set([...Object.keys(c.row ?? {}), ...Object.keys(c.before ?? {})])].filter((k) => !FERMI.has(k) && S(c.row?.[k]) !== S(c.before?.[k])).sort();

/** Titolo, dettaglio e area di una riga dell'archivio. `da`: l'obiettivo che c'era, per «prima → dopo». */
function parole(t, r, c, cx, era = false, da = null) {
  const nota = T(r.note), nome = s((era ? T(c.was) : null) ?? S(c.name)), g = (k) => giorno(S(r[k])), v3 = (k) => n3(D(r[k])), se = (k, fai) => (T(r[k]) === null ? null : fai(S(r[k]))), int = (k, fai) => (I(r[k]) === null ? null : fai(I(r[k])));
  const num = (k) => { const v = D(r[k]), o = da ? D(da[k]) : null; return o === null || o === v ? n3(v) : `${n3(o)} → ${n3(v)}`; };
  const macro = () => f("proteine %@ g, carboidrati %@ g, grassi %@ g", num("protein"), num("carbs"), num("fat"));
  const cento = () => f("%@ per 100 g", `${v3("kcal")} kcal`);
  switch (t) {
    // Schede
    case "programs": return [S(r.name), unisci(s(vero(r.active) ? "Scheda attiva" : "Scheda non attiva"), se("goal", s), int("cycles", (w) => quanti(w, "1 settimana", "%lld settimane"))), "training"];
    case "program_days": return [s(S(r.name)), s(r.kind === "rest" ? "Riposo" : "Giorno della scheda"), "training"];
    case "program_exercises": return [nome, unisci(serie(r), se("superset", (x) => f("superserie %@", x)), r.custom != null && s("con valori propri")), "training"];
    case "program_targets": return [nome, unisci(r.weeks != null && s("settimane con valori propri"), r.set_list != null && s("serie con valori propri"), nota), "training"];
    case "workout_sets": { const q = D(r.load_kg) ?? 0; return [nome, unisci(f("serie %lld", I(r.set_index) ?? 0), int("reps", (x) => (q > 0 ? f("%lld ripetizioni con %@", x, kg(q)) : f("%lld ripetizioni", x))), int("rir", (x) => `RIR ${x}`), nota), "training"]; }
    case "gyms": return [S(r.name), unisci(s("Palestra"), vero(r.active) && s("in uso")), "training"];
    case "stretch_routines": { const l = leggiJ(S(r.items)); return [S(r.name), unisci(s("Sequenza di mobilità"), l && quanti(l.length ?? 0, "1 posizione", "%lld posizioni")), "training"]; }
    case "timer_presets": return [S(r.name), unisci(s("Timer"), TIMER[r.mode] && s(TIMER[r.mode]), int("rounds", (x) => x > 1 && f("%lld giri", x))), "training"];
    // Peso e misure: il valore e basta
    case "body_metrics": return [`${s(TERNE[r.kind] ?? "Misura del corpo")}: ${v3("value")} ${S(r.unit)}`, unisci(g("date"), nota), "training"];
    case "weight_goals": return [s("Obiettivo di peso"), unisci(f("da %@ a %@", kg(D(r.start_kg)), kg(D(r.target_kg))), f("dal %@", g("start_date")), se("ended_on", (x) => f("chiuso il %@", giorno(x)))), "nutrition"];
    // Obiettivi, acqua, dispensa, ricette
    case "water": return [s("Acqua"), unisci(`${v3("ml")} ml`, g("date")), "nutrition"];
    case "goals": return [s("Obiettivi del giorno"), unisci(`${num("kcal")} kcal`, macro(), f("dal %@", g("date_from")), vero(da?.days_dropped) && s("uguali per tutti i giorni, al posto di quelli per giorno della settimana")), "nutrition"];
    case "goal_days": { const w = I(r.weekday) ?? 1, x = formatta(new Date(2024, 0, 7 + (((w % 7) + 7) % 7), 12), { weekday: "long" }); return [x.charAt(0).toLocaleUpperCase(locale) + x.slice(1), unisci(`${num("kcal")} kcal`, macro(), f("dal %@", g("date_from"))), "nutrition"]; }
    case "nutri_prefs":
      if (r.key === "water_goal_ml") return [s("Obiettivo di acqua"), `${num("value")} ml`, "nutrition"];
      if (r.key === "meal_shares") return [s("Energia per pasto"), ["Colazione", "Pranzo", "Cena", "Spuntino"].slice(0, (leggiJ(S(r.value)) ?? []).length).map((x, i) => `${s(x)} ${n3(leggiJ(S(r.value))[i])}%`).join(", "), "nutrition"];
      break;
    case "recipes": return [S(r.name), unisci(s("Fra le tue ricette"), D(r.servings) !== null && f("%@ porzioni", v3("servings")), nota), "nutrition"];
    case "recipe_items": return [`${nome}, ${v3("grams")} g`, s("Ingrediente"), "nutrition"];
    case "saved_meals": return [S(r.name), unisci(s("Fra i pasti salvati"), (leggiJ(S(r.items)) ?? []).map((i) => `${s(cx.alimenti[i.food_id] || "Alimento")} ${n3(D(i.grams))} g`).join(", ")), "nutrition"];
    case "plan_items": return [`${S(r.name)}, ${v3("grams")} g`, unisci(s("Piano"), s(S(r.meal)), g("date"), T(r.time)), "nutrition"];
    case "plan_meta": return [s("Piano alimentare"), s(vero(r.enabled) ? "Acceso" : "Spento"), "nutrition"];
    case "pantry_items": return [S(r.name), unisci(se("place", s), se("expires", (x) => f("scade il %@", giorno(x))), nota), "nutrition"];
    case "pantry_moves": { const q = D(r.delta) ?? 0; return [nome, unisci(s("Dispensa"), `${q > 0 ? "+" : "−"}${n3(Math.abs(q))} ${cx.unita[r.item_id] ?? ""}`.trim()), "nutrition"]; }
    case "shopping_checked": return [S(r.name), s("Preso, nella lista della spesa"), "nutrition"];
    case "food_units": return [nome, `1 ${s(S(r.unit))} = ${v3("grams")} g`, "nutrition"];
    // Visite, documenti, sonno
    case "visit_prep": return [`«${S(r.text)}»`, unisci(s({ question: "Domanda", symptom: "Sintomo", document: "Documento", medication: "Farmaco" }[r.kind] ?? "Voce"), vero(r.done) && s("fatto")), "health"];
    case "documents": return [S(r.title), unisci(s("Documento"), s(S(r.kind)), g("date"), T(r.facility), T(r.tags), nota), "health"];
    case "mind_sleep": return [s("Ore di sonno"), unisci(int("minutes", (x) => durata(x * 60)), T(r.start_at) !== null && T(r.end_at) !== null && `${momento(r.start_at)} – ${momento(r.end_at)}`, g("date")), "mind"];
    case "diary": return [`${s(S(c.name))}, ${v3("grams")} g`, unisci(s(S(r.meal)), g("date"), T(r.time), c.op !== "update" && D(c.kcal) !== null && kcal(D(c.kcal)), r.status === "planned" && s("previsto")), "nutrition"];
    case "quick_entries": return [unisci(T(r.label) ?? s("Voce veloce"), D(r.grams) !== null && `${v3("grams")} g`), unisci(s(S(r.meal)), g("date"), T(r.time), `${v3("kcal")} kcal`, macro(), vero(r.estimated) && s("valori stimati")), "nutrition"];
    case "foods": return [s(S(r.name)), c.op === "insert" ? unisci(s("Si aggiunge ai tuoi alimenti"), cento()) : unisci(s("Alimento"), T(r.brand), cento()), "nutrition"];
    case "shopping_extra": return [S(r.name), unisci(s("Lista della spesa"), T(r.quantity)), "nutrition"];
    case "exercises": return [s(S(r.name)), unisci(s(c.op === "insert" ? "Si aggiunge ai tuoi esercizi" : "Esercizio"), se("muscle", specie), se("equipment", specie)), "training"];
    case "workouts": return [s(S(r.name)), unisci(momento(S(r.started_at)), int("duration_s", tempo), D(r.distance_m) !== null && metri(D(r.distance_m)), nota), "training"];
    case "measurements": return [`${s(MISURE[r.kind] ?? S(r.kind))}: ${v3("value")}${D(r.value2) !== null ? "/" + v3("value2") : ""} ${S(r.unit)}`, unisci(momento(S(r.at)), nota), "health"];
    case "appointments": return [S(r.title), unisci(momento(S(r.starts_at)), r.status === "cancelled" ? s("annullato") : r.status === "done" && s("fatto"), int("minutes", (x) => `${x} min`), se("kind", s), T(r.professional), T(r.place), int("reminder_min", (x) => f("promemoria %lld minuti prima", x)), nota), "health"];
    case "deadlines": return [S(r.title), unisci(s("Scadenza"), g("due"), s(S(r.kind)), int("repeat_months", (x) => f("ogni %lld mesi", x)), int("remind_days", (x) => f("promemoria %lld giorni prima", x)), nota), "health"];
    // Le cinque funzioni dei registri: le parole e i numeri come sono scritti, senza commenti.
    case "medicines": return [S(r.name), unisci(s(r.kind === "supplement" ? "Integratore" : "Farmaco"), dose(r), s({ current: "In corso", ended: "Concluso", never: "Mai iniziato" }[r.status] ?? "In corso"), nota), "health"];
    case "about_me": return [S(r.text), unisci(s(SU_DI_TE[r.kind] ?? specie("Altro")), se("date", (x) => (x.length === 4 ? x : x.length === 7 ? mese(x + "-01") : dataAnno(x))), nota), "health"];
    case "body_composition": return [s("Composizione corporea"), unisci(g("date"), T(r.method), nota), "health"];
    case "day_totals": return [s("Totale di un giorno"), unisci(g("date"), cibo(r), fonte(r), nota), "nutrition"];
    case "exercise_totals": return [S(r.name), unisci(s("Totale di un esercizio"), g("date"), lavoro(r), fonte(r), nota), "training"];
    case "journal": return [s("Nota di Salute"), `«${S(r.text)}»`, "health"];
    case "quick_notes": return [s("Nota"), `«${S(r.text)}»`, T(r.area) ?? "today"];
    case "mind_entries": return [s(DIARIO[r.kind] ?? "Scrittura"), unisci(g("date"), int("minutes", (x) => `${x} min`), se("title", (x) => `«${x}»`), S(r.body) && `«${S(r.body)}»`, T(r.tags)), "mind"];
    case "mind_checkins": return [f("Check-in del %@", g("date")), unisci([["mood", "Umore"], ["energy", "Energia"], ["stress", "Stress"], ["sleep", "Come hai dormito"], ["mental_load", "Pensieri per la testa"]].map(([k, x]) => int(k, (v) => `${s(x)} ${v}`)), nota !== null && `«${nota}»`, T(r.tags)), "mind"];
  }
  return [TABELLE[t] ? s(TABELLE[t]) : t, "", area(t)];
}
const punti = (...x) => x.filter(Boolean).join(" · "), fonte = (r) => (["", "manual"].includes(S(r.source)) ? s("Scritto a mano") : S(r.source));
/** «una e mezza compresse · a colazione»: le parole della persona, una dopo l'altra. L'unità non si ripete. */
const dose = (m) => { const d = S(m.dose), u = S(m.unit); return punti(!d ? u : !u || d.toLowerCase().includes(u.toLowerCase()) ? d : `${d} ${u}`, S(m.taken)); };
/** «1.850 kcal · Proteine 90 g · Grassi 60 g»: ciò che manca non si scrive. */
const cibo = (r) => punti(`${n(Math.round(D(r.kcal) ?? 0), 0)} kcal`, ...[["Proteine", "protein"], ["Carboidrati", "carbs"], ["Grassi", "fat"]].map(([t, k]) => D(r[k]) !== null && `${s(t)} ${n(D(r[k]), 1)} g`));
const lavoro = (r) => punti(I(r.sets) !== null && quanti(I(r.sets), "1 serie", "%lld serie"), I(r.reps) !== null && f("%lld rip.", I(r.reps)), D(r.max_kg) !== null && f("carico più alto %@", kg(D(r.max_kg))), D(r.volume_kg) !== null && f("volume %@ kg", n(D(r.volume_kg), 0)), I(r.seconds) !== null && tempo(I(r.seconds)));

function area(t) {
  if (t.startsWith("mind_")) return "mind";
  if (/^(pantry|plan_|shopping)/.test(t) || ["nutri_prefs", "food_units", "goals", "goal_days", "water", "saved_meals", "recipes", "recipe_items", "day_totals"].includes(t)) return "nutrition";
  if (/^(program|workout)/.test(t) || t === "exercise_totals") return "training";
  return ["documents", "visit_prep", "body_metrics", "weight_goals", "medicines", "about_me", "body_composition"].includes(t) ? "health" : "today";
}
