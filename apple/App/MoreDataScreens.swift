import SwiftUI
import UniformTypeIdentifiers

// Dati: privacy, importa ed esporta (Altro v6 · s3, s4 e stati).

// MARK: - Esportazione condivisa

struct MoreExportState {
    var doc = MoreFile(data: Data())
    var name = "wellcraft"
    var type: UTType = .json
    var summary = "Esportati tutti i dati in un file"
    /// Foto e documenti che mancano nella cartella: si dicono quando è salvata.
    var lacking = ""
    var show = false
}

private struct MoreExporterModifier: ViewModifier {
    @Binding var state: MoreExportState
    @EnvironmentObject private var core: CoreStore
    func body(content: Content) -> some View {
        content.fileExporter(isPresented: $state.show, document: state.doc, contentType: state.type, defaultFilename: state.name) { result in
            switch result {
            case .success:
                // L'uscita di un file resta nel registro: lo sa solo chi guarda «Registro delle uscite».
                _ = try? core.run("settings.mcp_log.add", ["client": "Tu", "command": "file.export", "summary": state.summary, "at": String(localized: "\(core.today)T\(core.nowTime):00")])
                if !state.lacking.isEmpty { core.failure = CoreFailure(code: "export", message: state.lacking) }
            case .failure(let e):
                if (e as? CocoaError)?.code != .userCancelled { core.failure = CoreFailure(code: "export", message: String(localized: "Il file non è stato salvato: \(e.localizedDescription)")) }
            }
        }
    }
}
extension View { func moreExporter(_ s: Binding<MoreExportState>) -> some View { modifier(MoreExporterModifier(state: s)) } }

@MainActor
extension CoreStore {
    /// Prepara l'esportazione completa; mostra l'errore se non riesce.
    func prepareFullExport(into s: inout MoreExportState) {
        do {
            s.doc = MoreFile(data: try MoreData.exportAll(self))
            s.name = "wellcraft-\(MoreFmt.stamp(Date()))"; s.type = .json; s.summary = "Esportati tutti i dati in un file"; s.lacking = ""
            let n = MoreData.attachmentCount(self)
            if n > 0, let root = MoreData.filesRoot(self) {
                let (wrapper, missing) = try DataFiles.package(dump: s.doc.data, root: root, only: try MoreData.ownedFiles(self))
                s.doc.package = wrapper; s.lacking = MoreData.lacking(missing, in: s.doc.data)
                s.type = .folder; s.summary = String(localized: "Esportati tutti i dati, con \(n) \(n == 1 ? "file" : L10n.s("file tra foto e documenti"))")
            } else { s.lacking = MoreData.lacking(try MoreData.ownedFiles(self), in: s.doc.data) } // nessun file da mettere accanto: si dice quali restano fuori
            s.show = true
        } catch let e as CoreFailure { failure = e } catch { failure = CoreFailure(code: "export", message: String(localized: "Non riesco a preparare i file da esportare: \(error.localizedDescription)")) }
    }
}

/// Nella versione pubblica, se l'archivio viene da quella completa: lo si dice prima di creare il file, che contiene tutto.
struct MoreFullerNote: View {
    let storage: J
    var body: some View {
        if CraftStore.noHealth, (storage["health_rows"].int ?? 0) > 0 {
            MoreNote(text: "Questo archivio contiene anche dati registrati con la versione completa di WellCraft. Il file li include tutti.")
        }
    }
}

// MARK: - Dati sul telefono (s3)

