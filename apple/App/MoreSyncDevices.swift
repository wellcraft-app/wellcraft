import SwiftUI
#if os(iOS)
import AVFoundation
#endif

// Sincronizzazione fra dispositivi (S1), lato iPhone. La logica sta in SyncKit.swift (SyncModel).
// Testi piani: niente parole tecniche dove basta una frase.

struct MoreSyncDevicesScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @State private var askUnlink = false
    @State fileprivate var askAI = false
    @State fileprivate var code: String?
    @State fileprivate var codeForAI = false
    @State fileprivate var codeError: String?
    /// Da qui si può chiudere l'account, e riaprirlo.
    @State private var canClose = false

    var body: some View {
        MorePage(title: "Sincronizzazione") {
            if sync.state == "unlinked" { unlinked } else { linked }
            if let m = sync.note { MoreWarnLine(text: m, failed: sync.failed) }
            if let note = sync.copyNote { MoreWarn(lead: note) }
            // Porta all'offerta con i piani di prova: fuori dall'archivio per Apple.
            if !CraftStore.hidesUnfinished {
                MoreLabel(text: "Altro")
                MoreCard(spacing: 6) {
                    MoreRow(icon: "sync", title: "Copia cifrata su questo dispositivo", detail: "Una copia dei dati sul dispositivo, protetta da una chiave", dense: true) { router.open("s7") }
                }
            }
        } foot: {
            if sync.state == "unlinked" {
                MoreButton(title: "Collega") { router.open("sync-unisciti") }
            } else if sync.closing != nil, sync.onInternet {
                // Finché si può riaprire non si scollega: da scollegati non si riaprirebbe più.
                if canClose { MoreButton(title: "Riapri l’account") { Task { await sync.reopenAccount() } }.disabled(sync.busy) }
                if sync.closingDone { MoreButton(title: "Scollega", style: .danger) { askUnlink = true } }
            } else if sync.isPaused {
                MoreButton(title: "Ricollega e ricevi i dati") { Task { await sync.resume() } }.disabled(sync.busy)
                MoreButton(title: "Scollega", style: .danger) { askUnlink = true }
            } else {
                MoreButton(title: sync.busy ? L10n.s("Sto sincronizzando…") : L10n.s("Sincronizza ora")) { Task { await sync.syncNow() } }.disabled(sync.busy)
                MoreButton(title: "Scollega", style: .danger) { askUnlink = true }
            }
        }
        .alert("Scollegare questo dispositivo?", isPresented: $askUnlink) {
            Button("Scollega", role: .destructive) { sync.unlink() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I dati restano qui. Questo dispositivo smette di scambiare dati con l’altro. Per ricollegarlo serve un nuovo codice. Se hai una copia sul server per recuperare i dati, si cancella.") }
        .alert("Codice per la tua IA", isPresented: $askAI) {
            Button("Crea il codice") { make("server") }
            Button("Annulla", role: .cancel) {}
        } message: { Text(L10n.s(SyncModel.aiCodeWarning)) }
        .onAppear { sync.reload() }
        .task(id: sync.state) { canClose = await sync.readClosing() != nil }
    }

    private var unlinked: some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text("I tuoi dati su più dispositivi").todayFont(21, .semibold).tracking(-0.6)
                MoreBody(text: "Collega questo dispositivo al tuo Mac. I dati passano cifrati dal Mac o da un tuo server, mai da WellCraft.")
            }
            if RecoveryCopy.offered {
                MoreCard(spacing: 12) {
                    MoreRow(icon: "sync", title: "Recupera i miei dati", detail: "Hai cambiato o perso il telefono", dense: true) { router.open("copia-recupera") }
                }
            }
            if !CraftStore.hidesUnfinished { MoreNote(text: "Hai un invito? Tocca «Collega», poi inquadra il QR o incolla il codice.") }
            MoreNote(text: "Hai il Mac? Lì apri Impostazioni › Sincronizzazione per ottenere il codice. Qui lo incolli o inquadri il QR.")
        }
    }

    @ViewBuilder private var linked: some View {
        MoreCard(spacing: 0) {
            MoreInfoRow(icon: "sync", title: sync.stateTitle, detail: sync.isPaused ? nil : sync.lastSyncText)
            if let p = sync.peerText { MoreInfoRow(title: p) }
            if let w = sync.waitingText { MoreInfoRow(title: w) }
        }
        if sync.trouble != nil { SyncStopNote().padding(.top, 12) }
        if let day = sync.closing, sync.onInternet { closingNote(day) }
        else if sync.isPaused { MoreWarn(lead: sync.pauseText) } else { SyncHeldNote().padding(.vertical, 12) }
        if let e = sync.link["last_error"].string, !sync.isPaused, sync.closing == nil, sync.trouble == nil {
            MoreWarn(lead: L10n.s("Avviso dell’ultimo scambio. "), strong: "", tail: e)
        }
        if let n = sync.link["waiting"].int, n > 0, !sync.isPaused {
            MoreWarn(lead: n == 1 ? L10n.s("Una voce ricevuta non si può ancora mostrare.") : String(localized: "\(n) voci ricevute non si possono ancora mostrare."))
        }
        if sync.summary["demo_present"].bool && !sync.isPaused {
            MoreWarn(lead: "Ci sono dati di prova su questo dispositivo. ", strong: "Restano qui", tail: " e non vengono mai inviati.")
        }
        MoreCard(pad: true, spacing: 0) { DeskSharedSwitch() }
        if sync.onInternet && !sync.isPaused && sync.closing == nil { codes }
        let n = sync.review.filter { $0.restorable }.count
        MoreLabel(text: "Da rivedere")
        MoreCard(spacing: 6) {
            MoreRow(icon: "swap", title: "Versioni diverse", detail: n == 0 ? L10n.s("Nessuna") : L10n.s("Su due dispositivi la stessa voce è diversa"), value: n == 0 ? nil : "\(n)", dense: true) { router.open("sync-versioni") }
        }
        if canClose, sync.closing == nil, !CraftStore.hidesUnfinished {
            MoreLabel(text: "Account")
            MoreCard(spacing: 6) { MoreRow(icon: "lock", title: "Chiudi l’account", detail: "Cancella i tuoi dati dal server", dense: true) { router.open("account-chiudi") } }
        }
    }

    @ViewBuilder private func closingNote(_ day: String) -> some View {
        let gone = "I tuoi dati si cancellano dal server"
        if let left = sync.closingLeft {
            if left < 0 {
                MoreWarn(lead: "Account chiuso. ", tail: String(localized: "Il \(Fmt.date(day)) è passato: i tuoi dati stanno per essere cancellati dal server."))
            } else {
                MoreWarn(lead: "Account chiuso. ", tail: left == 0 ? String(localized: "\(gone) oggi.") : String(localized: "\(gone) il \(Fmt.date(day)): \(left == 1 ? L10n.s("manca 1 giorno") : String(localized: "mancano \(left) giorni"))."))
            }
            if !canClose { MoreNote(text: "Si riapre dal dispositivo che ha attivato l’invito.") }
            MoreNote(text: "Un permesso tolto adesso vale subito qui. Sul server le IA sono ferme, e se riapri lo leggono prima di ripartire.")
        } else if sync.closingDone {
            MoreWarn(lead: "Account chiuso. ", tail: String(localized: "La cancellazione dal server era prevista per il \(Fmt.date(day)). I dati su questo dispositivo restano finché non li cancelli tu."))
        } else {
            MoreWarn(lead: "Account chiuso. ", tail: String(localized: "\(gone) il \(Fmt.date(day))."))
        }
    }
}

