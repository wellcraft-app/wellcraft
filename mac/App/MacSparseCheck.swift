#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Il bianco dei riquadri con pochissimi dati e senza dati: `--desk-vuoti`. Tutto inventato (revisione del 28-12).
extension MacDeskCheck {
    static func sparse() async {
        // Pochi dati: una scheda, una seduta fatta, un'attività per parte, una misura.
        for w in core.get("training.history.list").array.dropFirst(1) { if let id = w["id"].int { core.perform("training.workout.delete", ["id": id]) } }
        await blanks("pochi")
        core.perform("system.reset_all"); core.refresh(); await wait(1)
        core.perform("training.programs.save", LibDraft(core.get("training.programs.generate", ["goal": "Massa", "sessions": 3, "minutes": 60, "muscles": [String]()])).args)
        if let id = core.get("training.programs.list").array.first?["id"].int { core.perform("training.programs.activate", ["id": id]) }
        if let day = core.get("training.next")["day"]["id"].int, let w = core.perform("training.workout.start", ["program_day_id": day, "started_at": "\(core.today)T10:00:00"]) {
            for s in w["exercises"].array.prefix(2).flatMap({ $0["sets"].array }) { core.perform("training.set.update", ["id": s["id"].int ?? 0, "load_kg": 40, "reps": 8, "done": true]) }
            core.perform("training.workout.finish", ["id": w["id"].int ?? 0, "ended_at": "\(core.today)T10:50:00"])
        }
        await blanks("una-seduta")
        core.perform("system.reset_all"); core.refresh(); await wait(1); await blanks("niente")
    }

    private static func blanks(_ state: String) async {
        let b = DeskBoards.shared, today = MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime])).filter { !$0.extra }
        let pages: [(MacView, String, [DeskWidget], (String) -> String)] = [
            (.todayDay, "today", today, { MacTodayPage.name($0, core) }),
            (.trainHome, MacTrainingPage.board, MacTrainingPage.widgets(core), MacTrainingPage.name),
            (.trainStrength, MacStrengthPage.board, MacStrengthPage.widgets, { L10n.s(MacStrengthPage.names[$0] ?? $0) }),
            (.trainCardio, MacTrainingPage.board(.trainCardio), MacMovePage.widgets(.cardio, plan: false), { L10n.s(MacMovePage.names[$0] ?? $0) }),
            (.trainMobility, MacMobilityPage.board, MacMobilityPage.widgets, { L10n.s(MacMobilityPage.names[$0] ?? $0) }),
            (.nutHome, MacNutritionPage.board, MacNutritionPage.widgets(goal: core.get("nutrition.week", ["date": core.today])["goal"]).filter { !$0.extra }, { id in ["oggi": "Oggi", "pasti": "Pasti", "acqua": "Acqua", "peso": "Peso", "sette": "Sette giorni", "costanza": "Costanza"][id] ?? id }),
            (.healthOverview, CraftArea.health.rawValue, MacHealthPage.widgets, { L10n.s(MacHealthPage.names[$0] ?? $0) }),
            (.mindHome, CraftArea.mind.rawValue, MacJournalPage.widgets, { ["tempo": "Tempo per te", "checkin": "Come va oggi?", "scrivi": "Scrivi", "medita": "Medita", "rileggi": "Rileggi", "risposte": "I tuoi check-in"][$0] ?? $0 })]
        for (view, page, widgets, name) in pages {
            for (size, pick) in [("partenza", 0), ("piccolo", 1), ("grande", 2)] where pick == 0 || widgets.contains(where: { $0.spans.count > 1 }) {
                if pick > 0 { b.change(page, widgets) { l in for x in widgets { l.resize(x, pick == 2 ? x.spans[x.spans.count - 1] : x.spans[0]) } } }
                nav.show(view); await tall(1700); await wait(1.4)
                let found = widgets.compactMap { x -> (String, CGRect, CGFloat)? in
                    // Un riquadro è largo almeno una colonna: lo stesso nome può averlo anche una voce della barra o di un altro riquadro.
                    guard let r = box(name(x.id)), r.width > 250, r.height > 60, let h = DeskHeights.last["\(page)/\(x.id)"] else { return nil }
                    return (name(x.id), r, r.height - h)
                }
                snap("\(state)-\(view)-\(size)")
                let bands = strips(found.map(\.1)), named = zip(found, bands).map { "\($0.0) \(Int($1.whole))/\(Int($1.half)) (\(Int($0.2)))" }.joined(separator: ", ")
                print("   vuoti, \(state), \(view) \(size): fascia intera/metà (altezza in più): " + named)
                let bad = zip(found, bands).filter { $1.whole > 110 || $1.half > 160 }.map { $0.0.0 }
                check("\(state), \(view) \(size): nessuna fascia vuota\(bad.isEmpty ? "" : ": " + bad.joined(separator: ", "))", bad.isEmpty)
                check("\(state), \(view) \(size): niente tagliato", found.allSatisfy { $0.2 > -1.5 })
            }
            b.reset(page, widgets)
        }
        b.done()
    }

    /// La fascia vuota più alta che si vede in ogni riquadro: `whole` su tutta la larghezza, `half` in una delle due metà di un riquadro largo.
    private static func strips(_ tiles: [CGRect]) -> [(whole: CGFloat, half: CGFloat)] {
        guard let v = top?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return [] }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let data = rep.bitmapData else { return [] }
        let k = CGFloat(rep.pixelsWide) / v.bounds.width, n = rep.bitsPerPixel / 8, line = rep.bytesPerRow, high = v.bounds.height
        func run(_ r: CGRect) -> CGFloat {
            let x0 = Int(r.minX * k), x1 = Int(r.maxX * k), y0 = Int((high - r.maxY) * k), y1 = Int((high - r.minY) * k)
            guard x0 >= 0, x1 <= rep.pixelsWide, y0 >= 0, y1 <= rep.pixelsHigh, y1 > y0 else { return 0 }
            var most = 0, now = 0
            for y in y0..<y1 {
                let first = data + y * line + x0 * n
                let flat = stride(from: x0, to: x1, by: 2).allSatisfy { x in let c = data + y * line + x * n; return (0..<3).allSatisfy { abs(Int(c[$0]) - Int(first[$0])) < 5 } }
                now = flat ? now + 1 : 0; most = max(most, now)
            }
            return CGFloat(most) / k
        }
        return tiles.map { r in
            let i = r.insetBy(dx: 14, dy: 6), w = i.width / 2
            return (run(i), i.width < 620 ? 0 : max(run(CGRect(x: i.minX, y: i.minY, width: w - 20, height: i.height)), run(CGRect(x: i.midX + 20, y: i.minY, width: w - 20, height: i.height))))
        }
    }
}
#endif
#endif
