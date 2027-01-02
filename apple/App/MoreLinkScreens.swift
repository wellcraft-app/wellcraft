import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// Collegamenti: Apple Salute (s6), sincronizzazione (s7), MCP (s8), professionisti e invito (s9), account.
// Le parti che dipendono da un server stanno dietro le interfacce di MoreServices.swift e dichiarano «non collegato».

enum MoreClipboard {
    static func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}

// MARK: - Apple Salute

#if !WC_STORE
struct MoreHealthLinkScreen: View {
    enum Forced { case linked, noData, denied }
    var forced: Forced?
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.scenePhase) private var phase
    @State private var snapshot = HealthSnapshot()
    /// Quando è finita l'ultima lettura: nullo finché non si è letto.
    @State private var readAt: Date?
    @State private var message: String?
    @State private var loaded = false
    @State private var manualWeight = false

    var body: some View {
        let linked = forced != nil || core.prefs.bool("health.linked")
        let denied = forced == .denied || (forced == nil && linked && core.prefs.bool("health.denied"))
        let snap = forced == .linked ? HealthSnapshot(weight: "78 kg", steps: "6.240 passi", heartRate: nil) : (forced == .noData ? HealthSnapshot() : snapshot)
        MorePage(title: "Apple Salute", onBack: nil) {
            if !linked { before } else if denied { deniedBody } else if snap.isEmpty && loaded || forced == .noData { noData } else { connected(snap) }
        } foot: {
            if denied {
                MoreButton(title: "Va bene così") { router.back() }
                MoreButton(title: "Smetti di usare Apple Salute", style: .text) { core.setPref("health.linked", "false"); core.setPref("health.denied", "false") }
            } else if !linked {
                MoreButton(title: "Continua") { connect() }
                MoreButton(title: "Non ora", style: .text) { router.back() }
            } else if snap.isEmpty && (loaded || forced == .noData) {
                MoreButton(title: "Va bene così") { router.back() }
            } else {
                MoreButton(title: "Gestisci in Salute di Apple", style: .ghost) { openHealthApp() }
                MoreButton(title: "Smetti di usare Apple Salute", style: .danger) { core.setPref("health.linked", "false"); snapshot = HealthSnapshot(); readAt = nil; loaded = false }
                MoreNote(text: "I dati già letti restano in WellCraft.")
            }
        }
        .sheet(isPresented: $manualWeight) { MoreManualWeightSheet().environmentObject(core) }
        .task { if forced == nil && core.prefs.bool("health.linked") { recheckDenied(); await refresh() } }
        // iOS non ripropone la richiesta: il permesso si cambia fuori dall'app, quindi si ricontrolla al ritorno.
        .onChange(of: phase) { _, ph in if ph == .active && forced == nil && core.prefs.bool("health.linked") { recheckDenied(); Task { await refresh() } } }
    }

    private var deniedBody: some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text("Accesso non consentito").todayFont(20, .semibold).tracking(-0.5)
                MoreBody(text: "Hai detto di no ad Apple Salute. WellCraft funziona lo stesso: peso e misure si inseriscono a mano.")
            }
            MoreLabel(text: "Per riattivarlo")
            MoreCard(spacing: 8) {
                #if os(iOS)
                MoreRow(icon: "health", area: .health, title: "Apri l’app Salute", detail: "Tra le app collegate scegli WellCraft e accendi le voci") { openHealthApp() }
                #endif
                MoreRow(icon: "aspect", title: "Apri le impostazioni del sistema", detail: "Pagina di WellCraft") { MoreReminders.openSystemSettings(health: true) }
                MoreRow(icon: "ruler", title: "Inserisci il peso a mano") { manualWeight = true }
            }
            MoreNote(text: "iOS non mostra di nuovo la richiesta: il permesso si cambia solo da lì. Quando torni qui, WellCraft ricontrolla da sé.")
        }
    }

    private func recheckDenied() {
        let d = MoreServices.health.writeDenied
        if d != core.prefs.bool("health.denied") { core.setPref("health.denied", d ? "true" : "false") }
    }

    private var before: some View {
        Group {
            MoreLabel(text: "WellCraft legge")
            MoreCard(spacing: 8) {
                MoreInfoRow(icon: "health", area: .health, title: "Peso")
                MoreInfoRow(icon: "health", area: .health, title: "Passi")
                MoreInfoRow(icon: "health", area: .health, title: "Frequenza cardiaca")
            }
            MoreLabel(text: "WellCraft scrive")
            MoreCard(spacing: 8) { MoreInfoRow(icon: "train", area: .train, title: "Allenamenti") }
            MoreNote(text: "Facoltativo. iOS ti chiede cosa consentire, voce per voce.")
            if let message { MoreWarn(lead: message) }
        }
    }

    private var noData: some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text("Nessun dato ricevuto").todayFont(20, .semibold).tracking(-0.5)
                MoreBody(text: "Controlla i permessi: iOS non dice all’app se la lettura è negata.")
            }
            MoreLabel(text: "Cosa puoi fare")
            MoreCard(spacing: 8) {
                MoreRow(title: "Apri Impostazioni di iOS", detail: "Salute › Accesso ai dati › WellCraft") { MoreReminders.openSystemSettings(health: true) }
                MoreRow(icon: "ruler", title: "Inserisci il peso a mano") { manualWeight = true }
            }
            MoreCard(spacing: 12) {
                MoreInfoRow(icon: "train", area: .train, title: "Scrittura allenamenti", value: "Non consentita")
            }
        }
    }

    private func connected(_ s: HealthSnapshot) -> some View {
        Group {
            MoreNote(text: lastRead.map { String(localized: "Collegata · ultima lettura \($0)") } ?? L10n.s("Collegata")).padding(.top, 0)
            MoreLabel(text: "WellCraft legge")
            MoreCard(spacing: 8) {
                MoreInfoRow(icon: "health", area: .health, title: "Peso", value: s.weight ?? L10n.s("Nessun dato"))
                MoreInfoRow(icon: "health", area: .health, title: "Passi", value: s.steps ?? L10n.s("Nessun dato"))
                MoreInfoRow(icon: "health", area: .health, title: "Frequenza cardiaca", value: s.heartRate ?? L10n.s("Nessun dato"))
            }
            MoreLabel(text: "WellCraft scrive")
            MoreCard(spacing: 8) { MoreInfoRow(icon: "train", area: .train, title: "Allenamenti", value: "Attivo") }
        }
    }

    private var lastRead: String? { forced == .linked ? "oggi, 17:10" : readAt.map { Self.when($0) } }
    static func when(_ at: Date, now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = L10n.locale
        if Calendar.current.isDate(at, inSameDayAs: now) { f.dateFormat = "HH:mm"; return String(localized: "oggi, \(f.string(from: at))") }
        f.dateFormat = "d MMM, HH:mm"; return f.string(from: at)
    }

    private func connect() {
        message = nil
        Task {
            do {
                try await MoreServices.health.requestAccess()
                core.setPref("health.linked", "true")
                recheckDenied()
                await refresh()
            } catch { message = error.localizedDescription }
        }
    }
    private func refresh() async {
        let s = await MoreServices.health.read()
        snapshot = s; readAt = Date(); loaded = true
        var items: [[String: Any]] = []
        if let w = s.weightKg, let at = s.weightAt { items.append(["kind": "weight", "value": w, "unit": "kg", "at": at]) }
        if let b = s.bpm, let at = s.bpmAt { items.append(["kind": "heart_rate", "value": b, "unit": "bpm", "at": at]) }
        if !items.isEmpty { _ = core.perform("health.measurements.import", ["items": items]) }
    }
    private func openHealthApp() {
        #if os(iOS)
        if let u = URL(string: "x-apple-health://") { UIApplication.shared.open(u) }
        #endif
    }
}

