#if DEBUG && os(macOS)
import SwiftUI
import AppKit

/// Prove dei riquadri che si aprono sul posto. Con `--con-movimento --mac-lento 40` fotografa anche apertura e chiusura.
extension MacDeskCheck {
    /// Un riquadro aperto sul posto, oppure un foglio.
    static var opened: Bool { main?.attachedSheet != nil || !DeskUnfold.shared.layers.isEmpty }
    private static var film: Bool { CraftLaunch.args.contains("--con-movimento") }
    private static var slow: Double { Double(CraftLaunch.value("--mac-lento") ?? "") ?? 1 }
    private static func boxes(_ names: [String]) -> [String: CGRect] { Dictionary(names.compactMap { n in box(n).map { (n, $0) } }, uniquingKeysWith: { a, _ in a }) }
    private static func same(_ a: [String: CGRect], _ b: [String: CGRect]) -> Bool {
        a.count == b.count && a.allSatisfy { k, r in b[k].map { abs($0.minX - r.minX) < 1 && abs($0.minY - r.minY) < 1 && abs($0.width - r.width) < 1 && abs($0.height - r.height) < 1 } ?? false }
    }
    private static func apart(_ m: [String: CGRect]) -> Bool {
        let l = Array(m.values); return !l.indices.contains { i in l.indices.contains { $0 > i && l[i].insetBy(dx: 1, dy: 1).intersects(l[$0].insetBy(dx: 1, dy: 1)) } }
    }
    private static func writing() -> Bool { main?.firstResponder is NSText }
    static func set(_ label: String, _ v: String) async {
        guard let e = elements().first(where: { $0.label == label && $0.node.accessibilityRole() == .textField }) else { check("trovo il campo «\(label)»", false); return }
        let b = main?.convertFromScreen(e.node.accessibilityFrame()) ?? .zero
        func walk(_ x: NSView) -> NSTextField? {
            if let f = x as? NSTextField, f.isEditable, f.convert(f.bounds, to: nil).intersects(b.insetBy(dx: 3, dy: 3)) { return f }
            for s in x.subviews { if let f = walk(s) { return f } }; return nil
        }
        guard let f = main?.contentView.flatMap(walk) else { check("trovo il campo da scrivere «\(label)»", false); return }
        main?.makeFirstResponder(f); f.currentEditor()?.selectAll(nil); f.currentEditor()?.insertText(v); await wait(0.3)
    }
    private static func frames(_ name: String, _ go: @escaping @MainActor () async -> Void) async {
        guard film else { return }
        // A velocità vera non si fotografa: si misura quanto resta fermo lo schermo.
        if slow == 1 {
            let r = await CraftBench.measure(name, window: 0.8) { Task { await go() } }
            print(String(format: "RIQUADRO %@ | blocco %.1f ms | fermo al massimo %.1f ms", r.name, r.blockMs, r.maxStallMs)); await wait(0.6); return
        }
        // Il nome dice i millisecondi veri: fotografare dura, e i fotogrammi non sono a distanza uguale.
        await go(); let t0 = Date(); var ms = 0.0
        while ms < 650 { ms = Date().timeIntervalSince(t0) / slow * 1000; snap("film-\(name)-\(String(format: "%03d", Int(ms)))"); await wait(0.016 * slow) }
        await wait(0.3 * slow)
    }

