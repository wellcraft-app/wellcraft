import SwiftUI

// Rotte di Allenamento B (programmi ed esercizi).
enum TrainingRoutesB {
    static let ids: Set<String> = ["cerca", "scheda", "nuovo", "anteprima", "importa", "muscoli", "storico", "dettaglio", "misure"]
    @ViewBuilder static func view(_ id: String) -> some View {
        TrainingLibraryScreen(id: id)
    }
}