extension MoreReminders {
    /// Apre le impostazioni di sistema (per Salute, la pagina dell'app).
    static func openSystemSettings(health: Bool) { openSystemSettings() }
}

struct MoreManualWeightSheet: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: String?
    var body: some View {
        MorePage(title: "Peso", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                HStack {
                    TextField("78,0", text: $text).todayFont(28, .semibold)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Text("kg").todayFont(17).foregroundStyle(MoreStyle(.light).t.sub)
                }.frame(minHeight: 52)
            }
            HealthNumberAsk(text: $text)
            if let error { MoreNote(text: error) }
            MoreNote(text: "Si salva nelle misure di Salute, con la data di adesso.")
        } foot: {
            MoreButton(title: "Salva") {
                guard let v = Fmt.plain(text) else { error = "Scrivi il peso come numero, per esempio 78,0."; return }
                do { try core.run("health.measurements.save", ["kind": "weight", "value": v, "unit": "kg", "at": String(localized: "\(core.today)T\(core.nowTime):00")]); dismiss() }
                catch let e as CoreFailure { error = e.message } catch {}
            }.disabled(HealthNumberAsk.open(text))
        }.leaveAsks(text)
    }
}
#endif

// MARK: - Sincronizzazione

struct MoreSyncScreen: View {
    enum Forced { case offer, active }
    var forced: Forced?
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @State private var plan: String?
    @State private var message: String?
    @State private var askKey = false
    @State private var keyInput = ""
    @State private var keyPurpose = "copy"
    @State private var askStop = false
    @State private var lastCopy: Date?
    @State private var conflict: SyncConflict?

