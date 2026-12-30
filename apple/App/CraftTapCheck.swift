#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// Collaudo dei pulsanti (`--demo --db <archivio di prova> --taps [area]`, solo su Mac e solo in Debug).
///
/// Percorre l'app come farebbe un dito: prima di ogni pressione ricarica i dati di prova, torna a Oggi, passa alla
/// sezione e ripreme i pulsanti che portano alla schermata; poi preme un pulsante nuovo e scrive che cosa si è aperto.
/// Ogni pulsante si prova una volta per schermata (le cifre non contano). Entra in fogli, conferme e menu.
/// Si lancia con `scripts/prova-pulsanti.sh`, che isola il processo: niente rete, cartelle né permessi veri.
@MainActor
enum CraftTapCheck {
    /// Non si premono: aprono finestre del sistema con dati personali, altre app o l'invio.
    private static let skip = ["Scegli dalle Foto", "Scegli dalla libreria", "Condividi il riepilogo", "Scegli il destinatario", "Apri l’app Salute",
                               "Gestisci in Salute di Apple", "Apri Impostazioni", "Apri le Impostazioni", "Apri le impostazioni", "Aggiungi al calendario", "Crea e condividi"]
    private static let roles: Set<NSAccessibility.Role> = [.button, .checkBox, .radioButton, .menuButton, .popUpButton, .link, .disclosureTriangle]

