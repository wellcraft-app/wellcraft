import SwiftUI
#if os(iOS) && canImport(ActivityKit)
import ActivityKit
#endif

// Attività in tempo reale della seduta (Dynamic Island e schermata di blocco): tempo, esercizio, serie, recupero.
// Solo iOS: sul Mac e dove ActivityKit non c'è, tutto resta a vuoto. Lo stato si ricostruisce ogni volta dal nucleo
// (`training.workout.active`) e dal recupero in corso: nessun dato resta fuori dall'app, nessun gruppo app.
// Estensione e struttura condivisa: apple/LiveActivity e apple/Shared.

/// Cosa cambia l'aspetto dell'attività: l'app si accorge e la aggiorna.
struct TALiveKey: Equatable {
    var done: Int
    var exercise: Int?
    var paused: Bool
    var rest: Date?
    var restPaused: Int? = nil
}

@MainActor enum TrainingLiveActivity {
    /// Avvia o aggiorna l'attività secondo la seduta in corso; la chiude se non c'è.
    static func refresh(_ core: CoreStore) {
        #if os(iOS) && canImport(ActivityKit)
        let w = core.get("training.workout.active")
        guard !w.isNull else { end(); return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, !CraftLaunch.args.contains("--snapshot") else { return }
        let list = TASessionData.exercises(w, widen: false)
        let current = list.first { $0.hasOpen } ?? list.last
        let position = (current?.work.firstIndex { !$0.done }).map { $0 + 1 } ?? (current?.work.count ?? 0)
        let rest = TrainingRuntime.shared
        let held = rest.restPaused
        let restEnd = held == nil ? rest.restEnd.flatMap { $0 > Date() ? $0 : nil } : nil
        let elapsed = w["elapsed_s"].int ?? 0
        let state = SedutaAttributes.ContentState(
            exercise: (current?.name).map(L10n.s) ?? (w["name"].str.isEmpty ? L10n.s("Seduta") : w["name"].str),
            setText: current.map { String(localized: "Serie \(position) di \($0.work.count)") } ?? String(localized: "Seduta libera"),
            done: w["sets_done"].int ?? 0, total: w["sets_total"].int ?? 0,
            elapsedStart: Date().addingTimeInterval(-Double(elapsed)),
            paused: w["paused"].bool, pausedElapsed: elapsed,
            restEnd: restEnd, restTotal: restEnd == nil && held == nil ? 0 : rest.restTotal, restPaused: held)
        let content = ActivityContent(state: state, staleDate: nil)
        if let live = Activity<SedutaAttributes>.activities.first {
            Task { await live.update(content) }
        } else {
            do { _ = try Activity<SedutaAttributes>.request(attributes: SedutaAttributes(title: String(localized: "Allenamento")), content: content, pushType: nil) }
            catch { /* Attività disattivate o troppe attive: la seduta va avanti senza. */ }
        }
        #endif
    }

    #if DEBUG && os(iOS) && canImport(ActivityKit)
    /// Per il collaudo: quante ne restano accese.
    static var live: Int { Activity<SedutaAttributes>.activities.filter { $0.activityState == .active }.count }
    #endif

    /// Chiude l'attività (seduta finita o scartata, dati cancellati o sostituiti).
    static func end() {
        #if os(iOS) && canImport(ActivityKit)
        for live in Activity<SedutaAttributes>.activities {
            Task { await live.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }
}
