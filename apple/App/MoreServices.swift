import SwiftUI
import UserNotifications
import LocalAuthentication
import CryptoKit
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Servizi dell'area Altro e sistema: impostazioni lette dal nucleo, promemoria con notifiche locali, blocco con
// biometria, file di esportazione/importazione e le interfacce sostituibili (SyncTransport, AccountService,
// BridgeTransport, MCPService, HealthLink) con implementazioni locali: nessuna rete, stato vero e dichiarato
// «non collegato».

// MARK: - Impostazioni

struct MorePrefs {
    let raw: J
    func str(_ k: String, _ d: String = "") -> String { raw[k].string ?? d }
    func bool(_ k: String, _ d: Bool = false) -> Bool {
        switch raw[k].string { case "true": return true; case "false": return false; default: return d }
    }
    var scheme: String { str("appearance.scheme", "system") }
    var weight: String { str("units.weight", "kg") }
    var height: String { str("units.height", "cm") }
    var distance: String { str("units.distance", "km") }
    var unitsSummary: String { "\(weight) · \(height == "ftin" ? "ft" : "cm") · \(distance)" }
    var schemeTitle: String {
        switch scheme { case "light": return "Chiaro"; case "dark": return "Scuro"; default: return "Automatico" }
    }
}

extension CoreStore {
    var prefs: MorePrefs { MorePrefs(raw: get("settings.all")) }
    /// Salva un'impostazione e ripianifica le notifiche se serve.
    func setPref(_ key: String, _ value: Any) {
        guard perform("settings.set", ["key": key, "value": value]) != nil else { return }
        if key.hasPrefix("reminders.") { MoreReminders.resync(self) }
    }
}

/// Tema scelto nelle impostazioni. Aggancio richiesto in WellCraftApp: `.preferredColorScheme(CraftLaunch.scheme ?? MoreAppearance.scheme(CoreStore.shared))`.
enum MoreAppearance {
    @MainActor static func scheme(_ core: CoreStore) -> ColorScheme? {
        switch core.prefs.scheme { case "light": return .light; case "dark": return .dark; default: return nil }
    }
}

// MARK: - File

struct MoreFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText, .plainText] }
    static var writableContentTypes: [UTType] { [.json, .commaSeparatedText, .plainText, .folder] }
    var data: Data
    /// Esportazione con foto e documenti: una cartella al posto del solo file.
    var package: FileWrapper?
    init(data: Data) { self.data = data }
    init(text: String) { data = Data(text.utf8) }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { package ?? FileWrapper(regularFileWithContents: data) }
}

enum MoreFmt {
    static func bytes(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB]
        return f.string(fromByteCount: Int64(n))
    }
    static var device: String {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "Mac"
        #endif
    }
    /// Dove stanno i dati e dove si danno i permessi: due pagine sul telefono, un riquadro solo sul Mac.
    static var dataPage: String { device == "Mac" ? L10n.s("Privacy") : L10n.s("Dati sul telefono") }
    static var consentPage: String { device == "Mac" ? L10n.s("Privacy") : L10n.s("Permessi e informativa") }
    static var deviceArticle: String { String(localized: "questo \(device)") }
    static func stamp(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    /// «oggi, 17:05» / «ieri, 18:40» / «4 dic, 11:02», rispetto a `now`.
    static func when(_ iso: String, now: String) -> String {
        let day = String(iso.prefix(10)), time = Fmt.time(iso)
        if day == now { return String(localized: "Oggi, \(time)") }
        if let d = CoreStore.dayFormatter.date(from: now), let y = Calendar.current.date(byAdding: .day, value: -1, to: d), CoreStore.dayFormatter.string(from: y) == day { return String(localized: "Ieri, \(time)") }
        return "\(Fmt.date(day, .short)), \(time)"
    }
}

// MARK: - Dati: esporta, importa, dati di prova, cancella

struct MoreDumpSummary {
    var areas: [(area: String, rows: Int)]
    var totalRows: Int
    var exportedAt: String?
}

@MainActor
enum MoreData {
    static let areaTitles = ["training": L10n.s("Allenamento"), "nutrition": L10n.s("Nutrizione"), "health": L10n.s("Salute"), "settings": L10n.s("Impostazioni"), "today": L10n.s("Oggi"), "catalog": L10n.s("Catalogo alimenti"),
                             "mind": L10n.s("Diario"), "pantry": L10n.s("Credenza"), "brain": L10n.s("Il tuo profilo"), "context": L10n.s("Abitudini e note"),
                             "privacy": MoreFmt.consentPage, "pro": L10n.s("Professionisti"), "trash": L10n.s("Eliminato dalla tua IA"),
                             "docs": L10n.s("Documenti di Allenamento e Nutrizione"), "labs": L10n.s("Esami del sangue"), "notes": L10n.s("Note veloci"), "sleep": L10n.s("Sonno"), "reflections": L10n.s("Riflessioni"),
                             "cardio": L10n.s("Cardio"), "sync": L10n.s("Sincronizzazione"), "other": L10n.s("Altri dati")]

    /// L'esito di «Annulla l'importazione»: dice quante serie restano perché aggiunte o cambiate dalla persona.
    static func undone(_ r: J) -> String {
        let kept = r["kept_sets"].int ?? 0
        return L10n.s("Importazione annullata.") + (kept == 0 ? "" : String(localized: " Serie tolte: \(r["removed_sets"].int ?? 0). Serie tue rimaste: \(kept)."))
    }

    /// L'esportazione completa come file JSON (stesso contenuto di `system.export_all`, con data e app).
    static func exportAll(_ core: CoreStore) throws -> Data {
        let dump = try core.call("system.export_all")
        var obj = dump.dict
        obj["exported_at"] = ISO8601DateFormatter().string(from: Date())
        obj["app"] = "WellCraft"
        return try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }

    /// L'impronta di una copia già esportata.
    static func fingerprint(_ core: CoreStore, _ data: Data) throws -> String {
        try core.call("settings.sync.fingerprint", ["dump": try JSONSerialization.jsonObject(with: data)])["fingerprint"].str
    }

    /// Dove stanno foto, documenti e copie dell'archivio aperto. `nil` con i dati di prova e con un archivio scelto a mano
    /// (`--db`): lì le cartelle sono di qualcun altro e non si leggono né si cancellano.
    static func filesRoot(_ core: CoreStore) -> URL? {
        #if WC_PROVA
        // La copia da provare a mano apre da sola l'archivio inventato che le sta accanto: quelle cartelle sono sue.
        let args = ProcessInfo.processInfo.arguments
        #else
        let args = CraftLaunch.args + ProcessInfo.processInfo.arguments
        #endif
        guard !args.contains("--demo"), !args.contains("--db") else { return nil }
        return core.databaseURL.deletingLastPathComponent()
    }

