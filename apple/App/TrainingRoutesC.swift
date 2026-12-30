import SwiftUI

// Rotte di Allenamento C: cruscotto e scorciatoie. Le rotte «c-…» servono solo alle catture dei fogli (`--screen training/c-…`).
enum TrainingRoutesC {
    static let ids: Set<String> = ["cruscotto", "scorciatoie", "palestre", "c-impostazioni", "c-settimana", "c-palestra", "c-palestre"]
    @ViewBuilder static func view(_ id: String) -> some View {
        switch id {
        case "cruscotto": TrainingCDashboard()
        case "scorciatoie": TrainingCShortcuts()
        #if os(iOS)
        case "palestre": PhoneGyms()
        #endif
        default: CCapture(id: id)
        }
    }
}

/// I fogli come pagine: le catture non vedono i fogli veri.
private struct CCapture: View {
    let id: String
    @EnvironmentObject private var core: CoreStore
    @State private var draft: LibDraft?
    var body: some View {
        Group {
            if let d = draft {
                let b = Binding(get: { draft ?? d }, set: { draft = $0 })
                switch id {
                case "c-impostazioni": CESettings(draft: b, sessions: d.days.count, regenerates: false, setSessions: { _ in }, export: {}, duplicate: {})
                case "c-settimana": CEWeekSheet(draft: b, target: CEWeekTarget(day: d.days[0].id, ex: d.days[0].exercises[0].id, week: 2))
                case "c-palestra": CKGymSheet { _ in }
                default: TAGymSheet {}
                }
            } else { Color.clear }
        }.onAppear {
            guard draft == nil else { return }
            var d = LibDraft(core.get("training.programs.get", ["id": 1]))
            d.repScheme = "undulating"; d.deload = true; d.rirSets = "falling"
            if id == "c-palestre", TrainingDemoPrep.has("--demo") { core.perform("training.gyms.save", ["name": L10n.s("Casa"), "equipment": ["Manubri"]]) }
            draft = d
        }
    }
}
