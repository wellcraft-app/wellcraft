#if DEBUG && os(macOS)
import SwiftUI
import AppKit
import PDFKit

/// Esami nel tempo, «Tutti i miei dati», PDF e CSV. Valori e nomi inventati.
extension MacDeskCheck {
    static func labs() async {
        main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
        for (v, want) in [(55.0, 60.0), (100, 120), (9.9, 10), (0.31, 0.4), (1234, 1500), (0, 0)] { check("asse: sopra \(v) c'è \(want)", abs(LabAxis.above(v) - want) < want * 1e-9 + 1e-12) }
        check("asse: parte da zero, anche per valori vicini", LabAxis.domain([98, 101]) == 0...120)
        check("asse: con un negativo comprende il minimo", LabAxis.domain([-3.2, 4.1]).lowerBound == -4 && LabAxis.domain([-3.2, 4.1]).upperBound == 5)
        for r in core.get("labs.list").array { core.perform("labs.delete", ["id": r["id"].int ?? 0]) }
        DeskBoards.shared.reset("health", MacHealthPage.widgets); nav.show(.healthOverview); await wait(1.2); snap("salute-senza-esami")
        check("esami: vuoto, un invito solo", has("Aggiungi i primi valori"))
        await press("Aggiungi i primi valori"); await wait(1); snap("esami-modulo-vuoto")
        check("esami: il modulo si apre nella pagina e non si salva vuoto", main?.attachedSheet == nil && elements().contains { $0.label == "Salva" && !$0.node.isAccessibilityEnabled() })
        await type("\u{1b}", 53); await wait(1)

        let days = ["2025-01-14", "2025-05-20", "2025-09-09", "2026-02-03", "2026-07-15", "2026-11-24"], one = ["48", "52,5", "<5", "61", "58", "55"], two = ["negativo", "negativo", "negativo", "positivo", "negativo", "negativo"]
        for (i, d) in days.enumerated() { core.perform("labs.save_many", ["date": d, "lab": "Laboratorio Inventato", "items": [["name": "Esame inventato A", "value_text": one[i], "unit": "mg/dL"], ["name": "Ricerca inventata B", "value_text": two[i]]]]) }
        core.perform("labs.save", ["name": "Esame C fatto una volta", "value_text": "4,1", "unit": "g/L", "date": days[0]])
        core.perform("labs.save", ["name": "Differenza D con segno", "value_text": "-3,2", "unit": "mmol/L", "date": days[1]]); core.perform("labs.save", ["name": "Differenza D con segno", "value_text": "1,5", "unit": "mmol/L", "date": days[3]])
        await wait(1); snap("salute-con-esami")
        let all = LabSeries.all(core), a = all.first { $0.name == "Esame inventato A" }
        let en = Locale(identifier: "en_GB"), it = Locale(identifier: "it_IT")
        check("esami: in inglese il valore si legge all'inglese", LabSeries.figure("1.234,5", 1234.5, locale: en) == "1,234.5" && LabSeries.figure("<0,50", 0.5, locale: en) == "<0.50" && LabSeries.figure("13,2", 13.2, locale: en) == "13.2")
        check("esami: in italiano resta com'è scritto", LabSeries.figure("1.234,5", 1234.5, locale: it) == "1.234,5" && LabSeries.figure("1105", 1105, locale: it) == "1105" && LabSeries.figure("-3,2", -3.2, locale: it) == "-3,2")
        check("esami: ciò che non è un numero non cambia", LabSeries.figure("negativo", nil, locale: en) == "negativo" && LabSeries.figure("250.000", nil, locale: en) == "250.000")
        check("esami: «250.000» è dubbio, «13.2» e «250.000,0» no", LabUnclear.unclear("250.000", english: false) && LabUnclear.unclear("< 1.105", english: false) && !["13.2", "250.000,0", "0.125", "1105", "1,105"].contains { LabUnclear.unclear($0, english: false) })
        check("esami: in inglese è dubbio «1,105», non «1.105» né «0,105»", LabUnclear.unclear("1,105", english: true) && LabUnclear.unclear("250,000", english: true) && !["1.105", "0,105", "1,234.5", "13,2"].contains { LabUnclear.unclear($0, english: true) })
        check("esami: quattro serie, in ordine di nome", all.map(\.name) == ["Differenza D con segno", "Esame C fatto una volta", "Esame inventato A", "Ricerca inventata B"])
        check("esami: «<5» non è un punto e interrompe la linea", a?.points.count == 5 && a?.points[1].run != a?.points[2].run)
        check("esami: «negativo» non ha punti", all.last?.points.isEmpty == true)
        HealthSpot.shared.ask(.labs); await wait(1); await press("Andamento ed esportazione"); await wait(1.2); snap("esami-elenco")
        check("esami: l'elenco si apre nella pagina", main?.attachedSheet == nil && has("Cerca un esame") && has("Per data"))
        await press("Andamento, Esame inventato A"); await wait(1.2); snap("esami-andamento")
        check("esami: sotto il grafico, ciò che non è un punto", has("Non nel grafico: <5 mg/dL"))
        check("esami: nessuna parola di giudizio", !["normale", "fuori", "alto", "basso", "media", "riferimento"].contains { w in elements().contains { $0.label.lowercased().contains(w) } })
        await press("Rinomina…"); await wait(); snap("esami-rinomina"); await press("Annulla"); await wait()
        core.perform("labs.save", ["name": "ESAME  inventato a", "value_text": "57", "unit": "mg/dl", "date": "2026-12-01"]); await wait()
        check("esami: maiuscole e spazi non fanno un'altra serie", LabSeries.all(core).count == 4)
        let n = core.get("labs.list").array.count
        await press("Elimina, ESAME inventato a, 1 dicembre 2026", exact: false); await wait(); check("esami: si elimina e si annulla", core.get("labs.list").array.count == n - 1); UndoCenter.shared.undo(core); await wait(); check("esami: annullato", core.get("labs.list").array.count == n)
        await press("Esporta…"); await wait(1); snap("esami-esporta"); check("esporta: si sceglie che cosa e quando", has("Quali esami") && has("Referti originali in coda"))
        await type("\u{1b}", 53); await wait(1); await type("\u{1b}", 53); await wait(1)

        // PDF: pagine A4, tabella lunga che continua, originali in coda.
        let long = LabSeries(J(["key": "l", "name": "Esame lungo inventato", "unit": "U/L", "rows": (0..<70).map { ["date": MacFmt.shift("2024-01-10", days: $0 * 14), "value_text": "\(20 + $0 % 9)", "value": Double(20 + $0 % 9), "unit": "U/L", "lab": "Laboratorio dal nome molto lungo e inventato per provare", "sign": NSNull()] as [String: Any] }]))
        let extra = FileManager.default.temporaryDirectory.appendingPathComponent("referto-inventato.pdf"); try? PDFPageMaker.one("Referto inventato").write(to: extra)
        if let d = LabExport.pdf(LabSeries.all(core) + [long], who: "Nina Prova", period: ("2025-01-01", "2026-12-31"), originals: [extra], today: core.today), let p = PDFDocument(data: d) {
            let text = (0..<p.pageCount).compactMap { p.page(at: $0)?.string }.joined()
            check("pdf: pagine A4", (0..<p.pageCount).allSatisfy { p.page(at: $0)?.bounds(for: .mediaBox).size == LabExport.page }); check("pdf: l'originale è in coda", p.page(at: p.pageCount - 1)?.string?.contains("Referto inventato") == true)
            check("pdf: ci sono tutti i valori, com'erano scritti", text.contains("<5 mg/dL") && text.contains("negativo") && text.contains("-3,2") && text.contains("Nina Prova"))
            check("pdf: la tabella lunga continua", p.pageCount >= 4)
            for i in 0..<min(p.pageCount, 4) { if let g = p.page(at: i)?.thumbnail(of: NSSize(width: 893, height: 1263), for: .mediaBox), let t = g.tiffRepresentation, let b = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? b.write(to: URL(fileURLWithPath: "\(CraftLaunch.value("--desk-check") ?? NSTemporaryDirectory())/esami-pdf-\(i + 1).png")) } }
        } else { check("pdf: si crea", false) }
        let csv = LabExport.csv(LabSeries.all(core) + [LabSeries(J(["key": "f", "name": "=SOMMA(A1)", "unit": "", "rows": [["date": days[0], "value_text": "-1,2"]]]))])
        check("csv: una riga per valore, e una formula resta testo", csv.components(separatedBy: "\r\n").count == n + 3 && csv.contains("\"'=SOMMA(A1)\"") && csv.contains("\"-1,2\"") && csv.contains("\"<5\""))
        check("esporta: un periodo lascia fuori il resto", LabExport.pick(LabSeries.all(core), from: "2026-01-01", to: "2026-12-31").allSatisfy { $0.rows.allSatisfy { $0["date"].str.hasPrefix("2026") } })