struct MorePrivacyScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @State private var export = MoreExportState()
    @State private var confirming: Bool
    @State private var understood = false
    @State private var lastAsk = false
    @State private var everywhereAsk = false
    @State private var typed = ""
    @State private var afterWipe: String?
    @State private var putBack: String?
    @Environment(\.moreInline) private var inline
    init(confirming: Bool = false) { _confirming = State(initialValue: confirming) }

    var body: some View {
        let st = core.get("settings.storage")
        let areas = Dictionary(uniqueKeysWithValues: st["areas"].array.map { ($0["area"].str, $0["bytes"].int ?? 0) })
        let total = st["total_bytes"].int ?? 0
        // Ogni riga somma le parti che la persona vede in quell'area; ciò che resta sta in «Altri dati», così il totale torna.
        let size = { (parts: [String]) in parts.reduce(0) { $0 + (areas[$1] ?? 0) } }
        let train = size(["training", "cardio"]), food = size(["nutrition", "pantry"])
        let health = CraftStore.noHealth ? 0 : size(["health", "labs"]), diary = CraftArea.mind.isAvailable ? size(["mind", "reflections", "sleep"]) : 0
        let rest = max(0, total - train - food - health - diary)
        let stack = inline == nil ? AnyLayout(ZStackLayout()) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        stack {
            MorePage(title: "Dati sul telefono") {
                MoreCard(pad: true, spacing: 0) {
                    Text(L10n.s(total == 0 ? L10n.s("Nessun dato") : MoreFmt.bytes(total))).todayFont(34, .semibold).tracking(-1.3)
                    SubText(String(localized: "su \(MoreFmt.deviceArticle)"))
                    MoreMeter(parts: [(.train, Double(train)), (.food, Double(food)), (.health, Double(health)), (.mind, Double(diary)), (.neutral, Double(rest))].filter { $0.1 > 0 })
                    usage("train", .train, "Allenamento", train)
                    MoreDivider()
                    usage("food", .food, "Nutrizione", food)
                    if !CraftStore.noHealth {
                        MoreDivider()
                        usage("health", .health, "Salute", health)
                    }
                    if CraftArea.mind.isAvailable {
                        MoreDivider()
                        usage("mind", .mind, "Diario", diary)
                    }
                    if rest > 0 {
                        MoreDivider()
                        usage("doc", .neutral, "Altri dati", rest)
                    }
                }
                MoreCard(spacing: 12) {
                    MoreRow(icon: "doc", title: "Registro delle uscite", detail: Self.exits(core), dense: true) { router.open("s3c") }
                    MoreToggleRow(icon: "barcode", title: "Cerca alimenti online", isOn: core.flag(NutOnline.enabledKey), dense: true)
                }
                MoreNote(text: "Cerca alimenti online: i prodotti dei codici a barre e le ricerche «Cerca online» chiedono a Open Food Facts solo il codice o il testo cercato; il servizio vede l’indirizzo di rete. Spento, non parte nulla.")
                MoreNote(text: "WellCraft non raccoglie statistiche d’uso e non riceve i tuoi dati.")
                // Voci eliminate in blocco da un altro dispositivo: la riga c'è solo se c'è qualcosa da rimettere.
                let removed = core.get("sync.removed.get")["count"].int ?? 0
                if removed > 0 {
                    MoreCard(spacing: 0) {
                        MoreRow(icon: "trash", title: String(localized: "\(removed) voci eliminate da un altro dispositivo"), detail: "La copia resta solo qui, per 30 giorni.", value: "Ripristina", chevron: false) { restoreRemoved() }
                    }
                }
                if let putBack { MoreNote(text: putBack) }
                if let afterWipe { MoreNote(text: afterWipe) }
                if let note = sync.copyNote { MoreWarn(lead: note) }
            } foot: {
                MoreFullerNote(storage: st)
                MoreButton(title: "Esporta tutto") { core.prepareFullExport(into: &export) }
                // Staccato dal resto: è l'unica voce da cui non si torna indietro.
                if inline != nil { MoreDivider().padding(.top, 28) }
                // Nel riquadro la conferma si apre qui sotto: un pulsante solo con questo nome, alla volta.
                if inline == nil || !confirming {
                    MoreButton(title: "Cancella tutto", style: .danger) { understood = false; withAnimation(CraftMotion.standard) { confirming = true } }
                }
            }
            if confirming {
                MoreConfirmSheet(onDismiss: { withAnimation(CraftMotion.standard) { confirming = false } }) {
                    Text("Cancellare tutto?").todayFont(20, .semibold).tracking(-0.5)
                    MoreBody(text: String(localized: "Spariscono da \(MoreFmt.deviceArticle) \(MoreFmt.bytes(total)): allenamenti, diario, documenti, foto, impostazioni e le copie salvate dall’app. Non si può annullare."))
                    MoreBody(text: wipeKeeps)
                    Toggle(isOn: $understood) { Text("Ho capito che non si recupera").todayFont(15, .medium) }
                        .toggleStyle(MoreToggleStyle()).padding(.top, 8)
                    MoreFullerNote(storage: st)
                    MoreButton(title: "Esporta prima una copia") { core.prepareFullExport(into: &export) }
                    if linked {
                        MoreButton(title: String(localized: "Solo su \(MoreFmt.deviceArticle)"), style: .dangerGhost) { lastAsk = true }.disabled(!understood)
                        MoreButton(title: "Su tutti i dispositivi e sul server", style: .dangerGhost) { typed = ""; everywhereAsk = true }.disabled(!understood)
                    } else {
                        MoreButton(title: "Cancella tutto", style: .dangerGhost) { lastAsk = true }.disabled(!understood)
                    }
                    MoreButton(title: "Annulla", style: .text) { withAnimation(CraftMotion.standard) { confirming = false } }
                }
            }
        }
        .moreExporter($export)
        .alert("Ultima conferma", isPresented: $lastAsk) {
            Button("Cancella tutto", role: .destructive) { wipe() }
            Button("Annulla", role: .cancel) {}
        } message: { Text(String(localized: "Tutti i dati di WellCraft su \(MoreFmt.deviceArticle) verranno cancellati subito.") + (linked ? L10n.s(" Si scollega dalla sincronizzazione: gli altri dispositivi e il server tengono i loro dati.") + copyGoes : "") + L10n.s(" Non si può annullare.")) }
        .alert("Cancellare ovunque?", isPresented: $everywhereAsk) {
            TextField("CANCELLA", text: $typed)
            Button("Cancella ovunque", role: .destructive) { if typed.trimmingCharacters(in: .whitespaces).uppercased() == L10n.s("CANCELLA") { wipe(everywhere: true) } }
            Button("Annulla", role: .cancel) {}
        } message: {
            #if os(macOS)
            // La copia per il recupero la toglie solo il telefono, dopo il sì della persona.
            Text("Tutti i dati di WellCraft spariscono da \(MoreFmt.deviceArticle) e dal server; gli altri dispositivi collegati ti chiedono conferma. La copia per il recupero, se c’è, va via dal server quando confermi sul telefono. Non si può annullare. Per confermare scrivi CANCELLA.")
            #else
            Text("Tutti i dati di WellCraft spariscono da \(MoreFmt.deviceArticle) e dal server; gli altri dispositivi collegati ti chiedono conferma. Non si può annullare. Per confermare scrivi CANCELLA.")
            #endif
        }
    }

    /// Scollegando un telefono, la sua copia per il recupero sparisce dal server (`wipeCopy`); dal Mac non parte nessuna copia.
    private var copyGoes: String {
        #if os(iOS)
        L10n.s(" La copia per recuperare i dati di questo telefono, se c’è, si cancella dal server.")
        #else
        ""
        #endif
    }
    private var linked: Bool { SyncModel.shared.state != "unlinked" }

    private func usage(_ icon: String, _ area: MoreArea, _ title: String, _ bytes: Int) -> some View {
        HStack(spacing: 11) {
            MoreGlyph(icon: icon, area: area)
            Text(L10n.s(title)).todayFont(15, .medium)
            Spacer()
            Text(L10n.s(MoreFmt.bytes(bytes))).todayFont(13)
        }.frame(minHeight: 52).accessibilityElement(children: .combine)
    }

    static func exits(_ core: CoreStore) -> String {
        let n = core.get("settings.mcp_log.list").array.count + MoreExitsScreen.health(core).count
        return n == 0 ? L10n.s("Nessun dato uscito") : n == 1 ? L10n.s("1 uscita registrata") : String(localized: "\(n) uscite registrate")
    }

    private func restoreRemoved() {
        guard let r = core.perform("sync.removed.restore") else { return }
        let left = r["left"].int ?? 0
        putBack = String(localized: "Voci ripristinate: \(r["restored"].int ?? 0). Tornano anche sugli altri dispositivi collegati.")
            + (left == 0 ? "" : String(localized: " Non ripristinate: \(left), perché ce n’è già una uguale o manca ciò a cui erano collegate."))
    }

    /// Ciò che «Cancella tutto» non può raggiungere: si dice prima, non dopo.
    private var wipeKeeps: String {
        let here: String = linked ? String(localized: "«Solo su \(MoreFmt.deviceArticle)» lo scollega: i dati restano sugli altri dispositivi collegati e sul server. «Su tutti i dispositivi e sul server» li cancella anche dal server; ogni altro dispositivo ti chiede conferma quando riceve la richiesta, uno spento quando si riaccende.") + copyGoes : ""
        let kept: String = L10n.s("Restano i file che hai esportato o condiviso, ") + (CraftStore.noHealth ? "" : L10n.s("i dati in Apple Salute, ")) + L10n.s("i backup del dispositivo e ciò che la tua IA ha già letto.")
        return here.isEmpty ? kept : here + " " + kept
    }
    private func wipe(everywhere: Bool = false) {
        afterWipe = nil
        do { try MoreData.wipeEverything(core, everywhere: everywhere); withAnimation(CraftMotion.standard) { confirming = false } }
        catch let e as CoreFailure { core.failure = e; return } catch { return }
        guard everywhere else { return }
        // Si dice «inviata» solo se lo scambio è riuscito davvero.
        Task {
            await SyncModel.shared.syncNow()
            afterWipe = SyncModel.shared.failed
                ? L10n.s("Cancellato qui. La richiesta parte appena c’è rete: il server cancella quando la riceve, gli altri dispositivi ti chiedono conferma.")
                : L10n.s("Cancellato qui. La richiesta è partita: il server cancella appena la riceve, gli altri dispositivi ti chiedono conferma.")
        }
    }
}

