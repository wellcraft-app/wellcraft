#if DEBUG && os(iOS)
import UIKit

/// `--prova-schede <file>`: in ogni scheda, con «Nota +» chiusa e aperta, il distacco fra testata e pagina, e i comandi fermi allo stesso posto (3-bis).
/// `--prova-fine <file>`: visitate tutte le sezioni, un campo per sezione e un «Fine» solo. Con `--foto <cartella>` anche le immagini.
@MainActor enum PhoneTabsCheck {
    private static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    static func start() {
        if let f = CraftLaunch.value("--prova-schede") { Task { @MainActor in await tabs(f) } }
        if let f = CraftLaunch.value("--prova-fine") { Task { @MainActor in await done(f) } }
    }
    private static func tabs(_ file: String) async {
        await wait(8)
        guard let deck = PhoneDeckCheck.deck, let w = deck.window else { return }
        let nav = MacNavigator.shared, core = CoreStore.shared
        var out: [String] = [], bad = 0
        func check(_ s: String, _ ok: Bool) { if !ok { bad += 1 }; out.append((ok ? "OK  " : "NO  ") + s) }
        for area in deck.order where area != .more && area != .today {
            let all = MacView.allCases.filter { $0.area.craft == area && $0.tabbed }, list = all.isEmpty ? [] : DeskTabs.shown(core, now: all[0]).map(\.view)
            for note in [false, true] {
                var row: CGFloat?
                for v in list.isEmpty ? [nil] : list.map(Optional.some) {
                    if let v { nav.show(v) } else { nav.router?.select(area) }
                    await wait(1); DeskNotes.shared.set(area == .training ? .training : area == .nutrition ? .nutrition : area == .health ? .health : .mind, note); await wait(1)
                    let s = deck.model.spots[area], name = "\(v?.rawValue ?? area.rawValue)\(note ? ", nota aperta" : "")"
                    let gap = (PhoneBand.starts[area] ?? 0) - (PhoneBand.foots[area] ?? 0), over = (s?.band ?? 0) - (PhoneBand.starts[area] ?? 0)
                    check(String(format: "%@: distacco %.1f, pagina sopra il bordo di %.1f", name, gap, over), s?.climbs == true ? abs(gap - 18) < 1 && abs(over - 28) < 1 : abs(gap - 30) < 1 && abs(over + 16) < 1)
                    if let r = row { check("\(name): i comandi non si spostano", abs((s?.row ?? 0) - r) < 0.6) } else { row = s?.row }
                    shot("schede-\(area.rawValue)-\(v?.rawValue ?? "pagina")\(note ? "-nota" : "")", w)
                }
            }
        }
        out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no"); try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
    private static func done(_ file: String) async {
        await wait(8)
        guard let deck = PhoneDeckCheck.deck, let w = deck.window else { return }
        let nav = MacNavigator.shared; var out: [String] = [], bad = 0
        for a in deck.order { nav.router?.select(a); await wait(1.2) }
        for a in deck.order {
            nav.router?.select(a); await wait(1)
            if let p = [CraftArea.today: QuickNoteField.Place.today, .training: .training, .nutrition: .nutrition, .health: .health, .mind: .mind][a] { DeskNotes.shared.set(p, true); await wait(0.8) }
            guard let f = field(w, w) else { out.append("--  \(a.rawValue): nessun campo in vista"); continue }
            f.becomeFirstResponder(); await wait(1.2)
            // Un tasto premuto: «Fine» deve restare anche scrivendo.
            let first = count(f.inputAccessoryView); (f as? UIKeyInput)?.insertText("7"); await wait(0.6)
            let n = first == 1 ? count(f.inputAccessoryView) : first, r = f.convert(f.bounds, to: w)
            let ok = n == 1 && f.isFirstResponder; if !ok { bad += 1 }
            out.append("\(ok ? "OK  " : "NO  ")\(a.rawValue): «Fine» \(n), campo da \(Int(r.minY)) a \(Int(r.maxY))")
            await wait(2.5); shot("fine-\(a.rawValue)", w); (f as? UIKeyInput)?.deleteBackward(); f.resignFirstResponder(); await wait(0.8)
        }
        // Un modulo chiesto da Oggi, con i numeri: si apre in vista, e «Fine» è uno.
        for p in [QuickNoteField.Place.today, .training, .nutrition, .health, .mind] { DeskNotes.shared.set(p, false) }
        nav.router?.select(.today); await wait(1)
        if CraftArea.health.isAvailable { nav.ask(.measure); await form("misura", .health) }
        nav.router?.select(.today); await wait(1); nav.ask(.weight); await form("peso", .nutrition)
        func form(_ name: String, _ a: CraftArea) async {
            // Con il Mac occupato il modulo può metterci di più: si aspetta il campo, poi che la pagina si fermi.
            for _ in 0..<40 where field(w, w) == nil { await wait(0.25) }
            await wait(1.2)
            let f = field(w, w), r = f.map { $0.convert($0.bounds, to: w) } ?? .zero, seen = f != nil && r.minY > w.safeAreaInsets.top && r.maxY < w.bounds.height - 150
            f?.becomeFirstResponder(); await wait(1.2)
            let n = f.map { count($0.inputAccessoryView) } ?? 0, ok = seen && n == 1; if !ok { bad += 1 }
            out.append("\(ok ? "OK  " : "NO  ")da Oggi, \(name): campo in vista \(seen) (\(Int(r.minY))), «Fine» \(n)"); shot("fine-da-oggi-\(name)", w); f?.resignFirstResponder(); await wait(0.8)
        }
        out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no"); try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
    }
    private static func count(_ v: UIView?) -> Int { ((v as? UIToolbar)?.items ?? []).filter { $0.title == L10n.s("Fine") }.count }
    private static func field(_ v: UIView, _ w: UIWindow) -> UIView? {
        if v.isHidden || v.alpha < 0.01 { return nil }
        if v is UITextField || (v as? UITextView)?.isEditable == true, w.bounds.contains(v.convert(CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: w)) { return v }
        for x in v.subviews { if let f = field(x, w) { return f } }
        return nil
    }
    private static func shot(_ name: String, _ w: UIWindow) {
        guard let dir = CraftLaunch.value("--foto") else { return }
        try? UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: false) }.pngData()?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
}
#endif
