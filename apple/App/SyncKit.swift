import Foundation
import Combine
import SwiftUI
import Security
import CoreImage
import CoreImage.CIFilterBuiltins
import WellCraftCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Sincronizzazione cifrata fra dispositivi (S1): logica comune a iPhone e a Desk.
// La chiave del gruppo e il token della casella stanno solo nel Portachiavi di questo dispositivo:
// il nucleo li riceve a ogni chiamata e non li scrive mai nell'archivio. Il trasporto (rete) è del nucleo
// (socket, non URLSession): non passa da App Transport Security. Le schermate sono in MoreSyncDevices.swift
// (iPhone) e mac/App/MacSync.swift (Desk).

/// Chiamata al nucleo senza passare da `CoreStore` (che vive sul thread principale): la sincronizzazione
/// può durare qualche secondo e non deve bloccare l'interfaccia. Il nucleo è sicuro da più thread.
enum SyncBridge {
    struct Failure: Error, LocalizedError { let code: String; let message: String; var errorDescription: String? { message } }

    static func call(_ cmd: String, _ args: [String: Any] = [:]) -> Result<J, Failure> {
        let request: [String: Any] = ["cmd": cmd, "args": CoreStore.withLanguage(cmd, args)]
        guard let data = try? JSONSerialization.data(withJSONObject: request), let text = String(data: data, encoding: .utf8) else {
            return .failure(Failure(code: "invalid_argument", message: "Richiesta non valida"))
        }
        guard let out = text.withCString({ wc_call($0) }) else { return .failure(Failure(code: "core", message: "Il nucleo non ha risposto")) }
        defer { wc_free(out) }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(String(cString: out).utf8), options: [.fragmentsAllowed]) as? [String: Any] else {
            return .failure(Failure(code: "core", message: "Risposta non leggibile dal nucleo"))
        }
        if (obj["ok"] as? Bool) == true { return .success(J(obj["data"])) }
        let err = obj["error"] as? [String: Any]
        return .failure(Failure(code: err?["code"] as? String ?? "core", message: (err?["message"] as? String).map(L10n.core) ?? L10n.s("Errore sconosciuto")))
    }
}

/// Portachiavi: chiave del gruppo e token della casella. Solo su questo dispositivo, mai in iCloud.
enum SyncKeychain {
    private static let service = "it.wellcraft.sync"
    static var recoveryService: String { service + ".recupero" + suffix }
    // Con `--db` (prove, catture) le voci hanno un altro nome: non toccano quelle vere.
    // In Desk `CraftLaunch.value("--db")` c'è sempre (l'archivio di partenza), quindi le voci vere sono «.prova» da sempre:
    // quel nome resta, e le prove (argomento scritto a mano) ne usano un altro ancora.
    // Le copie da provare a mano possono essere più d'una: ognuna ha le sue voci, col suo identificativo.
    #if WC_PROVA
    private static var suffix: String { ".copia-di-prova." + (Bundle.main.bundleIdentifier ?? "") }
    #elseif WELLCRAFT_DESK
    private static var suffix: String { CraftLaunch.isTrial ? ".archivio-di-prova" : ".prova" }
    #else
    /// «.prova» è il nome delle voci vere di Desk: le prove dell'app iPhone ne usano un altro.
    private static var suffix: String { CraftLaunch.value("--db") != nil || CraftLaunch.args.contains("--demo") ? ".prova-iphone" : "" }
    #endif
    /// Solo per la prova automatica (`--sync-check`): le credenziali restano in memoria, il Portachiavi non si tocca.
    static var memory: [String: String]?

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service + suffix, kSecAttrAccount as String: account]
    }
    static func get(_ account: String) -> String? {
        if let m = memory { return m[account] }
        var q = query(account)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult
    static func set(_ account: String, _ value: String) -> Bool {
        if memory != nil { memory?[account] = value; return true }
        SecItemDelete(query(account) as CFDictionary)
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        #if os(iOS)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func delete(_ account: String) { if memory != nil { memory?[account] = nil; return }; SecItemDelete(query(account) as CFDictionary) }
}

/// Codice QR da un testo (il codice di abbinamento).
enum SyncQR {
    static func image(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

/// Indirizzi di questo dispositivo su cui la casella può ascoltare (solo per Desk): Tailscale e rete di casa.
enum SyncAddresses {
    struct Item: Identifiable { let name: String; let ip: String; var id: String { ip } }
    static func list() -> [Item] {
        var out: [Item] = []
        var ifa: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifa) == 0, let first = ifa else { return [] }
        defer { freeifaddrs(ifa) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let o = ip.split(separator: ".").compactMap { Int($0) }
            guard o.count == 4 else { continue }
            let kind: String?
            if o[0] == 100 && (64...127).contains(o[1]) { kind = "Tailscale" }
            else if o[0] == 192 && o[1] == 168 || o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) { kind = "Rete di casa" }
            else { kind = nil }
            if let kind, !out.contains(where: { $0.ip == ip }) { out.append(Item(name: kind, ip: ip)) }
        }
        return out.sorted { $0.name == "Tailscale" && $1.name != "Tailscale" }
    }
}

/// Una versione diversa da rivedere, in parole semplici.
struct SyncReviewItem: Identifiable {
    let id: Int
    let what: String      // «Alimento», «Serie», …
    let title: String     // nome della riga, se si capisce
    let why: String       // perché c'è
    let version: String   // come era la versione messa da parte
    let restorable: Bool
}

/// La sincronizzazione è ferma: che cosa è successo e che cosa fare.
struct SyncTrouble: Equatable {
    let title: String
    let todo: String
    /// L'accesso non vale più: non riparte da sola.
    let rejected: Bool
    /// Da quando, in millisecondi.
    let since: Double?

    static func of(code: String, message: String, mac: Bool, hosting: Bool, internet: Bool, since: Double?) -> SyncTrouble? {
        let again = mac ? L10n.s("Scollega questo Mac, poi crea di nuovo il collegamento.")
            : internet ? L10n.s("Serve un codice nuovo, oppure un invito nuovo da chi gestisce il server.")
            : L10n.s("Sul Mac apri Impostazioni › Sincronizzazione, crea un codice nuovo e usalo qui.")
        let out = mac ? L10n.s("Questo Mac non è più collegato") : L10n.s("Questo iPhone non è più collegato")
        func rejected(_ title: String, _ why: String) -> SyncTrouble { SyncTrouble(title: title, todo: why + " " + again, rejected: true, since: since) }
        func waits(_ title: String, _ todo: String) -> SyncTrouble { SyncTrouble(title: title, todo: todo, rejected: false, since: since) }
        switch code {
        case "relay_closing": return nil   // lo dice già la schermata
        case "relay_unauthorized", "relay_forbidden", "wrong_slot": return rejected(out, L10n.s("Il suo accesso non vale più. I dati restano qui."))
        case "no_key": return rejected(out, L10n.s("Nel Portachiavi manca la sua chiave. I dati restano qui."))
        case "wrong_key": return rejected(L10n.s("Gli altri dispositivi usano un’altra chiave"), L10n.s("Qui non si possono leggere i loro dati. I tuoi restano qui."))
        case "relay_full": return waits(L10n.s("Lo spazio per lo scambio è pieno"), L10n.s("Apri WellCraft sull’altro dispositivo: quando ha ricevuto tutto, si riparte."))
        case "network", "tls":
            if hosting { return waits(L10n.s("La casella di questo Mac non risponde"), L10n.s("Forse la rete è cambiata. Torna su quella di prima e riprova, oppure scollega questo Mac e crea di nuovo il collegamento.")) }
            if internet || mac { return waits(L10n.s("Il server non risponde"), L10n.s("Controlla la rete e che il server sia acceso. Riprovo da solo.")) }
            return waits(L10n.s("Il Mac o il tuo server non risponde"), L10n.s("Controlla che sia acceso, con WellCraft aperto, e raggiungibile da questa rete. Riprovo da solo."))
        default: return waits(L10n.s("L'ultimo scambio non è riuscito"), message)
        }
    }

    /// «Fermo dalle 18:40.»
    func sinceText(now: Date) -> String? { since.map { String(localized: "Fermo \(Self.when($0, now: now)).") } }

    func shows(after hours: Double, now: Date) -> Bool {
        rejected || since.map { now.timeIntervalSince1970 - $0 / 1000 >= hours * 3600 } ?? false
    }

    static func when(_ ms: Double, now: Date) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000), cal = Calendar.current
        let day = CoreStore.dayFormatter.string(from: d), time = Fmt.italian("HH:mm").string(from: d)
        if cal.isDate(d, inSameDayAs: now) { return String(localized: "dalle \(time)") }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return String(localized: "da ieri alle \(time)") }
        return String(localized: "dal \(Fmt.date(day, .short)) alle \(time)")
    }

    static func waiting(_ count: Int, since: Double?, now: Date) -> String? {
        guard count > 0, let since, now.timeIntervalSince1970 - since / 1000 >= 3600 else { return nil }
        let when = Self.when(since, now: now)
        return count == 1 ? String(localized: "1 modifica da inviare, \(when)") : String(localized: "\(count) modifiche da inviare, \(when)")
    }
}