private struct SubText: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ t: String) { text = t }
    var body: some View { Text(L10n.s(text)).todayFont(15).foregroundStyle(MoreStyle(scheme).t.sub).padding(.top, 2) }
}

// MARK: - Registro delle uscite (s3c)

struct MoreExitsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var clearing = false
    var body: some View {
        let log = core.get("settings.mcp_log.list").array
        let rows = Self.rows(core, log)
        MorePage(title: "Registro delle uscite") {
            if rows.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Nessun dato uscito").todayFont(17, .semibold)
                    MoreBody(text: "Qui compare ogni volta che dei dati lasciano l’app: un file esportato, una lettura della tua IA. Finora niente.")
                }
            } else {
                MoreCard(spacing: 0) {
                    ForEach(rows) { r in MoreInfoRow(title: r.title, detail: r.detail) }
                }
            }
            MoreNote(text: "Il registro resta su questo dispositivo.")
        } foot: {
            if !log.isEmpty { MoreButton(title: "Svuota il registro", style: .danger) { clearing = true } }
        }
        .alert("Svuotare il registro?", isPresented: $clearing) {
            Button("Svuota", role: .destructive) { _ = core.perform("settings.mcp_log.clear") }
            Button("Annulla", role: .cancel) {}
        } message: { Text(L10n.s(Self.health(core).isEmpty ? "Le uscite registrate fin qui non si potranno più rileggere." : "Restano solo i documenti e i PDF di Salute che hai condiviso.")) }
    }

    struct Row: Identifiable { let id, at, title, detail: String }
    /// Documenti condivisi, PDF esportati e revoche di Salute: il loro registro non ha più una pagina propria in questa versione.
    static func health(_ core: CoreStore) -> [J] { CraftStore.noHealth ? [] : core.get("health.access_log.list").array }
    static func rows(_ core: CoreStore, _ log: [J]) -> [Row] {
        let own = log.map { e in Row(id: "l\(e.id)", at: e["at"].str, title: e["summary"].str, detail: "\(e["client"].str) · \(MoreFmt.when(e["at"].str, now: core.today))") }
        #if os(macOS) || !WC_STORE
        let health = health(core).map { e in let t = HealthConsentText.access(e, withWho: true); return Row(id: "s\(e.id)", at: e["at"].str, title: t.0, detail: t.1) }
        #else
        let health: [Row] = []
        #endif
        return (own + health).sorted { $0.at > $1.at }
    }
}

