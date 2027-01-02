#if DEBUG && os(iOS)
import SwiftUI
import UserNotifications

/// Le correzioni della 1.0.1 sul telefono, con dati inventati: `--demo --prova-correzioni <file>`. Avvisi, importazione, bozze, timer e
/// «Cancella tutto» quando qualcosa non riesce. Le immagini vanno accanto al file.
@MainActor enum PhoneFixesCheck {
    private static var out: [String] = [], bad = 0
    private static var core: CoreStore { .shared }
    private static func check(_ what: String, _ ok: Bool) { if !ok { bad += 1 }; out.append((ok ? "OK  " : "NO  ") + what); if let f = CraftLaunch.value("--prova-correzioni") { try? out.joined(separator: "\n").write(toFile: f, atomically: true, encoding: .utf8) } }
    private static func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    static func start() {
        guard let file = CraftLaunch.value("--prova-correzioni"), CraftLaunch.args.contains("--demo") else { return }
        let dir = URL(fileURLWithPath: file).deletingLastPathComponent()
        Task { @MainActor in
            await wait(5)
            #if !WC_STORE
            await alerts()
            #endif
            words(dir); together(); drafts(); ReviewFixesCheck.run(core, sql: sql, check: check); ReviewFixesCheck.moved(core, check); await ReviewFixesCheck.turns(check); await timer(dir); await card(); await wipe(dir)
            out.append("FINE: \(out.filter { $0.hasPrefix("OK") }.count) riusciti, \(bad) no")
            try? out.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
    }

    /// Un guasto finto nell'archivio di prova: lo mette la libreria di sistema, non il nucleo.
    private static func sql(_ s: String) {
        typealias Open = @convention(c) (UnsafePointer<CChar>, UnsafeMutablePointer<OpaquePointer?>) -> Int32
        typealias Exec = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, OpaquePointer?, OpaquePointer?, OpaquePointer?) -> Int32
        typealias Close = @convention(c) (OpaquePointer?) -> Int32
        guard let lib = dlopen("/usr/lib/libsqlite3.dylib", RTLD_NOW | RTLD_LOCAL), let o = dlsym(lib, "sqlite3_open"), let e = dlsym(lib, "sqlite3_exec"), let c = dlsym(lib, "sqlite3_close") else { return check("guasto finto: libreria", false) }
        var db: OpaquePointer?
        let ok = unsafeBitCast(o, to: Open.self)(core.openedPath, &db) == 0 && unsafeBitCast(e, to: Exec.self)(db, s, nil, nil, nil) == 0
        _ = unsafeBitCast(c, to: Close.self)(db); if !ok { check("guasto finto: \(s.prefix(40))", false) }
    }
    private static var scene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
    private static func snap(_ dir: URL, _ name: String) {
        guard let w = scene?.keyWindow else { return }
        try? UIGraphicsImageRenderer(bounds: w.bounds).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }.pngData()?.write(to: dir.appendingPathComponent("correzioni-\(name).png"))
    }
    /// L'avviso aperto, se c'è.
    private static var alert: UIAlertController? {
        var v = scene?.windows.compactMap(\.rootViewController).first { $0.presentedViewController != nil }
        while let p = v?.presentedViewController { if let a = p as? UIAlertController { return a }; v = p }
        return nil
    }
    private static func close() async { core.failure = nil; await wait(1); if let a = alert { a.dismiss(animated: false); await wait(1) } }

    /// Le parole di tutte le notifiche, nella lingua dell'app. Accanto al file resta l'elenco, per le immagini della schermata bloccata.
    private static func words(_ dir: URL) {
        let en = !L10n.isItalian, now = MoreReminder.parse("2026-12-04T12:00:00") ?? Date()
        var seen: [[String: String]] = []
        func say(_ what: String, _ t: (title: String, body: String)?, _ it: (String, String), _ english: (String, String)) {
            guard let t else { return check("testo: \(what), c'è", false) }
            seen.append(["name": what, "title": t.title, "body": t.body])
            let want = en ? english : it
            check("testo: \(what)", t.title == want.0 && t.body == want.1)
            check("testo: \(what), il testo non ripete il titolo", t.title != t.body && t.title != "WellCraft" && !t.title.isEmpty && t.title.count <= 40)
        }
        func row(_ id: Int, _ kind: String, _ title: String, _ body: String = "", _ time: String = "12:30") -> [String: Any] { ["id": id, "enabled": true, "kind": kind, "title": title, "body": body, "time": time, "weekdays": "", "lead_days": 1] }
        let rows = [row(1, "training", "Allenamento"), row(2, "nutrition", "Pasti"), row(3, "mind_journal", "WellCraft", "È l’ora che hai scelto."), row(4, "training", "Workout inventato"),
                    row(5, "nutrition", "Pasti", "Testo inventato"), row(6, "custom", "Prova inventata", "«Con le virgolette»"), row(7, "backup", "Copia dei dati", "", "10:00"), row(8, "training", "Training"), row(9, "nutrition", "Meals"),
                    row(10, "appointment", "Appuntamenti", "", "09:00")]
        let visit: [String: Any] = ["id": 1, "title": "Visita inventata", "starts_at": "2026-12-08T15:30:00", "reminder_at": "2026-12-05T10:00:00", "place": "Studio inventato"]
        let given: [String: Any] = ["settings.reminders.list": rows, "settings.all": ["reminders.encourage": "true"], "health.appointments.list": [visit],
                                    "health.deadlines.list": [["id": 1, "title": "Certificato inventato", "due": "2026-12-20", "remind_days": 7] as [String: Any]],
                                    "health.medicines.reminders": [["id": 1, "name": NSNull(), "times": ["09:00"], "days": [Int](), "starts": "", "ends": ""] as [String: Any], ["id": 2, "name": "Esempiol", "times": ["22:30", "23:00"], "days": [Int](), "starts": "", "ends": ""] as [String: Any]]]
        func read(_ cmd: String, _: [String: Any]) -> J { J(given[cmd] ?? (cmd == "settings.get" ? [String: Any]() : [Any]())) }
        let general = (try? MoreReminders.plan(read, now: now) { _ in true }) ?? []
        func from(_ l: [UNNotificationRequest], _ id: String) -> (title: String, body: String)? { l.first { $0.identifier.hasPrefix(id) }.map { ($0.content.title, $0.content.body) } }
        func more(_ id: String) -> (title: String, body: String)? { from(general, MoreReminders.prefix + id) }
        let train = (("È ora di allenarsi", "Apri WellCraft e scegli da dove partire."), ("Time to train", "Open WellCraft and pick where to start."))
        let food = (("Che cosa hai mangiato?", "Segnalo adesso, finché te lo ricordi."), ("What did you eat?", "Log it now, while you still remember."))
        say("allenamento", more("r.1."), train.0, train.1); say("allenamento salvato in inglese", more("r.8."), train.0, train.1)
        say("pasti", more("r.2."), food.0, food.1); say("pasti salvato in inglese", more("r.9."), food.0, food.1)
        say("Diario", more("r.3."), ("Un momento per te", "Prenditi qualche minuto, quando vuoi."), ("A moment for you", "Take a few minutes, whenever you like."))
        say("titolo della persona, senza testo", more("r.4."), ("Workout inventato", ""), ("Workout inventato", ""))
        say("testo della persona", more("r.5."), ("Pasti", "Testo inventato"), ("Meals", "Testo inventato"))
        say("testo della persona fra virgolette", more("r.6."), ("Prova inventata", "Con le virgolette"), ("Prova inventata", "Con le virgolette"))
        say("copia dei dati", more("backup."), ("Fai una copia dei tuoi dati", "Impostazioni › Importa ed esporta."), ("Back up your data", "Settings › Import and export."))
        say("incoraggiamento del martedì", more("enc.0"), ("Anche poco conta", "Una seduta breve conta più di nessuna seduta."), ("A little still counts", "A short session counts more than no session."))
        say("incoraggiamento del sabato", more("enc.1"), ("Oggi basta poco", "Scegli una cosa piccola e comincia da lì."), ("A little is enough today", "Pick one small thing and start there."))
        check("testi: gli avvisi generali sono quanti prima", general.count == (CraftStore.noHealth ? 11 : 12))
        say("recupero finito, solo titolo", (L10n.s("Recupero finito, tocca a te"), ""), ("Recupero finito, tocca a te", ""), ("Rest is over, you’re up", ""))
        check("recupero: la serie seguente è senza «Poi»", TASessionData.bare(String(localized: "Poi: \("Panca · 60 kg × 8")")) == "Panca · 60 kg × 8")
        say("timer, fase", NoticeText.phase("Lavoro", round: 2, of: 8), ("Adesso: Lavoro", "Giro 2 di 8"), ("Now: \(L10n.s("Lavoro"))", "Round 2 of 8"))
        say("timer, fase senza giri", NoticeText.phase("Recupero", round: 1, of: 1), ("Adesso: Recupero", ""), ("Now: \(L10n.s("Recupero"))", ""))
        say("timer, fine", NoticeText.timerEnd, ("Timer finito", "Apri WellCraft per salvarlo."), ("Timer done", "Open WellCraft to save it."))
        say("stretching, posizione", NoticeText.stretch("Prova inventata"), ("Cambia posizione", "Adesso: Prova inventata"), ("Switch position", "Now: Prova inventata"))
        say("stretching, altro lato", NoticeText.stretch("Prova inventata", side: true), ("Cambia lato", "Adesso: Prova inventata"), ("Switch sides", "Now: Prova inventata"))
        say("stretching, fine", NoticeText.stretchEnd, ("Stretching finito", "Apri WellCraft per salvarlo."), ("Stretching done", "Open WellCraft to save it."))
        say("digiuno, si apre e chiude all'una", NoticeText.fast(opens: true, other: "01:00"), ("La finestra dei pasti è aperta", "Si chiude all’1:00."), ("Your eating window is open", "It closes at 01:00."))
        say("digiuno, si apre", NoticeText.fast(opens: true, other: "20:00"), ("La finestra dei pasti è aperta", "Si chiude alle 20:00."), ("Your eating window is open", "It closes at 20:00."))
        say("digiuno, si chiude", NoticeText.fast(opens: false, other: "12:00"), ("La finestra dei pasti si chiude", "Riapre alle 12:00."), ("Your eating window is closing", "It opens again at 12:00."))
        #if !WC_STORE
        say("visita, promemoria generale", more("appt."), ("Domani alle 15:30", "Visita inventata · Studio inventato"), ("Tomorrow at 15:30", "Visita inventata · Studio inventato"))
        let health = (try? HealthReminders.plan(read, now: now, marked: [], pending: [])) ?? []
        say("visita", from(health, "wc.health.appt."), ("Tra 3 giorni alle 15:30", "Visita inventata · Studio inventato"), ("In 3 days at 15:30", "Visita inventata · Studio inventato"))
        say("scadenza", from(health, "wc.health.dl."), ("Scade il \(HealthFmt.long("2026-12-20"))", "Certificato inventato"), ("Due on \(HealthFmt.long("2026-12-20"))", "Certificato inventato"))
        say("farmaco o integratore", from(health, "wc.health.med.1."), ("Promemoria delle 09:00", "Apri WellCraft per vederlo."), ("Your 09:00 reminder", "Open WellCraft to see it."))
        say("con il nome, due orari", from(health, "wc.health.med.2."), ("Promemoria delle 22:30 e delle 23:00", "Esempiol"), ("Your 22:30 and 23:00 reminder", "Esempiol"))
        say("farmaco all'una", (MedicineAlert.title(["01:00"]), ""), ("Promemoria dell’1:00", ""), ("Your 01:00 reminder", ""))
        #endif
        if let d = try? JSONSerialization.data(withJSONObject: seen, options: .prettyPrinted) { try? d.write(to: dir.appendingPathComponent("testi-\(en ? "en" : "it").json")) }
    }

    #if !WC_STORE
    private static func alerts() async {
        func at(_ iso: String) -> Date { HealthFmt.date(iso) ?? Date() }
        func fake(_ given: [String: Any], broken: String = "") -> (String, [String: Any]) throws -> J {
            { cmd, _ in
                if cmd == broken { throw CoreFailure(code: "store", message: "occupato") }
                return J(given[cmd] ?? (cmd.hasPrefix("settings.") && cmd != "settings.reminders.list" ? [String: Any]() : [Any]()))
            }
        }
        for c in ["settings.all", "settings.reminders.list", "health.appointments.list", "health.deadlines.list", "health.medicines.reminders"] {
            check("avvisi: una lettura non riuscita non è un piano vuoto, \(c)", (try? HealthReminders.plan(fake([:], broken: c), now: at("2026-12-04T12:00:00"), marked: [], pending: [])) == nil)
        }
        check("avvisi del Diario: una lettura non riuscita non è un piano vuoto", (try? MoreReminders.plan(fake([:], broken: "settings.reminders.list"), now: Date()) { _ in true }) == nil)
        let journal: [String: Any] = ["settings.reminders.list": [["id": 5, "enabled": true, "title": "Diario", "body": "", "kind": "mind_journal", "time": "23:00", "weekdays": "1"] as [String: Any]]]
        let when = (try? MoreReminders.plan(fake(journal), now: at("2026-12-04T12:00:00")) { _ in true })?.compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents }.first
        check("avvisi del Diario: lunedì alle 23 diventa martedì alle 8", when?.weekday == 3 && when?.hour == 8)
        let visit: [String: Any] = ["health.appointments.list": [["id": 1, "title": "Visita inventata", "starts_at": "2026-12-05T18:00:00", "reminder_at": "2026-12-05T06:00:00", "place": ""] as [String: Any]]]
        check("visita: un avviso trattenuto dal silenzio resta", (try? HealthReminders.plan(fake(visit), now: at("2026-12-05T07:00:00"), marked: [], pending: []))?.count == 1)
        struct No: Error {}
        var seen = 0
        let ask = (1...3).map { UNNotificationRequest(identifier: "\($0)", content: UNMutableNotificationContent(), trigger: nil) }
        let done = await MoreReminders.deliver(ask, pause: 1) { r in seen += 1; if r.identifier == "1", seen == 1 { throw No() } }
        check("avvisi: un rifiuto non ferma gli altri, e si riprova", done == 3 && seen == 4)
    }
    #endif

    private static func together() {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("insieme-inventati", isDirectory: true); defer { try? fm.removeItem(at: dir) }
        let pack = dir.appendingPathComponent("pacco"), here = dir.appendingPathComponent("qui"), docs = "Salute/Documenti"
        func pdf(_ t: String) -> Data { UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 300)).pdfData { c in c.beginPage(); (t as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: nil) } }
        func put(_ root: URL, _ d: Data) { let u = root.appendingPathComponent(docs); try? fm.createDirectory(at: u, withIntermediateDirectories: true); try? d.write(to: u.appendingPathComponent("a.pdf")) }
        func data(_ n: String) -> Data? { try? Data(contentsOf: here.appendingPathComponent("\(docs)/\(n)")) }
        func titles() -> [String] { core.get("health.documents.list").array.map { $0["title"].str } }
        for (t, f) in [("Foglio inventato", "a.pdf"), ("Assente inventato", "b.pdf")] { core.perform("health.documents.save", ["title": t, "date": core.today, "kind": "Referto", "file_path": f, "file_type": "pdf"]) }
        guard let full = try? core.call("system.export_all").dict else { return check("importazione: copia di prova", false) }
        let new = pdf("Nuovo inventato"), old = pdf("Di prima, inventato"); put(pack, new); put(here, old)
        var broken = full; broken["tables"] = ["documents": [["title": "rotto", "file_path": "a.pdf", "colonna_inventata": 1]]] as [String: Any]
        var stopped = false; do { _ = try MoreData.importAll(core, broken, from: pack, root: here) } catch { stopped = true }
        check("importazione: se i dati non entrano, i documenti appena messi vanno via", stopped && DataFiles.attachments(in: here).map(\.name) == ["a.pdf"] && data("a.pdf") == old)
        // Un documento che non si copia: i dati di adesso restano.
        core.perform("health.documents.save", ["title": "Scritto dopo", "date": core.today, "kind": "Referto"])
        let shut = dir.appendingPathComponent("chiusa"); try? Data("un file al posto della cartella".utf8).write(to: shut)
        stopped = false; do { _ = try MoreData.importAll(core, full, from: pack, root: shut) } catch { stopped = true }
        check("importazione: se un documento non si copia, i dati non cambiano", stopped && titles().contains("Scritto dopo"))
        do {
            let missing = try MoreData.importAll(core, full, from: pack, root: here)
            let now = core.get("health.documents.list").array.first { $0["title"].str == "Foglio inventato" }?["file_path"].str ?? ""
            check("importazione: stesso nome, altro contenuto: la voce apre il suo", now != "a.pdf" && data(now) == new && data("a.pdf") == old && !titles().contains("Scritto dopo"))
            check("importazione: dice quale file manca", missing.contains("Assente inventato") && !missing.contains("Foglio inventato"))
        } catch { check("importazione: riesce \(error)", false) }
    }

    private static func drafts() {
        core.taKeepDraft(901, ["id": 901, "name": "Uno"]); core.taKeepDraft(nil, ["name": "Nuova"]); core.taKeepDraft(902, ["id": 902, "name": "Due"])
        check("bozze: ognuna al suo posto", core.taDraft(901)["name"].str == "Uno" && core.taDraft(nil)["name"].str == "Nuova" && core.taDraft(902)["name"].str == "Due")
        core.taDropDraft(901); check("bozze: toglierne una non tocca le altre", core.taDraft(901).isNull && core.taDraft(902)["name"].str == "Due" && core.taDraft(nil)["name"].str == "Nuova")
        core.taDropDraft(nil); core.taDropDraft(902)
    }

    private static func timer(_ dir: URL) async {
        let t = DeskTimer.shared, no = "BEGIN SELECT RAISE(ABORT, 'scrittura rifiutata per prova'); END;"; MacNavigator.shared.show(.trainIntervals); await wait(1.5)
        sql("CREATE TRIGGER prova_no BEFORE INSERT ON training_state WHEN NEW.key = 'timer2' \(no)")
        check("timer: se la partenza non si scrive, non parte e lo dice", !t.start(name: "Prova", mode: "amrap", config: ["duration_s": 600]) && t.kind == nil && t.failure != nil); await wait(0.6); snap(dir, "timer-non-parte")
        sql("DROP TRIGGER prova_no;"); let began = Date()
        check("timer: tolto il guasto, parte", t.start(name: "Prova inventata", mode: "tabata", config: ["work_s": 20, "rest_s": 10, "rounds": 8])); await wait(1)
        sql("CREATE TRIGGER prova_no BEFORE UPDATE ON training_state WHEN NEW.key = 'timer2' \(no)")
        t.toggle(); await wait(1.2); check("timer: la pausa non scritta si dice", core.failure != nil && alert?.message?.contains("scrittura rifiutata") == true); await pause("timer")
        sql("DROP TRIGGER prova_no;"); await close(); if t.paused { t.toggle() }
        for _ in 0..<4 { t.skip() }; let had = Set(core.get("training.history.brief").array.compactMap { $0["id"].int })
        check("timer: si salva", t.save()); let row = core.get("training.history.brief").array.first { $0["id"].int.map { !had.contains($0) } ?? false }
        let said = row?["started_at"].str ?? ""
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        check("timer: saltando le fasi, nello Storico c'è l'ora d'inizio vera (\(said))", f.date(from: String(said.prefix(19))).map { abs($0.timeIntervalSince(began)) < 5 } ?? false)
    }

    /// La seduta sulla schermata di blocco non resta accesa quando i dati cambiano.
    private static func card() async {
        #if canImport(ActivityKit)
        guard let clean = try? core.call("system.export_all").dict else { return check("riquadro: copia di prova", false) }
        func open() async -> Bool {
            if core.get("training.workout.active").isNull { core.perform("training.workout.start", ["program_day_id": 1]) }
            TrainingLiveActivity.refresh(core); await wait(1.5); return TrainingLiveActivity.live == 1
        }
        check("riquadro: la seduta è accesa", await open())
        MoreData.recovered(core); await wait(2); check("riquadro: dati tornati dalla copia, si chiude", TrainingLiveActivity.live == 0)
        check("riquadro: si riaccende dalla seduta", await open())
        do { try MoreData.importAll(core, clean, from: nil) } catch { check("riquadro: importazione \(error)", false) }; await wait(2)
        check("riquadro: dati sostituiti, si chiude", TrainingLiveActivity.live == 0 && core.get("training.workout.active").isNull)
        #endif
    }

    private static func wipe(_ dir: URL) async {
        SyncKeychain.memory = [:]; defer { SyncKeychain.memory = nil }
        let sync = SyncModel.shared, key = core.get("sync.make_key")["key"].str
        core.perform("sync.link", ["key": key, "group": "gruppo-inventato", "relay": "http://127.0.0.1:9", "slot": "posto-inventato"]); sync.reload()
        check("collegamento finto: c'è", sync.state == "linked"); core.taKeepDraft(901, ["id": 901, "name": "Uno"])
        sql("CREATE TRIGGER prova_no BEFORE UPDATE ON _sync_link WHEN NEW.state = 'unlinked' BEGIN SELECT RAISE(ABORT, 'scollegamento rifiutato per prova'); END;")
        MacNavigator.shared.open(.privacy); await wait(1.5)
        do { try MoreData.wipeEverything(core) } catch { core.failure = error as? CoreFailure }; await wait(1.2)
        check("cancella tutto: i dati e le bozze non ci sono più", core.get("training.programs.list").array.isEmpty && core.taDraft(901).isNull)
        check("cancella tutto: dice che è ancora collegato", core.failure?.code == "unlink" && alert?.message?.contains(L10n.isItalian ? "ancora collegato" : "still appears linked") == true && sync.state != "unlinked"); await pause("cancella")
        sql("DROP TRIGGER prova_no;"); await close(); check("cancella tutto: poi si scollega", sync.unlink() && sync.state == "unlinked")
        #if os(iOS)
        // Un altro dispositivo ha chiesto di cancellare e il server della copia non risponde: resta detto, e si riprova anche dopo una chiusura.
        core.perform("sync.link", ["key": key, "group": "gruppo-inventato", "relay": "https://127.0.0.1:9", "slot": "posto-inventato"]); sync.reload()
        SyncKeychain.set("token", "token-inventato"); core.failure = nil
        MoreData.erasedElsewhere(core)
        check("copia sul server: la richiesta resta scritta", sync.copyLeft && UserDefaults.standard.string(forKey: SyncModel.wipeKey) == "https://127.0.0.1:9")
        for _ in 0..<40 where core.failure == nil { await wait(0.5) }
        check("copia sul server: se non risponde si dice", core.failure?.code == "copy" && core.failure?.message.contains(SyncModel.copyLeftText) == true); await close()
        let again = await sync.finishCopyWipe()
        check("copia sul server: si riprova e resta da fare", !again && sync.copyLeft)
        sync.copyRetry?.cancel(); sync.forgetCopyWipe(); check("copia sul server: confermata, l'avviso sparisce", !sync.copyLeft && UserDefaults.standard.string(forKey: SyncModel.wipeKey) == nil)
        sync.copyRefused = true; check("copia sul server: se non accetta più il telefono si dice", sync.copyNote == SyncModel.copyRefusedText && UserDefaults.standard.bool(forKey: "copy.refused"))
        _ = sync.unlink(); sync.copyRetry?.cancel(); sync.forgetCopyWipe(); check("copia sul server: niente da fare, nessun avviso", sync.copyNote == nil)
        #endif
    }

    /// L'avviso sta in una finestra di sistema: lo fotografa il Mac, che risponde togliendo questo segno.
    private static func pause(_ name: String) async {
        guard let file = CraftLaunch.value("--prova-correzioni") else { return }
        let sign = file + ".foto-" + name; try? Data().write(to: URL(fileURLWithPath: sign))
        for _ in 0..<20 where FileManager.default.fileExists(atPath: sign) { await wait(0.5) }
    }
}
#endif
