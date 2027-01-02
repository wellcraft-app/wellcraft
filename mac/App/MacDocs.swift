import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import PDFKit
import UniformTypeIdentifiers

// «Documenti» di Allenamento e Nutrizione: schede seguite in passato, piani ricevuti, appunti. Comandi `docs.*`.
// Il file resta com'era e sta solo su questo Mac; un documento non diventa mai la scheda o il piano di oggi da solo.
// I documenti di Salute stanno in Salute, con i loro permessi.

@MainActor enum AreaDocs {
    static let types: [UTType] = [.pdf, .image, .plainText, .commaSeparatedText]
    static let limit = 40_000_000
    /// Il dispositivo da cui arriva il documento, com'è scritto sotto il titolo.
    static var device: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    static func folder(_ core: CoreStore) -> URL { AreaDocFiles.folder(core) ?? FileManager.default.temporaryDirectory.appendingPathComponent(DataFiles.documents, isDirectory: true) }
    static func url(_ d: J, _ core: CoreStore) -> URL? {
        guard let name = DataFiles.safeName(d["file_path"].string) else { return nil }
        let u = folder(core).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) && (DataFiles.viewable(u) || DataFiles.isText(u)) ? u : nil
    }
    static func sort(_ u: URL) -> String? {
        let t = UTType(filenameExtension: u.pathExtension.lowercased())
        if t?.conforms(to: .pdf) == true { return "pdf" }
        if DataFiles.viewable(u) { return "image" }
        return DataFiles.isText(u) ? "text" : nil
    }
    /// Copia il file accanto all'archivio e scrive la riga. Se la riga non si scrive, la copia si toglie.
    static func add(_ source: URL, area: CraftArea, _ core: CoreStore) throws -> Int {
        struct Refused: LocalizedError { let errorDescription: String? }
        let open = source.startAccessingSecurityScopedResource(); defer { if open { source.stopAccessingSecurityScopedResource() } }
        let name = source.lastPathComponent, size = try? source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard size?.isRegularFile == true, let sort = sort(source) else { throw Refused(errorDescription: String(localized: "«\(name)» non è un PDF, una foto o un testo.")) }
        guard (size?.fileSize ?? 0) <= limit else { throw Refused(errorDescription: String(localized: "«\(name)» è troppo grande: il limite è 40 MB.")) }
        let dir = folder(core), to = dir.appendingPathComponent(UUID().uuidString + "." + source.pathExtension.lowercased())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.copyItem(at: source, to: to)
        if sort == "image" { ImageClean.clean(fileAt: to) }
        let title = source.deletingPathExtension().lastPathComponent
        guard let id = core.perform("docs.save", ["area": area.rawValue, "title": title, "file_path": to.lastPathComponent, "file_type": sort, "device": AreaDocs.device])?["id"].int else {
            try? FileManager.default.removeItem(at: to)
            throw Refused(errorDescription: L10n.s("Non riesco a salvare il documento."))
        }
        return id
    }
    static func text(_ u: URL) -> String? { (try? Data(contentsOf: u)).flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .windowsCP1252) } }
    static func icon(_ d: J) -> String { d["file_type"].str == "image" ? "photo" : d["file_type"].str == "text" ? "doc.plaintext" : "doc.richtext" }
}

struct MacDocsView: View {
    let area: CraftArea
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var chosen: Int?
    @State private var over = false
    @State private var problem: String?
    @State private var width: CGFloat = 0
    /// Tanti documenti insieme: la stessa schermata nelle tre aree.
    @State private var bulk = false