    var body: some View {
        let active = forced == .active || (forced == nil && core.prefs.bool("sync.local"))
        MorePage(title: "Sincronizzazione", kind: .modal) { active ? AnyView(activeBody) : AnyView(offer) } foot: {
            if active {
                MoreButton(title: "Copia ora") { keyPurpose = "copy"; keyInput = ""; askKey = true }
                MoreButton(title: "Ripristina dalla copia", style: .ghost) { keyPurpose = "restore"; keyInput = ""; askKey = true }
                MoreButton(title: "Smetti di usare la copia", style: .danger) { askStop = true }
            } else {
                MoreButton(title: "Scegli un piano", style: plan == nil ? .off : .primary) { subscribe() }.disabled(plan == nil)
                MoreButton(title: "No, grazie", style: .ghost) { router.sheet != nil ? router.sheet = nil : router.back() }
            }
        }
        .alert("Chiave di recupero", isPresented: $askKey) {
            SecureField("Chiave", text: $keyInput)
            Button(L10n.s(keyPurpose == "copy" ? L10n.s("Copia") : L10n.s("Ripristina"))) { runKey() }
            Button("Annulla", role: .cancel) {}
        } message: { Text(L10n.s(keyPurpose == "copy" ? L10n.s("Scrivi la chiave per cifrare la copia. L’app non la conserva.") : L10n.s("Scrivi la chiave con cui hai cifrato la copia. I dati attuali verranno sostituiti."))) }
        .alert("Smettere di usare la copia?", isPresented: $askStop) {
            Button("Elimina la copia", role: .destructive) { stop() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("La copia cifrata su questo dispositivo viene cancellata. I tuoi dati non cambiano.") }
        .sheet(item: $conflict) { c in
            MoreSyncConflictScreen(conflict: c) { keep in resolve(c, keep: keep) }.environmentObject(router).environmentObject(core)
        }
        .onAppear { lastCopy = MoreServices.sync.lastUpload }
    }

    private var offer: some View {
        let sync = MoreServices.sync
        return Group {
            MoreCard(pad: true, spacing: 0) {
                Text("I tuoi dati su più dispositivi").todayFont(21, .semibold).tracking(-0.6)
                MoreBody(text: "L’app resta gratuita. Paghi solo il server.")
            }
            MoreCard(spacing: 12) {
                ForEach(sync.plans) { p in
                    Button { plan = p.id } label: {
                        HStack(spacing: 11) {
                            VStack(alignment: .leading, spacing: 3) { Text(L10n.s(p.name)).todayFont(15, .medium); MoreTag(text: "segnaposto") }
                            Spacer()
                            Text(L10n.s(p.price)).todayFont(13).foregroundStyle(MoreStyle(scheme).t.sub)
                            MoreRadio(on: plan == p.id)
                        }.padding(.vertical, 6).frame(minHeight: 52).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(plan == p.id ? .isSelected : [])
                }
            }
            MoreCard(spacing: 12) {
                MoreInfoRow(icon: "lock", title: "Copia cifrata", detail: "Se perdi la chiave, la copia non si apre")
                MoreInfoRow(icon: "sync", title: "Rinnovo automatico", detail: "Disdetta in un tocco")
            }
            MoreWarn(lead: "Non collegato: ", strong: "il server non c’è ancora", tail: " e i pagamenti non sono attivi. I prezzi sono segnaposto e non viene addebitato nulla.")
            MoreLabel(text: "Intanto")
            MoreCard(spacing: 8) {
                MoreRow(icon: "lock", title: "Copia cifrata su questo dispositivo", detail: "Funziona senza server e senza rete") { router.open("s7c") }
                MoreRow(icon: "user", title: "Account", detail: MoreServices.account(core).email ?? L10n.s("Facoltativo"), chevron: true) { router.open("account") }
            }
            if let message { MoreNote(text: message) }
        }
    }

    private var activeBody: some View {
        let sync = MoreServices.sync
        return Group {
            MoreNote(text: lastText).padding(.top, 0)
            MoreCard(spacing: 8) {
                MoreInfoRow(title: "Copia cifrata su questo dispositivo", detail: String(localized: "Server non collegato · \(sync.isConnected ? L10n.s("sincronizzata") : L10n.s("non sincronizzata"))"), value: nil)
                MoreRow(icon: "lock", title: "Chiave di recupero", detail: "Salvala fuori da questo telefono") { router.open("s7c") }
                MoreInfoRow(icon: "offline", title: "Dispositivi", value: String(localized: "\(sync.deviceCount) dispositivo"))
                MoreRow(icon: "user", title: "Account", value: MoreServices.account(core).email ?? L10n.s("Nessuno")) { router.open("account") }
            }
            if let message { MoreNote(text: message) }
            MoreNote(text: "È una copia sul tuo dispositivo, non una sincronizzazione: l’altro dispositivo non la vede. Quando il server sarà collegato, la stessa chiave aprirà la copia online.")
        }
    }

    private var lastText: String {
        if forced == .active { return "Attiva · ultima copia oggi, 17:05" }
        guard let d = lastCopy else { return "Attiva · ancora nessuna copia" }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "d MMM, HH:mm"
        return String(localized: "Attiva · ultima copia \(f.string(from: d).replacingOccurrences(of: ".", with: ""))")
    }

    private func subscribe() {
        guard let p = MoreServices.sync.plans.first(where: { $0.id == plan }) else { return }
        Task { do { try await MoreServices.sync.subscribe(to: p) } catch { message = error.localizedDescription } }
    }
    private func runKey() {
        let key = keyInput; keyInput = ""
        guard SyncKey.hash(key) == core.prefs.str("sync.key_hash") else { message = "La chiave non è quella che hai verificato. Controlla di averla scritta giusta."; return }
        let purpose = keyPurpose
        Task {
            do {
                // Prima di scrivere o sostituire, si legge la copia esistente e la si confronta (settings.sync.compare).
                let copyData: Data? = MoreServices.sync.lastUpload == nil ? nil : try await MoreServices.sync.download(recoveryKey: key)
                let copyObj = copyData.flatMap { try? JSONSerialization.jsonObject(with: $0) }
                let cmp = try core.call("settings.sync.compare", copyObj.map { ["copy": $0] } ?? [:])
                let state = cmp["state"].str
                if purpose == "copy" {
                    if let copyData, state == "conflict" || state == "copy_changed" {
                        conflict = try SyncConflict.make(core, copy: copyData, key: key, purpose: purpose, baseAt: cmp["base_at"].string); return
                    }
                    try await upload(key)
                } else {
                    guard let copyData else { message = "Non c’è ancora nessuna copia su questo dispositivo."; return }
                    if state == "same" { message = "Questo dispositivo e la copia hanno già gli stessi dati."; return }
                    if state == "conflict" || state == "local_changed" {
                        conflict = try SyncConflict.make(core, copy: copyData, key: key, purpose: purpose, baseAt: cmp["base_at"].string); return
                    }
                    try restore(copyData, key: key)
                }
            } catch let e as CoreFailure { core.failure = e } catch { message = error.localizedDescription }
        }
    }

    private func upload(_ key: String) async throws {
        let data = try MoreData.exportAll(core), print = try MoreData.fingerprint(core, data)
        lastCopy = try await MoreServices.sync.upload(data, recoveryKey: key)
        // L'impronta è della copia: ciò che si scrive mentre si salva resta da copiare.
        try core.run("settings.sync.mark", ["fingerprint": print])
        message = "Copia cifrata salvata su questo dispositivo."
    }
    private func restore(_ data: Data, key: String) throws {
        // L'importazione sostituisce anche le impostazioni: la chiave verificata e lo stato della copia si riscrivono.
        let keyHash = core.prefs.str("sync.key_hash")
        try MoreData.importAll(core, data: data)
        try core.run("settings.set_many", ["values": ["sync.key_hash": keyHash, "sync.local": "true"]])
        try core.run("settings.sync.mark")
        message = "Dati ripristinati dalla copia."
    }
    private func resolve(_ c: SyncConflict, keep: SyncConflict.Side) {
        conflict = nil
        guard let data = c.copyData, let key = c.key else { return }
        Task {
            do {
                if keep == .device { try await upload(key); message = "Tenuti i dati di questo dispositivo: la copia è stata aggiornata." }
                else { try restore(data, key: key); message = "Tenuta la copia: i dati di questo dispositivo sono stati sostituiti (prima è stata salvata una copia di sicurezza)." }
            } catch let e as CoreFailure { core.failure = e } catch { message = error.localizedDescription }
        }
    }
    private func stop() {
        try? FileManager.default.removeItem(at: CoreStore.shared.databaseURL.deletingLastPathComponent().appendingPathComponent("Copia locale", isDirectory: true))
        core.setPref("sync.local", "false"); lastCopy = nil
    }
}

// MARK: - Conflitto della sincronizzazione (s7d)

/// Due versioni diverse dei dati: questo dispositivo e la copia cifrata. Lo stato viene da `settings.sync.compare`.
struct SyncConflict: Identifiable {
    enum Side { case device, copy }
    struct Version { let title: String, when: String, areas: [(title: String, rows: Int)], total: Int }
    let id = UUID()
    let device: Version, copy: Version
    var copyData: Data? = nil
    var key: String? = nil

    private static func short(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "d MMM, HH:mm"
        return f.string(from: d).replacingOccurrences(of: ".", with: "")
    }
    private static func version(_ s: MoreDumpSummary, title: String, when: String) -> Version {
        Version(title: title, when: when, areas: s.areas.filter { $0.area != "settings" }.map { (MoreData.areaTitles[$0.area] ?? $0.area, $0.rows) }, total: s.totalRows)
    }

    @MainActor static func make(_ core: CoreStore, copy: Data, key: String, purpose: String, baseAt: String?) throws -> SyncConflict {
        let mine = try MoreData.summarize(MoreData.exportAll(core), core: core)
        let theirs = try MoreData.summarize(copy, core: core)
        let local = DateFormatter(); local.locale = Locale(identifier: "en_US_POSIX"); local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let since = baseAt.flatMap { local.date(from: $0) }.map { String(localized: "modificato dopo la copia del \(short($0))") } ?? L10n.s("nessuna copia registrata da qui")
        let saved = theirs.exportedAt.flatMap { ISO8601DateFormatter().date(from: $0) }.map { String(localized: "salvata il \(short($0))") } ?? L10n.s("data non indicata")
        return SyncConflict(device: version(mine, title: String(localized: "Questo \(MoreFmt.device)"), when: String(localized: "Adesso · \(since)")),
                            copy: version(theirs, title: "Copia cifrata", when: saved.prefix(1).uppercased() + saved.dropFirst()),
                            copyData: copy, key: key)
    }

    /// Solo per il confronto visivo (rotta s7d): dati inventati, date fisse.
    static let sample = SyncConflict(
        device: Version(title: "Questo iPhone", when: "Adesso · modificato dopo la copia del 3 dic, 21:40",
                        areas: [("Allenamento", 214), ("Nutrizione", 96), ("Salute", 31)], total: 341),
        copy: Version(title: "Copia cifrata", when: "Salvata il 4 dic, 08:15",
                      areas: [("Allenamento", 209), ("Nutrizione", 101), ("Salute", 31)], total: 341))
}

struct MoreSyncConflictScreen: View {
    let conflict: SyncConflict
    var onKeep: (SyncConflict.Side) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var choice: SyncConflict.Side?

    var body: some View {
        MorePage(title: "Conflitto", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                Text("Due versioni diverse").todayFont(21, .semibold).tracking(-0.6)
                MoreBody(text: "Questo dispositivo e la copia cifrata non hanno gli stessi dati. Scegli quale tenere: l’altra viene sostituita.")
            }
            version(conflict.device, side: .device)
            version(conflict.copy, side: .copy)
            MoreNote(text: "Prima di sostituire i dati di questo dispositivo l’app ne salva una copia di sicurezza accanto all’archivio. Server non collegato: il confronto è fra i dati qui e la copia su questo dispositivo.")
        } foot: {
            MoreButton(title: "Tieni questa versione", style: choice == nil ? .off : .primary) { if let choice { onKeep(choice) } }.disabled(choice == nil)
            MoreButton(title: "Decidi dopo", style: .text) { dismiss() }
        }
    }

    private func version(_ v: SyncConflict.Version, side: SyncConflict.Side) -> some View {
        let t = MoreStyle(scheme).t
        return Button { choice = side } label: {
            MoreCard(pad: true, spacing: 12) {
                HStack(alignment: .top, spacing: 11) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.s(v.title)).todayFont(17, .semibold).foregroundStyle(t.ink)
                        Text(L10n.s(v.when)).todayFont(13).foregroundStyle(t.sub)
                    }
                    Spacer(minLength: 6)
                    MoreRadio(on: choice == side)
                }
                VStack(spacing: 0) {
                    ForEach(v.areas, id: \.title) { a in
                        HStack { Text(L10n.s(a.title)).todayFont(15).foregroundStyle(t.ink); Spacer(); Text("\(a.rows) voci").todayFont(13).foregroundStyle(t.sub) }
                            .frame(minHeight: 30)
                    }
                }.padding(.top, 8)
            }.overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(choice == side ? t.ink : .clear, lineWidth: 1.5).padding(.top, 12))
        }.buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(choice == side ? .isSelected : [])
    }
}