        let recent = LabSeries.recent(LabSeries.all(core)), when = recent.map { $0.last["date"].str }
        check("esami: prima i più recenti, a pari data per nome", when == when.sorted(by: >) && LabSeries.recent([LabSeries(J(["key": "b", "name": "beta", "rows": [["date": "2026-01-01", "value_text": "1"]]])), LabSeries(J(["key": "a", "name": "Alfa", "rows": [["date": "2026-01-01", "value_text": "9"]]]))]).map(\.name) == ["Alfa", "beta"])
        core.perform("training.body.save", ["kind": "weight", "value": 78, "unit": "kg", "date": core.today])
        await press("Tutti i miei dati"); await wait(1.2); snap("tutti-i-miei-dati")
        await press("Aggiorna in Nutrizione, Peso"); await wait(1.5); snap("tutti-peso")
        check("tutti i miei dati: il peso si aggiorna in Nutrizione, col modulo aperto", nav.view == .nutHome && has("Annulla") && has("Salva") && !has("Correggi il peso di oggi"))   // dentro il riquadro
        await type("\u{1b}", 53); await wait(1); nav.show(.healthOverview); await wait(1.5); await press("Tutti i miei dati"); await wait(1.2)
        check("tutti i miei dati: si chiude dalla cima", has("Chiudi")); await set("Cerca fra i tuoi dati", "inventato A"); await wait(0.8); snap("tutti-cerca")
        check("tutti i miei dati: misure, esami, documenti nella stessa vista", main?.attachedSheet == nil && elements().contains { $0.label == "Cerca fra i tuoi dati" } && has("Storico, ESAME inventato a") && has("Aggiorna, ESAME inventato a"))
        await press("Storico, ESAME inventato a"); await wait(1.5); snap("tutti-storico"); check("tutti i miei dati: «Storico» porta all'andamento", has("Chiudi, ESAME inventato a") && has("Non nel grafico: <5 mg/dL"))
        await type("\u{1b}", 53); await wait(1)
        #if WC_REFERTI
        await reports()
        #endif
        main?.setContentSize(NSSize(width: 1000, height: 900)); await wait(1); HealthSpot.shared.ask(.labs); await wait(1); snap("salute-esami-stretta"); main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1)
        try? FileManager.default.removeItem(at: extra)
    }

    #if WC_REFERTI
    private static func reports() async {
        check("referto: l'interruttore parte spento", !UserDefaults.standard.bool(forKey: LabRead.key))
        let r = LabRead.rows("| Esame | Valore | Unità | Data |\n|---|---|---|---|\n| Esame inventato A | 54 | mg/dL | |\n| Coperto | | | |\n| Ricerca inventata B | <0,5 | | 31/02/2026 |")
        check("referto: il vuoto resta vuoto, e una data impossibile pure", r.count == 3 && r[1].value.isEmpty && r[2].date.isEmpty && r.allSatisfy { $0.read != nil })
        check("referto: niente valori, niente righe", LabRead.rows("Nessun valore.").isEmpty)
        // Il giro intero con l'IA finta: il programma riceve il file e non scrive niente.
        AssistantPrograms.fakes = [.claude: fake]
        let ai = Assistant.shared, u = FileManager.default.temporaryDirectory.appendingPathComponent("referto.pdf"); try? PDFPageMaker.one("Referto inventato").write(to: u)
        allow(["health"]); ai.use(.claude); UserDefaults.standard.set(true, forKey: "assistant.checked.claude"); await ai.look()
        defer { AssistantPrograms.fakes = [:] }
        setenv("IA_FINTA", "referto", 1); setenv("IA_FINTA_LOG", journal.path, 1); try? FileManager.default.removeItem(at: journal)
        let n = core.get("labs.list").array.count; var over = false, wrong: AssistantTrouble?
        let one = AITurn(AssistantModels.remembered(.claude)) { over = true; wrong = $0 }
        one.send("Trascrivi", system: LabRead.prompt, tool: "system_ping", file: u, named: "referto.pdf", ai: ai, core: core)
        _ = await until { over }
        print("   referto: esito", wrong.map { "\($0)" } ?? "bene", "· testo", one.text.count, "· righe", LabRead.rows(one.text).count, "· registro", logged.count)
        check("referto: l'IA propone, e non è stato scritto niente", wrong == nil && LabRead.rows(one.text).count == 3 && core.get("labs.list").array.count == n && logged.contains { !$0["files"].array.isEmpty })
        try? FileManager.default.removeItem(at: u)
    }
    #endif
}

