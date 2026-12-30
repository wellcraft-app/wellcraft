#if os(macOS) || !WC_STORE
import SwiftUI

// Corpo di Salute: sagoma e organi con la stessa linea delle figure degli esercizi (figura `health_front` in figure.bin).
// Ogni richiamo dice solo «hai registrato questa misura» e indica dove di solito si prende o a che cosa si riferisce.
// Nessun colore di giudizio, nessuna soglia, nessuna lettura del corpo.

struct HealthBodyMap: View {
    struct Mark: Identifiable { let id: String, label: String, value: String }
    let marks: [Mark]
    var callouts = true
    var open: ((String) -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    /// Organi nel file delle figure: codice dell'area.
    private enum Organ: UInt8, CaseIterable { case brain = 40, windpipe, lungs, heart, liver, stomach, kidneys, bowel, colon, bladder }
    /// Dove punta ogni misura: lato del richiamo e punto nella sagoma (frazioni del suo ingombro). Con un organo il punto è il suo centro.
    private struct Spot { let left: Bool, x: CGFloat, y: CGFloat; var organ: Organ? = nil }
    private static let spots: [String: Spot] = [
        "sleep": Spot(left: true, x: 0.44, y: 0.055, organ: .brain),
        "spo2": Spot(left: true, x: 0.42, y: 0.25, organ: .lungs),
        "temperature": Spot(left: true, x: 0.30, y: 0.285),       // ascella
        "glucose": Spot(left: true, x: 0.055, y: 0.575),          // polpastrello
        "heart_rate": Spot(left: false, x: 0.55, y: 0.27, organ: .heart),
        "pressure": Spot(left: false, x: 0.80, y: 0.235),          // braccio, dove va il bracciale
        "weight": Spot(left: false, x: 0.66, y: 0.965),
    ]

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        GeometryReader { geo in
            let g = layout(geo.size)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in draw(&ctx, g, p, geo.size.width) }
                if callouts {
                    ForEach(g.labels) { l in
                        Button { open?(l.id) } label: {
                            VStack(alignment: l.left ? .trailing : .leading, spacing: 0) {
                                Text(l.mark.label).font(.system(size: 13)).foregroundStyle(p.sub)
                                Text(l.mark.value).font(.system(size: 15, weight: .semibold)).foregroundStyle(p.ink).monospacedDigit()
                            }
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: g.side, height: Self.row, alignment: l.left ? .trailing : .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(x: l.left ? 0 : geo.size.width - g.side, y: l.y - Self.row / 2)
                    }
                }
            }
        }
        // I valori si leggono e si aprono dalle card: qui basta dire che cosa mostra il disegno.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        marks.isEmpty ? L10n.s("Pannello corpo: nessuna misura registrata")
            : String(localized: "Pannello corpo: misure registrate per \(marks.map(\.label).joined(separator: ", "))")
    }

    // MARK: disposizione

    private static let row: CGFloat = 44
    private struct Label: Identifiable { let mark: Mark, left: Bool, at: CGPoint; var y: CGFloat; var id: String { mark.id } }
    private struct Layout { var t = CGAffineTransform.identity, frame = FigFrame(), side: CGFloat = 0, labels: [Label] = [] }

    private func layout(_ size: CGSize) -> Layout {
        let store = FigureStore.shared
        guard let i = store.figure(id: "health_front"), size.width > 0 else { return Layout() }
        var g = Layout(); g.frame = store.rest(i)
        guard let box = g.frame.paths[FigKind.line]?.boundingRect, box.width > 0 else { return g }
        let k = min((size.height - 6) / box.height, (size.width - (callouts ? 150 : 6)) / box.width)
        g.t = CGAffineTransform(translationX: (size.width - box.width * k) / 2 - box.minX * k, y: (size.height - box.height * k) / 2 - box.minY * k).scaledBy(x: k, y: k)
        g.side = max(66, (size.width - box.width * k) / 2 - 14)
        for left in [true, false] {
            var side: [Label] = marks.compactMap { m in
                guard let s = Self.spots[m.id], s.left == left else { return nil }
                let q = CGPoint(x: box.minX + s.x * box.width, y: box.minY + s.y * box.height).applying(g.t)
                return Label(mark: m, left: left, at: q, y: q.y)
            }.sorted { $0.at.y < $1.at.y }
            // le etichette non si sovrappongono: scendono quanto basta, poi si risale dal fondo
            for n in side.indices { side[n].y = max(side[n].y, n == 0 ? Self.row / 2 : side[n - 1].y + Self.row + 4) }
            for n in side.indices.reversed() { side[n].y = min(side[n].y, n == side.count - 1 ? size.height - Self.row / 2 : side[n + 1].y - Self.row - 4) }
            g.labels += side
        }
        return g
    }

    // MARK: disegno

    private func draw(_ ctx: inout GraphicsContext, _ g: Layout, _ p: HealthPalette, _ width: CGFloat) {
        func path(_ k: UInt8) -> Path? { g.frame.paths[k]?.applying(g.t) }
        func fill(_ k: UInt8, _ c: Color) { if let q = path(k) { ctx.fill(q, with: .color(c), style: FillStyle(eoFill: true)) } }
        let on = Set(marks.compactMap { Self.spots[$0.id]?.organ })
        let h = path(FigKind.line)?.boundingRect.height ?? 0, line = max(1, min(1.8, 0.6 + h * 0.003))
        fill(FigKind.body, p.tint(0.07)); fill(FigKind.shade, p.health.opacity(0.07)); fill(FigKind.cloth, p.health.opacity(0.10))
        for o in Organ.allCases { fill(o.rawValue, p.tint(on.contains(o) ? 0.62 : 0.20)) }
        for (k, w, c) in [(FigKind.organs, 0.5, p.ink.opacity(0.75)), (FigKind.detail, 0.7, p.ink), (FigKind.line, 1, p.ink)] {
            if let q = path(k) { ctx.stroke(q, with: .color(c), style: StrokeStyle(lineWidth: line * w, lineCap: .round, lineJoin: .round)) }
        }
        guard callouts else { return }
        for l in g.labels {
            let edge = l.left ? min(g.side + 5, l.at.x - 10) : max(width - g.side - 5, l.at.x + 10)
            var q = Path(); q.move(to: l.at); q.addLine(to: CGPoint(x: edge + (l.left ? 10 : -10), y: l.y)); q.addLine(to: CGPoint(x: edge, y: l.y))
            ctx.stroke(q, with: .color(p.surface), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            ctx.stroke(q, with: .color(p.health), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            let r = CGRect(x: l.at.x - 4, y: l.at.y - 4, width: 8, height: 8)
            ctx.fill(Path(ellipseIn: r.insetBy(dx: -1.5, dy: -1.5)), with: .color(p.surface)); ctx.fill(Path(ellipseIn: r), with: .color(p.health))
        }
    }
}
#endif