// MARK: - Chiave di recupero (s7c)

struct MoreRecoveryKeyScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @State private var key = ""
    @State private var typed = ""
    @State private var verifying = false
    @State private var error: String?
    @State private var export = MoreExportState()
    @State private var copied = false

    var body: some View {
        let p = core.prefs
        let verified = !p.str("sync.key_hash").isEmpty && p.bool("sync.local")
        MorePage(title: "Chiave di recupero") {
            if verified && key.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    HStack(spacing: 10) { CraftIcon(name: "check", size: 22); Text("Chiave verificata").todayFont(17, .semibold) }
                    MoreBody(text: "Hai già una chiave e hai dimostrato di averla. Per sicurezza l’app non la conserva: se l’hai persa, la copia cifrata non si apre più.")
                }
                MoreNote(text: "Generarne una nuova rende illeggibile la copia fatta con la vecchia.")
            } else if key.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Una chiave tua").todayFont(17, .semibold)
                    MoreBody(text: "La copia viene cifrata con una chiave generata qui, sul dispositivo. Se la perdi, la copia non si apre: nessuno, neanche noi, può recuperarla.")
                }
            } else if !verifying {
                MoreCard(pad: true, spacing: 0) {
                    Text("La tua chiave").todayFont(15, .medium)
                    Text(L10n.s(key)).font(.system(.title3, design: .monospaced, weight: .semibold)).textSelection(.enabled).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
                }
                MoreNote(text: "Scrivila o salvala fuori da questo telefono (gestore di password, foglio stampato). Non la vedrai più.")
            } else {
                MoreCard(pad: true, spacing: 0) {
                    Text("Riscrivi la chiave").todayFont(15, .medium)
                    TextField("XXXX-XXXX-…", text: $typed).font(.system(.title3, design: .monospaced, weight: .semibold)).frame(minHeight: 52)
                        #if os(iOS)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        #endif
                }
                if let error { MoreNote(text: error) }
            }
        } foot: {
            if key.isEmpty {
                MoreButton(title: verified ? L10n.s("Genera una nuova chiave") : L10n.s("Genera la chiave"), style: verified ? .ghost : .primary) { key = SyncKey.generate(); verifying = false; typed = ""; error = nil }
            } else if !verifying {
                MoreButton(title: copied ? L10n.s("Copiata") : L10n.s("Copia la chiave"), style: .ghost) { MoreClipboard.copy(key); copied = true }
                MoreButton(title: "Salva in un file", style: .ghost) { export.doc = MoreFile(text: String(localized: "Chiave di recupero WellCraft\n\(key)\n")); export.name = "chiave-wellcraft"; export.type = .plainText; export.summary = "Salvata la chiave di recupero in un file"; export.show = true }
                MoreButton(title: "L’ho salvata: verifica") { verifying = true }
            } else {
                MoreButton(title: "Verifica") { verify() }
                MoreButton(title: "Torna alla chiave", style: .text) { verifying = false; error = nil }
            }
        }
        .moreExporter($export)
    }

    private func verify() {
        guard SyncKey.normalize(typed) == SyncKey.normalize(key) else { error = "Non è uguale alla chiave generata. Riprova."; return }
        do {
            try core.run("settings.set_many", ["values": ["sync.key_hash": SyncKey.hash(key), "sync.local": "true"]])
            key = ""; typed = ""; verifying = false; router.back()
        } catch let e as CoreFailure { core.failure = e } catch {}
    }
}