    static func unfolding() async {
        pretendKey()
        let u = DeskUnfold.shared, food = ["Calorie e macro", "Pasti", "Acqua", "Peso", "Ultimi 7 giorni", "Costanza"], care = ["Ultime misure", "In agenda", "Note", "Documenti"]
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
        let shapes = { [DeskBoards.shared.layout("nutrition", MacNutritionPage.widgets(goal: J([:]))), DeskBoards.shared.layout("health", MacHealthPage.widgets)] }
        let saved = shapes()

        // 1. Peso: il riquadro diventa il modulo.
        nav.show(.nutHome); await wait(1.2)
        if film { await wait(0.8 * slow) }   // la pagina è ancora in arrivo, rallentata anche lei
        let start = boxes(food), had = has("Correggi il peso di oggi"), weigh = had ? "Correggi il peso di oggi" : "Registra il peso"
        if film {
            // La finestra di prova è nascosta: senza questo il sistema la rallenta.
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "prova"); defer { ProcessInfo.processInfo.endActivity(awake) }
            await frames("peso") { _ = elements().first { $0.label == weigh }?.node.accessibilityPerformPress() }
            await frames("peso-chiude") { await type("\u{1b}", 53) }
            await frames("pasti") { _ = elements().first { $0.label == "Apri tutti i pasti" }?.node.accessibilityPerformPress() }
            await frames("pasti-chiude") { await type("\u{1b}", 53) }
            await frames("colazione") { _ = elements().first { $0.label == "Aggiungi a Colazione" }?.node.accessibilityPerformPress() }
            await frames("colazione-chiude") { await type("\u{1b}", 53) }
            nav.show(.healthOverview); await wait(0.8 * slow)
            await frames("cerca") { _ = elements().first { $0.label == "Cerca un documento" }?.node.accessibilityPerformPress() }
            await type("\u{1b}", 53); await wait(0.5 * slow)   // il primo Esc chiude solo la ricerca
            await frames("cerca-chiude") { await type("\u{1b}", 53) }
            return
        }
        snap("nutrizione-chiusa")
        await press(weigh); snap("peso-aperto")
        check("peso: nessuna finestra, il riquadro è aperto", main?.attachedSheet == nil && u.layers.count == 1 && has("Peso in chilogrammi"))
        check("peso: il campo ha già il fuoco", writing())
        check("peso: i riquadri non si toccano", apart(boxes(food)) && boxes(food).count == start.count)
        check("peso: gli altri restano al loro posto", (box("Pasti")?.minX ?? 0) == start["Pasti"]?.minX)
        await type("\u{1b}", 53); await wait(0.6)
        check("peso: Esc chiude, tutto torna com'era", u.layers.isEmpty && same(start, boxes(food)))
        await press(weigh); await set("Peso in chilogrammi", "61,4"); await type("\u{1b}", 53); await wait(0.4); snap("peso-chiede")
        check("peso: con un valore non salvato chiede, nel riquadro", u.layers.count == 1 && has("Hai modifiche non salvate.") && main?.attachedSheet == nil)
        await press("Continua a scrivere"); check("peso: si continua, il testo c'è ancora", !has("Hai modifiche non salvate.") && elements().contains { $0.value == "61,4" })
        // Un altro riquadro, con il primo da salvare.
        await press("Apri tutti i pasti"); check("un altro riquadro non si apre finché non si decide", u.layers.count == 1 && has("Hai modifiche non salvate."))
        await press("Scarta"); await wait(0.6); check("«Scarta» chiude il primo e apre il secondo", u.layers.count == 1 && u.layers.first?.slot.tile == "pasti")

        // 2. Pasti: tutta la riga.
        snap("pasti-aperti")
        let wide = boxes(food), room = wide["Pasti"]?.width ?? 0
        check("pasti: tutta la larghezza", room > (start["Pasti"]?.width ?? 0) * 1.8 && apart(wide))
        check("pasti: gli altri sono scesi, nessuno è sparito", wide.count == start.count && ["Acqua", "Peso"].allSatisfy { (wide[$0]?.maxY ?? 9999) <= (wide["Pasti"]?.minY ?? 0) })
        check("pasti: i quattro pasti e i macro", ["Colazione", "Pranzo", "Spuntino", "Cena"].allSatisfy(has) && has("Proteine "))
        await press("Aggiungi a Colazione", 0); await wait(0.4); snap("pasti-aggiungi")
        check("pasti: l'alimento si aggiunge nello stesso riquadro", u.layers.count == 2 && has("Cerca un alimento") && main?.attachedSheet == nil)
        await type("\u{1b}", 53); await wait(0.5); check("Esc torna ai pasti", u.layers.count == 1)
        await press("Chiudi"); await wait(0.6); check("pasti: chiudendo, tutto torna com'era", u.layers.isEmpty && same(start, boxes(food)))

