#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit

/// Prove della pagina Nutrizione, con i dati inventati di `--demo`.
extension MacDeskCheck {
    static func nutritionPage() async {
        func meal(_ name: String, _ date: String) -> J { core.get("nutrition.diary.day", ["date": date])["meals"].array.first { $0["meal"].str == name } ?? J(nil) }
        func water() -> Double { core.get("nutrition.water.day", ["date": core.today])["ml"].double ?? 0 }
        func weights() -> [NutritionWeighing] { NutritionWeighing.list(core.get("training.body.list", ["kind": "weight"]).array) }
        /// Scrive nel primo campo del foglio (o della finestra) che soddisfa la condizione.
        func write(_ text: String, where match: (NSTextField) -> Bool) async -> Bool {
            var found: NSTextField?
            // Con un riquadro aperto nella pagina si scrive lì dentro.
            let box = top?.contentView.flatMap(openBox)
            func inside(_ v: NSView) -> Bool { let r = v.convert(v.bounds, to: nil); return box?.contains(CGPoint(x: r.midX, y: r.midY)) ?? true }
            func walk(_ v: NSView) { if found == nil, let f = v as? NSTextField, f.isEditable, inside(f), match(f) { found = f }; v.subviews.forEach(walk) }
            if let v = top?.contentView { walk(v) }
            guard let field = found, top?.makeFirstResponder(field) == true else { return false }
            let editor = field.currentEditor() as? NSTextView
            editor?.insertText(text, replacementRange: NSRange(location: 0, length: editor?.string.utf16.count ?? 0)); await wait(0.3)
            return editor != nil
        }

        let boards = DeskBoards.shared, page = MacNutritionPage.board
        func widgets() -> [DeskWidget] { MacNutritionPage.widgets(goal: core.get("nutrition.week", ["date": core.today])["goal"]) }
        func size(_ id: String, _ s: DeskSpan) async { if let w = widgets().first(where: { $0.id == id }) { boards.change(page, widgets()) { $0.resize(w, s) } }; await wait(1) }
        func hide(_ ids: [String]) async { boards.change(page, widgets()) { l in ids.forEach { l.hide($0) } }; await wait(1) }
        func initial() async { boards.reset(page, widgets()); boards.done(); await wait(1) }

        nav.dayOffset = 0; nav.pending = nil
        nav.show(.nutHome); await initial()
        // Le parti sono schede sempre visibili, il resto sta in «Altro».
        check("Nutrizione: le schede e «Altro»", DeskTabs.nutrition.allSatisfy { t in elements().contains { $0.label == L10n.s(t.title) } } && has("Altro") && !has("Alimenti e ricette") && !has("Piano e spesa"))
        // Il giorno sta nella testata: il widget dei pasti non lo ripete.
        check("Nutrizione: il giorno in testata, pasti, acqua, settimana, peso", has("Oggi, ") && has("Aggiungi a Cena") && has("Aggiungi 250 ml d’acqua") && has("Ultimi 7 giorni") && (has("Andamento del peso") || has("Registra il peso") || has("Correggi il peso di oggi")))
        check("Nutrizione: niente «Riconosci» né «diario»", !elements().contains { $0.label.contains("Riconosci") || $0.label.contains("nel diario") })
        await tall(1400); await wait(1); snap("nutrizione-piena")
        constancy(.nutrition, "nutrizione")
        if let d = Constancy.read(core, .nutrition).flatMap(\.days).last(where: { $0.done && $0.id < core.today }) {
            await press(d.name); check("costanza: un giorno si apre in Nutrizione", nav.dayOffset == MacFmt.daysBetween(core.today, d.id)); nav.dayOffset = 0; await wait()
        }
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)

        // Acqua.
        let ml = water()
        await press("Aggiungi 250 ml d’acqua"); check("acqua: +250 ml", water() == ml + 250)
        await press("Togli 250 ml"); check("acqua: -250 ml", water() == ml)
        // Il digiuno ha un riquadro suo, l'acqua tiene solo il traguardo.
        let goal = core.get("nutrition.water.day", ["date": core.today])["goal_ml"].double
        await press("Traguardo dell’acqua"); check("acqua: solo il traguardo", has("Traguardo in millilitri") && !has("Digiuno intermittente")); snap("nutrizione-traguardo")
        if await write("2300", where: { _ in true }) { await press("Salva"); check("acqua: traguardo salvato", core.get("nutrition.water.day", ["date": core.today])["goal_ml"].double == 2300) }
        else { check("trovo il campo del traguardo", false); await press("Annulla") }
        core.perform("nutrition.water.set_goal", ["ml": goal ?? 0]); await wait()