// MARK: - Account

struct MoreAccountScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var email = ""
    @State private var message: String?
    var body: some View {
        let svc = MoreServices.account(core)
        MorePage(title: "Account") {
            if let e = svc.email {
                MoreCard(spacing: 0) {
                    MoreInfoRow(icon: "user", title: e, detail: "Account locale · server non collegato")
                    MoreInfoRow(icon: "lock", title: "Passkey", value: svc.hasPasskey ? L10n.s("Attiva") : L10n.s("Non attiva"))
                }
            } else {
                MoreCard(pad: true, spacing: 0) {
                    Text("Indirizzo email").todayFont(15, .medium)
                    TextField("nome@esempio.it", text: $email).todayFont(17).frame(minHeight: 44)
                        #if os(iOS)
                        .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                }
            }
            MoreWarn(lead: "Non collegato: ", strong: "nessun account viene creato su un server", tail: ". L’account è facoltativo e serve solo alla sincronizzazione, che non è ancora attiva.")
            if let message { MoreNote(text: message) }
        } foot: {
            if svc.email == nil {
                MoreButton(title: "Salva l’indirizzo") { do { try svc.createLocal(email: email); message = nil } catch { message = error.localizedDescription } }
            } else {
                MoreButton(title: "Aggiungi una passkey", style: .ghost) { Task { do { try await svc.addPasskey() } catch { message = error.localizedDescription } } }
                MoreButton(title: "Rimuovi l’indirizzo", style: .danger) { svc.signOut() }
            }
        }
    }
}