// MARK: - Importa ed esporta (s4)

struct MoreTransferScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @State private var export = MoreExportState()
    @State private var importing = false
    @State private var askDemo = false
    @State private var askRemoveDemo = false
    /// Su Mac importare ed esportare stanno accanto, con i comandi del Mac: qui restano solo i dati di prova.
    var onlyDemo = false

    var body: some View {
        let st = core.get("settings.storage")
        let total = st["total_bytes"].int ?? 0
        MorePage(title: "Importa ed esporta") {
            if !onlyDemo { MoreCard(spacing: 0) {
                MoreRow(icon: "down2", title: "Importa da un file", detail: "Cartella, .json o .csv esportati da te") { importing = true }
                MoreRow(icon: "upload", title: "Esporta tutto", detail: MoreData.attachmentCount(core) > 0 ? L10n.s("Cartella con dati, foto e documenti") : String(localized: "File .json, circa \(MoreFmt.bytes(max(total, 1)))")) { core.prepareFullExport(into: &export) }
                MoreRow(icon: "swap", title: "Esporta una sola area", detail: L10n.s("File .csv")) { router.open("s4f") }
            } }
            if !onlyDemo { MoreFullerNote(storage: st) }
            MoreLabel(text: "Per provare l’app")
            MoreCard(spacing: 8) {
                MoreRow(icon: "flask", title: "Carica i dati di prova", detail: "Sostituisce i tuoi dati con dati inventati", chevron: false) { askDemo = true }
                if core.prefs.bool("demo.loaded") {
                    MoreRow(icon: "trash", title: "Togli i dati di prova", detail: "Cancella tutto e riparte da vuoto", chevron: false, danger: true) { askRemoveDemo = true }
                }
            }
            if !onlyDemo { LooseFiles() }
            if !onlyDemo { MoreNote(text: "Prima di ogni importazione o sostituzione l’app salva una copia dei dati attuali accanto all’archivio.") }
        }
        .onAppear { if !onlyDemo { FileKeeper.shared.check(core, root: LooseFiles.trialRoot) } } // anche subito dopo un'importazione
        .moreExporter($export)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .folder]) { result in
            switch result {
            case .success(let url):
                let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do {
                    try MoreImportSession.shared.load(url: url, core: core)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { router.show("importa") }
                } catch { core.failure = CoreFailure(code: "import", message: String(localized: "Non riesco a leggere il file: \(error.localizedDescription)")) }
            case .failure(let e):
                if (e as? CocoaError)?.code != .userCancelled { core.failure = CoreFailure(code: "import", message: e.localizedDescription) }
            }
        }
        .alert("Caricare i dati di prova?", isPresented: $askDemo) {
            Button("Sostituisci i miei dati", role: .destructive) { do { try MoreData.loadDemo(core) } catch let e as CoreFailure { core.failure = e } catch {} }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I dati attuali vengono sostituiti da dati inventati. Una copia dei tuoi dati resta accanto all’archivio.") }
        .alert("Togliere i dati di prova?", isPresented: $askRemoveDemo) {
            Button("Cancella tutto", role: .destructive) { do { try MoreData.resetAll(core) } catch let e as CoreFailure { core.failure = e } catch {} }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Vengono cancellati tutti i dati, anche quelli che hai aggiunto tu. Non si può annullare.") }
    }
}