        // Digiuno.
        func fast() -> J { core.get("nutrition.fast.get", ["time": core.nowTime]) }
        let fasted = fast()
        core.perform("nutrition.fast.set", ["off": true]); await initial()
        check("digiuno spento: non si vede da solo, si propone in «Personalizza»", !has("Orari del digiuno") && boards.layout(page, widgets()).put(away: widgets()).contains { $0.id == "digiuno" })
        await hide(["acqua"]); core.perform("nutrition.fast.set", ["from": "12:00", "to": "20:00"]); await wait(1)
        check("digiuno acceso: si vede da solo, anche con l'acqua nascosta", has("Orari del digiuno") && has("Spegni il digiuno") && !has("Aggiungi 250 ml d’acqua")); snap("nutrizione-digiuno")
        await initial()
        do { let order = boards.layout(page, widgets()).order; check("digiuno: subito dopo l'acqua", order.firstIndex(of: "digiuno") == order.firstIndex(of: "acqua").map { $0 + 1 }) }
        // Una disposizione salvata prima che il digiuno ci fosse: compare dopo l'acqua, e in lettura non si riscrive.
        let past = Data("{\"order\":[\"peso\",\"acqua\",\"pasti\",\"oggi\"],\"spans\":{},\"hidden\":[]}".utf8)
        check("digiuno: in una disposizione di prima sta dopo l'acqua", Array(DeskLayout.read(past, widgets()).order.prefix(4)) == ["peso", "acqua", "digiuno", "pasti"])
        await press("Spegni il digiuno"); check("digiuno: si spegne, resta lì con gli orari", !fast()["enabled"].bool && has("Accendi il digiuno") && has("12:00"))
        await press("Accendi il digiuno"); check("digiuno: si riaccende con gli orari di prima", fast()["enabled"].bool && fast()["from"].str == "12:00" && fast()["to"].str == "20:00")
        await press("Orari del digiuno"); check("digiuno: gli orari si aprono nel riquadro", has("Orari in cui mangi") && main?.attachedSheet == nil); await press("Annulla")
        check("digiuno: nessun giudizio sui giorni", !elements().contains { $0.label.contains("dentro la finestra") || $0.label.contains("riusc") })
        nav.show(.nutFast); await wait(1); check("«Digiuno intermittente» porta al riquadro", nav.view == .nutHome && nav.nutritionSpot == nil && has("Orari del digiuno"))
        if fasted["enabled"].bool { core.perform("nutrition.fast.set", ["from": fasted["from"].str, "to": fasted["to"].str]) } else { core.perform("nutrition.fast.set", ["off": true]) }
        await initial()

        // Altri giorni.
        await press("Giorno precedente"); check("giorno prima", nav.dayOffset == -1 && has("Ieri, "))
        await press("Torna a oggi"); check("torna a oggi", nav.dayOffset == 0 && has("Oggi, ") && !elements().contains { $0.label == "Torna a oggi" })
        let back = MacFmt.shift(core.today, days: -3)
        await press("Apri \(NutritionWords.weekday(back))"); check("una barra apre il suo giorno", nav.dayOffset == -3)
        await press("Torna a oggi")
        await press("Scegli un giorno"); check("si sceglie un giorno dal calendario", elements().contains { $0.label == "Scegli un giorno" }); await type("\u{1b}", 53)
        nav.dayOffset = -20; await wait(); check("lontano da oggi le barre seguono il giorno", has("7 giorni fino al") && !has("Ultimi 7 giorni")); snap("nutrizione-giorno-lontano"); nav.dayOffset = 0; await wait()

        // Richieste da Oggi e da «Registra».
        func due() -> [Int] { meal("Cena", core.today)["items"].array.filter { $0["planned"].int == 1 && !$0["quick"].bool }.compactMap { $0["id"].int } }
        let kept = due()
        if kept.isEmpty { core.perform("nutrition.diary.add", ["date": core.today, "meal": "Cena", "planned": true, "items": [["food_id": core.get("nutrition.foods.list", ["scope": "recent"]).array.first?["id"].int ?? 1, "grams": 50]]]) }
        nav.ask(.meal("Cena")); await wait(1); check("Cena prevista: da Oggi si apre per confermarla", has("Mangiato, Cena") && !has("Alimenti usati di recente") && nav.pending == nil)
        let all = due(); await press("Mangiato, Cena"); check("«Mangiato» registra tutto il pasto", !all.isEmpty && due().isEmpty)
        nav.ask(.meal("Cena")); await wait(1); check("Cena non prevista: da Oggi si apre la scelta", has("Alimenti usati di recente")); snap("nutrizione-aggiungi"); await press("Annulla")
        for id in kept { core.perform("nutrition.diary.update", ["id": id, "planned": true]) }
        nav.ask(.food); await wait(1); check("«Un pasto» apre la scelta", has("Cerca un alimento") || has("Alimenti usati di recente")); await press("Annulla")
        await press("Aggiungi a Cena"); check("«Aggiungi» nella riga del pasto", has("Alimenti usati di recente")); await press("Annulla")