    var body: some View {
#if os(macOS)
        if bulk { MacDocsBulk(area: area) { bulk = false }.deskBar(search: $query, prompt: "Cerca nei documenti") { EmptyView() } } else { page }
#else
        page
#endif
    }
    @ViewBuilder private var page: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("docs.list", ["area": area.rawValue]).array, q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? all : core.get("docs.list", ["area": area.rawValue, "q": q]).array
        // Con poco posto si vede una cosa alla volta: l'elenco, poi il documento.
        let narrow = width > 0 && width < 760, now = list.first { $0["id"].int == chosen } ?? (narrow ? nil : list.first)
        Group {
            if all.isEmpty { empty(t) } else {
                DeskSplit(stacks: false) {
                    if !narrow || now == nil { rows(list, now, t).frame(width: narrow ? nil : min(360, max(260, width * 0.32))).frame(maxWidth: narrow ? .infinity : nil) }
                    if let now {
                        MacDocDetail(id: now["id"].int ?? 0, area: area, back: narrow ? { chosen = nil } : nil).id(now["id"].int ?? 0)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if !narrow { Color.clear }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay { if over { RoundedRectangle(cornerRadius: 22).strokeBorder(t.accent(area), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).padding(12).allowsHitTesting(false) } }
        .onDrop(of: HealthDrop.types, isTargeted: $over) { items in
            problem = nil
            let many = items.count > 1
            return HealthDrop.read(items) { u, temporary in take([u], many: many); if temporary { try? FileManager.default.removeItem(at: u) } }
        }
        .deskBar(search: $query, prompt: "Cerca nei documenti") { DeskImportMany { bulk = true }; Button("Aggiungi…", action: browse).accessibilityLabel("Aggiungi un documento") }
    }

    private func rows(_ list: [J], _ now: J?, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem { Text(problem).deskType(.note).padding(.horizontal, 20).padding(.bottom, 10).fixedSize(horizontal: false, vertical: true) }
#if os(macOS)
            DocsWaiting(area: area) { bulk = true }.padding(.bottom, 8)
#endif
            ScrollView {
                LazyVStack(spacing: 2) {
                    if list.isEmpty { DeskEmpty(text: "Nessun documento con queste parole.").padding(12) }
                    ForEach(list) { d in
                        let on = d["id"].int == now?["id"].int
                        Button { DeskUnfold.shared.leave { withAnimation(DeskMotion.pop) { chosen = d["id"].int } } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: AreaDocs.icon(d)).frame(width: 18).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: d["title"].str).deskType(.body, .medium).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(Self.line(d)).deskType(.note).foregroundStyle(on ? AnyShapeStyle(TrainingWeekStrip.onAccent(t)) : AnyShapeStyle(t.sub)).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .foregroundStyle(on ? TrainingWeekStrip.onAccent(t) : t.ink).padding(.horizontal, 12).padding(.vertical, 9)
                            .background(on ? t.accent(area) : .clear, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).help(d["title"].str).accessibilityLabel("\(d["title"].str), \(Self.line(d))").accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(8)
            }.deskPanel()
        }.padding(.leading, 16).padding(.trailing, 12).padding(.bottom, 16)
    }
    /// «Marzo 2024 · Studio inventato»: la data del documento, mai quella di caricamento.
    static func line(_ d: J) -> String {
        var out = [d["date"].str.isEmpty ? L10n.s("Senza data") : MacFmt.date(d["date"].str)]
        if !d["author"].str.isEmpty { out.append(d["author"].str) }
        if (d["has_tidied"].int ?? 0) > 0 { out.append(L10n.s("Riordinato")) }
        return out.joined(separator: " · ")
    }

    private func empty(_ t: CraftTheme) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "folder").font(.system(size: 28)).foregroundStyle(t.accent(area)).accessibilityHidden(true)
            Text(L10n.s(area == .training ? "Le schede e gli appunti di prima" : "I piani e gli appunti di prima")).deskType(.big, .semibold).multilineTextAlignment(.center)
            Text(L10n.s(area == .training ? "Aggiungi le schede che hai seguito in passato: PDF, foto o testi. Restano come sono, e la scheda di oggi non cambia."
                        : "Aggiungi i piani che hai ricevuto nel tempo: PDF, foto o testi. Restano come sono, e il piano di oggi non cambia."))
                .deskType(.body).foregroundStyle(t.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("Scegli i file…", action: browse).buttonStyle(.deskPrimary)
#if os(macOS)
            Text("Oppure trascinali qui.").deskType(.note).foregroundStyle(t.sub)
#endif
#if os(macOS)
            DocsWaiting(area: area) { bulk = true }
#endif
            if let problem { Text(problem).deskType(.note).multilineTextAlignment(.center) }
        }.frame(maxWidth: 440).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func browse() {
#if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = AreaDocs.types + [.zip]; p.allowsMultipleSelection = true
        if p.runModal() == .OK { problem = nil; take(p.urls) }
#else
        PhoneFiles.pick(AreaDocs.types, many: true) { problem = nil; take($0) }
#endif
    }
    private func take(_ urls: [URL], many: Bool = false) {
#if os(macOS)
        if many || urls.count > 1 || urls.contains(where: { $0.pathExtension.lowercased() == "zip" }) { DocQueue.shared.take(urls, area: area, core: core); bulk = true; return }
#endif
        for u in urls { do { chosen = try AreaDocs.add(u, area: area, core); query = "" } catch { problem = error.localizedDescription } }
    }
}

// MARK: - Un documento

private struct MacDocDetail: View {
    let id: Int
    let area: CraftArea
    var back: (() -> Void)?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
#if os(macOS)
    @ObservedObject private var ai = Assistant.shared
#endif
    @Environment(\.colorScheme) private var scheme
#if os(macOS)
    @ObservedObject private var tidy = DocTidy.shared
#endif
    @State private var editing = false
    @State private var tidied = false
    /// «Usa come…»: la scheda passa dall'importazione, il piano dal confronto.
    @State private var using = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Appena eliminato, questa vista si ricalcola ancora una volta prima di sparire: non deve cercarlo.
        let here = core.get("docs.list", ["area": area.rawValue]).array.contains { $0["id"].int == id }
        let d = here ? core.get("docs.get", ["id": id]) : J(nil), file = AreaDocs.url(d, core), text = d["tidied"].str
#if os(macOS)
        let page = AssistantPage(rawValue: area.rawValue), can = page.map { ai.kind != nil && $0.allowed(AIPermits(core: core)) } ?? false
#endif
        let table = text.isEmpty ? nil : DocTable.rows(text, area)
        VStack(alignment: .leading, spacing: 12) {
            if let back { Button { DeskUnfold.shared.leave(back) } label: { Label("Tutti i documenti", systemImage: "chevron.left") }.buttonStyle(.deskLink) }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: d["title"].str).deskType(.head, .semibold).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(about(d)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                if !d["note"].str.isEmpty { Text(verbatim: d["note"].str).deskType(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.top, 2) }
            }
            // Con la chat aperta lo spazio è poco: i comandi vanno a capo invece di accorciarsi.
#if os(macOS)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { commands(d, file, table, can ? page : nil); Spacer(minLength: 0); versions(text) }
                VStack(alignment: .leading, spacing: 8) { LibFlow(spacing: 8) { commands(d, file, table, can ? page : nil) }; versions(text) }
            }
#else
            LibFlow(spacing: 8) { commands(d, file, table) }; versions(text)
#endif
            VStack(alignment: .leading, spacing: 0) {
#if os(macOS)
                if tidy.doc == id { DocTidyPanel(id: id, area: area, file: file, title: d["title"].str) { tidied = true } }
                else { shown(d, file, text, t) }
#else
                shown(d, file, text, t)
#endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).deskPanel()
            .deskBelow(isPresented: $editing, title: "Modifica documento", instead: true) { MacDocForm(id: id) { editing = false } }
            .deskBelow(isPresented: $using, title: area == .training ? "Usa come scheda" : "Usa come piano", instead: true) {
                if let table {
                    if area == .training { MacImportSheet(rows: table, title: d["title"].str) { made in using = false; if let made { core.perform("docs.used", ["id": id, "program_id": made]); nav.openProgram = String(made); nav.show(.trainPrograms) } } }
                    else { DocPlanPanel(doc: d, table: table) { using = false } }
                }
            }
        }.padding(.trailing, 16).padding(.leading, back == nil ? 4 : 16).padding(.bottom, 16)
    }
#if os(macOS)
    @ViewBuilder private func commands(_ d: J, _ file: URL?, _ table: [[String]]?, _ page: AssistantPage?) -> some View {
        if table != nil { Button(L10n.s(area == .training ? "Usa come scheda…" : "Usa come piano…")) { using = true }.buttonStyle(.deskPrimary).deskOpener(using) }
        if let file, page != nil { Button(L10n.s(d["tidied"].str.isEmpty ? "Riordina" : "Riordina di nuovo")) { tidy.start(id, file, title: d["title"].str, area: area, ai: ai, core: core) }.disabled(tidy.running || tidy.doc != nil).help(L10n.s("La tua IA prepara una versione pulita; l’originale resta")) }
        if let file, let page { Button("Chiedi alla tua IA") { ask(file, page, d) } }
        if let file, DataFiles.viewable(file) { Button("Apri") { macOpen(file) }.accessibilityLabel("Apri il file originale") }
        Button("Modifica") { editing = true }.deskOpener(editing)
        Menu("Altro") {
            if let file { Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
            // Il file resta finché si può annullare: lo toglie `UndoCenter`, passati i secondi.
            Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "docs.delete", ["id": id], name: d["title"].str); back?() }
        }.fixedSize()
    }
