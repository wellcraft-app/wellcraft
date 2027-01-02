import Foundation
import SwiftUI
import Combine
import QuartzCore
import WellCraftCore

// Ponte con il nucleo Rust (core/src/lib.rs). Le aree lo usano, non lo modificano.
//
// Uso nelle viste:
//   @EnvironmentObject private var core: CoreStore
//   let day = core.get("nutrition.diary.day", ["date": core.today])      // lettura, J
//   try core.run("nutrition.diary.delete", ["id": id])                    // scrittura: aggiorna le viste
// Le viste che leggono dati dipendono da `core.revision`, che cresce a ogni scrittura riuscita.

/// Errore del nucleo con codice stabile e messaggio in italiano da mostrare.
struct CoreFailure: Error, LocalizedError, Identifiable {
    let code: String
    let message: String
    var id: String { code + message }
    var errorDescription: String? { message }
}

/// Valore JSON letto dal nucleo, con accesso comodo: `j["meals"][0]["kcal"].double`.
struct J: Identifiable, Hashable {
    let raw: Any?
    init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }

    subscript(key: String) -> J { J((raw as? [String: Any])?[key]) }
    subscript(index: Int) -> J {
        guard let a = raw as? [Any], index >= 0, index < a.count else { return J(nil) }
        return J(a[index])
    }
    var isNull: Bool { raw == nil }
    var string: String? {
        switch raw { case let s as String: return s; case let n as NSNumber: return n.stringValue; default: return nil }
    }
    var str: String { string ?? "" }
    var double: Double? { (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init) }
    var int: Int? { (raw as? NSNumber)?.intValue ?? (raw as? String).flatMap(Int.init) }
    /// Il nucleo usa 0/1 per i booleani di SQLite e true/false per quelli calcolati.
    var bool: Bool { if let b = raw as? Bool { return b }; return ((raw as? NSNumber)?.intValue ?? 0) != 0 }
    var array: [J] { (raw as? [Any])?.map(J.init) ?? [] }
    var dict: [String: Any] { raw as? [String: Any] ?? [:] }
    /// Identità per ForEach: il campo "id" se c'è, altrimenti il contenuto.
    var id: String { self["id"].string ?? String(describing: raw) }

    static func == (a: J, b: J) -> Bool { a.id == b.id && String(describing: a.raw) == String(describing: b.raw) }
    func hash(into h: inout Hasher) { h.combine(String(describing: raw)) }
}

@MainActor
final class CoreStore: ObservableObject {
    static let shared = CoreStore()

    /// Cresce a ogni scrittura: le viste lo leggono per ricaricare i dati.
    @Published private(set) var revision = 0
    /// Ultimo errore da mostrare (le viste possono usarlo con `.alert`).
    @Published var failure: CoreFailure? { didSet { if let p = parent, p.failure?.id != failure?.id { p.failure = failure } } }
    /// Se l'archivio non si apre: stato «archivio da riparare».
    @Published private(set) var openError: CoreFailure?

    let databaseURL: URL
    /// L'archivio davvero aperto: con `--demo` è quello temporaneo, non `databaseURL`.
    let openedPath: String

    // MARK: Copia per sezione
    // Ogni sezione viva sotto la barra riceve una copia dello store: legge e scrive tramite lo store vero, ma
    // `revision` (che fa ridisegnare le viste) la riceve solo mentre la sezione è in primo piano.
    private var parent: CoreStore?
    private var revisionLink: AnyCancellable?
    private init(copyOf parent: CoreStore) {
        self.parent = parent; databaseURL = parent.databaseURL; openedPath = parent.openedPath; openError = parent.openError; revision = parent.revision
    }
    func sectionCopy() -> CoreStore { CoreStore(copyOf: self) }
    func attach() {
        guard let p = parent, revisionLink == nil else { return }
        sync()
        revisionLink = p.$revision.dropFirst().sink { [weak self] v in self?.revision = v; self?.synced = CACurrentMediaTime() }
    }
    func detach() { revisionLink = nil }
    /// Allinea la copia ai dati. Ripubblica (cioè fa ricalcolare la sezione) solo se i dati sono cambiati, o se l'ultima
    /// volta è di almeno un minuto fa: in quel caso possono essere cambiati l'ora o il giorno.
    func sync(clock: Bool = true) {
        guard let p = parent else { return }
        let now = CACurrentMediaTime()
        guard revision != p.revision || (clock && now - synced > 60) else { return }
        synced = now; revision = p.revision
    }
    private var synced = CACurrentMediaTime()

