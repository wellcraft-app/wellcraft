import SwiftUI
#if os(iOS)
import UIKit
#endif

// La copia per recuperare i dati su un telefono nuovo. La copia la cifra e la spedisce il nucleo
// (core/src/sync/copy.rs); qui ci sono il codice di recupero, nel Portachiavi, e le due schermate.
// Da non confondere con «Copia cifrata su questo dispositivo» (s7), che non esce dal telefono.

/// Vero quando la copia per recuperare i dati è provata. Finché è falso non la si propone da nessuna parte, e il
/// primo avvio avvisa. Per provarla si apre l'app con `--prova-copia`.
enum RecoveryCopy {
    private static let tested = false
    static let offered = tested || CraftLaunch.args.contains("--prova-copia")
}

extension SyncKeychain {
    /// I codici di recupero, uno per server: le sole voci che iCloud può portare su un altro dispositivo della persona.
    /// Le chiavi della sincronizzazione restano legate a questo telefono.
    private static func recoveryQuery(_ relay: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: recoveryService, kSecAttrSynchronizable as String: true]
        if let relay { q[kSecAttrAccount as String] = relay }
        return q
    }

    /// Tutti, il più recente per primo.
    static func recoveryCodes() -> [String] {
        if let m = memory { return m.filter { $0.key.hasPrefix("recovery ") }.map(\.value) }
        var q = recoveryQuery(nil)
        q[kSecReturnData as String] = true; q[kSecReturnAttributes as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitAll
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let list = out as? [[String: Any]] else { return [] }
        let when = { (x: [String: Any]) in x[kSecAttrModificationDate as String] as? Date ?? .distantPast }
        return list.sorted { when($0) > when($1) }.compactMap { ($0[kSecValueData as String] as? Data).flatMap { String(data: $0, encoding: .utf8) } }
    }

    static func recoveryCode(_ relay: String) -> String? {
        if let m = memory { return m["recovery \(relay)"] }
        var q = recoveryQuery(relay)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Vero solo se, riletto, è proprio quello: senza il codice la copia non si apre più.
    static func setRecoveryCode(_ code: String, relay: String) -> Bool {
        if memory != nil { memory?["recovery \(relay)"] = code; return true }
        let data = [kSecValueData as String: Data(code.utf8)]
        if SecItemUpdate(recoveryQuery(relay) as CFDictionary, data as CFDictionary) == errSecItemNotFound {
            var q = recoveryQuery(relay)
            q[kSecValueData as String] = Data(code.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(q as CFDictionary, nil)
        }
        return recoveryCode(relay) == code
    }

    /// La copia non c'è più: il suo codice non serve, e una copia nuova ne avrà uno nuovo.
    static func deleteRecoveryCode(_ relay: String) {
        if memory != nil { memory?["recovery \(relay)"] = nil; return }
        SecItemDelete(recoveryQuery(relay) as CFDictionary)
    }
}

extension SyncModel {
    static let wipeKey = "copy.wipe"
    private static let wipeToken = "copy-wipe"
    /// Vero anche se una copia non c'è mai stata, o se l'ha fatta un altro telefono: da qui non si sa.
    static var copyLeftText: String { L10n.s("Il server non ha ancora confermato di aver cancellato la copia per il recupero, se c’era. L’app riprova da sola finché non risponde.") }
    static var copyRefusedText: String { L10n.s("Il server non accetta più questo telefono: la copia per il recupero, se c’è ancora, non si può togliere da qui.") }
    /// L'avviso sulla copia rimasta, se c'è.
    var copyNote: String? { copyLeft ? Self.copyLeftText : copyRefused ? Self.copyRefusedText : nil }

    /// Il segreto della copia. La prima volta nasce qui; se il Portachiavi non lo conserva, la copia non si fa.
    private func copySecret() -> String? {
        let relay = link["relay"].str
        if let code = SyncKeychain.recoveryCode(relay), case .success(let c) = SyncBridge.call("sync.copy.parse", ["code": code]) {
            return c["secret"].string
        }
        guard case .success(let made) = SyncBridge.call("sync.copy.code", ["relay": relay]), let code = made["code"].string else { return nil }
        return SyncKeychain.setRecoveryCode(code, relay: relay) ? made["secret"].string : nil
    }

    /// Dopo ogni scambio riuscito: il nucleo decide se c'è da rifare la copia, o da cancellarla.
    /// `replace`: la persona ha scelto di sostituire una copia che questo telefono non conosce.
    func updateCopy(now: Bool = false, replace: Bool = false) async {
        #if os(iOS)
        guard isLinked, onInternet, !copying, !recovering, now || Date() >= copyRetryAt,
              let key = SyncKeychain.get("key"), let token = SyncKeychain.get("token") else { return }
        copying = true
        defer { copying = false }
        let wiped = await finishCopyWipe()
        guard wiped || UserDefaults.standard.string(forKey: Self.wipeKey) != link["relay"].string else { return }
        var args: [String: Any] = ["key": key, "token": token, "force": now, "replace": replace]
        if case .success(let s) = SyncBridge.call("sync.copy.status"), s["consent"].bool {
            guard let secret = copySecret() else {
                copyError = "Il Portachiavi non risponde: la copia non è stata fatta."
                copyRetryAt = Date().addingTimeInterval(300)
                return
            }
            args["secret"] = secret
        }
        switch await Self.background("sync.copy.run", args) {
        case .success(let r):
            copyState = r["state"].str; copyError = nil
            if copyState == "erased" { dropRecoveryCode(link["relay"].str, if: r["removed"].bool) }
        case .failure(let e): copyError = e.message; copyRetryAt = Date().addingTimeInterval(300)
        }
        #endif
    }

    /// «Cancella tutto», anche chiesto da un altro dispositivo, e «Scollega»: sparisce anche la copia sul server. Senza rete si riprova.
    /// Server e token vanno letti prima: dopo, questo telefono non li ricorda più. Qui restano finché non si è riusciti.
    /// `say`: se il primo tentativo non riesce lo si dice subito, oltre che nelle pagine.
    func wipeCopy(relay: String, token: String?, say: Bool = false) {
        #if os(iOS)
        guard relay.hasPrefix("https://"), let token else { return }
        // Il Portachiavi non conserva il token: dopo non si potrà riprovare. Si prova ora, e se non riesce lo si dice.
        guard SyncKeychain.set(Self.wipeToken, token) else {
            Task {
                switch await Self.background("sync.copy.remove", ["relay": relay, "token": token]) {
                case .success(let r): dropRecoveryCode(relay, if: r["removed"].bool)
                case .failure(let e) where e.code == "relay_unauthorized": copyRefused = true
                case .failure: CoreStore.shared.failure = CoreFailure(code: "copy", message: L10n.s("La copia cifrata sul server non è stata cancellata: il server non ha risposto e il Portachiavi non permette di riprovare. Chiedi a chi gestisce il server di cancellarla."))
                }
            }
            return
        }
        UserDefaults.standard.set(relay, forKey: Self.wipeKey)
        copyLeft = true; copyRefused = false
        Task {
            await finishCopyWipe()
            // `copyNote` e non la risposta: un'altra richiesta partita insieme può essere già riuscita.
            if let note = copyNote, say, CoreStore.shared.failure == nil { CoreStore.shared.failure = CoreFailure(code: "copy", message: L10n.s("I dati su questo telefono sono cancellati.") + " " + note) }
            retryCopyWipe()
        }
        #endif
    }

    /// All'avvio, tornando nell'app e dopo un tentativo non riuscito: una volta al minuto, finché il server non risponde.
    func retryCopyWipe() {
        guard copyLeft, copyRetry == nil else { return }
        copyRetry = Task {
            while !Task.isCancelled, !(await finishCopyWipe()) { try? await Task.sleep(nanoseconds: 60_000_000_000) }
            copyRetry = nil
        }
    }

    /// Vero se non resta nulla da cancellare.
    @discardableResult
    func finishCopyWipe() async -> Bool {
        guard let relay = UserDefaults.standard.string(forKey: Self.wipeKey), let token = SyncKeychain.get(Self.wipeToken) else { return true }
        var refused = false
        switch await Self.background("sync.copy.remove", ["relay": relay, "token": token]) {
        case .success(let r): dropRecoveryCode(relay, if: r["removed"].bool)
        // Un altro telefono ha preso il posto di questo, o questo è stato tolto dal gruppo: riprovare non serve.
        case .failure(let e) where e.code == "relay_unauthorized": refused = true
        case .failure: return false
        }
        // Se intanto ne è stata chiesta un'altra, quella resta.
        guard UserDefaults.standard.string(forKey: Self.wipeKey) == relay, SyncKeychain.get(Self.wipeToken) == token else { return false }
        forgetCopyWipe()
        copyRefused = refused
        return true
    }

    func forgetCopyWipe() {
        copyLeft = false; copyRefused = false
        UserDefaults.standard.removeObject(forKey: Self.wipeKey)
        SyncKeychain.delete(Self.wipeToken)
    }

    /// Il codice può essere di un altro telefono della stessa persona: si toglie solo se la copia l'ha cancellata questo.
    private func dropRecoveryCode(_ relay: String, if removed: Bool) {
        if removed { SyncKeychain.deleteRecoveryCode(relay) }
    }

    /// Sul telefono nuovo: riporta i dati, riprende il posto del telefono perso e torna a sincronizzare.
    func recover(code: String) async throws {
        guard !recovering else { return }
        _ = try SyncBridge.call("sync.copy.parse", ["code": code]).get()
        recovering = true
        stopFollowing()
        // Se non riesce, un telefono già collegato resta com'era e riprende a sincronizzare.
        defer { recovering = false; reload(); follow(restart: true) }
        let r = try await Self.call("sync.copy.restore", ["code": code]) ?? J(nil)
        MoreData.recovered(CoreStore.shared)
        guard SyncKeychain.set("key", r["key"].str), SyncKeychain.set("token", r["token"].str) else {
            throw SyncBridge.Failure(code: "keychain", message: "I dati sono tornati, ma il Portachiavi non risponde: riprova.")
        }
        _ = SyncKeychain.setRecoveryCode(code, relay: r["relay"].str)
        _ = try await Self.call("sync.link", ["key": r["key"].str, "group": r["group"].str, "relay": r["relay"].str, "slot": r["slot"].str])
        // I blocchi del telefono perso ancora in viaggio tengono i loro numeri: i nuovi vengono dopo.
        _ = try await Self.call("sync.net.skip", ["n": (r["next_n"].int ?? 0) - 1])
        copyState = ""; copyError = nil
        forgetCopyWipe()
        reload(); CoreStore.shared.refresh()
        await syncNow()
    }
}

// MARK: - La copia sul server

struct MoreDataCopyScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @State private var showCode = false
    @State private var askOff = false
    @State private var askReplace = false

    var body: some View {
        let choice = core.get("privacy.get")["choices"].array.first { $0["purpose"].str == "copy" }
        let on = choice?["granted"].bool ?? false
        MorePage(title: "Recupera i tuoi dati") {
            if let c = choice {
                MoreCard(pad: true, spacing: 0) {
                    Text(L10n.s(c["title"].str)).todayFont(21, .semibold).tracking(-0.6)
                    MoreBody(text: c["text"].str)
                }
            } else {
                MoreWarn(lead: "La copia non è ancora disponibile in questa versione.")
            }
            if on { active }
            if let e = sync.copyError { MoreWarn(lead: e) }
        } foot: {
            if choice != nil && !on { MoreButton(title: "Attiva la copia") { set(true) } }
            if on {
                MoreButton(title: sync.copying ? L10n.s("Sto salvando…") : L10n.s("Fai la copia adesso")) { Task { await sync.updateCopy(now: true) } }.disabled(sync.copying || sync.copyState == "other")
                MoreButton(title: "Togli la copia", style: .danger) { askOff = true }
            }
        }
        .alert("Togliere la copia?", isPresented: $askOff) {
            Button("Togli la copia", role: .destructive) { showCode = false; set(false) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("La copia si cancella dal server. Se perdi il telefono, i dati non si recuperano da lì.") }
        .alert("Sostituire la copia?", isPresented: $askReplace) {
            Button("Sostituisci", role: .destructive) { Task { await sync.updateCopy(now: true, replace: true) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text(sync.copyState == "fuller" ? L10n.s("La copia sul server si cancella, compresi i dati della versione completa. Al suo posto va ciò che hai su questo telefono.") : L10n.s("La copia che c’è sul server si cancella e al suo posto va ciò che hai su questo telefono.")) }
        .onAppear { sync.reload() }
    }

    @ViewBuilder private var active: some View {
        if sync.copyState == "other" {
            MoreWarn(lead: "Sul server c’è già una copia fatta da un altro telefono. ", strong: "Recuperala", tail: ", oppure sostituiscila con i dati di questo.")
            MoreButton(title: "Recupera i miei dati") { router.open("copia-recupera") }
            MoreButton(title: "Sostituisci la copia", style: .dangerGhost) { askReplace = true }
        } else if sync.copyState == "fuller" {
            MoreWarn(lead: "La copia sul server non è cambiata. ", strong: "Contiene anche dati della versione completa di WellCraft", tail: ", che questa app non conserva. Se la sostituisci, da lì non si recuperano più.")
            MoreButton(title: "Sostituisci la copia", style: .dangerGhost) { askReplace = true }
        }
        MoreCard(spacing: 12) { MoreInfoRow(icon: "check", title: "Copia attiva", detail: last) }
        MoreLabel(text: "Codice di recupero")
        MoreCard(pad: true, spacing: 10) {
            MoreBody(text: "Con il Portachiavi iCloud attivo, il codice arriva da solo sul telefono nuovo. Altrimenti conservalo fuori da questo telefono: senza, la copia non si apre. Chi ha il codice può leggere i tuoi dati.")
            if showCode, let c = SyncKeychain.recoveryCode(sync.link["relay"].str) {
                SyncQRView(text: c).frame(maxWidth: 220).padding(.top, 10)
                Text(L10n.s(c)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding(.top, 8)
                ShareLink("Salva il codice", item: c).todayFont(15, .medium).frame(minHeight: 44)
                Button("Nascondi") { showCode = false }.todayFont(15, .medium).frame(minHeight: 44)
            } else {
                Button("Mostra il codice") { reveal() }.todayFont(15, .medium).frame(minHeight: 44)
                    .disabled(SyncKeychain.recoveryCode(sync.link["relay"].str) == nil)
            }
        }
    }

    private var last: String {
        _ = sync.copyState
        guard case .success(let s) = SyncBridge.call("sync.copy.status"), let at = s["at"].int else { return "Nessuna copia ancora" }
        return L10n.s("Ultima copia: ") + Date(timeIntervalSince1970: Double(at)).formatted(date: .abbreviated, time: .shortened)
    }

    private func reveal() {
        Task { if await OwnerCheck.authenticate(reason: "Mostra il codice di recupero").ok { showCode = true } }
    }

    private func set(_ on: Bool) {
        guard core.perform("privacy.set", ["purpose": "copy", "granted": on]) != nil else { return }
        Task { await sync.syncNow(); await sync.updateCopy(now: true) }
    }
}

// MARK: - Sul telefono nuovo

struct MoreRecoverScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var sync = SyncModel.shared
    @State private var code = ""
    @State private var found = false
    @State private var others: [String] = []
    @State private var scanning = false
    @State private var done = false
    @State private var error: String?

    var body: some View {
        MorePage(title: "Recupera i miei dati", onBack: leave) {
            if done {
                MoreCard(pad: true, spacing: 0) {
                    Text("I tuoi dati sono tornati").todayFont(21, .semibold).tracking(-0.6)
                    MoreBody(text: "Questo telefono ha preso il posto di quello di prima, che non può più entrare. Foto e file dei documenti non sono nella copia.")
                }
            } else if found {
                MoreCard(pad: true, spacing: 0) {
                    Text("Ho trovato il tuo codice").todayFont(21, .semibold).tracking(-0.6)
                    MoreBody(text: "Era nel tuo Portachiavi. Se usi ancora WellCraft su un altro iPhone, quello verrà scollegato.")
                }
            } else {
                MoreCard(pad: true, spacing: 0) {
                    Text("Il codice di recupero").todayFont(21, .semibold).tracking(-0.6)
                    MoreBody(text: "È quello che hai salvato quando hai attivato la copia. Se usi ancora WellCraft su un altro iPhone, quello verrà scollegato.")
                    TextField("WCRECUPERO1.…", text: $code, axis: .vertical)
                        .font(.system(.subheadline, design: .monospaced)).lineLimit(2...5).padding(.top, 12).autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    #if os(iOS)
                    Button("Incolla dagli appunti") { if let s = UIPasteboard.general.string { code = s } }.todayFont(15, .medium).padding(.top, 8)
                    #endif
                }
            }
            if let e = error { MoreWarn(lead: e) }
        } foot: {
            if done {
                MoreButton(title: "Fine") { leave() }
            } else {
                MoreButton(title: sync.recovering ? L10n.s("Recupero i dati…") : L10n.s("Recupera i miei dati")) { go() }.disabled(sync.recovering || code.isEmpty)
                #if os(iOS)
                if !found { MoreButton(title: "Inquadra il QR", style: .ghost) { scanning = true } }
                #endif
                if found { MoreButton(title: "Usa un altro codice", style: .ghost) { code = others.isEmpty ? "" : others.removeFirst(); found = !code.isEmpty } }
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) { SyncScanner { c in scanning = false; if let c { code = c; go() } } }
        #endif
        .onAppear {
            sync.reload()
            let list = SyncKeychain.recoveryCodes()
            if code.isEmpty, let c = list.first { code = c; found = true; others = Array(list.dropFirst()) }
        }
    }

    /// Vale sia per la schermata aperta da Altro sia per il foglio del primo avvio.
    private func leave() { dismiss() }

    private func go() {
        error = nil
        Task {
            do { try await sync.recover(code: code); done = true } catch { self.error = error.localizedDescription }
        }
    }
}