    /// I file che hanno una voce: solo questi si esportano e si importano. Gli altri sono rimasti sul disco.
    static func ownedFiles(_ core: CoreStore) throws -> Set<String> { Set(try core.read("files.owned")["files"].array.map(\.str)) }
    static func attachmentCount(_ core: CoreStore) -> Int {
        guard let root = filesRoot(core), let own = try? ownedFiles(core), !own.isEmpty else { return 0 }
        // Una cartella che non si legge conta: si esporta una cartella, e lì si dice che cosa manca.
        let here = Set(DataFiles.attachments(in: root).map(DataFiles.path)), closed = DataFiles.closed(in: root)
        return own.filter { p in here.contains(p) || closed.contains { p.hasPrefix($0 + "/") } }.count
    }
    /// Che cosa manca in un'esportazione, da dire alla persona. Vuoto se non manca niente.
    static func lacking(_ missing: Set<String>, in dump: Data) -> String {
        guard !missing.isEmpty else { return "" }
        let names = DataFiles.named((try? JSONSerialization.jsonObject(with: dump)) as? [String: Any] ?? [:])
        return String(localized: "Mancano questi file, che qui non ci sono o non si leggono: \(DataFiles.list(missing.map { names[$0] ?? $0 })).")
    }

    static func summarize(_ data: Data, core: CoreStore) throws -> MoreDumpSummary {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], obj["format"] as? String == "wellcraft" else {
            throw CoreFailure(code: "invalid_file", message: "Il file non è un'esportazione di WellCraft. Non è stato salvato nulla.")
        }
        if let v = obj["version"] as? Int, v > 1 {
            throw CoreFailure(code: "invalid_file", message: "Il file viene da una versione più recente di WellCraft. Non è stato salvato nulla.")
        }
        guard let tables = obj["tables"] as? [String: Any] else {
            throw CoreFailure(code: "invalid_file", message: "Nel file mancano le tabelle dei dati. Non è stato salvato nulla.")
        }
        var tableArea: [String: String] = [:]
        for a in try core.call("settings.storage")["areas"].array { for t in a["tables"].array { tableArea[t["name"].str] = a["area"].str } }
        var counts: [String: Int] = [:]
        for (name, rows) in tables { counts[tableArea[name] ?? (CraftStore.noHealth ? "other" : "settings"), default: 0] += (rows as? [Any])?.count ?? 0 }
        let order = ["training", "nutrition", "health", "today", "settings", "other"]
        // In coda le altre, se hanno righe: la somma dell'elenco è il totale.
        let rest = counts.filter { !order.contains($0.key) && $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
        let areas = order.compactMap { k in counts[k].map { (k, $0) } } + rest
        return MoreDumpSummary(areas: areas, totalRows: counts.values.reduce(0, +), exportedAt: obj["exported_at"] as? String)
    }

    /// Prima di importare: senza la copia dei dati attuali non si tocca nulla.
    static func safetyCopyOrStop(_ core: CoreStore, label: String = "prima-dell-importazione") throws {
        guard safetyCopy(core, label: label) != nil else {
            throw CoreFailure(code: "no_copy", message: "La copia dei dati attuali non è riuscita: non è stato importato nulla.")
        }
    }

