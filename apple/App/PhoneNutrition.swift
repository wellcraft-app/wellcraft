#if os(iOS)
import SwiftUI

// Nutrizione sul telefono: i riquadri sono quelli del Mac. Qui sta solo ciò che su un telefono è diverso:
// l'azione principale fissa in basso, sotto il pollice.

struct PhoneNutrition: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var nav = MacNavigator.shared
    @ObservedObject private var boards = DeskBoards.shared
    @Environment(\.colorScheme) private var scheme
    /// Con la tastiera aperta il pulsante coprirebbe ciò che si sta scrivendo.
    @State private var typing = false

    var body: some View {
        let _ = CraftPerf.body("nutrizione")
        let t = CraftTheme(dark: scheme == .dark)
        MacDetail(view: nav.nutTab).refreshable { core.refresh() }
            // Il pulsante ha il suo posto sotto l'elenco, non ci galleggia sopra.
            .safeAreaInset(edge: .bottom, spacing: 0) { if nav.nutTab == .nutHome, !typing, boards.editing != MacNutritionPage.board { primary(t) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
    private func primary(_ t: CraftTheme) -> some View {
        Button { router.nutAdd(day: MacFmt.shift(core.today, days: nav.dayOffset)) } label: { Text("Aggiungi alimento").frame(maxWidth: .infinity) }
            .buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }
}

/// Una scheda di Nutrizione: la schermata che il telefono aveva già. In Alimenti e Ricette vale il giorno scelto nella Panoramica.
struct PhoneNutTab: View {
    let view: MacView
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var nav = MacNavigator.shared
    var body: some View {
        let day: String? = nav.dayOffset == 0 ? nil : MacFmt.shift(core.today, days: nav.dayOffset)
        Group {
            switch view {
            case .nutSaved: NutSavedScreen(route: NutRoute(NutRoute.id("salvati", ["date": day])))
            case .nutPlan:
                if core.get("nutrition.plan.get", ["date": core.today])["enabled"].bool { NutPlanScreen(route: NutRoute("piano")) } else { NutPlanChooserScreen() }
            case .nutShopping: NutShoppingScreen()
            case .nutPantry: NutPantryScreen()
            default: NutAddScreen(route: NutRoute(NutRoute.id("aggiungi", ["mode": "elenco", "date": day])))
            }
        }.environment(\.nutTab, view)
    }
}

extension CraftRouter {
    /// «Aggiungi a Cena» del telefono, con la fotocamera e la ricerca online. Senza un pasto, quello proposto dall'ora.
    @MainActor func nutAdd(_ meal: String? = nil, day: String) { nutOpen("aggiungi", ["meal": meal, "date": day == CoreStore.shared.today ? nil : day]) }
}
#endif
