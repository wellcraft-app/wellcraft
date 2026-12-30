import SwiftUI

// Pezzi comuni di editor, elenco e anteprima: miniatura e serie, con le proporzioni della seduta.

/// Miniatura di un esercizio (figura disegnata in codice, vedi FigureView): 72 × 62, oppure 60 × 52 negli elenchi.
struct TAThumb: View {
    let figure: FigureView
    var small = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        figure.padding(2)
            .frame(width: small ? 60 : TAMeasure.thumb.width, height: small ? 52 : TAMeasure.thumb.height)
            .background(RoundedRectangle(cornerRadius: TAMeasure.thumbRadius).fill(CraftTheme(dark: scheme == .dark).background))
            .accessibilityHidden(true)
    }
}

/// Le serie una per riga: numero, ripetizioni e pallino della riserva.
struct TASetLines: View {
    let sets: [LibSetTarget]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 4) {
            ForEach(Array(sets.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 8) {
                    Text("\(i + 1)").taFont(13, .medium).modifier(TASquare(side: TAMeasure.rirDot)).background(Circle().fill(t.background))
                    Text("\(s.reps) rip.").taFont(15).fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    TARirDot(rir: s.rir)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Serie \(i + 1): \(s.reps) ripetizioni, \(TARir.spoken(s.rir))")
            }
        }.foregroundStyle(t.ink)
    }
}