    /// Salva una copia dei dati attuali accanto all'archivio prima di sostituirli.
    @discardableResult
    static func safetyCopy(_ core: CoreStore, label: String) -> URL? {
        guard let data = try? exportAll(core) else { return nil }
        let dir = core.databaseURL.deletingLastPathComponent().appendingPathComponent("Copie", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Due copie nello stesso secondo: la seconda non prende il posto della prima.
        let url = dir.appendingPathComponent("\(label)-\(MoreFmt.stamp(Date()))-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json")
        guard (try? data.write(to: url)) != nil else { return nil }
        DataFiles.protect(url)
        return url
    }

    /// Toglie le copie vecchie. Mai con i dati di prova o con un archivio scelto a mano (`filesRoot` è nil).
    static func pruneCopies(_ core: CoreStore) {
        guard let root = filesRoot(core) else { return }
        Task.detached(priority: .utility) { DataFiles.pruneCopies(in: root) }
    }

    /// Fa la copia dei dati attuali, la rilegge dal disco e la passa a `run`, che sostituisce solo se quella copia è buona e se intanto
    /// nessuno ha scritto (`system.replace_all`). Se un altro programma stava scrivendo, si rifà la copia.
    static func replace(_ core: CoreStore, label: String, _ run: ([String: Any]) throws -> Void) throws {
        for turn in 1...3 {
            guard let url = safetyCopy(core, label: label), let copy = (try? Data(contentsOf: url)).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] else {
                throw CoreFailure(code: "no_copy", message: "La copia dei dati attuali non è riuscita: non è stato importato nulla.")
            }
            do { try run(copy); stopRecording(); OpenDrafts.forget(); return }
            catch let e as CoreFailure where e.code == "changed" && turn < 3 { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// `folder`: la cartella esportata, con foto e documenti; nessuna, un solo .json. Restituisce i titoli dei file che non ci sono.
    @discardableResult
    static func importAll(_ core: CoreStore, data: Data, from folder: URL? = nil, root: URL? = nil) throws -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CoreFailure(code: "invalid_file", message: "Il file non si legge come JSON. Non è stato salvato nulla.")
        }
        return try importAll(core, obj, from: folder, root: root)
    }
    /// Prima gli allegati, poi i dati: se i dati non si sostituiscono, gli allegati appena messi si tolgono. `root` lo passa solo il collaudo.
    static func importAll(_ core: CoreStore, _ obj: [String: Any], from folder: URL?, root: URL? = nil) throws -> [String] {
        var dump = obj, put: [URL] = [], missing: [String] = []
        if let folder, let root = root ?? filesRoot(core) { (put, missing) = try DataFiles.bring(from: folder, to: root, dump: &dump, own: (try? core.call("system.export_all")).map { DataFiles.named($0.dict) } ?? [:]) }
        do { try replace(core, label: "prima-dell-importazione") { try core.run("system.replace_all", ["dump": dump, "copy": $0]) } }
        catch { DataFiles.takeBack(put); throw error }
        remind(core)
        // Il solo .json non porta file: mancano quelli che i dati nominano e che qui non ci sono già.
        if folder == nil, let root = root ?? filesRoot(core) {
            let here = Set(DataFiles.attachments(in: root).map(DataFiles.path))
            missing = DataFiles.named(dump).filter { !here.contains($0.key) }.map(\.value)
        }
        return missing
    }
    /// L'esito di un'importazione, con i file che nella cartella non c'erano o, da un solo .json, che qui non ci sono.
    static func imported(_ missing: [String], folder: Bool = true) -> String {
        L10n.s("Importazione completata.") + (missing.isEmpty ? "" : " " + (folder ? String(localized: "Nella cartella non c’erano questi file: \(DataFiles.list(missing)).") : String(localized: "Mancano questi file, che qui non ci sono o non si leggono: \(DataFiles.list(missing)).")))
    }

    static func loadDemo(_ core: CoreStore) throws {
        try replace(core, label: "prima-dei-dati-di-prova") { try core.run("system.load_demo", ["copy": $0]) }
        remind(core)
    }

    /// La corsa, il recupero e il timer in corso si fermano: la posizione non si legge più, e niente di prima si riscrive nell'archivio svuotato o sostituito.
    private static func stopRecording() {
        #if os(iOS)
        RunGPS.shared.stop()
        #endif
        let r = TrainingRuntime.shared
        r.skipRest(); r.chosenDay = nil; r.runSession = nil; r.previousOrder = nil
        DeskTimer.shared.forget()
        TrainingLiveActivity.end() // la seduta di prima sulla schermata di blocco
    }

    #if DEBUG
    /// Per il collaudo: con un archivio di prova gli avvisi non si toccano, si conta quante volte si sarebbero rifatti.
    static var reminded = 0
    #endif
    /// Dopo aver cancellato o sostituito i dati, gli avvisi già programmati non devono parlare di quelli di prima.
    static func remind(_ core: CoreStore) {
        core.refresh(); MoreReminders.resync(core)
        #if DEBUG
        reminded += 1
        #endif
        guard !CraftLaunch.isTrial else { return }
        #if os(macOS) || !WC_STORE
        DoseAction.forget()
        #endif
        Task {
            await NutFastReminders.sync(core)
            #if os(macOS) || !WC_STORE
            if !CraftStore.noHealth { await HealthReminders.sync(core) }
            #endif
        }
    }

    /// I dati sono tornati dalla copia sul server, al posto di quelli che c'erano: niente di prima resta in corso.
    static func recovered(_ core: CoreStore) { stopRecording(); OpenDrafts.forget(); remind(core) }

    /// `erased`: appena i dati non ci sono più, prima di riscrivere qualunque cosa.
    static func resetAll(_ core: CoreStore, erased: () -> Void = {}) throws {
        SyncModel.shared.sendProofs()
        stopRecording()
        try core.run("system.reset_all")
        erased()
        OpenDrafts.forget()
        // Si resta dentro l'app: il primo avvio non riparte da solo. I dati non ci sono già più: se non riesce, il resto si fa comunque.
        _ = try? core.run("settings.set", ["key": "onboarding.done", "value": "true"])
        remind(core)
    }

    /// «Cancella tutto» di Dati sul telefono: oltre all'archivio, foto, documenti, copie e consensi in bozza.
    /// Separata da `resetAll`, che serve anche a togliere i dati di prova: lì le copie servono per tornare indietro.
    /// `everywhere`: la richiesta di cancellare viaggia agli altri dispositivi e al server, e il collegamento resta.
    /// Altrimenti si cancella solo qui e, se c'era, il collegamento si toglie: così i dati non tornano dagli altri.
    static func wipeEverything(_ core: CoreStore, everywhere: Bool = false) throws {
        let sync = SyncModel.shared, root = filesRoot(core)
        sync.reload()
        let (relay, token) = (sync.link["relay"].str, SyncKeychain.get("token"))
        var off = true
        var mark = startWipe(core, everywhere ? .everywhere : .here, root: root)
        if everywhere {
            sync.sendProofs()
            stopRecording()
            do { try core.run("system.erase_everywhere") } catch { dropWipe(core, mark, root: root); throw error }
            step(&mark, .erased, root: root)
            OpenDrafts.forget()
            _ = try? core.run("settings.set", ["key": "onboarding.done", "value": "true"])
            remind(core)
        } else {
            sync.stopFollowing()
            do { try resetAll(core) { step(&mark, .erased, root: root) } } catch { dropWipe(core, mark, root: root); sync.follow(restart: true); throw error }
            if sync.state != "unlinked" { off = sync.unlink(anyway: true); if off { sync.message = nil } }
        }
        sync.wipeCopy(relay: relay, token: token, say: true)
        step(&mark, .files, root: root)
        try wipeFiles(core, root: root)
        if !off { throw CoreFailure(code: "unlink", message: L10n.s("I dati sono cancellati, ma questo dispositivo risulta ancora collegato agli altri. La sincronizzazione è ferma: apri le sue impostazioni e scollegalo.")) }
    }

    /// Un altro dispositivo ha chiesto di cancellare tutto e il nucleo l'ha fatto: qui vanno via anche foto, documenti e copie.
    /// `root` lo passa solo il collaudo: con un archivio di prova `filesRoot` è vuoto e non si tocca nessun file.
    static func erasedElsewhere(_ core: CoreStore, root: URL? = nil) {
        let root = root ?? filesRoot(core)
        SyncModel.shared.reload()
        erasedElsewhere(core, startWipe(core, .asked, step: .erased, root: root), root: root)
    }

    /// La persona ha detto sì alla richiesta di un altro dispositivo.
    static func eraseAsked(_ core: CoreStore) {
        let root = filesRoot(core)
        SyncModel.shared.reload()
        // Il segno solo se la richiesta aspetta davvero: altrimenti all'avvio dopo sembrerebbe già eseguita.
        let waiting = (try? core.call("sync.erase.asked"))?["asked"].bool == true
        var mark = waiting ? startWipe(core, .asked, root: root) : nil
        guard let r = core.perform("sync.erase.confirm") else { return dropWipe(core, mark, root: root) }
        guard r["erased"].bool else { if mark != nil, let root { DataFiles.endWipe(in: root) }; return }
        step(&mark, .erased, root: root)
        erasedElsewhere(core, mark, root: root)
    }

    private static func erasedElsewhere(_ core: CoreStore, _ mark: DataFiles.Wipe?, root: URL?) {
        var mark = mark
        stopRecording()
        _ = try? core.run("settings.set", ["key": "onboarding.done", "value": "true"])
        OpenDrafts.forget()
        // Con la scelta è andata via anche quella sulla copia per il recupero: dopo, il nucleo non la toglierebbe più dal server.
        let sync = SyncModel.shared
        sync.wipeCopy(relay: sync.link["relay"].str, token: SyncKeychain.get("token"), say: true)
        step(&mark, .files, root: root)
        do { try wipeFiles(core, root: root, asked: true) } catch let e as CoreFailure { core.failure = e } catch {}
        remind(core)
    }

    // Il segno della cancellazione (`DataFiles.Wipe`). Dopo una chiusura, che i dati non ci siano più lo dice l'archivio:
    // `onboarding.done` va via con ogni cancellazione decisa qui, e una richiesta di altri non aspetta più risposta.

    private static func startWipe(_ core: CoreStore, _ how: DataFiles.Wipe.How, step: DataFiles.Wipe.Step = .begun, root: URL?) -> DataFiles.Wipe? {
        guard let root else { return nil }
        if how != .asked, (try? core.run("settings.set", ["key": "onboarding.done", "value": "true"])) == nil { return nil }
        return DataFiles.startWipe(how, step: step, relay: SyncModel.shared.link["relay"].str, in: root)
    }

    private static func step(_ mark: inout DataFiles.Wipe?, _ to: DataFiles.Wipe.Step, root: URL?) {
        guard mark != nil, let root else { return }
        mark?.step = to
        if let m = mark { DataFiles.saveWipe(m, in: root) }
    }

    /// `nil` se l'archivio non risponde.
    private static func erased(_ core: CoreStore, _ mark: DataFiles.Wipe) -> Bool? {
        if mark.how == .asked { return (try? core.call("sync.erase.asked")).map { !$0["asked"].bool } }
        return (try? core.call("settings.get", ["key": "onboarding.done"])).map { $0["value"].string == nil }
    }

    /// La cancellazione non è riuscita. Se però i dati sono già andati via il segno resta: il resto si fa al prossimo avvio.
    private static func dropWipe(_ core: CoreStore, _ mark: DataFiles.Wipe?, root: URL?) {
        guard let mark, let root, erased(core, mark) == false else { return }
        DataFiles.endWipe(in: root)
    }

    /// All'avvio, prima di tutto il resto: finisce una cancellazione interrotta. Se i dati ci sono ancora non tocca niente.
    /// `root` lo passa solo il collaudo.
    static func finishWipe(_ core: CoreStore, root: URL? = nil) {
        guard let root = root ?? filesRoot(core), let found = DataFiles.pendingWipe(in: root) else { return }
        var mark: DataFiles.Wipe? = found
        if found.step == .begun {
            guard let gone = erased(core, found) else { return }
            guard gone else { return DataFiles.endWipe(in: root) }
            step(&mark, .erased, root: root)
        }
        // Una volta sola: dopo, la persona può essersi ricollegata.
        if found.step != .files {
            let sync = SyncModel.shared
            sync.reload()
            let token = SyncKeychain.get("token")
            stopRecording()
            _ = try? core.run("settings.set", ["key": "onboarding.done", "value": "true"])
            OpenDrafts.forget()
            DeskShared.shared.wiped()
            if found.how == .here, sync.state != "unlinked", sync.unlink(anyway: true) { sync.message = nil }
            sync.wipeCopy(relay: found.relay, token: token, say: true)
            step(&mark, .files, root: root)
            remind(core)
        }
        #if os(macOS)
        Assistant.shared.wipe(only: Set(DataFiles.remaining(found, in: root)))
        #endif
        var keep: Set<String> = []
        if found.how == .asked { guard let k = try? ownedFiles(core) else { return }; keep = k }
        let left = DataFiles.finishWipe(found, in: root, keep: keep)
        if left.isEmpty { DataFiles.endWipe(in: root) } else { core.failure = filesLeft(left) }
    }

    private static func filesLeft(_ left: [String]) -> CoreFailure {
        CoreFailure(code: "files", message: String(localized: "I dati sono cancellati, ma non riesco a togliere: \(left.joined(separator: ", ")). Riprova."))
    }

    /// `asked`: la richiesta è di un altro dispositivo. Ciò che è stato scritto dopo resta, con i suoi file; se non si sa quali sono si riprova all'avvio.
    private static func wipeFiles(_ core: CoreStore, root: URL?, asked: Bool = false) throws {
        DeskShared.shared.wiped()
        #if os(macOS)
        Assistant.shared.wipe() // le conversazioni stanno in file accanto all'archivio
        #endif
        guard let root else { return }
        let left = DataFiles.wipe(in: root, keep: asked ? try ownedFiles(core) : [])
        if !left.isEmpty { throw filesLeft(left) }
        DataFiles.endWipe(in: root)
    }
}

// MARK: - Promemoria e notifiche

struct MoreReminder: Identifiable, Hashable {
    let raw: J
    var id: Int { raw["id"].int ?? 0 }
    var kind: String { raw["kind"].str }
    var title: String { raw["title"].str }
    var body: String { raw["body"].str }
    var time: String { raw["time"].str }
    var weekdays: [Int] { raw["weekdays"].str.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
    var enabled: Bool { raw["enabled"].bool }
    var leadDays: Int { raw["lead_days"].int ?? 1 }

    var glyph: (String, MoreArea) {
        switch kind { case "training": return ("train", .train); case "nutrition": return ("food", .food); case "appointment": return ("health", .health); case "backup": return ("upload", .neutral); default: return ("bell", .neutral) }
    }
    static let dayNames = ["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"]
    var daysText: String {
        let d = weekdays.sorted()
        return d.isEmpty || d.count == 7 ? L10n.s("Ogni giorno") : d.map { L10n.s(Self.dayNames[$0 - 1]) }.joined(separator: ", ")
    }
    /// Sottotitolo come nel design; `nextAppointment` è «starts_at» della prossima visita, se c'è.
    func subtitle(nextAppointment: String?) -> String {
        switch kind {
        case "training": return body.isEmpty ? String(localized: "\(daysText) alle \(time)") : L10n.s(body)
        case "nutrition": return weekdays.isEmpty || weekdays.count == 7 ? String(localized: "Ogni giorno alle \(time)") : String(localized: "\(daysText) alle \(time)")
        case "appointment":
            let lead = leadDays == 1 ? L10n.s("Il giorno prima") : String(localized: "\(leadDays) giorni prima")
            guard let n = nextAppointment, let d = Self.parse(n), var f = Calendar.current.date(byAdding: .day, value: -leadDays, to: d) else { return String(localized: "\(L10n.s(lead)) di ogni appuntamento") }
            // Con un'ora sua suona a quella, non all'ora della visita: la stessa regola di `visitDate`.
            let t = time.split(separator: ":").compactMap { Int($0) }
            if t.count == 2 { f = Calendar.current.date(bySettingHour: t[0], minute: t[1], second: 0, of: f) ?? f }
            let df = DateFormatter(); df.locale = L10n.locale; df.dateFormat = "d MMM, HH:mm"
            return "\(lead): \(df.string(from: f).replacingOccurrences(of: ".", with: ""))"
        case "backup": return L10n.s("Una volta al mese")
        default: return body.isEmpty ? String(localized: "\(daysText) alle \(time)") : String(localized: "\(L10n.s(body)) · \(daysText) alle \(time)")
        }
    }
    static func parse(_ iso: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(iso.prefix(19))) ?? { f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f.date(from: String(iso.prefix(16))) }()
    }
}

final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    #if os(macOS) || !WC_STORE
    /// «Preso» sull'avviso di un farmaco. Ogni altro tocco apre WellCraft, come sempre.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = r.notification.request.content.userInfo, at = r.notification.date, taken = r.actionIdentifier == DoseAction.button
        Task { @MainActor in
            if taken { await DoseAction.took(info, delivered: at) }
            done()
        }
    }
    #endif
}

