// Segno «Scritto dalla tua IA» (fase 1 del piano IA, 9-12-2026): compare quando il nucleo dice che una voce
// l'ha scritta il collegamento MCP (`written_by`). Piccolo, in punti non invasivi, mai
// negli elenchi. Una riga di testo secondario a 13 pt (il minimo dello Stile v6), in fondo al dettaglio.

import SwiftUI

struct AIWrittenMark: View {
    /// Il client MCP che ha scritto la voce; nil o vuoto = niente segno.
    let by: String?
    var center = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let by, !by.isEmpty {
            Text("Scritto dalla tua IA")
                .font(.system(size: 13))
                .foregroundStyle(CraftTheme(dark: scheme == .dark).sub)
                .frame(maxWidth: .infinity, alignment: center ? .center : .leading)
                .padding(.horizontal, 5)
                .accessibilityLabel("Scritto dalla tua IA, \(by).")
                .help("Scritto da \(by) tramite il collegamento.")
        }
    }
}