/// Che cosa succede unendo i dati di due dispositivi.
enum SyncMerge: Equatable {
    /// Da una parte non c'è nulla da perdere.
    case free
    /// Tutti e due hanno dati. `there` manca se il codice non lo dice.
    case both(here: Int, there: Int?)
    /// Una copia di prova e un archivio con dati propri: non si uniscono.
    case stop(String)

    static func of(here: Int, hereTrial: Bool, there: Int?, thereTrial: Bool?, sameGroup: Bool) -> SyncMerge {
        // Un codice rifatto per lo stesso gruppo: i dati sono già insieme.
        if sameGroup { return .free }
        if let thereTrial, thereTrial != hereTrial, (hereTrial ? there ?? 1 : here) > 0 {
            return .stop(hereTrial ? L10n.s("Questa è una copia di prova, con dati inventati. L’altro dispositivo ha i tuoi dati: non li unisco. Usa il codice nell’app con i tuoi dati.")
                                   : L10n.s("Il codice viene da una copia di prova, con dati inventati. Qui ci sono i tuoi dati: non li unisco. Crea il codice dall’app con i tuoi dati."))
        }
        return here > 0 && there != 0 ? .both(here: here, there: there) : .free
    }
}

@MainActor
final class SyncModel: ObservableObject {
    static let shared = SyncModel()

    @Published private(set) var link: J = J(nil) {
        didSet {
            #if os(macOS)
            // Un telefono arrivato o scollegato: cambia dove suonano i promemoria. Dopo l'assegnazione, non mentre si disegna.
            if link["phone"].bool != oldValue["phone"].bool { Task { @MainActor in CoreStore.shared.refresh(); MacHealthAlerts.changed(CoreStore.shared) } }
            #endif
        }
    }
    @Published private(set) var host: J = J(nil)
    @Published private(set) var summary: J = J(nil)
    @Published private(set) var review: [SyncReviewItem] = []
    @Published var busy = false
    @Published var message: String?
    @Published var failed = false
    /// L'errore dell'ultimo scambio, finché uno non riesce (`trouble`).
    @Published private(set) var stop: SyncBridge.Failure?
    /// Collegato, ma senza chiave o token nel Portachiavi: non può partire nulla.
    @Published private(set) var noKey = false
    /// Che cosa succede a chi è già collegato, dopo aver fatto un codice nuovo.
    @Published private(set) var codeNote: String?
    // La copia per recuperare i dati (MoreDataCopy.swift).
    @Published var copyState = ""
    @Published var copyError: String?
    /// Il server non ha ancora confermato di aver tolto la copia: finché è vero si riprova, e si dice.
    @Published var copyLeft = UserDefaults.standard.string(forKey: SyncModel.wipeKey) != nil
    /// Il server non accetta più questo telefono: la copia da qui non si toglie. Si dice finché non ci si ricollega.
    @Published var copyRefused = UserDefaults.standard.bool(forKey: "copy.refused") { didSet { UserDefaults.standard.set(copyRefused, forKey: "copy.refused") } }
    var copyRetry: Task<Void, Never>?
    @Published var copying = false
    @Published var recovering = false
    /// Il giorno in cui il server cancella i dati, se l'account è in chiusura.
    @Published private(set) var closing: String?
    /// Quanti giorni mancano, contati dal server. Vuoto se il server non ha risposto: allora non si mostra un conto.
    @Published private(set) var closingLeft: Int?
    var copyRetryAt = Date.distantPast
    private var started = false
    /// Scambi riusciti da quando l'app è aperta e collegata.
    private(set) var exchanged = 0
    /// Uno scambio alla volta, anche quelli automatici (che non accendono `busy`: l'interfaccia non deve lampeggiare).
    private var exchanging = false
    /// Nessuno scambio in corso: si possono confrontare righe e file (`FileKeeper`).
    var idle: Bool { !busy && !exchanging && !recovering }
    private var again = false
    /// Ciclo che tiene la linea con la casella. `failures` allunga le pause dopo gli errori.
    private var loop: Task<Void, Never>?
    private var failures = 0
    private var retryAt = Date.distantPast
    private var watching: AnyCancellable?