enum NotificationAccess { case undetermined, allowed, denied }

/// Le parole delle notifiche: il titolo dice che cosa succede, il testo aggiunge qualcosa e non lo ripete mai.
enum NoticeText {
    /// I titoli che WellCraft dà da sé, nelle due lingue: senza un testo della persona, qui valgono le parole nuove.
    private static let starting = ["training": ["Allenamento", "Training"], "nutrition": ["Pasti", "Meals"]]

    /// Un promemoria. Ciò che ha scritto la persona resta suo; se manca il testo c'è solo il titolo. Il Diario non dice mai che cos'è.
    static func reminder(kind: String, title: String, body: String) -> (title: String, body: String) {
        if kind.hasPrefix("mind_") { return (L10n.s("Un momento per te"), L10n.s("Prenditi qualche minuto, quando vuoi.")) }
        let said = body.trimmingCharacters(in: CharacterSet(charactersIn: "«»"))
        guard said.isEmpty, starting[kind]?.contains(title) == true else { return (L10n.s(title), said == title ? "" : L10n.s(said)) }
        return kind == "training" ? (L10n.s("È ora di allenarsi"), L10n.s("Apri WellCraft e scegli da dove partire.")) : (L10n.s("Che cosa hai mangiato?"), L10n.s("Segnalo adesso, finché te lo ricordi."))
    }
    /// «alle 20:00», ma «all’1:00».
    static func at(_ time: String) -> String { L10n.isItalian && time.hasPrefix("01:") ? "all’\(time.dropFirst())" : String(localized: "alle \(time)") }
    static var backup: (title: String, body: String) { (L10n.s("Fai una copia dei tuoi dati"), L10n.s("Impostazioni › Importa ed esporta.")) }
    static var encourage: [(title: String, body: String)] {
        [(L10n.s("Anche poco conta"), L10n.s("Una seduta breve conta più di nessuna seduta.")), (L10n.s("Oggi basta poco"), L10n.s("Scegli una cosa piccola e comincia da lì."))]
    }
    /// Una visita. I giorni si contano da quando l'avviso suona davvero: il silenzio può averlo spostato.
    static func visit(_ name: String, place: String, start: Date, time: String, fires: Date) -> (title: String, body: String) {
        let cal = Calendar.current, days = cal.dateComponents([.day], from: cal.startOfDay(for: fires), to: cal.startOfDay(for: start)).day ?? 0
        let when = days <= 0 ? L10n.s("Oggi") : days == 1 ? L10n.s("Domani") : String(localized: "Tra \(days) giorni")
        return ("\(when) \(at(time))", place.isEmpty ? name : "\(name) · \(place)")
    }
    /// Il timer passa a un'altra fase.
    static func phase(_ label: String, round: Int, of rounds: Int) -> (title: String, body: String) {
        (label.isEmpty ? L10n.s("Avanti") : String(localized: "Adesso: \(L10n.s(label))"), rounds > 1 ? String(localized: "Giro \(round) di \(rounds)") : "")
    }
    static var timerEnd: (title: String, body: String) { (L10n.s("Timer finito"), L10n.s("Apri WellCraft per salvarlo.")) }
    /// `side`: la posizione è la stessa, cambia il lato.
    static func stretch(_ name: String, side: Bool = false) -> (title: String, body: String) { (side ? L10n.s("Cambia lato") : L10n.s("Cambia posizione"), name.isEmpty ? "" : String(localized: "Adesso: \(L10n.s(name))")) }
    static var stretchEnd: (title: String, body: String) { (L10n.s("Stretching finito"), L10n.s("Apri WellCraft per salvarlo.")) }
    /// La finestra dei pasti si apre, o si chiude: il testo dice l'ora dell'altro momento.
    static func fast(opens: Bool, other: String) -> (title: String, body: String) {
        opens ? (L10n.s("La finestra dei pasti è aperta"), String(localized: "Si chiude \(at(other)).")) : (L10n.s("La finestra dei pasti si chiude"), String(localized: "Riapre \(at(other))."))
    }
}

