import SwiftUI
import Charts

// Leggere un punto di un grafico: si passa col mouse sul Mac, si tocca sul telefono (un altro tocco lo chiude).
// Mostra il dato registrato e il suo giorno, senza giudizi. Per VoiceOver i valori li dicono già i grafici.

struct ChartSpot: Equatable { let x, y: CGFloat; let text: String; var open: (() -> Void)? = nil
    static func == (a: Self, b: Self) -> Bool { a.x == b.x && a.y == b.y && a.text == b.text }
}

/// Lo strato sopra un grafico, con i punti già in coordinate della vista.
struct ChartProbe: View {
    let spots: [ChartSpot]
    /// Nelle prove `--leggi-punto 1` apre già il secondo punto di ogni grafico: lì il mouse non c'è.
    @State private var picked: Int? = CraftLaunch.isTrial ? CraftLaunch.value("--leggi-punto").flatMap { Int($0) } : nil
    @State private var size = CGSize(width: 120, height: 26)
    @Environment(\.colorScheme) private var scheme

    #if DEBUG
    /// Ciò che si legge adesso: solo per la prova del mouse.
    static var said: String?
    #endif
    static func nearest(_ x: CGFloat, _ spots: [ChartSpot]) -> Int? { spots.indices.min { abs(spots[$0].x - x) < abs(spots[$1].x - x) } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let at) = phase { let i = Self.nearest(at.x, spots); if picked != i { picked = i } } else { picked = nil }
                    }
                    #if os(macOS)
                    .onTapGesture { at in if let i = Self.nearest(at.x, spots) { spots[i].open?() } }
                    #else
                    .onTapGesture { at in let i = Self.nearest(at.x, spots); picked = picked == i ? nil : i }
                    #endif
                if let picked, spots.indices.contains(picked) { mark(spots[picked], g.size, t).allowsHitTesting(false) }
            }
        }.accessibilityHidden(true)
        #if DEBUG
        .onChange(of: picked) { _, now in if CraftLaunch.isTrial { Self.said = now.flatMap { spots.indices.contains($0) ? spots[$0].text : nil } } }
        #endif
    }
    @ViewBuilder private func mark(_ s: ChartSpot, _ area: CGSize, _ t: CraftTheme) -> some View {
        let half = size.width / 2, above = s.y - size.height / 2 - 12
        Rectangle().fill(t.edge).frame(width: 1, height: area.height).position(x: s.x, y: area.height / 2)
        Circle().fill(t.ink).overlay { Circle().stroke(t.surface, lineWidth: 2) }.frame(width: 12, height: 12).position(x: s.x, y: s.y)
        Text(verbatim: s.text).todayFont(13, .semibold).monospacedDigit().foregroundStyle(t.surface).lineLimit(1).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 5).background(t.ink, in: RoundedRectangle(cornerRadius: 9))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            // Dentro il grafico; sotto il punto quando sopra non c'è posto.
            .position(x: min(max(s.x, half), max(half, area.width - half)), y: above >= size.height / 2 ? above : s.y + size.height / 2 + 12)
    }
}

struct ChartValue { let date: Date, value: Double, text: String; var open: (() -> Void)? = nil }
extension View {
    /// Lettura dei punti sopra un grafico di Swift Charts con le date in orizzontale.
    func chartReading(_ values: [ChartValue]) -> some View {
        chartOverlay { proxy in
            GeometryReader { g in
                if let frame = proxy.plotFrame {
                    let plot = g[frame]
                    ChartProbe(spots: values.compactMap { v in
                        guard let x = proxy.position(forX: v.date), let y = proxy.position(forY: v.value) else { return nil }
                        return ChartSpot(x: plot.minX + x, y: plot.minY + y, text: v.text, open: v.open)
                    })
                }
            }
        }
    }
}