#else
    @ViewBuilder private func commands(_ d: J, _ file: URL?, _ table: [[String]]?) -> some View {
        if table != nil { Button(L10n.s(area == .training ? "Usa come scheda…" : "Usa come piano…")) { using = true }.buttonStyle(.deskPrimary).deskOpener(using) }
        if let file, DataFiles.viewable(file) { Button("Apri") { macOpen(file) }.accessibilityLabel("Apri il file originale") }
        Button("Modifica") { editing = true }.deskOpener(editing)
        Menu("Altro") {
            if let file { Button("Condividi") { HealthSharing.present([file]) { _, _ in } } }
            // Il file resta finché si può annullare: lo toglie `UndoCenter`, passati i secondi.
            Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "docs.delete", ["id": id], name: d["title"].str); back?() }
        }.fixedSize()
    }
#endif
    @ViewBuilder private func versions(_ text: String) -> some View {
        if !text.isEmpty { DeskSegment(selection: $tidied, options: [(false, "Originale"), (true, "Riordinato")]).fixedSize().accessibilityLabel("Quale versione vedi") }
    }
    private func about(_ d: J) -> String {
        var out = [MacDocsView.line(J(["date": d["date"].str, "author": d["author"].str]))]
        if !d["program_id"].isNull { out.append(L10n.s("Ne è nata una scheda")) } else if !d["applied_at"].str.isEmpty { out.append(String(localized: "Usato il \(MacFmt.date(d["applied_at"].str))")) }
        return out.joined(separator: " · ")
    }
    /// Il documento: il testo riordinato, se si è scelto quello, o il file.
    @ViewBuilder private func shown(_ d: J, _ file: URL?, _ text: String, _ t: CraftTheme) -> some View {
        if tidied, !text.isEmpty { ScrollView { VStack(alignment: .leading, spacing: 12) { if !d["tidied_by"].str.isEmpty { Text("Riordinato da \(d["tidied_by"].str), controllato da te").deskType(.note).foregroundStyle(t.sub) }; DocSheet(text: text) }.frame(maxWidth: 760, alignment: .leading).padding(18).frame(maxWidth: .infinity, alignment: .leading) } }
        else if let file { MacDocFile(url: file, title: d["title"].str) }
        else { DeskEmpty(text: missing(d)).padding(18) }
    }
    private func missing(_ d: J) -> String {
        if d["file_path"].str.isEmpty { return L10n.s("Questo documento non ha un file.") }
        return d["device"].str.isEmpty ? L10n.s("Il file è su un altro dispositivo") : String(localized: "Il file è su «\(d["device"].str)»: agli altri dispositivi arrivano solo il nome, la data e la versione riordinata.")
    }
