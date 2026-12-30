import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Elementi grafici comuni di Desk: schede con le superfici del design system v6 e colori d'area (cobalto, muschio, prugna).
// Pulsanti, campi, tabelle e testate sono in DeskStyle.swift.

enum MacStyle {
    /// Le viste sono trasparenti: il fondo e la velatura d'area li disegna la radice (MacShell.swift).
    static var window: Color { .clear }
}

/// Scheda v6: superficie piena molto arrotondata, icona di linea in un quadratino tinto, titolo a 15 pt.
struct MacCard<Content: View>: View {
    var title: String?
    var icon: String?
    var area: CraftArea = .today
    var action: (title: String, run: () -> Void)?
    /// Alta quanto la sua riga: accanto a una scheda più lunga i bordi restano allineati.
    var fill = false
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskPanelToken) private var token
    @Environment(\.deskPadded) private var padded

    var body: some View {
        // Dentro un riquadro aperto il bordo c'è già: niente scheda nella scheda.
        let t = CraftTheme(dark: scheme == .dark), flat = token != nil && padded
        VStack(alignment: .leading, spacing: 12) {
            if title != nil || icon != nil {
                HStack(spacing: 10) {
                    if let icon {
                        DeskGlyph(name: icon, area: area)
                    }
                    if let title { Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3) }
                    Spacer(minLength: 8)
                    if let action { Button(L10n.s(action.title), action: action.run).buttonStyle(.deskLink).deskType(.note) }
                }
            }
            content
        }
        .padding(flat ? 0 : 18).frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
        .background(flat ? .clear : t.surface, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(scheme == .dark || flat ? 0 : 0.06), radius: 5, y: 2)
        .environment(\.deskArea, area)
    }
}

/// Anello valore/obiettivo. Il numero va sempre nel testo accanto: l'anello è un segno, non l'unico dato.
struct MacRing: View {
    let value: Double, goal: Double, tint: Color
    var line: CGFloat = 12
    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: line)
            DrawIn { p in
                Circle().trim(from: 0, to: goal > 0 ? min(1, value / goal) * p : 0)
                    .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round)).rotationEffect(.degrees(-90))
                    .animation(CraftMotion.animation(.content), value: goal > 0 ? min(1, value / goal) : 0)
            }
        }.accessibilityHidden(true)
    }
}