    /// Giorno corrente in formato AAAA-MM-GG. `--date 2026-12-04` lo fissa (confronti con il design).
    var today: String { CraftLaunch.value("--date") ?? Self.dayFormatter.string(from: Date()) }
    /// Ora corrente HH:MM. `--time 17:12` la fissa.
    var nowTime: String { CraftLaunch.value("--time") ?? Self.timeFormatter.string(from: Date()) }

    private init() {
        let fm = FileManager.default
        if let custom = CraftLaunch.value("--db") {
            databaseURL = URL(fileURLWithPath: custom)
        } else {
            let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WellCraft", isDirectory: true)
            try? fm.createDirectory(at: base, withIntermediateDirectories: true)
            databaseURL = base.appendingPathComponent("wellcraft.sqlite")
        }
        // `--demo`: archivio temporaneo con i dati di prova (confronti e catture, non tocca i dati veri). In una cartella sua:
        // documenti e copie stanno accanto all'archivio, e un avvio non deve trovare quelli di un altro.
        var path = databaseURL.path
        if CraftLaunch.args.contains("--demo") {
            let own = fm.temporaryDirectory.appendingPathComponent("wellcraft-demo-\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: own, withIntermediateDirectories: true)
            path = own.appendingPathComponent("prova.sqlite").path
        }
        openedPath = path
        switch wc_open(path) {
        case 0: break
        case -2: openError = CoreFailure(code: "archive_newer", message: "I tuoi dati sono di una versione più recente di WellCraft. Aggiorna l'app: qui non è stato cambiato nulla.")
        default: openError = CoreFailure(code: "store", message: "Non riesco ad aprire l'archivio dei dati.")
        }
        if CraftLaunch.args.contains("--demo") { _ = try? call("system.load_demo") }
        #if DEBUG
        if DemoStress.on, CraftLaunch.args.contains("--demo") { DemoStress.fill { try call($0, $1) } }
        #endif
        // Catalogo alimenti nel bundle (USDA, in sola lettura): se manca, la ricerca mostra solo i propri.
        if let catalog = Bundle.main.path(forResource: "foods", ofType: "sqlite") { _ = try? call("catalog.open", ["path": catalog]) }
    }

    // Memoria delle letture. Vale finché non cambia `revision` (ogni scrittura e ogni sincronizzazione la fanno crescere):
    // così le stesse letture non si rifanno a ogni ridisegno né a ogni ritorno su una sezione. Le sole letture che
    // dipendono dall'orologio del nucleo (durata della seduta e simili: `training.workout*`, `.run`, `.timer`, `.rest`)
    // valgono pochi decimi di secondo. `--no-memo` la spegne (confronto prima/dopo nel banco di prova).
    private var memo: [String: (at: CFTimeInterval, value: J)] = [:]
    /// Anche gli errori di lettura restano in memoria fino alla prossima scrittura: una lettura che fallisce non torna al nucleo
    /// a ogni ridisegno (e non ripubblica l'errore, che farebbe ridisegnare di nuovo).
    private var memoErrors: [String: CoreFailure] = [:]
    private var memoRevision = -1
    private static let memoLife: CFTimeInterval = 0.4
    private static let memoOff = CraftLaunch.args.contains("--no-memo")
    private static let clockPrefixes = ["training.workout", "training.run", "training.timer", "training.rest", "nutrition.fast", "pantry"]
    /// Letture note che passano da `call` (non da `get`) e si possono ricordare allo stesso modo.
    private static let readOnlyViaCall: Set<String> = ["today.day"]
    /// Calcoli puri, chiesti ogni secondo: non si ricordano e non svuotano la memoria.
    private static let pure: Set<String> = ["training.timer.at", "training.run.pace"]

    private func memoKey(_ cmd: String, _ args: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(args),
              let d = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]) else { return nil }
        return cmd + "|" + String(decoding: d, as: UTF8.self)
    }

    /// Chiamata grezza al nucleo. Lancia CoreFailure.
    /// Una chiamata che non è una lettura nota svuota la memoria: per sicurezza, perché potrebbe scrivere.
    @discardableResult
    func call(_ cmd: String, _ args: [String: Any] = [:]) throws -> J {
        if let parent { return try parent.call(cmd, args) }
        if Self.readOnlyViaCall.contains(cmd) { return try cached(cmd, args) }
        if !Self.pure.contains(cmd) { memo.removeAll(keepingCapacity: true); memoErrors.removeAll() }
        return try raw(cmd, args)
    }
    /// Lettura che lancia l'errore invece di registrarlo. Come `get`, resta in memoria finché i dati non cambiano:
    /// per leggere non si usa `call`, che per sicurezza butta via tutta la memoria.
    func read(_ cmd: String, _ args: [String: Any] = [:]) throws -> J {
        if let parent { return try parent.read(cmd, args) }
        return try cached(cmd, args)
    }

    /// Oggi ha bisogno del giorno vero, anche quando si legge un'altra data: solo lì il check-in che manca conta come da fare.
    static let dayReads: Set<String> = ["today.day", "today.days", "today.month"]

    private func cached(_ cmd: String, _ given: [String: Any]) throws -> J {
        let args = Self.dayReads.contains(cmd) ? given.merging(["today": today]) { own, _ in own } : given
        if Self.memoOff { return try raw(cmd, args) }
        if memoRevision != revision || memo.count > 600 { memo.removeAll(keepingCapacity: true); memoErrors.removeAll(); memoRevision = revision }
        let key = memoKey(cmd, args)
        if let key, let e = memoErrors[key] { throw e }
        let now = CACurrentMediaTime()
        let timed = Self.clockPrefixes.contains { cmd.hasPrefix($0) }
        if let key, let hit = memo[key], !timed || now - hit.at < Self.memoLife { return hit.value }
        let v: J
        do { v = try raw(cmd, args) } catch let e as CoreFailure { if let key, !timed { memoErrors[key] = e }; throw e }
        if let key { memo[key] = (now, v) }
        return v
    }

    /// Comandi che leggono quantità scritte a mano: «1.500 g» vale come nei campi, secondo la lingua.
    nonisolated private static let freeText: Set<String> = ["pantry.parse", "pantry.add_text", "pantry.from_shopping", "nutrition.diary.parse_text"]
    /// I testi dei permessi arrivano dal nucleo nella lingua dell'app, e l'impronta registrata è quella del testo mostrato.
    nonisolated static func withLanguage(_ cmd: String, _ args: [String: Any]) -> [String: Any] {
        cmd.hasPrefix("privacy.") || cmd.hasPrefix("labs.") || freeText.contains(cmd) && Fmt.groupsThousands ? args.merging(["lang": L10n.code]) { own, _ in own } : args
    }

    private func raw(_ cmd: String, _ args: [String: Any]) throws -> J {
        // Senza archivio il nucleo ne userebbe uno vuoto in memoria: ciò che si scrive sparirebbe alla chiusura.
        if let openError { throw openError }
        let t0 = CraftPerf.logging ? CACurrentMediaTime() : 0
        let sp = CraftPerf.signposter, id = sp.makeSignpostID()
        let st = sp.beginInterval("core", id: id, "\(cmd, privacy: .public)")
        defer {
            sp.endInterval("core", st)
            if t0 > 0 { CraftPerf.recordCore(cmd, seconds: CACurrentMediaTime() - t0) }
        }
        let request: [String: Any] = ["cmd": cmd, "args": Self.withLanguage(cmd, args)]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              let text = String(data: data, encoding: .utf8) else {
            throw CoreFailure(code: "invalid_argument", message: String(localized: "Richiesta non valida per \(cmd)"))
        }
        guard let out = text.withCString({ wc_call($0) }) else {
            throw CoreFailure(code: "core", message: "Il nucleo non ha risposto")
        }
        defer { wc_free(out) }
        let response = String(cString: out)
        guard let obj = try? JSONSerialization.jsonObject(with: Data(response.utf8), options: [.fragmentsAllowed]) as? [String: Any] else {
            throw CoreFailure(code: "core", message: "Risposta non leggibile dal nucleo")
        }
        if (obj["ok"] as? Bool) == true { return J(obj["data"]) }
        let err = obj["error"] as? [String: Any]
        throw CoreFailure(code: err?["code"] as? String ?? "core", message: (err?["message"] as? String).map(L10n.core) ?? L10n.s("Errore sconosciuto"))
    }

    /// Lettura: in caso di errore restituisce null e registra l'errore in `failure`.
    /// Il risultato resta in memoria finché i dati non cambiano (vedi sopra).
    func get(_ cmd: String, _ args: [String: Any] = [:]) -> J {
        _ = revision
        if let parent { return parent.get(cmd, args) }
        do { return try cached(cmd, args) } catch let e as CoreFailure { report(e); return J(nil) } catch { return J(nil) }
    }

    /// La voce che un modulo sta per modificare; con `id` si cerca nell'elenco. Nulla se non si legge o non c'è: il modulo non deve salvare i suoi campi vuoti.
    func opened(_ cmd: String, _ args: [String: Any] = [:], id: Int? = nil) -> J? {
        guard let r = try? read(cmd, args) else { return nil }
        let one = id.map { n in r.array.first { $0["id"].int == n } ?? J(nil) } ?? r
        return one.isNull ? nil : one
    }
    static var unread: String { L10n.s("Non riesco a leggere questa voce, e salvarla ne cancellerebbe i dati. Chiudi e riaprila.") }

    /// Scrittura: esegue, poi fa ricaricare le viste. Lancia per gestire l'errore sul posto.
    @discardableResult
    func run(_ cmd: String, _ args: [String: Any] = [:]) throws -> J {
        if let parent { return try parent.run(cmd, args) }
        let r = try call(cmd, args)
        // Le viste si ricaricano con un'animazione: barre, numeri e righe cambiano senza scatti.
        // Sulla Desk no (`animatesWrites`): l'animazione globale ricalcolava tutta la finestra a ogni fotogramma;
        // lì le animazioni sono locali, sul valore che cambia.
        if Self.animatesWrites { CraftMotion.run { revision += 1 } } else { revision += 1 }
        return r
    }

    /// Scrittura che mostra da sé l'errore (alert globale in CraftRootView).
    @discardableResult
    func perform(_ cmd: String, _ args: [String: Any] = [:]) -> J? {
        if let parent { return parent.perform(cmd, args) }
        do { return try run(cmd, args) } catch let e as CoreFailure { failure = e; return nil } catch { return nil }
    }

    /// Forza il ricaricamento (per esempio dopo un'importazione di file fatta fuori dal nucleo).
    func refresh() { if let parent { parent.refresh() } else { revision += 1 } }

    #if os(macOS)
    static let animatesWrites = false
    #else
    static let animatesWrites = true
    #endif

    /// Ricarica solo se un altro processo (la tua IA via MCP, la sincronizzazione) ha scritto nell'archivio dall'ultima volta,
    /// o se nel frattempo è cambiato il giorno (l'app rimasta aperta durante la notte).
    /// Desk lo chiama a ogni ritorno in primo piano: prima ogni ⌘-Tab svuotava la memoria e ricalcolava tutta la finestra.
    func refreshIfChanged() {
        if let parent { return parent.refreshIfChanged() }
        let v = (try? raw("system.data_version", [:]))?["version"].int
        let day = today
        guard v == nil || v != dataVersion || day != dataDay else { return }
        dataVersion = v; dataDay = day
        refresh()
    }
    /// Sul telefono: si rilegge solo se è cambiato il giorno. La prima volta lo segna e basta.
    func refreshIfNewDay() { let day = today, before = seenDay; seenDay = day; if let before, before != day { refresh() } }
    private var seenDay: String?
    private var dataVersion: Int?
    private var dataDay: String?

    private func report(_ e: CoreFailure) {
        // Errori di lettura: non bloccano la vista (mostra lo stato vuoto); restano consultabili.
        // Lo stesso errore già mostrato non si ripubblica: `failure` fa ridisegnare tutte le viste.
        DispatchQueue.main.async { if self.failure?.id != e.id { self.failure = e } }
    }

    /// Giorno e ora di un momento, per ciò che comincia prima di mezzanotte e finisce dopo. `--date` e `--time` valgono anche qui.
    static func stamp(_ d: Date, day: String? = CraftLaunch.value("--date"), time: String? = CraftLaunch.value("--time")) -> (date: String, at: String) {
        let day = day ?? dayFormatter.string(from: d)
        return (day, "\(day)T\(time ?? timeFormatter.string(from: d)):00")
    }
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static let timeFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"; return f
    }()
}