/// Gli esami che si seguono: `--desk-preferiti`. Nomi e valori inventati.
extension MacDeskCheck {
    static func labsPick() async {
        labsPure()
        let page = "health", all = HealthRecords.page(core), boards = DeskBoards.shared
        guard let tile = all.first(where: { $0.id == "esami" }) else { return check("preferiti: c'è il riquadro", false) }
        func open() async { nav.show(.todayDay); await wait(0.6); nav.show(.healthOverview); await wait(1.4) }
        func saved() -> [String] { core.get("labs.favorites.list").array.map { $0["key"].str } }
        func change(_ id: String, _ on: Bool) { let p = LabPick(core); p.write(p.change(id, on), core) }
        func high() -> CGFloat { DeskHeights.last["\(page)/esami"] ?? 0 }
        func said(_ s: String) -> Int { elements().filter { $0.label == s }.count }
        for r in core.get("labs.list").array { core.perform("labs.delete", ["id": r["id"].int ?? 0]) }
        boards.reset(page, all)
        let two = ["2026-05-12", "2026-11-24"], many = [("Conta inventata", "10^3/µL"), ("Proteina inventata", "%"), ("Proteina inventata", "g/dL"), ("Enzima inventato", "U/L"), ("Sale inventato", "mmol/L")]
        for (i, d) in two.enumerated() { core.perform("labs.save_many", ["date": d, "items": many.enumerated().map { n, x in ["name": x.0, "unit": x.1, "value_text": "\(20 + n * 7 + i)"] }]) }
        core.perform("labs.save", ["name": "Aminoacido inventato", "unit": "g/L", "value_text": "41", "date": two[0]])
        await tall(1900); await open(); snap("preferiti-nessuno")

        // MARK: Senza preferiti, poi il primo cambiamento
        let start = LabPick(core).chosen.map(\.id), before = high()
        check("senza preferiti: i primi quattro con più di un valore, e l'invito", saved().isEmpty && start.count == 4 && !start.contains("aminoacido inventato|g/l") && has("Scegli gli esami che vuoi seguire"))
        check("il riquadro apre sui grafici, senza «Chiudi»", LabPrefs.charts(core).wrappedValue && has("Un anno") && !has("Chiudi"))
        check("lo stesso esame in due unità si distingue", said("Proteina inventata, %") == 1 && said("Proteina inventata, g/dL") == 1)
        check("l'unità si legge con l'esponente", said("Conta inventata, 10³/µL") == 1 && !has("10^3"))
        change("aminoacido inventato|g/l", true); await wait(1); snap("preferiti-cinque")
        check("il primo cambiamento tiene i quattro iniziali, nell'ordine", saved() == start + ["aminoacido inventato|g/l"] && !has("Scegli gli esami che vuoi seguire"))
        check("con un valore solo: il valore, senza grafico", has("41 g/L")); check("un esame in più: il riquadro non si accorcia", before > 0 && high() >= before)
        change(start[0], false); await wait(); check("togliere ne toglie uno", saved() == Array(start.dropFirst()) + ["aminoacido inventato|g/l"])
        let turned = Array(saved().reversed()); LabPick(core).write(LabPick(core).sorted(turned), core); await wait(); check("l'ordine si cambia", saved() == turned)

        // MARK: Si ricorda
        LabPrefs.months(core).wrappedValue = 12; core.refresh(); await open()
        check("riaprendo la pagina restano scelta, ordine e periodo", LabPick(core).chosen.map(\.id) == turned && LabPrefs.months(core).wrappedValue == 12)
        LabPrefs.charts(core).wrappedValue = false; await wait(1); snap("preferiti-elenco")
        let out = LabPick(core).all.first { $0.id == start[0] }?.name ?? "-", listed = elements().contains { $0.label.hasPrefix("\(out), ") }
        check("elenco: parte dai preferiti, la stessa scelta", LabPrefs.order(core, fresh: false).wrappedValue == .picked && has("Aminoacido inventato, 41 g/L") && !listed)
        LabPrefs.order(core, fresh: false).wrappedValue = .name; await wait(1); snap("preferiti-elenco-nome"); check("elenco per nome: tutti", LabPick(core).all.allSatisfy { s in has("\(s.name), \(LabSeries.written(s.last))") })
        let kept = core.get("settings.all").dict.filter { $0.key.hasPrefix("labs.") }
        check("nelle preferenze solo periodo, vista e filtro", Set(kept.keys) == ["labs.months", "labs.view", "labs.filter"] && !"\(core.get("settings.all").dict)".lowercased().contains("inventat"))

        // MARK: Il nome apre l'andamento
        await press("Enzima inventato, ", exact: false); await wait(1.2); snap("preferiti-andamento"); check("dal nome si apre l'andamento di quell'esame", has("Chiudi, Enzima inventato"))
        await press("Preferiti"); await wait(0.8); snap("preferiti-esteso"); check("elenco esteso: filtro e stelle", has("Togli dai preferiti, Aminoacido inventato, g/L"))
        await press("Togli dai preferiti, Aminoacido inventato, g/L"); await wait(); check("la stella toglie", !saved().contains("aminoacido inventato|g/l"))
        await press("Per nome"); await press("Aggiungi ai preferiti, Aminoacido inventato, g/L"); await wait(); check("la stella aggiunge in fondo", saved().last == "aminoacido inventato|g/l")
        await type("\u{1b}", 53); await wait(1)
        LabPrefs.charts(core).wrappedValue = true; await wait(1); await press("Enzima inventato, U/L"); await wait(1.2); check("dal titolo di un grafico, lo stesso", has("Chiudi, Enzima inventato")); await type("\u{1b}", 53); await wait(1)

        // MARK: Rinomina, unione, eliminazione
        core.perform("labs.rename", ["name": "Enzima inventato", "unit": "U/L", "to": "Enzima nuovo inventato"]); await wait(0.6); check("rinominato: resta scelto", saved().contains("enzima nuovo inventato|u/l") && said("Enzima nuovo inventato, U/L") == 1)
        core.perform("labs.save", ["name": "Enzima bis inventato", "unit": "U/L", "value_text": "9", "date": two[0]]); change("enzima bis inventato|u/l", true); let n = saved().count
        core.perform("labs.rename", ["name": "Enzima bis inventato", "unit": "U/L", "to": "Enzima nuovo inventato"]); await wait(0.6); check("uniti: ne resta uno", saved().count == n - 1)
        let row = core.get("labs.list").array.first { $0["name"].str == "Aminoacido inventato" }?["id"].int ?? 0, order = saved()
        UndoCenter.shared.remove(core, "labs.delete", ["id": row], name: "prova"); await wait(1); check("tolto l'ultimo valore: sparisce senza errori", saved().count == order.count - 1 && core.failure == nil && !has("Aminoacido inventato"))
        UndoCenter.shared.undo(core); await wait(1); check("«Annulla» lo rimette al suo posto", saved() == order)

        // MARK: 0, 1, 4 e 30 preferiti, in ogni misura
        core.perform("labs.save_many", ["items": (1...30).flatMap { k in two.map { ["name": "Voce inventata \(k)", "unit": "U/L", "value_text": "\(10 + k)", "date": $0] } }])
        LabPrefs.months(core).wrappedValue = 0
        func only(_ k: Int) { for id in saved() { change(id, false) }; if k > 0 { core.perform("labs.favorites.save", ["on": true, "items": (1...k).map { ["name": "Voce inventata \($0)", "unit": "U/L"] }]) } }
        for span in tile.spans {
            boards.change(page, all) { $0.resize(tile, span) }
            let widths: [CGFloat] = span == .wide ? [1440, 1040] : [1440]
            for width in widths {
                var last: CGFloat = 0
                for k in [1, 4, 30, 0] {
                    only(k); await tall(1900, width: width); await wait(1); snap("preferiti-\(span.rawValue)-\(Int(width))-\(k)")
                    if k == 0 { check("\(span.rawValue) \(Int(width)): nessun preferito, quattro iniziali", LabPick(core).fresh && LabPick(core).chosen.count == 4 && has("Scegli gli esami che vuoi seguire")) }
                    else {
                        // In piccolo le righe sono quattro al più: da lì in poi il riquadro resta alto uguale.
                        let same = span == .small && k == 30
                        check("\(span.rawValue) \(Int(width)), \(k) preferiti: l'altezza segue", same ? high() == last : high() > last); last = high()
                    }
                    check("\(span.rawValue) \(Int(width)), \(k): «Tutti» solo se qualcuno non si vede", has(String(localized: "Tutti (\(30))")) == (k == 30))
                }
            }
        }
        only(30); boards.reset(page, all); await wait(1); await press(String(localized: "Tutti (\(30))")); await wait(1.4); snap("preferiti-tutti"); check("«Tutti» apre i grafici nell'elenco esteso", has("Esporta…") && has("Voce inventata 1, U/L") && !has("Cerca un esame"))
        await type("\u{1b}", 53); await wait(1)
    }