        // 3. Aggiungi a Colazione, dal riquadro normale.
        await press("Aggiungi a Colazione"); await wait(0.4); snap("colazione-aperta")
        check("colazione: il riquadro diventa la ricerca", u.layers.count == 1 && has("Aggiungi a Colazione") && writing() && apart(boxes(food)))
        let n = core.get("nutrition.diary.day", ["date": core.today])["meals"].array.first { $0["meal"].str == "Colazione" }?["items"].array.count ?? 0
        await type("\u{1b}", 53); await wait(0.6); check("colazione: Esc non aggiunge niente", n == core.get("nutrition.diary.day", ["date": core.today])["meals"].array.first { $0["meal"].str == "Colazione" }?["items"].array.count)
        // In fretta.
        for _ in 0..<6 { _ = elements().first { $0.label == weigh && $0.enabled }?.node.accessibilityPerformPress(); await wait(0.06); await type("\u{1b}", 53) }
        await type("\u{1b}", 53); await wait(1); check("aprire e chiudere in fretta: niente resta aperto o spostato", u.layers.isEmpty && same(start, boxes(food)))
        // Cambio pagina.
        await press(weigh); await set("Peso in chilogrammi", "61,5"); nav.show(.trainHome); await wait()
        check("cambio pagina con un valore non salvato: prima chiede", nav.view == .nutHome && has("Hai modifiche non salvate."))
        await press("Scarta"); await wait(); check("poi si va", nav.view == .trainHome && u.layers.isEmpty)
        nav.show(.nutHome); await wait(1); await press(weigh); nav.show(.todayDay); await wait(); check("senza modifiche si va subito", nav.view == .todayDay && u.layers.isEmpty)
        nav.ask(.meal("Cena")); await wait(1.2); snap("cena-da-oggi"); check("da Oggi: «Cena» si apre nel riquadro", main?.attachedSheet == nil && has("Mangiato, Cena") && has("Aggiungi a Cena") && u.layers.isEmpty)
        await type("\u{1b}", 53); await wait()

        await foods()

        // 4. Documenti, Cerca.
        nav.show(.healthOverview); await wait(1.2)
        let calm = boxes(care); snap("salute-chiusa")
        await press("Cerca un documento"); await wait(0.4); snap("cerca-aperta")
        check("cerca: il riquadro prende la riga, il campo ha il fuoco", u.layers.count == 1 && main?.attachedSheet == nil && writing() && apart(boxes(care)))
        let whole = box("Documenti") ?? .zero, page = main?.contentView?.frame.height ?? 0
        check("cerca: il riquadro aperto è in vista", whole.maxY <= page + 1 && whole.maxY > 100)
        await press("Aggiungi un documento"); snap("cerca-nuovo"); check("cerca: il modulo si apre dentro", u.layers.count == 2 && has("Nuovo documento") && main?.attachedSheet == nil)
        await press("Annulla"); await wait(0.4); check("cerca: si torna all'elenco", u.layers.count == 1)
        await type("\u{1b}", 53); await wait(0.8); if !u.layers.isEmpty { await type("\u{1b}", 53); await wait(0.8) }
        check("cerca: chiudendo, tutto torna com'era", u.layers.isEmpty && same(calm, boxes(care)))
        // Un riquadro nascosto si vede solo finché serve.
        DeskBoards.shared.change("health", MacHealthPage.widgets) { $0.hide("documenti") }; await wait()
        HealthSpot.shared.ask(.documents); await wait(1); check("nascosto: si apre lo stesso", has("Documenti") && u.layers.count == 1 && main?.attachedSheet == nil); snap("nascosto-aperto")
        await type("\u{1b}", 53); await wait(0.8); check("nascosto: chiuso, resta nascosto", box("Documenti") == nil && DeskBoards.shared.layout("health", MacHealthPage.widgets).hidden == ["documenti"])
        DeskBoards.shared.reset("health", MacHealthPage.widgets); DeskBoards.shared.done(); await wait()
        check("la disposizione salvata non è cambiata", shapes() == saved)