    var state: String { link["state"].string ?? "unlinked" }
    var isLinked: Bool { state == "linked" }
    var isPaused: Bool { state == "paused" }
    var hasCredentials: Bool { SyncKeychain.get("key") != nil && SyncKeychain.get("token") != nil }

    #if os(macOS)
    static let mySlot = "mac", peerSlot = "iphone"
    #else
    static let mySlot = "iphone", peerSlot = "mac"
    #endif

    // MARK: Stato

    func reload() {
        if case .success(let st) = SyncBridge.call("sync.status") { link = st["link"] }
        closing = CoreStore.shared.get("settings.get", ["key": Self.closingKey])["value"].string.flatMap { $0.isEmpty ? nil : $0 }
        if case .success(let h) = SyncBridge.call("sync.host.status") { host = h }
        if case .success(let s) = SyncBridge.call("sync.summary") { summary = s }
        noKey = isLinked && !hasCredentials
        loadReview()
    }

    private func loadReview() {
        guard case .success(let list) = SyncBridge.call("sync.conflicts.list") else { return }
        review = list.array.map { c in
            let row = c["loser_row"]
            let title = ["name", "title", "text", "key", "date", "at"].compactMap { row[$0].string }.first ?? ""
            let op = c["loser_op"].str
            let kind = c["kind"].str
            let why: String
            switch kind {
            case "concurrent": why = op == "del" ? L10n.s("È stata cancellata su un dispositivo e modificata sull'altro.") : L10n.s("È stata modificata su tutti e due i dispositivi.")
            case "cascade": why = "Era collegata a una voce cancellata sull'altro dispositivo."
            case "orphan": why = "Mancava la voce a cui era collegata."
            case "rejected": why = "L'altro dispositivo l'ha mandata ma qui non è entrata."
            default: why = L10n.s("C'erano due versioni diverse.")
            }
            let labels: [(String, String)] = [("kcal", "kcal"), ("protein", "proteine"), ("carbs", "carboidrati"), ("fat", "grassi"), ("grams", "g"), ("quantity", "quantità"),
                                              ("weight_kg", "kg"), ("reps", "ripetizioni"), ("value", "valore"), ("note", "nota"), ("text", "testo")]
            let details = labels.compactMap { k, label -> String? in
                guard let n = row[k].double, n != 0 else { return row[k].string.flatMap { $0.isEmpty || row[k].double != nil ? nil : "\(label): \($0)" } }
                return "\(label) \(Fmt.n(n, digits: n.rounded() == n ? 0 : 1))"
            }.prefix(4).joined(separator: " · ")
            return SyncReviewItem(id: c["id"].int ?? 0, what: Self.tableName(c["tbl"].str), title: title, why: why,
                                  version: op == "del" ? L10n.s("La versione messa da parte è la cancellazione.") : (details.isEmpty ? "" : String(localized: "Versione messa da parte: \(details)")), restorable: c["restored_at"].isNull)
        }
    }

    static func tableName(_ t: String) -> String {
        #if os(macOS) || !WC_STORE
        let health = ["medicines": L10n.s("Farmaci e integratori"), "about_me": L10n.s("Su di te"), "body_composition": L10n.s("Composizione corporea")]
        if let s = health[t] { return s }
        #endif
        let m = ["day_totals": L10n.s("Totale di un giorno"), "exercise_totals": L10n.s("Totale di un esercizio"), "foods": L10n.s("Alimento"), "diary": L10n.s("Voce dei pasti"), "workouts": L10n.s("Allenamento"), "workout_sets": L10n.s("Serie"), "programs": L10n.s("Scheda"), "program_days": L10n.s("Giorno di una scheda"),
                 "program_exercises": L10n.s("Esercizio di una scheda"), "program_targets": L10n.s("Settimane e nota di un esercizio"), "exercises": L10n.s("Esercizio"), "settings": L10n.s("Impostazione"), "journal": L10n.s("Nota"), "measurements": L10n.s("Misura"),
                 "appointments": L10n.s("Appuntamento"), "deadlines": L10n.s("Scadenza"), "mind_checkins": L10n.s("Check-in del Diario"), "mind_entries": L10n.s("Voce del Diario"), "mind_plan": L10n.s("Piano del Diario"), "mind_contacts": L10n.s("Persona del Diario"), "documents": L10n.s("Documento"), "recipes": L10n.s("Ricetta"), "saved_meals": L10n.s("Pasto salvato"),
                 "goals": L10n.s("Obiettivo"), "profile": L10n.s("Profilo"), "water": L10n.s("Acqua"), "consents": L10n.s("Consenso"), "reminders": L10n.s("Promemoria")]
        return m[t] ?? t.replacingOccurrences(of: "_", with: " ").capitalizedFirst
    }

    // MARK: Casella ospitata (solo Desk) e creazione del gruppo

    static var hostDirectory: String {
        CoreStore.shared.databaseURL.deletingLastPathComponent().appendingPathComponent("Casella", isDirectory: true).path
    }

    /// Crea il gruppo e restituisce il codice di abbinamento per l'altro dispositivo.
    /// `hostHere`: la casella gira dentro questo dispositivo (Desk), all'indirizzo `address:port`.
    /// Altrimenti si usa una casella già accesa all'indirizzo `remote`, con il token del proprietario.
    /// `pair`: prepara subito il posto e il codice per l'altro dispositivo; senza, restituisce un testo vuoto.
    func createGroup(hostHere: Bool, address: String, port: Int, remote: String, ownerToken: String, pair: Bool = true) async throws -> String {
        var url = Self.relayAddress(remote)
        var token = ownerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if hostHere {
            let r = try await Self.call("sync.host.start", ["dir": Self.hostDirectory, "listen": "\(address):\(port)", "owner": Self.mySlot], allow: ["already_running"])
            if let existing = r?["url"].string { url = existing } else { url = host["url"].string ?? "http://\(address):\(port)" }
            if let t = r?["owner_token"].string { token = t } else if let saved = SyncKeychain.get("token") { token = saved }
            _ = CoreStore.shared.perform("settings.set", ["key": "sync.host", "value": "true"])
            _ = CoreStore.shared.perform("settings.set", ["key": "sync.host_listen", "value": "\(address):\(port)"])
        }
        guard !url.isEmpty, !token.isEmpty else { throw SyncBridge.Failure(code: "invalid_argument", message: "Servono l'indirizzo della casella e il token del proprietario.") }
        let me = try await Self.call("sync.relay.me", ["relay": url, "token": token])
        let slot = me?["label"].string ?? Self.mySlot
        let k = try await Self.call("sync.make_key")
        guard let key = k?["key"].string, let group = k?["group"].string else { throw SyncBridge.Failure(code: "core", message: "Chiave non creata") }
        guard SyncKeychain.set("key", key), SyncKeychain.set("token", token) else {
            throw SyncBridge.Failure(code: "keychain", message: "Il Portachiavi non risponde: la chiave non è stata salvata e nulla è stato collegato.")
        }
        if isLinked || isPaused { _ = try await Self.call("sync.unlink") }
        _ = try await Self.call("sync.link", ["key": key, "group": group, "relay": url, "slot": slot])
        copyRefused = false
        let code = pair ? try await pairingCode(key: key, group: group, relay: url, ownerToken: token, fresh: true) : ""
        reload(); CoreStore.shared.refresh()
        follow(restart: true)
        return code
    }

