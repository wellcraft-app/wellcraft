import SwiftUI

/// Ciò che si sta scrivendo e non è ancora salvato vale per i dati che c'erano: se si cancellano o si sostituiscono, le bozze vanno via con loro.
@MainActor final class OpenDrafts: ObservableObject {
    static let shared = OpenDrafts()
    static let gone = Notification.Name("WellCraft.bozze")
    /// Cresce ogni volta: le pagine che tengono una bozza la usano come identità, così ripartono da capo.
    @Published private(set) var era = 0

    static func forget() {
        #if os(macOS) || !WC_STORE
        HealthConsentDraft.forgetAll()
        #endif
        JournalDraft.forgetAll(); NutDrafts.forgetAll(); QuickNoteDraft.kept = [:]
        NotificationCenter.default.post(name: gone, object: nil)
        shared.era += 1
    }
}