// MARK: - Esporta una sola area (s4f)

struct MoreAreaExportScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var export = MoreExportState()
    var body: some View {
        let areas = core.get("settings.storage")["areas"].array.filter { $0["rows"].int ?? 0 > 0 }
        MorePage(title: "Esporta una sola area") {
            if areas.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Niente da esportare").todayFont(17, .semibold)
                    MoreBody(text: "Non c’è ancora nessun dato salvato. Registra una seduta o un pasto, poi torna qui.")
                }
            }
            ForEach(areas) { a in
                MoreLabel(text: MoreData.areaTitles[a["area"].str] ?? a["area"].str)
                MoreCard(spacing: 8) {
                    ForEach(a["tables"].array.filter { ($0["rows"].int ?? 0) > 0 }) { t in
                        MoreRow(icon: "upload", title: t["name"].str, detail: String(localized: "\(t["rows"].int ?? 0) righe · File .csv"), dense: true) { run(t["name"].str) }
                    }
                }
            }
            MoreNote(text: "Un file .csv per tabella, con la riga delle colonne. Per riavere tutto in un colpo usa «Esporta tutto».")
        }
        .moreExporter($export)
    }
    private func run(_ table: String) {
        do {
            let r = try core.call("settings.export.csv", ["table": table])
            export.doc = MoreFile(text: "\u{feff}" + r["csv"].str); export.name = "wellcraft-\(table)-\(MoreFmt.stamp(Date()))"
            export.type = .commaSeparatedText; export.summary = String(localized: "Esportata la tabella \(table) in un file .csv"); export.show = true
        } catch let e as CoreFailure { core.failure = e } catch {}
    }
}

// MARK: - Importazione: sessione e stati

@MainActor
final class MoreImportSession: ObservableObject {
    static let shared = MoreImportSession()
    enum Kind { case archive, workouts }
    enum Phase: Equatable { case idle, preview, running(Int, Int), done, failed(String) }
    @Published var phase: Phase = .idle
    var kind: Kind = .workouts
    var fileName = ""
    var text = ""
    var data = Data()
    var rows = 0, sessions = 0, sets = 0
    var bad: [J] = []
    var summary: MoreDumpSummary?
    var resultSets = 0, resultSessions = 0, resultRows = 0
    /// L'importazione appena fatta: «Annulla» riguarda solo lei.
    var importId: String?
    /// Sessione solo per mostrare uno stato (confronto con il design): non scrive niente.
    var isSample = false