// MARK: - MCP

/// Sul telefono non c'è nessun interruttore: i permessi non si sincronizzano, e qui non avrebbero effetto.
struct MoreMCPScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let waiting = core.get("context.list")["notes"].array.filter { $0["status"].str == "proposed" }.count
        MorePage(title: "La tua IA") {
            MoreCard(pad: true, spacing: 0) {
                Text("Si sceglie sul Mac").todayFont(17, .semibold)
                MoreBody(text: "La tua IA lavora in WellCraft sul Mac. Che cosa può leggere, modificare ed eliminare lo decidi lì, in Impostazioni.")
            }
            MoreLabel(text: "Cosa ha fatto")
            MoreCard(spacing: 8) {
                MoreRow(icon: "doc", title: "Abitudini e note", value: waiting == 0 ? nil : String(localized: "\(waiting) da confermare"), dense: true) { router.open("note-ia") }
                MoreRow(icon: "list", title: "Registro della tua IA", dense: true) { router.open("s8c") }
                MoreRow(icon: "trash", title: "Eliminato dalla tua IA", value: Self.count(core.get("trash.list")), dense: true) { router.open("eliminati") }
                MoreRow(icon: "lock", title: "Permessi e informativa", dense: true) { router.open("consensi") }
            }
            MoreConnectCard().padding(.top, 12)
        }
    }
    static func count(_ l: J) -> String { l.array.isEmpty ? L10n.s("Niente") : "\(l.array.count)" }
    static func isMCP(_ e: J) -> Bool { !["file.export", "bridge.access"].contains(e["command"].str) }
}

