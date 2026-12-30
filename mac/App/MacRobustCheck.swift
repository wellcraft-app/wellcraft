#if DEBUG && os(macOS)
import SwiftUI
import PDFKit
import ImageIO

/// Ciò che non deve bloccare la finestra, restare vivo, uscire di nascosto o sparire senza dirlo. Tutto inventato.
extension MacDeskCheck {
    static func robust() async {
        export(); pictures(); sameName(); minutes(); recording()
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
        let fast = NutFastReminders.window(core), before = MoreData.reminded
        check("avvisi: digiuno e farmaco ci sono", fast.on && fast.from == "12:00" && fast.to == "20:00" && alerts() > 0)
        do { try MoreData.wipeEverything(core) } catch { check("recupero: cancella tutto \(error)", false) }
        check("recupero: cancellato tutto, si ferma", TrainingRuntime.shared.restEnd == nil)
        check("avvisi: cancellato tutto, si rifanno e non ne resta nessuno", MoreData.reminded == before + 1 && !NutFastReminders.window(core).on && alerts() == 0)
        TrainingRuntime.shared.adjustRest(15)
        check("recupero: non si riscrive", core.taGet("rest").isNull); TrainingRuntime.shared.skipRest()
        do { try MoreData.importAll(core, data: data) } catch { check("recupero: si torna ai dati di prova", false) }
        check("avvisi: sostituiti i dati, si rifanno", MoreData.reminded == before + 2)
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
}
#endif