        // Voci: grammi, previsto, togliere e rimettere.
        let food = core.perform("nutrition.foods.save", ["name": "Zuppa inventata di prova", "kcal": 100])?["id"].int ?? 0
        core.perform("nutrition.diary.add", ["date": core.today, "meal": "Cena", "items": [["food_id": food, "grams": 137]]])
        // Da Oggi la cena si è già aperta e resta aperta.
        await wait(); check("il pasto si apre sulle voci", has("Togli, Zuppa inventata di prova"))
        func soup() -> J { meal("Cena", core.today)["items"].array.first { $0["name"].str == "Zuppa inventata di prova" } ?? J(nil) }
        if await write("150", where: { $0.stringValue == "137" }) { await type("\r", 36); await wait(); check("grammi corretti nella riga", soup()["grams"].double == 150) }
        else { check("trovo il campo dei grammi", false) }
        core.perform("nutrition.diary.update", ["id": soup()["id"].int ?? 0, "planned": true]); await wait()
        check("una voce prevista si riconosce", has("pianificato")); check("un pasto misto dice anche le calorie pianificate", (meal("Cena", core.today)["eaten_kcal"].double ?? 0) == 0 || has(" kcal, ")); snap("nutrizione-voci")
        await press("Mangiato, Zuppa inventata di prova"); check("«Mangiato» la registra", soup()["planned"].int == 0)
        await press("Togli, Zuppa inventata di prova"); check("la voce si toglie", soup().isNull && has("Eliminato: "))
        await press("Annulla"); check("«Annulla» la rimette", !soup().isNull)
        // In una colonna «Voce rapida» e «Seleziona» stanno in un menu; in Ampio sono scritti, e qui si premono.
        check("pasti in una colonna: gli altri comandi in un menu", has("Altri comandi dei pasti"))
        await key("l", .command); check("⌘L apre «Voce rapida» anche dal menu", has("Per quando non hai un alimento")); await press("Annulla")
        await size("pasti", .large); snap("nutrizione-pasti-ampio")
        await press("Voce rapida"); check("«Voce rapida» apre il foglio", has("Per quando non hai un alimento")); await press("Annulla")
        await press("Seleziona"); check("selezione di più voci", has("Seleziona le voci") && has("Togli dai pasti")); snap("nutrizione-selezione"); await press("Fine selezione"); await size("pasti", .tall)
        await press("Altri valori"); check("fibre, zuccheri e sale restano raggiungibili", has("Nascondi gli altri valori") && has("Zuccheri")); snap("nutrizione-altri-valori"); await press("Nascondi gli altri valori")

        // Peso: una misura al giorno; la seconda volta si corregge.
        let had = weights().first?.date == core.today
        await press(had ? "Correggi il peso di oggi" : "Registra il peso")
        if await write("72,4", where: { _ in true }) { await press("Salva"); check("peso salvato", weights().first?.kg == 72.4 && weights().first?.date == core.today) }
        else { check("trovo il campo del peso", false); await press("Annulla") }
        let rows = core.get("training.body.list", ["kind": "weight"]).array.count
        await press("Correggi il peso di oggi")
        if await write("72,6", where: { _ in true }) { await press("Salva"); check("correzione senza doppione", weights().first?.kg == 72.6 && core.get("training.body.list", ["kind": "weight"]).array.count == rows) }
        else { check("trovo il campo del peso (2)", false); await press("Annulla") }

