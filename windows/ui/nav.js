// Dove si è e dove si va (MacNavigator in mac/App/MacShell.swift). Un solo oggetto per tutta la finestra.
//   nav.mostra("nutFoods")        cambia pagina; con modifiche non salvate prima decide la persona
//   nav.chiedi("food")            porta alla pagina giusta e le chiede di aprire qualcosa
//   useRichiesta({ food: () => … }) la pagina consuma la richiesta che la riguarda, una volta sola
import { useEffect } from "./terze/preact-htm.js";
import { apertura } from "./apertura.js";
import { get, leggi, scrivi, notifica, accesa, ricordo } from "./nucleo.js";

/** id: [area, titolo, pagina da cui si apre]. Nessuna pagina di professionisti. */
export const VISTE = {
  todayDay: ["today", "Oggi"],
  trainHome: ["training", "Panoramica"], trainStrength: ["training", "Pesistica"], trainCardio: ["training", "Cardio"], trainSports: ["training", "Altri sport"], trainIntervals: ["training", "Timer"], trainMobility: ["training", "Mobilità"], trainHistory: ["training", "Storico"],
  trainExercises: ["training", "Tutti gli esercizi", "trainStrength"], trainPrograms: ["training", "Schede", "trainStrength"], trainLibrary: ["training", "Libreria esercizi", "trainStrength"], trainMeasures: ["training", "Misure del corpo", "trainHome"], trainWorkout: ["training", "Seduta", "trainHome"], trainDocs: ["training", "Documenti", "trainHome"], trainTotals: ["training", "Totali importati", "trainHome"],
  nutHome: ["nutrition", "Panoramica"], nutFoods: ["nutrition", "Alimenti"], nutSaved: ["nutrition", "Ricette e pasti"], nutPlan: ["nutrition", "Piano alimentare"], nutShopping: ["nutrition", "Lista della spesa"], nutPantry: ["nutrition", "Credenza"],
  nutGoals: ["nutrition", "Obiettivi", "nutHome"], nutDocs: ["nutrition", "Documenti", "nutHome"], nutSteps: ["nutrition", "Passi", "nutHome"], nutTotals: ["nutrition", "Totali importati", "nutHome"],
  healthOverview: ["health", "Salute"], mindHome: ["mind", "Diario"], mindPlan: ["mind", "Il tuo piano", "mindHome"], mindPeople: ["mind", "Persone a cui rivolgerti", "mindHome"],
  moreHome: ["more", "Impostazioni"], aiWritten: ["more", "Scritto dalla tua IA", "moreHome"], aiLog: ["more", "Registro della tua IA", "moreHome"], settings: ["more", "Preferenze", "moreHome"],
};
export const CASA = { today: "todayDay", training: "trainHome", nutrition: "nutHome", health: "healthOverview", mind: "mindHome", more: "moreHome" };
export const TITOLI = { today: "Oggi", training: "Allenamento", nutrition: "Nutrizione", health: "Salute", mind: "Diario", more: "Impostazioni" };
/** Le parti di Allenamento: [chiave, titolo, icona, vista, descrizione] (TrainAreas.swift). */
export const PARTI = [
  ["strength", "Pesistica", "train", "trainStrength", "Schede, sedute, carichi e libreria degli esercizi."], ["cardio", "Cardio", "run", "trainCardio", "Corsa, bici, nuoto e gli altri sport di durata."], ["sports", "Altri sport", "people", "trainSports", "Calcetto, tennis, arrampicata: gli sport a cui dai tu il nome."],
  ["mobility", "Mobilità", "body", "trainMobility", "Sequenze di allungamento, guidate posizione per posizione."], ["intervals", "Timer", "timer", "trainIntervals", "Tabata, EMOM, AMRAP, For Time e i tuoi intervalli."],
];
export const SCHEDE = {
  training: [["trainHome", "Panoramica"], ...PARTI.map((p) => [p[3], p[1]]), ["trainHistory", "Storico"]],
  nutrition: [["nutHome", "Panoramica"], ["nutFoods", "Alimenti"], ["nutSaved", "Ricette"], ["nutPlan", "Piano alimentare"], ["nutShopping", "Spesa"], ["nutPantry", "Credenza"]],
};
export const parteAccesa = (p) => accesa("training.area." + p);
export const sportAcceso = (x) => accesa("training.sport." + x);
export const areaDi = (v) => VISTE[v]?.[0] ?? "today";
export const inSchede = (v) => (SCHEDE[areaDi(v)] ?? []).some(([x]) => x === v);
/** Aspetto › Aree visibili può nascondere Allenamento, Nutrizione, Salute e Diario. */
export const aree = () => Object.keys(CASA).filter((a) => a === "today" || a === "more" || accesa("areas." + a));
/** Testata con le schede: il titolo è quello dell'area. */
export const titoloDi = (v) => (inSchede(v) ? TITOLI[areaDi(v)] : VISTE[v][1]);
/** [testo, funzione] per la freccia indietro, oppure nulla. */
export const ritorno = (v) => { const p = VISTE[v]?.[2]; return p ? [p === CASA[areaDi(v)] ? TITOLI[areaDi(v)] : VISTE[p][1], () => nav.mostra(p)] : null; };

