import SwiftUI
import Charts

/// La linea dei check-in sul telefono: continua e morbida, passa esattamente dalle risposte e fra due risposte non sale né scende oltre loro.
/// Dove in mezzo ci sono giorni senza risposta è tratteggiata e più chiara. Non aggiunge punti né valori: è solo il disegno.
enum JournalCurve {
    struct Piece { let from: CGPoint, a: CGPoint, b: CGPoint, to: CGPoint, gap: Bool }

    /// I tratti fra una risposta e la successiva. `run` cambia dopo un giorno vuoto.
    static func pieces(_ p: [(at: CGPoint, run: Int)]) -> [Piece] {
        guard p.count > 1 else { return [] }
        let slope = (1..<p.count).map { i in (p[i].at.y - p[i - 1].at.y) / max(0.001, p[i].at.x - p[i - 1].at.x) }
        // Pendenza in ogni risposta: zero dove la linea gira, altrimenti mai più di tre volte il tratto più dolce accanto. Così la curva non supera i valori.
        let lean: [CGFloat] = p.indices.map { i in
            if i == 0 { return slope[0] }
            if i == p.count - 1 { return slope[i - 1] }
            let l = slope[i - 1], r = slope[i]
            if l * r <= 0 { return 0 }
            return (l < 0 ? -1 : 1) * min(abs(l + r) / 2, 3 * min(abs(l), abs(r)))
        }
        return (1..<p.count).map { i in
            let s = p[i - 1].at, e = p[i].at, third = (e.x - s.x) / 3
            return Piece(from: s, a: CGPoint(x: s.x + third, y: s.y + lean[i - 1] * third), b: CGPoint(x: e.x - third, y: e.y - lean[i] * third), to: e, gap: p[i].run != p[i - 1].run)
        }
    }

    /// Il periodo di partenza: il più breve con almeno quattro check-in; se sono meno, il più breve che li contiene tutti.
    static func days(_ dates: [String], today: String) -> Int {
        func inside(_ n: Int) -> Int { let from = JournalWords.shift(today, 1 - n); return dates.filter { $0 >= from && $0 <= today }.count }
        let all = inside(90), want = min(4, all)
        guard want > 0 else { return 28 }
        return [7, 28].first { inside($0) >= want } ?? 90
    }
    @MainActor static func days(_ core: CoreStore) -> Int {
        days(core.get("mind.checkin.list", ["from": JournalWords.shift(core.today, -89), "to": core.today, "limit": 92])["checkins"].array.map { $0["date"].str }, today: core.today)
    }
    /// Con una domanda sola non c'è niente da separare: la linea sta sul valore.
    static func nudge(_ s: JournalScale, _ on: Set<JournalScale>) -> Double {
        #if os(iOS)
        on.count > 1 ? s.nudge : 0
        #else
        s.nudge
        #endif
    }
}

#if os(iOS)
/// Dietro ai punti del grafico.
struct JournalCurves: View {
    let rows: [String: J], span: [String], on: Set<JournalScale>
    let proxy: ChartProxy
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            if let f = proxy.plotFrame {
                let zero = g[f].origin
                ForEach(JournalScale.allCases.filter(on.contains)) { s in
                    let list = JournalCurve.pieces(JournalChart.points(s, rows, span).compactMap { p in
                        guard let x = proxy.position(forX: p.day), let y = proxy.position(forY: Double(p.value) + JournalCurve.nudge(s, on)) else { return nil }
                        return (CGPoint(x: zero.x + x, y: zero.y + y), p.run)
                    })
                    path(list.filter(\.gap)).stroke(s.tint(t).opacity(0.5), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 5]))
                    path(list.filter { !$0.gap }).stroke(s.tint(t), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: s.dash))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)   // i valori li leggono i punti
    }
    private func path(_ list: [JournalCurve.Piece]) -> Path {
        Path { p in for x in list { if p.currentPoint != x.from { p.move(to: x.from) }; p.addCurve(to: x.to, control1: x.a, control2: x.b) } }
    }
}
#endif