        // Obiettivi.
        await press(core.get("nutrition.diary.day", ["date": core.today])["goal"].isNull ? "Imposta un obiettivo" : "Obiettivi")
        check("«Obiettivi» apre gli obiettivi", nav.view == .nutGoals)
        // Lo storico dei passi non si ferma a sette giorni; oltre tre mesi si legge per settimana.
        for k in [0, 1, 3, 20, 60, 150] { core.perform("nutrition.steps.save", ["date": MacFmt.shift(core.today, days: -k), "count": 4000 + k * 10]) }
        nav.show(.nutSteps); await wait(1); snap("passi")
        check("passi: si vedono anche quelli di venti giorni fa", has("4.200"))
        check("passi: il periodo si sceglie, e «Sempre» li conta tutti", StepsPeriod(core, days: 0).rows.count >= 6 && StepsPeriod(core, days: 0).unit != .day && StepsPeriod(core, days: 28).unit == .day)
        check("passi: un giorno senza passi scritti non diventa uno zero", StepsPeriod(core, days: 28).bars.allSatisfy { $0.value > 0 })
        nav.show(.trainMeasures); await wait()
        core.perform("training.body.save", ["date": core.today, "kind": "body_fat", "value": 21.5, "unit": "%"]); await wait(1); snap("grasso-corporeo")
        check("grasso corporeo: si legge il nome, non la sigla interna", has("Grasso corporeo") && !elements().contains { $0.label.contains("body_fat") })
        check("grasso corporeo: c'è fra le misure di Salute, in %", MacMeasureKind.all.contains { $0.id == "body_fat" && $0.unit == "%" } && HealthSeries.all(core).contains { $0.kind.label == "Grasso corporeo" })
        nav.show(.nutHome); await wait()

        // Giorno vuoto: nessun rimprovero.
        nav.dayOffset = 40; await wait(1)
        check("giorno vuoto", has("Niente registrato.") && !has("Ti mancano")); snap("nutrizione-giorno-vuoto")
        nav.dayOffset = 0

        // Testo lungo e finestra stretta.
        core.perform("nutrition.diary.quick_save", ["date": core.today, "meal": "Spuntino", "kcal": 9999, "label": String(repeating: "Una voce dal nome lunghissimo ", count: 8)])
        await wait(1); await press("Spuntino"); snap("nutrizione-testo-lungo")
        let full = main?.contentView?.frame.size ?? NSSize(width: 1440, height: 1000)
        main?.setContentSize(NSSize(width: 1040, height: 900)); await wait(1); snap("nutrizione-stretta")
        check("finestra stretta: resta tutto", has("Aggiungi a Cena") && has("Aggiungi 250 ml d’acqua") && has("Ultimi 7 giorni") && has("Peso"))
        check("finestra stretta: un menu solo e il giorno resta", has("Altro") && has("Oggi, ") && has("Giorno precedente"))
        main?.setContentSize(full); await wait(1)

        // Gli altri formati.
        await size("oggi", .large); check("giorno Ampio: gli altri valori si vedono subito", has("Zuccheri") && !has("Altri valori")); snap("nutrizione-oggi-ampio"); await size("oggi", .tall)
        await size("acqua", .wide); snap("nutrizione-acqua-larga"); await size("acqua", .small)
        await size("peso", .wide); snap("nutrizione-peso-largo"); await size("peso", .small)
        // «Ultimi 7 giorni» ha una misura sola.
        check("sette giorni: una misura sola", widgets().first { $0.id == "sette" }?.spans == [.full])

