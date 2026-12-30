#if DEBUG && os(macOS)
import SwiftUI

/// La nota nella testata e la scheda «Timer»: `--desk-nota`. Tutto inventato.
extension MacDeskCheck {
    /// Quante volte la nota riaperta dopo la chat resta senza cursore: `--desk-cursore`, ogni volta con tutto il percorso.
    static func noteCursor() async {
        let ai = Assistant.shared, notes = DeskNotes.shared, slow = 0.8, times = CraftLaunch.value("--volte").flatMap(Int.init) ?? 40
        main?.setContentSize(NSSize(width: 1440, height: 900)); nav.show(.trainHome); await wait(1.5)
        AssistantPrograms.fakes = [.claude: fake, .chatgpt: fake]; allow(["training", "nutrition", "health"]); ai.use(.claude); ai.dismiss(); await wait(1)
        check("la chat si può aprire", ai.available)
        var lost: [Int] = [], opened = 0
        var old: [Int] = []
        for i in 1...times {
            // Una volta sì e una no con il comportamento di prima: nello stesso giro, così le condizioni del Mac sono le stesse.
            notes.deaf = i % 2 == 1; defer { notes.deaf = false }
            notes.set(.training, false); await wait(slow); notes.set(.training, true); await wait(slow)
            (Self.top?.firstResponder as? NSTextView)?.insertText("domanda inventata", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.3)
            await press("Chiedi alla tua IA"); await wait(1.2); if ai.shown { opened += 1 }; ai.dismiss(); ai.talk(.training).draft = ""
            await press("Chiedi alla tua IA"); await wait(1); if ai.shown { opened += 1 }; ai.dismiss(); notes.set(.training, false); await wait(slow); notes.set(.training, true); await wait(slow)
            if !(Self.top?.firstResponder is NSTextView) {
                if i % 2 == 1 { old.append(i) } else { lost.append(i) }; let r = Self.top?.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "niente"
                await wait(1.5); print("   \(i): \(r), dopo un secondo e mezzo \(Self.top?.firstResponder is NSTextView ? "nella nota" : "ancora no"), nota aperta \(notes.open(.training)), richiesta \(notes.wants.map { "\($0)" } ?? "presa")")
            }
        }
        print("   senza cursore: prima \(old.count) su \((times + 1) / 2) \(old), adesso \(lost.count) su \(times / 2) \(lost)"); check("la chat si è aperta ogni volta", opened == times * 2); check("la nota riaperta dopo la chat prende sempre il cursore", lost.isEmpty)
    }
    static func noteButton() async {
        let ai = Assistant.shared, notes = DeskNotes.shared, slow = 0.8
        let pages: [(MacView, QuickNoteField.Place, String)] = [(.todayDay, .today, "oggi"), (.trainHome, .training, "allenamento"), (.trainStrength, .training, "forza"), (.trainCardio, .training, "cardio"), (.trainIntervals, .training, "timer"),
                                                                 (.nutHome, .nutrition, "nutrizione"), (.nutFoods, .nutrition, "alimenti"), (.nutPlan, .nutrition, "piano"), (.nutPantry, .nutrition, "credenza"), (.healthOverview, .health, "salute"), (.mindHome, .mind, "diario")]
        for n in core.get("notes.list")["notes"].array { core.perform("notes.delete", ["id": n["id"].str]) }
        for (t, a) in [("panca 3 serie da 8 con 70 kg", "training"), ("yogurt greco 170 g a merenda", "nutrition"), ("corsa di cinque chilometri", "training")] {
            core.perform("notes.save", ["text": t, "area": a, "at": "\(core.today)T09:00:00", "device": "Mac"])
        }
        UndoCenter.shared.close(core)
        func button(_ p: QuickNoteField.Place) -> El? { elements().first { $0.label == L10n.s(p == .mind ? "Pensiero libero" : "Nota") && ($0.value.hasPrefix(L10n.s("aperto")) || $0.value.hasPrefix(L10n.s("chiuso"))) } }
        func field(_ p: QuickNoteField.Place) -> Bool { elements().contains { $0.label == L10n.s(p == .mind ? "Pensiero libero" : "Nota veloce") && !$0.value.hasPrefix(L10n.s("aperto")) && !$0.value.hasPrefix(L10n.s("chiuso")) } }
        /// L'altezza a cui comincia il primo riquadro: chiudendo il campo il contenuto deve salire davvero.
        func top() -> CGFloat { DeskLayer.seen }
        func toggle(_ p: QuickNoteField.Place) async { let b = button(p), was = notes.open(p), ok = b?.node.accessibilityPerformPress(); await wait(slow); if notes.open(p) == was { print("PREMUTO \(nav.view): \(ok as Any), \(b.map { "\($0.node.accessibilityFrame()) \($0.enabled) \($0.value)" } ?? "-"), uguali \(elements().filter { $0.label == b?.label }.map { "\($0.node.accessibilityRole()?.rawValue ?? "") \($0.node.accessibilityFrame()) \($0.value)" })") } }

        // Senza una IA collegata.
        ai.use(nil); nav.show(.todayDay); await wait(1)
        check("nota: senza una IA «Chiedi» non c'è", !elements().contains { $0.label == L10n.s("Chiedi alla tua IA") })
        AssistantPrograms.fakes = [.claude: fake, .chatgpt: fake]; allow(["training", "nutrition", "health"]); ai.use(.claude); ai.dismiss(); await wait(1)

        let widths: [(CGFloat, String)] = [(1440, "larga"), (1040, "stretta")]
        for (w, size) in widths {
            main?.setContentSize(NSSize(width: w, height: 900)); await wait(1)
            for (v, p, name) in pages {
                nav.show(v); notes.set(p, false); await wait(1.2)
                let want = [.today: 3, .training: 2, .nutrition: 1][p] ?? 0, closed = top(), b = button(p)
                check("\(name) \(size): chiuso, c'è il pulsante e non il campo", b != nil && !field(p))
                check("\(name) \(size): VoiceOver dice quante note", want == 0 ? b?.value == L10n.s("chiuso") : b?.value == L10n.s("chiuso") + ", " + QuickNote.count(want))
                check("\(name) \(size): «Chiedi» a un tocco", elements().filter { $0.label == L10n.s("Chiedi alla tua IA") }.count == 1)
                fits("\(name) \(size)", w, notes.drawn[p]); snap("\(name)-\(size)-chiuso")
                await toggle(p); await wait(0.6)
                let open = top()
                check("\(name) \(size): aperto, il campo c'è e la testata è più alta", field(p) && button(p)?.value.hasPrefix(L10n.s("aperto")) == true && open > closed + 40)
                check("\(name) \(size): il cursore è nel campo", (Self.top?.firstResponder as? NSTextView)?.isFieldEditor == true || Self.top?.firstResponder is NSTextView)
                check("\(name) \(size): aperto, «Chiedi» resta nella testata e una volta sola", elements().filter { $0.label == L10n.s("Chiedi alla tua IA") }.count == 1)
                check("\(name) \(size): il collegamento alle note c'è solo se ce ne sono", has("Apri le note da riordinare") == (want > 0))
                snap("\(name)-\(size)-aperto")
                await toggle(p); check("\(name) \(size): richiuso, il contenuto risale", !field(p) && abs(top() - closed) < 1)
            }
        }
        // Il campo e il titolo stanno nello stesso punto in tutte le sezioni. Il pulsante della nota sta con gli altri comandi, a destra
        // (revisione del 28-12): alla stessa altezza ovunque; di lato dipende da quanti comandi ha la sezione.
        func rect(_ e: El?) -> CGRect? { e.flatMap { e in main?.convertFromScreen(e.node.accessibilityFrame()) } }
        for (w, size) in [(1920.0, "larghissima")] + widths.map({ (Double($0.0), $0.1) }) {
            main?.setContentSize(NSSize(width: w, height: 900)); await wait(1)
            var bars: [(String, CGRect)] = [], heads: [(String, CGRect)] = [], buttons: [(String, CGRect)] = []
            for on in [true, false] {
                notes.set(.today, on); await wait(0.8)
                for (v, p, name) in pages {
                    nav.show(v); await wait(1.2)
                    if on, let r = rect(elements().first { $0.label == L10n.s(p == .mind ? "Pensiero libero" : "Nota veloce") && $0.node.accessibilityRole() != .button }) { bars.append((name, r)) }
                    if button(p) != nil, let r = notes.drawn[p] { buttons.append((name, r)) }
                    let title = L10n.s(["today": "Oggi", "training": "Allenamento", "nutrition": "Nutrizione", "health": "Salute", "mind": "Diario"][p.tint.rawValue] ?? "")
                    if let r = elements().filter({ $0.label == title || $0.value == title }).compactMap({ rect($0) }).filter({ $0.minY > 700 && $0.minX > 150 }).max(by: { $0.midY < $1.midY }) { heads.append((name, r)) }
                }
            }
            func still(_ what: String, _ l: [(String, CGRect)], _ n: Int, _ keys: [KeyPath<CGRect, CGFloat>]) {
                let off = l.filter { x in keys.contains { abs(x.1[keyPath: $0] - l[0].1[keyPath: $0]) > 0.01 } }
                check("\(what) fermo in tutte le sezioni, finestra \(size)", l.count == n && off.isEmpty)
                if !off.isEmpty || l.count != n { print("   ", l.map { "\($0.0) x \($0.1.minX) alto \($0.1.maxY) \($0.1.width)×\($0.1.height)" }.joined(separator: "; ")) }
            }
            still("campo della nota", bars, pages.count, [\.minX, \.maxY, \.width, \.height])
            // Il riquadro del pulsante è quello disegnato: quello che legge VoiceOver comprende il pallino rosso. La larghezza cambia solo nel Diario, dove il nome è un altro.
            still("titolo", heads, pages.count * 2, [\.minX, \.maxY]); still("pulsante della nota", buttons, pages.count * 2, [\.minY, \.maxY, \.height])
            still("pulsante della nota, larghezza", buttons.filter { $0.0 != "diario" }, (pages.count - 1) * 2, [\.width])
        }
        // A destra un solo gruppo, sempre nello stesso posto. Aprire la nota non sposta e non toglie nessun pulsante; con la chat aperta e nella
        // finestra stretta il gruppo resta a destra. Un nome che non ci sta lascia il posto al solo simbolo: mai un nome a metà.
        // Storico ha la ricerca al posto degli ultimi due pulsanti: stesso inizio e stessa fine.
        let tabs = pages + [(MacView.trainHistory, QuickNoteField.Place.training, "storico")]
        // Forza e Cardio hanno comandi in più: il confronto è fra le schede con gli stessi pulsanti.
        let like = ["allenamento", "timer", "storico"]
        for (w, chat) in [(1920.0, false), (1440, false), (1040, false), (1920, true), (1440, true)] {
            main?.setContentSize(NSSize(width: w, height: 900)); ai.shown = chat; await wait(1.2)
            var ends: [(String, CGFloat)] = [], tops: [(String, CGFloat)] = []
            var starts: [(String, CGFloat)] = []
            for (v, p, name) in tabs {
                let how = "\(name), \(Int(w))\(chat ? " con la chat" : "")"
                nav.show(v); notes.set(p, false); await wait(1.2)
                func group() -> [(String, CGRect)] {
                    guard let h = main?.contentView?.bounds.height, let n = notes.drawn[p] else { return [] }
                    let line: CGFloat = h - n.midY, right: CGFloat = CGFloat(w) - (chat ? ai.width : 0), own = L10n.s(p == .mind ? "Pensiero libero" : "Nota")
                    var out: [(String, CGRect)] = [("Nota", CGRect(x: n.minX, y: h - n.maxY, width: n.width, height: n.height))]
                    for e in elements() {
                        let find = ["Cerca una seduta", "Cerca un alimento", "Cerca nella credenza"].contains { e.label == L10n.s($0) }
                        guard e.node.accessibilityRole() != .staticText, e.node.accessibilityRole() != .image, e.label != own, let r = rect(e) else { continue }
                        if abs(r.midY - line) < 4, r.minX > n.maxX - 1, r.maxX < right, r.height < 50 {
                            // Della ricerca si legge solo il testo: il riquadro comincia 38 punti prima e finisce 14 dopo.
                            let box = find ? CGRect(x: r.minX - 38, y: r.minY, width: r.width + 52, height: r.height) : r
                            out.append((e.label, box))
                        }
                    }
                    return out.sorted { $0.1.minX < $1.1.minX }
                }
                let closed = group(); notes.set(p, true); await wait(1); let open = group()
                let same = closed.map(\.0) == open.map(\.0)
                var moved = false
                for (a, b) in zip(closed, open) where abs(a.1.minX - b.1.minX) > 0.6 || abs(a.1.midY - b.1.midY) > 0.6 || abs(a.1.width - b.1.width) > 0.6 { moved = true }
                check("\(how): aprendo la nota i pulsanti restano dove sono", !closed.isEmpty && same && !moved)
                check("\(how): «Nota», poi «Chiedi», per ultimo «\(lastButton(name))»", closed.count >= 3 && closed[1].0 == L10n.s("Chiedi alla tua IA") && closed.last?.0 == L10n.s(name == "storico" ? "Cerca una seduta" : lastButton(name)))
                var gap = false
                for (a, b) in zip(closed, closed.dropFirst()) { let d: CGFloat = b.1.minX - a.1.maxX; if d > 20 || d < -0.6 { gap = true } }
                check("\(how): un gruppo solo, senza vuoti in mezzo", !gap)
                if like.contains(name), let f = closed.first { starts.append((name, f.1.minX)) }
                if let l = closed.last { ends.append((name, l.1.maxX)); tops.append((name, l.1.midY)) }
                if closed.map(\.0) != open.map(\.0) { print("   ", closed, open) }
                notes.set(p, false)
            }
            let first = ends.first?.1 ?? 0, height = tops.first?.1 ?? 0
            let level = ends.allSatisfy { abs($0.1 - first) < 0.6 }, even = tops.allSatisfy { abs($0.1 - height) < 0.6 }
            check("\(Int(w))\(chat ? " con la chat" : ""): il gruppo finisce nello stesso punto in ogni sezione", ends.count == tabs.count && level && even)
            let begin = starts.first?.1 ?? 0
            check("\(Int(w))\(chat ? " con la chat" : ""): «Nota +» di Storico è dove l’hanno Panoramica e Timer", starts.count == like.count && starts.allSatisfy { abs($0.1 - begin) < 0.6 })
            if !starts.allSatisfy({ abs($0.1 - begin) < 0.6 }) { print("   ", starts) }
            if !level { print("   ", ends) }
        }
        ai.dismiss()
        main?.setContentSize(NSSize(width: 1440, height: 900)); await wait(1)

        // Esc chiude e il testo resta.
        nav.show(.todayDay); await wait(1); await toggle(.today)
        (Self.top?.firstResponder as? NSTextView)?.insertText("prova inventata", replacementRange: NSRange(location: NSNotFound, length: 0)); await wait(0.5)
        check("Esc: il testo è scritto", elements().contains { $0.value == "prova inventata" }); snap("oggi-scritto")
        await type("\u{1b}", 53); await wait(slow)
        check("Esc: chiude il campo", !notes.open(.today) && !field(.today))
        await toggle(.today); check("Esc: riaprendo il testo c'è ancora", elements().contains { $0.value == "prova inventata" })
        // La scelta resta cambiando pagina, e una pagina già aperta non ruba il cursore.
        nav.show(.nutHome); await wait(1); check("aperta in Oggi, resta aperta in Nutrizione e il cursore non ci entra", field(.nutrition) && !(Self.top?.firstResponder is NSTextView)); nav.show(.todayDay); await wait(1.2)
        check("la scelta resta cambiando pagina", notes.open(.today) && field(.today))
        check("tornando il cursore non entra da solo", !(Self.top?.firstResponder is NSTextView))
        QuickNoteDraft.kept[.today] = nil; notes.set(.today, false); await wait(slow)

        // Il numero segue le note.
        nav.show(.trainHome); await wait(1)
        for n in core.get("notes.list")["notes"].array where n["area"].str == "training" && n["sorted"].str == "open" { core.perform("notes.sort", ["id": n["id"].str]) }
        core.refresh(); await wait(1)
        check("riordinate, il pallino sparisce", button(.training)?.value == L10n.s("chiuso")); snap("allenamento-senza-pallino")
        // «Chiedi» dalla testata apre il pannello.
        await press("Chiedi alla tua IA"); await wait(1); check("«Chiedi» dalla testata apre la tua IA", ai.shown && has("Chiudi la tua IA")); snap("allenamento-chiedi"); ai.dismiss(); await wait(slow)
        // A campo aperto porta il testo nel campo della chat, senza inviarlo, e solo allora la nota si svuota.
        func write(_ x: String) { (Self.top?.firstResponder as? NSTextView)?.insertText(x, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        func inNote(_ x: String) -> Bool { QuickNoteDraft.kept[.training]?.text == x && elements().contains { $0.label == L10n.s("Nota veloce") && $0.value == x } }
        let said = ai.talk(.training).chat.messages.count
        notes.set(.training, true); await wait(slow); write("domanda inventata"); await wait(0.5)
        await press("Chiedi alla tua IA"); await wait(1.5)
        check("«Chiedi»: il testo è nel campo della chat, non è partito e la nota è vuota", ai.shown && ai.talk(.training).draft == "domanda inventata" && elements().contains { $0.label == L10n.s("Messaggio alla tua IA") && $0.value == "domanda inventata" }
            && ai.talk(.training).chat.messages.count == said && QuickNoteDraft.kept[.training] == nil && !elements().contains { $0.label == L10n.s("Nota veloce") && $0.value == "domanda inventata" }); snap("allenamento-chiedi-testo")
        write(" e altro"); await wait(0.5); check("«Chiedi»: si continua a scrivere in fondo, senza cancellare", ai.talk(.training).draft == "domanda inventata e altro"); ai.talk(.training).draft = "domanda inventata"; await wait(0.3)
        // Chiusa senza inviare: resta come bozza della chat.
        await press("Chiudi la tua IA"); await wait(slow); await press("Chiedi alla tua IA"); await wait(1)
        check("«Chiedi»: chiusa senza inviare, la bozza c'è ancora", ai.talk(.training).draft == "domanda inventata" && elements().contains { $0.label == L10n.s("Messaggio alla tua IA") && $0.value == "domanda inventata" }); ai.dismiss(); ai.talk(.training).draft = ""
        // Chiusa la chat, la nota riaperta prende il cursore: altrimenti chi scrive perde le parole. Molte volte di fila: `--desk-cursore`.
        var ready = 0
        for i in 1...6 {
            await press("Chiedi alla tua IA"); await wait(1); ai.dismiss(); notes.set(.training, false); await wait(slow); notes.set(.training, true); await wait(slow)
            let r = Self.top?.firstResponder, on = r is NSTextView; if on { ready += 1 }
            print("   cursore \(i): \(on ? "nella nota" : "altrove, \(r.map { String(describing: Swift.type(of: $0)) } ?? "niente")"); finestra attiva \(Self.top?.isKeyWindow == true), app attiva \(NSApp.isActive)")
        }
        check("dopo la chat, la nota riaperta prende sempre il cursore", ready == 6)
        for (how, act) in [("app occupata per mezzo secondo", { notes.set(.training, true); DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.5) } }),
                           ("chiusa e riaperta di fretta", { notes.set(.training, true); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { notes.set(.training, false); DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { notes.set(.training, true) } } }),
                           ("app non in primo piano", { NSApp.deactivate(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { notes.set(.training, true) } })] as [(String, () -> Void)] {
            var got = 0
            for _ in 1...3 { notes.set(.training, false); await wait(slow); act(); await wait(slow + 0.8); if Self.top?.firstResponder is NSTextView { got += 1 }; NSApp.activate(ignoringOtherApps: true); await wait(0.3) }
            check("cursore nella nota: \(how)", got == 3); print("   \(how): \(got) su 3")
        }
        // La tua IA non può leggere la sezione: la chat lo dice, il testo resta nella nota.
        allow(["nutrition", "health"]); notes.set(.training, false); await wait(slow); notes.set(.training, true); await wait(slow); write("resta qui"); await wait(0.5)
        await press("Chiedi alla tua IA"); await wait(1.5)
        check("«Chiedi»: sezione chiusa alla tua IA, il testo resta nella nota", inNote("resta qui") && ai.talk(.training).draft.isEmpty); snap("allenamento-chiedi-chiusa"); ai.dismiss()
        // Nessuna IA collegata, anche se il pulsante era ancora sullo schermo.
        ai.use(nil); await wait(1)
        check("«Chiedi»: senza una IA collegata il pulsante non c'è e il testo resta nella nota", !ai.ask("resta qui", from: .training) && !has("Chiedi alla tua IA") && inNote("resta qui") && !ai.shown)
        ai.use(.claude); allow(["training", "nutrition", "health"]); QuickNoteDraft.kept[.training] = nil; ai.dismiss(); notes.set(.training, false); await wait(slow)
        // Personalizza funziona a campo chiuso e aperto.
        for on in [false, true] {
            notes.set(.training, on); await wait(slow); await press("Personalizza"); await wait(slow); snap("personalizza-\(on ? "aperto" : "chiuso")")
            check("Personalizza con il campo \(on ? "aperto" : "chiuso")", DeskBoards.shared.editing != nil && !field(.training)); DeskBoards.shared.done(); await wait(slow)
        }
        notes.set(.training, false)

        // Una sola voce «Timer», e il timer in corso resta visibile.
        nav.show(.trainHome); await wait(1)
        check("Timer: una sola voce fra le schede, niente «Intervalli»", elements().filter { $0.label == "Timer" && $0.node.accessibilityRole() == .button }.count == 1 && !has("Intervalli"))
        await press("Timer"); await wait(1); check("Timer: apre la sua pagina", nav.view == .trainIntervals)
        DeskTimer.shared.start(name: "Prova", mode: "amrap", config: ["duration_s": 600]); nav.show(.nutHome); await wait(1.5)
        check("Timer: in corso si vede da un'altra sezione", elements().contains { $0.label.hasPrefix(L10n.s("Timer") + ", ") }); snap("timer-in-corso")
        DeskTimer.shared.discard(); await wait()
        for n in core.get("notes.list")["notes"].array { core.perform("notes.delete", ["id": n["id"].str]) }
        ai.use(nil); AssistantPrograms.fakes = [:]; core.perform("settings.set_many", ["values": AIPermits.allOff])
    }
    /// Alimenti, Piano e Credenza non hanno riquadri da scegliere: lì l'ultimo comando è «Altro».
    private static func lastButton(_ name: String) -> String { ["alimenti", "piano", "credenza"].contains(name) ? "Altro" : "Personalizza" }
    /// I comandi della testata stanno tutti nella finestra, sulla stessa riga e senza toccarsi.
    private static func fits(_ name: String, _ width: CGFloat, _ note: CGRect?) {
        guard let w = main, let note, let h = w.contentView?.bounds.height else { check("\(name): il pulsante della nota ha un posto", false); return }
        let r = ([lastButton(String(name.split(separator: " ").first ?? "")), "Chiedi alla tua IA"].flatMap { n in elements().filter { $0.label == L10n.s(n) && [.button, .menuButton, .popUpButton].contains($0.node.accessibilityRole() ?? .unknown) } }
            .map { w.convertFromScreen($0.node.accessibilityFrame()) } + [CGRect(x: note.minX, y: h - note.maxY, width: note.width, height: note.height)]).sorted { $0.minX < $1.minX }
        if r.count != 3 { print("   \(name): \(r.count) comandi", elements().filter { $0.label == L10n.s("Altro") }.map { "\($0.node.accessibilityRole()?.rawValue ?? "-") \($0.node.accessibilityFrame())" }) }
        check("\(name): i comandi della testata stanno in fila, interi e nella finestra", r.count == 3 && r.allSatisfy { $0.minX >= 0 && $0.maxX <= width && $0.height < 50 && abs($0.midY - r[0].midY) < 3 }
            && zip(r, r.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
        // Il margine della testata è 38 e il pulsante più corto è 49: di meno vuol dire tagliato. «Altro», che a finestra stretta è «…», è lungo 46.
        let least: CGFloat = lastButton(String(name.split(separator: " ").first ?? "")) == "Altro" ? 45.5 : 48.5
        if r.contains(where: { $0.width < 48.5 }) { print("   \(name): larghezze", r.map { Int($0.width * 10) }, "fine", r.last?.maxX ?? 0, "su", width) }
        check("\(name): l'ultimo comando non è tagliato", (r.last?.maxX ?? .infinity) <= width - 37.5 && r.allSatisfy { $0.width >= least })
    }
}
#endif
