#if DEBUG && os(macOS)
import SwiftUI
import PDFKit
import ImageIO
import UserNotifications

/// Ciò che non deve bloccare la finestra, restare vivo, uscire di nascosto o sparire senza dirlo. Tutto inventato.
extension MacDeskCheck {
    static func robust() async {
        export(); pictures(); sameName(); together(); drafts(); stopwatch(); minutes(); recording()
        await unwritable()
        await programs()
    }

    // MARK: Il titolo di un documento non sceglie quale file si tocca

    private static func export() {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("vittima-inventata", isDirectory: true); defer { try? fm.removeItem(at: dir) }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let mine = dir.appendingPathComponent("prova.pdf"), was = Data("un altro file inventato".utf8); try? was.write(to: mine)
        let out = HealthPDF.render(Text(verbatim: "Inventato"), name: "vittima-inventata/prova.pdf")
        check("riepilogo: un titolo con un percorso non tocca altri file", (try? Data(contentsOf: mine)) == was)
        check("riepilogo: il PDF si crea lo stesso", out.flatMap { PDFDocument(url: $0) } != nil && out != mine)
        let again = HealthPDF.render(Text(verbatim: "Secondo"), name: "Riepilogo.pdf"), first = HealthPDF.render(Text(verbatim: "Terzo"), name: "Riepilogo.pdf")
        check("riepilogo: due insieme non si sovrascrivono", again != first && again.flatMap { PDFDocument(url: $0)?.string }?.contains("Secondo") == true)
    }

    // MARK: Le immagini che non si riescono a ripulire

