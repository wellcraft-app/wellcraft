#if DEBUG && os(iOS)
import SwiftUI

/// Solo nelle prove: `--prova-nota <file>` apre ogni sezione e misura dove stanno «Nota +» e il suo campo. Devono stare nello stesso punto ovunque.
@MainActor enum PhoneNoteCheck {
    /// `--largo 375`: la finestra stretta come l'iPhone più piccolo che regge iOS 17, senza un secondo simulatore. `--alto 706`: anche bassa (667 punti, più i 39 che qui porta via in più la barra in alto).
    private static func narrow() {
        guard let w = CraftLaunch.value("--largo").flatMap(Double.init) else { return }
        for s in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) { for v in s.windows { v.frame.size.width = w; if let h = CraftLaunch.value("--alto").flatMap(Double.init) { v.frame.size.height = h } } }
    }
    static func start() {
        if CraftLaunch.value("--largo") != nil { Task { @MainActor in for _ in 0..<20 { narrow(); try? await Task.sleep(nanoseconds: 100_000_000) } } }
        guard let file = CraftLaunch.value("--prova-nota") else { return }
        Task { @MainActor in
            let nav = MacNavigator.shared, notes = DeskNotes.shared
            var pages: [(MacView, QuickNoteField.Place, String)] = [(.todayDay, .today, "oggi"), (.trainHome, .training, "allenamento"), (.trainStrength, .training, "forza"), (.trainCardio, .training, "cardio"),
                                                                    (.trainSports, .training, "altri sport"), (.trainIntervals, .training, "timer"), (.trainMobility, .training, "mobilità"), (.trainHistory, .training, "storico"), (.nutHome, .nutrition, "nutrizione")]
            // Le schede di Nutrizione hanno la stessa testata; con `--largo 375` si vede che la fila dei pulsanti sta su una riga.
            pages += [(.nutFoods, .nutrition, "alimenti"), (.nutSaved, .nutrition, "ricette"), (.nutPlan, .nutrition, "piano"), (.nutShopping, .nutrition, "spesa"), (.nutPantry, .nutrition, "credenza")]
            #if !WC_STORE
            pages.append((.healthOverview, .health, "salute"))
            #endif
            if CraftArea.mind.isAvailable { pages.append((.mindHome, .mind, "diario")) }
            var out: [String] = [], bad = 0
            func check(_ what: String, _ ok: Bool, _ how: String = "") { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(what)\(ok ? "" : "  \(how)")") }
            func write(_ r: CGRect) -> String { String(format: "x %.3f y %.3f l %.3f a %.3f", r.minX, r.minY, r.width, r.height) }
            func same(_ what: String, _ list: [(String, CGRect)], width: Bool) {
                guard let first = list.first else { return check(what, false, "nessuna misura") }
                for (n, r) in list {
                    // Il pulsante è fermo al margine sinistro: in Diario il nome è più lungo e cresce verso destra.
                    let side = r.minX - first.1.minX
                    let d = [side, r.minY - first.1.minY, r.height - first.1.height] + (width && n != "diario" || what.hasPrefix("campo") ? [r.width - first.1.width] : [])
                    check("\(what), \(n): come \(first.0)", !d.contains { abs($0) > 0.01 }, "\(write(r)) invece di \(write(first.1))")
                }
            }
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            await wait(3)
            notes.set(.today, false); await wait(1)
            for open in [false, true] {
                nav.show(pages[0].0); await wait(1.5); notes.set(.today, open); await wait(1.2)
                if open { QuickNoteDraft.kept[.today] = (text: "prova inventata", area: nil) }
                var buttons: [(String, CGRect)] = [], fields: [(String, CGRect)] = []
                for (v, p, name) in pages {
                    nav.show(v); await wait(1.4); notes.drawn = [:]; notes.fields = [:]; notes.measure += 1; await wait(0.4)
                    let how = open ? "aperto" : "chiuso"
                    check("\(name), \(how): c'è il pulsante", notes.drawn[p] != nil); if let r = notes.drawn[p] { buttons.append((name, r)) }
                    check("\(name), \(how): il campo \(open ? "è rimasto aperto" : "non c'è")", (notes.fields[p] != nil) == open); if let r = notes.fields[p] { fields.append((name, r)) }
                }
                same("pulsante \(open ? "aperto" : "chiuso")", buttons, width: true)
                if open { same("campo", fields, width: true) }
            }
            nav.show(.todayDay); await wait(1); check("il testo scritto in Oggi c'è ancora", QuickNoteDraft.kept[.today]?.text == "prova inventata")
            QuickNoteDraft.kept[.today] = nil; notes.set(.today, false)
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }
}

/// Solo nelle prove: `--prova-testata <cartella>` porta il dito da una sezione all'altra a passi di un dodicesimo, nei due versi, e a ogni passo salva la finestra
/// e scrive dove stanno i pezzi della testata. `--scorsa 300`: la pagina di partenza è già scorsa. `--nota`: con il campo aperto.
@MainActor enum PhoneDeckCheck {
    static weak var deck: SectionDeckView?
    static func start() {
        if CraftLaunch.args.contains("--prova-tocchi") { return taps() }
        guard let dir = CraftLaunch.value("--prova-testata") else { return }
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            await wait(8)
            guard let deck, let w = deck.window else { return }
            let nav = MacNavigator.shared, down = CGFloat(Double(CraftLaunch.value("--scorsa") ?? "") ?? 0), steps = 12
            var out: [String] = [], bad = 0
            DeskNotes.shared.set(.today, CraftLaunch.args.contains("--nota")); await wait(1)
            for (i, a) in deck.order.enumerated() {
                for side in [1, -1] where deck.order.indices.contains(i + side) {
                    nav.router?.select(a); await wait(1.2)
                    if down > 0, let s = scroller(deck, w) { s.setContentOffset(CGPoint(x: 0, y: s.contentOffset.y + down), animated: false); await wait(0.6) }
                    let name = "\(a.rawValue)-\(deck.order[i + side].rawValue)", bodies = CraftPerf.bodyTotal
                    deck.grab(); await wait(0.15)
                    var highs: [CGFloat] = [], lifts: [(CGFloat?, CGFloat?)] = [], margins: [CGFloat] = [], titles = 0
                    for k in 0...steps {
                        deck.drag(-CGFloat(side * k) / CGFloat(steps) * deck.bounds.width); await wait(0.03)
                        let image = UIGraphicsImageRenderer(bounds: w.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1.5; return f }()).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                        try? image.pngData()?.write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(String(format: "%02d", k)).png"))
                        highs.append(deck.high); lifts.append((deck.lift(a), deck.lift(deck.order[i + side]))); titles = max(titles, deck.titles)
                        margins += [deck.margin(a), deck.margin(deck.order[i + side])].compactMap { $0 }
                        out += deck.marks.map { "\(name) \(k) \($0)" }
                    }
                    // Una testata sola: l'altezza va in proporzione al dito, e l'inizio delle due pagine la segue.
                    let low = highs[0], top = highs[steps]
                    func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append("\(ok ? "OK" : "NO")  \(name): \(what)") }
                    check(String(format: "altezza da %.1f a %.1f in proporzione", low, top), highs.enumerated().allSatisfy { abs($1 - low - (top - low) * CGFloat($0) / CGFloat(steps)) < 0.6 })
                    check("le due pagine cominciano dove finisce la testata", zip(highs, lifts).allSatisfy { abs(($1.0 ?? $0 - low) - ($0 - low)) < 0.6 && abs(($1.1 ?? $0 - top) - ($0 - top)) < 0.6 })
                    check(String(format: "il contenuto si sposta con la pagina, margine da %.1f a %.1f", margins.min() ?? 0, margins.max() ?? 0), (margins.max() ?? 0) - (margins.min() ?? 0) < 0.6)
                    check("mai due titoli insieme", titles <= 1)
                    out.append("\(name) ricalcoli \(CraftPerf.bodyTotal - bodies)")
                    deck.drag(0); deck.release(velocity: 0); await wait(0.8)
                }
            }
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: dir + "/misure.txt", atomically: true, encoding: .utf8)
        }
    }
    /// `--prova-tocchi`: vicina, lontana, due tocchi di fila (il secondo a metà del primo), gesto annullato, lancio, ripresa a metà. Si guarda filmando lo schermo.
    private static func taps() {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            let slow = DeskMotion.slow
            await wait(8)
            guard let deck, let r = MacNavigator.shared.router else { return }
            @MainActor func go(_ a: CraftArea) async { let s = 0.7; r.select(a); await wait(s * slow + 0.5) }
            @MainActor func drag(_ to: CGFloat, _ steps: Int = 12) async { for k in 1...steps { deck.drag(-to * CGFloat(k) / CGFloat(steps) * deck.bounds.width); await wait(0.016 * slow) } }
            await go(.training); await go(.today); await go(.mind); await go(.today)
            r.select(.nutrition); await wait(0.15 * slow); await go(.mind)
            deck.grab(); await drag(0.3); deck.release(velocity: 0); await wait(0.6 * slow + 0.5)
            await go(.training); deck.grab(); await drag(0.4, 6); deck.release(velocity: -900); await wait(0.12 * slow)
            deck.grab(); await drag(-0.2, 6); deck.release(velocity: 0); await wait(0.7 * slow + 0.5)
        }
    }
    private static func scroller(_ v: UIView, _ w: UIWindow) -> UIScrollView? {
        if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height + 40, abs(s.convert(s.bounds.origin, to: w).x) < 1 { return s }
        for x in v.subviews { if let s = scroller(x, w) { return s } }
        return nil
    }
}

/// Rilegge la posizione quando la prova lo chiede: una pagina già aperta non la ripeterebbe da sola.
struct PhoneNoteFrame: ViewModifier {
    let to: (CGRect) -> Void
    @ObservedObject private var notes = DeskNotes.shared
    func body(content: Content) -> some View {
        content.background(alignment: .top) { GeometryReader { g in Color.clear.onChange(of: notes.measure) { _, _ in to(g.frame(in: .global)) } } }
    }
}
#endif
