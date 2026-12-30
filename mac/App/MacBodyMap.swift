import SwiftUI

// Mappa del corpo di Progressi: lo stesso disegno del telefono (`FigBody`). Più serie, tinta più piena.
// I numeri restano nell'elenco accanto; la mappa non porta informazioni che l'elenco non abbia.

struct MacBodyMapView: View {
    /// Serie per muscolo (nomi del catalogo).
    var sets: [String: Int] = [:]
    var width: CGFloat = 320
    @Environment(\.colorScheme) private var scheme

    private func tone(_ n: Int) -> Double { n == 0 ? 0 : min(0.95, 0.2 + 0.065 * Double(n)) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 4) {
            FigBody(levels: FigBody.levels(sets.mapValues(tone))).frame(width: width, height: width * 1.08)
            HStack(spacing: 0) { Text("Fronte").frame(maxWidth: .infinity); Text("Retro").frame(maxWidth: .infinity) }
                .lineLimit(1).deskType(.note).dynamicTypeSize(...DynamicTypeSize.xLarge).foregroundStyle(t.sub).frame(width: width)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mappa del corpo, fronte e retro: più piena la tinta, più serie. I numeri sono nell'elenco.")
    }
}
