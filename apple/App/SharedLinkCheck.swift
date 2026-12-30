#if DEBUG
import SwiftUI

/// Solo nelle prove: l'app vera guidata da uno script, `--db <file> --prova-legame <cartella> --prova-nome <mac|tel>`.
/// Legge `<nome>.in` (un comando per riga: `n comando argomenti`) e scrive `<nome>.out`. Le credenziali restano in memoria.
@MainActor enum SharedLinkCheck {
    private static var started = false
    static func start(_ show: @escaping (MacView) -> Void) {
        guard !started, let dir = CraftLaunch.value("--prova-legame"), let who = CraftLaunch.value("--prova-nome"), CraftLaunch.value("--db") != nil else { return }
        started = true; SyncKeychain.memory = [:]
        let m = SyncModel.shared, boards = DeskBoards.shared, shared = DeskShared.shared
        func state() -> String {
            DeskShared.pages.compactMap { p -> String? in
                guard let w = boards.known[p] else { return nil }
                let l = boards.layout(p, w)
                return p + "=" + l.shown(w).map { "\($0.id):\(l.span($0))" }.joined(separator: ",")
            }.sorted().joined(separator: " ") + " | acceso=\(shared.on) chiede=\(shared.asking.sorted().joined(separator: ",")) collegato=\(m.isLinked) scambi=\(m.exchanged) diverse=\(m.review.count) errore=\(m.failed)"
        }
        func run(_ a: [String]) async throws -> String {
            switch a[0] {
            case "crea": return try await m.createGroup(hostHere: false, address: "", port: 0, remote: a[1], ownerToken: a[2])
            case "unisci": try await m.join(try m.parse(code: a[1])); return "ok"
            case "ora": await m.syncNow(); return state()
            case "apri": if let v = MacView(rawValue: a[1]) { show(v) }; try? await Task.sleep(nanoseconds: 1_500_000_000); return state()
            case "acceso": shared.turn(a[1] == "si"); return state()
            case "scelgo": shared.choose(mine: a[1] == "mio"); return state()
            case "nascondi", "aggiungi", "primo", "formato":
                guard let w = boards.known[a[1]], let x = w.first(where: { $0.id == a[2] }) else { return "manca \(a[1]) \(a[2])" }
                boards.change(a[1], w) { l in
                    switch a[0] {
                    case "nascondi": l.hide(x.id)
                    case "aggiungi": l.add(x.id)
                    case "primo": l.move(x.id, to: 0, w)
                    default: if let s = x.spans.first(where: { "\($0)" == a[3] }) { l.resize(x, s) }
                    }
                }
                return state()
            case "alimento": _ = CoreStore.shared.perform("nutrition.foods.save", ["name": a[1], "kcal": 100]); return "ok"
            case "chiudi": exit(0)
            default: return state()
            }
        }
        Task { @MainActor in
            var done = 0
            while true {
                try? await Task.sleep(nanoseconds: 150_000_000)
                let lines = ((try? String(contentsOfFile: "\(dir)/\(who).in", encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
                guard let next = lines.first(where: { ($0.first.flatMap { Int($0) } ?? 0) > done }), next.count > 1 else { continue }
                done = Int(next[0]) ?? done
                let r: String
                do { r = try await run(Array(next.dropFirst())) } catch { r = "ERRORE \(error.localizedDescription)" }
                try? "\(done) \(r)".write(toFile: "\(dir)/\(who).out", atomically: true, encoding: .utf8)
            }
        }
    }
}
#endif