struct MoreMCPLogScreen: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var clearing = false
    var body: some View {
        let log = AILog.rows(core)
        MorePage(title: "Registro della tua IA") {
            if log.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Ancora niente").todayFont(17, .semibold)
                    MoreBody(text: "Quando la tua IA legge o scrive qualcosa, lo trovi qui: chi, che cosa e quando.")
                }
            } else {
                MoreCard(spacing: 0) {
                    ForEach(log) { e in
                        HStack(spacing: 8) {
                            MoreInfoRow(title: e["title"].string ?? e["summary"].str, detail: "\(MoreFmt.when(e["at"].str, now: core.today)) · \(e["command"].str) · \(e["client"].str)")
                            AIUndoButton(row: e).todayFont(15, .medium).foregroundStyle(CraftTheme(dark: scheme == .dark).ink).frame(minHeight: 44)
                        }
                    }
                }
                MoreNote(text: "Con «Annulla» torna tutto com'era prima. Se dopo hai cambiato tu la voce, «Annulla» non compare: la correggi dalla sua pagina.")
            }
        } foot: {
            if log.contains(where: { $0["title"].isNull }) { MoreButton(title: "Svuota il registro", style: .danger) { clearing = true } }
        }
        .alert("Svuotare il registro?", isPresented: $clearing) {
            Button("Svuota", role: .destructive) { _ = core.perform("settings.mcp_log.clear") }
            Button("Annulla", role: .cancel) {}
        } message: { Text(CraftStore.noHealth ? L10n.s("L'elenco delle chiamate si cancella. Le voci scritte restano, così puoi ancora annullarle.") : L10n.s("L'elenco delle chiamate si cancella. Le voci scritte in Salute restano, così puoi ancora annullarle.")) }
    }
}

// MARK: - Professionisti e invito

struct MoreProsScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let list = MorePros.list(core)
        MorePage(title: "Professionisti") {
            if list.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Nessun professionista collegato").todayFont(17, .semibold)
                    MoreBody(text: "Se il tuo nutrizionista o il tuo allenatore ti dà un codice invito, lo inserisci qui. Finché non accendi tu un accesso, non vede niente.")
                }
            } else {
                MoreCard(spacing: 0) {
                    ForEach(list) { p in
                        MoreRow(icon: "people", title: p.name, detail: "\(p.role) · \(p.allowedCount == 0 ? L10n.s("non vede nulla") : String(localized: "vede \(p.allowedCount) voci"))") { router.open("pro:\(p.id)") }
                    }
                }
            }
            MoreNote(text: "Non collegato: il collegamento con gli studi non è ancora attivo. In questa versione vale solo il codice di prova.")
        } foot: {
            MoreButton(title: "Ho un codice invito", style: list.isEmpty ? .primary : .ghost) { router.open("s9d") }
        }
    }
}

struct MoreInviteCodeScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        MorePage(title: "Codice invito") {
            MoreCard(pad: true, spacing: 0) {
                Text("Il codice dello studio").todayFont(15, .medium)
                TextField("WC-0000", text: $code).todayFont(22, .semibold).tracking(1.5).frame(minHeight: 52)
                    #if os(iOS)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    #endif
            }
            if let error { MoreNote(text: error) }
        } foot: {
            MoreButton(title: busy ? L10n.s("Controllo…") : L10n.s("Continua")) { check() }.disabled(busy || code.isEmpty)
        }
    }
    private func check() {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do { let i = try await MoreServices.bridge.fetchInvite(code: code); router.open("invito:\(i.code)") }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct MoreInviteScreen: View {
    let code: String
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var invite: ProInvite?
    @State private var error: String?
    @State private var reading = false

    var body: some View {
        MorePage(title: "Invito", kind: .modal) {
            if let i = invite {
                MoreCard(pad: true, spacing: 0) {
                    VStack(spacing: 4) {
                        Text("\(i.name) ti invita").todayFont(22, .semibold).tracking(-0.6)
                        Text(L10n.s(i.role)).todayFont(15).foregroundStyle(MoreStyle(scheme).t.sub).padding(.top, 4)
                        Text(L10n.s(i.code)).todayFont(22, .semibold).tracking(1.8)
                    }.frame(maxWidth: .infinity)
                }
                MoreLabel(text: "Se accetti l’invito")
                MoreCard(spacing: 8) {
                    MoreInfoRow(icon: "food", area: .food, title: String(localized: "\(i.name) potrà inviarti un piano"))
                    MoreInfoRow(icon: "lock", title: "Non vedrà nessun tuo dato", detail: "L’accesso si decide dopo")
                }
                MoreCard(spacing: 12) {
                    MoreRow(icon: "doc", title: "Informativa dello studio", detail: String(localized: "Versione \(i.policyVersion)"), value: "Leggi") { reading = true }
                }
                MoreNote(text: "Non collegato: l’invito è di prova, nessuno studio riceve la tua risposta.")
            } else if let error {
                MoreCard(pad: true, spacing: 0) {
                    Text("Invito non trovato").todayFont(17, .semibold)
                    MoreBody(text: error)
                }
            } else {
                MoreCard(pad: true, spacing: 0) { Text("Controllo l’invito…").todayFont(15) }
            }
        } foot: {
            if let i = invite {
                MoreButton(title: "Accetta l’invito") { MorePros.accept(core, i); router.open("s9b:\(i.code)") }
                MoreButton(title: "Rifiuta", style: .ghost) { close() }
            }
        }
        .task { do { invite = try await MoreServices.bridge.fetchInvite(code: code) } catch { self.error = error.localizedDescription } }
        .sheet(isPresented: $reading) {
            MorePage(title: "Informativa", kind: .modal) {
                MoreCard(pad: true, spacing: 0) {
                    Text("Informativa dello studio · versione \(invite?.policyVersion ?? 0)").todayFont(17, .semibold)
                    MoreBody(text: "Testo di esempio, inventato. Qui comparirebbe l’informativa vera dello studio: chi tratta i dati, per quali scopi, per quanto tempo e come revocare. Accettando l’invito non consenti ancora alcun accesso: lo decidi voce per voce dopo.")
                }
            }.environmentObject(router).environmentObject(core)
        }
    }
    private func close() { if router.sheet != nil { dismiss() } else { router.back() } }
}

/// «Accesso ai dati»: cosa può vedere lo studio (tutto spento di base).
struct MoreProAccessScreen: View {
    let code: String
    var onboarding = true
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let pro = MorePros.list(core).first { $0.id == code }
        let name = pro?.name ?? L10n.s("lo studio")
        let anyOn = (pro?.allowedCount ?? 0) > 0
        MorePage(title: "Accesso ai dati", kind: .modal) {
            MoreNote(text: anyOn ? String(localized: "Invito accettato. \(L10n.s(name)) vede solo le voci accese.") : String(localized: "Invito accettato. \(L10n.s(name)) non vede ancora nulla.")).padding(.top, 0)
            MoreLabel(text: String(localized: "Cosa può vedere \(L10n.s(name))"))
            MoreCard(spacing: 8) {
                ForEach(MoreProfessional.categories, id: \.id) { c in
                    MoreToggleRow(icon: c.icon, area: c.area, title: c.title, detail: c.note,
                                  isOn: Binding(get: { pro?.allows(c.id) ?? false }, set: { MorePros.setAccess(core, code: code, category: c.id, on: $0) }))
                }
            }
        } foot: {
            MoreButton(title: anyOn ? L10n.s("Fatto") : L10n.s("Continua senza condividere")) { router.root(); router.open("professionisti") }
        }
    }
}