        // Finestra stretta.
        main?.setContentSize(NSSize(width: 1040, height: 900)); nav.show(.nutHome); await wait(1.2)
        let tight = boxes(food); await press("Aggiungi a Colazione"); await wait(0.4); snap("colazione-stretta"); check("stretta: niente si tocca", apart(boxes(food)))
        await type("\u{1b}", 53); await wait(0.6); await press("Apri tutti i pasti"); await wait(0.4); snap("pasti-stretta"); check("stretta: niente si tocca, pasti", apart(boxes(food)))
        await type("\u{1b}", 53); await wait(0.8); check("stretta: tutto torna com'era", same(tight, boxes(food)))
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait()

        // 5. Diario: scrivere, rileggere, meditare.
        nav.show(.mindHome); await wait(1.2)
        let mind = ["Come va oggi?", "Scrivi", "Medita", "Rileggi", "I tuoi check-in"], quiet = boxes(mind); snap("diario-chiuso")
        await press("Apri il giorno"); await wait(0.4); snap("diario-giorno"); check("diario: il giorno si apre nel riquadro", u.layers.count == 1 && main?.attachedSheet == nil && apart(boxes(mind)))
        await type("\u{1b}", 53); await wait(0.8); check("diario: chiudendo, tutto torna com'era", u.layers.isEmpty && same(quiet, boxes(mind)))
        nav.ask(.write); await wait(0.8); snap("diario-scrivi"); check("diario: «Scrivi» si apre nel riquadro", u.layers.first?.slot.tile == "scrivi" && has("Testo della voce") && main?.attachedSheet == nil)
        await type("\u{1b}", 53); await wait(0.6); check("diario: vuoto, si chiude senza chiedere", u.layers.isEmpty)

