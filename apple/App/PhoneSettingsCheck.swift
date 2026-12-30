#if DEBUG && os(iOS)
import SwiftUI

/// Solo nelle prove, con dati inventati: `--demo --prova-impostazioni <file>`. L'ordine dei riquadri misurato sullo schermo, anche con una
/// disposizione salvata contraria; i collegamenti alle voci spostate; l'editor aperto da «Usa come base». Le immagini vanno accanto al file.
@MainActor enum PhoneSettingsCheck {
    static func start() {
        guard let file = CraftLaunch.value("--prova-impostazioni") else { return }
        Task { @MainActor in
            var out: [String] = [], bad = 0
            @MainActor func check(_ what: String, _ ok: Bool, _ how: String = "") { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)\(ok || how.isEmpty ? "" : "  \(how)")") }
            @MainActor func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            await wait(4)
            guard CraftLaunch.isTrial else { try? "NO  serve --demo\nFINE: 0 riusciti, 1 no".write(toFile: file, atomically: true, encoding: .utf8); return }
            let core = CoreStore.shared, nav = MacNavigator.shared, boards = DeskBoards.shared, unfold = DeskUnfold.shared, page = PhoneSettingsHome.page
            let dir = URL(fileURLWithPath: file).deletingLastPathComponent(), scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            @MainActor func image(_ w: UIWindow) -> Data? { UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }.pngData() }
            @MainActor func snap(_ name: String) { if let w = scene?.keyWindow { try? image(w)?.write(to: dir.appendingPathComponent("impostazioni-\(name).png")) } }
            @MainActor func order() -> [String] { SettingsSpot.seen.sorted { $0.value.minY < $1.value.minY }.map { $0.key } }

            // 1. L'ordine. La disposizione del Mac, al contrario e con riquadri nascosti, non deve contare.
            let wanted = ["suggerimento", "settings", "permits", "you", "privacy", "sync", "transfer", "about"]
            let macs = boards.saved("impostazioni")
            boards.receive("impostazioni", #"{"order":["about","transfer","privacy","settings","sync","profile","notes","trash","program","permits"],"hidden":["settings","privacy"]}"#)
            let proposed = core.perform("context.propose", ["area": "nutrition", "kind": "preference", "title": "Nota inventata", "preview": false])?["note"]["id"].string
            check("nota inventata proposta", proposed != nil)
            nav.show(.moreHome); await wait(2); snap("inizio")
            check("l'ordine è quello deciso", order() == wanted, order().joined(separator: ", "))
            if let r = SettingsSpot.seen["suggerimento"], let w = scene?.keyWindow {
                check("il suggerimento si vede senza scorrere", r.minY > 0 && r.maxY < w.bounds.height / 2, "\(r)")
                check("il suggerimento si tocca con il dito", r.height >= 44 && r.width >= 280, "\(r)")
            } else { check("il suggerimento c'è", false) }
            boards.receive(page, #"{"order":["about","suggerimento","privacy"],"hidden":["suggerimento","settings"]}"#); await wait(1)
            check("neppure una disposizione di questa pagina lo sposta o lo nasconde", order().first == "suggerimento", order().joined(separator: ", "))
            boards.forget([page, "impostazioni"]); if let macs { boards.receive("impostazioni", macs) }; await wait(1)
            check("tolta quella, l'ordine torna", order() == wanted, order().joined(separator: ", "))

            // 2. Chi cerca una voce spostata trova aperto il riquadro giusto, con dentro qualcosa.
            let home: [SettingsTile: String] = [.trash: "permits", .notes: "you", .profile: "you", .sync: "sync", .privacy: "privacy", .transfer: "transfer", .about: "about"]
            for s in SettingsTile.allCases {
                nav.show(.todayDay); await wait(0.8); nav.open(s); await wait(1.6)
                let top = unfold.top(page)
                check("\(s.rawValue): si arriva in Impostazioni", nav.router?.area == .more)
                if let tile = home[s] {
                    check("\(s.rawValue): si apre in «\(tile)»", top?.slot.tile == tile, top?.slot.tile ?? "niente")
                    check("\(s.rawValue): non è vuoto", (top?.height ?? 0) > 120, "\(top?.height ?? 0)")
                    if s != .privacy { check("\(s.rawValue): il titolo è il suo", top?.title == s.title, top?.title ?? "") }
                } else { check("\(s.rawValue): si sceglie sul Mac, qui non si apre niente", top == nil) }
                snap(s.rawValue)
                unfold.leave {}; await wait(0.6)
            }
            check("la nota proposta è fra quelle da confermare", PhoneSettingsHome.waiting(core) >= 1)
            if let proposed { _ = core.perform("context.forget", ["id": proposed, "hard": true, "preview": false, "explicit": true]) }

            // 3. «Usa come base»: la riga c'è solo lì.
            let run: [String: Any] = ["name": "Uscita inventata", "sport": "run", "target_s": 1800]
            let plan: [String: Any] = ["area": "cardio", "name": "Primavera inventata", "sessions": [run], "date": core.today]
            if let id = core.perform("plans.save", plan)?["id"].int, let scene {
                let copy = PlanEdit.of(core.get("plans.base", ["source": "plan", "id": id]), plan: nil, core), own = PlanEdit.of(core.get("plans.get", ["id": id]), plan: id, core)
                check("copia: lo dice; modifica e nuova: no", copy.copied && !own.copied && !PlanEdit.empty("cardio").copied)
                @MainActor func draw(_ d: PlanEdit) async -> Data? {
                    let w = UIWindow(windowScene: scene); w.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
                    w.rootViewController = UIHostingController(rootView: PlanEditorSheet(draft: d) {}.environmentObject(core)); w.isHidden = false; await wait(0.8)
                    let i = image(w); w.isHidden = true; return i
                }
                var plain = copy; plain.copied = false
                let a = await draw(copy), b = await draw(plain), c = await draw(plain)
                check("la riga si vede nell'editor", a != nil && a != b && b == c)
                try? a?.write(to: dir.appendingPathComponent("editor-usa-come-base.png"))
                core.perform("plans.delete", ["id": id])
            } else { check("programmazione inventata salvata", false) }
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}
#endif