@MainActor
enum MoreReminders {
    static let prefix = "wc.more."
    /// Notifiche in attesa dopo l'ultima pianificazione (per mostrarle e per le verifiche).
    static var scheduled = 0
    private static var task: Task<Void, Never>?

    static func access() async -> NotificationAccess {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        switch s.authorizationStatus {
        case .notDetermined: return .undetermined
        case .denied: return .denied
        default: return .allowed
        }
    }

    static func requestAccess() async -> NotificationAccess {
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return await access()
    }

    static func openSystemSettings() {
        #if os(iOS)
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        #else
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(u) }
        #endif
    }

    /// Ripianifica tutte le notifiche dall'archivio (si può chiamare quante volte si vuole).
    static func resync(_ core: CoreStore) {
        task = after(task) { await reschedule(core) }
    }

    /// Un giro alla volta: quello di prima si ferma, e il nuovo comincia quando è finito. Insieme si toglierebbero gli avvisi a vicenda.
    static func after(_ old: Task<Void, Never>?, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        old?.cancel()
        return Task { await old?.value; if !Task.isCancelled { await work() } }
    }

    /// Come `resync`, e aspetta che sia fatto.
    static func settled(_ core: CoreStore) async {
        resync(core)
        while let t = task { await t.value; if t == task { return } }
    }

    static func reschedule(_ core: CoreStore) async {
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationPresenter.shared
        let allowed = await access() == .allowed
        guard !Task.isCancelled else { return }
        // Si legge tutto prima di togliere gli avvisi di prima: una lettura non riuscita non vuol dire «niente da ricordare».
        guard let here = try? rings({ try core.read($0, $1) }),
              let requests = try? allowed ? plan({ try core.read($0, $1) }, now: Date(), fires: { JournalReminders.fires($0, core, rings: here) }) : [] else { return }
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        guard !Task.isCancelled else { return }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        scheduled = 0
        guard !Task.isCancelled else { return }
        scheduled = await deliver(requests) { try await center.add($0) }
    }

    /// Consegna gli avvisi: un rifiuto non ferma gli altri, e i rifiutati si riprovano una volta. Restituisce quanti ne ha accettati il sistema.
    @discardableResult
    static func deliver(_ requests: [UNNotificationRequest], pause: UInt64 = 1_000_000_000, add: (UNNotificationRequest) async throws -> Void) async -> Int {
        var left = requests, done = 0
        for turn in 0..<2 where !left.isEmpty {
            if turn > 0 { try? await Task.sleep(nanoseconds: pause) }
            if Task.isCancelled { break }
            var refused: [UNNotificationRequest] = []
            for r in left where !Task.isCancelled { do { try await add(r); done += 1 } catch { refused.append(r) } }
            left = refused
        }
        return done
    }

    /// Se su questo dispositivo suonano i promemoria che non sono del Diario. Sul telefono sempre; su un computer solo quando non c'è un
    /// telefono collegato, che li dà lui: lo decide il nucleo, per tutti i computer. Lancia se l'archivio non risponde.
    static func rings(_ read: (String, [String: Any]) throws -> J) throws -> Bool {
        #if os(macOS)
        return try read("settings.reminders.on_computer", [:])["rings"].bool
        #else
        return true
        #endif
    }

    /// Ciò che deve suonare. Lancia se l'archivio non risponde.
    static func plan(_ read: (String, [String: Any]) throws -> J, now: Date, fires: (MoreReminder) -> Bool) throws -> [UNNotificationRequest] {
        let prefs = MorePrefs(raw: try read("settings.all", [:]))
        guard prefs.bool("reminders.enabled", true) else { return [] }
        let quietFrom = prefs.str("reminders.quiet_from", "22:00"), quietTo = prefs.str("reminders.quiet_to", "08:00")
        let reminders = try read("settings.reminders.list", [:]).array.map(MoreReminder.init).filter { !(CraftStore.noHealth && $0.kind == "appointment") && fires($0) }
        var requests: [UNNotificationRequest] = []

        func make(_ id: String, _ text: (title: String, body: String), _ comps: DateComponents, repeats: Bool) -> UNNotificationRequest {
            let c = UNMutableNotificationContent(); c.title = text.title; c.body = text.body; c.sound = .default
            return UNNotificationRequest(identifier: prefix + id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: repeats))
        }
        for r in reminders where r.enabled {
            let (h, m) = shiftOutOfQuiet(r.time, from: quietFrom, to: quietTo), late = lateDays(r.time, h, m)
            switch r.kind {
            case "appointment":
                let appts = try read("health.appointments.list", ["when": "future"]).array
                for a in appts.prefix(20) {
                    guard let start = MoreReminder.parse(a["starts_at"].str), let at = visitDate(r, start: start, now: now, from: quietFrom, to: quietTo) else { continue }
                    let cal = Calendar.current, c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
                    requests.append(make("appt.\(a["id"].int ?? 0).\(r.id)", NoticeText.visit(a["title"].str, place: a["place"].str, start: start, time: Fmt.time(a["starts_at"].str), fires: at), c, repeats: false))
                }
            case "backup":
                var c = DateComponents(); c.day = 1 + late; c.hour = h; c.minute = m
                requests.append(make("backup.\(r.id)", NoticeText.backup, c, repeats: true))
            default:
                let text = NoticeText.reminder(kind: r.kind, title: r.title, body: r.body)
                let days = r.weekdays.isEmpty ? [nil] : r.weekdays.map { Optional(($0 + late) % 7 + 1) }
                for d in days {
                    var c = DateComponents(); c.hour = h; c.minute = m; c.weekday = d
                    requests.append(make("r.\(r.id).\(d ?? 0)", text, c, repeats: true))
                }
            }
        }
        if prefs.bool("reminders.encourage") {
            // Al massimo due a settimana: martedì e sabato, fuori dalle ore di silenzio.
            for (i, wd) in [3, 7].enumerated() {
                let (h, m) = shiftOutOfQuiet("18:00", from: quietFrom, to: quietTo)
                var c = DateComponents(); c.hour = h; c.minute = m; c.weekday = (wd - 1 + lateDays("18:00", h, m)) % 7 + 1
                requests.append(make("enc.\(i)", NoticeText.encourage[i], c, repeats: true))
            }
        }
        return requests
    }

    /// Quando suona il promemoria di una visita; nessuna data se è già passata.
    static func visitDate(_ r: MoreReminder, start: Date, now: Date, from: String, to: String) -> Date? {
        let cal = Calendar.current, t = r.time.split(separator: ":").compactMap { Int($0) }
        guard var fire = cal.date(byAdding: .day, value: -r.leadDays, to: start) else { return nil }
        if t.count == 2 { fire = cal.date(bySettingHour: t[0], minute: t[1], second: 0, of: fire) ?? fire }
        let at = outOfQuiet(fire, limit: start, now: now, from: from, to: to)
        return at > now ? at : nil
    }

    /// Un avviso che cade nelle ore di silenzio arriva quando finiscono. Se a quel punto mancasse meno di mezz'ora, arriva un minuto
    /// prima che comincino; se quel momento è già passato, meglio tardi che mai.
    static func outOfQuiet(_ at: Date, limit: Date, now: Date, from: String, to: String) -> Date {
        let cal = Calendar.current, c = cal.dateComponents([.hour, .minute], from: at)
        let (h, m) = shiftOutOfQuiet(String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0), from: from, to: to)
        guard h != c.hour || m != c.minute, let end = cal.nextDate(after: at, matching: DateComponents(hour: h, minute: m), matchingPolicy: .nextTime) else { return at }
        if end <= limit.addingTimeInterval(-1800) { return end }
        let p = from.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, let begin = cal.nextDate(after: at.addingTimeInterval(1), matching: DateComponents(hour: p[0], minute: p[1]), matchingPolicy: .nextTime, direction: .backward) else { return end }
        let early = begin.addingTimeInterval(-60)
        return early > now || end >= limit ? early : end
    }

    /// Quanti giorni dopo suona un'ora spostata dal silenzio: chiesto lunedì alle 23, arriva martedì alle 8.
    nonisolated static func lateDays(_ time: String, _ h: Int?, _ m: Int?) -> Int {
        let t = time.split(separator: ":").compactMap { Int($0) }
        guard t.count == 2, let h, let m else { return 0 }
        return h * 60 + m < t[0] * 60 + t[1] ? 1 : 0
    }

    /// Se l'ora cade nelle ore di silenzio, la notifica slitta alla fine.
    nonisolated static func shiftOutOfQuiet(_ time: String, from: String, to: String) -> (Int?, Int?) {
        func mins(_ s: String) -> Int? {
            let p = s.split(separator: ":"); guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
            return h * 60 + m
        }
        guard let t = mins(time) else { return (nil, nil) }
        guard let a = mins(from), let b = mins(to), a != b else { return (t / 60, t % 60) }
        let quiet = a < b ? (t >= a && t < b) : (t >= a || t < b)
        let r = quiet ? b : t
        return (r / 60, r % 60)
    }

    static func pendingCount() async -> Int {
        await UNUserNotificationCenter.current().pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }.count
    }
}