        // 6. Pagine senza bacheca: sotto la riga, o al posto della colonna.
        nav.show(.settings); await wait(1); await press("Nuovo promemoria"); await wait(0.4); snap("promemoria-aperto")
        check("impostazioni: il promemoria si apre sotto la sua riga", u.layers.count == 1 && main?.attachedSheet == nil && has("Titolo")); await press("Annulla"); await wait(0.4); check("impostazioni: e si chiude", u.layers.isEmpty)
        nav.show(.nutFoods); await wait(1); await press("Nuovo alimento"); await wait(0.4); snap("alimento-nuovo")
        check("alimenti: il modulo prende la colonna di destra", u.layers.count == 1 && main?.attachedSheet == nil && has("kcal per 100 g")); await set("Nome", "Prova inventata"); nav.show(.trainLibrary); await wait()
        check("alimenti: cambiare pagina chiede", nav.view == .nutFoods && has("Hai modifiche non salvate.")); await press("Scarta"); await wait(1); check("alimenti: scartato, si va", nav.view == .trainLibrary)
        await press("Nuovo esercizio"); await wait(0.4); snap("esercizio-nuovo"); check("esercizi: il modulo prende la colonna di destra", u.layers.count == 1 && main?.attachedSheet == nil); await press("Annulla"); await wait(0.4)
        nav.show(.trainPrograms); await wait(1); await press("Esercizio"); await wait(0.5); snap("scheda-esercizio"); check("scheda: la scelta dell'esercizio si apre nel giorno", u.layers.count == 1 && has("Cerca un esercizio o un muscolo")); await press("Annulla"); await wait(0.4)
        check("alla fine non resta niente di aperto", u.layers.isEmpty && main?.attachedSheet == nil)
    }

    /// Più alimenti in una volta: tre ricerche, quantità scritte a mano, un solo «Aggiungi».
    @MainActor private static func foods() async {
        let core = CoreStore.shared, u = DeskUnfold.shared
        func items() -> [J] { core.get("nutrition.diary.day", ["date": core.today])["meals"].array.first { $0["meal"].str == "Colazione" }?["items"].array ?? [] }
        func own(_ n: String, _ kcal: Int, _ p: Double, _ c: Double, _ f: Double, _ portion: Int) { core.perform("nutrition.foods.save", ["name": n, "kcal": kcal, "protein": p, "carbs": c, "fat": f, "portion_g": portion]) }
        own("Zuppa di ceci di casa", 90, 5, 12, 2.4, 200); own("Fragole di campo", 33, 0.7, 7, 0.3, 0); own("Pane integrale del forno", 243, 9, 45, 3, 60)
        nav.show(.nutHome); await wait(1)
        let old = Set(items().compactMap { $0["id"].int }), before = old.count
        func add(_ q: String, _ name: String, _ amount: String?) async {
            await set("Cerca un alimento", q); await wait(0.4); await type("\r", 36); await wait(0.5)
            check("\(name): Invio lo sceglie e apre la quantità", writing() && has("Quantità, \(name)"))
            if let amount { await set("Quantità, \(name)", amount); await wait(0.3) }
            await type("\r", 36); await wait(0.4)
        }
        await press("Aggiungi a Colazione"); await wait(0.5)
        check("alimenti: senza scelte non si può aggiungere", elements().contains { $0.label == "Aggiungi" && !$0.enabled })
        await add("zuppa di ceci di", "Zuppa di ceci di casa", nil)
        check("alimenti: si parte dalla porzione", elements().contains { $0.label == "Quantità, Zuppa di ceci di casa" && $0.value == "200" })
        await add("fragole di campo", "Fragole di campo", "62,5"); await add("integrale del forno", "Pane integrale del forno", "0"); snap("alimenti-zero")
        check("alimenti: quantità zero, si dice e non si aggiunge", has("Scrivi una quantità maggiore di zero.") && elements().contains { $0.label == "Aggiungi 3 alimenti a Colazione" && !$0.enabled })
        await set("Quantità, Pane integrale del forno", "60"); await wait(0.4); snap("alimenti-tre")
        // 180 + 21 + 146: il totale somma le calorie arrotondate, le stesse che si leggono riga per riga.
        check("alimenti: il totale segue ciò che si scrive", has("347 kcal") && has("3 alimenti scelti"))
        let tall = u.layers.last?.height ?? 0
        await type("\u{1b}", 53); await wait(0.8); check("alimenti: chiudendo con una scelta, prima chiede", has("Non hai ancora aggiunto 3 alimenti") && !has("Hai modifiche non salvate.") && items().count == before); snap("alimenti-chiede")
        check("alimenti: la domanda non cambia l'altezza del riquadro", tall > 0 && u.layers.last?.height == tall)
        await press("Continua"); await wait(0.4); check("alimenti: «Continua» lascia le scelte", has("3 alimenti scelti") && has("347 kcal"))
        await press("Aggiungi 3 alimenti a Colazione"); await wait(0.8)
        let grams = items().filter { !old.contains($0["id"].int ?? 0) }.compactMap { $0["grams"].double }.sorted()
        check("alimenti: tre voci con un solo pulsante, con le quantità scritte", items().count == before + 3 && grams == [60, 62.5, 200] && u.layers.isEmpty)
        // L'ultima quantità usata torna da sola, e un secondo clic toglie.
        await press("Aggiungi a Colazione"); await wait(0.5); await set("Cerca un alimento", "fragole di campo"); await wait(0.4)
        await press("Fragole di campo"); await wait(0.5); check("alimenti: propone l'ultima quantità usata", elements().contains { $0.label == "Quantità, Fragole di campo" && $0.value == "62,5" })
        await press("Fragole di campo"); await wait(0.4); check("alimenti: un secondo clic lo toglie", !has("1 alimento scelto"))
        // Uno del catalogo, non ancora proprio.
        if let c = core.get("nutrition.foods.list", ["q": "riso", "scope": "all"]).array.prefix(60).first(where: { !$0["catalog_id"].isNull }) {
            let n = L10n.s(c["name"].str); await set("Cerca un alimento", c["name"].str); await wait(0.5); await press(n); await wait(0.6)
            check("alimenti: uno del catalogo si sceglie e resta scelto", has("1 alimento scelto") && has("Quantità, \(n)")); snap("alimenti-catalogo")
            await press("Aggiungi 1 alimento a Colazione"); await wait(0.6); check("alimenti: e si aggiunge", items().count == before + 4)
        } else { check("alimenti: il catalogo ha «riso»", false) }
        for x in items() where !old.contains(x["id"].int ?? 0) { core.perform("nutrition.diary.delete", ["id": x["id"].int ?? 0]) }
        await wait(0.6)
    }
}
#endif
