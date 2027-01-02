#if DEBUG && os(macOS)
import SwiftUI
import AppKit
import PDFKit

/// Tanti documenti insieme: archivi ostili, doppioni, letture interrotte, valori letti male. Tutto inventato.
extension MacDeskCheck {
    private static var queue: DocQueue { .shared }
    private static func waiting(_ a: CraftArea) -> [J] { queue.list(a, core).filter { $0["state"].str != "done" } }

    /// Uno ZIP scritto a mano: nomi, dimensioni e attributi si possono falsare.
    private struct Item { var name: String, data: Data, says: Int? = nil, crc: UInt32? = nil, flags = 0, mode = 0o100644 }
    private static func zip(_ items: [Item]) -> Data {
        func n(_ v: Int, _ bytes: Int) -> [UInt8] { (0..<bytes).map { UInt8((v >> (8 * $0)) & 0xFF) } }
        var out = Data(), dir = Data()
        for i in items {
            let at = out.count, name = Array(i.name.utf8), crc = Int(i.crc ?? ZipReader.crc(i.data)), size = i.says ?? i.data.count
            let same: [UInt8] = n(20, 2) + n(i.flags, 2) + n(0, 2) + n(0, 4) + n(crc, 4) + n(i.data.count, 4) + n(size, 4) + n(name.count, 2) + n(0, 2)
            out.append(contentsOf: n(0x0403_4b50, 4) + same + name); out.append(i.data)
            dir.append(contentsOf: n(0x0201_4b50, 4) + n(0x031E, 2) + same + n(0, 2) + n(0, 2) + n(0, 2) + n(i.mode << 16, 4) + n(at, 4) + name)
        }
        let start = out.count; out.append(dir)
        out.append(contentsOf: n(0x0605_4b50, 4) + n(0, 4) + n(items.count, 2) + n(items.count, 2) + n(dir.count, 4) + n(start, 4) + n(0, 2))
        return out
    }