    private static func pictures() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("immagini-inventate", isDirectory: true); defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, img = ctx.makeImage()!
        let place = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 7.5, kCGImagePropertyGPSLongitudeRef: "E"], kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Telefono inventato"]] as CFDictionary
        func file(_ name: String, _ type: String, _ pages: [Bool]) -> URL {
            let u = dir.appendingPathComponent(name)
            let d = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, pages.count, nil)!
            pages.forEach { CGImageDestinationAddImage(d, img, $0 ? place : nil) }
            CGImageDestinationFinalize(d); return u
        }
        func safe(_ u: URL) -> Bool { let out = ImageClean.shareable(u); return (try? Data(contentsOf: out)).map(clean) == true || ImageClean.tells(out) }
        /// Letto da qui, senza passare dal codice da provare.
        func clean(_ d: Data) -> Bool {
            guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return false }
            return (0..<CGImageSourceGetCount(s)).allSatisfy { let p = CGImageSourceCopyPropertiesAtIndex(s, $0, nil) as? [CFString: Any]; return p?[kCGImagePropertyGPSDictionary] == nil && (p?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil }
        }
        let first = file("prima.tiff", "public.tiff", [true, false]), second = file("seconda.tiff", "public.tiff", [false, true]), one = file("una.jpg", "public.jpeg", [true]), none = file("pulita.tiff", "public.tiff", [false, false])
        check("immagini: la prova ha davvero la posizione", [first, second, one].allSatisfy { !clean((try? Data(contentsOf: $0)) ?? Data()) } && clean((try? Data(contentsOf: none)) ?? Data()))
        check("immagini: più pagine, posizione nella prima: si chiede", safe(first))
        check("immagini: più pagine, posizione nella seconda: si chiede", safe(second))
        check("immagini: una sola, si ripulisce", clean((try? Data(contentsOf: ImageClean.shareable(one))) ?? Data()))
        check("immagini: già pulita, o un PDF, non si chiede", !ImageClean.tells(ImageClean.shareable(one)) && !ImageClean.tells(none) && HealthPDF.render(Text(verbatim: "Inventato"), name: "a.pdf").map { !ImageClean.tells($0) } == true)
    }

    // MARK: Un file con lo stesso nome e un altro contenuto

    private static func sameName() {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("nomi-inventati", isDirectory: true); defer { try? fm.removeItem(at: dir) }
        func put(_ root: String, _ name: String, _ text: String) { let u = dir.appendingPathComponent(root).appendingPathComponent("Salute/Documenti"); try? fm.createDirectory(at: u, withIntermediateDirectories: true); try? PDFPageMaker.one(text).write(to: u.appendingPathComponent(name)) }
        put("copia", "a.pdf", "Referto A inventato"); put("copia", "b.pdf", "Referto B inventato"); put("qui", "a.pdf", "Un altro inventato")
        let here = dir.appendingPathComponent("qui"), from = dir.appendingPathComponent("copia"), all: Set<String> = ["Salute/Documenti/a.pdf", "Salute/Documenti/b.pdf"]
        func text(_ n: String) -> String { PDFDocument(url: here.appendingPathComponent("Salute/Documenti/\(n)"))?.string ?? "" }
        var said = ""; do { try DataFiles.restore(from: from, to: here, only: all) } catch { said = error.localizedDescription }
        check("stesso nome, altro contenuto: si dice", !said.isEmpty); print("   \(said)")
        check("stesso nome, altro contenuto: non si sostituisce, e gli altri entrano", text("a.pdf").contains("Un altro") && text("b.pdf").contains("Referto B"))
        try? fm.removeItem(at: here.appendingPathComponent("Salute/Documenti/a.pdf")); _ = try? DataFiles.restore(from: from, to: here, only: all)
        said = ""; do { try DataFiles.restore(from: from, to: here, only: all) } catch { said = error.localizedDescription }
        check("stesso nome, stesso contenuto: nessun avviso", said.isEmpty && text("a.pdf").contains("Referto A"))
    }

    // MARK: Dati e documenti entrano insieme, o non entra niente

    private static func together() {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("insieme-inventati", isDirectory: true); defer { try? fm.removeItem(at: dir) }
        guard let copy = try? core.call("system.export_all"), let data = try? JSONSerialization.data(withJSONObject: copy.dict) else { return check("importazione: copia di prova", false) }
        defer { do { try MoreData.importAll(core, data: data) } catch { check("importazione: si torna ai dati di prova", false) } }
        let pack = dir.appendingPathComponent("pacco"), here = dir.appendingPathComponent("qui"), docs = "Salute/Documenti"
        func put(_ root: URL, _ name: String, _ text: String) { let u = root.appendingPathComponent(docs); try? fm.createDirectory(at: u, withIntermediateDirectories: true); try? PDFPageMaker.one(text).write(to: u.appendingPathComponent(name)) }
        func text(_ n: String) -> String { PDFDocument(url: here.appendingPathComponent("\(docs)/\(n)"))?.string ?? "" }
        func files() -> [String] { DataFiles.attachments(in: here).map(\.name).sorted() }
        core.perform("health.documents.save", ["title": "Referto inventato", "date": core.today, "kind": "Referto", "file_path": "a.pdf", "file_type": "pdf"])
        core.perform("health.documents.save", ["title": "Assente inventato", "date": core.today, "kind": "Referto", "file_path": "b.pdf", "file_type": "pdf"])
        guard let full = try? core.call("system.export_all").dict, DataFiles.named(full)["\(docs)/a.pdf"] == "Referto inventato" else { return check("importazione: i dati nominano il documento", false) }
        put(pack, "a.pdf", "Nuovo inventato"); put(here, "a.pdf", "Di prima inventato")
        var broken = full; broken["tables"] = ["documents": [["title": "rotto", "file_path": "a.pdf", "colonna_inventata": 1]]] as [String: Any]
        var stopped = false; do { _ = try MoreData.importAll(core, broken, from: pack, root: here) } catch { stopped = true; print("   \(error.localizedDescription)") }
        check("importazione: se i dati non entrano, i documenti appena messi vanno via", stopped && files() == ["a.pdf"] && text("a.pdf").contains("Di prima"))
        // Un documento che non si copia: i dati di adesso restano.
        core.perform("health.documents.save", ["title": "Scritto dopo", "date": core.today, "kind": "Referto"])
        let shut = dir.appendingPathComponent("chiusa"); try? Data("un file al posto della cartella".utf8).write(to: shut)
        stopped = false; do { _ = try MoreData.importAll(core, full, from: pack, root: shut) } catch { stopped = true }
        check("importazione: se un documento non si copia, i dati non cambiano", stopped && core.get("health.documents.list").array.contains { $0["title"].str == "Scritto dopo" })
        do {
            let missing = try MoreData.importAll(core, full, from: pack, root: here)
            let now = core.get("health.documents.list").array.first { $0["title"].str == "Referto inventato" }?["file_path"].str ?? ""
            check("importazione: stesso nome, altro contenuto: la voce apre il suo", now != "a.pdf" && text(now).contains("Nuovo") && text("a.pdf").contains("Di prima"))
            check("importazione: dice quale file manca", missing.contains("Assente inventato") && !missing.contains("Referto inventato") && MoreData.imported(missing).contains("Assente inventato"))
            // Manca nella cartella, e qui quel nome è di un'altra voce: non la apre. Se invece è la stessa voce, tiene il suo.
            put(here, "b.pdf", "Di un'altra voce"); let again = try MoreData.importAll(core, full, from: pack, root: here)
            func path(_ t: String) -> String { core.get("health.documents.list").array.first { $0["title"].str == t }?["file_path"].str ?? "" }
            check("importazione: la stessa voce tiene il file che ha già qui", path("Assente inventato") == "b.pdf" && !again.contains("Assente inventato"))
            var other = full, tables = other["tables"] as? [String: Any] ?? [:], rows = tables["documents"] as? [[String: Any]] ?? []
            for i in rows.indices where rows[i]["file_path"] as? String == "b.pdf" { rows[i]["title"] = "Diverso inventato" }
            tables["documents"] = rows; other["tables"] = tables
            let lost = try MoreData.importAll(core, other, from: pack, root: here), free = path("Diverso inventato")
            check("importazione: un documento che manca non apre quello di un'altra voce", lost.contains("Diverso inventato") && free != "b.pdf" && free.hasSuffix(".pdf") && !files().contains(free) && text("b.pdf").contains("altra voce"))
            // Un nome dato dall'app è di un file solo: con un altro titolo è lo stesso documento, rinominato qui.
            let id = UUID().uuidString + ".pdf"; put(here, id, "Rinominato qui")
            rows = tables["documents"] as? [[String: Any]] ?? []; for i in rows.indices where rows[i]["file_path"] as? String == "b.pdf" { rows[i]["file_path"] = id }
            tables["documents"] = rows; other["tables"] = tables; let same = try MoreData.importAll(core, other, from: pack, root: here)
            check("importazione: un documento rinominato qui tiene il suo file", path("Diverso inventato") == id && !same.contains("Diverso inventato") && text(id).contains("Rinominato"))
            // Windows 1.0.0 scrive le 32 cifre senza trattini.
            let bare = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() + ".pdf"; put(here, bare, "Da Windows")
            for i in rows.indices where rows[i]["file_path"] as? String == id { rows[i]["file_path"] = bare }
            tables["documents"] = rows; other["tables"] = tables; let win = try MoreData.importAll(core, other, from: pack, root: here)
            check("importazione: un documento di Windows rinominato qui tiene il suo file", path("Diverso inventato") == bare && !win.contains("Diverso inventato") && text(bare).contains("Da Windows"))
        } catch { check("importazione: riesce \(error)", false) }
    }

    // MARK: Una bozza per scheda, finché non si salva o si scarta

    private static func drafts() {
        func day(_ n: String) -> [String: Any] { ["name": n, "days": [["name": "Giorno inventato", "exercises": [Any]()]]] }
        do {
            let (one, two, new) = (CoreStore.deskDraftKey(901), CoreStore.deskDraftKey(902), CoreStore.deskDraftKey(nil))
            var a = day("Uno"), b = day("Due"); a["id"] = 901; b["id"] = 902
            try core.deskKeepDraft(one, a); try core.deskKeepDraft(two, b); try core.deskKeepDraft(new, day("Nuova"))
            check("bozze Mac: ognuna al suo posto", try core.deskDraft(one)?["name"].str == "Uno" && core.deskDraft(two)?["name"].str == "Due" && core.deskDraft(new)?["name"].str == "Nuova")
            check("bozze Mac: si riprende l'ultima, e leggerla non la toglie", try core.deskLastDraft()?.key == new && core.deskLastDraft()?.key == new)
            try core.deskDropDraft(new); check("bozze Mac: tolta quella, tocca a quella prima", try core.deskLastDraft()?.key == two && core.deskDraft(one) != nil)
            let mine = [one: CoreStore.shape(try core.deskDraft(one)?.raw)]
            check("bozze Mac: la propria si riscrive", try !core.deskForeign(one, mine))
            a["name"] = "Uno dell'altra finestra"; try core.deskKeepDraft(one, a)
            check("bozze Mac: cambiata da un'altra finestra, si vede", try core.deskForeign(one, mine) && core.deskForeign(one, [:]))
            check("bozze Mac: dove non c'è niente si può scrivere", try !core.deskForeign(CoreStore.deskDraftKey(904), [:]))
            try core.deskDropDraft(two); try core.deskDropDraft(one)
            var old = day("Vecchia"); old["id"] = 903; core.taSet("program.draft.mac", old)
            check("bozze Mac: quella della versione di prima si ritrova", try core.deskLastDraft()?.key == CoreStore.deskDraftKey(903) && core.taGet("program.draft.mac").isNull)
            try core.deskDropDraft(CoreStore.deskDraftKey(903)); check("bozze Mac: alla fine non ne resta nessuna", try core.deskLastDraft() == nil)
        } catch { check("bozze Mac: \(error)", false) }
    }

    // MARK: L'ora di inizio non si sposta saltando le fasi

    private static func stopwatch() {
        let began = Date().timeIntervalSince1970 - 60
        var sw = TTStopwatch(J(["start": began, "paused_total": 0])); sw.skip(300); sw.seek(10)
        check("timer: saltando le fasi l'inizio resta quello vero", sw.started == began && sw.start != began)
        core.taSet("prova.timer", ["name": "Inventato"]); ttStore(core, "prova.timer", core.taGet("prova.timer"), sw)
        check("timer: l'inizio vero si ritrova alla riapertura", abs(TTStopwatch(core.taGet("prova.timer")).started - began) < 0.01)
        core.taClear("prova.timer")
        var s = TASettings.load(core); let bar = s.barKg; s.barKg = bar + 1; s.unread = "Lettura rifiutata, per prova"; s.save(core)
        check("impostazioni non lette: non si sovrascrivono, e si dice", TASettings.load(core).barKg == bar && core.failure != nil); core.failure = nil
    }

    // MARK: Minuti enormi in un piano

    private static func minutes() {
        let huge = ["999999999999999999", "1e300", "inf", "nan", "601", "0"]
        check("minuti: sul telefono un numero enorme si rifiuta", huge.allSatisfy { runSeconds($0) == nil } && runSeconds("30") == 1800 && runSeconds("600") == 36_000)
        for run in [true, false] {
            func fine(_ t: String) -> Bool {
                var e = PlanEdit.empty("cardio"); if run { e.plan = 0 }
                e.name = "Piano inventato"; e.rows[0].name = "Seduta inventata"; e.rows[0].time = t
                return e.complete
            }
            check("minuti: sul Mac un numero enorme non si salva, \(run ? "piano di corsa" : "programmazione")", ["999999999999999999", "1e300", "inf", "nan", "1441"].allSatisfy { !fine($0) } && fine("45") && fine("601") == !run)
        }
    }

    // MARK: Il recupero in corso e gli avvisi dopo «Cancella tutto»

    private static func recording() {
        guard let copy = try? core.call("system.export_all"), let data = try? JSONSerialization.data(withJSONObject: copy.dict) else { return check("recupero: copia di prova", false) }
        TrainingRuntime.shared.setRest(total: 90, left: 80, body: "Panca inventata")
        check("recupero: è in corso", TrainingRuntime.shared.restEnd != nil && !core.taGet("rest").isNull)
        // Un digiuno e un farmaco con l'avviso: cancellati i dati non c'è più niente da far suonare, e gli avvisi si rifanno.
        core.perform("nutrition.fast.set", ["from": "12:00", "to": "20:00", "remind": true])
        core.perform("health.medicines.save", ["name": "Esempiol", "today": core.today, "remind": true, "remind_times": ["08:00"], "remind_on": "mac"])
        func alerts() -> Int { core.get("health.medicines.reminders", ["today": core.today, "device": MedicineAlert.device]).array.count }
        let fast = (try? NutFastReminders.window(core)) ?? (on: false, from: "", to: ""), before = MoreData.reminded
        check("avvisi: digiuno e farmaco ci sono", fast.on && fast.from == "12:00" && fast.to == "20:00" && alerts() > 0)
        do { try MoreData.wipeEverything(core) } catch { check("recupero: cancella tutto \(error)", false) }
        check("recupero: cancellato tutto, si ferma", TrainingRuntime.shared.restEnd == nil)
        check("avvisi: cancellato tutto, si rifanno e non ne resta nessuno", MoreData.reminded == before + 1 && (try? NutFastReminders.window(core))?.on == false && alerts() == 0)
        TrainingRuntime.shared.adjustRest(15)
        check("recupero: non si riscrive", core.taGet("rest").isNull); TrainingRuntime.shared.skipRest()
        // Le altre strade che cancellano o sostituiscono i dati.
        for (name, run) in [("tolti i dati", { try? MoreData.resetAll(core) }), ("cancellato da un altro dispositivo", { MoreData.erasedElsewhere(core) }), ("dati tornati dalla copia", { MoreData.recovered(core) })] as [(String, () -> Void)] {
            let r = TrainingRuntime.shared; r.setRest(total: 90, left: 80, body: "Panca inventata"); let on = r.restEnd != nil && !core.taGet("rest").isNull
            run(); let off = r.restEnd == nil && core.taGet("rest").isNull; r.adjustRest(15)
            check("recupero: \(name), si ferma e non si riscrive", on && off && core.taGet("rest").isNull)
        }
        // L'app si chiude fra la cancellazione e i file: all'avvio si finisce. Se si chiude prima, i dati ci sono e non si tocca niente.
        let root = core.databaseURL.deletingLastPathComponent(), old = root.appendingPathComponent("Copie/di-prima.json"), new = root.appendingPathComponent("Copie/di-dopo.json")
        try? FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("{}".utf8).write(to: old)
        defer { try? FileManager.default.removeItem(at: new); try? FileManager.default.removeItem(at: old); DataFiles.endWipe(in: root) }
        func on(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
        core.perform("settings.set", ["key": "onboarding.done", "value": "true"])
        // Nel segno solo la copia inventata: gli altri file della prova servono dopo.
        func begin() -> Bool { guard var w = DataFiles.startWipe(.here, relay: "", in: root) else { return false }; w.files = w.files.filter { $0.key == "Copie/di-prima.json" }; return w.files.count == 1 && DataFiles.saveWipe(w, in: root) }
        check("interrotta: il segno si scrive", begin()); MoreData.finishWipe(core, root: root)
        check("interrotta prima di cancellare: i file restano e il segno va via", on(old) && DataFiles.pendingWipe(in: root) == nil)
        _ = begin(); core.perform("system.reset_all"); try? Data("{}".utf8).write(to: new); MoreData.finishWipe(core, root: root)
        check("interrotta dopo: va via la copia di prima, quella di dopo resta", !on(old) && on(new) && DataFiles.pendingWipe(in: root) == nil)
        do { try MoreData.importAll(core, data: data) } catch { check("recupero: si torna ai dati di prova", false) }
        check("avvisi: sostituiti i dati, si rifanno", MoreData.reminded == before + 6)
        // Cancellato da un altro dispositivo: un documento entrato dopo la richiesta resta con il suo file, tutto il resto va via.
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("cancellato-da-altri", isDirectory: true), docs = other.appendingPathComponent("Documenti", isDirectory: true); defer { try? FileManager.default.removeItem(at: other) }
        let (gone, kept, saved) = (docs.appendingPathComponent("prima-inventato.csv"), docs.appendingPathComponent("dopo-inventato.csv"), other.appendingPathComponent("Copie/prima.json"))
        func lay() { for u in [gone, kept, saved] { try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try? Data("Panca;3".utf8).write(to: u) } }
        let row = core.perform("labs.queue.add", ["area": "training", "batch": "inventato", "original": "dopo.csv", "title": "Dopo inventato", "file_path": "dopo-inventato.csv", "file_type": "text", "digest": "inventato"])?["id"].int ?? 0
        lay(); MoreData.erasedElsewhere(core, root: other)
        check("cancellato da altri: il file di una riga più recente resta, gli altri no", row > 0 && on(kept) && !on(gone) && !on(saved) && DataFiles.pendingWipe(in: other) == nil)
        lay(); _ = DataFiles.startWipe(.asked, step: .files, relay: "", in: other); MoreData.finishWipe(core, root: other)
        check("cancellato da altri e interrotto: lo stesso", on(kept) && !on(gone) && !on(saved) && DataFiles.pendingWipe(in: other) == nil)
        core.perform("labs.queue.drop", ["id": row])
    }

    // MARK: L'intelligenza artificiale non ferma la finestra e non resta viva

    private static func programs() async {
        let ai = Assistant.shared, dir = FileManager.default.temporaryDirectory.appendingPathComponent("grande-inventato", isDirectory: true); defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func how(_ s: String) { try? FileManager.default.removeItem(at: journal); setenv("IA_FINTA", s, 1); setenv("IA_FINTA_LOG", journal.path, 1) }
        // Un PDF valido di tre megabyte: il riempimento sta fra la fine e la coda ripetuta.
        var big = PDFPageMaker.one("Documento grande inventato")
        let tail = big.range(of: Data("startxref".utf8), options: .backwards).map { big[$0.lowerBound...] } ?? Data()
        big += Data("\n%".utf8) + Data(repeating: 120, count: 3_000_000) + Data("\n".utf8) + tail
        let pdf = dir.appendingPathComponent("grande.pdf"); try? big.write(to: pdf)
        // Sempre con l'IA finta, mai con il programma della persona.
        guard FileManager.default.isExecutableFile(atPath: fake) else { return check("programma finto: c'è", false) }
        AssistantPrograms.fakes = [.claude: fake, .chatgpt: fake]; for k in AssistantKind.allCases { UserDefaults.standard.set(true, forKey: "assistant.checked.\(k.rawValue)") }
        defer { AssistantPrograms.fakes = [:]; unsetenv("IA_FINTA"); unsetenv("IA_FINTA_LOG"); core.perform("settings.set_many", ["values": AIPermits.allOff]) }
        allow(["training"]); nav.show(.trainHome); await wait(1); ai.use(.claude); await ai.look(); ai.asksBoth = false; ai.fresh(); how("sorda")
        ai.current.attach([pdf]); await wait(1); check("programma che non legge: l'allegato c'è", ai.current.files.count == 1)
        ai.send("Che cosa c'è nel documento?")
        var worst = 0.0, last = Date(); let end = Date().addingTimeInterval(7)
        while Date() < end { try? await Task.sleep(nanoseconds: 50_000_000); worst = max(worst, Date().timeIntervalSince(last)); last = Date() }
        print("   fermo più lungo: \(String(format: "%.2f", worst)) s")
        check("programma che non legge: la finestra non si ferma", worst < 1.5)
        await idle(); check("programma che non legge: poi risponde", ai.trouble == nil && logged.contains { $0["files"].array.contains { $0.str == "document" } })
        // «Ferma» mentre non legge.
        how("sorda"); ai.current.attach([pdf]); await wait(1); ai.send("Di nuovo"); await wait(1); let at = Date(); ai.current.stop()
        check("programma che non legge: «Ferma» funziona", await until(6) { !ai.running } && Date().timeIntervalSince(at) < 5)
        // Ha risposto ma non esce.
        ai.fresh(); how("resta"); ai.send("Come va la panca?"); await idle()
        let pid = pid_t(logged.compactMap { $0["pid"].int }.last ?? 0)
        check("programma che resta vivo: la risposta arriva", ai.trouble == nil && pid > 0)
        let ended = await until(14) { kill(pid, 0) != 0 }
        check("programma che resta vivo: si ferma da solo", pid > 0 && ended)
        if pid > 0, kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        ai.dismiss()
    }

    // MARK: Uno ZIP che non si riesce a salvare

    private static func unwritable() async {
        await zipFailure()
    }

    // MARK: A schermo: ciò che non riesce si dice, e le modifiche si ritrovano (`--desk-correzioni`)

    /// Un guasto finto nell'archivio di prova, e solo lì: `sqlite3` di sistema ci mette o toglie un blocco.
    private static func sql(_ s: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); p.arguments = ["-cmd", ".timeout 3000", core.openedPath, s]
        do { try p.run(); p.waitUntilExit(); if p.terminationStatus != 0 { check("guasto finto: \(s.prefix(40))", false) } } catch { check("guasto finto: \(error)", false) }
    }
    static func fault(_ s: String) { sql(s) }
    private static func alertButton(_ s: String) async {
        func find(_ v: NSView) -> NSButton? { (v as? NSButton).flatMap { $0.title == L10n.s(s) ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
        if let b = main?.attachedSheet?.contentView.flatMap(find) { b.performClick(nil) } else { check("trovo «\(s)» nell'avviso", false) }
        await wait(1)
    }
    static func rewrite(_ old: String, _ new: String) async {
        func find(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable && $0.stringValue == old ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
        guard let w = main, let f = w.contentView.flatMap(find) else { return check("trovo il campo «\(old)»", false) }
        w.makeFirstResponder(f); await wait(0.2)
        let e = f.currentEditor() as? NSTextView; e?.insertText(new, replacementRange: NSRange(location: 0, length: e?.string.utf16.count ?? 0)); await wait(0.3)
    }

    /// Una pesata in libbre, corretta dal foglio di Allenamento: non toccata resta com'è, cambiata si salva in chili.
    private static func pounds() {
        func row(_ id: Int) -> J { core.get("training.body.list").array.first { $0["id"].int == id } ?? J(nil) }
        func edit(_ id: Int, _ day: String, _ typed: String? = nil) -> J {
            let m = row(id), text = typed ?? LibNum.text(LibBody.value(m)), kind = m["kind"].str
            guard let v = LibNum.parse(text, was: LibBody.value(m)) else { return J(nil) }
            core.perform("training.body.save", ["id": id, "date": day, "kind": kind].merging(LibBody.saved(v, m, kind)) { $1 }); return row(id)
        }
        func add(_ kind: String, _ v: Double, _ unit: String) -> Int { core.perform("training.body.save", ["date": "2026-11-02", "kind": kind, "value": v, "unit": unit])?["id"].int ?? 0 }
        let lb = add("weight", 185.2, "lb"), waist = add("waist", 33, "in"), kg = add("weight", 84.256, "kg")
        check("libbre: il campo parte dai chili", LibNum.text(LibBody.value(row(lb))) == LibNum.text(84.01) && LibBody.unit(row(lb), "weight") == "kg")
        var m = edit(lb, "2026-11-03"); check("libbre: cambiando solo la data, numero e unità restano", m["value"].double == 185.2 && m["unit"].str == "lb" && m["date"].str == "2026-11-03")
        m = edit(lb, "2026-11-03", "83,5"); check("libbre: il valore nuovo si salva in chili", m["value"].double == 83.5 && m["unit"].str == "kg")
        m = edit(waist, "2026-11-02", "32"); check("pollici: la misura tiene la sua unità", m["value"].double == 32 && m["unit"].str == "in")
        m = edit(kg, "2026-11-02"); check("chili: non toccato, resta con tutte le cifre", m["value"].double == 84.256 && m["unit"].str == "kg")
        for id in [lb, waist, kg] { core.perform("training.body.delete", ["id": id]) }
    }

    // MARK: Gli avvisi che non suoneranno, nei moduli di visite e scadenze (`--desk-avvisi`)

    static func mutedForms() async {
        let quiet = "Con le tue ore di silenzio questo avviso non può suonare.", past = "L’ora di questo avviso è già passata: non suonerà.", off = "I promemoria sono spenti in Impostazioni: questo resta salvato ma non suona."
        let sure = "L’avviso arriva su questo Mac. Se hai Salute anche sul telefono, arriva anche lì."
        func set(_ k: String, _ v: String) { core.perform("settings.set", ["key": "reminders." + k, "value": v]); core.refresh() }
        /// Cambia la data nel modulo aperto: da lì l'avviso è una scelta di adesso.
        func move(_ iso: String) async {
            func find(_ v: NSView) -> NSDatePicker? { v as? NSDatePicker ?? v.subviews.lazy.compactMap(find).first }
            guard let d = main?.contentView.flatMap(find), let to = healthTime.date(from: iso) else { return check("avvisi: trovo la data", false) }
            d.dateValue = to; d.sendAction(d.action, to: d.target); await wait(0.8)
        }
        func only(_ what: String, _ s: String?) { check("avvisi: \(what)", [quiet, past, off, sure].allSatisfy { has($0) == ($0 == s) }) }
        func open(_ s: HealthSheet) async { HealthSpot.shared.adding = s; await wait(1.4) }
        func shut() async { await press("Annulla"); await wait(0.6); if has("Hai modifiche non salvate.") { await press("Scarta"); await wait(0.6) } }
        nav.show(.healthOverview); await wait(1.2)
        // Sono le 17:12 e il silenzio è cominciato alle 17: copre l'avviso delle 8 per una visita alle 9.
        set("quiet_from", "17:00"); set("quiet_to", "09:30")
        func visit(_ min: Int) -> Int { core.perform("health.appointments.save", ["title": "Visita inventata", "starts_at": "2026-12-05T09:15:00", "minutes": 30, "reminder_min": min])?["id"].int ?? 0 }
        let v = visit(60), w = visit(1440)
        let d = core.perform("health.deadlines.save", ["title": "Scadenza inventata", "kind": "Controllo", "due": "2026-12-06", "remind_days": 7])?["id"].int ?? 0
        // Riaperta senza cambiarla può aver già suonato, e non si dice niente; cambiata sì.
        await open(.visit(v)); only("visita riaperta, silenzio: niente", nil); snap("visita-riaperta")
        await move("2026-12-05T09:00:00"); only("visita, silenzio", quiet); snap("visita-silenzio")
        set("quiet_from", "22:00"); set("quiet_to", "08:00"); await wait(0.6); only("visita, suona", sure); snap("visita-suona")
        set("enabled", "false"); await wait(0.6); only("visita, promemoria spenti", off); snap("visita-spenti"); set("enabled", "true"); await shut()
        await open(.visit(w)); only("visita riaperta, ora passata: niente", nil)
        await move("2026-12-05T09:00:00"); only("visita, ora passata", past); snap("visita-passata"); await shut()
        await open(.deadline(d)); only("scadenza riaperta: niente", nil); snap("scadenza-riaperta")
        await move("2026-12-07T12:00:00"); only("scadenza, ora passata", past); snap("scadenza-passata")
        set("enabled", "false"); await wait(0.6); only("scadenza, promemoria spenti", off); snap("scadenza-spenti"); set("enabled", "true"); await shut()
        core.perform("health.appointments.delete", ["id": w])
        core.perform("health.appointments.delete", ["id": v]); core.perform("health.deadlines.delete", ["id": d])
    }

    // MARK: I promemoria sul computer, con e senza un telefono collegato (`--desk-avvisi`)

    static func reminderPlace() async {
        let sync = SyncModel.shared, read: (String, [String: Any]) throws -> J = { try core.read($0, $1) }
        let here = "Questi promemoria suonano su questo Mac. Se colleghi un telefono, suonano lì.", away = "Questi promemoria suonano sul telefono collegato, non su questo Mac."
        SyncKeychain.memory = [:]; defer { SyncKeychain.memory = nil; MacReminderPlace.pretend = nil }
        func set(_ k: String, _ v: String) { core.perform("settings.set", ["key": "reminders." + k, "value": v]); core.refresh() }
        func save(_ kind: String, _ time: String, _ days: String = "") -> Int {
            core.perform("settings.reminders.save", ["kind": kind, "title": "Prova \(kind)", "time": time, "weekdays": days, "enabled": true, "lead_days": 1])?["id"].int ?? 0
        }
        func plan() -> [UNNotificationRequest] {
            guard let rings = try? MoreReminders.rings(read) else { return [] }
            return (try? MoreReminders.plan(read, now: Date()) { JournalReminders.fires($0, core, rings: rings) }) ?? []
        }
        func at(_ l: [UNNotificationRequest], _ id: String) -> [DateComponents] { l.filter { $0.identifier.hasPrefix(MoreReminders.prefix + id) }.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents } }
        set("quiet_from", "22:00"); set("quiet_to", "08:00"); set("enabled", "true")
        for r in core.get("settings.reminders.list").array where r["kind"].str == "appointment" { core.perform("settings.reminders.set_enabled", ["id": r["id"].int ?? 0, "enabled": false]) }
        let train = save("training", "18:30", "1,3"), meal = save("nutrition", "13:10"), own = save("custom", "23:00", "1"), copy = save("backup", "10:00"), visits = save("appointment", "20:00"), diary = save("mind_journal", "21:00")
        let ids = ["r.\(train).", "r.\(meal).", "r.\(own).", "backup.\(copy)", "appt."]
        let visit = core.perform("health.appointments.save", ["title": "Visita inventata", "starts_at": "2027-12-10T18:00:00", "minutes": 30, "reminder_min": 1440])?["id"].int ?? 0
        /// Gli avvisi di quella visita, fra quelli di Impostazioni e quelli di Salute.
        func ofVisit() -> Int {
            let more = plan(), health = (try? HealthReminders.plan(read, now: Date(), marked: [], pending: more.map(\.identifier))) ?? []
            return at(more, "appt.\(visit).").count + health.filter { $0.identifier == "wc.health.appt.\(visit)" }.count
        }
        func rings(_ what: String, _ yes: Bool) {
            let l = plan()
            check("promemoria, \(what): \(yes ? "suonano qui" : "qui tacciono")", ids.allSatisfy { at(l, $0).isEmpty != yes })
            check("promemoria, \(what): il Diario suona dove l'hanno acceso", at(l, "r.\(diary).").count == 1)
            check("promemoria, \(what): la visita avvisa una volta sola", ofVisit() == 1)
        }
        nav.show(.settings); await wait(1.5)
        rings("senza telefono", true); check("promemoria, senza telefono: la pagina lo dice", has(here) && !has(away)); snap("promemoria-qui")
        let days = at(plan(), "r.\(train).").compactMap(\.weekday).sorted(), night = at(plan(), "r.\(own).").first
        check("promemoria: solo nei giorni scelti", days == [2, 4])
        check("promemoria: chiesto lunedì alle 23, con il silenzio suona martedì alle 8", night?.weekday == 3 && night?.hour == 8)
        set("enabled", "false"); await wait(0.6); check("promemoria spenti: non suona niente", plan().isEmpty && has("Spento, non arriva nessun avviso.") && !has(here)); snap("promemoria-spenti")
        set("enabled", "true"); MacReminderPlace.pretend = .undetermined; core.refresh(); await wait(0.6)
        check("notifiche mai chieste: lo dice e le fa consentire", has("Per sentire i promemoria su questo Mac, consenti le notifiche.") && has("Consenti le notifiche") && !has(here)); snap("promemoria-da-consentire")
        MacReminderPlace.pretend = .denied; core.refresh(); await wait(0.6)
        check("notifiche spente: lo dice e porta alle impostazioni", has("Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare.") && has("Apri le impostazioni") && !has(here)); snap("promemoria-vietati")
        MacReminderPlace.pretend = nil; core.refresh(); await wait(0.6)
        await press("Nuovo promemoria"); await wait(0.8); check("modulo, senza telefono: dice dove suona", has("Questo promemoria suona su questo Mac. Se colleghi un telefono, suona lì.")); snap("promemoria-modulo-qui")
        await press("Annulla"); await wait(0.6)

        // Collegato, ma dall'altra parte non c'è ancora nessuno, o c'è solo l'IA.
        let key = core.get("sync.make_key")["key"].str
        core.perform("sync.link", ["key": key, "group": "gruppo-inventato", "relay": "http://127.0.0.1:9", "slot": "mac"]); sync.reload(); rings("codice non ancora usato", true)
        sql("INSERT INTO _sync_peers (device, slot) VALUES ('ia-inventata', 'server')"); sync.reload(); core.refresh(); rings("solo l'IA", true)
        sql("INSERT INTO _sync_peers (device, slot) VALUES ('computer-inventato', 'mac-2')"); sync.reload(); core.refresh(); await wait(0.6)
        rings("due computer", true); check("promemoria, due computer: la pagina dice che suonano tutti", has("Questi promemoria suonano su ogni computer collegato. Se colleghi un telefono, suonano lì.") && !has(here)); snap("promemoria-due-computer")
        sql("DELETE FROM _sync_peers WHERE device = 'computer-inventato'"); sync.reload(); core.refresh()
        // Arriva un telefono. Due secondi e mezzo: il giro che segue ogni modifica è già passato, e si conta solo quello nuovo.
        await wait(2.5); var was = MacHealthAlerts.rounds
        sql("INSERT INTO _sync_peers (device, slot) VALUES ('telefono-inventato', 'iphone')"); sync.reload(); await wait(0.5)
        check("telefono collegato: gli avvisi si rifanno subito", MacHealthAlerts.rounds > was)
        rings("con il telefono", false); check("promemoria, con il telefono: la pagina lo dice", has(away) && !has(here)); snap("promemoria-telefono")
        await press("Nuovo promemoria"); await wait(0.8); check("modulo, con il telefono: dice dove suona", has("Questo promemoria suona sul telefono collegato, non su questo Mac.")); snap("promemoria-modulo-telefono")
        await press("Annulla"); await wait(2.5); was = MacHealthAlerts.rounds
        check("telefono scollegato: si scollega", sync.unlink()); await wait(0.5)
        check("telefono scollegato: gli avvisi si rifanno subito", MacHealthAlerts.rounds > was)
        rings("scollegato", true); check("promemoria, scollegato: la pagina lo dice", has(here) && !has(away))
        for id in [train, meal, own, copy, visits, diary] { core.perform("settings.reminders.delete", ["id": id]) }
        core.perform("health.appointments.delete", ["id": visit])
    }

    /// Un modulo su una voce che non si legge: con un titolo nuovo scritto, «Salva» cancellerebbe il resto.
    private static func unread() async {
        let doc = core.perform("health.documents.save", ["title": "Referto inventato", "kind": "Referto", "date": "2026-11-02", "note": "Nota inventata"])?["id"].int ?? 0
        let visit = core.perform("health.appointments.save", ["title": "Visita inventata", "starts_at": "2026-12-20T09:15:00", "minutes": 30, "note": "Nota inventata"])?["id"].int ?? 0
        let due = core.perform("health.deadlines.save", ["title": "Scadenza inventata", "kind": "Controllo", "due": "2026-12-26", "note": "Nota inventata"])?["id"].int ?? 0
        nav.show(.todayDay); await wait(1)
        func form<V: View>(_ name: String, _ table: String, _ v: V, field: String = "Titolo") async {
            sql("ALTER TABLE \(table) RENAME TO \(table)_prova"); core.refresh()
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 820), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = NSHostingView(rootView: v.background(.background).environmentObject(core).environmentObject(nav)); w.orderBack(nil); chosen = w; await wait(0.8)
            sql("ALTER TABLE \(table)_prova RENAME TO \(table)"); core.refresh(); await wait(0.3); await set(field, "Titolo nuovo inventato"); await wait(0.3)
            let save = elements().last { $0.label == L10n.s("Salva") }; snap("non-letta-\(name)")
            check("\(name): se non si legge non si salva, e si dice", save?.enabled == false && has(CoreStore.unread)); chosen = nil; w.orderOut(nil); core.failure = nil; await wait(0.3)
        }
        await form("documento", "documents", DocumentForm(id: doc) {}); await form("visita", "appointments", AppointmentForm(id: visit) {}); await form("scadenza", "deadlines", DeadlineForm(id: due) {})
        let food = core.get("nutrition.foods.list").array.first?["id"].int ?? 0, one = [["food_id": food, "grams": 100]]
        let recipe = core.perform("nutrition.recipes.save", ["name": "Ricetta inventata", "servings": 2, "items": one])?["id"].int ?? 0
        let saved = core.perform("nutrition.meals.save", ["name": "Pasto inventato", "items": one])?["id"].int ?? 0
        await form("ricetta", "recipes", MacRecipeEditor(id: recipe) { _ in }, field: "Nome della ricetta"); await form("pasto salvato", "saved_meals", MacMealEditor(id: saved) { _ in }, field: "Nome del pasto")
        core.perform("nutrition.recipes.delete", ["id": recipe]); core.perform("nutrition.meals.delete", ["id": saved])
        for (c, i) in [("documents", doc), ("appointments", visit), ("deadlines", due)] { core.perform("health.\(c).delete", ["id": i]) }
        await wait(0.5); core.failure = nil
    }

    /// Un carico scritto e non salvato: la serie non si segna «fatta» con quello di prima.
    private static func unsavedLoad() async {
        guard core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta inventata"])?["id"].int else { return check("carico non salvato: la seduta parte", false) }
        let e = core.get("training.exercises.list").array.first?["id"].int ?? 0
        // `set.add` copia l'ultima serie: carico e ripetizioni si scrivono dopo.
        if let s = core.perform("training.set.add", ["workout_id": w, "exercise_id": e])?["id"].int { core.perform("training.set.update", ["id": s, "load_kg": 60, "reps": 8]) }
        func one() -> J { core.get("training.workout.active")["exercises"][0]["sets"][0] }
        nav.show(.trainWorkout); await wait(1.5)
        sql("CREATE TRIGGER prova_no BEFORE UPDATE OF load_kg ON workout_sets WHEN NEW.load_kg <> OLD.load_kg BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;")
        await rewrite("60", "65"); main?.makeFirstResponder(nil); await wait(0.8)
        check("carico non salvato: si dice", core.failure != nil && one()["load_kg"].double == 60); if main?.attachedSheet != nil { await alertButton("OK") }; core.failure = nil; await wait(0.6)
        check("carico non salvato: il numero scritto resta nella casella", elements().contains { $0.label.hasSuffix(L10n.s("Carico (kg)")) && $0.value.contains("65") })
        // La riga dell'errore sposta la serie: il posto si ricalcola ogni volta.
        func box() -> El? { let y = elements().first { $0.label.hasSuffix(L10n.s("Carico (kg)")) }?.node.accessibilityFrame().midY ?? 0; return elements().filter { $0.node.accessibilityRole() == .checkBox && abs($0.node.accessibilityFrame().midY - y) < 14 }.last }
        check("carico non salvato: trovo la casella", box() != nil); _ = box()?.node.accessibilityPerformPress(); await wait(0.8); snap("carico-non-salvato")
        check("carico non salvato: la serie non diventa fatta con quello vecchio", !one()["done"].bool && has("La serie non è stata salvata"))
        sql("DROP TRIGGER prova_no;"); _ = box()?.node.accessibilityPerformPress(); await wait(0.8); check("carico non salvato: poi si salva e si segna", one()["done"].bool && one()["load_kg"].double == 65)
        core.perform("training.workout.delete", ["id": w]); await wait(1); core.failure = nil
    }

    /// Un carico scritto e non salvato alla fine: la seduta non si chiude con quello di prima.
    private static func unsavedAtEnd() async {
        guard core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta da finire inventata"])?["id"].int else { return check("fine con un carico non salvato: la seduta parte", false) }
        let e = core.get("training.exercises.list").array.first?["id"].int ?? 0
        if let s = core.perform("training.set.add", ["workout_id": w, "exercise_id": e])?["id"].int { core.perform("training.set.update", ["id": s, "load_kg": 60, "reps": 8]); core.perform("training.set.update", ["id": s, "done": true]) }
        nav.show(.trainWorkout); await wait(1.5)
        sql("CREATE TRIGGER prova_no BEFORE UPDATE OF load_kg ON workout_sets WHEN NEW.load_kg <> OLD.load_kg BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;")
        await rewrite("60", "65"); main?.makeFirstResponder(nil); await wait(0.8); if main?.attachedSheet != nil { await alertButton("OK") }; core.failure = nil; await wait(0.4)
        // Il secondo clic su «Termina» non ricomincia da capo: la scelta resta.
        await press("Termina"); await wait(0.8); await press("Facile"); await press("Termina"); await wait(0.5); await press("Termina e salva"); await wait(0.8); snap("fine-carico-non-salvato")
        check("fine con un carico non salvato: non si chiude, e si dice", core.get("training.workout.active")["id"].int == w && has("La seduta non è stata salvata"))
        sql("DROP TRIGGER prova_no;"); await press("Termina e salva"); await wait(1)
        check("fine con un carico non salvato: riprovando si salva e si chiude", core.get("training.workout.active").isNull && core.get("training.workout.get", ["id": w])["exercises"][0]["sets"][0]["load_kg"].double == 65)
        check("fine: un secondo clic su «Termina» non toglie la scelta", core.get("training.workout.get", ["id": w])["feel"].str == "facile")
        nav.show(.trainHome); await wait(0.5); core.perform("training.workout.delete", ["id": w]); await wait(0.5); core.failure = nil
    }

    /// La vista concentrata: le frecce guardano senza scrivere, la proposta si vede e si applica da qui. `--focus` la apre con la pagina.
    static func wideSession() async {
        guard core.get("training.workout.active").isNull, let w = core.perform("training.workout.start", ["name": "Seduta inventata"])?["id"].int else { return check("vista concentrata: la seduta parte", false) }
        let ids = Array(core.get("training.exercises.list").array.filter { $0["equipment"].str == "Bilanciere" }.prefix(3)), names = ids.map { L10n.s($0["name"].str) }
        for x in ids { for _ in 0..<3 { core.perform("training.set.add", ["workout_id": w, "exercise_id": x["id"].int ?? 0]) } }
        // «set.add» non prende carico e ripetizioni: si scrivono dopo.
        for s in core.get("training.workout.active")["exercises"].array.flatMap({ $0["sets"].array }) { core.perform("training.set.update", ["id": s["id"].int ?? 0, "load_kg": 60, "reps": 8]) }
        func all() -> [[J]] { core.get("training.workout.active")["exercises"].array.map { $0["sets"].array } }
        func state() -> String { all().flatMap { $0 }.map { "\($0["id"].int ?? 0) \($0["done"].bool) \($0["load_kg"].double ?? 0) \($0["reps"].int ?? 0)" }.joined(separator: "|") }
        func shut(_ l: String) -> Bool { elements().last { $0.label == L10n.s(l) }?.enabled == false }
        func at(_ i: Int) -> Bool { elements().contains { $0.label == names[i] && $0.node.accessibilityFrame().height > 30 } }
        nav.show(.trainWorkout); await wait(2); let start = state(); snap("schermo-intero")
        check("vista concentrata: al primo la freccia indietro è spenta", shut("Esercizio precedente") && !shut("Esercizio successivo"))
        await press("Esercizio successivo"); await wait(0.6); await press("Esercizio successivo"); await wait(0.8); snap("schermo-intero-terzo")
        check("vista concentrata: si arriva all'ultimo senza scrivere niente", at(2) && shut("Esercizio successivo") && state() == start)
        await press("Serie fatta"); await wait(1)
        check("vista concentrata: «Serie fatta» vale per quello che si vede", all().map { $0.filter { $0["done"].bool }.count } == [0, 0, 1] && at(2))
        TrainingRuntime.shared.skipRest(); let third = all()[2][0]["id"].int ?? 0
        core.perform("training.set.update", ["id": third, "done": false]); await press("Esercizio precedente"); await wait(0.5); await press("Esercizio precedente"); await wait(0.8)
        // La riserva si sceglie anche da qui, con gli stessi pulsanti del telefono; non c'è per il riscaldamento.
        let first = all()[0][0]["id"].int ?? 0; func chips() -> Bool { elements().contains { $0.label == L10n.s("4 o più ripetizioni in riserva") } }
        core.perform("training.set.update", ["id": first, "set_type": "warmup"]); await wait(0.6)
        check("vista concentrata: per il riscaldamento la riserva non si chiede", all()[0][0]["set_type"].str == "warmup" && at(0) && !chips())
        core.perform("training.set.update", ["id": first, "set_type": "working", "reps": 12]); await wait(0.6); check("vista concentrata: per una serie di lavoro sì", chips())
        await press("4 o più ripetizioni in riserva"); await wait(0.6)
        check("vista concentrata: la riserva scelta si scrive su quella serie, e solo su quella", all().flatMap { $0 }.filter { !$0["rir"].isNull && $0["id"].int != third }.map { $0["id"].int } == [first] && all()[0][0]["rir"].int == 4 && !all()[0][0]["done"].bool)
        await press("Serie fatta"); await wait(1); snap("schermo-intero-proposta")
        check("vista concentrata: «Serie fatta» tiene la riserva scelta", all()[0][0]["done"].bool && all()[0][0]["rir"].int == 4)
        if let size = main?.contentView?.frame.size { main?.setContentSize(NSSize(width: 1040, height: 640)); await wait(0.8); snap("schermo-intero-piccolo")
            // Anche nella finestra piccola: la proposta è tutta fuori dalla scheda del recupero.
            func frame(_ l: String, part: Bool = false) -> CGRect { elements().last { part ? $0.label.contains(l) || $0.value.contains(l) : $0.label == l }?.node.accessibilityFrame() ?? .null }
            let text = frame("Prossime serie", part: true), yes = frame("Applica"), set = frame("Serie fatta"), skip = frame("Salta")
            check("vista concentrata: nella finestra piccola niente copre la proposta", !text.isNull && !yes.isNull && !skip.isNull && text.minY > skip.maxY && yes.minY > skip.maxY && !text.intersects(set) && !yes.intersects(set))
            // Con il pannello dell'IA la pagina può scendere a 640 punti: a lato non c'è posto, e la proposta va sotto «Serie fatta».
            let ai = Assistant.shared, old = (AssistantPrograms.fakes, ai.shown); AssistantPrograms.fakes = [.claude: fake]; ai.use(.claude); ai.shown = true
            main?.setContentSize(NSSize(width: 880 + ai.width, height: 900)); await wait(1.5); snap("schermo-intero-stretto")
            let under = frame("Prossime serie", part: true), ok = frame("Applica"), mark = frame("Serie fatta"), rest = frame("Salta")
            check("vista concentrata: dove a lato non c'è posto la proposta sta sotto «Serie fatta»", ai.open(on: nav.view) && !under.isNull && !ok.isNull && under.maxY < mark.minY + 1 && ok.minY > rest.maxY)
            ai.shown = old.1; AssistantPrograms.fakes = old.0; main?.setContentSize(size); await wait(0.8) }
        check("vista concentrata: la proposta si vede", has("Prossime serie") || has("Next sets")); let y = elements().last { $0.label == L10n.s("Serie fatta") }?.node.accessibilityFrame().minY
        await press("Esercizio successivo"); await wait(0.8); check("vista concentrata: non si vede su un altro esercizio", at(1) && !has("Prossime serie"))
        await press("Esercizio precedente"); await wait(0.8); check("vista concentrata: e non si perde", at(0) && has("Prossime serie"))
        await press("Applica", rightmost: false); await wait(0.8); snap("schermo-intero-applicata")
        let kg = all()[0].compactMap { $0["load_kg"].double }; check("vista concentrata: «Applica» cambia le serie dopo", kg.count == 3 && kg[0] == 60 && kg[1] > 60 && kg[2] == kg[1] && has("Serie successive adattate."))
        check("vista concentrata: «Serie fatta» non si è spostata", y != nil && abs((elements().last { $0.label == L10n.s("Serie fatta") }?.node.accessibilityFrame().minY ?? 0) - (y ?? 0)) < 1)
        await press("Annulla"); await wait(0.8); check("vista concentrata: «Annulla» le rimette", all()[0].allSatisfy { $0["load_kg"].double == 60 })
        for s in all()[0] { core.perform("training.set.update", ["id": s["id"].int ?? 0, "done": true]) }; await wait(0.6)
        if !at(0) { await press("Esercizio precedente"); await wait(0.8) }; snap("schermo-intero-finito")
        check("vista concentrata: un esercizio finito mostra le sue serie, non «Seduta completa»", at(0) && has("Tutte le serie fatte") && !has("Seduta completa"))
        await press("Torna all’esercizio in corso"); await wait(0.8); check("vista concentrata: e si torna a quello in corso", at(1))
        // Un carico che non si salva resta in vista, e «Serie fatta» lo riprova: non registra quello di prima.
        sql("CREATE TRIGGER prova_no BEFORE UPDATE OF load_kg ON workout_sets WHEN NEW.load_kg <> OLD.load_kg BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;")
        await press("+2,5"); await wait(0.8); let told = core.failure != nil; if main?.attachedSheet != nil { await alertButton("OK") }; core.failure = nil; await wait(0.4)
        check("vista concentrata: un carico non salvato si dice e resta in vista", told && has("\(taNum(62.5)) kg") && all()[1][0]["load_kg"].double == 60)
        sql("DROP TRIGGER prova_no;"); await press("Serie fatta"); await wait(0.8)
        check("vista concentrata: poi si salva e si segna", all()[1][0]["done"].bool && all()[1][0]["load_kg"].double == 62.5)
        core.perform("training.workout.delete", ["id": w]); TrainingRuntime.shared.skipRest(); await wait(1); core.failure = nil
    }

    /// Un riquadro dentro l'altro, tutti e due modificati: scartare quello interno non porta via l'altro. E una data a metà non è vuota.
    private static func nested() {
        let u = DeskUnfold(), slot = DeskSlot(page: "prova", tile: "prova", width: 300, full: 600), (out, inn) = (UUID(), UUID()); var shut: [String] = [], went = false
        func open() { shut = []; went = false
            u.open(.init(token: out, slot: slot, big: true, title: "Fuori", close: { shut.append("fuori"); u.closed(out) })); u.open(.init(token: inn, slot: slot, big: false, title: "Dentro", close: { shut.append("dentro"); u.closed(inn) }))
            u.draft(out, true); u.draft(inn, true) }
        open(); u.leave { went = true }; u.discard()
        check("riquadri: scartato quello interno, quello esterno resta e chiede delle sue modifiche", u.layers.map(\.token) == [out] && u.asking?.token == out && !went && shut == ["dentro"])
        u.keep(); check("riquadri: «Continua» lo lascia aperto", u.layers.count == 1 && u.asking == nil && u.unsaved && !went)
        u.leave { went = true }; u.discard(); check("riquadri: scartato anche quello si va", u.layers.isEmpty && went)
        open(); u.back(out); u.discard(); check("riquadri: con Esc lo stesso", u.layers.map(\.token) == [out] && u.asking?.token == out); u.discard(); check("riquadri: e poi si chiude", u.layers.isEmpty)
        check("documento: la data a metà non toglie quella di prima, vuota sì", DocDate.written("12/") == nil && DocDate.written(" ") is NSNull && DocDate.written("09/06/2026") as? String == "2026-06-09")
    }

    static func fixesOnScreen() async {
        nested()
        pounds(); ReviewFixesCheck.run(core, sql: sql) { check($0, $1) }
        if !L10n.isItalian { await wait(0.3); core.failure = nil; await english(); return ReviewFixesCheck.moved(core) { check($0, $1) } }
        ReviewFixesCheck.moved(core) { check($0, $1) }; await ReviewFixesCheck.turns { check($0, $1) }; await unread(); await unsavedLoad(); await unsavedAtEnd()
        // 1. Le modifiche a una scheda si riprendono al ritorno, e la bozza va via solo salvando.
        nav.show(.trainPrograms); await wait(1.5)
        let list = core.get("training.programs.list").array, one = list.first { $0["active"].bool } ?? list.first ?? J(nil), name = one["name"].str, id = one["id"].int ?? 0
        let stored = { core.get("training.programs.get", ["id": id])["name"].str }
        await rewrite(name, "Scheda ripresa inventata"); await wait(1.2)
        check("bozza: scritta da sola, prima di uscire", (try? core.deskDraft(CoreStore.deskDraftKey(id)))?["name"].str == "Scheda ripresa inventata")
        nav.show(.nutHome); await wait(1); nav.show(.trainPrograms); await wait(1.5); snap("bozza-ripresa")
        check("bozza: al ritorno c'è, e lo dice", has("Scheda ripresa inventata") && has("Modifiche non ancora salvate, riprese da dove eri.") && stored() == name)
        nav.show(.nutHome); await wait(1); nav.show(.trainPrograms); await wait(1.5); check("bozza: riprenderla non la toglie", has("Scheda ripresa inventata"))
        await press("Salva"); await wait(1); snap("bozza-salvata")
        check("bozza: salvata, va via", stored() == "Scheda ripresa inventata" && (try? core.deskLastDraft()) == nil)

        await pickedRows(); await sameNumber(); await sameInBulk(); await savedMeal(); await savedDrafts(); await planAsks(); await newNight(); await foodBrand(); await quickAlcohol(); leftOut(); totalRead(); await closedWindow(); await askedInView(); await cardioStart()

        // 2. Il timer non riesce a scrivere: l'avviso compare, e il timer resta.
        nav.show(.trainIntervals); await wait(1); let timer = DeskTimer.shared
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON training_state WHEN NEW.key = 'timer2' BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;")
        check("timer: se la partenza non si scrive, non parte", !timer.start(name: "Prova", mode: "amrap", config: ["duration_s": 600]) && timer.kind == nil && timer.failure != nil); await wait(); snap("timer-non-parte")
        sql("DROP TRIGGER prova_no;"); check("timer: tolto il guasto, parte", timer.start(name: "Prova", mode: "amrap", config: ["duration_s": 600])); await wait(1)
        sql("CREATE TRIGGER prova_no BEFORE UPDATE ON training_state WHEN NEW.key = 'timer2' BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;")
        await press("Pausa"); await wait(0.6); snap("timer-pausa-rifiutata")
        check("timer: la pausa non scritta si dice", main?.attachedSheet != nil && core.failure != nil && timer.kind == .timer)
        await alertButton("OK"); sql("DROP TRIGGER prova_no;"); timer.discard(); await wait(); check("timer: chiuso l'avviso, si torna alla pagina", main?.attachedSheet == nil && core.failure == nil && timer.kind == nil)

        // 3. «Cancella tutto» con il collegamento che non si toglie: i dati vanno via, e si dice che è ancora collegato.
        SyncKeychain.memory = [:]
        let key = core.get("sync.make_key")["key"].str
        core.perform("sync.link", ["key": key, "group": "gruppo-inventato", "relay": "http://127.0.0.1:9", "slot": "posto-inventato"]); SyncModel.shared.reload(); await wait()
        check("collegamento finto: c'è", SyncModel.shared.state == "linked")
        sql("CREATE TRIGGER prova_no BEFORE UPDATE ON _sync_link WHEN NEW.state = 'unlinked' BEGIN SELECT RAISE(ABORT, 'scollegamento rifiutato per prova'); END;")
        // La cartella guardata e i nomi dei suoi file stanno nelle preferenze: se ne vanno con il resto.
        DocFolder.set(FileManager.default.temporaryDirectory, .training); UserDefaults.standard.set(["Nome inventato.pdf|1"], forKey: "docs.folder.health.seen")
        nav.open(.privacy); await wait(1); await press("Cancella tutto"); await wait(0.6); await press("Ho capito che non si recupera", exact: false); await wait(0.4)
        await press(String(localized: "Solo su \(MoreFmt.deviceArticle)")); await wait(0.6); snap("cancella-ultima-conferma"); await alertButton("Cancella tutto"); await wait(1); snap("cancella-scollegamento-fallito")
        check("cancella tutto: i dati non ci sono più", core.get("training.programs.list").array.isEmpty)
        check("cancella tutto: la cartella guardata e i nomi dei file non restano", !UserDefaults.standard.dictionaryRepresentation().keys.contains { $0.hasPrefix("docs.folder.") })
        check("cancella tutto: dice che è ancora collegato", core.failure?.code == "unlink" && main?.attachedSheet != nil && SyncModel.shared.state != "unlinked")
        await alertButton("OK"); snap("cancella-dopo"); sql("DROP TRIGGER prova_no;")
        check("cancella tutto: poi si scollega", SyncModel.shared.unlink() && SyncModel.shared.state == "unlinked"); SyncKeychain.memory = nil
    }

    /// Una riga scelta resta quella anche se le righe cambiano posto: «Togli dalla scheda» toglie quell'esercizio e nessun altro.
    private static func pickedRows() async {
        let ex = Array(core.get("training.exercises.list").array.prefix(4)), names = ex.map { $0["name"].str }
        guard ex.count == 4, Set(names).count == 4 else { return check("righe scelte: quattro esercizi", false) }
        func day(_ n: String, _ i: [Int]) -> [String: Any] { ["name": n, "exercises": i.map { ["exercise_id": ex[$0]["id"].int ?? 0, "sets": 3, "reps_min": 8, "reps_max": 10] as [String: Any] }] }
        let id = core.perform("training.programs.save", ["name": "Righe inventate", "days": [day("Primo inventato", [0, 1, 2]), day("Secondo inventato", [3])]])?["id"].int ?? 0
        nav.openProgram = "\(id)"; nav.show(.trainPrograms); await tall(1500); await wait(1)
        let note = "Nota e settimane di "
        func rows() -> [String] { elements().filter { $0.label.hasPrefix(note) }.map { String($0.label.dropFirst(note.count)) } }
        /// I pulsanti della riga di quell'elemento, da sinistra.
        func line(_ right: (El) -> Bool) -> [NSAccessibilityProtocol] {
            let all = elements(); guard let y = all.first(where: right)?.node.accessibilityFrame().midY else { return [] }
            return all.map(\.node).filter { [.button, .checkBox].contains($0.accessibilityRole()) && abs($0.accessibilityFrame().midY - y) < 6 }.sorted { $0.accessibilityFrame().midX < $1.accessibilityFrame().midX }
        }
        func tap(_ n: NSAccessibilityProtocol?) async { if n?.accessibilityPerformPress() != true { check("righe scelte: trovo il comando", false) }; await wait() }
        func row(_ i: Int) -> [NSAccessibilityProtocol] { line { $0.label == note + names[i] } }
        func pick(_ i: Int) async { let r = row(i), n = r.firstIndex { $0.accessibilityLabel() == note + names[i] } ?? 0; await tap(n > 0 ? r[n - 1] : nil) }
        check("righe scelte: la scheda è aperta", rows() == names)
        await pick(1); await tap(row(1).dropLast(2).last); check("righe scelte: la seconda sale", rows() == [names[1], names[0], names[2], names[3]]); snap("riga-scelta-spostata")
        await press("Togli dalla scheda"); check("righe scelte: spostata, si toglie lei", rows() == [names[0], names[2], names[3]])
        await wait(1); await pick(2); await tap(row(0).last); await press("Togli dalla scheda"); check("righe scelte: tolta quella sopra, si toglie lei", rows() == [names[3]])
        await press("Annulla"); await press("Annulla"); check("righe scelte: si torna indietro", rows() == [names[0], names[2], names[3]])
        // La nota aperta: segue la riga che si sposta, e «Annulla» non la lascia su un altro esercizio.
        let field = "Nota: presa, tempo, variante"; func open() -> Bool { elements().contains { $0.label == field } }
        await press(note + names[2]); await wait(0.6); await tap(row(2).dropLast(2).last); check("nota aperta: segue la sua riga", open() && rows() == [names[2], names[0], names[3]])
        await press("Annulla"); await wait(0.6); snap("nota-annulla"); check("nota aperta: annullato lo spostamento, si chiude", !open() && rows() == [names[0], names[2], names[3]])
        await press(note + names[2]); await wait(1); await set(field, "Scritta per prova"); main?.makeFirstResponder(nil); await wait(1); await press("Annulla"); await wait(0.6)
        check("nota aperta: annullato il testo, resta la sua", open() && !elements().contains { $0.value == "Scritta per prova" }); await press("Chiudi"); await wait(0.6)
        await pick(3); await tap(line { $0.value == "Primo inventato" }.last); await press("Togli dalla scheda"); check("righe scelte: tolto il giorno sopra, si toglie lei", rows().isEmpty)
        await press("Salva"); await wait(1); core.perform("training.programs.delete", ["id": id])
    }

    /// Riscrivere lo stesso numero, un tasto alla volta, non passa da «1»: le serie scritte una per una restano. Un carico troppo grande non si accorcia.
    private static func sameNumber() async {
        let ex = core.get("training.exercises.list").array.first?["id"].int ?? 0
        let sets = [["reps_min": 8, "reps_max": 12, "rir": 1], ["reps_min": 6, "reps_max": 10, "rir": 0]]
        let id = core.perform("training.programs.save", ["name": "Numeri inventati", "days": [["name": "Giorno inventato", "exercises": [["exercise_id": ex, "sets": 2, "reps_min": 8, "reps_max": 12, "rir": 1, "rest_s": 95, "load_kg": 47, "set_list": sets] as [String: Any]]] as [String: Any]]])?["id"].int ?? 0
        func saved() -> J { core.get("training.programs.get", ["id": id])["days"].array.first?["exercises"].array.first ?? J(nil) }
        /// Un tasto alla volta, come sulla tastiera; poi si passa a un altro campo.
        func keys(_ old: String, _ new: String) async {
            func find(_ v: NSView) -> NSTextField? { (v as? NSTextField).flatMap { $0.isEditable && $0.stringValue == old ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
            guard let w = main, let f = w.contentView.flatMap(find) else { return check("stesso numero: trovo il campo «\(old)»", false) }
            w.makeFirstResponder(f); await wait(0.2); f.currentEditor()?.selectAll(nil)
            for c in new { await type(String(c)) }
            check("stesso numero: «\(new)» è scritto", f.stringValue == new); w.makeFirstResponder(nil); await wait(0.5)
        }
        nav.openProgram = "\(id)"; nav.show(.trainPrograms); await wait(1)
        check("stesso numero: ogni serie ha il suo obiettivo", saved()["set_list"].array.count == 2)
        await keys("12", "12"); await keys("47", "950"); await press("Salva"); await wait(1); snap("stesso-numero")
        check("stesso numero: gli obiettivi delle serie restano", saved()["set_list"].array.count == 2 && saved()["reps_max"].int == 12 && saved()["load_kg"].double == 950)
        // Oltre i 1000 chili il nucleo rifiuta: non si salva un numero accorciato, e la pagina dice perché.
        await keys("950", "5000"); await press("Salva"); await wait(1); snap("carico-rifiutato")
        check("carico: 5000 non diventa un altro numero, e si dice", saved()["load_kg"].double == 950 && !has("Salvato") && elements().contains { ($0.label + $0.value).contains("carico") && ($0.label + $0.value).contains("1000") })
        await keys("5000", "60"); await keys("12", "13"); await press("Salva"); await wait(1)
        check("numero cambiato: le serie diventano tutte uguali", saved()["set_list"].array.isEmpty && saved()["reps_max"].int == 13)
        // Salvata, il numero di prima è solo un numero: le serie tolte non ricompaiono.
        await keys("13", "12"); await press("Salva"); await wait(1)
        check("numero cambiato e salvato: le serie di prima non tornano", saved()["set_list"].array.isEmpty && saved()["reps_max"].int == 12)
        core.perform("training.programs.delete", ["id": id])
    }

    /// «Modifica in blocco» con gli stessi numeri: le serie una per una restano; con un numero diverso si tolgono.
    private static func sameInBulk() async {
        let ex = core.get("training.exercises.list").array.first?["id"].int ?? 0
        let sets = [["reps_min": 8, "reps_max": 12, "rir": 1], ["reps_min": 6, "reps_max": 10, "rir": 0]]
        let id = core.perform("training.programs.save", ["name": "Blocco inventato", "days": [["name": "Giorno inventato", "exercises": [["exercise_id": ex, "sets": 2, "reps_min": 8, "reps_max": 12, "rir": 1, "rest_s": 95, "set_list": sets] as [String: Any]]] as [String: Any]]])?["id"].int ?? 0
        func saved() -> J { core.get("training.programs.get", ["id": id])["days"].array.first?["exercises"].array.first ?? J(nil) }
        func bulk(_ values: [(String, String)]) async {
            // Dopo «Salva» la scelta delle righe riparte da zero.
            let all = elements(), note = all.first { $0.label.hasPrefix(L10n.s("Nota e settimane di")) || $0.label.hasPrefix("Nota e settimane di") }?.node.accessibilityFrame() ?? .zero
            let box = all.map(\.node).filter { [.button, .checkBox].contains($0.accessibilityRole()) && abs($0.accessibilityFrame().midY - note.midY) < 6 && $0.accessibilityFrame().midX < note.midX }.max { $0.accessibilityFrame().midX < $1.accessibilityFrame().midX }
            check("blocco: scelgo la riga", box?.accessibilityPerformPress() == true); await wait(0.6)
            await press("Modifica in blocco…"); await wait(0.8); for (k, v) in values { await set(k, v) }
            main?.makeFirstResponder(nil); await wait(0.4); snap("blocco-\(values.count)"); await press("Applica"); await wait(0.6); await press("Salva"); await wait(1)
        }
        nav.openProgram = "\(id)"; nav.show(.trainPrograms); await wait(1)
        await bulk([("Serie", "2"), ("Ripetizioni minime", "8"), ("Ripetizioni massime", "12"), ("RIR", "1"), ("Pausa (s)", "70")])
        check("blocco: stessi numeri, gli obiettivi delle serie restano", saved()["set_list"].array.count == 2 && saved()["rest_s"].int == 70)
        await bulk([("Ripetizioni minime", "8"), ("Ripetizioni massime", "13")])
        check("blocco: un numero diverso, le serie diventano uguali", saved()["set_list"].array.isEmpty && saved()["reps_max"].int == 13)
        core.perform("training.programs.delete", ["id": id])
    }

    /// Cardio: senza toccare «Quando» l'attività finisce all'apertura del modulo; toccato, comincia all'ora scritta, anche se è adesso.
    private static func cardioStart() async {
        let t0 = Date(timeIntervalSince1970: 1_796_400_000)
        check("cardio: due minuti o due ore per compilare, l'inizio non cambia", CardioForm.begun(t0, seconds: 2400, chosen: false) == t0.addingTimeInterval(-2400) && CardioForm.begun(t0, seconds: 2400, chosen: true) == t0)
        func rows() -> [Int: Date] { Dictionary(core.get("cardio.list", ["limit": 500]).array.compactMap { a in a["id"].int.flatMap { i in CardioForm.stamp.date(from: String(a["started_at"].str.prefix(19))).map { (i, $0) } } }, uniquingKeysWith: { a, _ in a }) }
        /// Salva 40 minuti e dice l'inizio scritto nell'archivio.
        func saved(_ touch: () async -> Void) async -> Date? {
            let was = rows(); await press("Registra cardio"); await wait(0.8); await set("Durata (minuti)", "40"); await touch(); await press("Salva"); await wait(1)
            let new = rows().first { was[$0.key] == nil }
            if let i = new?.key { core.perform("training.workout.delete", ["id": i]) }
            nav.show(.trainHome); await wait(0.8); nav.show(.trainCardio); await wait(1); return new?.value
        }
        nav.show(.trainCardio); await wait(1)
        let open = Date(), a = await saved {}
        check("cardio: «Quando» non toccato, l'inizio è l'apertura meno la durata", a.map { abs($0.timeIntervalSince(open) + 2400) < 5 } ?? false)
        // A meno di 90 secondi da adesso: prima si toglieva comunque la durata.
        let now = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 20).rounded())
        let b = await saved {
            func find(_ v: NSView) -> NSDatePicker? { v as? NSDatePicker ?? v.subviews.lazy.compactMap(find).first }
            guard let d = main?.contentView.flatMap(find) else { return check("cardio: trovo «Quando»", false) }
            d.dateValue = now; d.sendAction(d.action, to: d.target); await wait(0.6)
        }
        check("cardio: «Quando» toccato, l'inizio è l'ora scritta", b.map { abs($0.timeIntervalSince(now)) < 61 } ?? false); print("   \(String(describing: a)) \(String(describing: b)) \(now)")
    }

    /// Uscendo con Esc da un modulo più lungo della finestra, la domanda sulle modifiche deve comparire dove si guarda.
    private static func askedInView() async {
        let size = main?.contentView?.frame.size ?? .zero; main?.setContentSize(NSSize(width: 1440, height: 520)); nav.show(.trainCardio); await wait(1.2)
        await press("Registra cardio"); await wait(0.6); await set("Durata (minuti)", "40"); await type("\u{1b}", 53); await wait(1.2); snap("modulo-lungo-chiede")
        let asked = elements().first { $0.label == "Hai modifiche non salvate." || $0.value == "Hai modifiche non salvate." }?.node.accessibilityFrame()
        check("modulo lungo: la domanda si vede", asked.flatMap { f in main.map { $0.convertToScreen($0.contentView?.frame ?? .zero).contains(f) } } ?? false)
        let u = DeskUnfold.shared
        await press("Continua a scrivere"); await wait(0.6); await press("Chiudi"); await wait(0.6)
        check("cardio: «Chiudi» chiede, come Esc", u.layers.count == 1 && has("Hai modifiche non salvate."))
        await press("Scarta"); await wait(0.6); check("cardio: «Scarta» chiude", u.layers.isEmpty)
        await press("Registra cardio"); await wait(0.6); await press("Chiudi"); await wait(0.6)
        check("cardio: senza modifiche «Chiudi» non chiede", u.layers.isEmpty && !has("Hai modifiche non salvate."))
        main?.setContentSize(size); await wait(1); await measureAsks()
    }

    /// «36.612» in una misura di Salute: si chiede, e finché non si sceglie non si salva.
    private static func measureAsks() async {
        func saves() -> Bool { elements().contains { $0.label == L10n.s("Salva") && $0.enabled } }
        func mine() -> [Double] { core.get("health.measurements.list").array.compactMap { $0["value"].double }.filter { $0 == 777.612 || $0 == 777612 } }
        nav.show(.todayDay); await wait(); nav.ask(.measure); await wait(1)
        await set("Massima", "777.612"); await set("Minima", "80"); snap("misura-ambigua")
        check("misura: un numero ambiguo si chiede e non si salva", has("«777.612» è 777612 o 777 virgola 612? Scegli, poi salva.") && !saves() && mine().isEmpty)
        await press("777 virgola 612"); await wait(0.4); check("misura: scelto, la domanda sparisce", saves() && !has("«777.612» è 777612 o 777 virgola 612? Scegli, poi salva."))
        await press("Salva"); await wait(0.6); check("misura: si salva ciò che si è scelto \(mine())", mine() == [777.612])
        for m in core.get("health.measurements.list").array where m["value"].double == 777.612 { core.perform("health.measurements.delete", ["id": m["id"].int ?? 0]) }
    }

    /// Un pasto salvato con i grammi cambiati e non salvati non entra nel diario con quelli di prima.
    private static func savedMeal() async {
        let food = core.perform("nutrition.foods.save", ["name": "Cibo del pasto inventato", "kcal": 100])?["id"].int ?? 0
        core.perform("nutrition.meals.save", ["name": "A pasto cambiato", "items": [["food_id": food, "grams": 83]]])
        func diary() -> [Double] { core.get("nutrition.diary.day", ["date": core.today])["meals"].array.flatMap { $0["items"].array }.filter { $0["name"].str == "Cibo del pasto inventato" }.compactMap { $0["grams"].double } }
        func on() -> Bool { elements().contains { $0.label == "Aggiungi" && $0.enabled } }
        nav.dayOffset = 0; nav.show(.nutSaved); await wait(1); await press("Pasti salvati"); await wait(); await choose { elements().contains { $0.value == "A pasto cambiato" } }
        await rewrite("83", "77"); if on() { await press("Aggiungi") }; await wait(0.6); snap("pasto-cambiato")
        check("pasto salvato: con i grammi cambiati non si aggiunge, e dice perché", diary().isEmpty && !on() && has("Salva le modifiche, poi aggiungi il pasto."))
        await press("Salva"); await wait(1); check("pasto salvato: salvato, si può aggiungere", on())
        await press("Aggiungi"); await wait(0.6); check("pasto salvato: nel diario i grammi nuovi", diary() == [77])
    }

    /// Ricette e pasti: cambiando riga, tipo, pagina o con «Nuovo» le modifiche restano, e non finiscono su un'altra voce.
    private static func savedDrafts() async {
        let food = core.perform("nutrition.foods.save", ["name": "Cibo delle bozze inventato", "kcal": 100])?["id"].int ?? 0, one = [["food_id": food, "grams": 41]]
        let a = core.perform("nutrition.meals.save", ["name": "A bozza inventata", "items": one])?["id"].int ?? 0, b = core.perform("nutrition.meals.save", ["name": "B altra inventata", "items": one])?["id"].int ?? 0
        let r = core.perform("nutrition.recipes.save", ["name": "A ricetta bozza inventata", "servings": 2, "items": one])?["id"].int ?? 0
        func field(_ s: String) -> Bool { elements().contains { $0.node.accessibilityRole() == .textField && $0.value == s } }
        // «Ricette» è anche il nome della pagina: si preme finché il tipo non cambia davvero.
        func kind(_ s: String, _ new: String) async {
            for n in 0..<elements().filter({ $0.label == s && $0.enabled }).count where !elements().contains(where: { $0.label == new }) { await press(s, n); await wait(0.5) }
            check("bozze: «\(s)» è il tipo scelto", elements().contains { $0.label == new })
        }
        func stored() -> String { core.get("nutrition.meals.get", ["id": a])["name"].str }
        let back = "Modifiche non ancora salvate, riprese da dove eri."
        nav.savedDrafts = [:]; nav.show(.nutHome); await wait(0.8); nav.show(.nutSaved); await wait(1); await kind("Pasti salvati", "Nuovo pasto"); await wait(); await choose { field("A bozza inventata") }
        await rewrite("A bozza inventata", "A bozza cambiata"); await rewrite("41", "43"); main?.makeFirstResponder(nil); await wait(0.5)
        await choose { field("B altra inventata") }; check("bozza del pasto: l'altra riga è la sua", field("B altra inventata") && field("41") && !has(back) && nav.savedDrafts.count == 1)
        await choose { field("A bozza cambiata") }; snap("bozza-pasto")
        check("bozza del pasto: tornando si riprende, e si dice", field("A bozza cambiata") && field("43") && has(back) && stored() == "A bozza inventata")
        await kind("Ricette", "Nuova ricetta"); await wait(0.8); await kind("Pasti salvati", "Nuovo pasto"); await wait(0.8); await choose { field("A bozza cambiata") }
        check("bozza del pasto: resta cambiando tipo", field("A bozza cambiata") && field("43"))
        // Un numero ancora nel campo quando si preme «Nuovo pasto».
        await rewrite("43", "47"); await press("Nuovo pasto"); await wait(0.8); check("bozza del pasto: quello nuovo parte vuoto", field("") && !field("47") && !has(back))
        await rewrite("", "Nuovo a metà inventato"); await wait(0.4); nav.show(.nutHome); await wait(0.8); nav.show(.nutSaved); await wait(1); await kind("Pasti salvati", "Nuovo pasto"); await wait(0.6); await choose { field("A bozza cambiata") }
        check("bozza del pasto: resta cambiando pagina, con l'ultimo numero", field("47") && has(back))
        await press("Nuovo pasto"); await wait(0.8); check("bozza del pasto: anche quello nuovo si riprende", field("Nuovo a metà inventato") && has(back))
        await press("Annulla"); await wait(0.5); check("bozza del pasto: «Annulla» la toglie", !field("Nuovo a metà inventato") && nav.savedDrafts["m0"] == nil)
        await choose { field("A bozza cambiata") }; await press("Salva"); await wait(0.8)
        check("bozza del pasto: salvata, va via", stored() == "A bozza cambiata" && core.get("nutrition.meals.get", ["id": a])["items"][0]["grams"].double == 47 && nav.savedDrafts.isEmpty && !has(back))
        // La voce cambia altrove mentre c'è una bozza.
        await kind("Ricette", "Nuova ricetta"); await wait(0.8); await choose { field("A ricetta bozza inventata") }; await rewrite("A ricetta bozza inventata", "A ricetta mia"); await wait(0.4); nav.show(.nutHome); await wait(0.8)
        core.perform("nutrition.recipes.save", ["id": r, "name": "A ricetta di altri", "servings": 2, "items": one]); nav.show(.nutSaved); await wait(1); await choose { field("A ricetta mia") }; snap("bozza-ricetta-altrove")
        check("bozza della ricetta: cambiata altrove, si dice", field("A ricetta mia") && has("Questa voce è cambiata altrove. Se salvi, vale la tua versione."))
        await press("Annulla"); await wait(0.5); check("bozza della ricetta: «Annulla» mostra quella di adesso", field("A ricetta di altri") && nav.savedDrafts.isEmpty)
        nav.show(.nutHome); await wait(0.5); core.perform("nutrition.recipes.delete", ["id": r]); for m in [a, b] { core.perform("nutrition.meals.delete", ["id": m]) }; core.perform("nutrition.foods.delete", ["id": food])
    }

    /// «Registra fra i pasti»: se sparisce una voce prevista si chiede, e ciò che resta fuori si dice.
    private static func planAsks() async {
        let day = MacFmt.shift(core.today, days: 60 * 7), f = ["Piano a schermo inventato", "Previsto a schermo inventato"].map { core.perform("nutrition.foods.save", ["name": $0, "kcal": 100])?["id"].int ?? 0 }
        sql("INSERT INTO plan_items (date, meal, name, grams, food_id) VALUES ('\(day)', 'Pranzo', 'Piano a schermo inventato', 80, \(f[0])), ('\(day)', 'Cena', 'Fuori catalogo inventato', 50, NULL);")
        core.perform("nutrition.diary.add", ["date": day, "meal": "Pranzo", "planned": true, "items": [["food_id": f[1], "grams": 30]]])
        func all() -> [J] { core.get("nutrition.diary.day", ["date": day])["meals"].array.flatMap { $0["items"].array } }
        func names() -> [String] { all().map { $0["name"].str } }
        func log(_ name: String) async {
            func table(_ v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(table).first }
            guard let t = main?.contentView.flatMap(table) else { return check("piano a schermo: trovo l'elenco", false) }
            // Le intestazioni non si scelgono: restano le due voci, il pranzo e poi la cena.
            var rows: [Int] = []
            for r in 0..<t.numberOfRows { t.selectRowIndexes([r], byExtendingSelection: false); await wait(0.3); if t.delegate?.tableView?(t, shouldSelectRow: r) ?? true, has("1 selezionata") { rows.append(r) }; t.deselectAll(nil); await wait(0.2) }
            check("piano a schermo: si scelgono solo le voci, non i titoli (\(rows.count))", rows.count == 2)
            guard let i = name == "Cena" ? rows.last : rows.first else { return check("piano a schermo: trovo la riga", false) }
            t.selectRowIndexes([i], byExtendingSelection: false); await wait(0.6); await press("Registra fra i pasti"); await wait(1)
        }
        core.refresh(); nav.weekOffset = 60; nav.show(.nutPlan); await wait(1.5); await log("Pranzo"); snap("piano-chiede")
        func said(_ s: String) -> Bool { func find(_ v: NSView) -> Bool { (v as? NSTextField)?.stringValue.contains(s) ?? false || v.subviews.contains(where: find) }; return main?.attachedSheet?.contentView.map(find) ?? false }
        check("piano a schermo: prima chiede, e dice quale voce sparisce", said("Previsto a schermo inventato") && names() == ["Previsto a schermo inventato"])
        await alertButton("Annulla"); check("piano a schermo: «Annulla» non tocca niente", main?.attachedSheet == nil && names() == ["Previsto a schermo inventato"])
        await press("Registra fra i pasti"); await wait(1); await alertButton("Registra e togli"); check("piano a schermo: confermato, si registra", names() == ["Piano a schermo inventato"] && has("Registrato 1 alimento fra i pasti."))
        await press("Registra fra i pasti"); await wait(1); check("piano a schermo: la seconda volta lo dice", main?.attachedSheet == nil && has("Quei pasti sono già registrati."))
        await log("Cena"); snap("piano-fuori-catalogo"); check("piano a schermo: dice che cosa è rimasto fuori", has("Non registrati, perché non sono in catalogo: Fuori catalogo inventato.") && !has("Quei pasti sono già registrati."))
        await press("Sostituisci…"); await wait(1); let asks = has("Sostituisci l'alimento")
        nav.weekOffset = 61; await wait(1); check("piano a schermo: cambiando settimana «Sostituisci» si chiude", asks && !has("Sostituisci l'alimento"))
        check("piano a schermo: cambiando settimana non resta scelto niente", !has("1 selezionata") && has("Seleziona una o più righe per agire sui pasti."))
        for x in all() { core.perform("nutrition.diary.delete", ["id": x["id"].int ?? 0]) }
        nav.weekOffset = 0; sql("DELETE FROM plan_items WHERE date = '\(day)';"); for x in f { core.perform("nutrition.foods.delete", ["id": x]) }; core.refresh(); await wait(0.5)
    }

    /// Una notte scritta come nuova su una che c'è già: gli orari restano se tornano, altrimenti si dice prima.
    private static func newNight() async {
        let day = core.today, before = JournalCheckin.sleep(core, day).dict.filter { ["date", "minutes", "start_at", "end_at", "source"].contains($0.key) && !($0.value is NSNull) }
        func put() { core.perform("sleep.save", ["date": day, "start_at": MacFmt.shift(day, days: -1) + "T23:30:00", "end_at": day + "T07:00:00", "source": "phone"]) }
        func night() -> J { JournalCheckin.sleep(core, day) }
        func write(_ h: String, _ m: String, save: Bool, _ name: String) async -> Bool {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = NSHostingView(rootView: MeasureForm(id: 0, kind: "sleep") {}.background(.background).environmentObject(core).environmentObject(nav)); w.orderBack(nil); chosen = w; await wait(0.8)
            await set("Ore", h); await set("Minuti", m); await wait(0.4); snap(name); let said = has(SleepTimes.note); if save { await press("Salva"); await wait(0.6) }; chosen = nil; w.orderOut(nil); return said
        }
        put(); let near = await write("7", "10", save: true, "notte-nuova-orari")
        check("notte nuova su una che c'è: gli orari tornano, e restano", !near && night()["minutes"].int == 430 && night()["start_at"].str.hasSuffix("T23:30:00") && night()["end_at"].str == day + "T07:00:00")
        put(); let far = await write("4", "0", save: false, "notte-nuova-avviso"); check("notte nuova su una che c'è: se gli orari non tornano si dice prima", far && night()["minutes"].int == 450)
        core.perform("sleep.delete", ["date": day]); if before["date"] != nil, before["source"] as? String != "health" { core.perform("sleep.save", before) }; await wait(0.4)
    }

    /// Una vista sola in una finestra di prova, come `newNight`.
    private static func alone(_ v: some View, _ work: @MainActor () async -> Void) async {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: v.background(.background).environmentObject(core).environmentObject(nav).environmentObject(CraftRouter())); w.orderBack(nil); chosen = w; await wait(0.8)
        await work(); chosen = nil; w.orderOut(nil)
    }

    /// «Correggi alimento»: la marca non ha un campo, e salvando resta. Se l'alimento non si legge, non si salva sopra.
    private static func foodBrand() async {
        guard let id = core.perform("nutrition.foods.save", ["name": "Biscotti inventati", "brand": "Marca inventata", "kcal": 450])?["id"].int else { return check("correggi alimento: premessa", false) }
        func food() -> J { core.get("nutrition.foods.get", ["id": id]) }
        await alone(NutNewFoodScreen(route: NutRoute("nuovo~edit=\(id)"))) { await press("Salva le correzioni"); await wait(0.6) }
        check("correggi alimento: la marca resta", food()["brand"].str == "Marca inventata" && food()["kcal"].double == 450)
        core.perform("nutrition.foods.delete", ["id": id]); core.failure = nil
        await alone(NutNewFoodScreen(route: NutRoute("nuovo~edit=\(id)"))) { check("correggi alimento: se non si legge si dice, e non si salva", has(CoreStore.unread) && elements().first { $0.label == L10n.s("Salva le correzioni") }?.enabled != true) }
        core.failure = nil
    }

    /// Una voce rapida con dell'alcol: tolte le calorie, quelle calcolate lo contano ancora.
    private static func quickAlcohol() async {
        guard let id = core.perform("nutrition.diary.quick_save", ["date": core.today, "meal": "Cena", "label": "Voce inventata", "kcal": 200, "carbs": 4, "alcohol": 10])?["id"].int else { return check("voce rapida con alcol: premessa", false) }
        await alone(MacQuickEntrySheet(date: core.today, existing: J(["quick_id": id])) {}) { await set("kcal", "0"); main?.makeFirstResponder(nil); await wait(0.3); await press("Salva"); await wait(0.6) }
        let q = core.get("nutrition.diary.quick_get", ["id": id])
        check("voce rapida con alcol: ricalcolata dai macro, l'alcol conta ancora", q["kcal"].double == 86 && q["alcohol"].double == 10)
        core.perform("nutrition.diary.quick_delete", ["id": id]); core.failure = nil
    }

    /// Una chat lunga che passa a un altro programma: gli allegati dei messaggi rimasti fuori non partono, per la risposta e per i pareri.
    private static func leftOut() {
        func file(_ n: String) -> AssistantFile { AssistantFile(name: n, sort: .pdf, bytes: 1, stored: n) }
        func said(_ n: String, _ size: Int) -> AssistantMessage { AssistantMessage(author: .person, text: String(repeating: "x", count: size), at: Date(), files: [file(n)]) }
        let long = (1...12).map { said("inventato-\($0).pdf", 7_000) }, r = AssistantPrompt.recap(long[...])
        check("chat lunga: partono solo gli allegati dei messaggi raccontati", r.left > 0 && r.files.map(\.name) == (r.left + 1...12).map { "inventato-\($0).pdf" } && !r.text.contains("inventato-\(r.left).pdf"))
        let short = (1...3).map { said("inventato-\($0).pdf", 10) }, s = AssistantPrompt.recap(short[...])
        check("chat corta: gli allegati partono tutti", s.left == 0 && s.files.count == 3 && AssistantPrompt.recap([]).files.isEmpty)
    }

    /// Un totale scritto a mano che non si riesce a leggere non si sostituisce.
    private static func totalRead() {
        let a: [String: Any] = ["from": "2021-03-04", "to": "2021-03-04"], free = !core.handTotal("nutrition.totals.list", a) && core.writtenTotal("nutrition.totals.list", a) == false
        core.perform("nutrition.totals.save", ["date": "2021-03-04", "source": "manual", "kcal": 1900]); let there = core.handTotal("nutrition.totals.list", a) && core.writtenTotal("nutrition.totals.list", a) == true; core.failure = nil
        sql("ALTER TABLE day_totals RENAME TO day_totals_prova"); core.refresh(); let blind = core.handTotal("nutrition.totals.list", a) && core.writtenTotal("nutrition.totals.list", a) == nil, said = core.failure != nil
        sql("ALTER TABLE day_totals_prova RENAME TO day_totals"); core.refresh(); core.failure = nil
        check("totale a mano: se non si legge non si salva sopra, e si dice", free && there && blind && said); core.perform("nutrition.totals.delete", ["date": "2021-03-04", "source": "manual"])
    }

    /// Un check-in a metà: chiusa la finestra si riprende in quella nuova, e uscendo dall'app si chiede.
    private static func closedWindow() async {
        let old = nav!, day = core.today, note = "BOZZA-INVENTATA-731", real = DeskQuitAsk.leaves; var asked: [String] = []; defer { DeskQuitAsk.leaves = real }
        func quit(_ yes: Bool) -> NSApplication.TerminateReply? { asked = []; DeskQuitAsk.leaves = { asked = $0; return yes }; return NSApp.delegate?.applicationShouldTerminate?(NSApp) }
        old.mindDrafts = [:]; old.savedDrafts = [:]; check("uscita: senza bozze non si chiede", quit(false) == .terminateNow && asked.isEmpty)
        var d = PsycheDraft(core.get("mind.checkin.get", ["date": day])["checkin"], sleep: JournalCheckin.sleep(core, day)); d.note = note; old.mindDrafts[day] = d
        check("uscita: con un check-in a metà si chiede, e si può restare", quit(false) == .terminateCancel && asked == [L10n.s("Un check-in del Diario non è ancora salvato. Se esci, si perde.")])
        check("uscita: scelto di uscire, si esce", quit(true) == .terminateNow)
        let size = main?.contentView?.frame.size ?? NSSize(width: 1440, height: 1000); main?.close(); await wait(1.5)
        check("finestra chiusa: l'app resta e la bozza conta ancora", main == nil && quit(false) == .terminateCancel)
        // ⌘N, come farebbe la persona.
        func new(_ m: NSMenu?) -> (NSMenu, Int)? { for (i, x) in (m?.items ?? []).enumerated() { if x.keyEquivalent == "n", x.keyEquivalentModifierMask == .command { return (m!, i) }; if let y = new(x.submenu) { return y } }; return nil }
        if let (m, i) = new(NSApp.mainMenu) { m.performActionForItem(at: i) } else { check("finestra chiusa: trovo il comando per una nuova", false) }; await wait(3)
        guard let w = main else { return check("finestra chiusa: se ne apre una nuova", false) }
        guard let new = MacNavigator.all.allObjects.first(where: { $0 !== old && $0.main }) else { return check("finestra chiusa: la nuova ha il suo stato", false) }
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.setContentSize(size); nav = new; await wait(0.6)
        nav.show(.mindHome); await wait(1.5); snap("bozza-finestra-nuova")
        check("finestra chiusa: in quella nuova il check-in riprende", nav.mindDrafts[day]?.note == note && has(note) && old.mindDrafts.isEmpty)
        // Una finestra di una sola vista chiusa a metà: la riprende la stessa vista riaperta, o la finestra principale cambiando pagina.
        nav.mindDrafts = [:]; nav.show(.todayDay); await wait(0.8)
        let apart = MacNavigator(); apart.mindDrafts[day] = d; apart.close(); let other = MacNavigator.opened(.training), again = MacNavigator.opened(.mind)
        check("finestra di una vista: riaperta riprende la bozza, e solo nella sua area", other.mindDrafts.isEmpty && again.mindDrafts[day]?.note == note && apart.mindDrafts.isEmpty)
        again.close(); nav.show(.mindHome); await wait(1.5)
        check("finestra di una vista: la principale riprende la bozza aprendo il Diario", nav.mindDrafts[day]?.note == note && has(note) && again.mindDrafts.isEmpty)
        // Due finestre chiuse con una bozza dello stesso giorno: la nuova riprende l'ultima chiusa, e l'altra non si perde.
        var e = d; e.note = "BOZZA-INVENTATA-732"; let one = MacNavigator(), two = MacNavigator(); one.mindDrafts[day] = d; two.mindDrafts[day] = e; one.close(); two.close()
        let first = MacNavigator.opened(), second = MacNavigator.opened()
        check("due finestre chiuse con lo stesso giorno: nessuna bozza si perde", first.mindDrafts[day]?.note == e.note && second.mindDrafts[day]?.note == note)
        first.mindDrafts = [:]; second.mindDrafts = [:]
        nav.mindDrafts = [:]; nav.show(.todayDay); await wait(0.8); check("uscita: tolta la bozza non si chiede più", quit(false) == .terminateNow)
    }

    /// Con `-AppleLanguages "(en)"`: le pagine dei testi corretti, da guardare, e nessuna delle parole italiane di prima.
    private static func english() async {
        core.perform("health.deadlines.save", ["title": "Invented check", "kind": "Controllo", "due": "2027-02-01", "precision": "month"])
        core.perform("health.deadlines.save", ["title": "Invented visit", "kind": "Controllo", "due": "2026-12-20"])
        if let f = core.get("nutrition.foods.list").array.first?["id"].int { core.perform("nutrition.recipes.save", ["name": "Invented soup", "servings": 1, "items": [["food_id": f, "grams": 150]]]) }
        UndoCenter.shared.offer(core, name: "Invented") {}; nav.show(.moreHome); await wait(1)
        check("inglese: dopo un'eliminazione si rimette con «Undo», non «Cancel»", elements().contains { $0.label == "Undo" } && !elements().contains { $0.label == "Cancel" }); UndoCenter.shared.close(core)
        check("inglese: rimesso com'era è «Undone», un appuntamento annullato «Canceled»", L10n.s("undo.done") == "Undone" && L10n.s("Annullato") == "Canceled" && L10n.s("import.cancel") == "Cancel import")
        let was = ["senza data", "invariato", "selezionat", "letture", "anteprime", "modifiche", "a porzione", "porz.", "Scheda importata", "Ricetta"]
        for v in [MacView.healthDeadlines, .aiLog, .nutSaved, .nutPlan, .trainPrograms, .trainProgress, .trainMeasures, .nutGoals, .moreHome] {
            nav.show(v); await wait(1.5)
            if v == .nutPlan { // una riga scelta, perché compaia «1 selezionata»
                func table(_ v: NSView) -> NSTableView? { v as? NSTableView ?? v.subviews.lazy.compactMap(table).first }
                if let t = main?.contentView.flatMap(table) {
                    // Le prime righe sono i titoli del giorno e del pasto, che non contano come scelti: si scende fino a un alimento.
                    for i in 0..<min(t.numberOfRows, 6) { t.selectRowIndexes([i], byExtendingSelection: false); await wait(0.5); if elements().contains(where: { $0.label == "1 selected" }) { break } }
                }
                check("inglese: una riga scelta si dice", elements().contains { $0.label == "1 selected" })
            }
            if v == .aiLog { check("inglese: il registro conta al singolare", ["preview", "change"].allSatisfy { w in elements().contains { $0.label == w || $0.label.hasSuffix(" " + w) } }) }
            snap("en-\(v.rawValue)")
            let left = elements().map(\.label).filter { l in was.contains { l.contains($0) } }; if !left.isEmpty { print("  ", left.prefix(5)) }
            check("inglese: \(v.rawValue), nessuna delle parole di prima", left.isEmpty)
        }
        // Due pezzi che stanno dietro un menu: si disegnano da soli.
        func draw(_ v: some View, _ size: NSSize, _ name: String) async -> NSView? {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = NSHostingView(rootView: v.environmentObject(core).environmentObject(router).background(.white)); w.orderBack(nil); await wait(1.2)
            if let dir = CraftLaunch.value("--desk-check"), let c = w.contentView, let rep = c.bitmapImageRepForCachingDisplay(in: c.bounds) { c.cacheDisplay(in: c.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png")) }
            w.orderOut(nil); return w.contentView
        }
        func fields(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(fields) }
        let sheet = await draw(MacImportSheet(done: { _ in }).padding(24), NSSize(width: 620, height: 420), "en-scheda-importata")
        check("inglese: il nome della scheda importata", sheet.map { fields($0).contains("Imported program") } ?? false)
        _ = await draw(ProgressionScreen(onClose: {}), NSSize(width: 480, height: 640), "en-progressione")
        print("   numeri:", Fmt.typed(2.5, digits: 1), "| nome:", String(localized: "Scheda importata (nome)")); check("inglese: i decimali sono scritti allo stesso modo in tutti i campi", Fmt.typed(2.5, digits: 1) == 2.5.formatted(.number) && Fmt.read("2.5") == 2.5 && Fmt.read("2,5") == 2.5)
        check("inglese: carico invariato", L10n.s("invariato") == "unchanged")
    }
}
#endif
