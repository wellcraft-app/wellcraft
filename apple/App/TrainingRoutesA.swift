import SwiftUI

// Rotte di Allenamento A (seduta e registrazione).
enum TrainingRoutesA {
    static let ids: Set<String> = ["ingresso", "vuoto", "sedute", "ordine", "prima", "seduta", "unlato", "menu", "fine", "progressione", "timer", "stretch", "corsa", "corsafine"]
    @MainActor @ViewBuilder static func view(_ id: String) -> some View {
        switch id {
        #if os(iOS)
        // Mentre una di queste è aperta il timer è suo: due orologi insieme suonerebbero due volte.
        case "timer": IntervalTimerScreen().onAppear { DeskTimer.shared.yield() }.onDisappear { DeskTimer.shared.wake() }
        case "stretch": StretchScreen().onAppear { DeskTimer.shared.yield() }.onDisappear { DeskTimer.shared.wake() }
        #else
        case "timer": IntervalTimerScreen()
        case "stretch": StretchScreen()
        #endif
        case "corsa": RunRecordingScreen()
        case "corsafine": RunSummaryScreen()
        default: TrainingHomeScreen(id: id)
        }
    }
}