// MARK: - Formati comuni (separatori e date nella lingua dell'app)

enum Fmt {
    private static func number(_ v: Double, _ digits: Int) -> String {
        // Separatori italiani espliciti: la località it_IT non raggruppa i numeri di 4 cifre (1320 → «1320»).
        let f: NumberFormatter = ready("n\(digits)") {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.numberStyle = .decimal
            f.usesGroupingSeparator = true; f.groupingSize = 3
            f.groupingSeparator = L10n.isItalian ? "." : ","; f.decimalSeparator = L10n.isItalian ? "," : "."
            f.minimumFractionDigits = 0; f.maximumFractionDigits = digits
            return f
        }
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    /// Per un campo che si riscrive: nessun separatore delle migliaia (A-07), decimali come nei campi con `format: .number`: virgola in italiano; in inglese il separatore della regione, che è quello della tastiera.
    static func typed(_ v: Double, digits: Int) -> String {
        let f: NumberFormatter = ready("t\(digits)") {
            let f = NumberFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.numberStyle = .decimal
            f.usesGroupingSeparator = false; f.decimalSeparator = L10n.isItalian ? "," : Locale.current.decimalSeparator ?? "."; f.minimumFractionDigits = 0; f.maximumFractionDigits = digits
            return f
        }
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }
    /// Ciò che è scritto in un campo riempito con `typed`. Se la persona non l'ha toccato torna `was`, il numero di partenza con tutte le sue cifre:
    /// salvare per aver cambiato solo il nome non arrotonda e non cambia nient'altro.
    static func read(_ text: String, was: Double? = nil, digits: Int = 2, thousands: Bool = true) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let was, t == typed(was, digits: digits) { return was }
        return plain(t, thousands: thousands)
    }
    /// Un numero scritto a mano: cifre e al più un separatore, virgola o punto. `Double` da solo accetta anche «nan», «inf» e «1e9».
    /// Le migliaia si leggono come WellCraft le scrive: in italiano «1.850» è 1850, in inglese «1,850». Non per i chilometri (`thousands: false`):
    /// lì tre cifre dopo il punto sono metri.
    static func plain(_ text: String, thousands: Bool = true) -> Double? {
        let t = whole(text.trimmingCharacters(in: .whitespaces), thousands ? grouping : nil).replacingOccurrences(of: ",", with: "."), digits = t.hasPrefix("-") ? t.dropFirst() : t[...]
        guard digits.contains(where: { $0 != "." }), digits.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }), digits.filter({ $0 == "." }).count < 2 else { return nil }
        return Double(t).flatMap { $0.isFinite ? $0 : nil }
    }
    /// Il separatore delle migliaia. Nessuno se la regione scrive i decimali al contrario della lingua (WellCraft in inglese, regione Italia):
    /// lì la tastiera e i campi usano proprio quel segno per i decimali.
    private static var grouping: Character? {
        let comma = Locale.current.decimalSeparator == ","
        return comma == L10n.isItalian ? (comma ? "." : ",") : nil
    }
    static var groupsThousands: Bool { grouping != nil }
    /// «12.500» → «12500», «1.234,5» → «1234,5». Solo gruppi di tre cifre, e mai dopo uno zero: «1.85» e «0.125» restano come sono.
    private static func whole(_ t: String, _ mark: Character?) -> String {
        guard let mark, t.contains(mark) else { return t }
        let minus = t.hasPrefix("-"), parts = t.dropFirst(minus ? 1 : 0).split(separator: mark == "." ? "," : ".", maxSplits: 1, omittingEmptySubsequences: false)
        let groups = parts[0].split(separator: mark, omittingEmptySubsequences: false)
        guard groups.count > 1, (1...3).contains(groups[0].count), groups[0].first != "0", groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return t }
        return (minus ? "-" : "") + groups.joined() + (parts.count > 1 ? "." + parts[1] : "")
    }
    /// 1320 → «1.320»; 62.5 → «62,5».
    static func n(_ v: Double?, digits: Int = 1) -> String { v.map { number($0, digits) } ?? "—" }
    static func kcal(_ v: Double?) -> String { "\(n(v, digits: 0)) kcal" }
    static func kg(_ v: Double?) -> String { "\(n(v, digits: 2)) kg" }
    /// Secondi → «54 min», «2 h 42 min», «26:20 min» (con secondi se `clock`).
    static func duration(_ s: Int?, clock: Bool = false) -> String {
        guard let s else { return "—" }
        if clock { return String(format: "%d:%02d min", s / 60, s % 60) }
        let h = s / 3600, m = (s % 3600) / 60
        return h > 0 ? m > 0 ? "\(h) h \(m) min" : "\(h) h" : "\(m) min"
    }
    /// «2026-12-04» → «Venerdì 4 dicembre 2026» (stile: .full), «4 dic» (.short), «4 dicembre» (.medium).
    static func date(_ iso: String?, _ style: DateStyle = .medium) -> String {
        guard let iso, let d = CoreStore.dayFormatter.date(from: String(iso.prefix(10))) else { return "—" }
        switch style {
        case .full: return italian("EEEE d MMMM yyyy").string(from: d).capitalizedFirst
        case .medium: return italian("d MMMM").string(from: d)
        case .short: return italian("d MMM").string(from: d)
        case .weekday: return italian("EEE d MMM").string(from: d).capitalizedFirst
        }
    }
    /// Formattatori già pronti: crearne uno costa più che usarlo, e una pagina ne chiede decine.
    static func italian(_ format: String) -> DateFormatter {
        ready(format) {
            let f = DateFormatter(); f.locale = L10n.locale
            // In italiano il formato resta quello scritto qui; nelle altre lingue l'ordine lo decide la lingua.
            if L10n.isItalian { f.dateFormat = format } else { f.setLocalizedDateFormatFromTemplate(format) }
            return f
        }
    }
    private static let lock = NSLock()
    private static var kept: [String: Formatter] = [:]
    private static func ready<F: Formatter>(_ key: String, _ make: () -> F) -> F {
        lock.lock(); defer { lock.unlock() }
        if let f = kept[key] as? F { return f }
        let f = make(); kept[key] = f; return f
    }
    enum DateStyle { case full, medium, short, weekday }
    /// «2026-12-10T16:00:00» → «16:00».
    static func time(_ iso: String?) -> String {
        guard let iso, iso.count >= 16 else { return "—" }
        return String(iso.dropFirst(11).prefix(5))
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Al posto dell'app quando l'archivio non si apre: dice perché e non lascia scrivere nulla.
struct ArchiveClosedView: View {
    let failure: CoreFailure
    var body: some View {
        ContentUnavailableView {
            Label("Non è riuscito", systemImage: "externaldrive.badge.exclamationmark")
        } description: { Text(L10n.s(failure.message)) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
