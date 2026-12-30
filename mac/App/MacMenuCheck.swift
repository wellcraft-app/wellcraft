#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// I menu degli esercizi nella seduta, con clic del mouse che passano dalla finestra: `--desk-menu`. Premere il pulsante via accessibilità
/// non basta: apre il menu anche dove il mouse non lo raggiunge. Tutto inventato.
extension MacDeskCheck {
    private static var shownItems: [String]?
    /// Un clic in quel punto della finestra. Restituisce le voci del menu che si è aperto, o niente.
    static func click(_ p: CGPoint) async -> [String]? {
        guard let w = top else { return nil }
        shownItems = nil; var ended = 0, began = 0
        let c = NotificationCenter.default
        let a = c.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            MainActor.assumeIsolated {
                began += 1
                guard let m = n.object as? NSMenu, shownItems == nil else { return }
                shownItems = m.items.filter { !$0.isSeparatorItem }.map(\.title)
                // Si chiude un attimo dopo, come farebbe Esc: chiuderlo mentre si apre lascerebbe il pulsante convinto di averlo ancora aperto.
                let t = Timer(timeInterval: 0.08, repeats: false) { _ in MainActor.assumeIsolated { m.cancelTracking() } }
                RunLoop.main.add(t, forMode: .eventTracking); RunLoop.main.add(t, forMode: .common)
            }
        }
        let b = c.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { ended += 1 } }
        func post(_ k: NSEvent.EventType) {
            if let e = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: k == .leftMouseDown ? 1 : 0) { NSApp.postEvent(e, atStart: false) }
        }
        post(.leftMouseDown); await wait(0.03); post(.leftMouseUp); await wait(0.45)
        c.removeObserver(a); c.removeObserver(b)
        if began != ended { print("   menu aperti \(began), chiusi \(ended)") }
        return shownItems
    }
    private static func menus() -> [(String, CGRect)] {
        guard let w = top else { return [] }
        let l = elements().filter { $0.label == L10n.s("Altro") || $0.label.hasPrefix(L10n.s("Altro") + ", ") }.map { ($0.label, w.convertFromScreen($0.node.accessibilityFrame())) }
        // Quello della testata sta più in alto dei riquadri degli esercizi.
        return l.filter { $0.1.maxY < (w.contentView?.bounds.height ?? 0) - 90 }.sorted { abs($0.1.midY - $1.1.midY) > 20 ? $0.1.midY > $1.1.midY : $0.1.minX < $1.1.minX }
    }

    static func exerciseMenus() async {
        let days = core.get("training.programs.list").array.flatMap { core.get("training.programs.get", ["id": $0["id"].int ?? 0])["days"].array }
        let day = days.first { d in d["exercises"].array.contains { $0["name"].str.contains("Pressa") || $0["exercise"]["name"].str.contains("Pressa") } } ?? days.first
        nav.ask(.session(day?["id"].int ?? 0)); await wait(2)
        if core.get("training.workout.active").isNull { core.perform("training.workout.start", ["program_day_id": day?["id"].int ?? 0]); await wait(1) }
        nav.show(.trainWorkout); await wait(1.5)
        let names = core.get("training.workout.active")["exercises"].array.map { $0["name"].str }
        print("esercizi:", names.joined(separator: ", "))
        // Il controllo della prova: un menu che si apre di sicuro deve aprirsi anche qui, più volte di seguito.
        if let w = top, let e = elements().filter({ $0.label == L10n.s("Altro") }).map({ w.convertFromScreen($0.node.accessibilityFrame()) }).max(by: { $0.maxY < $1.maxY }) {
            var row = ""; for _ in 0..<4 { row += await click(CGPoint(x: e.midX, y: e.midY)) == nil ? "." : "X" }
            check("controllo: il menu della testata si apre con quattro clic di fila (\(row))", row == "XXXX")
        }
        AssistantPrograms.fakes = [.claude: fake]; Assistant.shared.use(.claude)
        for (width, chat) in [(1920.0, false), (1440, false), (1100, false), (1920, true)] {
            Assistant.shared.shown = chat
            main?.setContentSize(NSSize(width: width, height: 1200)); await wait(1.2)
            for finishing in [false, true] {
                if finishing { await press("Termina"); await wait(1) }
                let all = menus(), how = "\(Int(width))\(chat ? " con la chat" : "")\(finishing ? ", con «Termina la seduta»" : "")"
                snap("seduta-\(Int(width))\(chat ? "-chat" : "")\(finishing ? "-termina" : "")")
                check("\(how): un menu per esercizio", width < 1200 || chat ? !all.isEmpty : all.count == names.count) // in una colonna gli ultimi sono sotto, non ancora disegnati
                for (i, m) in all.enumerated() where m.1.minY > 10 {
                    // Una fila di clic da sinistra a destra, a mezza altezza, e una dall'alto in basso al centro.
                    var row = "", column = "", items: [String] = []
                    for dx in stride(from: -26.0, through: 26, by: 4) { let r = await click(CGPoint(x: m.1.midX + dx, y: m.1.midY)); row += r == nil ? "." : "X"; if let r { items = r } }
                    for dy in stride(from: -20.0, through: 20, by: 4) { column += await click(CGPoint(x: m.1.midX, y: m.1.midY + dy)) == nil ? "." : "X" }
                    let name = names.indices.contains(i) ? names[i] : "?"
                    print("   \(how), \(name): riquadro \(Int(m.1.width))×\(Int(m.1.height)) a x \(Int(m.1.minX)); orizzontale \(row) verticale \(column)")
                    var whole = m.1.width >= 34 && m.1.height >= 34
                    for (x, y) in [(3.0, 0.0), (-3, 0), (0, 3), (0, -3)] {
                        let p = CGPoint(x: x == 0 ? m.1.midX : x > 0 ? m.1.minX + x : m.1.maxX + x, y: y == 0 ? m.1.midY : y > 0 ? m.1.minY + y : m.1.maxY + y)
                        if await click(p) == nil { whole = false }
                    }
                    check("\(how): il menu di \(name) si apre con un clic, in tutto il pulsante", whole && items.contains(L10n.s("Riscaldamento")))
                    check("\(how): il menu di \(name) dice di chi è", m.0 == L10n.s("Altro") + ", " + L10n.s(name))
                }
                if finishing { await press("Annulla"); await wait(0.8) }
            }
        }
        Assistant.shared.use(nil); AssistantPrograms.fakes = [:]
        nav.show(.trainIntervals); await wait(1.2)
        check("Timer: VoiceOver trova i menu fatti della sola icona", elements().contains { $0.label.hasPrefix(L10n.s("Altre azioni per")) || $0.label.contains("Altre azioni per") })
        nav.show(.trainWorkout); await wait(1.2)
        // Durante il recupero la pagina si ridisegna ogni secondo: il menu si apre lo stesso.
        main?.setContentSize(NSSize(width: 1440, height: 900)); await wait(1)
        if let s = elements().first(where: { $0.node.accessibilityRole() == .checkBox }) { _ = s.node.accessibilityPerformPress(); await wait(1.5) }
        snap("seduta-recupero"); check("recupero in corso", has("Salta"))
        for (i, m) in menus().prefix(3).enumerated() { check("durante il recupero: il menu \(i + 1) si apre", await click(CGPoint(x: m.1.midX, y: m.1.midY)) != nil) }
    }
}
#endif