// MARK: - Verifica di chi usa il dispositivo

/// Prima di mostrare il codice di recupero. L'app in sé non si blocca: un vecchio `privacy.lock` salvato si ignora.
@MainActor
enum OwnerCheck {
    /// Chiede l'identità con biometria e, se manca o fallisce, con il codice del dispositivo.
    static func authenticate(reason: String) async -> (ok: Bool, message: String?) {
        let c = LAContext(); c.localizedCancelTitle = "Annulla"
        var e: NSError?
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: &e) else {
            return (false, "Il dispositivo non ha un codice o una biometria impostati: attivali nelle impostazioni di sistema.")
        }
        do { return (try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason), nil) }
        catch let err as LAError {
            switch err.code { case .userCancel, .appCancel, .systemCancel: return (false, nil); default: return (false, "Verifica non riuscita. Riprova.") }
        } catch { return (false, "Verifica non riuscita. Riprova.") }
    }
}

// MARK: - Interfacce sostituibili

struct MoreServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Sincronizzazione cifrata. Il trasporto vero non è deciso: oggi c'è solo `LocalSyncTransport`.
struct SyncPlan: Identifiable, Hashable {
    let id: String, name: String, price: String
}
protocol SyncTransport {
    /// Vero solo se c'è un server collegato (oggi mai).
    var isConnected: Bool { get }
    var plans: [SyncPlan] { get }
    func subscribe(to plan: SyncPlan) async throws
    /// Cifra e salva una copia; restituisce quando.
    func upload(_ data: Data, recoveryKey: String) async throws -> Date
    func download(recoveryKey: String) async throws -> Data
    var lastUpload: Date? { get }
    var deviceCount: Int { get }
}