// MARK: - Chiudere l'account

struct MoreCloseAccountScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var sync = SyncModel.shared
    @State private var export = MoreExportState()
    @State private var until: String?
    @State private var asked = false
    @State private var askUnread = false

    var body: some View {
        MorePage(title: "Chiudi l’account") {
            if let until {
                MoreCard(pad: true, spacing: 0) {
                    Text("Puoi riaprirlo fino al \(Fmt.date(until))").todayFont(21, .semibold).tracking(-0.6)
                    MoreBody(text: "La sincronizzazione si ferma subito, le IA entro pochi minuti. Dopo quel giorno cancelliamo i tuoi dati dal server. Restano solo il tuo contatto e le prove delle tue scelte, per 12 mesi, e i registri tecnici, per 90 giorni.")
                }
                MoreNote(text: "I dati sui tuoi dispositivi restano.")
            } else if asked {
                MoreWarn(lead: "Serve la rete per chiudere l’account.")
            }
            if let m = sync.message { MoreWarnLine(text: m, failed: sync.failed) }
        } foot: {
            MoreFullerNote(storage: core.get("settings.storage"))
            MoreButton(title: "Esporta i miei dati") { core.prepareFullExport(into: &export) }
            MoreButton(title: sync.busy ? L10n.s("Un momento…") : L10n.s("Chiudi l’account"), style: .danger) { close(anyway: false) }.disabled(until == nil || sync.busy)
        }
        .moreExporter($export)
        .alert("Non riesco a ricevere le ultime modifiche", isPresented: $askUnread) {
            Button("Chiudi lo stesso", role: .destructive) { close(anyway: true) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Se una tua IA ha scritto qualcosa che qui non è ancora arrivato, con la cancellazione si perde.") }
        .task { until = await sync.readClosing(); asked = true }
    }

    private func close(anyway: Bool) {
        Task {
            switch await sync.closeAccount(anyway: anyway) {
            case .done: router.back()
            case .unread: askUnread = true
            case .failed: break
            }
        }
    }
}

extension MoreSyncDevicesScreen {
    /// Sul server su internet questo dispositivo può essere il primo: i codici per gli altri nascono qui.
    @ViewBuilder fileprivate var codes: some View {
        if RecoveryCopy.offered {
            MoreLabel(text: "Se perdi il telefono")
            MoreCard(spacing: 6) {
                MoreRow(icon: "sync", title: "Recupera i tuoi dati", detail: ["other", "fuller"].contains(sync.copyState) ? L10n.s("C’è già una copia: scegli che cosa farne") : L10n.s("Una copia cifrata sul server"), dense: true) { router.open("copia") }
            }
        }
        MoreLabel(text: "Collega altro")
        MoreCard(spacing: 6) {
            MoreRow(icon: "link", title: "Codice per il Mac", detail: "Per avere i dati anche sul Mac", dense: true) { make("mac") }
            MoreRow(icon: "link", title: "Codice per la tua IA", detail: "Il server potrà leggere i dati che sincronizzi", dense: true) { askAI = true }
        }
        if let e = codeError { MoreWarn(lead: e) }
        if let c = code {
            MoreCard(pad: true, spacing: 10) {
                MoreBody(text: codeForAI ? L10n.s("Copialo e incollalo nella pagina «collega» del tuo server. Contiene la chiave dei tuoi dati: non mandarlo a nessuno.") : L10n.s("Copialo e incollalo sul Mac. Contiene la chiave dei tuoi dati: non mandarlo a nessuno."))
                #if os(iOS)
                // Negli appunti solo per tre minuti.
                Button("Copia il codice") { UIPasteboard.general.setItems([["public.utf8-plain-text": c]], options: [.expirationDate: Date().addingTimeInterval(180)]) }.todayFont(15, .medium)
                #endif
                if let n = sync.codeNote { MoreNote(text: n) }
                Button("Nascondi") { code = nil }.todayFont(15, .medium)
            }
        }
    }

    private func make(_ peer: String) {
        code = nil; codeError = nil; codeForAI = peer == "server"
        Task {
            do { code = try await sync.pairingCode(peer: peer) } catch { codeError = error.localizedDescription }
        }
    }
}

/// Riga di esito (verde o rossa) sotto le card.
struct MoreWarnLine: View {
    let text: String
    let failed: Bool
    var body: some View {
        if failed { MoreWarn(lead: text) } else { MoreNote(text: text) }
    }
}

// MARK: - Abbinamento

struct MoreSyncJoinScreen: View {
    /// Dal primo avvio: col Mac ci si collega dopo, se no le scelte fatte lì coprirebbero quelle del Mac.
    var inviteOnly = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var router: CraftRouter
    @ObservedObject private var sync = SyncModel.shared
    @State private var code = ""
    @State private var pairing: SyncModel.Pairing?
    @State private var invite: SyncModel.Invite?
    @State private var error: String?
    @State private var scanning = false
    @State private var working = false
    /// Il collegamento in corso: chi lascia la pagina prima che la casella risponda lo ferma.
    @State private var joining: Task<Void, Never>?

    var body: some View {
        MorePage(title: inviteOnly ? L10n.s("Il tuo invito") : L10n.s("Collega"), kind: inviteOnly ? .modal : .inner, onBack: inviteOnly ? { dismiss() } : nil) {
            if let p = pairing { review(p) } else if invite != nil { reviewInvite } else { enter }
        } foot: {
            if let p = pairing {
                let merge = sync.merge(p)
                if case .stop = merge { EmptyView() } else {
                    MoreButton(title: working ? L10n.s("Collego…") : merge == .free ? L10n.s("Collega e sincronizza") : L10n.s("Unisci")) { join(p) }.disabled(working)
                }
                MoreButton(title: "Annulla", style: .ghost) { pairing = nil }.disabled(working)
            } else if let i = invite {
                MoreButton(title: working ? L10n.s("Attivo…") : L10n.s("Ho almeno 18 anni, attiva")) { accept(i) }.disabled(working)
                MoreButton(title: "Annulla", style: .ghost) { invite = nil }.disabled(working)
            } else {
                MoreButton(title: "Continua", style: code.isEmpty ? .off : .primary) { check(code) }.disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                #if os(iOS)
                MoreButton(title: "Inquadra il QR", style: .ghost) { scanning = true }
                #endif
            }
        }
        .onDisappear { joining?.cancel() }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) { SyncScanner { found in scanning = false; if let f = found { code = f; check(f) } } }
        #endif
    }

    private var enter: some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text(L10n.s(inviteOnly ? L10n.s("L’invito") : CraftStore.hidesUnfinished ? L10n.s("Il codice") : L10n.s("Il codice o l’invito"))).todayFont(21, .semibold).tracking(-0.6)
                MoreBody(text: inviteOnly ? L10n.s("Incolla il codice che hai ricevuto, o inquadra il QR.") : CraftStore.hidesUnfinished ? L10n.s("Il codice si trova sul Mac, in Impostazioni › Sincronizzazione. Incollalo o inquadra il QR.") : L10n.s("Se hai ricevuto un invito, incolla quello. Il codice invece si trova sul Mac, in Impostazioni › Sincronizzazione."))
                TextField(L10n.s(inviteOnly ? "WCINVITO1.…" : "WCSYNC1.…"), text: $code, axis: .vertical)
                    .font(.system(.subheadline, design: .monospaced)).lineLimit(2...5).padding(.top, 12)
                    .autocorrectionDisabled()
                #if os(iOS)
                    .textInputAutocapitalization(.never)
                #endif
                #if os(iOS)
                Button("Incolla dagli appunti") { if let s = UIPasteboard.general.string { code = s } }.todayFont(15, .medium).padding(.top, 8)
                #endif
            }
            if let e = error { MoreWarn(lead: e) }
        }
    }

    /// Riepilogo prima del primo scambio.
    private func review(_ p: SyncModel.Pairing) -> some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text("Prima di collegare").todayFont(21, .semibold).tracking(-0.6)
                if let n = p.name { MoreBody(text: String(localized: "Il codice viene da: \(n)")) }
                switch sync.merge(p) {
                case .stop(let why): MoreBody(text: why)
                case .both(let here, let there):
                    MoreBody(text: there.map { String(localized: "Tutti e due i dispositivi hanno dati. Voci qui: \(here). Voci sull’altro: \($0).") }
                             ?? String(localized: "Voci su questo dispositivo: \(here). Quante ce ne sono sull’altro, questo codice non lo dice."))
                    MoreBody(text: "Prima di unire salvo una copia dei dati di questo dispositivo.")
                    mergeText
                case .free:
                    MoreBody(text: sync.summaryText)
                    mergeText
                }
            }
            if !sync.summaryAreas.isEmpty {
                MoreLabel(text: "Su questo dispositivo")
                MoreCard(spacing: 6) { ForEach(sync.summaryAreas, id: \.0) { MoreInfoRow(title: $0.0, value: "\($0.1)") } }
            }
            if sync.summary["demo_present"].bool {
                MoreWarn(lead: "Ci sono dati di prova. ", strong: "Non vengono inviati.", tail: "")
            }
            if let e = error { MoreWarn(lead: e) }
        }
        .onAppear { sync.reload() }
    }

    private var mergeText: some View {
        MoreBody(text: "Al primo scambio i dati dei due dispositivi si uniscono. Se una stessa voce è diversa sui due lati, le due versioni si conservano e potrai scegliere quale tenere.")
    }

    private var reviewInvite: some View {
        Group {
            MoreCard(pad: true, spacing: 0) {
                Text("Prima di attivare").todayFont(21, .semibold).tracking(-0.6)
                // Qui non c'è un altro dispositivo da cui ricevere.
                MoreBody(text: (sync.summary["total"].int ?? 0) == 0 ? L10n.s("Su questo dispositivo non ci sono ancora dati.") : sync.summaryText)
                MoreBody(text: "I dati passano dal server di WellCraft cifrati. La chiave resta su questo dispositivo.")
            }
            if let e = error { MoreWarn(lead: e) }
        }
        .onAppear { sync.reload() }
    }

    private func accept(_ i: SyncModel.Invite) {
        working = true; error = nil
        Task {
            do {
                // L'età si chiede una volta, qui. Se non si salva, non si attiva.
                _ = try SyncBridge.call("privacy.set", ["purpose": "adult", "granted": true]).get()
                try await sync.accept(i)
                // I consensi si danno adesso. Dal primo avvio li chiede il primo avvio.
                if !inviteOnly { router.back(); router.open("consensi") }
            }
            catch { self.error = error.localizedDescription }
            working = false
        }
    }

    private func check(_ text: String) {
        error = nil
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("WCINVITO1.") {
            if CraftStore.hidesUnfinished { error = "Gli inviti non sono attivi in questa versione. Usa il codice del Mac."; return }
            do { invite = try sync.parse(invite: trimmed) } catch { self.error = error.localizedDescription }
            return
        }
        if inviteOnly { error = "Questo non è un invito. Il codice del Mac si usa dopo, in Impostazioni › Sincronizzazione."; return }
        do { pairing = try sync.parse(code: text.trimmingCharacters(in: .whitespacesAndNewlines)); sync.reload() }
        catch { self.error = error.localizedDescription }
    }

    private func join(_ p: SyncModel.Pairing) {
        working = true; error = nil
        joining = Task {
            do {
                try await sync.join(p)
                guard !Task.isCancelled else { return }   // la pagina non c'è più: indietro si tornerebbe da un'altra
                router.back()
                // Senza consenso non parte nulla: si chiede adesso, non dopo che «non funziona».
                if !CoreStore.shared.get("privacy.get")["choices"].array.contains(where: { $0["purpose"].str == "daily" && $0["granted"].bool }) { router.open("consensi") }
            }
            catch { self.error = error.localizedDescription }
            working = false
        }
    }
}