    /// Foto e documenti della cartella scelta, in attesa della conferma.
    private var staged: URL?

    /// Un file .json o .csv, oppure la cartella di «Esporta tutto».
    func load(url: URL, core: CoreStore) throws {
        dropStaged()
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            load(data: try Data(contentsOf: url), name: url.lastPathComponent, core: core); return
        }
        let data = try Data(contentsOf: url.appendingPathComponent(DataFiles.dumpName))
        // Una cartella che non si legge non è una cartella vuota.
        guard DataFiles.closed(in: url).isEmpty else { throw CocoaError(.fileReadNoPermission) }
        // Il permesso sulla cartella finisce qui: i file si mettono da parte e si rimettono solo dopo il sì.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("wellcraft-import-\(UUID().uuidString)", isDirectory: true)
        staged = tmp
        try DataFiles.restore(from: url, to: tmp, only: Set(DataFiles.attachments(in: url).map(DataFiles.path)))
        load(data: data, name: url.lastPathComponent, core: core)
    }
    private func dropStaged() {
        if let staged { try? FileManager.default.removeItem(at: staged) }
        staged = nil
    }

    func load(data: Data, name: String, core: CoreStore) {
        self.data = data; fileName = name; isSample = false; bad = []
        let head = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if head.hasPrefix("{") {
            kind = .archive
            do { summary = try MoreData.summarize(data, core: core); phase = .preview }
            catch let e as CoreFailure { phase = .failed(e.message) } catch { phase = .failed("Il file non si legge.") }
        } else {
            kind = .workouts; text = String(decoding: data, as: UTF8.self)
            do {
                let r = try core.call("settings.import.csv_preview", ["csv": text])
                rows = r["rows"].int ?? 0; sessions = r["sessions"].int ?? 0; sets = r["sets"].int ?? 0; bad = r["bad"].array
                phase = sets == 0 ? .failed("Nel file non c’è nessuna serie valida. Non è stato salvato nulla.") : .preview
            } catch let e as CoreFailure { phase = .failed(e.message) } catch { phase = .failed("Il file non si legge.") }
        }
    }

    func apply(core: CoreStore) async {
        guard !isSample else { return }
        phase = .running(0, kind == .workouts ? sets : summary?.totalRows ?? 0)
        try? await Task.sleep(nanoseconds: 150_000_000)
        do {
            if kind == .archive {
                let missing = try MoreData.importAll(core, data: data, from: staged)
                if !missing.isEmpty { core.failure = CoreFailure(code: "files", message: MoreData.imported(missing, folder: staged != nil)) }
                dropStaged()
                resultRows = summary?.totalRows ?? 0; resultSessions = summary?.areas.count ?? 0
            } else {
                try MoreData.safetyCopyOrStop(core)
                let r = try core.run("settings.import.csv_apply", ["csv": text])
                importId = r["id"].string
                resultSets = r["sets"].int ?? 0; resultSessions = r["sessions"].int ?? 0; bad = r["bad"].array
                core.refresh()
            }
            phase = .done
        } catch let e as CoreFailure { phase = .failed(e.message) } catch { phase = .failed("Importazione non riuscita.") }
    }

    func undo(core: CoreStore) {
        guard !isSample else { return }
        if core.perform("settings.import.undo", importId.map { ["id": $0] } ?? [:]) != nil { core.refresh(); phase = .idle }
    }

    /// Stati di confronto con il design, con il file di esempio.
    static func sample(_ p: Phase) -> MoreImportSession {
        let s = MoreImportSession()
        s.isSample = true; s.kind = .workouts; s.fileName = "allenamenti.csv"
        s.rows = 618; s.sessions = 42; s.sets = 615
        s.bad = [
            J(["line": 18, "exercise": L10n.s("Panca piana"), "reason": L10n.s("Manca l’unità del carico: «62,5»")]),
            J(["line": 205, "exercise": L10n.s("Rematore"), "reason": L10n.s("Data non leggibile")]),
            J(["line": 431, "exercise": L10n.s("Squat"), "reason": L10n.s("Ripetizioni vuote")]),
        ]
        s.resultSets = 615; s.resultSessions = 42; s.phase = p
        return s
    }
}

