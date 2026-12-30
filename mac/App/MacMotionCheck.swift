#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove di costanza, lettura dei grafici e disegno all'apertura. Con `--desk-animazioni --con-movimento` fotografa la stessa pagina a metà e alla fine.
extension MacDeskCheck {
    static func constancy(_ area: CraftArea, _ label: String) {
        let months = Constancy.read(core, area), days = months.flatMap(\.days), shown = Set(days.filter(\.done).map(\.id))
        let first = days.first?.id ?? "", kind = area == .training ? "workout" : "meal"
        // Il confronto passa da un'altra strada: un giorno alla volta, dall'agenda del giorno.
        let real = Set(days.filter { !$0.future }.map(\.id).filter { d in core.get("today.days", ["date": d, "days": 1, "today": core.today])["days"][0]["agenda"].array.contains { $0["kind"].str == kind && $0["state"].str == "done" } })
        check("\(label): costanza, tre mesi interi che finiscono con quello di oggi", months.count == 3 && first.hasSuffix("-01") && months.last?.id == String(core.today.prefix(7)))
        check("\(label): costanza, i giorni pieni sono quelli registrati (\(shown.count))", !shown.isEmpty && shown == real)
        check("\(label): costanza, un giorno che deve venire non è mai pieno", !days.contains { $0.future && $0.done })
        check("\(label): costanza, nella pagina ogni giorno si legge", days.filter(\.done).allSatisfy { d in elements().contains { $0.label == d.name } })
        check("\(label): costanza, nessuna percentuale", !days.contains { $0.said.contains("%") })
    }
    static func reading() {
        let s = [ChartSpot(x: 10, y: 0, text: "a"), ChartSpot(x: 50, y: 0, text: "b"), ChartSpot(x: 200, y: 0, text: "c")]
        check("grafici: si legge il punto più vicino", ChartProbe.nearest(0, s) == 0 && ChartProbe.nearest(31, s) == 1 && ChartProbe.nearest(900, s) == 2 && ChartProbe.nearest(5, []) == nil)
    }
    static func drawing() async {
        for (view, name) in [(MacView.trainHome, "allenamento"), (.nutHome, "nutrizione"), (.todayDay, "oggi"), (.mindHome, "diario")] {
            nav.show(.moreHome); await wait(1.2)
            nav.show(view); await wait(0.45); snap("\(name)-a"); await wait(0.25); snap("\(name)-b"); await wait(2); snap("\(name)-c")
        }
        check("animazioni: pagine fotografate", true)
        pretendKey()
        await hover(.nutHome, "nutrizione"); await hover(.trainMeasures, "misure")
    }
    /// Il movimento va dato alle viste che lo seguono: la finestra di prova è trasparente e il sistema non glielo manda.
    private static func move(_ p: CGPoint) {
        guard let w = main, let e = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) else { return }
        func send(_ v: NSView) {
            if v.trackingAreas.contains(where: { $0.options.contains(.mouseMoved) }) { v.mouseMoved(with: e) }
            v.subviews.forEach(send)
        }
        w.contentView.map(send)
    }
    /// Il mouse passa su tutta la pagina: sopra un grafico si leggono i punti, fuori non resta niente aperto.
    static func hover(_ view: MacView, _ name: String) async {
        nav.show(view); await wait(1.5)
        guard let size = main?.contentView?.frame.size else { return }
        var read: [String] = []
        for y in stride(from: 40, to: size.height, by: 30) { for x in stride(from: 260, to: size.width, by: 40) {
            move(CGPoint(x: x, y: y)); await wait(0.01)
            if let s = ChartProbe.said, read.last != s { if read.isEmpty { await wait(0.3); snap("\(name)-mouse") }; read.append(s) }
        } }
        move(CGPoint(x: 100, y: 500)); await wait(0.4)
        print("letti col mouse, \(name):", Set(read).sorted())
        check("grafici, \(name): col mouse si leggono i punti", Set(read).count > 1)
        check("grafici, \(name): fuori dal grafico non resta niente", ChartProbe.said == nil)
    }

    // MARK: I riquadri non cambiano misura passando da una pagina all'altra (`--desk-fermi --con-movimento --mac-lento 6`)

    static func steady() async {
        pretendKey(); DeskLocal.shared.collapsed = false
        let ai = Assistant.shared, slow = Double(CraftLaunch.value("--mac-lento") ?? "") ?? 1
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "prova"); defer { ProcessInfo.processInfo.endActivity(awake) }
        AssistantPrograms.fakes = [.claude: fake, .chatgpt: fake]; allow(["training", "nutrition", "health"]); ai.use(.claude)
        let tour: [MacView] = [.trainHome, .trainStrength, .trainCardio, .trainIntervals, .trainMobility, .trainHistory, .trainHome, .nutHome, .healthOverview, .mindHome, .todayDay]
        let wide = ai.width; defer { ai.setWidth(wide, keep: false) }
        // Anche con il pannello allargato al massimo: alla pagina resta appena più del minimo.
        for (w, chat, open) in [(1440.0, 420.0, false), (1440, 420, true), (1510, 640, true), (1900, 420, true)] {
            nav.show(.todayDay); ai.setWidth(chat, keep: false); ai.shown = open; main?.setContentSize(NSSize(width: w, height: 1000)); await wait(1.5 * slow)
            check("chat \(open), \(Int(w)): il pannello è come chiesto", has("Chiudi la tua IA") == open)
            var from = MacView.todayDay
            for v in tour {
                DeskTrace.seen = []; DeskTrace.hidden = [:]; DeskTrace.on = true
                let name = "\(Int(w))-\(open ? "chat\(Int(chat))" : "sola")-\(from.rawValue)-\(v.rawValue)"
                nav.show(v); let start = Date(); var n = 0
                while Date().timeIntervalSince(start) < 0.9 * slow { snap(String(format: "%@-%02d", name, n)); n += 1; await wait(0.1 * slow) }
                await wait(0.4 * slow); DeskTrace.on = false
                var worst = (name: "", from: CGRect.zero, to: CGRect.zero, by: CGFloat(0))
                for (tile, all) in Dictionary(grouping: DeskTrace.seen, by: \.name) {
                    guard let last = all.last?.rect else { continue }
                    for s in all { let d = max(abs(s.rect.width - last.width), abs(s.rect.height - last.height), abs(s.rect.minX - last.minX)); if d > worst.by { worst = (tile, s.rect, last, d) } }
                }
                print("FERMI \(name): \(worst.name) \(Int(worst.from.minX)),\(Int(worst.from.width))x\(Int(worst.from.height)) -> \(Int(worst.to.minX)),\(Int(worst.to.width))x\(Int(worst.to.height)), misure \(DeskTrace.seen.count)")
                check("fermi \(name): i riquadri non cambiano misura né colonna", worst.by < 1)
                print("NASCOSTA \(name): \(DeskTrace.hidden.map { "\($0.key) \(Int(min($0.value, 9) * 1000)) ms" }.joined(separator: ", "))")
                check("fermi \(name): la bacheca non fa aspettare", DeskTrace.hidden.values.allSatisfy { $0 < 0.2 })
                from = v
            }
            // Aperta da Oggi con un riquadro già espanso: la pagina si vede subito lo stesso.
            nav.show(.todayDay); await wait(1)
            DeskTrace.hidden = [:]; DeskTrace.on = true; nav.ask(.measure); await wait(0.5); snap("\(Int(w))-\(open)-espanso"); await wait(0.7); DeskTrace.on = false
            print("NASCOSTA espanso \(Int(w)) \(open): \(DeskTrace.hidden.mapValues { Int(min($0, 9) * 1000) })")
            check("espanso \(Int(w)), chat \(open): la bacheca non fa aspettare", !DeskTrace.hidden.isEmpty && DeskTrace.hidden.values.allSatisfy { $0 < 0.2 })
            check("espanso \(Int(w)), chat \(open): il modulo è aperto", has("Nuova misura")); nav.show(.trainHome); await wait(1)
        }
        ai.use(nil); AssistantPrograms.fakes = [:]
    }

    // MARK: Passaggi fra le sezioni (`--desk-passaggi --con-movimento --mac-lento 8`)

    /// Colore di una cattura in un punto, in punti della finestra dall'alto.
    private static func shade(_ r: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> [CGFloat] {
        let k = CGFloat(r.pixelsWide) / r.size.width
        guard let c = r.colorAt(x: Int(x * k), y: Int(y * k))?.usingColorSpace(.sRGB) else { return [0, 0, 0] }
        return [c.redComponent, c.greenComponent, c.blueComponent]
    }
    private static func far(_ a: [CGFloat], _ b: [CGFloat]) -> CGFloat { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
    /// Quanto è alta la fascia a colori: si scende lungo il suo bordo sinistro, dove non ci sono testi né riquadri.
    private static func band(_ r: NSBitmapImageRep, _ x: CGFloat, _ ground: [CGFloat]) -> CGFloat {
        var y: CGFloat = 1
        while y < 420, far(shade(r, x, y), ground) > 0.12 { y += 1 }
        return y
    }
    /// Fotografa ogni passaggio, rallentato, e controlla che la fascia non sparisca, non salti e finisca alta com'è la pagina da ferma.
    static func passages() async {
        pretendKey()
        let short = CraftLaunch.args.contains("--mac-stretto"), side: CGFloat = short ? 84 : 224
        DeskLocal.shared.collapsed = short
        main?.setContentSize(NSSize(width: short ? 1040 : 1440, height: short ? 640 : 900)); await wait(1)
        let x = side + 14 + 9
        func shot() -> NSBitmapImageRep? {
            guard let v = main?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
            v.cacheDisplay(in: v.bounds, to: r); return r
        }
        func save(_ r: NSBitmapImageRep, _ name: String) {
            guard let dir = CraftLaunch.value("--desk-check"), !dir.hasPrefix("-") else { return }
            try? r.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).jpg"))
        }
        let slow = Double(CraftLaunch.value("--mac-lento") ?? "") ?? 1
        func pass(_ name: String, _ steps: [MacView], every: Double = 0, hidden: Bool = false) async {
            guard let still = shot() else { return }
            let ground = shade(still, side + 5, still.size.height / 2), first = band(still, x, ground)
            save(still, "\(name)-00")
            var heights = [first], times = [Date()], n = 1, left = steps, next = Date(), end = Date().addingTimeInterval(0.7 * slow + every * Double(steps.count))
            while Date() < end || !left.isEmpty {
                if Date() >= next, !left.isEmpty { nav.show(left.removeFirst()); next = Date().addingTimeInterval(every); if left.isEmpty { end = Date().addingTimeInterval(0.7 * slow) } }
                await wait(0.05)
                guard let r = shot() else { continue }
                heights.append(band(r, x, ground)); times.append(Date()); save(r, String(format: "%@-%02d", name, n)); n += 1
            }
            // Ferma davvero: il Mac può restare indietro rispetto all'orologio, e si aspetta che due misure coincidano.
            var before: CGFloat = -1, done = heights.last ?? 0
            for _ in 0..<12 where before != done { before = done; await wait(0.2 * slow); done = shot().map { band($0, x, ground) } ?? done }
            guard let r = shot() else { return }
            let last = band(r, x, ground); save(r, "\(name)-99")
            let low = heights.min() ?? 0, close = zip(times, times.dropFirst()).map { $1.timeIntervalSince($0) < 0.05 * slow }
            // Un salto si vede solo fra due fotogrammi vicini: su «Impostazioni» fotografare è lento, e fra uno e l'altro passa quasi tutto il movimento.
            let jump = zip(zip(heights, heights.dropFirst()), close).map { $1 ? abs($0.0 - $0.1) : 0 }.max() ?? 0
            print("PASSAGGIO \(name): \(heights.map { Int($0) }), alla fine \(Int(last)), fotogrammi radi \(close.filter { !$0 }.count)")
            check("passaggio \(name): la fascia non sparisce mai", hidden || low > (steps.count > 1 ? 60 : min(first, last) - 6))
            check("passaggio \(name): l'altezza cambia senza salti", jump < max(40, abs(last - first) * 0.5))
        }
        nav.show(.todayDay); await wait(1.5 * slow)
        // La finestra di prova è nascosta: senza questo il sistema la rallenta e i fotogrammi sono troppo pochi.
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "prova"); defer { ProcessInfo.processInfo.endActivity(awake) }
        let once = elements().filter { $0.label == "La tua settimana" }.count
        let tour: [(MacView, String)] = [(.trainHome, "oggi-allenamento"), (.nutHome, "allenamento-nutrizione"), (.healthOverview, "nutrizione-salute"), (.mindHome, "salute-diario"), (.moreHome, "diario-impostazioni"),
                                         (.mindHome, "impostazioni-diario"), (.healthOverview, "diario-salute"), (.nutHome, "salute-nutrizione"), (.trainHome, "nutrizione-allenamento"), (.todayDay, "allenamento-oggi"), (.trainPrograms, "oggi-schede"), (.todayDay, "schede-oggi")]
        // Il campo della nota parte chiuso: i passaggi si guardano chiuso, aperto e da una pagina che lo ha a una che non lo ha.
        for (v, name) in tour.prefix(6) { await pass("chiusa-" + name, [v]) }
        nav.show(.todayDay); DeskNotes.shared.set(.today, true); DeskNotes.shared.set(.nutrition, true); await wait(1.5 * slow)
        for (v, name) in [(MacView.trainHome, "aperta-chiusa"), (.nutHome, "chiusa-aperta"), (.todayDay, "aperta-aperta")] { await pass(name, [v]) }
        for p in [QuickNoteField.Place.training, .health, .mind] { DeskNotes.shared.set(p, true) }
        await wait(1.5 * slow)
        for (v, name) in tour { await pass(name, [v]) }
        await pass("rapidi", [.trainHome, .nutHome, .healthOverview, .mindHome, .moreHome, .todayDay], every: 0.09 * slow)
        check("passaggi rapidi: arriva Oggi e resta sola", nav.view == .todayDay && elements().filter { $0.label == "La tua settimana" }.count == once)
        // Quello che si stava scrivendo resta, anche andando e tornando.
        if let field = elements().first(where: { $0.label == "Nota veloce" }) {
            // Con un clic, come fa una persona.
            for _ in 0..<5 where !(top?.firstResponder is NSTextView) {
                if let w = top { let r = w.convertFromScreen(field.node.accessibilityFrame()), p = CGPoint(x: r.midX, y: r.midY)
                    for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) } } }
                await wait(0.6)
            }
            (top?.firstResponder as? NSTextView)?.insertText("prova inventata", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.5)
        }
        print("PASSAGGIO nota: fuoco su \(top?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "niente"), campi \(elements().filter { $0.label == "Nota veloce" }.map { "\($0.value) \($0.node.accessibilityFrame())" })")
        func written() -> Bool { elements().contains { $0.value == "prova inventata" } }
        check("passaggi: la nota è scritta", written())
        await pass("scritta-allenamento", [.trainHome]); check("passaggi: la nota scritta su Oggi non passa ad Allenamento", !written())
        await pass("scritta-oggi", [.todayDay]); check("passaggi: tornando, la nota c'è ancora", written())
        // Pagina scorsa oltre la testata: arrivando, la fascia scende dall'alto.
        _ = await scrollDown(); await pass("scorsa", [.nutHome], hidden: true)
    }
}
#endif
#endif
