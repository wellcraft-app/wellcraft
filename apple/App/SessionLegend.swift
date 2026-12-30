import SwiftUI

/// Come si leggono i segni della tabella di una seduta: il numero colorato, la «R» e, sul Mac, la fiamma. Mac e iPhone.
struct SessionLegend: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Il numero colorato è la riserva (RIR): quante ripetizioni avresti ancora potuto fare. Prima della spunta è quella prevista, dopo è quella fatta.").fixedSize(horizontal: false, vertical: true)
                ForEach([(0, "0 e 1: al limite o quasi"), (2, "2 e 3: impegnativo ma controllato"), (4, "4 e 5: lontano dal limite"), (6, "6 o più: serie leggera")], id: \.0) { r in
                    HStack(spacing: 10) { TARirDot(rir: r.0).accessibilityHidden(true); Text(L10n.s(r.1)).fixedSize(horizontal: false, vertical: true) }
                }
                HStack(spacing: 10) { TARirDot(rir: nil).accessibilityHidden(true); Text("Riserva non indicata").fixedSize(horizontal: false, vertical: true) }
            }
            HStack(alignment: .top, spacing: 10) {
                Text("R").font(.system(size: 14, weight: .medium)).foregroundStyle(t.accent(.training)).frame(width: 26, height: 26).background(Circle().fill(t.accent(.training).opacity(0.14))).accessibilityHidden(true)
                Text("Serie di riscaldamento: non conta nel volume.").fixedSize(horizontal: false, vertical: true).padding(.top, 3)
            }
            #if os(macOS)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "flame").frame(width: 26, height: 26).accessibilityHidden(true)
                Text("La fiamma cambia il tipo della serie: da lavoro a riscaldamento, e viceversa.").fixedSize(horizontal: false, vertical: true).padding(.top, 3)
            }
            #endif
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