/** Con il testo di Windows ingrandito fino al doppio la pagina resta stretta: la barra si riduce da sola. Chi la apre lo fa solo per quel momento. Il Mac non arriva mai a queste larghezze. */
const poco = globalThis.matchMedia?.("(max-width: 760px)"), barraRidotta = () => !!poco?.matches || ricordo.leggi("desk.sidebar") === "1";
poco?.addEventListener?.("change", () => { nav.stretta = barraRidotta(); notifica(); });

const VA = { meal: "nutHome", food: "nutHome", weight: "nutHome", appointment: "healthOverview", deadline: "healthOverview", measure: "healthOverview", visit: "healthOverview", salute: "healthOverview", checkin: "mindHome", write: "mindHome", pause: "mindHome", impostazione: "moreHome", acqua: "nutHome", digiuno: "nutHome", scheda: "trainPrograms", nuovaScheda: "trainPrograms", esercizio: "trainExercises", palestra: "trainStrength" };
export const nav = {
  vista: "todayDay", settimana: 0, giorno: 0, mente: 0, richiesta: null, bozzeMente: {}, palette: false, tasti: false, stretta: barraRidotta(),
  get area() { return areaDi(this.vista); },
  async arriva(v) {
    if (!VISTE[v]) v = "todayDay";
    // «Seduta» esiste solo con una seduta aperta.
    if (v === "trainWorkout" && !(await leggi("training.workout.active"))) v = "trainHome";
    this.vista = v;
    if (!window.__TAURI__) history.replaceState(null, "", location.pathname + location.search + "#" + v);
    notifica();
  },
  mostra(v) { return new Promise((ok) => apertura.lascia(() => ok(this.arriva(v)), ok)); },
  vai(area) { return this.mostra(CASA[area]); },
  /** tipo: session, resume, activity, meal, food, weight, appointment, deadline, measure, visit, checkin, write, pause, impostazione… `dato` è l'id o ciò che serve. */
  chiedi(tipo, dato) {
    apertura.lascia(async () => {
      if (tipo === "session") { if (await scrivi("training.workout.start", { program_day_id: dato })) this.arriva("trainWorkout"); return; }
      if (tipo === "resume") return this.arriva("trainWorkout");
      const v = tipo === "activity" ? (parteAccesa("cardio") || !parteAccesa("sports") ? "trainCardio" : "trainSports") : VA[tipo];
      if (!VISTE[v]) return this.arriva("todayDay");   // una richiesta che nessuno conosce non resta in sospeso
      if (v === "nutHome") this.giorno = 0; if (v === "mindHome") this.mente = 0;
      this.richiesta = { tipo, dato }; this.arriva(v);
    });
  },
  /** Un giorno in Nutrizione e nel Diario, una settimana nel piano. Altrove non c'è un giorno da cambiare. */
  passo(di) {
    apertura.lascia(() => {
      const v = this.vista;
      if (this.area === "mind") { this.mente = Math.min(0, this.mente + di); this.arriva("mindHome"); }
      else if (v === "nutPlan") this.settimana += di;
      else if (v === "nutFoods" || v === "nutSaved") this.giorno += di;
      else if (this.area === "nutrition" && v !== "nutShopping" && v !== "nutPantry") { this.giorno += di; this.arriva("nutHome"); }
      notifica();
    }, undefined, true);   // cambia il giorno, non la pagina: ciò che si sta scrivendo lì resta
  },
  oggi() { apertura.lascia(() => { this.settimana = this.giorno = this.mente = 0; notifica(); }, undefined, true); },
  barra() { this.stretta = !this.stretta; if (!poco?.matches) ricordo.scrivi("desk.sidebar", this.stretta ? "1" : null); notifica(); },
};
/** mappa: { tipo: (dato) => … }. La richiesta si prende una volta sola. */
export function useRichiesta(mappa, viva = true) { useEffect(() => { const r = nav.richiesta; if (viva && r && mappa[r.tipo]) { nav.richiesta = null; mappa[r.tipo](r.dato); } }); }