    /// Senza finestra: unità, scritture, disposizione.
    private static func labsPure() {
        let units = ["10^3/µL": "10³/µL", "10^6/µL": "10⁶/µL", "10^12/L": "10¹²/L", "10^-3 g": "10⁻³ g", "10^−6": "10⁻⁶", "x10^3/10^6": "x10³/10⁶", "g/dL": "g/dL", "%": "%", "": "", "a^b": "a^b", "10^": "10^", "10^-": "10^-"]
        for (raw, want) in units { check("unità: «\(raw)» si legge «\(want)»", LabUnit.shown(raw) == want) }
        func one(_ k: String, _ n: Int, _ last: String, text: Bool = false) -> LabSeries {
            var rows: [[String: Any]] = []
            for i in 0..<n {
                var r: [String: Any] = ["date": i == n - 1 ? last : "2025-01-0\(i + 1)", "value_text": text ? "negativo" : "5", "unit": "10^3/µL"]
                if !text { r["value"] = 5.0 }
                rows.append(r)
            }
            return LabSeries(J(["key": k, "name": k, "unit": "10^3/µL", "rows": rows] as [String: Any]))
        }
        let all = [one("a|", 2, "2026-01-01"), one("b|", 1, "2026-09-01"), one("c|", 2, "2026-03-01"), one("d|", 2, "2026-02-01"), one("e|", 3, "2026-05-01"), one("f|", 2, "2026-04-01"), one("g|", 4, "2026-08-01", text: true)]
        check("unità: il CSV e la serie tengono il testo salvato", all[0].unit == "10^3/µL" && LabExport.csv([all[0]]).contains("10^3/µL") && !LabExport.csv([all[0]]).contains("10³") && LabSeries.written(all[0].last) == "5 10³/µL")
        let p = LabPick(all, saved: []), mine = LabPick(all, saved: ["g|", "b|", "tolto|"])
        check("scelta: i quattro iniziali, dal più recente", p.fresh && p.chosen.map(\.id) == ["e|", "f|", "c|", "d|"])
        check("scelta: solo valori singoli, si vedono lo stesso", LabPick([all[1]], saved: []).chosen.map(\.id) == ["b|"])
        check("scelta: i preferiti nel loro ordine; uno senza valori non conta", !mine.fresh && mine.chosen.map(\.id) == ["g|", "b|"])
        check("scelta: il primo cambiamento è una scrittura sola", p.change("b|", true) == .save(["e|", "f|", "c|", "d|", "b|"], on: true) && p.change("f|", false) == .save(["e|", "c|", "d|"], on: true))
        check("scelta: spostando i quattro iniziali diventano preferiti in quell'ordine", p.moved("f|", -1) == .save(["f|", "e|", "c|", "d|"], on: true) && p.moved("e|", -1) == .none)
        check("scelta: poi si scrive solo ciò che cambia", mine.change("a|", true) == .save(["a|"], on: true) && mine.change("b|", false) == .save(["b|"], on: false) && mine.moved("g|", 1) == .order(["b|", "g|"]))
        check("stelle: accese solo per una scelta vera", !p.starred(all[4]) && mine.starred(all[1]) && !mine.starred(all[0]))
        let plans: [(width: CGFloat, count: Int, least: CGFloat, per: Int, shown: Int)] = [(880, 1, 280, 1, 1), (880, 4, 280, 2, 4), (880, 30, 280, 2, 6), (1348, 4, 280, 4, 4), (1348, 5, 280, 3, 5), (321, 30, 260, 1, 4)]
        for x in plans { let g = LabGrid.plan(x.width, x.count, least: x.least); check("grafici: \(x.count) in \(Int(x.width)) punti", g.per == x.per && g.shown == x.shown) }
    }
}
#endif