    /// La cartella dei documenti non si può scrivere: ogni file dello ZIP che resta fuori si dice.
    static func zipFailure() async {
        let fm = FileManager.default, zipped = fm.temporaryDirectory.appendingPathComponent("arrivo-negato.zip"), folder = DocQueue.folder(.health, core); defer { try? fm.removeItem(at: zipped) }
        try? zip([Item(name: "a.pdf", data: PDFPageMaker.one("Uno negato")), Item(name: "b.pdf", data: PDFPageMaker.one("Due negato"))]).write(to: zipped)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true); try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        queue.take([zipped], area: .health, core: core)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        check("zip che non si salva: niente entra a metà", waiting(.health).isEmpty)
        check("zip che non si salva: ogni file si dice", queue.refused.filter { $0.contains("a.pdf") || $0.contains("b.pdf") }.count == 2); print("   \(queue.refused)")
        queue.undo(.health, core)
        // Il disco che non risponde non è uno ZIP rovinato: la volta dopo si riprova.
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: zipped.path); let lost = queue.take([zipped], area: .health, core: core)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: zipped.path); check("zip che non si legge: resta da riprendere", lost == [zipped])
        try? Data([1, 2, 3]).write(to: zipped); check("zip rovinato: non si riprova", queue.take([zipped], area: .health, core: core).isEmpty); queue.undo(.health, core)
    }

    static func bulk() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arrivo-inventato", isDirectory: true)
        try? FileManager.default.removeItem(at: dir); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func file(_ n: String, _ d: Data) -> URL { let u = dir.appendingPathComponent(n); try? d.write(to: u); return u }
        func refused(_ d: Data) -> Bool { queue.take([file("prova.zip", d)], area: .health, core: core); return waiting(.health).isEmpty && !queue.refused.isEmpty }
        let page = { (s: String) in PDFPageMaker.one(s) }, folder = DocQueue.folder(.health, core)
        func kept() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).count }
        // I dati di prova fermano il controllo dei file: un'importazione degli stessi dati toglie quel blocco (come in `looseFiles`).
        if let d = try? core.call("system.export_all") { _ = try? core.run("system.import_all", d.dict) }
        LooseFiles.trialRoot = core.databaseURL.deletingLastPathComponent(); defer { LooseFiles.trialRoot = nil }
        FileKeeper.shared.released(core)
        let files = kept()

        // Le date: una sola, o niente.
        check("data: giorno, mese, anno", DocDate.iso("09/06/2026") == "2026-06-09" && DocDate.iso("9.6.26") == "2026-06-09" && DocDate.iso("2026-06-09") == "2026-06-09")
        check("data: impossibile o futura resta vuota", DocDate.iso("31/02/2026") == nil && DocDate.iso("09/06/2031") == nil && DocDate.iso("giugno") == nil)
        check("data: due diverse, non si sceglie", DocDate.find("Data prelievo 01/02/2026\nData prelievo 03/02/2026") == nil && DocDate.find("Data di nascita 01/02/1980 Data referto: 03/02/2026") == "2026-02-03")

        // Archivi ostili.
        check("zip: rotto", refused(Data([1, 2, 3]))); check("zip: con password", refused(zip([Item(name: "a.pdf", data: page("a"), flags: 1)])))
        check("zip: troppi file", refused(zip((0..<301).map { Item(name: "\($0).pdf", data: Data("%PDF".utf8)) }))); check("zip: dichiara troppo", refused(zip([Item(name: "a.pdf", data: page("a"), says: 900_000_000)])))
        check("zip: la dimensione non è vera", refused(zip([Item(name: "a.pdf", data: page("a"), says: 12)]))); check("zip: il contenuto è cambiato", refused(zip([Item(name: "a.pdf", data: page("a"), crc: 7)])))
        check("zip: un collegamento non è un file", refused(zip([Item(name: "a.pdf", data: Data("/etc/hosts".utf8), mode: 0o120777)]))); check("zip: un programma non entra", refused(zip([Item(name: "a.sh", data: Data("ls".utf8)), Item(name: "b.zip", data: Data("PK".utf8))])))
        check("zip: di quelli rifiutati non resta niente", kept() == files)
        queue.take([file("fuori.zip", zip([Item(name: "../../../fuori.pdf", data: page("Uno inventato")), Item(name: "/etc/due.pdf", data: page("Due inventato")), Item(name: "tre.pdf", data: page("Tre"), crc: 1), Item(name: "finto.pdf", data: Data("ciao".utf8))]))], area: .health, core: core)
        check("zip: i percorsi non contano, i buoni entrano e i rotti si dicono", waiting(.health).map { $0["title"].str }.sorted() == ["due", "fuori"] && queue.refused.count == 2 && kept() == files + 2 && !FileManager.default.fileExists(atPath: dir.deletingLastPathComponent().appendingPathComponent("fuori.pdf").path))
        queue.take([file("copia.pdf", page("Uno inventato"))], area: .health, core: core)
        let twins = waiting(.health).count
        queue.take([dir.appendingPathComponent("copia.pdf")], area: .health, core: core)
        check("doppioni: lo stesso contenuto non entra due volte, e si dice qual è", waiting(.health).count == twins && queue.refused.count == 1)
        queue.undo(.health, core); check("annulla: tutto il blocco esce, e gli originali restano", waiting(.health).isEmpty && kept() == files && FileManager.default.fileExists(atPath: dir.appendingPathComponent("copia.pdf").path))

        await area()
        #if WC_REFERTI
        await exams(file, page)
        #endif
    }

    /// Allenamento: due schede di prima, riordinate insieme.
    private static func area() async {
        let ai = Assistant.shared, dir = FileManager.default.temporaryDirectory
        let a = dir.appendingPathComponent("scheda-uno.csv"), b = dir.appendingPathComponent("scheda_due.csv"); try? Data("Panca;3".utf8).write(to: a); try? Data("Squat;4".utf8).write(to: b)
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b); AssistantPrograms.fakes = [:] }
        AssistantPrograms.fakes = [.claude: fake]; allow(["training", "nutrition"]); ai.use(.claude); UserDefaults.standard.set(true, forKey: "assistant.checked.claude"); await ai.look()
        nav.show(.trainDocs); await wait(1); await press("Importa tanti documenti insieme"); await wait(1); snap("importa-vuoto"); check("importa: si apre nella pagina e dice che cosa fare", main?.attachedSheet == nil && has("Trascina qui i tuoi documenti"))
        // Una data scritta a metà in quello aperto: gli altri entrano, lui resta da controllare.
        queue.take([a, b], area: .training, core: core); await wait(1); let half = waiting(.training).last?["id"].int ?? 0; queue.halfway = half; await wait(0.6)
        await press("Aggiungi 1 documento così com’è"); await wait(1)
        check("importa: con la data a metà il documento aperto non entra con gli altri", waiting(.training).compactMap { $0["id"].int } == [half] && core.get("docs.list", ["area": "training"]).array.count == 1)
        queue.halfway = nil; queue.undo(.training, core); await wait(1)
        queue.take([a, b], area: .training, core: core); await wait(1); snap("importa-in-attesa")
        let active = core.get("training.programs.list").array.first { $0["active"].bool }?.id
        setenv("IA_FINTA", "scheda", 1); await press("Riordina con la tua IA"); _ = await until { queue.reading == nil && waiting(.training).allSatisfy { $0["state"].str == "ready" } }; await wait(1); snap("importa-da-controllare"); await openOne()
        check("importa: tutti letti, l'avviso è in cima", waiting(.training).count == 2 && has(String(DocNotice.text.prefix(30))) && core.get("docs.list", ["area": "training"]).array.isEmpty)
        check("importa: nessun «Conferma tutti»", !elements().contains { $0.label.lowercased().contains("tutti") && $0.label.lowercased().contains("conferm") })
        check("importa: ciò che non si legge è in evidenza, con il suo posto", has(DocNotice.unread(1)) && has("Giorno A · Squat · \(L10n.s("Carico").lowercased()): \(L10n.s("non si legge"))"))
        check("importa: il testo è impaginato, senza segni grezzi", !elements().contains { $0.label.contains("|---") || $0.label.contains("| Giorno A") || $0.label.contains(DocTidy.unread) })
        await press("Modifica il testo"); await wait(0.6); snap("importa-modifica-testo"); check("importa: il testo grezzo compare solo in «Modifica»", has("Testo riordinato") && has("Fine")); await press("Fine"); await wait(0.6)
        await press(DocNotice.confirm); await wait(1); check("importa: uno alla volta", core.get("docs.list", ["area": "training"]).array.count == 1 && waiting(.training).count == 1)
        await press("Chiudi"); await wait(1); snap("importa-in-sospeso"); check("importa: uscendo a metà si riprende", has("Hai 1 documento in attesa.")); await press("Riprendi l’importazione"); await wait(1); await openOne()
        await press(DocNotice.confirm); await wait(1); snap("importa-finito"); check("importa: alla fine dice quanti", core.get("docs.list", ["area": "training"]).array.count == 2 && has(String(localized: "\(2) documenti aggiunti")))
        check("importa: nessuna scheda è cambiata", core.get("training.programs.list").array.first { $0["active"].bool }?.id == active)
        await press("Annulla importazione…"); await wait(1); snap("importa-annulla"); await pressAlert("Annulla importazione"); await wait(1)
        check("importa: annullata, non resta niente", core.get("docs.list", ["area": "training"]).array.isEmpty && waiting(.training).isEmpty)
        await revoked(a, b, ai); _ = await until(5) { has("Chiudi") }; await press("Chiudi"); await wait()
    }
    /// Chi toglie il permesso o il programma a metà: il documento dopo non parte, e nemmeno quelli aggiunti nel frattempo.
    private static func revoked(_ a: URL, _ b: URL, _ ai: Assistant) async {
        let c = a.deletingLastPathComponent().appendingPathComponent("scheda-tre.csv"); try? Data("Stacco;5".utf8).write(to: c); defer { try? FileManager.default.removeItem(at: c) }
        func sent() -> Int { logged.filter { $0["prompt"].string != nil }.count }
        func start(_ how: String = "lenta") async {
            queue.undo(.training, core); allow(["training", "nutrition"]); ai.use(.claude); await ai.look(); queue.take([a, b], area: .training, core: core); await wait(0.6)
            try? FileManager.default.removeItem(at: journal); setenv("IA_FINTA", how, 1); setenv("IA_FINTA_LOG", journal.path, 1)
            queue.read(.training, ai: ai, core: core); _ = await until { sent() == 1 }
        }
        let ways: [(String, () -> Void)] = [
            ("«Non usarla più qui»", { ai.use(nil) }),
            ("l'altro programma", { AssistantPrograms.fakes = [.claude: fake, .chatgpt: fake]; ai.use(.chatgpt) }),
            ("il permesso tolto", { AIPermits(core: core).turnOff("training", .read) }),
            ("il collegamento spento da fuori", { core.perform("settings.set_many", ["values": ["mcp.enabled": "false"]]) })]
        for (name, way) in ways {
            await start(); way(); _ = await until(9) { queue.reading == nil }; await wait(5)
            check("coda, \(name): il secondo documento non parte", sent() == 1 && queue.reading == nil && waiting(.training).filter { $0["state"].str == "new" }.count >= 1)
        }
        AssistantPrograms.fakes = [.claude: fake]
        await start(); queue.take([c], area: .training, core: core); _ = await until(20) { queue.reading == nil }; await wait(1)
        check("coda: un file aggiunto dopo l'avvio aspetta", sent() == 2 && waiting(.training).filter { $0["state"].str == "new" }.map { $0["title"].str } == ["scheda-tre"])
        // Il numero di un documento tolto passa a quello aggiunto dopo: non è quello che la persona ha scelto di far leggere.
        await start(); let gone = waiting(.training).first { $0["state"].str == "new" }?["id"].int ?? 0
        queue.drop(gone, .training, core); queue.take([c], area: .training, core: core)
        let reused = waiting(.training).contains { $0["id"].int == gone && $0["title"].str == "scheda-tre" }
        _ = await until(20) { queue.reading == nil }; await wait(1)
        check("coda: un documento nuovo con il numero di uno tolto non parte da solo", reused && sent() == 1 && waiting(.training).contains { $0["title"].str == "scheda-tre" && $0["state"].str == "new" })

        // Rileggere un documento già letto e fermarsi: la lettura di prima resta da controllare, non diventa «così com'è».
        queue.undo(.training, core); queue.take([a], area: .training, core: core); setenv("IA_FINTA", "scheda", 1); queue.read(.training, ai: ai, core: core); _ = await until { queue.reading == nil }
        func one() -> J { waiting(.training).first ?? J(nil) }
        let text = one()["text"].str, id = one()["id"].int ?? 0
        setenv("IA_FINTA", "lenta", 1); queue.read(.training, ai: ai, core: core, only: id); _ = await until { queue.reading != nil }; queue.stop(); _ = await until { queue.reading == nil }
        check("coda: fermata una rilettura, quella di prima resta da controllare", !text.isEmpty && one()["state"].str == "ready" && one()["text"].str == text)
        setenv("IA_FINTA", "limite", 1); queue.read(.training, ai: ai, core: core, only: id); await wait(0.5); _ = await until { queue.reading == nil }
        check("coda: non riuscita una rilettura, quella di prima resta da controllare", one()["state"].str == "ready" && one()["text"].str == text)
        // Una correzione che non si salva: «Ho controllato» non deve far entrare ciò che c'era prima.
        core.perform("labs.queue.set", ["id": id, "state": "ready", "text": text, "read_by": "Claude", "trouble": NSNull()]); core.refresh(); await wait(1); await openOne()
        fault("CREATE TRIGGER guasto BEFORE UPDATE OF title ON doc_queue BEGIN SELECT RAISE(ABORT, 'guasto inventato'); END;")
        await press(DocNotice.confirm); await wait(1)
        check("importa: se la correzione non si salva il documento non entra", core.get("docs.list", ["area": "training"]).array.isEmpty && waiting(.training).count == 1)
        fault("DROP TRIGGER guasto;"); core.failure = nil; await wait(0.6)

        // La cartella guardata: un file che non si è riusciti a copiare torna al giro dopo.
        queue.undo(.training, core); let fm = FileManager.default, watched = fm.temporaryDirectory.appendingPathComponent("guardata-inventata", isDirectory: true), dir = DocQueue.folder(.training, core)
        try? fm.createDirectory(at: watched, withIntermediateDirectories: true); try? fm.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? fm.removeItem(at: watched); DocFolder.set(nil, .training) }
        try? Data("Trazioni;3".utf8).write(to: watched.appendingPathComponent("in-cartella.csv")); DocFolder.set(watched, .training)
        func reopen() async { await press("Chiudi"); await wait(1); await press("Importa tanti documenti insieme"); await wait(1) }
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path); await reopen(); let none = waiting(.training).isEmpty
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path); await reopen()
        check("cartella guardata: ciò che non era entrato torna al giro dopo", none && waiting(.training).map { $0["title"].str } == ["in-cartella"])
        queue.undo(.training, core); await reopen(); check("cartella guardata: ciò che è già entrato non torna", waiting(.training).isEmpty)
        queue.undo(.training, core); allow(["training", "nutrition"]); ai.use(.claude); await ai.look()
    }
    /// Nella finestra stretta prima si vede l'elenco: il documento si apre dalla sua riga, come farebbe la persona.
    private static func openOne() async {
        guard !has(DocNotice.confirm), let row = elements().first(where: { $0.label.hasSuffix(L10n.s("Da controllare")) }) else { return }
        await press(row.label); await wait(1); snap("importa-stretta-documento")
    }
    private static func pressAlert(_ s: String) async { if let w = main?.attachedSheet, let b = w.contentView.flatMap({ find($0, s) ?? find($0, L10n.s(s)) }) { b.performClick(nil) } else { check("trovo l'avviso «\(s)»", false) }; await wait() }
    private static func find(_ v: NSView, _ s: String) -> NSButton? { (v as? NSButton)?.title == s ? v as? NSButton : v.subviews.lazy.compactMap { find($0, s) }.first }

    #if WC_REFERTI
    /// Salute: un valore letto male apposta, uno illeggibile, uscita a metà, PDF con valori da controllare.
    private static func exams(_ file: (String, Data) -> URL, _ page: (String) -> Data) async {
        let ai = Assistant.shared; AssistantPrograms.fakes = [.claude: fake]; defer { AssistantPrograms.fakes = [:]; unsetenv("IA_FINTA"); UserDefaults.standard.removeObject(forKey: LabRead.key) }
        for r in core.get("labs.list").array { core.perform("labs.delete", ["id": r["id"].int ?? 0]) }
        allow(["health"]); ai.use(.claude); await ai.look(); UserDefaults.standard.set(true, forKey: LabRead.key)
        nav.show(.healthOverview); await wait(1); await press("Cerca un documento"); await wait(1.2); await press("Importa tanti documenti insieme"); await wait(1.2)
        // Quattro referti con date diverse: è il giro che si vede nelle immagini, dal documento all'andamento.
        let sheets = [("marzo", "10/03/2026", "45"), ("giugno", "09/06/2026", "52"), ("settembre", "08/09/2026", "49"), ("novembre", "24/11/2026", "47")].map { m, day, v in
            file("Referto_\(m).pdf", page("REFERTO INVENTATO\n\nLaboratorio Inventato\nData prelievo \(day)\n\nEsame inventato A          \(v) mg/dL\n\nCoperto                    ███████\n\nRicerca inventata B        <0,5"))
        }
        queue.take(sheets, area: .health, core: core); await wait(1); snap("referti-in-attesa")
        setenv("IA_FINTA", "lenta", 1); await press("Riordina con la tua IA"); _ = await until { queue.reading != nil }; await press("Ferma"); _ = await until { queue.reading == nil }; await wait()
        check("referti: fermato, tornano in attesa", waiting(.health).allSatisfy { $0["state"].str == "new" })
        setenv("IA_FINTA", "referto", 1); await press("Riordina con la tua IA"); _ = await until { queue.reading == nil && waiting(.health).allSatisfy { $0["state"].str == "ready" } }; await wait(1); snap("referti-da-controllare")
        check("referti: stesso nome, si distinguono dalla data letta", ["2026-03-10", "2026-06-09", "2026-09-08", "2026-11-24"].allSatisfy { d in elements().contains { $0.label.contains("\(HealthFmt.short(d)) · ") } })
        await openOne()
        // A finestra stretta l'originale e i valori si alternano con un selettore: si aprono tutti e due.
        let values = has("\(L10n.s("Valore")), Esame inventato A"), narrow = pdfs().isEmpty
        if narrow { await press("Originale"); await wait(1); snap("referti-stretta-originale") }
        check("referti: si vedono l'originale e i valori", values && pdfs().contains { $0.document?.string?.contains("Esame inventato A") == true && !$0.visiblePages.isEmpty })
        if narrow { await press("Da controllare"); await wait(1); check("referti: dall'originale si torna ai valori", has("\(L10n.s("Valore")), Esame inventato A")) }
        check("referti: letti, ma niente negli esami, nel grafico e nel PDF", waiting(.health).count == 4 && core.get("labs.list").array.isEmpty && LabSeries.all(core).isEmpty && LabExport.csv(LabSeries.all(core)).components(separatedBy: "\r\n").count == 2)
        check("referti: l'avviso è quello approvato", has(String(DocNotice.values.prefix(40)))); check("referti: la cella illeggibile è vuota e si vede", has("Coperto") && waiting(.health)[0]["items"].array.contains { $0["name"].str == "Coperto" && $0["value_text"].str.isEmpty })
        // 54 è letto male: sull'originale c'è 45. Si corregge, poi si esce e si riprende.
        await set("\(L10n.s("Valore")), Esame inventato A", "45"); await wait(); await press("Chiudi"); await wait(1.2); snap("referti-in-sospeso"); check("referti: chi esce a metà lo vede dalla pagina Salute", has(String(localized: "Hai \(4) documenti in attesa."))); await press("Riprendi l’importazione"); await wait(1); await openOne()
        check("referti: uscendo a metà la correzione resta", waiting(.health).contains { $0["items"].array.contains { $0["value_text"].str == "45" } }); snap("referti-ripresi")
        await press(DocNotice.confirm); await wait(1)
        let one = core.get("labs.list").array
        check("referti: dopo «Ho controllato» entrano i suoi valori e basta", one.count == 2 && one.contains { $0["value_text"].str == "45" && $0["corrected"].int == 1 && !$0["checked_at"].str.isEmpty } && !one.contains { $0["name"].str == "Coperto" } && waiting(.health).count == 3)
        if let r = one.first(where: { $0["value_text"].str == "45" }) { check("referti: il segno discreto dice chi ha letto e chi ha corretto", LabValues.origin(r) == DocNotice.checked(HealthFmt.short(CoreStore.dayFormatter.string(from: Date())), corrected: true)) }
        if let d = LabExport.pdf(LabSeries.all(core), who: "", period: nil, originals: [], today: core.today), let p = PDFDocument(data: d)?.string { check("referti: nel PDF solo ciò che è controllato", p.contains("45") && !p.contains("54 mg") && !p.contains("Coperto")) } else { check("referti: il PDF si crea", false) }
        for _ in 0..<3 { await press(DocNotice.confirm); await wait(1) }; snap("referti-finiti"); check("referti: tutti controllati, e il conto è quello dell'archivio", waiting(.health).isEmpty && core.get("labs.list").array.count == 8 && has(String(localized: "\(8) valori sono negli esami del sangue.")))
        await press("Fatto"); await wait(1.5); HealthSpot.shared.ask(.labs); await wait(1); await press("Andamento ed esportazione"); await wait(1.2); await press("\(L10n.s("Andamento")), Esame inventato A"); await wait(1.2); snap("referti-andamento")
        check("referti: l'andamento ha i quattro valori controllati, ognuno alla sua data", LabSeries.all(core).first { $0.name == "Esame inventato A" }?.rows.map { "\($0["date"].str) \($0["value_text"].str)" }.sorted() == ["2026-03-10 45", "2026-06-09 52", "2026-09-08 49", "2026-11-24 47"])
        await type("\u{1b}", 53); await wait(1); await type("\u{1b}", 53); await wait(1)
        await doubtful(file, page)
    }
    /// Un numero che può voler dire due cose: si chiede, niente è già scelto, e senza risposta resta fuori dal grafico.
    private static func doubtful(_ file: (String, Data) -> URL, _ page: (String) -> Data) async {
        let r = LabAsk.readings
        check("dubbio: le due letture", r("250.000") == (String(localized: "\("250") mila"), String(localized: "\("250") virgola \("0")")) && r("< 1,105") == ("<1105", String(localized: "\("<1") virgola \("105")")) && r("1.000").thousands == "1000")
        check("dubbio: in tutte e due le lingue, con un segno solo e tre cifre", ["250.000", "250,000", "1.105", "<1,105"].allSatisfy(LabAsk.doubtful) && !["0.105", "0,105", "13,2", "1.234,5", "1.234.567", "1105", "negativo", "12.50"].contains(where: LabAsk.doubtful))
        let three = [("Conta inventata E", "250.000", "/uL"), ("Esame inventato F", "1,105", "g/L"), ("Esame inventato G", "1.250", "U/L")]
        queue.take([file("Referto_dubbio.pdf", page("REFERTO INVENTATO\n\nLaboratorio Inventato\nData prelievo 01/12/2026\n\n" + three.map { "\($0.0)          \($0.1) \($0.2)" }.joined(separator: "\n\n")))], area: .health, core: core)
        guard let id = waiting(.health).first?["id"].int else { return check("dubbio: il documento entra", false) }
        core.perform("labs.queue.set", ["id": id, "state": "ready", "read_by": "Claude", "date": "2026-12-01", "items": three.map { ["name": $0.0, "value_text": $0.1, "unit": $0.2, "read": ["name": $0.0, "value_text": $0.1, "unit": $0.2]] }])
        nav.show(.healthOverview); await wait(1); await press("Riprendi l’importazione"); await wait(1.5); await openOne(); snap("referti-dubbio")
        let mila = "Conta inventata E, \(r("250.000").thousands)", point = "Esame inventato F, \(r("1,105").decimals)"
        func on(_ s: String) -> Bool { elements().first { $0.label == s }?.node.isAccessibilitySelected() == true }
        func items() -> [J] { waiting(.health).first?["items"].array ?? [] }
        check("dubbio: si chiede per ognuno dei tre, e niente è già scelto", elements().filter { l in three.contains { l.label.hasPrefix($0.0 + ", ") } && !l.label.contains("Togli") }.count == 6 && !on(mila) && !on(point) && items().allSatisfy { $0["as"].isNull })
        check("dubbio: si dice che cosa succede senza risposta", has(L10n.s("Se non scegli, il valore resta com’è scritto e fuori dal grafico.")))
        await press(mila); await press(point); await wait(); snap("referti-dubbio-scelto")
        check("dubbio: la scelta si vede e si tiene subito", on(mila) && on(point) && items().map { $0["as"].str } == ["thousands", "decimals", ""])
        await press(mila); await wait(); check("dubbio: un secondo tocco la toglie", !on(mila) && items().first?["as"].isNull == true); await press(mila); await wait()
        await press(DocNotice.confirm); await wait(1)
        let all = LabSeries.all(core); func s(_ n: String) -> LabSeries? { all.first { $0.name == n } }
        check("dubbio: «Ho controllato» resta possibile senza rispondere a tutto", waiting(.health).isEmpty && s("Esame inventato G")?.last["value_text"].str == "1.250")
        check("dubbio: nel grafico entra il numero scelto", s("Conta inventata E")?.points.map(\.value) == [250_000] && s("Esame inventato F")?.points.map(\.value) == [1.105])
        check("dubbio: senza risposta resta il testo, fuori dal grafico", s("Esame inventato G")?.points.isEmpty == true && s("Esame inventato G")?.last["value"].isNull == true)
        check("dubbio: rispondere non è una correzione", three.allSatisfy { s($0.0)?.last["corrected"].int == 0 })
        if let row = s("Esame inventato G")?.last["id"].int {
            core.perform("labs.save", ["id": row, "as": "decimals"]); check("dubbio: si può rispondere anche dopo", LabSeries.all(core).first { $0.name == "Esame inventato G" }?.points.map(\.value) == [1.25])
        }
        await press("Fatto"); await wait(1)
        // Un secondo referto con gli stessi testi: due numeri uguali non entrano due volte e si dice, quello letto nell'altro modo resta col suo documento.
        queue.take([file("Referto_ripetuto.pdf", page("REFERTO INVENTATO\n\nCopia inventata\nData prelievo 01/12/2026"))], area: .health, core: core)
        guard let two = waiting(.health).first?["id"].int else { return check("doppioni: il secondo referto entra", false) }
        let how = ["thousands", "thousands", "decimals"]
        core.perform("labs.queue.set", ["id": two, "state": "ready", "read_by": "Claude", "date": "2026-12-01", "items": Swift.zip(three, how).map { ["name": $0.0, "value_text": $0.1, "unit": $0.2, "as": $1, "read": ["name": $0.0, "value_text": $0.1, "unit": $0.2]] }])
        nav.show(.healthOverview); await wait(1); await press("Riprendi l’importazione"); await wait(1.5); await openOne(); await press(DocNotice.confirm); await wait(1); snap("referti-ripetuti")
        let f = core.get("labs.list").array.filter { $0["name"].str == "Esame inventato F" }
        check("doppioni: stesso testo e numero diverso, restano tutti e due col loro documento", Set(f.compactMap { $0["value"].double }) == [1.105, 1105] && Set(f.compactMap { $0["document_id"].int }).count == 2)
        check("doppioni: alla fine si dice quanti c'erano già", has(String(localized: "\(2) valori erano già registrati: non sono stati scritti due volte.")) && has(L10n.s("1 valore è negli esami del sangue.")))
        await press("Fatto"); await wait(1)
    }
    #endif
}
#endif
