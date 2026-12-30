#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// Prove della bacheca sulla pagina Oggi: spostare, cambiare formato, nascondere, rimettere, ripristinare, riaprire.
extension MacDeskCheck {
    private static func mouse(_ kind: NSEvent.EventType, _ p: CGPoint) {
        guard let w = top, let e = NSEvent.mouseEvent(with: kind, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        NSApp.postEvent(e, atStart: false)
    }
    /// La cornice del widget nella finestra: è il gruppo con il suo nome.
    static func box(_ name: String) -> CGRect? {
        guard let w = top, let e = elements().filter({ $0.label == name }).max(by: { $0.node.accessibilityFrame().height < $1.node.accessibilityFrame().height }) else { return nil }
        return w.convertFromScreen(e.node.accessibilityFrame())
    }
    private static func drag(from a: CGPoint, to b: CGPoint, hold: Double = 0, middle: (() -> Void)? = nil) async {
        mouse(.leftMouseDown, a); await wait(0.05 + hold)
        for i in 1...12 { let k = CGFloat(i) / 12; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)); await wait(0.03) }
        await wait(0.3); middle?(); mouse(.leftMouseUp, b); await wait(0.9)
    }
    /// L'ordine in cui si leggono i widget: dall'alto, poi da sinistra.
    private static func order(_ names: [String]) -> [String] {
        var found: [(String, CGRect)] = []
        for n in names { if let r = box(n), r.height > 60 { found.append((n, r)) } }
        found.sort { (a, b) -> Bool in abs(a.1.maxY - b.1.maxY) > 20 ? a.1.maxY > b.1.maxY : a.1.minX < b.1.minX }
        return found.map { $0.0 }
    }

    /// Un clic sullo sfondo conferma e chiude; su riquadri, comandi e testata no.
    private static func outside() async {
        let b = DeskBoards.shared
        func tap(_ p: CGPoint) async { mouse(.leftMouseDown, p); await wait(0.05); mouse(.leftMouseUp, p); await wait(0.6) }
        func open() async { b.editing = "today"; await wait(0.6) }
        guard let a = box("Prossimo allenamento"), let n = box("Nutrizione") else { return check("clic fuori: trovo i riquadri", false) }
        let view = nav.view
        await open(); await tap(CGPoint(x: a.midX, y: a.maxY - 12)); check("clic su un riquadro: resta aperta", b.editing == "today")
        await press("Formato Grande, Prossimo allenamento"); check("clic su un comando del riquadro: resta aperta", b.editing == "today"); await press("Ripristina"); await wait(0.6)
        await tap(CGPoint(x: a.midX, y: a.maxY + 60)); check("clic sulla testata: resta aperta", b.editing == "today")
        // Trascinato e lasciato sullo sfondo.
        await drag(from: CGPoint(x: a.midX, y: a.maxY - 12), to: CGPoint(x: a.minX - 10, y: a.midY)); check("trascinamento finito sullo sfondo: resta aperta", b.editing == "today")
        if elements().contains(where: { $0.label == "Ripristina" && $0.enabled }) { await press("Ripristina") }; await wait(0.6)
        let gap = a.maxX < n.minX ? CGPoint(x: (a.maxX + n.minX) / 2, y: a.midY) : CGPoint(x: a.midX, y: a.minY - 7)
        await tap(gap); check("clic fra due riquadri: conferma e chiude", b.editing == nil)
        await open(); await tap(CGPoint(x: a.minX - 12, y: a.midY)); check("clic sul margine: conferma e chiude", b.editing == nil)
        await open(); while await scrollDown() {}; await tap(CGPoint(x: a.midX, y: 14)); check("clic sotto i riquadri: conferma e chiude", b.editing == nil)
        check("il clic che chiude non apre altro", nav.view == view && DeskUnfold.shared.layers.isEmpty)
        await scrollTop()   // con Salute la pagina scorre
        await tap(gap); check("fuori dalla modifica lo sfondo non fa niente", b.editing == nil && nav.view == view)
    }

    /// Lo stesso gesto su tutte le bacheche, in finestra larga e stretta: margine e spazio fra i riquadri, con il primo riquadro trovato.
    private static func outsideEverywhere(_ size: String) async {
        let b = DeskBoards.shared
        for v in [MacView.todayDay, .trainHome, .trainStrength, .trainCardio, .trainSports, .trainIntervals, .trainMobility, .trainHistory, .nutHome, .healthOverview, .mindHome] {
            nav.show(v); await wait(0.9); let n = "\(size), \(v)"
            guard elements().contains(where: { $0.label.hasPrefix("Personalizza") }) else { print("   \(n): senza «Personalizza»"); continue }
            await press("Personalizza"); await wait(0.6)
            let hide = L10n.s("Nascondi") + ", "
            guard b.editing != nil, let e = elements().first(where: { $0.label.hasPrefix(hide) }), let r = box(String(e.label.dropFirst(hide.count))) else { check("\(n): si apre la modifica", false); continue }
            let y = max(r.midY, 24), was = nav.view
            mouse(.leftMouseDown, CGPoint(x: r.minX - 10, y: y)); await wait(0.05); mouse(.leftMouseUp, CGPoint(x: r.minX - 10, y: y)); await wait(0.6)
            check("\(n): un clic sul margine conferma e non apre altro", b.editing == nil && nav.view == was && DeskUnfold.shared.layers.isEmpty); b.editing = nil
        }
        nav.show(.todayDay); await wait(0.6)
    }

    /// Il catalogo di Oggi: si aggiunge da ogni area in uso, si cerca, e spegnendo un'area i suoi riquadri escono e poi tornano dov'erano.
    private static func catalog() async {
        let b = DeskBoards.shared
        func now() -> [DeskWidget] { MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime])) }
        func ids() -> [String] { let w = now(); return b.layout("today", w).shown(w).map(\.id) }
        b.reset("today", now()); await wait(0.6); let first = ids()
        check("catalogo: all'inizio solo i riquadri di partenza \(first)", first == ["adesso", "kcal", "diario", "salute", "settimana", "giornata"])
        await press("Personalizza"); await wait(0.5); snap("oggi-catalogo-chiuso")
        await press("Sfoglia i riquadri"); await wait(1.2); snap("oggi-catalogo")
        check("catalogo: quello che c'è già lo dice", has("C’è già") && !has("Aggiungi, Nutrizione"))
        let extra = TodayExtra.all(core).map(\.id)
        check("catalogo: una voce per riquadro, nessuna ripetuta (\(extra.count))", Set(extra).count == extra.count && extra.count > 15)
        check("catalogo: niente testi scritti né sonno", !extra.contains { $0.contains("rileggi") || $0.contains("sonno") })
        await write(0, "Acqua", holding: L10n.s("Cerca un riquadro")); await wait(0.8); snap("oggi-catalogo-cerca")
        check("catalogo: la ricerca trova", has("Aggiungi, Acqua") && !has("Aggiungi, Peso"))
        await press("Aggiungi, Acqua"); await wait(0.8); check("catalogo: aggiunto in fondo", ids().last == "nut.acqua")
        await press("Fatto"); await wait(0.6); snap("oggi-con-acqua")
        check("catalogo: il riquadro si vede in Oggi", (box("Acqua")?.height ?? 0) > 100)
        b.reopen("today"); await wait(0.8); check("catalogo: riaprendo l'app resta", ids().last == "nut.acqua")
        // Spenta l'area, i suoi riquadri non ci sono; riaccesa, tornano al loro posto.
        b.change("today", now()) { $0.add("nut.peso"); $0.add("train.muscoli") }; let full = ids()
        core.perform("settings.set", ["key": "areas.nutrition", "value": false]); await wait(0.8)
        check("area spenta: i suoi riquadri escono \(ids())", !ids().contains { $0 == "kcal" || $0.hasPrefix("nut.") } && ids().contains("train.muscoli"))
        core.perform("settings.set", ["key": "areas.nutrition", "value": true]); await wait(0.8); check("area riaccesa: ogni riquadro torna dov'era \(ids())", ids() == full)
        // Quanti se ne vuole: la pagina resta piena.
        for n in [2, 4, 6, 10, 15] {
            b.reset("today", now()); let all = now().map(\.id)
            b.change("today", now()) { l in for x in all { l.hide(x) }; for x in all.prefix(n) { l.add(x) } }
            await wait(0.9); snap("oggi-\(n)-riquadri"); check("\(n) riquadri", ids().count == n)
        }
        b.reset("today", now()); await wait(0.8); check("ripristinata: i riquadri aggiunti tornano nel catalogo", ids() == first)
    }

    /// Il bianco di ogni riquadro, cioè la sua altezza meno quella del contenuto. Nessuno è tagliato, e fra quelli che finiscono
    /// alla stessa altezza almeno uno non ha bianco: la riga non è più alta del necessario.
    private static func blank() async {
        let w = MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime]))
        let today = ["adesso": "Prossimo allenamento", "kcal": "Nutrizione", "diario": "Diario", "salute": "Salute", "settimana": "La tua settimana", "giornata": "La giornata"]
        let health = ["misure": "Ultime misure", "agenda": "In agenda", "note": "Note", "documenti": "Documenti", "esami": "Esami del sangue"]
        let mind = ["tempo": "Tempo per te", "checkin": "Come va oggi?", "scrivi": "Scrivi", "medita": "Medita", "rileggi": "Rileggi", "risposte": "I tuoi check-in"]
        var train = ["settimana": "Settimana e costanza"]; for a in TrainArea.allCases { train["parte-\(a.rawValue)"] = a.title }
        let pages: [(MacView, String, [DeskWidget], [String: String])] = [
            (.todayDay, "today", w, today), (.trainHome, MacTrainingPage.board(.trainHome), MacTrainingPage.widgets(core), train),
            (.trainStrength, MacTrainingPage.board(.trainStrength), MacStrengthPage.widgets, MacStrengthPage.names),
            (.healthOverview, "health", MacHealthPage.widgets, health), (.mindHome, CraftArea.mind.rawValue, MacJournalPage.widgets, mind)]
        for (view, page, widgets, names) in pages {
            for big in [false, true] {
                DeskBoards.shared.change(page, widgets) { l in for x in widgets { l.resize(x, big ? x.spans[x.spans.count - 1] : x.spans[0]) } }
                nav.show(view); await tall(1500); await wait(1.5)
                var found: [(name: String, bottom: CGFloat, top: CGFloat, white: CGFloat)] = []
                for x in widgets { if let n = names[x.id], let r = box(L10n.s(n)), let h = DeskHeights.last["\(page)/\(x.id)"] { found.append((n, r.minY, r.maxY, r.height - h)) } }
                let size = big ? "Grande" : "Piccolo"
                print("   bianco, \(view) \(size): " + found.map { "\($0.name) \(Int($0.white))" }.joined(separator: ", "))
                check("\(view) \(size): si misurano almeno tre riquadri", found.count >= 3)
                check("\(view) \(size): nessun contenuto tagliato", found.allSatisfy { $0.white > -1.5 })
                // Un riquadro su più righe divide fra loro l'altezza che gli serve (revisione del 28-12): basta che uno senza bianco finisca lì o passi da lì.
                check("\(view) \(size): nessuna riga più alta del suo contenuto", found.allSatisfy { a in found.contains { $0.bottom < a.bottom + 2 && $0.top > a.bottom && $0.white < 1.5 } }); snap("bianco-\(view)-\(size)")
            }
            DeskBoards.shared.reset(page, widgets); await wait(0.5)
        }
        DeskBoards.shared.done(); nav.show(.todayDay); main?.setContentSize(NSSize(width: 1440, height: 900)); await wait(1)
    }

    static func board() async {
        pretendKey()
        let b = DeskBoards.shared, names = ["Prossimo allenamento", "Nutrizione", "Diario", "Salute", "La tua settimana", "La giornata"]
        func ids() -> [String] { let w = MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime])); return b.layout("today", w).shown(w).map(\.id) }
        nav.show(.healthOverview); await wait(); nav.show(.todayDay); main?.setContentSize(NSSize(width: 1440, height: 900)); await wait(1.2)
        let start = order(names)
        check("bacheca: ordine iniziale \(start)", start == names)
        check("fuori dalla modifica nessun comando sui widget", !has("Nascondi, ") && b.editing == nil)
        await press("Personalizza"); snap("oggi-modifica")
        check("«Personalizza» apre la modifica", b.editing == "today" && has("Formato Grande, Prossimo allenamento") && has("Nascondi, La giornata"))
        // Il primo clic in una finestra non attiva serve a macOS per attivarla, e al gesto non arriva.
        if let a = box("La giornata") { let p = CGPoint(x: a.midX, y: a.maxY - 20); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); await wait(0.4) }
        // Trascinare il primo sul terzo: ne prende il posto e gli altri scorrono.
        if let a = box("Prossimo allenamento"), let c = box("La tua settimana") {
            await drag(from: CGPoint(x: a.midX, y: a.maxY - 60), to: CGPoint(x: c.midX, y: c.maxY - 60)) { snap("oggi-trascinamento") }
        }
        check("trascinato al posto della settimana \(ids())", ids() == ["kcal", "diario", "salute", "settimana", "adesso", "giornata"])
        await press("Formato Grande, Nutrizione"); await wait(0.6)
        let wide = box("Nutrizione")?.size ?? .zero
        // Due misure, Piccolo e Grande, e l'altezza la dà il contenuto.
        check("Grande occupa due colonne", wide.width >= 740 && wide.height > 200)   // o la riga intera, se così non restano vuoti
        snap("oggi-ampio")
        await press("Nascondi, La tua settimana"); await wait(0.6)
        check("nascosto: sparisce e si può rimettere", box("La tua settimana")?.height ?? 0 < 60 && !has("Aggiungi, La tua settimana"))
        await press("Sfoglia i riquadri"); await wait(0.8); check("il catalogo lo propone di nuovo", has("Aggiungi, La tua settimana"))
        await press("Aggiungi, La tua settimana"); await wait(0.6)
        check("rimesso", (box("La tua settimana")?.height ?? 0) > 100)
        await press("Chiudi il catalogo"); await wait(0.5)
        await press("Fatto"); check("«Fatto» chiude", b.editing == nil)
        // La larghezza si legge adesso: spostata la settimana in fondo, Nutrizione può aver preso tutta la riga per non lasciare un vuoto.
        let saved = order(names), width = box("Nutrizione")?.width
        b.reopen("today"); await wait(0.8)
        check("riaprendo l'app la disposizione è la stessa", order(names) == saved && saved != names && box("Nutrizione")?.width == width)
        await press("Personalizza"); await press("Ripristina"); await wait(0.6)
        check("«Ripristina» torna a quella iniziale", order(names) == names)
        await press("Annulla il ripristino"); await wait(0.6); check("e si può annullare", order(names) == saved)
        await press("Ripristina"); await type("\u{1b}", 53); await wait(0.5); check("Esc chiude la modifica", b.editing == nil)
        await catalog()
        await blank()
        await outside()
        await outsideEverywhere("larga")
        main?.setContentSize(NSSize(width: 1000, height: 760)); await wait(1); await outsideEverywhere("stretta"); main?.setContentSize(NSSize(width: 1440, height: 900)); await wait(1)
        // Con il pannello dell'IA aperto: la pagina è più stretta e un clic nel pannello non chiude la modifica.
        let ai = Assistant.shared; AssistantPrograms.fakes = [.claude: fake]; ai.use(.claude); ai.shown = true; main?.setContentSize(NSSize(width: 1600, height: 900)); nav.show(.trainHome); await wait(1.5)
        check("pannello dell'IA aperto", ai.fits && ai.open(on: nav.view)); await outsideEverywhere("con l'IA")
        nav.show(.trainHome); await wait(1); await press("Personalizza"); await wait(0.6); snap("modifica-con-ia")
        let p = CGPoint(x: (main?.frame.width ?? 1600) - ai.width / 2, y: 450); mouse(.leftMouseDown, p); await wait(0.05); mouse(.leftMouseUp, p); await wait(0.6)
        check("un clic nel pannello dell'IA lascia aperta la modifica", b.editing != nil); b.editing = nil
        ai.shown = false; ai.use(nil); AssistantPrograms.fakes = [:]; main?.setContentSize(NSSize(width: 1440, height: 900)); nav.show(.todayDay); await wait(1)
        // Tenere premuto un widget apre la modifica; un clic no.
        if let a = box("La tua settimana") {
            let p = CGPoint(x: a.midX, y: a.maxY - 30)
            mouse(.leftMouseDown, p); await wait(0.1); mouse(.leftMouseUp, p); await wait(0.7); check("un clic non apre la modifica", b.editing == nil)
            mouse(.leftMouseDown, p); await wait(0.7); mouse(.leftMouseUp, p); await wait(0.5); check("tenere premuto apre la modifica", b.editing == "today")
        }
        for n in names { await press("Nascondi, \(n)") }
        check("tutti nascosti: si dice come tornare indietro", has("Hai nascosto tutti i riquadri")); snap("oggi-tutti-nascosti")
        await press("Ripristina la disposizione iniziale"); await press("Fatto"); check("ripristinati", order(names) == names)
        b.reopen("today", ruined: true); await wait(0.8); check("un salvataggio rovinato torna alla disposizione iniziale", order(names) == names)
        // Due colonne e finestra minima.
        main?.setContentSize(NSSize(width: 1040, height: 900)); await wait(1.2); snap("oggi-due-colonne")
        check("finestra stretta: stesso ordine", order(names) == names)
        check("finestra stretta: i widget restano dentro", names.allSatisfy { (box($0)?.maxX ?? 9999) <= 1040 && (box($0)?.minX ?? 0) > 200 })
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
    }
}
#endif
