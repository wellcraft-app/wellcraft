#if os(macOS) || !WC_STORE
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickLook
#if os(iOS)
import VisionKit
#endif

// Fascicolo: elenco, ricerca, importazione, scheda del documento, condivisione con registro.

/// Documento di riferimento quando una rotta non indica un id (confronti con il design).
@MainActor func healthDefaultDocumentID(_ core: CoreStore, shared: Bool = false) -> Int? {
    let list = core.get("health.documents.list").array
    if shared, let d = list.first(where: { ($0["shared"].int ?? 0) > 0 }) { return d["id"].int }
    return list.first?["id"].int
}

private let healthFilterKinds: [(String, String?)] = [("Tutti", nil), ("Referti", "Referto"), ("Ricette", "Ricetta"), ("Certificati", "Certificato"), ("Esami", "Esame"), ("Vaccinazioni", "Vaccinazione")]

// MARK: - s2 Fascicolo

struct HealthDocumentsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var kind: String?
    @State private var expanded: Set<String> = []

    var body: some View {
        let all = core.get("health.documents.by_year")
        let groups = kind == nil ? all : core.get("health.documents.by_year", ["kind": kind ?? ""])
        HealthPage(title: "Documenti", trailingIcon: "plus", trailingAction: { router.show("s2c") }) {
            if all.array.isEmpty {
                HealthEmptyCard(title: "Nessun documento", text: "Aggiungi referti, ricette e certificati. Restano sul telefono.") {
                    HealthCTA(title: "Aggiungi il primo documento", icon: "plus", top: 18) { router.show("s2c") }
                }
            } else {
                HealthSearchBar(text: .constant(""), action: { router.open("s2b:-") })
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(healthFilterKinds, id: \.0) { f in
                            HealthChip(title: f.0, on: kind == f.1, hugs: true) { kind = f.1 }
                        }
                    }
                }.scrollClipDisabled()
                if groups.array.isEmpty {
                    HealthNote { Text("Nessun documento in questa categoria.") }
                }
                ForEach(Array(groups.array.enumerated()), id: \.offset) { i, g in group(g, preview: i == 0 ? 3 : 2) }
            }
        }
    }

    private func group(_ g: J, preview: Int) -> some View {
        let year = g["year"].str
        let items = g["items"].array
        let open = expanded.contains(year)
        let shown = open ? items : Array(items.prefix(preview))
        let rest = items.count - preview
        return HealthCard {
            VStack(spacing: 0) {
                HealthCardHead(title: year, count: items.count == 1 ? "1 documento" : String(localized: "\(items.count) documenti"))
                HealthRows {
                    ForEach(shown) { d in
                        HealthRow(icon: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), title: d["title"].str,
                                  sub: "\(HealthFmt.dayMonth(d["date"].string)) · \(d["kind"].str)", trailing: .chevron) { router.open("s3:\(d["id"].int ?? 0)") }
                            .rowSwipe(delete: HealthFiles.remove(core, d))
                    }
                    if rest > 0 {
                        HealthRow(title: open ? L10n.s("Mostra meno") : String(localized: "Altri \(rest) documenti del \(year)"), trailing: .chevron, emphasis: true) {
                            if open { expanded.remove(year) } else { expanded.insert(year) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - s2b Cerca

struct HealthSearchScreen: View {
    let initial: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var q = ""
    @State private var started = false
    @FocusState private var focused: Bool

    var body: some View {
        let term = q.trimmingCharacters(in: .whitespaces)
        let results = term.isEmpty ? J(nil) : core.get("health.documents.list", ["q": term])
        HealthPage(title: "Cerca") {
            HealthSearchBar(text: $q, focused: $focused)
            if !term.isEmpty {
                if results.array.isEmpty {
                    HealthEmptyCard(title: "Nessun documento trovato", text: "Prova con il nome, il tipo o lo studio.")
                } else {
                    HealthCard {
                        VStack(spacing: 0) {
                            HealthCardHead(title: "Risultati", count: results.array.count == 1 ? "1 documento" : String(localized: "\(results.array.count) documenti"))
                            HealthRows {
                                ForEach(results.array) { d in
                                    HealthRow(icon: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), title: d["title"].str,
                                              sub: ["\(HealthFmt.long(d["date"].string))", d["kind"].str, d["facility"].str].filter { !$0.isEmpty }.joined(separator: " · "),
                                              trailing: .chevron) { router.open("s3:\(d["id"].int ?? 0)") }
                                }
                            }
                        }
                    }
                }
            }
            HealthFoot(text: "Cerca in nomi, tipi e studi, non dentro i referti.").padding(.top, 2)
        }.onAppear {
            guard !started else { return }
            started = true
            q = initial == "-" ? "" : initial
            #if os(iOS)
            if initial == "-" { focused = true }
            #endif
        }
    }
}

// MARK: - Modulo documento (importazione e modifica)

private struct HealthDocumentFields: View {
    @Binding var name: String
    @Binding var kind: String
    @Binding var date: Date
    @Binding var facility: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HealthCard {
            VStack(spacing: 0) {
                HealthRows {
                    HealthField(label: "Nome") { HealthTextValue(placeholder: "Nome del documento", text: $name) }
                    HealthField(label: "Tipo") {
                        Menu {
                            ForEach(HealthKinds.documentKinds, id: \.self) { k in Button(L10n.kind(k)) { kind = k } }
                        } label: { Text(L10n.kind(kind)).foregroundStyle(HealthPalette(dark: scheme == .dark).ink) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    }
                    HealthField(label: "Data del documento") { HealthDateValue(date: $date, display: HealthFmt.short(HealthFmt.day(date)), chevron: true) }
                    HealthField(label: "Studio") { HealthTextValue(placeholder: "Studio o struttura", text: $facility) }
                }
            }
        }
    }
}

/// Data a destra del modulo: testo del design, selettore di sistema trasparente sopra.
struct HealthDateValue: View {
    @Binding var date: Date
    let display: String
    var components: DatePickerComponents = [.date]
    /// Freccia a destra: segnala che la riga si tocca per scegliere.
    var chevron = false
    /// L'ultimo giorno che si può scegliere.
    var until: Date?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack(alignment: .trailing) {
            if chevron {
                HStack(spacing: 6) {
                    Text(L10n.s(display))
                    CraftIcon(name: "right", size: 16).foregroundStyle(HealthPalette(dark: scheme == .dark).sub)
                }
            } else { Text(L10n.s(display)) }
            // Il selettore di sistema è alto 34 pt: allungato, si tocca su tutti i 44 della riga.
            Group {
                if let until { DatePicker("", selection: $date, in: ...until, displayedComponents: components) }
                else { DatePicker("", selection: $date, displayedComponents: components) }
            }.labelsHidden()
                .scaleEffect(x: 1, y: 1.3, anchor: .trailing).opacity(0.011).accessibilityLabel(L10n.s(display))
        }.frame(minHeight: 44)
    }
}

// MARK: - s2c Importa

struct HealthImportScreen: View {
    let routeID: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var picked: (name: String, type: String, original: String)?
    @State private var name = ""
    @State private var kind = "Ricetta"
    @State private var date = Date()
    @State private var facility = ""
    @State private var error: String?
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var scanning = false
    @State private var saved = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthSheetHost(routeID, parent: { HealthDocumentsScreen() }) {
            HealthSheetBody(title: "Importa un documento", onClose: { cancel() }) {
                HealthCard {
                    HealthRows {
                        #if os(iOS)
                        HealthRow(icon: "camera", title: "Scansiona con la fotocamera", trailing: .chevron, emphasis: true) { scan() }
                        #endif
                        HealthRow(icon: "folder", title: "Scegli da File", trailing: .chevron, emphasis: true) { showFiles = true }
                        PhotosPicker(selection: $photo, matching: .images) {
                            HealthRow(icon: "photo", title: "Scegli dalle Foto", trailing: .chevron, emphasis: true)
                        }.buttonStyle(CraftPressStyle(scale: 1))
                    }
                }
                Text(L10n.s(caption)).healthFont(13).foregroundStyle(p.sub).padding(.horizontal, 6)
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                HealthDocumentFields(name: $name, kind: $kind, date: $date, facility: $facility)
                HealthCTA(title: "Salva il documento", enabled: picked != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty, top: 2) { save() }
                HealthFoot(text: "Resta sul telefono.", icon: "lock")
            }
        }
        .onAppear { if !saved && picked == nil, let d = HealthFmt.date(core.today) { date = d } }
        .leaveAsks([picked?.name ?? "", name, kind, "\(date)", facility])
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .image]) { result in
            switch result {
            case .success(let url): take { try HealthFiles.importFile(at: url) }
            case .failure: error = "Non sono riuscito ad aprire il file."
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                // Salvato mentre la foto si leggeva: prenderla toglierebbe il file del documento appena salvato.
                // Scelto altro intanto: vale l'ultima scelta, non l'ultima a finire.
                guard !saved, photo == item else { return }
                if let data {
                    let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    take { let w = try HealthFiles.write(data, ext: ext); return (w.name, w.type, "Foto") }
                } else { error = "Non sono riuscito a leggere la foto." }
                photo = nil
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $scanning) {
            HealthScanner { images in
                scanning = false
                guard let data = HealthFiles.pdfData(from: images) else { error = "La scansione non ha prodotto pagine."; return }
                take { let w = try HealthFiles.write(data, ext: "pdf"); return (w.name, w.type, "Scansione") }
            } onCancel: { scanning = false } onFail: { m in core.failure = CoreFailure(code: "scan", message: String(localized: "Scansione non riuscita: \(m)")) }.ignoresSafeArea()
        }
        #endif
    }

    private var caption: String {
        guard let picked else { return "Scegli un PDF o un'immagine. I dati li scrivi tu." }
        let pages = HealthFiles.description(HealthFiles.url(picked.name), type: picked.type)
        return String(localized: "Scelto: \(picked.original) · \(pages.replacingOccurrences(of: L10n.s("PDF · "), with: "")). I dati li scrivi tu.")
    }

    /// Il file di prima si toglie solo quando quello nuovo c'è: se non si legge, resta scelto quello.
    static func swap(_ old: String?, _ work: () throws -> (name: String, type: String, original: String)) throws -> (name: String, type: String, original: String) {
        let r = try work()
        HealthFiles.delete(old)
        return r
    }

    private func take(_ work: () throws -> (name: String, type: String, original: String)) {
        do {
            let r = try Self.swap(picked?.name, work)
            picked = r; photo = nil
            error = nil
            if name.isEmpty { name = r.original }
        } catch { self.error = error.localizedDescription }
    }

    private func scan() {
        #if os(iOS)
        if VNDocumentCameraViewController.isSupported { scanning = true } else { error = "La fotocamera non è disponibile su questo dispositivo." }
        #endif
    }

    private func save() {
        guard let picked else { return }
        do {
            try core.run("health.documents.save", ["title": name, "kind": kind, "date": HealthFmt.day(date), "facility": facility,
                                                   "file_path": picked.name, "file_type": picked.type, "at": HealthFmt.nowISO(core)])
            saved = true
            healthClose(router)
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }

    /// Chiudendo senza salvare, il file già copiato si toglie.
    private func cancel() {
        if !saved, let picked { HealthFiles.delete(picked.name) }
        healthClose(router)
    }
}

#if os(iOS)
struct HealthScanner: UIViewControllerRepresentable {
    let onDone: ([UIImage]) -> Void
    let onCancel: () -> Void
    var onFail: (String) -> Void = { _ in }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController(); vc.delegate = context.coordinator; return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: HealthScanner
        init(_ p: HealthScanner) { parent = p }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onDone((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { parent.onCancel() }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { parent.onFail(error.localizedDescription); parent.onCancel() }
    }
}
#endif

// MARK: - s2d Modifica documento

struct HealthDocumentEditScreen: View {
    let routeID: String
    let documentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var loaded = false
    @State private var unread = false
    @State private var name = ""
    @State private var kind = "Referto"
    @State private var date = Date()
    @State private var facility = ""
    @State private var tags = ""
    @State private var note = ""
    @State private var error: String?
    @State private var confirmDelete = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let id = documentID ?? healthDefaultDocumentID(core) ?? 0
        HealthSheetHost(routeID, parent: { HealthDocumentScreen(documentID: id, preferShared: false) }) {
            HealthSheetBody(title: "Modifica documento", onClose: { healthClose(router) }) {
                HealthDocumentFields(name: $name, kind: $kind, date: $date, facility: $facility)
                HealthCard {
                    HealthRows {
                        HealthField(label: "Etichette") { HealthTextValue(placeholder: "sangue, controllo", text: $tags) }
                        HealthField(label: "Note") { HealthTextValue(placeholder: "Le tue note", text: $note) }
                    }
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).padding(.horizontal, 6) }
                if unread { Text(verbatim: CoreStore.unread).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
                HealthCTA(title: "Salva", enabled: !unread, top: 2) { save(id) }
                HealthCTA(title: "Elimina documento", kind: .danger, top: 0) { confirmDelete = true }
            }
        }.onAppear { load(id) }.leaveAsks([name, kind, "\(date)", facility, tags, note])
            .confirmationDialog("Eliminare il documento?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) { delete(id) }
                Button("Annulla", role: .cancel) {}
            } message: { Text("Il file e le condivisioni registrate si tolgono da questo telefono. Una copia già inviata non si ritira.") }
    }

    private func load(_ id: Int) {
        guard !loaded else { return }
        loaded = true
        guard let d = core.opened("health.documents.get", ["id": id]) else { unread = true; return }
        name = d["title"].str; kind = d["kind"].str.isEmpty ? L10n.s("Referto") : d["kind"].str
        date = HealthFmt.date(d["date"].string) ?? Date(); facility = d["facility"].str; tags = d["tags"].str; note = d["note"].str
    }

    private func save(_ id: Int) {
        do {
            try core.run("health.documents.save", ["id": id, "title": name, "kind": kind, "date": HealthFmt.day(date), "facility": facility, "tags": tags, "note": note])
            healthClose(router)
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }

    private func delete(_ id: Int) {
        if core.perform("health.documents.delete", ["id": id, "at": HealthFmt.nowISO(core)]) != nil {
            FileKeeper.shared.released(core)
            router.sheet = nil
            router.path.removeAll { $0.screen.hasPrefix("s3") }
        }
    }
}

// MARK: - s3 / s3c Documento

struct HealthDocumentScreen: View {
    let documentID: Int?
    let preferShared: Bool
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var previewURL: URL?
    @State private var confirmDelete = false
    @State private var revokeFor: String?
    @State private var failed: HealthFailed?

    var body: some View {
        let id = documentID ?? healthDefaultDocumentID(core, shared: preferShared) ?? 0
        // Appena eliminato la schermata è ancora visibile: chiederlo al nucleo mostrerebbe «Non è riuscito».
        let exists = core.get("health.documents.list").array.contains { $0["id"].int == id }
        let d = exists ? core.get("health.documents.get", ["id": id]) : J(nil)
        Group {
            if d.isNull {
                HealthPage(title: "Documento") {
                    HealthEmptyCard(title: "Documento non trovato", text: "Potrebbe essere stato eliminato.") {
                        HealthCTA(title: "Torna ai documenti", kind: .alt) { router.back() }
                    }
                }
            } else { detail(d, id) }
        }
    }

    private func detail(_ d: J, _ id: Int) -> some View {
        let url = HealthFiles.url(d["file_path"].string)
        let active = d["shares"].array.filter { $0["revoked_at"].isNull }
        let recipients = Array(NSOrderedSet(array: active.map { $0["recipient"].str })).compactMap { $0 as? String }
        let sub = [d["title"].str, HealthFmt.long(d["date"].string), d["facility"].str].filter { !$0.isEmpty }.joined(separator: " · ")
        return HealthPage(title: d["kind"].str.isEmpty ? L10n.s("Documento") : d["kind"].str, subtitle: sub, trailingIcon: "pencil", trailingLabel: "Modifica",
                          trailingAction: { router.show("s2d:\(id)") },
                          dock: HealthDock(title: "Condividi", icon: "share") { router.show("s3b:\(id)") }) {
            Button { if url != nil { previewURL = url } } label: {
                HealthPaper(title: d["kind"].str.isEmpty ? L10n.s("Documento") : d["kind"].str, line1: url == nil ? L10n.s("Anteprima non disponibile") : d["title"].str, line2: HealthFmt.slashDate(d["date"].string),
                            image: url.flatMap { HealthFiles.thumbnail($0, type: d["file_type"].string) })
            }.buttonStyle(CraftPressStyle(scale: 1)).disabled(url == nil).accessibilityLabel(L10n.s(url == nil ? L10n.s("Anteprima non disponibile") : L10n.s("Apri il documento")))
            AIHealthMark(tbl: "documents", id: id)
            HealthCard {
                HealthRows {
                    HealthRow(icon: active.isEmpty ? "lock" : "shield", title: "Chi può vederlo",
                              sub: active.isEmpty ? L10n.s("Solo tu") : whoText(recipients, active), trailing: .chevron, emphasis: true) { router.show("s3b:\(id)") }
                }
            }
            if !d["note"].str.isEmpty {
                HealthCard { HealthRows { HealthRow(icon: "list", title: "Le tue note", sub: d["note"].str) } }
            }
            if active.isEmpty {
                HealthCTA(title: "Elimina documento", kind: .danger, top: 6) { confirmDelete = true }
            } else {
                ForEach(recipients, id: \.self) { r in
                    HealthCTA(title: String(localized: "Revoca l’accesso di \(r)"), kind: .danger, top: 6) { revokeFor = r }
                }
                if let failed { HealthRetry(failed: failed) }
                HealthFoot(text: "Ciò che è già stato visto o salvato non si ritira.").padding(.top, 10)
            }
        }
        .quickLookPreview($previewURL)
        .confirmationDialog("Eliminare il documento?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                if core.perform("health.documents.delete", ["id": id, "at": HealthFmt.nowISO(core)]) != nil {
                    FileKeeper.shared.released(core)
                    router.back()
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Il file si toglie da questo telefono. Una copia già inviata non si ritira.") }
        .confirmationDialog("Revocare l’accesso?", isPresented: Binding(get: { revokeFor != nil }, set: { if !$0 { revokeFor = nil } }), titleVisibility: .visible) {
            Button("Revoca l’accesso", role: .destructive) {
                if let r = revokeFor { revoke(id, r) }
                revokeFor = nil
            }
            Button("Annulla", role: .cancel) { revokeFor = nil }
        } message: { Text("Da adesso \(revokeFor ?? L10n.s("il destinatario")) non vedrà più questo documento. Quello già visto o salvato non si può ritirare.") }
    }

    private func revoke(_ id: Int, _ recipient: String) {
        if let m = core.healthTry("health.shares.revoke_all", ["document_id": id, "recipient": recipient, "at": HealthFmt.nowISO(core)]) {
            failed = HealthFailed(message: String(localized: "L’accesso di \(recipient) non è stato revocato. \(m)")) { revoke(id, recipient) }
        } else { failed = nil }
    }

    private func whoText(_ recipients: [String], _ active: [J]) -> String {
        if recipients.count == 1, let at = active.first?["at"].string { return String(localized: "Tu e \(recipients[0]) · dal \(HealthFmt.eventTime(at))") }
        return L10n.s("Tu e ") + recipients.joined(separator: ", ")
    }
}

// MARK: - s3b Condividi

struct HealthShareScreen: View {
    let routeID: String
    let documentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var includeNote = false
    @State private var asCopy = true
    /// Con più professionisti lo sceglie la persona, mai il primo dell'elenco.
    @State private var consent: Int?
    @State private var message: String?
    @State private var failed: HealthFailed?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let id = documentID ?? healthDefaultDocumentID(core) ?? 0
        let d = core.get("health.documents.get", ["id": id])
        let url = HealthFiles.url(d["file_path"].string)
        let hasNote = !d["note"].str.isEmpty
        let consents = core.get("health.consents.list").array.filter { $0["status"].str != "revoked" }
        let single = consents.count == 1 ? consents[0]["counterpart"].str : nil
        let target = consents.count == 1 ? consents[0]["id"].int : consent
        HealthSheetHost(routeID, parent: { HealthDocumentScreen(documentID: id, preferShared: false) }) {
            HealthSheetBody(title: "Condividi", onClose: { healthClose(router) }) {
                HealthLabel(text: "Cosa")
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "doc", title: d["title"].str, sub: HealthFiles.description(url, type: d["file_type"].string),
                                  trailing: .view(AnyView(HealthPick(on: true))), emphasis: true)
                        HealthRow(icon: "list", title: "Le tue note sul documento", sub: hasNote ? "1 nota" : L10n.s("Nessuna nota"),
                                  trailing: .view(AnyView(HealthPick(on: includeNote && hasNote))), emphasis: true, action: hasNote ? { includeNote.toggle() } : nil)
                    }
                }
                HealthLabel(text: "Come e con chi")
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "share", title: "Una copia", sub: "Scegli app e destinatario al passo dopo",
                                  trailing: .view(AnyView(HealthPick(on: asCopy))), emphasis: true) { asCopy = true }
                        if !CraftStore.hidesUnfinished { HealthRow(icon: "shield", title: single.map { String(localized: "Accesso per \($0)") } ?? L10n.s("Accesso a un professionista"), sub: "Passa da Consensi, con firma",
                                  trailing: .view(AnyView(HealthPick(on: !asCopy))), emphasis: true) { asCopy = false } }
                    }
                }
                if !asCopy && consents.count > 1 {
                    HealthLabel(text: "A chi")
                    HealthCard {
                        HealthRows {
                            ForEach(consents) { c in
                                HealthRow(icon: "user", title: HealthConsentText.who(c), sub: c["status"].str == "signed" ? L10n.s("Accesso attivo") : L10n.s("Da firmare"),
                                          trailing: .view(AnyView(HealthPick(on: consent == c["id"].int))), emphasis: true) { consent = c["id"].int }
                                    .accessibilityAddTraits(consent == c["id"].int ? .isSelected : [])
                            }
                        }
                    }
                }
                HealthNote { (Text("Una copia inviata non si può ritirare. ").fontWeight(.semibold).foregroundStyle(p.ink) + Text(CraftStore.hidesUnfinished ? "" : L10n.s("L’accesso si può revocare."))) }
                if let message { Text(L10n.s(message)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                if let failed { HealthRetry(failed: failed) }
                HealthCTA(title: asCopy ? L10n.s("Scegli il destinatario") : consents.isEmpty ? L10n.s("Crea il consenso") : L10n.s("Vai al consenso"),
                          enabled: asCopy || consents.isEmpty || target != nil, top: 2) { go(d, id, url, hasNote, target) }
            }
        }
    }

    private func go(_ d: J, _ id: Int, _ url: URL?, _ hasNote: Bool, _ target: Int?) {
        if !asCopy {
            router.sheet = nil
            if let target { router.open("s8:\(target)+\(id)") } else { router.show("s8n") }
            return
        }
        var items: [Any] = []
        if let url { items.append(url) }
        else if let pdf = HealthPDF.render(HealthDocumentSummaryPage(document: d), name: L10n.s("Riepilogo") + ".pdf") { items.append(pdf) }
        if includeNote && hasNote { items.append(d["note"].str) }
        guard !items.isEmpty else { message = "Non c'è nulla da condividere."; return }
        HealthSharing.present(items) { app, sent in
            guard sent else { return }
            register(id, app ?? L10n.s("Condivisione del sistema"), HealthFmt.nowISO(core))
        }
    }

    /// La copia è già partita: «Riprova» riscrive solo la voce del registro, non la invia di nuovo.
    private func register(_ id: Int, _ channel: String, _ at: String) {
        if let m = core.healthTry("health.shares.add", ["document_id": id, "recipient": L10n.s("Copia inviata"), "channel": channel, "at": at]) {
            failed = HealthFailed(message: String(localized: "La copia è stata inviata, ma non è nel registro. \(m)")) { register(id, channel, at) }
        } else {
            failed = nil
            healthClose(router)
        }
    }
}

/// Pagina di riepilogo di un documento senza file (per la condivisione di una copia).
struct HealthDocumentSummaryPage: View {
    let document: J
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.s(document["title"].str)).font(.system(size: 26, weight: .semibold))
            Text("\(document["kind"].str) · \(HealthFmt.long(document["date"].string))").font(.system(size: 15))
            if !document["facility"].str.isEmpty { Text(L10n.s(document["facility"].str)).font(.system(size: 15)) }
            if !document["tags"].str.isEmpty { Text("Etichette: \(document["tags"].str)").font(.system(size: 13)) }
            // La nota non si stampa qui: parte a parte, solo se la persona l'ha scelta.
            Spacer(minLength: 0)
            Text("Riepilogo generato da WellCraft. Non interpreta i valori.").font(.system(size: 11)).foregroundStyle(.gray)
        }.padding(40).foregroundStyle(.black).frame(maxWidth: .infinity, alignment: .leading).background(Color.white)
    }
}
#endif
