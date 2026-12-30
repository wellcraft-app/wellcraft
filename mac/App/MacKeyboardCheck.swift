#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Uso con la sola tastiera: `--desk-tastiera`. Con Tab si passa da ogni campo e dalla barra laterale, e il giro si chiude.
/// Non prova i pulsanti: entrano nel giro solo con «Navigazione da tastiera» accesa nelle impostazioni del Mac.
extension MacDeskCheck {
    /// Tab arriva solo alla finestra attiva, e quella di prova non lo è: si chiama il comando che Tab esegue.
    private static func tab() async {
        if let text = top?.firstResponder as? NSTextView { text.doCommand(by: #selector(NSResponder.insertTab(_:))) } else { top?.selectNextKeyView(nil) }
        await wait(0.06)
    }
    private static func strike(_ code: CGKeyCode) async {
        if let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true), let e = NSEvent(cgEvent: cg) { top?.sendEvent(e) }
        await wait(0.6)
    }
    private static func id(_ e: El) -> String { let f = e.node.accessibilityFrame(); return "\(e.label)|\(Int(f.midX)),\(Int(f.midY))" }
    private static func focused() -> El? {
        elements().last { e in
            guard let o = e.node as? NSObject, o.responds(to: #selector(NSAccessibilityProtocol.isAccessibilityFocused)), e.node.isAccessibilityFocused() else { return false }
            return e.node.accessibilityRole() != .group && e.node.accessibilityRole() != .window
        }
    }
    private static let roles: Set<NSAccessibility.Role> = [.textField, .textArea]
    /// Un giro intero di Tab: gli elementi toccati, nell'ordine.
    private static func round(_ most: Int = 160) async -> [String] {
        var seen: [String] = [], empty = 0
        for _ in 0..<most {
            await tab()
            guard let f = focused() else { empty += 1; if empty > 6 { break }; continue }
            let i = id(f)
            if seen.contains(i) { if i == seen.first { break }; if seen.last == i { empty += 1; if empty > 6 { break } }; continue }
            seen.append(i)
        }
        return seen
    }
    /// Un tasto o un clic come arrivano dal sistema: passano dalla coda, così l'app sa qual è l'evento in corso.
    private static func post(_ e: NSEvent?) async { if let e { NSApp.postEvent(e, atStart: false) }; await wait(0.5) }
    private static func key(_ code: UInt16, _ s: String) async {
        await post(main.flatMap { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: $0.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) })
    }
    /// L'anello della barra: mai all'apertura né con il mouse, sì con Tab e le frecce, via al primo clic.
    static func ring() async {
        let bar = DeskLocal.shared
        for (short, name) in [(false, "larga"), (true, "stretta")] {
            bar.collapsed = short; await wait(0.6)
            check("anello, barra \(name): all'apertura non c'è", !bar.keyed)
            await press("Allenamento"); snap("anello-\(name)-clic")
            check("anello, barra \(name): con un clic non c'è", !bar.keyed && nav.view == .trainHome)
            await strike(125); snap("anello-\(name)-freccia")
            check("anello, barra \(name): con la freccia c'è", bar.keyed && nav.view == .trainHome)
            await strike(36); snap("anello-\(name)-invio")
            check("anello, barra \(name): Invio apre la voce e l'anello resta", bar.keyed && nav.view == .nutHome)
            await strike(125); await strike(49)
            check("anello, barra \(name): lo spazio apre la voce", bar.keyed && nav.view == .healthOverview)
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { await post(main.flatMap { NSEvent.mouseEvent(with: t, location: CGPoint(x: $0.frame.width - 6, y: 6), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: $0.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) }) }
            check("anello, barra \(name): un clic lo toglie", !bar.keyed)
            top?.makeFirstResponder(nil); await wait(0.3)
            for _ in 0..<40 where !bar.keyed { await key(48, "\t"); await tab() }
            check("anello, barra \(name): con Tab c'è", bar.keyed); snap("anello-\(name)-tab")
            await press("Oggi")
            check("anello, barra \(name): cliccando un'altra voce sparisce", !bar.keyed)
        }
        bar.collapsed = false; nav.show(.todayDay); await wait()
    }
    static func keyboard() async {
        pretendKey()
        await ring()
        let pages: [(MacView, String)] = [(.todayDay, "Oggi"), (.trainHome, "Allenamento"), (.nutHome, "Nutrizione"), (.healthOverview, "Salute"), (.mindHome, "Diario"), (.moreHome, "Impostazioni"), (.settings, "Preferenze"), (.trainPrograms, "Schede"), (.trainHistory, "Storico"), (.nutFoods, "Alimenti"), (.nutShopping, "Spesa"), (.nutPantry, "Credenza")]
        for (view, name) in pages {
            nav.show(view); await wait(1.2)
            let seen = await round()
            guard let w = top else { return }
            let all = elements().filter { $0.enabled && !$0.label.isEmpty && $0.node.accessibilityRole().map(roles.contains) == true && w.frame.intersects($0.node.accessibilityFrame()) && $0.node.accessibilityFrame().width > 1 }
            let missed = all.filter { !seen.contains(id($0)) }.map { "\($0.node.accessibilityRole()?.rawValue ?? "") \($0.label.prefix(40))" }
            print("TASTIERA \(name): Tab passa da \(seen.count); campi visibili \(all.count); mai raggiunti \(missed.count): \(missed.prefix(25).joined(separator: " / "))")
            print("   ordine: \(seen.prefix(30).map { String($0.split(separator: "|").first ?? "").prefix(24) }.joined(separator: " > "))")
            check("tastiera, \(name): Tab passa da ogni campo", missed.isEmpty)
            check("tastiera, \(name): il giro torna alla barra laterale", seen.contains { $0.hasPrefix(L10n.s("Impostazioni")) })
            snap("tastiera-\(name)")
        }
        // «Personalizza» con la tastiera: Tab su un widget, freccia, Spazio, Canc.
        nav.show(.nutHome); await wait(1.2); await press("Personalizza"); await wait(0.5)
        func places() -> [String] { elements().filter { $0.label.hasPrefix("Nascondi, ") }.map { String($0.label.dropFirst(10)) } }
        let start = places(); var found = false
        for _ in 0..<12 where !found {
            await tab()
            let all = elements().filter { e in (e.node as? NSObject)?.responds(to: #selector(NSAccessibilityProtocol.isAccessibilityFocused)) == true && e.node.isAccessibilityFocused() }
            found = all.contains { e in start.contains { e.label.hasSuffix($0) } }
        }
        await strike(124); let moved = places(); await strike(49); snap("tastiera-modifica"); await strike(51); let less = places()
        print("TASTIERA modifica: \(start) -> \(moved) -> \(less)")
        check("tastiera, modifica: la freccia sposta il widget", found && moved != start && moved.sorted() == start.sorted())
        check("tastiera, modifica: Canc nasconde il widget", less.count == start.count - 1)
    }
}
#endif
#endif