    static func startIfRequested(_ router: CraftRouter) {
        guard CraftLaunch.args.contains("--taps"), CraftLaunch.args.contains("--demo"), CraftLaunch.value("--db") != nil, awake == nil else { return }   // onAppear può ripetersi
        setvbuf(stdout, nil, _IOLBF, 0)
        watchMenus()
        // Senza, il Mac rallenta le attese di una finestra che non è in primo piano.
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "collaudo")
        // SwiftUI costruisce l'albero di accessibilità solo se qualcuno lo chiede: qui lo chiede l'app a se stessa (nessun permesso).
        var out: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), "AXWindows" as CFString, &out)
        Task { await run(router) }
    }
    private static var awake: NSObjectProtocol?
    private static func settle(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    // MARK: Lettura della schermata

    private struct El { let role: NSAccessibility.Role, label: String, value: String, enabled: Bool, node: NSAccessibilityProtocol }

    /// La finestra più in alto: foglio su foglio.
    private static var top: NSWindow? {
        var w = NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.contentView != nil && !($0 is NSPanel) }
        while let s = w?.attachedSheet { w = s }
        return w
    }
    private static var sheets: Int { var n = 0; var w = top; while let p = w?.sheetParent { n += 1; w = p }; return n }

    private static func elements() -> [El] {
        var out: [El] = [], nameless = 0
        func walk(_ any: Any, _ depth: Int) {
            // I nodi di SwiftUI rispondono ai metodi del protocollo ma non lo dichiarano.
            guard depth < 80, let o = any as? NSObject, o.responds(to: #selector(NSAccessibilityProtocol.accessibilityRole)) else { return }
            let e = unsafeBitCast(o, to: NSAccessibilityProtocol.self)
            // Ogni domanda solo a chi sa rispondere: un'eccezione Objective-C fermerebbe il collaudo in silenzio.
            func ask<T>(_ sel: Selector, _ f: () -> T?) -> T? { o.responds(to: sel) ? f() : nil }
            let role = e.accessibilityRole() ?? .unknown
            func s(_ v: Any?) -> String { (v as? String) ?? (v as? NSNumber)?.stringValue ?? "" }
            let label = [ask(#selector(NSAccessibilityProtocol.accessibilityLabel)) { e.accessibilityLabel() },
                         // Sui menu di SwiftUI `accessibilityTitle` solleva un'eccezione: si chiede solo ad AppKit.
                         String(describing: type(of: o)) == "AccessibilityNode" ? nil : ask(#selector(NSAccessibilityProtocol.accessibilityTitle)) { e.accessibilityTitle() }].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            let raw = s(ask(#selector(NSAccessibilityProtocol.accessibilityValue)) { e.accessibilityValue() })
            let picked = ask(#selector(NSAccessibilityProtocol.isAccessibilitySelected)) { e.isAccessibilitySelected() } ?? false
            let on = ask(#selector(NSAccessibilityProtocol.isAccessibilityEnabled)) { e.isAccessibilityEnabled() } ?? true
            // Le barre di scorrimento hanno pulsanti propri, che su iPhone non esistono.
            if role == .scrollBar { return }
            var name = label.isEmpty && role == .staticText ? raw : label
            if name.isEmpty, roles.contains(role) { nameless += 1; name = (role == .menuButton ? "menu senza nome " : "senza nome ") + String(UnicodeScalar(UInt8(64 + min(nameless, 26)))) }
            out.append(El(role: role, label: name, value: raw + (picked ? " [scelto]" : ""), enabled: on, node: e))
            guard o.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) else { return }
            for c in e.accessibilityChildren() ?? [] { walk(c, depth + 1) }
        }
        if let v = top?.contentView { walk(v, 0) }
        return out
    }
    private static func pressable(_ els: [El]) -> [El] { els.filter { roles.contains($0.role) && $0.enabled } }
    private static func fingerprint(_ els: [El]) -> String { els.map { "\($0.role.rawValue)|\($0.label)|\($0.value)" }.joined(separator: "\n") }
    private static func one(_ s: String) -> String { s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{a0}", with: " ").trimmingCharacters(in: .whitespaces) }
    private static func norm(_ s: String) -> String { one(s).replacingOccurrences(of: #"\d+([.,:]\d+)*"#, with: "#", options: .regularExpression) }
    /// Righe dello stesso elenco e giorni del calendario valgono come un pulsante solo.
    private static func kind(_ s: String) -> String {
        let n = norm(s)
        for w in ["Scegli ", "Aggiungi subito ", "Togli "] where n.hasPrefix(w) && n.contains(where: { $0 == " " }) && n.count > w.count + 2 && s.contains(w) && (w != "Togli " || n.hasSuffix("dalla scelta")) && (w != "Scegli " || n.hasSuffix("insieme ad altri")) { return w }
        if n.hasPrefix("Metti "), n.hasSuffix("nel piatto") { return "Metti nel piatto" }
        if n.range(of: "# g · # kcal$", options: .regularExpression) != nil { return "riga alimento" }
        if n.range(of: "^(Lun|Mar|Mer|Gio|Ven|Sab|Dom) # [a-z]{3}: ", options: .regularExpression) != nil { return "giorno del grafico" }
        if n.range(of: "^(Lunedì|Martedì|Mercoledì|Giovedì|Venerdì|Sabato|Domenica) # ", options: .regularExpression) != nil { return n.hasSuffix(" #") ? "giorno" : "giorno con seduta" }
        if n.range(of: ", (Addome|Altro|Bicipiti|Femorali|Glutei|Petto|Polpacci|Quadricipiti|Schiena|Spalle|Tricipiti) · ", options: .regularExpression) != nil { return "riga esercizio" }
        if n.hasPrefix("Meno tempo per ") || n.hasPrefix("Più tempo per ") { return String(n.prefix(15)) }
        for w in ["Sposta su", "Sposta giù"] where n.hasPrefix(w) { return w }
        if n.hasSuffix("Apre la scheda") { return "Apre la scheda" }
        if n.range(of: "^(Lun|Mar|Mer|Gio|Ven|Sab|Dom) # [a-z]{3}$", options: .regularExpression) != nil { return "giorno" }
        return n
    }
    private static let fill = "‹compila i campi›"
    /// I campi di testo sono NSTextField: si scrive come farebbe la tastiera.
    private static func fields(_ v: NSView? = nil) -> [NSTextField] {
        guard let v = v ?? top?.contentView else { return [] }
        if let f = v as? NSTextField, f.isEditable, !f.isHiddenOrHasHiddenAncestor { return [f] }
        return v.subviews.flatMap { fields($0) }
    }
    private static func fillFields() async {
        for i in 0..<fields().count {
            let all = fields(); guard all.indices.contains(i), let w = top else { return }
            w.makeFirstResponder(all[i])
            if let ed = all[i].currentEditor() as? NSTextView { ed.insertText("12", replacementRange: NSRange(location: NSNotFound, length: 0)) }
            await settle(0.2)
        }
        top?.makeFirstResponder(nil)
        await settle(0.6)
    }
    /// Primo testo leggibile che non sia un pulsante: di solito il titolo.
    private static func title(_ els: [El]) -> String {
        one(els.first { !roles.contains($0.role) && $0.label.count > 2 && $0.role != .window && $0.role != .group }?.label ?? els.first { $0.label.count > 2 }?.label ?? "").prefix(60).description
    }
    private static func base(_ s: String) -> String { s.split(whereSeparator: { $0 == ":" || $0 == "~" }).first.map(String.init) ?? s }

    private static func route(_ r: CraftRouter) -> String {
        "[\(r.area.rawValue)] " + r.path.map(\.id).joined(separator: " > ") + (r.sheet.map { " + foglio \($0.id)" } ?? "")
    }
    /// Nome della schermata per non ripetere le prove: rotta senza argomenti, più il titolo se c'è un foglio locale o una conferma.
    private static func screen(_ r: CraftRouter, _ els: [El]) -> String {
        let p = r.sheet ?? r.path.last
        var name = p.map { $0.area.rawValue + "/" + base($0.screen) } ?? r.area.rawValue
        // Le schede interne di Nutrizione sono schermate a sé.
        if let t = els.first(where: { tabs.contains($0.label) && $0.value.contains("[scelto]") }) { name += " (\(t.label))" }
        let local = sheets - (r.sheet == nil ? 0 : 1)
        return local > 0 ? name + " · " + norm(title(els)) : name
    }

    private static let tabs: Set<String> = ["Cruscotto", "Pasti", "Strategia", "Scansiona", "Cerca", "Veloce", "Raccolta"]

    // MARK: Menu

    private static var wantedItem: String?
    private static var menuItems: [String] = []
    private static func watchMenus() {
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            MainActor.assumeIsolated {
                guard let m = n.object as? NSMenu, m !== NSApp.mainMenu else { return }
                menuItems = m.items.filter { !$0.isSeparatorItem && $0.isEnabled }.map(\.title)
                let pick = wantedItem.flatMap { w in m.items.firstIndex { $0.title == w } }
                wantedItem = nil
                trace("menu \(menuItems.count) voci, scelgo \(pick ?? -1)")
                // Chiuso dentro l'avviso di apertura non si riaprirebbe più: si aspetta che sia davvero aperto.
                let t = Timer(timeInterval: 0.15, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        if let pick { m.performActionForItem(at: pick) }
                        m.cancelTracking()
                    }
                }
                RunLoop.main.add(t, forMode: .common); RunLoop.main.add(t, forMode: .eventTracking)
            }
        }
    }

    // MARK: Pressioni

    /// Un passo: la scritta e quale, se più pulsanti hanno la stessa; `item` è la voce di un menu.
    private struct Step: Hashable { let label: String, nth: Int; var item: String? }

    private static func find(_ s: Step, _ list: [El]) -> El? {
        let same = list.filter { $0.label == s.label }
        if same.indices.contains(s.nth) { return same[s.nth] }
        let close = list.filter { norm($0.label) == norm(s.label) }
        return close.indices.contains(s.nth) ? close[s.nth] : close.first
    }
    private static func press(_ s: Step) async -> Bool {
        if s.label == fill { menuItems = []; wantedItem = nil; guard !fields().isEmpty else { return false }; await fillFields(); return true }
        guard let e = find(s, pressable(elements())) else { return false }
        trace("premo \(s.label) \(e.role.rawValue)")
        wantedItem = s.item; menuItems = []
        let isMenu = e.role == .menuButton || e.role == .popUpButton
        let canPress = (e.node as AnyObject).responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress))
        if !(canPress && e.node.accessibilityPerformPress()), isMenu { _ = e.node.accessibilityPerformShowMenu() }
        trace("premuto")
        if isMenu {
            await settle(0.4)
            if menuItems.isEmpty { trace("menu non aperto, ripremo"); _ = e.node.accessibilityPerformPress(); await settle(0.4) }
            if menuItems.isEmpty { trace("menu non aperto, showMenu"); _ = e.node.accessibilityPerformShowMenu() }
        }
        await settle(s.item == nil ? 0.5 : 0.8)
        trace("assestato")
        return true
    }
    private static func trace(_ s: @autoclosure () -> String) { if CraftLaunch.args.contains("--taps-trace") { print("  ·", s()) } }
    private static func closePanels() -> Bool {
        var found = false
        for w in NSApp.windows { if let p = w as? NSSavePanel, p.isVisible { p.cancel(nil); found = true } }
        return found
    }
    /// Dati di prova puliti, da Oggi alla sezione premendo la barra, poi i passi.
    private static func replay(_ r: CraftRouter, _ area: CraftArea, _ steps: [Step]) async -> Bool {
        trace("replay \(area.rawValue) \(steps.map(\.label)) fogli \(sheets)")
        _ = closePanels()
        r.sheet = nil; r.path = []
        // Fogli e conferme delle singole schermate: si chiudono come farebbe un dito, altrimenti d'ufficio.
        for i in 0..<8 where sheets > 0 {
            await settle(0.3)
            guard sheets > 0, let w = top, let p = w.sheetParent else { break }
            let exits = ["Annulla", "Chiudi", "Indietro", "OK", "Non ora", "Cancel", "Vai a questo giorno"]
            let els = pressable(elements())
            if i < 4, let e = exits.lazy.compactMap({ x in els.first { $0.label == x } }).first { _ = e.node.accessibilityPerformPress() }
            else if i > 4 { p.endSheet(w) }
            await settle(0.3)
        }
        if sheets > 0 { print(String(localized: "BLOCCATO: foglio che non si chiude, «\(title(elements()))»")); fflush(stdout); exit(3) }
        trace("chiuso, ricarico")
        _ = try? CoreStore.shared.run("system.load_demo"); CoreStore.shared.refresh()
        CoreStore.shared.failure = nil
        if r.area != .today { r.select(.today) }
        trace("ricaricato")
        await settle(0.35)
        trace("pronto")
        if area != .today, await !press(Step(label: area.title, nth: 0)) { return false }
        // La scheda scelta in Nutrizione resta fra una prova e l'altra.
        if area == .nutrition { await settle(0.2); _ = await press(Step(label: "Cruscotto", nth: 0)) }
        for s in steps { if await !press(s) { return false }; await settle(0.4) }
        return true
    }

    private static func run(_ r: CraftRouter) async {
        await settle(6)
        if let w = top { w.setFrame(NSRect(x: 60, y: 0, width: 430, height: 1400), display: true) }
        await settle(1)
        if CraftLaunch.args.contains("--taps-tree") {
            _ = await replay(r, CraftLaunch.value("--taps").flatMap(CraftArea.init(rawValue:)) ?? .today,
                             (CraftLaunch.value("--taps-start") ?? "").split(separator: ">").map { Step(label: String($0), nth: 0) })
            for e in elements() { print(String(localized: "NODO \(e.role.rawValue) | \(one(e.label)) | \(e.value) | \(e.enabled)")) }
            fflush(stdout); exit(0)
        }
        let only = CraftLaunch.value("--taps").flatMap(CraftArea.init(rawValue:))
        let maxDepth = Int(CraftLaunch.value("--taps-depth") ?? "") ?? 6
        let cap = Int(CraftLaunch.value("--taps-cap") ?? "") ?? 45
        let start = CraftLaunch.value("--taps-start").map { $0.split(separator: ">").map { Step(label: String($0), nth: 0) } } ?? []
        var queue: [(CraftArea, [Step])] = CraftArea.allCases.filter { only == nil || $0 == only }.map { ($0, start) }
        var done = Set<String>(), perScreen: [String: Int] = [:], visited: [String: [String]] = [:]
        var count = 0
        while !queue.isEmpty {
            let (area, steps) = queue.removeFirst()
            guard await replay(r, area, steps) else { print(String(localized: "NODO PERSO \(area.rawValue) \(steps.map(\.label))")); continue }
            let here = elements(), name = screen(r, here)
            let list = pressable(here)
            if visited[name] == nil { visited[name] = list.map { one($0.label) }; print(String(localized: "SCHERMATA \(name) | \(title(here)) | \(list.count) pulsanti | \(list.map { one($0.label) }.joined(separator: " ¦ "))")) }
            var nth: [String: Int] = [:]
            var todo: [Step] = []
            for e in list { let k = nth[e.label, default: 0]; nth[e.label] = k + 1; todo.append(Step(label: e.label, nth: k)) }
            // Il giorno scelto resta fra una prova e l'altra: i pulsanti che lo cambiano vanno per ultimi.
            func moves(_ s: Step) -> Bool { kind(s.label) == "giorno" || s.label.hasPrefix("Settimana ") }
            todo = todo.filter { !moves($0) } + todo.filter(moves)
            if !fields().isEmpty, !steps.contains(where: { $0.label == fill }) { todo.append(Step(label: fill, nth: 0)) }
            while !todo.isEmpty {
                let s = todo.removeFirst()
                let key = name + "|" + kind(s.label) + (s.item.map { "|" + norm($0) } ?? "")
                guard !s.label.isEmpty, done.insert(key).inserted else { continue }
                let shown = one(s.label) + (s.item.map { " › " + $0 } ?? "")
                if skip.contains(where: shown.contains) { print(String(localized: "TAP \(name) | \(shown) | NON PREMUTO (finestra di sistema)")); continue }
                if perScreen[name, default: 0] >= cap { print(String(localized: "TAP \(name) | \(shown) | NON PREMUTO (oltre \(cap) sulla schermata)")); continue }
                // Un pannello rimasto aperto dalla prova prima si richiude al primo giro: si riprova una volta.
                var ready = await replay(r, area, steps)
                if !ready || (s.label != fill && find(s, pressable(elements())) == nil) { ready = await replay(r, area, steps) }
                guard ready else { print(String(localized: "TAP \(name) | \(shown) | NON RAGGIUNTO")); continue }
                let els0 = elements(), from = route(r), before = fingerprint(els0), rev = CoreStore.shared.revision, n0 = sheets
                let isMenu = find(s, pressable(els0))?.role == .menuButton
                guard await press(s) else { print(String(localized: "TAP \(name) | \(shown) | NON C'È")); continue }
                count += 1; perScreen[name, default: 0] += 1; trace("tornato")
                var what: [String] = []
                if closePanels() { what.append("scelta file del sistema"); await settle(0.3) }
                trace("leggo")
                var els = elements()
                trace("letto \(els.count)")
                if fingerprint(els) == before && menuItems.isEmpty { await settle(0.7); if closePanels() { what.append("scelta file del sistema") }; els = elements() }
                let to = route(r), text = els.map(\.label).joined(separator: " ").lowercased()
                if !menuItems.isEmpty && s.item == nil {
                    what.append("menu: " + menuItems.joined(separator: ", "))
                    todo.append(contentsOf: menuItems.map { Step(label: s.label, nth: s.nth, item: $0) })
                }
                if to != from { what.append("\(from) → \(to)") }
                if sheets != n0 { what.append("fogli \(n0) → \(sheets)") }
                if to != from || sheets != n0 { what.append("«\(title(els))»") }
                if r.sheet != nil && !r.path.isEmpty && to != from && from.contains("foglio") { what.append("ATTENZIONE: cambia pagina con un foglio aperto") }
                for bad in ["schermata sconosciuta", "non esiste:", "schermata non trovata", "non trovata", "non trovato", "non è riuscito", "non più collegato"] where text.contains(bad) && !before.lowercased().contains(bad) { what.append(String(localized: "ATTENZIONE: «\(bad)»")) }
                if let f = CoreStore.shared.failure { what.append(String(localized: "ATTENZIONE errore: \(f.message)")) }
                if what.isEmpty, isMenu, s.item == nil { what.append("MENU NON APERTO") }
                if what.isEmpty { what.append(fingerprint(els) != before ? "cambia la schermata" : CoreStore.shared.revision != rev ? "salva (nessun cambio visibile)" : "NESSUN EFFETTO") }
                print(String(localized: "TAP \(name) | \(shown) | \(what.joined(separator: "; "))")); fflush(stdout)
                // Schermata o stato nuovo: si percorre dopo.
                let after = screen(r, els)
                if steps.count < maxDepth, r.area == area || !what[0].contains("→"),
                   pressable(els).contains(where: { !$0.label.isEmpty && !done.contains(after + "|" + kind($0.label)) }), fingerprint(els) != before {
                    // Se ci si arriva tornando indietro, la schermata è già in coda da un'altra strada.
                    if after == name || visited[after] == nil { queue.append((area, steps + [s])) }
                }
            }
        }
        print(String(localized: "FINE: \(count) pulsanti premuti in \(visited.count) schermate"))
        let ways = ["indietro", "chiudi", "annulla", "fatto", "salta", "esci"]
        for (n, l) in visited.sorted(by: { $0.key < $1.key }) where n.contains("/") && !l.contains(where: { b in ways.contains { b.lowercased().contains($0) } }) {
            print(String(localized: "SENZA USCITA? \(n): \(l.joined(separator: " ¦ "))"))
        }
        fflush(stdout); exit(0)
    }
}
#endif