/// File di esempio nel formato accettato: 618 righe in 42 giorni, con 3 righe da correggere (18, 205, 431).
enum MoreImportSample {
    static func csv() -> String {
        let names = ["Panca piana", "Rematore", "Squat", "Stacco da terra", "Military press", "Trazioni"]
        var out = "data,esercizio,carico,unità,ripetizioni\n"
        for i in 0..<618 {
            let day = i * 42 / 618
            let date = Calendar.current.date(byAdding: .day, value: day * 3 - 130, to: CoreStore.dayFormatter.date(from: "2026-12-04") ?? Date()) ?? Date()
            let d = CoreStore.dayFormatter.string(from: date)
            let name = names[(i / 3 + day) % names.count]
            let load = 20 + Double((i * 7) % 17) * 5 + (i % 2 == 0 ? 2.5 : 0)
            let reps = 5 + (i * 3) % 8
            let l = String(load).replacingOccurrences(of: ".0", with: "")
            let line = i + 2
            switch line {
            case 18: out += String(localized: "\(d),Panca piana,\"62,5\",,\(reps)\n")
            case 205: out += "boh,Rematore,\(l),kg,\(reps)\n"
            case 431: out += "\(d),Squat,\(l),kg,\n"
            default: out += "\(d),\(name),\(l),kg,\(reps)\n"
            }
        }
        return out
    }
}

// MARK: - Importazione: schermata

struct MoreImportFlow: View {
    @ObservedObject var session: MoreImportSession
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var export = MoreExportState()
    @State private var askReplace = false
    @State private var askUndo = false