enum SyncKey {
    /// 128 bit casuali in base32: «ABCD-EFGH-…».
    static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, acc = 0, out = ""
        for b in bytes { acc = (acc << 8) | Int(b); bits += 8; while bits >= 5 { out.append(alphabet[(acc >> (bits - 5)) & 31]); bits -= 5 } }
        if bits > 0 { out.append(alphabet[(acc << (5 - bits)) & 31]) }
        return stride(from: 0, to: out.count, by: 4).map { String(Array(out)[$0..<min($0 + 4, out.count)]) }.joined(separator: "-")
    }
    static func normalize(_ k: String) -> String { k.uppercased().filter { $0.isLetter || $0.isNumber } }
    static func hash(_ k: String) -> String { SHA256.hash(data: Data(("wellcraft-key:" + normalize(k)).utf8)).map { String(format: "%02x", $0) }.joined() }
    static func symmetric(_ k: String) -> SymmetricKey { SymmetricKey(data: SHA256.hash(data: Data(("wellcraft-sync-v1:" + normalize(k)).utf8))) }
}

/// Copia cifrata (AES-GCM) in un file accanto all'archivio. Nessuna rete: non è una sincronizzazione.
struct LocalSyncTransport: SyncTransport {
    let folder: URL
    var isConnected: Bool { false }
    var plans: [SyncPlan] { [SyncPlan(id: "monthly", name: "Mensile", price: "2,99 € al mese"), SyncPlan(id: "yearly", name: "Annuale", price: "29,90 € all’anno")] }
    private var file: URL { folder.appendingPathComponent("copia-cifrata.wcenc") }
    func subscribe(to plan: SyncPlan) async throws {
        throw MoreServiceError(message: "Il server di sincronizzazione non è ancora collegato e i pagamenti non sono attivi: nessun addebito.")
    }
    func upload(_ data: Data, recoveryKey: String) async throws -> Date {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sealed = try AES.GCM.seal(data, using: SyncKey.symmetric(recoveryKey))
        guard let combined = sealed.combined else { throw MoreServiceError(message: "Cifratura non riuscita.") }
        try combined.write(to: file, options: .atomic)
        return Date()
    }
    func download(recoveryKey: String) async throws -> Data {
        guard let blob = try? Data(contentsOf: file) else { throw MoreServiceError(message: "Non c’è ancora nessuna copia su questo dispositivo.") }
        do { return try AES.GCM.open(try AES.GCM.SealedBox(combined: blob), using: SyncKey.symmetric(recoveryKey)) }
        catch { throw MoreServiceError(message: "La chiave non apre la copia. Controlla di averla scritta giusta.") }
    }
    var lastUpload: Date? { (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
    var deviceCount: Int { 1 }
}

/// Account con email e passkey: facoltativo. Oggi solo un profilo locale, senza server.
protocol AccountService {
    var email: String? { get }
    var hasPasskey: Bool { get }
    var isConnected: Bool { get }
    func createLocal(email: String) throws
    func addPasskey() async throws
    func signOut()
}

@MainActor
struct LocalAccountService: AccountService {
    let core: CoreStore
    var email: String? { let v = core.prefs.str("account.email"); return v.isEmpty ? nil : v }
    var hasPasskey: Bool { core.prefs.bool("account.passkey") }
    var isConnected: Bool { false }
    func createLocal(email: String) throws {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), let dot = e.lastIndex(of: "."), dot > e.firstIndex(of: "@")!, e.count >= 5, !e.contains(" ") else {
            throw MoreServiceError(message: "L’indirizzo email non sembra valido.")
        }
        try core.run("settings.set", ["key": "account.email", "value": e])
    }
    func addPasskey() async throws {
        throw MoreServiceError(message: "Le passkey hanno bisogno di un server: non è ancora collegato. Oggi l’account resta solo su questo dispositivo.")
    }
    func signOut() { _ = core.perform("settings.delete", ["key": "account.email"]); _ = core.perform("settings.delete", ["key": "account.passkey"]) }
}

/// Invito del professionista. Il «Ponte» vero non c'è: il trasporto locale conosce solo codici di prova.
struct ProInvite: Hashable {
    let code: String, name: String, role: String, policyVersion: Int
}
protocol BridgeTransport {
    var isConnected: Bool { get }
    func fetchInvite(code: String) async throws -> ProInvite
}
struct LocalBridgeTransport: BridgeTransport {
    var isConnected: Bool { false }
    #if DEBUG
    static let known: [String: ProInvite] = ["WC-4821": ProInvite(code: "WC-4821", name: "Studio A", role: "Nutrizionista", policyVersion: 2)]
    #else
    static let known: [String: ProInvite] = [:]
    #endif
    func fetchInvite(code: String) async throws -> ProInvite {
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        guard let i = Self.known[c] else {
            throw MoreServiceError(message: "Codice non riconosciuto. Il collegamento con gli studi non è ancora attivo.")
        }
        return i
    }
}

/// Apple Salute (HealthKit). Serve la capacità HealthKit nel progetto: finché manca,
/// `UnavailableHealthLink` lo dice senza toccare HealthKit. Con `WELLCRAFT_HEALTHKIT` si usa `HealthKitLink`.
struct HealthSnapshot {
    var weight: String?, steps: String?, heartRate: String?
    /// Valori numerici da riportare nel nucleo (`health.measurements.import`), con data «AAAA-MM-GGTHH:MM:SS».
    var weightKg: Double?, weightAt: String?, bpm: Double?, bpmAt: String?
    var asOf: Date?
    var isEmpty: Bool { weight == nil && steps == nil && heartRate == nil }
}
protocol HealthLink {
    var isAvailable: Bool { get }
    var unavailableReason: String { get }
    func requestAccess() async throws
    func read() async -> HealthSnapshot
    /// Vero se iOS dice che la scrittura degli allenamenti è stata negata. È l’unico diniego che HealthKit rivela:
    /// per la lettura non dice nulla (si vede solo «nessun dato»).
    var writeDenied: Bool { get }
}
extension HealthLink { var writeDenied: Bool { false } }
struct UnavailableHealthLink: HealthLink {
    var isAvailable: Bool { false }
    var unavailableReason: String {
        #if os(iOS)
        return "In questa versione di prova la capacità HealthKit non è ancora attiva nel progetto: nessun dato viene letto."
        #else
        return "Apple Salute non è disponibile su Mac: i dati di Salute si leggono dall’iPhone."
        #endif
    }
    func requestAccess() async throws { throw MoreServiceError(message: unavailableReason) }
    func read() async -> HealthSnapshot { HealthSnapshot() }
}

#if WELLCRAFT_HEALTHKIT && canImport(HealthKit) && os(iOS)
import HealthKit
struct HealthKitLink: HealthLink {
    private let store = HKHealthStore()
    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var unavailableReason: String { "Apple Salute non è disponibile su questo dispositivo." }
    var writeDenied: Bool { store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingDenied }
    private var readTypes: Set<HKObjectType> {
        Set([HKQuantityTypeIdentifier.bodyMass, .stepCount, .heartRate].compactMap { HKObjectType.quantityType(forIdentifier: $0) })
    }
    func requestAccess() async throws {
        try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: readTypes)
    }
    func read() async -> HealthSnapshot {
        func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> (Double, Date)? {
            guard let t = HKObjectType.quantityType(forIdentifier: id) else { return nil }
            return await withCheckedContinuation { c in
                let q = HKSampleQuery(sampleType: t, predicate: nil, limit: 1, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, s, _ in
                    guard let x = s?.first as? HKQuantitySample else { c.resume(returning: nil); return }
                    c.resume(returning: (x.quantity.doubleValue(for: unit), x.endDate))
                }
                store.execute(q)
            }
        }
        var out = HealthSnapshot()
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        if let w = await latest(.bodyMass, unit: .gramUnit(with: .kilo)) { out.weight = "\(Fmt.n(w.0)) kg"; out.weightKg = w.0; out.weightAt = f.string(from: w.1); out.asOf = w.1 }
        if let s = await latest(.stepCount, unit: .count()) { out.steps = String(localized: "\(Fmt.n(s.0, digits: 0)) passi") }
        if let h = await latest(.heartRate, unit: HKUnit.count().unitDivided(by: .minute())) { out.heartRate = "\(Fmt.n(h.0, digits: 0)) bpm"; out.bpm = h.0; out.bpmAt = f.string(from: h.1) }
        return out
    }
}
#endif