        // Nascosti: le funzioni restano raggiungibili dalla testata, e una richiesta da Oggi apre i pasti lo stesso.
        await hide(["pasti", "acqua"]); check("nascosti: in testata c'è come aprirli", has("Nascosti") && !has("Aggiungi 250 ml d’acqua")); snap("nutrizione-nascosti")
        nav.ask(.food); await wait(2); check("pasti nascosti: «Un pasto» apre comunque la scelta", has("Alimenti usati di recente")); await press("Annulla")
        check("pasti nascosti: sotto resta il riquadro dei pasti", has("Aggiungi a Cena")); snap("nutrizione-pasti-foglio"); await press("Nascondi Pasti"); check("pasti nascosti: di nuovo nascosti", !has("Aggiungi a Cena"))
        await initial(); check("ripristinata", has("Aggiungi 250 ml d’acqua") && has("Aggiungi a Cena") && !has("Nascosti"))
        await otherDay(); await pantryPage()
    }

    /// In un elenco di sistema la riga non si preme: si sceglie dalla tabella, finché a destra c'è quella giusta.
    private static func choose(_ right: () -> Bool) async {
        var tables: [NSTableView] = []
        func walk(_ v: NSView) { if let t = v as? NSTableView { tables.append(t) }; v.subviews.forEach(walk) }
        if let v = main?.contentView { walk(v) }
        for t in tables { for i in 0..<t.numberOfRows { t.selectRowIndexes([i], byExtendingSelection: false); await wait(0.3); if right() { return } } }
    }

    /// Alimenti e pasti salvati aggiungono al giorno scelto (punto 12): prima scrivevano sempre su oggi.
    /// Il pulsante si cerca con il nome di prima o con quello nuovo, così la prova cade per il giorno sbagliato e non per il testo.
    private static func otherDay() async {
        let yesterday = MacFmt.shift(core.today, days: -1), name = "Prova del giorno prima"
        func count(_ d: String) -> Int { core.get("nutrition.diary.day", ["date": d])["meals"].array.flatMap { $0["items"].array }.filter { $0["name"].str == name }.count }
        func add() async { let new = L10n.s("Aggiungi a ieri"); await press(elements().contains { $0.label == new } ? new : L10n.s("Aggiungi")) }
        // Un alimento appena creato resta scelto a destra: così non serve cliccare la riga.
        nav.show(.nutFoods); nav.dayOffset = -1; await wait(1)
        await press("Nuovo alimento"); await wait(); await set("Nome", name); await press("Salva"); await wait(1); await add()
        let id = core.get("nutrition.foods.list", ["scope": "mine"]).array.first { $0["name"].str == name }?["id"].int ?? 0
        check("Alimenti: si aggiunge al giorno scelto", count(yesterday) == 1 && count(core.today) == 0); snap("alimenti-ieri")
        core.perform("nutrition.meals.save", ["name": "A pasto di prova", "items": [["food_id": id, "grams": 80]]])
        nav.show(.nutSaved); await wait(1); await press("Pasti salvati"); await wait(); await choose { elements().contains { $0.value == "A pasto di prova" } }; await add()
        check("Pasti salvati: si aggiunge al giorno scelto", count(yesterday) == 2 && count(core.today) == 0); snap("ricette-ieri")
        check("cambiando scheda il giorno resta", nav.dayOffset == -1); nav.dayOffset = 0
        for d in [yesterday, core.today] { for it in core.get("nutrition.diary.day", ["date": d])["meals"].array.flatMap({ $0["items"].array }) where it["name"].str == name { core.perform("nutrition.diary.delete", ["id": it["id"].int ?? 0]) } }
        await press("Elimina"); await wait(); check("pasto salvato: via subito, con «Annulla»", has("Eliminato: A pasto di prova"))
        UndoCenter.shared.close(core)
    }

    /// Credenza e Spesa del Mac, con cose inventate.
    private static func pantryPage() async {
        func item(_ n: String) -> J { core.get("pantry.list", ["date": core.today])["items"].array.first { $0["name"].str == n && ($0["qty"].double ?? 0) > 0 } ?? J(nil) }
        core.perform("pantry.add_text", ["text": "300 g farro inventato", "place": "Dispensa", "date": core.today, "preview": false])
        nav.show(.nutPantry); await wait(1); snap("credenza")
        let farro = core.get("pantry.list", ["date": core.today])["items"].array.first { $0["name"].str.lowercased() == "farro inventato" }?["name"].str ?? ""
        // La pagina scrive il nome con la maiuscola.
        func isFarro(_ s: String?) -> Bool { s?.lowercased().contains(farro.lowercased()) == true }
        var rows = 0
        func count(_ v: NSView) { if let t = v as? NSTableView { rows += t.numberOfRows }; v.subviews.forEach(count) }
        main?.contentView.map(count)
        check("Credenza: l'elenco ha tutti gli alimenti", !farro.isEmpty && rows == core.get("pantry.list", ["date": core.today])["items"].array.count)
        func open() async { await choose { elements().filter { isFarro($0.label) || isFarro($0.value) }.count > 0 && has("Ne ho di più") } }
        await open(); check("Credenza: il dettaglio", has("Ne ho di più") && has("Dove sta") && has("È finito"))
        await press("Ne ho di più"); check("Credenza: +", item(farro)["qty"].double == 350); await press("Ne ho meno"); check("Credenza: −", item(farro)["qty"].double == 300)
        await press("È finito"); await wait(); check("Credenza: «È finito» la toglie e si annulla", item(farro).isNull && has("Finito: \(farro)"))
        await press("Annulla"); await wait(); check("Credenza: annullato, la quantità torna", item(farro)["qty"].double == 300)
        await open(); await press("Elimina"); await wait(); check("Credenza: «Elimina»", item(farro).isNull && has("Eliminato: \(farro)"))
        await press("Annulla"); await wait(); check("Credenza: annullata l'eliminazione", item(farro)["qty"].double == 300)
        await press("Aggiungi alla credenza"); await wait(); check("Credenza: l'aggiunta si apre nella pagina", has("Alimenti da aggiungere") && main?.attachedSheet == nil); await press("Annulla")
        nav.show(.nutShopping); await wait(1); check("Spesa: periodo e aggiunta a mano", has("7 giorni") && has("Aggiungi a mano")); snap("spesa")
        core.perform("pantry.remove", ["id": item(farro)["id"].int ?? 0])
    }
}
#endif
#endif