    var body: some View {
        Group {
            switch session.phase {
            case .idle: idle
            case .preview:
                if session.kind == .archive { archivePreview } else { csvPreview }
            case .running(let a, let b): running(a, b)
            case .done: done
            case .failed(let m): failed(m)
            }
        }
        .moreExporter($export)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .commaSeparatedText, .plainText, .folder]) { result in
            if case .success(let url) = result {
                let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do { try session.load(url: url, core: core) } catch { session.phase = .failed("Non riesco a leggere il file o la cartella.") }
            }
        }
        .alert("Sostituire tutti i dati?", isPresented: $askReplace) {
            Button("Sostituisci", role: .destructive) { Task { await session.apply(core: core) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I dati attuali di WellCraft vengono sostituiti da quelli del file. Una copia dei dati attuali resta accanto all’archivio.") }
        .alert("Annullare questa importazione?", isPresented: $askUndo) {
            Button("Annulla importazione", role: .destructive) { session.undo(core: core); close() }
            Button("Tieni i dati", role: .cancel) {}
        } message: { Text("Le serie importate dal file vengono tolte. Quelle che hai aggiunto o cambiato tu restano.") }
    }

    private func close() { if router.sheet != nil { dismiss() } else { router.back() } }

    private var idle: some View {
        MorePage(title: "Importazione", kind: .modal) {
            MoreCard(pad: true, spacing: 0) { Text("Nessun file scelto").todayFont(17, .semibold) }
        } foot: { MoreButton(title: "Scegli un file") { picking = true } }
    }

    private var csvPreview: some View {
        MorePage(title: "Controlla", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                Text("\(session.sessions) sedute").todayFont(34, .semibold).tracking(-1.3)
                SubText(String(localized: "\(session.fileName) · \(session.rows) righe"))
            }
            MoreLabel(text: "Anteprima")
            MoreCard(spacing: 6) {
                MoreInfoRow(title: "Sedute nuove", value: String(localized: "\(session.sessions) sedute"))
                MoreInfoRow(title: "Serie nuove", value: String(localized: "\(session.sets) serie"))
            }
            if !session.bad.isEmpty {
                MoreLabel(text: String(localized: "\(session.bad.count) righe da correggere"))
                MoreCard(spacing: 6) {
                    ForEach(Array(session.bad.prefix(50).enumerated()), id: \.offset) { _, b in
                        MoreInfoRow(title: String(localized: "Riga \(b["line"].int ?? 0) · \(L10n.s(b["exercise"].str))"), detail: L10n.core(b["reason"].str))
                    }
                }
                if session.bad.count > 50 { MoreNote(text: String(localized: "…e altre \(session.bad.count - 50) righe.")) }
            }
        } foot: {
            MoreButton(title: String(localized: "Importa \(session.sets) serie")) { Task { await session.apply(core: core) } }
            if !session.bad.isEmpty { MoreNote(text: String(localized: "Le \(session.bad.count) righe da correggere restano fuori.")) }
            MoreButton(title: "Annulla", style: .text, action: close)
        }
    }

    private var archivePreview: some View {
        let s = session.summary
        return MorePage(title: "Controlla", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                Text("\(s?.totalRows ?? 0) righe").todayFont(34, .semibold).tracking(-1.3)
                SubText("\(session.fileName)" + (s?.exportedAt.map { String(localized: " · esportato il \(Fmt.date(String($0.prefix(10)), .medium))") } ?? ""))
            }
            MoreLabel(text: "Anteprima")
            MoreCard(spacing: 6) {
                ForEach(Array((s?.areas ?? []).enumerated()), id: \.offset) { _, a in
                    MoreInfoRow(title: MoreData.areaTitles[a.area] ?? a.area, value: String(localized: "\(a.rows) righe"))
                }
            }
            MoreWarn(lead: "Importare ", strong: "sostituisce tutti i dati", tail: String(localized: " di WellCraft su \(MoreFmt.deviceArticle). Prima l’app ne salva una copia."))
        } foot: {
            MoreButton(title: "Sostituisci i dati") { askReplace = true }
            MoreButton(title: "Annulla", style: .text, action: close)
        }
    }

    private func running(_ a: Int, _ b: Int) -> some View {
        MorePage(title: "Importazione", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                VStack(spacing: 4) {
                    Text(L10n.s(session.kind == .workouts ? String(localized: "\(a) serie") : String(localized: "\(a) righe"))).todayFont(34, .semibold).tracking(-1.3)
                    SubText(session.kind == .workouts ? String(localized: "di \(b) serie") : String(localized: "di \(b) righe"))
                    ProgressView(value: Double(a), total: Double(max(b, 1))).tint(MoreStyle(.light).t.ink).padding(.vertical, 8)
                    SubText("Tieni aperta l’app")
                }.frame(maxWidth: .infinity)
            }
            MoreNote(text: "Se annulli, non viene salvato nulla.")
        } foot: {
            if session.isSample { MoreButton(title: "import.cancel", style: .ghost, action: close) }
        }
    }

    private var done: some View {
        MorePage(title: "Importazione", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                VStack(spacing: 4) {
                    CraftIcon(name: "check", size: 30).padding(.bottom, 6)
                    if session.kind == .workouts {
                        Text("\(session.resultSets) serie").todayFont(34, .semibold).tracking(-1.3)
                        SubText(String(localized: "importate in \(session.resultSessions) sedute"))
                    } else {
                        Text("\(session.resultRows) righe").todayFont(34, .semibold).tracking(-1.3)
                        SubText(String(localized: "importate in \(session.resultSessions) aree"))
                    }
                }.frame(maxWidth: .infinity)
            }
            if session.kind == .workouts {
                MoreCard(spacing: 12) {
                    MoreInfoRow(title: "Righe escluse", value: session.bad.isEmpty ? L10n.s("Nessuna") : String(localized: "\(session.bad.count) righe"))
                }
            }
        } foot: {
            if session.kind == .workouts {
                MoreButton(title: "Vedi lo storico") { router.go(.training, "storico") }
                MoreButton(title: "Annulla questa importazione", style: .text) { askUndo = true }
            } else {
                MoreButton(title: "Fatto") { router.root() }
            }
        }
    }

    private func failed(_ message: String) -> some View {
        MorePage(title: "Importazione", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                VStack(spacing: 6) {
                    CraftIcon(name: "alert", size: 30).padding(.bottom, 4)
                    Text("Importazione non riuscita").todayFont(20, .semibold).tracking(-0.5)
                    Text(L10n.s(message)).todayFont(15).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity)
            }
            MoreCard(spacing: 12) {
                MoreInfoRow(title: "Formato accettato", detail: "File .json esportato da WellCraft, oppure .csv con le colonne: data, esercizio, carico, unità, ripetizioni")
                MoreRow(icon: "down2", title: "Scarica un file di esempio") {
                    export.doc = MoreFile(text: "\u{feff}" + MoreImportSample.csv()); export.name = "allenamenti-esempio"
                    export.type = .commaSeparatedText; export.summary = "Salvato il file di esempio"; export.show = true
                }
            }
        } foot: {
            MoreButton(title: "Scegli un altro file") { picking = true }
        }
    }
}

/// Rotta «importa»: usa la sessione condivisa; le rotte di confronto usano sessioni di esempio.
struct MoreLiveImportScreen: View {
    @ObservedObject private var session = MoreImportSession.shared
    var body: some View { MoreImportFlow(session: session) }
}