    /// Un nuovo codice di abbinamento per l'altro dispositivo. Chi è già collegato resta collegato finché il codice nuovo non viene
    /// usato: ci pensa il nucleo, con qualunque casella. `fresh` (gruppo appena creato) e il codice per l'IA tolgono subito quello di prima.
    func pairingCode(key: String? = nil, group: String? = nil, relay: String? = nil, ownerToken: String? = nil, peer: String = SyncModel.peerSlot, fresh: Bool = false) async throws -> String {
        guard let key = key ?? SyncKeychain.get("key"), let token = ownerToken ?? SyncKeychain.get("token") else {
            throw SyncBridge.Failure(code: "not_linked", message: "Questo dispositivo non è collegato.")
        }
        let relayURL = relay ?? link["relay"].string ?? ""
        let groupID = group ?? link["group_id"].string ?? ""
        codeNote = nil
        let forAI = peer == "server"
        if !forAI { try Self.copyBeforeMerge() }
        // Un codice nuovo per l'IA: la sua copia sul server non va più tolta.
        if forAI { CoreStore.shared.setPref(Self.disconnectKey, "false") }
        let made = try await Self.call("sync.relay.new_access", ["relay": relayURL, "token": token, "label": peer, "fresh": fresh || forAI])
        guard let peerToken = made?["token"].string else { throw SyncBridge.Failure(code: "relay_error", message: "La casella non ha creato il dispositivo.") }
        var args: [String: Any] = ["key": key, "group": groupID, "relay": Self.relayFor(peer: peer, relay: relayURL, hostedHere: hostsRelay), "slot": made?["label"].string ?? peer, "token": peerToken]
        // Per chi leggerà il codice: chi l'ha fatto, se è una copia di prova e quante voci ha. Il server dell'IA non ne ha bisogno.
        if !forAI {
            args["name"] = Self.deviceName; args["trial"] = Self.isTrialCopy
            if case .success(let s) = SyncBridge.call("sync.summary") { args["own"] = s["own"].int ?? 0 }
        }
        let code = try await Self.call("sync.pairing.make", args)
        // La durata è quella che applica la casella: una di prima non la dice, e lì il codice non scade.
        let valid = made?["valid_s"].int.map { String(localized: "Vale \($0 / 60) minuti.") } ?? (made?["expires"].bool == true ? L10n.s("Il codice vale un giorno.") : nil)
        let keeps = made?["keeps"].bool == true ? L10n.s("Se un dispositivo è già collegato, continua a funzionare finché il codice nuovo non viene usato.") : nil
        let said = [valid, keeps].compactMap { $0 }.joined(separator: " ")
        codeNote = said.isEmpty ? nil : said
        await readLink()
        return code?["code"].str ?? ""
    }

    /// Vero se la casella collegata è quella accesa dentro questo dispositivo.
    var hostsRelay: Bool { host["running"].bool && host["url"].string == link["relay"].string }

