import SwiftUI

#if DEBUG && os(iOS)
/// Solo nelle prove: `--prova-linea <file>`, con valori inventati.
@MainActor enum JournalCurveCheck {
    static func start() {
        guard let file = CraftLaunch.value("--prova-linea") else { return }
        var out: [String] = [], bad = 0
        func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)") }
        func y(_ p: JournalCurve.Piece, _ t: CGFloat) -> CGFloat { let u = 1 - t; return u * u * u * p.from.y + 3 * u * u * t * p.a.y + 3 * u * t * t * p.b.y + t * t * t * p.to.y }
        let values: [[CGFloat]] = [[1, 5, 5, 1, 3], [2, 2, 3, 5, 1, 4, 4, 2], [5, 1], [1, 2, 5, 5, 4, 1, 1]], steps: [CGFloat] = [1, 1, 9, 2, 1, 20, 1]
        for v in values {
            var x: CGFloat = 0
            let p = v.enumerated().map { i, n in if i > 0 { x += steps[i - 1] }; return (at: CGPoint(x: x, y: n), run: Int(x) - i) }, list = JournalCurve.pieces(p)
            check("\(v): un tratto fra ogni risposta e la successiva, senza interruzioni", list.count == v.count - 1 && zip(list, list.dropFirst()).allSatisfy { $0.to == $1.from })
            check("\(v): passa dalle risposte", zip(list, p).allSatisfy { $0.from == $1.at } && list.last?.to == p.last?.at)
            check("\(v): mai oltre i due valori", list.allSatisfy { s in stride(from: CGFloat(0), through: 1, by: 0.02).allSatisfy { let h = y(s, $0); return h > min(s.from.y, s.to.y) - 0.001 && h < max(s.from.y, s.to.y) + 0.001 } })
            check("\(v): nessuno spigolo", zip(list, list.dropFirst()).allSatisfy { l, r in abs((l.to.y - l.b.y) / (l.to.x - l.b.x) - (r.a.y - r.from.y) / (r.a.x - r.from.x)) < 0.001 })
            check("\(v): tratteggiato solo dove mancano giorni", zip(list, steps).allSatisfy { $0.gap == ($1 > 1) })
        }
        check("una risposta sola: nessuna linea", JournalCurve.pieces([(at: .zero, run: 0)]).isEmpty)
        let today = "2026-12-29"
        check("periodo: quattro in settimana, 7 giorni", JournalCurve.days(["2026-12-29", "2026-12-28", "2026-12-26", "2026-12-23"], today: today) == 7)
        check("periodo: sparsi nel mese, 28 giorni", JournalCurve.days(["2026-12-29", "2026-12-20", "2026-12-12", "2026-12-04"], today: today) == 28)
        check("periodo: due soli e lontani, si vedono tutti e due", JournalCurve.days(["2026-12-29", "2026-10-15"], today: today) == 90)
        check("periodo: nessuno, 28 giorni", JournalCurve.days([], today: today) == 28)
        out.append("FINE: \(out.count - bad) riusciti, \(bad) no")
        try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
}
#endif
