#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Salute in Oggi: `--desk-salute-oggi`. Dati inventati.
extension MacDeskCheck {
    static func todayHealth() async {
        typealias T = MacTodayHealthTile
        // MARK: Quante righe, logica pura
        var bad = 0
        for n in [0, 1, 4] { for r in 0...3 where n + r > 0 { for side in [false, true] {
            let own = T.plan(n, r, side: side, room: nil)
            if own.next + own.recent == 0 { bad += 1 }
            for room in stride(from: own.height, through: 620, by: 7) {
                let p = T.plan(n, r, side: side, room: room)
                if p.height > room + 0.5 || p.next < own.next { bad += 1 }
                // Dove avanza una riga c'è qualcosa: resta vuoto solo quando è tutto in vista.
                if p.acts < 2, !side, room - p.height >= T.act + T.head * 2 { bad += 1 }
            }
        } } }
        check("mai una riga tagliata né un vuoto con altro da mostrare", bad == 0)
        check("ogni tipo di voce ha un'icona che esiste", [T.Row.Kind.visit, .deadline, .doses, .labs, .document, .measure, .note, .addVisit, .addDocument].allSatisfy { CraftIcons.all.contains(T.icon($0)) })
        check("da solo non allunga i vicini", T.plan(4, 3, side: false, room: nil).height <= 5 * T.line + 2 * T.head)

        // MARK: Che cosa c'è
        for (list, del) in [("health.appointments.list", "health.appointments.delete"), ("health.deadlines.list", "health.deadlines.delete"), ("health.documents.list", "health.documents.delete"),
                            ("health.measurements.list", "health.measurements.delete"), ("health.journal.list", "health.journal.delete"), ("labs.list", "labs.delete")] {
            for x in core.get(list).array { _ = core.perform(del, ["id": x["id"].int ?? 0]) }
        }
        await wait(0.6)
        let today = core.today, name = L10n.s("Salute")
        func day(_ n: Int) -> String { MacFmt.shift(today, days: n) }
        func widgets() -> [DeskWidget] { MacTodayPage.widgets(core, core.get("today.page", ["date": today, "now": core.nowTime])) }
        /// «Salute» è anche una voce della barra: il riquadro è quello con «Apri Salute» dentro.
        func tile() -> CGRect? {
            guard let w = top, let b = elements().first(where: { $0.label == L10n.s("Apri Salute") }).map({ w.convertFromScreen($0.node.accessibilityFrame()) }) else { return nil }
            return elements().filter { $0.label == name }.map { w.convertFromScreen($0.node.accessibilityFrame()) }.filter { $0.contains(CGPoint(x: b.midX, y: b.midY)) }.max { $0.height < $1.height }
        }
        func leftovers() -> Bool { !HealthSeries.all(core).isEmpty }
        nav.show(.todayDay); await tall(2200); await wait(1.4)
        if !leftovers() { check("senza niente il riquadro non c'è", !widgets().contains { $0.id == "salute" }) }
        _ = core.perform("health.measurements.save", ["kind": "glucose", "value": 987, "unit": "mg/dL", "at": "\(day(0))T00:01:00"])
        _ = core.perform("labs.save_many", ["items": [["name": "Esame inventato", "value_text": "654,3", "unit": "mg/dL"]], "date": day(-12)])
        _ = core.perform("health.journal.save", ["text": "Testo riservato inventato", "at": "\(day(-3))T10:00:00"])
        await wait(1.2)
        check("solo recenti: il riquadro c'è", widgets().contains { $0.id == "salute" } && T.next(core).isEmpty && !T.recent(core).isEmpty)
        snap("salute-oggi-solo-recenti")
        _ = core.perform("health.appointments.save", ["title": "Visita passata inventata", "starts_at": "\(day(0))T00:00:00"])
        _ = core.perform("health.appointments.save", ["title": "Visita di stasera", "starts_at": "\(day(0))T23:59:00"])
        _ = core.perform("health.deadlines.save", ["title": "Scadenza superata inventata", "kind": "Altro", "due": day(-9)])
        await wait(1); check("1 in arrivo: quella di oggi non ancora passata", T.next(core).map(\.title) == ["Visita di stasera"]); snap("salute-oggi-1")
        for i in 1...9 {
            if i % 2 == 0 { _ = core.perform("health.appointments.save", ["title": "Visita inventata \(i)", "starts_at": "\(day(i * 5))T09:00:00"]) }
            else { _ = core.perform("health.deadlines.save", ["title": "Scadenza inventata \(i)", "kind": "Altro", "due": day(i * 5)]) }
            if i == 3 { await wait(1); check("4 in arrivo", T.coming(core).count == 4); snap("salute-oggi-4") }
        }
        await wait(1)
        check("10 in arrivo: le prime quattro, visite e scadenze insieme per data", T.coming(core).map(\.title) == ["Visita di stasera", "Scadenza inventata 1", "Visita inventata 2", "Scadenza inventata 3"])
        let b = DeskBoards.shared
        for (size, span) in [("piccolo", DeskSpan.small), ("grande", .wide)] {
            b.change("today", widgets()) { l in if let w = widgets().first(where: { $0.id == "salute" }) { l.resize(w, span) } }
            for w in [1440.0, 1000, 700] {
                await tall(2600, width: w); await wait(1.2); snap("salute-oggi-\(size)-\(Int(w))")
                let r = tile(), h = DeskHeights.last["today/salute"]
                check("\(size), finestra \(Int(w)): niente è tagliato", r != nil && h != nil && (r?.height ?? 0) - (h ?? 0) > -1.5)
                let seen = elements().filter { e in guard let r, let f = top?.convertFromScreen(e.node.accessibilityFrame()) else { return false }; return r.contains(CGPoint(x: f.midX, y: f.midY)) }.map { "\($0.label) \($0.value)" }.joined(separator: "\n")
                check("\(size), finestra \(Int(w)): si legge il contenuto", seen.contains("Visita di stasera"))
                check("\(size), finestra \(Int(w)): mai un valore, il testo di una nota o una scadenza passata", !["987", "654", "mg/dL", "riservato", "superata", "passata"].contains { seen.contains($0) })
            }
        }
        b.reset("today", widgets()); await tall(2200); await wait(1)
        await press("Scadenza inventata 1", 0, exact: false); await wait(1.2); snap("salute-oggi-aperta"); check("una riga apre la sua voce", nav.view == .healthOverview || opened || has("Scadenza inventata 1"))
        await type("\u{1b}", 53); await wait(0.6)
        b.reset("today", widgets()); b.done()
    }
}
#endif
#endif