#if os(macOS)
    /// Il file si allega alla conversazione dell'area: la persona scrive la domanda e lo manda.
    private func ask(_ file: URL, _ page: AssistantPage, _ d: J) {
        ai.shown = true; ai.go(page)
        ai.current.attach([file], named: d["title"].str + "." + file.pathExtension)
    }
#endif
}
private struct MacDocForm: View {
    let id: Int
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var title = ""
    @State private var author = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var dated = false
    @State private var loaded = false
    @State private var unread = false

    var body: some View {
        FormSheet(title: "Modifica documento", canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, unread: unread, save: save, cancel: close) {
            TextField("Nome", text: $title, prompt: Text("")).deskRow("Nome")
            Toggle("Ha una data", isOn: $dated)
            if dated { DatePicker("Data del documento", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data del documento") }
            TextField("Chi l'ha scritto", text: $author, prompt: Text("Facoltativo")).deskRow("Chi l'ha scritto")
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...5).deskRow("Nota", multiline: true)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            guard let d = core.opened("docs.get", ["id": id]) else { unread = true; return }
            title = d["title"].str; author = d["author"].str; note = d["note"].str
            if let x = healthDay.date(from: d["date"].str) { date = x; dated = true }
        }
        .deskDraft([title, author, note, dated ? healthDay.string(from: date) : ""])
    }
    private func save() {
        if core.perform("docs.save", ["id": id, "title": title, "author": author, "note": note, "date": dated ? healthDay.string(from: date) as Any : NSNull()]) != nil { close() }
    }
}

// MARK: - Il file, dentro la pagina

struct DeskImportMany: View {
    let run: () -> Void
    var body: some View {
        #if os(macOS)
        Button("Importa…", action: run).accessibilityLabel("Importa tanti documenti insieme")
        #endif
    }
}
struct MacDocFile: View {
    let url: URL
    let title: String
    var body: some View {
        switch AreaDocs.sort(url) {
        case "pdf": MacPDF(url: url).accessibilityLabel(Text(verbatim: title))
        case "image":
            if let i = DeskPhoto.read(url) { ScrollView { i.resizable().scaledToFit().frame(maxWidth: 900).padding(16).frame(maxWidth: .infinity).accessibilityLabel(Text(verbatim: title)) } } else { broken }
        default: if let s = AreaDocs.text(url) { MacDocText(text: s, mono: url.pathExtension.lowercased() == "csv") } else { broken }
        }
    }
    private var broken: some View { DeskEmpty(text: "Il file non si apre.").padding(18) }
}
struct MacDocText: View {
    let text: String
    var mono = false
    var body: some View {
        ScrollView(mono ? [.vertical, .horizontal] : .vertical) {
            Group { if mono { Text(verbatim: text).font(.system(size: 13, design: .monospaced)) } else { Text(verbatim: text).deskType(.body).lineSpacing(3) } }
                .textSelection(.enabled).frame(maxWidth: mono ? nil : 720, alignment: .leading).padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
private struct MacPDF: DeskRepresentable {
    let url: URL
    #if os(iOS)
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = .clear; v.document = PDFDocument(url: url); return v
    }
    func updateUIView(_ v: PDFView, context: Context) { if v.document?.documentURL != url { v.document = PDFDocument(url: url) } }
    #endif
    #if os(macOS)
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = .clear; v.document = PDFDocument(url: url); return v
    }
    func updateNSView(_ v: PDFView, context: Context) { if v.document?.documentURL != url { v.document = PDFDocument(url: url) } }
    #endif
}