// MARK: - Versioni diverse

struct MoreSyncReviewScreen: View {
    @ObservedObject private var sync = SyncModel.shared
    var body: some View {
        MorePage(title: "Versioni diverse") {
            MoreNote(text: "Quando la stessa voce è cambiata in modo diverso su due dispositivi, vince la modifica più recente. L’altra versione resta qui: puoi rimetterla.")
            if sync.review.isEmpty {
                MoreCard(pad: true, spacing: 12) { MoreBody(text: "Non c’è niente da rivedere.") }
            }
            ForEach(sync.review) { item in
                MoreCard(pad: true, spacing: 12) {
                    Text(L10n.s(item.title.isEmpty ? item.what : "\(item.what): \(item.title)")).todayFont(16, .semibold)
                    MoreBody(text: item.why)
                    if !item.version.isEmpty { MoreNote(text: item.version) }
                    if item.restorable { MoreButton(title: "Ripristina questa versione", style: .ghost) { sync.restore(item.id) } }
                }
            }
            if let m = sync.message { MoreNote(text: m) }
        }
        .onAppear { sync.reload() }
    }
}

#if os(iOS)
// MARK: - Lettore QR

struct SyncScanner: View {
    var done: (String?) -> Void
    var body: some View {
        ZStack(alignment: .topTrailing) {
            SyncScannerRepresentable(done: done).ignoresSafeArea()
            Button("Chiudi") { done(nil) }.padding(16).background(.ultraThinMaterial, in: Capsule()).padding()
        }
    }
}

struct SyncScannerRepresentable: UIViewControllerRepresentable {
    var done: (String?) -> Void
    func makeUIViewController(context: Context) -> SyncScannerController { SyncScannerController(done: done) }
    func updateUIViewController(_ vc: SyncScannerController, context: Context) {}
}

final class SyncScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let done: (String?) -> Void
    private var finished = false
    init(done: @escaping (String?) -> Void) { self.done = done; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { done(nil); return }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        guard session.canAddOutput(out) else { done(nil); return }
        session.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        out.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.frame = view.bounds; layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        DispatchQueue.global().async { self.session.startRunning() }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); view.layer.sublayers?.first?.frame = view.bounds }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); session.stopRunning() }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objs: [AVMetadataObject], from: AVCaptureConnection) {
        guard !finished, let s = (objs.first as? AVMetadataMachineReadableCodeObject)?.stringValue, s.hasPrefix("WCSYNC1.") || s.hasPrefix("WCINVITO1.") || s.hasPrefix("WCRECUPERO1.") else { return }
        finished = true; session.stopRunning(); done(s)
    }
}
#endif
