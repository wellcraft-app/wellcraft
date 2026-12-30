import SwiftUI

// Mappa del corpo delle schermate di allenamento: fronte e retro, più serie, tinta più piena.
// Il disegno è uno solo per iPhone e Mac (`FigBody`), lo stesso corpo delle figure degli esercizi.

struct TABodyMapView: View {
    /// Serie per muscolo (nomi del catalogo): più serie, tinta più piena.
    var sets: [String: Int] = [:]
    var width: CGFloat = 121
    private func tone(_ n: Int) -> Double { n == 0 ? 0 : min(0.95, 0.2 + 0.075 * Double(n)) }
    var body: some View {
        TAThemed { t in
            VStack(spacing: 2) {
                FigBody(levels: FigBody.levels(sets.mapValues(tone))).frame(width: width, height: width * 1.08)
                HStack(spacing: 0) {
                    Text("Fronte").frame(maxWidth: .infinity)
                    Text("Retro").frame(maxWidth: .infinity)
                }.taFont(13).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(t.sub).frame(width: width)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Mappa del corpo, fronte e retro: più piena la tinta, più serie. I numeri sono nell’elenco.")
        }
    }
}