@MainActor
enum MoreServices {
    static var sync: SyncTransport = LocalSyncTransport(folder: CoreStore.shared.databaseURL.deletingLastPathComponent().appendingPathComponent("Copia locale", isDirectory: true))
    static var bridge: BridgeTransport = LocalBridgeTransport()
    static func account(_ core: CoreStore) -> AccountService { LocalAccountService(core: core) }
    static var health: HealthLink = {
        #if WELLCRAFT_HEALTHKIT && canImport(HealthKit) && os(iOS)
        return HealthKitLink()
        #else
        return UnavailableHealthLink()
        #endif
    }()
}

// MARK: - Professionisti collegati (stato locale)

struct MoreProfessional: Identifiable, Hashable {
    let raw: J
    var id: String { raw["code"].str }
    var name: String { raw["name"].str }
    var role: String { raw["role"].str }
    var since: String { raw["since"].str }
    var accepted: Bool { raw["accepted"].bool }
    func allows(_ cat: String) -> Bool { raw["access"][cat].bool }
    var allowedCount: Int { ["food", "body", "train", "health"].filter { !(CraftStore.noHealth && $0 == "health") }.filter(allows).count }
    static let categories: [(id: String, title: String, icon: String, area: MoreArea, note: String?)] = [
        ("food", "Diario alimentare", "food", .food, nil),
        ("body", "Peso e misure", "ruler", .neutral, nil),
        ("train", "Allenamenti", "train", .train, nil),
        ("health", "Documenti di Salute", "health", .health, nil),
    ].filter { !(CraftStore.noHealth && $0.id == "health") }
}

@MainActor
enum MorePros {
    static func list(_ core: CoreStore) -> [MoreProfessional] {
        guard let data = core.prefs.str("bridge.pros").data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.map { MoreProfessional(raw: J($0)) }
    }
    static func save(_ core: CoreStore, _ list: [[String: Any]]) {
        guard let d = try? JSONSerialization.data(withJSONObject: list), let t = String(data: d, encoding: .utf8) else { return }
        core.setPref("bridge.pros", t)
    }
    private static func raw(_ core: CoreStore) -> [[String: Any]] {
        guard let data = core.prefs.str("bridge.pros").data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr
    }
    static func accept(_ core: CoreStore, _ inv: ProInvite) {
        var l = raw(core).filter { ($0["code"] as? String) != inv.code }
        l.append(["code": inv.code, "name": inv.name, "role": inv.role, "since": core.today, "accepted": true, "access": ["food": false, "body": false, "train": false, "health": false]])
        save(core, l)
    }
    static func setAccess(_ core: CoreStore, code: String, category: String, on: Bool) {
        var l = raw(core)
        guard let i = l.firstIndex(where: { ($0["code"] as? String) == code }) else { return }
        var a = l[i]["access"] as? [String: Any] ?? [:]
        a[category] = on
        l[i]["access"] = a
        l[i]["access_since"] = String(localized: "\(core.today)T\(core.nowTime):00")
        save(core, l)
    }
    static func revokeAll(_ core: CoreStore, code: String) {
        var l = raw(core)
        guard let i = l.firstIndex(where: { ($0["code"] as? String) == code }) else { return }
        l[i]["access"] = ["food": false, "body": false, "train": false, "health": false]
        save(core, l)
    }
    static func remove(_ core: CoreStore, code: String) { save(core, raw(core).filter { ($0["code"] as? String) != code }) }
}
