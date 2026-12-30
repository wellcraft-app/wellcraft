import SwiftUI

// Rotte dell'area Nutrizione: ogni schermata sotto la radice si apre con router.open("id") (pagina, barra nascosta).
// L'id è `nome~chiave=valore…` (vedi NutRoute).
//
// Nomi: ingresso · giorno · pasto · aggiungi · scheda · veloce · codice · nuovo · ricetta · salvati · salvato · spesa · obiettivi · profilo ·
//       settimana · calcolo · piano · vuoto
// Dal 10-12-2026: cruscotto · diario · strategia · registra~tab=… · scorciatoie · personalizza · passi · controllo · programma · peso-obiettivo.
// Per i confronti con il design: s1…s9 (alias), codice-permesso, codice-trovato, codice-nontrovato, nuovo-esempio,
//       obiettivi-nascosti, piano-acceso, calcolo.
// Guida e credenza: obiettivi-guida · piano-guida · pianifica · credenza · credenza-aggiungi · credenza-voce~id=N.

struct NutritionScreen: View {
    let id: String
    var body: some View {
        let r = NutRoute(id)
        switch r.name {
        #if os(iOS)
        case "ingresso": NutritionPhonePage()
        #else
        case "ingresso": NutritionView()
        #endif
        case "cruscotto": NutritionView(forced: .dashboard)
        case "diario": NutritionView(forced: .diary)
        case "strategia": NutritionView(forced: .strategy)
        case "registra": NutLoggerScreen(route: r)
        case "scorciatoie": NutShortcutsScreen(route: r)
        case "personalizza": NutCustomizeScreen(shortcuts: r["group"] == "shortcuts")
        case "passi": NutStepsScreen()
        case "controllo": NutCheckinScreen()
        case "programma": NutProgramScreen()
        case "peso-obiettivo": NutWeightGoalScreen(route: r)
        case "vuoto": NutDiaryScreen(date: CoreStore.shared.today, root: true, forceEmpty: true)
        case "obiettivi-nascosti": NutDiaryScreen(date: CoreStore.shared.today, root: true, hideNumbers: true)
        case "giorno": NutDayScreen(date: r["date"] ?? CoreStore.shared.today)
        case "pasto": NutMealScreen(meal: r["meal"] ?? L10n.s("Cena"), date: r["date"] ?? CoreStore.shared.today)
        case "aggiungi": NutAddScreen(route: r)
        case "scheda": NutFoodScreen(route: r)
        case "veloce": NutQuickScreen(route: r)
        case "codice": NutBarcodeScreen(route: r)
        case "codice-permesso": NutBarcodeScreen(route: r, preview: "permesso")
        case "codice-trovato": NutBarcodeScreen(route: r, preview: "trovato")
        case "codice-nontrovato": NutBarcodeScreen(route: r, preview: "nontrovato")
        case "etichetta": NutLabelScreen(route: r)
        case "etichetta-letta": NutLabelScreen(route: r, sample: ["Valori nutrizionali medi per 100 g", L10n.s("Energia 1650 kJ / 395 kcal"), "Grassi 9,5 g", "di cui acidi grassi saturi 1,2 g", "Carboidrati 66 g", "di cui zuccheri 5 g", "Fibre 3,5 g", "Proteine 10 g", "Sale 1,1 g"])
        case "nuovo": NutNewFoodScreen(route: r)
        case "nuovo-esempio": NutNewFoodScreen(route: NutRoute("nuovo~demo=1~name=Biscotti%20della%20casa~barcode=8001234567890"))
        case "ricetta": NutRecipeScreen(route: r)
        case "salvati": NutSavedScreen(route: r)
        case "salvato": NutSavedMealScreen(route: r)
        case "spesa": NutShoppingScreen()
        case "obiettivi": NutGoalsScreen()
        case "profilo": NutProfileScreen()
        case "settimana": NutWeekScreen()
        case "calcolo": NutCalcScreen()
        case "piano": NutPlanScreen(route: r)
        case "piano-guida": NutPlanChooserScreen()
        case "pianifica": NutPlannerScreen()
        case "obiettivi-guida": NutGoalsGuideScreen()
        case "credenza": NutPantryScreen()
        case "credenza-aggiungi": NutPantryAddScreen(route: r)
        case "credenza-voce": NutPantryItemScreen(route: r)
        case "piano-acceso": NutPlanScreen(route: NutRoute("piano~show=on"))
        default: NutScreen(title: "Nutrizione") { NutCard(pad: true) { NutEmpty(icon: "food", title: "Schermata non trovata", text: id) } }
        }
    }
}