    /// Indirizzo scritto a mano → indirizzo completo: «mio-server» diventa «http://mio-server:7078».
    nonisolated static func relayAddress(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return "" }
        if !s.contains("://") { s = "http://" + s }
        if let c = URLComponents(string: s), c.port == nil, c.scheme == "http" { s += ":7078" }
        return s
    }

    /// L'indirizzo da mettere nel codice. Il server MCP gira accanto alla casella, in una rete privata da cui
    /// quello Tailscale non si raggiunge: per lui la casella è su 127.0.0.1. Se invece la casella è dentro Desk, il
    /// server è un'altra macchina e usa l'indirizzo di Desk.
    nonisolated static func relayFor(peer: String, relay: String, hostedHere: Bool) -> String {
        guard peer == "server", !hostedHere else { return relay }
        return "http://127.0.0.1:\(URLComponents(string: relay)?.port ?? 7078)"
    }

    // MARK: Invito a una casella su internet

    struct Invite { let relay: String; let token: String }

    func parse(invite: String) throws -> Invite {
        let v = try SyncBridge.call("sync.invite.parse", ["code": invite]).get()
        return Invite(relay: v["relay"].str, token: v["token"].str)
    }

    /// La chiave nasce qui: chi ha mandato l'invito non la conosce. Nessun posto per altri dispositivi finché non servono:
    /// uno vuoto terrebbe i blocchi sulla casella ad aspettarlo.
    func accept(_ i: Invite) async throws {
        let me = try await Self.call("sync.relay.me", ["relay": i.relay, "token": i.token])
        guard me?["label"].string == Self.mySlot else { throw SyncBridge.Failure(code: "wrong_slot", message: "Questo invito è per un altro tipo di dispositivo.") }
        _ = try await createGroup(hostHere: false, address: "", port: 0, remote: i.relay, ownerToken: i.token, pair: false)
        await syncNow()
    }

    /// Collegato a una casella su internet (e non a quella di Desk o di casa).
    var onInternet: Bool { link["relay"].str.hasPrefix("https://") }

    // MARK: Abbinamento da un codice

    /// `name`, `trial` e `own` li scrive chi fa il codice: in un codice di prima non ci sono.
    struct Pairing { let key: String; let group: String; let relay: String; let slot: String; let token: String; var name: String?; var trial: Bool?; var own: Int? }

    func parse(code: String) throws -> Pairing {
        switch SyncBridge.call("sync.pairing.parse", ["code": code]) {
        case .failure(let e): throw e
        case .success(let p):
            guard let slot = p["slot"].string, let token = p["token"].string else {
                throw SyncBridge.Failure(code: "invalid_code", message: "Questo codice non è per un dispositivo nuovo: chiedi un codice nuovo all'altro dispositivo.")
            }
            return Pairing(key: p["key"].str, group: p["group"].str, relay: p["relay"].str, slot: slot, token: token,
                           name: p["name"].string, trial: p["trial"].isNull ? nil : p["trial"].bool, own: p["own"].int)
        }
    }

    /// Dopo il riepilogo: salva le credenziali e collega. Il primo scambio parte subito.
    func join(_ p: Pairing) async throws {
        reload()
        switch merge(p) {
        case .stop(let why): throw SyncBridge.Failure(code: "trial_mix", message: why)
        case .both: try Self.copyBeforeMerge()
        case .free: break
        }
        // Prima si sente la casella: con un codice scaduto, o senza rete, il collegamento di adesso resta com'è.
        do { _ = try await Self.call("sync.relay.me", ["relay": p.relay, "token": p.token]) } catch let e as SyncBridge.Failure where e.code == "relay_unauthorized" {
            throw SyncBridge.Failure(code: "code_expired", message: L10n.s("Il codice è scaduto o è già stato usato. Crea un codice nuovo sull’altro dispositivo e usa quello."))
        }
        // Chi ha lasciato la pagina mentre si aspettava la casella non vuole più collegarsi: fin qui non si è scritto niente.
        try Task.checkCancellation()
        guard SyncKeychain.set("key", p.key), SyncKeychain.set("token", p.token) else {
            throw SyncBridge.Failure(code: "keychain", message: "Il Portachiavi non risponde: nulla è stato collegato.")
        }
        if isLinked || isPaused { _ = try await Self.call("sync.unlink") }
        _ = try await Self.call("sync.link", ["key": p.key, "group": p.group, "relay": p.relay, "slot": p.slot, "peer_name": p.name ?? "", "peer_trial": p.trial ?? false])
        copyRefused = false
        stop = nil
        reload()
        await syncNow()
        follow(restart: true)
    }

    /// Una copia di prova: ha solo dati inventati. È l'archivio con cui è partita l'app a dirlo, come per il Portachiavi.
    static var isTrialCopy: Bool {
        #if WC_PROVA
        return true
        #else
        return CraftLaunch.isTrial
        #endif
    }

    static var deviceName: String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #else
        return UIDevice.current.name
        #endif
    }

    func merge(_ p: Pairing) -> SyncMerge {
        SyncMerge.of(here: summary["own"].int ?? 0, hereTrial: Self.isTrialCopy, there: p.own, thereTrial: p.trial, sameGroup: state != "unlinked" && link["group_id"].string == p.group)
    }

    /// Due archivi stanno per unirsi: prima si mette da parte questo. Se non riesce, non si unisce nulla.
    private static func copyBeforeMerge() throws {
        guard case .success(let s) = SyncBridge.call("sync.summary"), (s["own"].int ?? 0) > 0 else { return }
        guard MoreData.safetyCopy(CoreStore.shared, label: "prima-di-collegare") != nil else {
            throw SyncBridge.Failure(code: "no_copy", message: L10n.s("La copia dei dati di questo dispositivo non è riuscita, e senza non unisco nulla. Libera un po’ di spazio e riprova."))
        }
    }

    // MARK: «Scollega tutto»

    /// Resta «true» finché il server dell'IA non è stato tolto dalla casella. Le chiavi «sync.» non si sincronizzano.
    static let disconnectKey = "sync.remove_server"

    static var disconnectPending: Bool { CoreStore.shared.get("settings.get", ["key": disconnectKey])["value"].string == "true" }

    /// Consensi, professionisti e interruttori dell'IA si spengono subito, anche senza rete. Il resto appena si può.
    func disconnectAll() async {
        let core = CoreStore.shared
        guard core.perform("privacy.disconnect_all") != nil else { return }
        for p in MorePros.list(core) { MorePros.revokeAll(core, code: p.raw["code"].str) }
        _ = core.perform("settings.set_many", ["values": (["mcp.enabled"] + ["training", "nutrition", "health", "mind"].flatMap { ["mcp.allow.\($0)", "mcp.allow.\($0).write", "mcp.allow.\($0).delete"] }).reduce(into: [String: Any]()) { $0[$1] = "false" }])
        guard isLinked else { core.refresh(); return }
        core.setPref(Self.disconnectKey, "true")
        await syncNow()
        await finishDisconnect()
    }

    /// Toglie dalla casella il posto del server: alla richiesta dopo, il server cancella archivio, accessi e chiave.
    /// Solo il proprietario della casella può farlo; agli altri si dice da dove.
    func finishDisconnect() async {
        guard Self.disconnectPending, let relay = link["relay"].string, let token = SyncKeychain.get("token"),
              case .success(let l) = await Self.background("sync.relay.devices", ["relay": relay, "token": token]) else { return }
        guard l["devices"].array.contains(where: { $0["label"].str == "server" }) else { CoreStore.shared.setPref(Self.disconnectKey, "false"); return }
        // Tolto il posto, il server cancella tutto: prima deve aver restituito ciò che l'IA ha scritto.
        guard CoreStore.shared.get("privacy.get")["server_done"].bool else { return }
        switch await Self.background("sync.relay.remove_device", ["relay": relay, "token": token, "label": "server"]) {
        case .success: CoreStore.shared.setPref(Self.disconnectKey, "false")
        case .failure: break // si riprova al prossimo scambio
        }
    }

    // MARK: Chiusura dell'account

    private static let closingKey = "sync.closing"

    /// Il giorno è passato: il server ha cancellato, o sta per farlo.
    var closingDone: Bool { closing.map { $0 < CoreStore.dayFormatter.string(from: Date()) } ?? false }

    private func noteClosing(_ v: J?) {
        let v = v.flatMap { $0.isNull ? nil : $0 }
        let until = v?["until"].double.map { Date(timeIntervalSince1970: $0) }
        let now = v?["now"].double.map { Date(timeIntervalSince1970: $0) }
        closingLeft = until.flatMap { u in now.map { n in
            // Meno di zero: i giorni sono passati e il server non ha ancora cancellato.
            n >= u ? -1 : Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: n), to: Calendar.current.startOfDay(for: u)).day ?? 0
        } }
        // Un segno che il server non sa leggere non ha data: vale oggi, così si vede e si può riaprire.
        let day = v == nil ? nil : CoreStore.dayFormatter.string(from: until ?? Date())
        guard day != closing else { return }
        closing = day
        CoreStore.shared.setPref(Self.closingKey, day ?? "")
    }

    /// Chiede al server se l'account è in chiusura. → fino a quando potrebbe riaprire chi chiudesse adesso; nil = da qui non si chiude.
    @discardableResult
    func readClosing() async -> String? {
        guard onInternet, let token = SyncKeychain.get("token"),
              case .success(let me) = await Self.background("sync.relay.me", ["relay": link["relay"].str, "token": token]) else { closingLeft = nil; return nil }
        noteClosing(me["closing"])
        return me["close_until"].double.map { CoreStore.dayFormatter.string(from: Date(timeIntervalSince1970: $0)) }
    }

    enum CloseResult { case done, unread, failed }

    /// Prima si riceve ciò che le IA hanno scritto e qui non è ancora arrivato: dopo la cancellazione non ci sarebbe più.
    /// Se non si riesce decide la persona (`anyway`).
    func closeAccount(anyway: Bool) async -> CloseResult {
        guard !busy, let key = SyncKeychain.get("key"), let token = SyncKeychain.get("token") else { return .failed }
        busy = true; message = nil
        defer { busy = false }
        if !anyway {
            while exchanging { try? await Task.sleep(nanoseconds: 50_000_000) }
            switch await exchange(key, token) {
            case .failure(let e) where e.code == "network":
                message = "Serve la rete per chiudere l’account."
                return .failed
            case .failure: return .unread
            case .success: CoreStore.shared.refresh()
            }
        }
        sendProofs()
        return await setClosing(token, undo: false)
    }

    func reopenAccount() async {
        guard !busy, let token = SyncKeychain.get("token") else { return }
        busy = true; message = nil
        let r = await setClosing(token, undo: true)
        busy = false
        guard r == .done else { return }
        // Questo scambio manda anche i consensi tolti nel frattempo: solo dopo, sul server, l'IA riparte.
        await syncNow()
        if !failed { message = "Account riaperto. Se usavi un’IA, riparte entro pochi minuti." }
        follow(restart: true)
    }

    private func setClosing(_ token: String, undo: Bool) async -> CloseResult {
        switch await Self.background("sync.relay.close", ["relay": link["relay"].str, "token": token, "undo": undo]) {
        case .failure(let e):
            message = e.code == "network" ? String(localized: "Serve la rete per \(undo ? L10n.s("riaprire") : L10n.s("chiudere")) l’account.") : e.message
            failed = true
            return .failed
        case .success(let v):
            failed = false
            noteClosing(v["closing"])
            return .done
        }
    }

    // MARK: Azioni

    /// «Sincronizza ora»: lo scambio chiesto a mano, con il suo esito a schermo.
    func syncNow() async {
        guard !busy else { return }
        guard let key = SyncKeychain.get("key"), let token = SyncKeychain.get("token") else {
            noKey = isLinked; failed = true
            message = trouble == nil ? "Mancano le credenziali di questo dispositivo: collegalo di nuovo." : nil
            return
        }
        busy = true; message = nil
        while exchanging { try? await Task.sleep(nanoseconds: 50_000_000) }
        let result = await exchange(key, token)
        busy = false
        switch result {
        case .success(let r):
            let got = r["applied"].int ?? 0, sent = r["sent_rows"].int ?? 0, conf = r["conflicts"].int ?? 0
            message = String(localized: "Sincronizzato. Ricevute \(got) \(got == 1 ? L10n.s("modifica") : L10n.s("modifiche")), inviate \(sent) \(sent == 1 ? L10n.s("voce") : L10n.s("voci")).")
                + (conf > 0 ? String(localized: " \(conf) \(conf == 1 ? L10n.s("versione diversa") : L10n.s("versioni diverse")) da rivedere.") : "")
            if (r["more"].bool) { message! += " C'è ancora da inviare: tocca di nuovo «Sincronizza ora»." }
        case .failure(let e):
            message = e.message
        }
        reload(); CoreStore.shared.refresh()
    }

    private func exchange(_ key: String, _ token: String) async -> Result<J, SyncBridge.Failure> {
        exchanging = true
        let before = blocksIn
        let result = await Self.background("sync.run", ["key": key, "token": token])
        exchanging = false
        switch result {
        case .success(let r):
            if r["erased"].bool { MoreData.erasedElsewhere(CoreStore.shared) }
            if failed { failed = false; message = nil }
            stop = nil; noKey = false
            if closing != nil { noteClosing(nil) }
            Task { await finishDisconnect() }
            failures = 0; retryAt = .distantPast
            // Prima di `check`, che altrimenti guarderebbe la disposizione di prima.
            if (r["applied"].int ?? 0) > 0 { arrived() }
            exchanged += 1; DeskShared.shared.check()
            Task { await updateCopy() }
            FileKeeper.shared.start(CoreStore.shared)
        case .failure(let e):
            failed = true; stop = e
            noteFailure()
            // La rete può cadere dopo che qualcosa è già arrivato: il giro dopo non lo ridice, quindi si guarda adesso.
            await readLink()
            if blocksIn > before { arrived(); loadReview() }
            #if os(macOS)
            // All'avvio la rete poteva non esserci ancora: la casella di questo Mac si riaccende appena si può.
            if e.code == "network" { await startHost() }
            #endif
            if e.code == "relay_closing", closing == nil { Task { await readClosing() } }
        }
        return result
    }

    /// I blocchi ricevuti dagli altri dispositivi: il nucleo li conta uno per uno, anche se poi il giro non riesce.
    private var blocksIn: Int { link["peers"].array.reduce(0) { $0 + ($1["blocks"].int ?? 0) } }

    /// Sono arrivate modifiche, e non sono passate da CoreStore: si rileggono le schermate e si rimettono gli avvisi.
    private func arrived() {
        let core = CoreStore.shared
        core.refresh()
        // Un promemoria del Diario acceso, spostato o spento sull'altro dispositivo.
        JournalReminders.schedule(core)
        #if os(iOS)
        // Una visita o una scadenza scritta sul Mac avvisa sul telefono: senza, l'avviso partirebbe solo dopo aver aperto un modulo qui.
        #if os(macOS) || !WC_STORE
        if !CraftStore.noHealth { Task { await HealthReminders.sync(core) } }
        #endif
        #else
        MacHealthAlerts.changed(core)
        #endif
    }

    private func noteFailure() {
        failures += 1
        retryAt = Date().addingTimeInterval(min(120, 5 * pow(2, Double(min(failures, 6) - 1))))
    }

    /// Scambio automatico: in silenzio, e le schermate si ricaricano solo se è arrivato qualcosa.
    /// Se ce n'è già uno in corso, ne parte un altro subito dopo.
    private func exchangeQuietly() async {
        guard !exchanging else { again = true; return }
        guard let key = SyncKeychain.get("key"), let token = SyncKeychain.get("token") else { return }
        repeat {
            again = false
            switch await exchange(key, token) {
            case .success(let r):
                if r["more"].bool { again = true }
                let news = (r["applied"].int ?? 0) > 0 || (r["conflicts"].int ?? 0) > 0
                if news { loadReview(); CoreStore.shared.refresh() }
            case .failure(let e):
                again = false
                message = e.code == "relay_closing" ? nil : e.message   // lo dice già la schermata
            }
        } while again
        await readLink()
    }

    private func readLink() async {
        if case .success(let st) = await Self.background("sync.status") { link = st["link"] }
    }

    // MARK: Sincronizzazione quasi immediata

    /// Con l'app aperta si tiene una richiesta in attesa sulla casella: appena un altro dispositivo scrive, la
    /// risposta arriva e si scambia. Ad app in secondo piano (iPhone) il ciclo si ferma: nessun consumo.
    func follow(restart: Bool = false) {
        if restart { loop?.cancel(); loop = nil; failures = 0; retryAt = .distantPast }
        guard loop == nil, isLinked, hasCredentials else { return }
        loop = Task { [weak self] in
            var exchangeFirst = true
            while !Task.isCancelled {
                guard let self, self.isLinked,
                      let key = SyncKeychain.get("key"), let token = SyncKeychain.get("token") else { break }
                let pause = self.retryAt.timeIntervalSinceNow
                if pause > 0 { try? await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)); exchangeFirst = true; continue }
                if exchangeFirst {
                    await self.exchangeQuietly()
                    exchangeFirst = false
                    continue
                }
                let result = await Self.background("sync.run", ["key": key, "token": token, "wait_s": 25])
                if Task.isCancelled { break }
                switch result {
                case .success(let r):
                    exchangeFirst = r["new"].bool
                    // Una casella che non sa aspettare risponde subito: il ritmo lo si dà qui.
                    if !r["held"].bool { exchangeFirst = true; try? await Task.sleep(nanoseconds: 5_000_000_000) }
                case .failure:
                    self.noteFailure()
                    exchangeFirst = true
                }
            }
            // Se il ciclo è finito da sé (scollegato), può ripartire; se è stato fermato, ce n'è già un altro.
            if !Task.isCancelled { self?.loop = nil }
        }
    }

    func stopFollowing() { loop?.cancel(); loop = nil }

    /// Una modifica fatta qui: si spedisce poco dopo, senza aspettare il giro del ciclo.
    private func sendIfNeeded() async {
        guard isLinked, !recovering, Date() >= retryAt else { return }
        await readLink()
        if (link["to_send"].int ?? 0) > 0 { await exchangeQuietly() }
    }

    func resume() async {
        guard let key = SyncKeychain.get("key") else { message = "Manca la chiave di questo dispositivo: collegalo di nuovo."; failed = true; return }
        if case .failure(let e) = SyncBridge.call("sync.resume", ["key": key]) { message = e.message; failed = true; return }
        reload()
        await syncNow()
        follow(restart: true)
    }

    private static let lastProofs = "consent-proofs"

    /// Le scelte sui consensi che il server non ha ancora. Da chiamare prima di scollegare o cancellare: dopo, qui
    /// non c'è più nulla da mandare. Si mettono da parte con indirizzo e token, e si riprova a ogni apertura finché non
    /// arrivano; non fermano né ritardano ciò che si sta facendo.
    func sendProofs() {
        guard case .success(let st) = SyncBridge.call("sync.status"), let relay = st["link"]["relay"].string, relay.hasPrefix("https://"),
              let token = SyncKeychain.get("token"), case .success(let p) = SyncBridge.call("sync.net.proofs"), let body = p["body"].string,
              let data = try? JSONSerialization.data(withJSONObject: ["relay": relay, "token": token, "body": body]),
              SyncKeychain.set(Self.lastProofs, String(decoding: data, as: UTF8.self)) else { return }
        UserDefaults.standard.set(Date(), forKey: Self.lastProofs)
        Task { await finishProofs() }
    }

    func finishProofs() async {
        guard let saved = SyncKeychain.get(Self.lastProofs) else { return }
        // Oltre un mese non si tengono: il token non deve restare qui per sempre.
        let since = UserDefaults.standard.object(forKey: Self.lastProofs) as? Date ?? .distantPast
        if Date().timeIntervalSince(since) < 30 * 86400,
           let args = try? JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any],
           case .failure(let e) = await Self.background("sync.relay.proofs", args),
           // Un altro telefono ha preso il posto di questo: il token non varrà più.
           e.code != "relay_unauthorized" { return }
        // Se intanto ne è stata messa da parte un'altra, quella resta.
        guard SyncKeychain.get(Self.lastProofs) == saved else { return }
        SyncKeychain.delete(Self.lastProofs)
        UserDefaults.standard.removeObject(forKey: Self.lastProofs)
    }

    /// `anyway`: i dati sono già cancellati, quindi chiave e token vanno via anche se il nucleo non si scollega. Falso se non si è scollegato.
    @discardableResult func unlink(anyway: Bool = false) -> Bool {
        sendProofs()
        let (relay, token) = (link["relay"].str, SyncKeychain.get("token"))
        var off = true
        if case .failure(let e) = SyncBridge.call("sync.unlink") { message = e.message; failed = true; off = false; if !anyway { return false } }
        stopFollowing()
        exchanged = 0; DeskShared.shared.unlinked()
        // Prima la copia sul server, che si tiene da parte il token: se l'app si chiude qui in mezzo, si riprova.
        wipeCopy(relay: relay, token: token)
        SyncKeychain.delete("key"); SyncKeychain.delete("token")
        stop = nil; codeNote = nil
        if off { failed = false; message = "Dispositivo scollegato. I dati qui restano; l'altro dispositivo non riceve più nulla da qui." }
        reload()
        return off
    }

    func stopHosting() {
        _ = SyncBridge.call("sync.host.stop")
        _ = CoreStore.shared.perform("settings.set", ["key": "sync.host", "value": "false"])
        reload()
    }

    func restore(_ id: Int) {
        if case .failure(let e) = SyncBridge.call("sync.conflicts.restore", ["id": id]) { message = e.message; failed = true } else { message = "Versione rimessa. Viaggia anche sull'altro dispositivo."; failed = false }
        reload(); CoreStore.shared.refresh()
    }

    #if os(macOS)
    /// L'indirizzo della casella di questo Mac, se è lui a ospitarla.
    private var hostListen: String? {
        guard CoreStore.shared.get("settings.get", ["key": "sync.host"])["value"].str == "true" else { return nil }
        return CoreStore.shared.get("settings.get", ["key": "sync.host_listen"])["value"].string
    }

    private func startHost() async {
        guard !host["running"].bool, let listen = hostListen else { return }
        _ = await Self.background("sync.host.start", ["dir": Self.hostDirectory, "listen": listen])
        if case .success(let h) = await Self.background("sync.host.status") { host = h }
    }
    #endif

    /// Avvio dell'app: riaccende la casella ospitata e, se il dispositivo è collegato, tiene la linea.
    func start() {
        guard !started else { return }
        started = true
        #if os(macOS)
        if let listen = hostListen { _ = SyncBridge.call("sync.host.start", ["dir": Self.hostDirectory, "listen": listen]) }
        // Dopo lo stop del Mac la connessione in attesa è morta: si riparte subito.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.follow(restart: true) }
        }
        let active = NSApplication.didBecomeActiveNotification
        #else
        let active = UIApplication.didBecomeActiveNotification
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.enteredBackground() }
        }
        #endif
        NotificationCenter.default.addObserver(forName: active, object: nil, queue: .main) { [weak self] _ in
            // Chi riapre l'app non aspetta la pausa di un errore vecchio.
            Task { @MainActor in if let self { self.follow(restart: self.failures > 0); await self.finishCopyWipe(); self.retryCopyWipe(); await self.finishProofs() } }
        }
        watching = CoreStore.shared.$revision.dropFirst().debounce(for: .seconds(0.8), scheduler: DispatchQueue.main).sink { [weak self] _ in
            Task { @MainActor in await self?.sendIfNeeded() }
        }
        reload()
        follow()
        retryCopyWipe()
    }

    #if os(iOS)
    /// Uscendo dall'app: si ferma l'attesa e si spedisce ciò che resta, nel poco tempo che il sistema concede.
    private func enteredBackground() {
        stopFollowing()
        guard isLinked, hasCredentials else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        let end = { if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid } }
        task = UIApplication.shared.beginBackgroundTask { end() }
        Task { await sendIfNeeded(); end() }
    }
    #endif

    /// Comandi che possono durare (la rete): su una coda loro, per non occupare i thread di Swift mentre si aspetta.
    private static let queue = DispatchQueue(label: "it.wellcraft.sync", qos: .utility, attributes: .concurrent)
    static func background(_ cmd: String, _ args: [String: Any] = [:]) async -> Result<J, SyncBridge.Failure> {
        await withCheckedContinuation { c in queue.async { c.resume(returning: SyncBridge.call(cmd, args)) } }
    }

    static func call(_ cmd: String, _ args: [String: Any] = [:], allow: [String] = []) async throws -> J? {
        let r = await Task.detached { SyncBridge.call(cmd, args) }.value
        switch r {
        case .success(let j): return j
        case .failure(let e): if allow.contains(e.code) { return nil }; throw e
        }
    }

    // MARK: Testi

    var stateTitle: String {
        switch state {
        case "linked": return trouble == nil ? "Collegato" : "Fermo"
        case "paused": return "In pausa"
        default: return "Non collegato"
        }
    }

    var pauseText: String {
        link["paused_reason"].str == "demo"
            ? L10n.s("In pausa perché hai caricato i dati di prova. I dati di prova restano su questo dispositivo e non vengono mai inviati.")
            : L10n.s("In pausa perché hai azzerato i dati. Nulla di quello che hai cancellato qui è stato cancellato sull'altro dispositivo.")
    }

    var lastSyncText: String {
        guard let t = link["last_sync_at"].string else { return "Ancora nessuno scambio" }
        let day = String(t.prefix(10)), today = CoreStore.shared.today
        let when = day == today ? String(localized: "oggi, \(Fmt.time(t))") : "\(Fmt.date(day, .short)), \(Fmt.time(t))"
        return L10n.s("Ultimo scambio: ") + when
    }

    /// Una riga per il pulsante «Sincronizza» (iPhone e Desk): esito o ora dell'ultimo scambio.
    var shortStatus: String {
        if state == "unlinked" { return "Non collegato" }
        if isPaused { return "In pausa" }
        if busy { return "Scambio in corso" }
        if let t = trouble { return t.title }
        if failed, let m = message { return m }
        guard let t = link["last_sync_at"].string else { return "Ancora nessuno scambio" }
        let day = String(t.prefix(10))
        return L10n.s("Fatto ") + (day == CoreStore.shared.today ? L10n.s("oggi") : Fmt.date(day, .short)) + String(localized: " alle \(Fmt.time(t))")
    }

    // MARK: Ferma, in attesa, collegato a chi

    /// Perché non si scambia più nulla e che cosa fare. Una sola fonte per iPhone, Mac, barra e Oggi.
    var trouble: SyncTrouble? {
        guard isLinked, closing == nil, let code = noKey ? "no_key" : stop?.code else { return nil }
        var hosting = false, mac = false
        #if os(macOS)
        mac = true; hosting = hostListen != nil
        #endif
        return SyncTrouble.of(code: code, message: stop?.message ?? "", mac: mac, hosting: hosting, internet: onInternet, since: link["stopped_since"].double)
    }

    /// In Oggi solo ciò che dura: un accesso rifiutato subito, il resto dopo tre ore. L'iPhone che parla solo con un Mac o un server di
    /// casa può stare un giorno intero fuori: lì si aspetta un giorno.
    var troubleForToday: SyncTrouble? {
        guard let t = trouble else { return nil }
        #if os(macOS)
        let hours = 3.0
        #else
        let hours = onInternet ? 3.0 : 24.0
        #endif
        return t.shows(after: hours, now: Date()) ? t : nil
    }

    /// Il messaggio dell'ultima azione, se non lo dice già `trouble`.
    var note: String? { trouble != nil && message == stop?.message ? nil : message }

    /// «3 modifiche da inviare, dalle 18:40»: solo se la più vecchia aspetta da almeno un'ora.
    var waitingText: String? {
        guard isLinked else { return nil }
        return SyncTrouble.waiting(link["outgoing"]["count"].int ?? 0, since: link["outgoing"]["since"].double, now: Date())
    }

    /// Chi ha fatto il codice con cui questo dispositivo si è collegato.
    var peerText: String? {
        guard isLinked, let name = link["peer_name"].string else { return nil }
        return String(localized: "Collegato a: \(name)") + (link["peer_trial"].bool ? ". " + L10n.s("È una copia di prova, con dati inventati.") : "")
    }

    static let aiCodeWarning = "Se una IA è già collegata, il codice nuovo la scollega e cancella la sua copia sul server. Per riaverla bisogna chiedere a chi gestisce il server."

    /// Frase per il riepilogo prima del primo scambio.
    var summaryText: String {
        let total = summary["total"].int ?? 0
        if total == 0 { return "Su questo dispositivo non ci sono ancora dati: riceverà quelli dell'altro." }
        return String(localized: "Su questo dispositivo ci sono \(total) \(total == 1 ? L10n.s("voce") : L10n.s("voci")).")
    }

    var summaryAreas: [(String, Int)] {
        summary["tables"].dict.compactMap { k, v in (v as? NSNumber).map { (SyncModel.tableName(k), $0.intValue) } }.sorted { $0.1 > $1.1 }
    }
}

/// Immagine SwiftUI del codice QR.
struct SyncQRView: View {
    let text: String
    var body: some View {
        if let cg = SyncQR.image(text) {
            Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit()
                .padding(10).background(Color.white, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Codice QR di abbinamento")
        }
    }
}