struct MoreProDetailScreen: View {
    let code: String
    /// Solo per il confronto con il design: uno studio d'esempio con un accesso acceso.
    var sample = false
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @State private var askRevoke = false
    @State private var askRemove = false
    @State private var policy = false
    var body: some View {
        let pro = sample ? MoreProfessional(raw: J(["code": code, "name": L10n.s("Studio A"), "role": L10n.s("Nutrizionista"), "since": "2026-12-04", "accepted": true, "access": ["food": true]])) : MorePros.list(core).first { $0.id == code }
        MorePage(title: "Professionisti") {
            if let pro {
                MoreCard(spacing: 0) { MoreInfoRow(icon: "people", title: pro.name, detail: String(localized: "\(pro.role) · collegato dal \(Fmt.date(pro.since, .short))")) }
                MoreLabel(text: "Può vedere")
                MoreCard(spacing: 8) {
                    ForEach(MoreProfessional.categories, id: \.id) { c in
                        MoreToggleRow(icon: c.icon, area: c.area, title: c.title,
                                      detail: pro.allows(c.id) ? (sample ? L10n.s("Da oggi, 17:12") : L10n.s("Da oggi")) : c.note,
                                      isOn: Binding(get: { pro.allows(c.id) }, set: { MorePros.setAccess(core, code: code, category: c.id, on: $0) }), dense: true)
                    }
                }
                MoreCard(spacing: 12) {
                    MoreInfoRow(icon: "doc", title: "Registro degli accessi", detail: "Nessun accesso finora")
                    MoreRow(icon: "shield", title: "Informativa e consensi", dense: true) { policy = true }
                }
            } else {
                MoreCard(pad: true, spacing: 0) { Text("Questo professionista non è più collegato.").todayFont(15) }
            }
        } foot: {
            if let pro {
                MoreButton(title: "Revoca tutto l’accesso", style: .dangerGhost) { askRevoke = true }
                MoreButton(title: String(localized: "Scollega \(pro.name)"), style: .danger) { askRemove = true }
                MoreNote(text: "Le copie già scaricate seguono l’informativa dello studio.")
            }
        }
        .alert("Revocare tutto l’accesso?", isPresented: $askRevoke) {
            Button("Revoca", role: .destructive) { MorePros.revokeAll(core, code: code) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Da adesso non vede più nulla. Quello che ha già visto o salvato non si può ritirare.") }
        .alert("Scollegare lo studio?", isPresented: $askRemove) {
            Button("Scollega", role: .destructive) { MorePros.remove(core, code: code); router.back() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Gli accessi vengono tolti e lo studio sparisce dall’elenco.") }
        .alert("Informativa dello studio", isPresented: $policy) { Button("Chiudi", role: .cancel) {} } message: { Text("Testo di esempio, inventato: l’informativa vera comparirà quando il collegamento con gli studi sarà attivo.") }
    }
}