/// Barra di un macronutriente: nome, valore e riferimento (obiettivo), con l'unità.
struct MacMacroBar: View {
    let name: String, value: Double, goal: Double?, tint: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 4) {
            DeskPair(spacing: 0, least: 4) {
                Text(L10n.s(name)).deskType(.note).foregroundStyle(t.sub).lineLimit(1).allowsTightening(true).minimumScaleFactor(0.85).layoutPriority(1)
            } second: {
                Text(L10n.s(MacFmt.number(value) + (goal.map { " / \(MacFmt.number($0))" } ?? "") + " g")).deskType(.note, .medium).monospacedDigit().lineLimit(1).fixedSize()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(tint.opacity(0.16))
                    DrawIn { p in Capsule().fill(tint).frame(width: g.size.width * CGFloat(goal.map { $0 > 0 ? min(1, value / $0) : 0 } ?? 0) * p) }
                        .animation(CraftMotion.animation(.content), value: goal.map { $0 > 0 ? min(1, value / $0) : 0 } ?? 0)
                }
            }.frame(height: 7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Pagina di schede: colonne di pari larghezza riempite dall'alto in basso, in altezza il più pari possibile.
/// Una scheda alta non lascia buchi accanto a sé, e l'ordine resta quello di lettura e della tastiera: una colonna dopo l'altra.
struct MacGrid<Content: View>: View {
    var minimum: CGFloat = 340
    @ViewBuilder let content: Content
    @Environment(\.deskPanelToken) private var token
    @ViewBuilder var body: some View {
        // In un riquadro aperto è la pagina che scorre.
        if token != nil { DeskStack(minimum: minimum) { content } } else { scrolling }
    }
    private var scrolling: some View {
        ScrollView {
            DeskStack(minimum: minimum) { content }
                .padding(.horizontal, 24).padding(.vertical, 8).padding(.bottom, 16)
        }.background(MacStyle.window)
    }
}

/// Le colonne di `MacGrid`.
struct DeskStack: Layout {
    var minimum: CGFloat = 340
    var gap: CGFloat = 16
    /// Spazio fra una colonna e l'altra, se diverso da quello fra le righe.
    var across: CGFloat?
    private var side: CGFloat { across ?? gap }

    /// Dove cominciano le colonne, dividendo la fila in tratti consecutivi: il più alto dei tratti è il più basso possibile.
    static func split(_ heights: [CGFloat], _ columns: Int, _ gap: CGFloat) -> [Range<Int>] {
        guard !heights.isEmpty else { return [] }
        func cut(_ limit: CGFloat) -> [Range<Int>] {
            var out: [Range<Int>] = [], start = 0, h: CGFloat = 0
            for (i, x) in heights.enumerated() {
                if i > start, h + gap + x > limit { out.append(start..<i); start = i; h = x } else { h += (i > start ? gap : 0) + x }
            }
            return out + [start..<heights.count]
        }
        // I limiti possibili sono le altezze dei tratti: si prende il più piccolo con cui le colonne bastano.
        var limits: Set<CGFloat> = []
        for i in heights.indices { var h: CGFloat = -gap; for x in heights[i...] { h += gap + x; limits.insert(h) } }
        let tallest = heights.max() ?? 0
        return limits.sorted().first { $0 >= tallest && cut($0).count <= max(1, columns) }.map(cut) ?? [heights.indices]
    }
    private func plan(_ width: CGFloat, _ subviews: Subviews) -> (one: CGFloat, heights: [CGFloat], columns: [Range<Int>]) {
        let n = max(1, min(subviews.count, Int((width + side) / (minimum + side)))), one = (width - side * CGFloat(n - 1)) / CGFloat(n)
        let h = subviews.map { $0.sizeThatFits(ProposedViewSize(width: one, height: nil)).height }
        let c = Self.split(h, n, gap)
        // Se ne servono meno, si allargano: niente colonna vuota.
        guard c.count < n else { return (one, h, c) }
        let wide = (width - side * CGFloat(c.count - 1)) / CGFloat(max(1, c.count))
        return (wide, subviews.map { $0.sizeThatFits(ProposedViewSize(width: wide, height: nil)).height }, c)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimum, p = plan(w, subviews)
        return CGSize(width: w, height: p.columns.map { r in p.heights[r].reduce(-gap) { $0 + gap + $1 } }.max() ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = plan(b.width, subviews)
        for (c, r) in p.columns.enumerated() {
            var y = b.minY
            for i in r {
                subviews[i].place(at: CGPoint(x: b.minX + CGFloat(c) * (p.one + side), y: y), anchor: .topLeading, proposal: ProposedViewSize(width: p.one, height: nil))
                y += p.heights[i] + gap
            }
        }
    }
}

/// Una pagina di scelte: una colonna sola, larga come Impostazioni, con i gruppi nell'ordine in cui servono.
struct MacColumn<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .frame(maxWidth: 760).padding(.horizontal, 24).padding(.vertical, 8).padding(.bottom, 16).frame(maxWidth: .infinity)
        }.background(MacStyle.window)
    }
}

extension MacFmt {
    static func longDate(_ iso: String) -> String {
        let f = DateFormatter(); f.locale = it; f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(iso.prefix(10))) else { return iso }
        f.dateFormat = "EEEE d MMMM"; return f.string(from: d)
    }
    static func daysBetween(_ from: String, _ to: String) -> Int {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: from), let b = f.date(from: to) else { return 0 }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day ?? 0
    }
    static func time(_ iso: String) -> String { iso.count >= 16 ? String(iso.dropFirst(11).prefix(5)) : "" }
}
