import SwiftUI
import QuickLook

/// Foto e documenti rimasti sul disco senza una voce. Decide il nucleo (`files.check`, core/src/files.rs); qui si dice quali file ci
/// sono, si tolgono quelli che indica e si riferisce ciò che non riesce.
/// Non parte se l'archivio non si è aperto, con i dati di prova, con un archivio scelto a mano o durante uno scambio.
@MainActor
final class FileKeeper: ObservableObject {
    static let shared = FileKeeper()
    /// File che il nucleo non fa togliere da soli: si dicono in «Importa ed esporta».
    @Published private(set) var held: (why: String, count: Int, files: [LooseFile])?
    private var last = Date.distantPast
    private var pending: Task<Void, Never>?

    /// All'avvio e dopo uno scambio, non più di una volta all'ora. Aspetta che lo scambio sia finito.
    func start(_ core: CoreStore) {
        guard pending == nil, Date().timeIntervalSince(last) > 3600, MoreData.filesRoot(core) != nil else { return }
        pending = Task { [weak self] in
            for _ in 0..<24 {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if self?.check(core) == true { break }
            }
            self?.pending = nil
        }
    }

    /// Confronta e toglie. Falso se adesso non si può. `asked`: i file senza voce che la persona ha visto e confermato di togliere.
    /// `root` lo passa solo il collaudo: con un archivio di prova `filesRoot` è vuoto e non si tocca nessun file.
    @discardableResult
    func check(_ core: CoreStore, root: URL? = nil, asked: [LooseFile] = []) -> Bool {
        guard core.openError == nil, SyncModel.shared.idle, let root = root ?? MoreData.filesRoot(core) else { return false }
        let here = Dictionary(DataFiles.attachments(in: root).map { (DataFiles.path($0), $0.url) }, uniquingKeysWith: { a, _ in a })
        guard let r = try? core.call(asked.isEmpty ? "files.check" : "files.ask", ["present": here.keys.sorted(), "files": asked.map(\.path)]) else { return false }
        last = Date()
        let go = r["remove"].array.map(\.str) + DataFiles.uncopied(r["unless_copied"].array.map(\.str), in: root)
        let stuck = go.compactMap { here[$0] }.filter { !DataFiles.remove($0) }
        if !stuck.isEmpty { Self.tell(core) }
        held = r["held"].isNull ? nil : (r["held"]["why"].str, r["held"]["count"].int ?? 0, r["held"]["files"].array.compactMap { p in here[p.str].map { LooseFile(path: p.str, url: $0) } })
        return true
    }

    /// La persona ha appena tolto una voce o il suo file: il nucleo l'ha segnato, e si toglie solo se nessun'altra voce lo usa.
    /// Durante uno scambio non si può guardare: si riprova fra poco.
    func released(_ core: CoreStore) {
        if !check(core, root: LooseFiles.trialRoot) { last = .distantPast; start(core) }
    }

    /// Toglie subito un file che non serve a nessuno: una copia mai salvata, o uno che il nucleo ha già detto libero (cestino).
    /// Se non riesce lo dice, e il nucleo lo ricorda per il prossimo avvio.
    nonisolated static func remove(_ url: URL) {
        if !DataFiles.remove(url) { Task { @MainActor in tell(.shared) } }
    }
    private static func tell(_ core: CoreStore) {
        core.failure = CoreFailure(code: "files", message: L10n.s("Una foto o un documento eliminato è ancora sul disco: non riesco a toglierlo. Riprovo al prossimo avvio."))
    }
}

/// Un file senza una voce: il nome sul disco è un codice, quindi si dice che cos'è, di quando e quanto pesa.
struct LooseFile: Identifiable, Equatable {
    let path: String, url: URL
    var id: String { path }
    var title: String {
        path.hasPrefix("Foto/") ? L10n.s("Una foto") : path.hasPrefix(DataFiles.personal[1]) && !CraftStore.noHealth ? L10n.s("Documento di Salute") : L10n.s("Documento")
    }
    var detail: String {
        let v = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
        return [v?.creationDate.map(L10n.date), v?.fileSize.map(MoreFmt.bytes)].compactMap { $0 }.joined(separator: " · ")
    }
    /// Gli altri tipi si esportano soltanto: aperti col loro programma potrebbero partire.
    var opens: Bool { DataFiles.viewable(url) || DataFiles.isText(url) }
}

/// I file senza una voce: si aprono, si esportano, e si tolgono solo con una conferma. Non si vede se non ce ne sono.
struct LooseFiles: View {
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var keeper = FileKeeper.shared
    @State private var asking: [LooseFile] = []
    @State private var all = false
    @State private var preview: URL?

    var body: some View {
        if let h = keeper.held {
            let shown = all ? h.files : Array(h.files.prefix(5))
            VStack(alignment: .leading, spacing: 10) {
                #if os(macOS)
                Text(verbatim: text(h)).deskType(.note).fixedSize(horizontal: false, vertical: true)
                ForEach(shown) { f in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: f.title).deskType(.body, .medium)
                            Text(verbatim: f.detail).deskType(.note).foregroundStyle(.secondary)
                        }.accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        if f.opens { Button("Apri") { NSWorkspace.shared.open(f.url) }.accessibilityLabel(Text(verbatim: L10n.s("Apri") + ", " + f.title + ", " + f.detail)) }
                        Button("Esporta…") { export(f) }.accessibilityLabel(Text(verbatim: L10n.s("Esporta…") + ", " + f.title + ", " + f.detail))
                        Button("Elimina…", role: .destructive) { asking = [f] }.accessibilityLabel(Text(verbatim: L10n.s("Elimina…") + ", " + f.title + ", " + f.detail))
                    }
                }
                // Si eliminano insieme solo i file che si vedono: con l'elenco chiuso prima si apre.
                if shown.count < h.files.count { Button("Mostra tutti: \(h.files.count)") { all = true }.buttonStyle(.deskLink) }
                if h.files.count > 1, shown.count == h.files.count { Button("Elimina tutti e \(h.files.count) i file", role: .destructive) { asking = h.files } }
                #else
                MoreNote(text: text(h))
                if !shown.isEmpty {
                    MoreCard(spacing: 0) {
                        ForEach(shown) { f in
                            Menu {
                                if f.opens { Button { preview = f.url } label: { Label("Apri", systemImage: "eye") } }
                                Button { HealthSharing.present([f.url]) { _, _ in } } label: { Label("Esporta", systemImage: "square.and.arrow.up") }
                                Button(role: .destructive) { asking = [f] } label: { Label("Elimina…", systemImage: "trash") }
                            } label: {
                                MoreRowLabel(icon: "doc", title: f.title, detail: f.detail, chevron: true).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(Text(verbatim: f.title + ", " + f.detail))
                        }
                    }
                }
                if shown.count < h.files.count { MoreButton(title: String(localized: "Mostra tutti: \(h.files.count)"), style: .text) { all = true } }
                if h.files.count > 1, shown.count == h.files.count { MoreButton(title: String(localized: "Elimina tutti e \(h.files.count) i file"), style: .dangerGhost) { asking = h.files } }
                #endif
            }
            .quickLookPreview($preview)
            .confirmationDialog(asking.count == 1 ? "Eliminare questo file?" : "Eliminare tutti e \(asking.count) i file?", isPresented: Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = [] } }), titleVisibility: .visible, presenting: asking) { list in
                Button(list.count == 1 ? L10n.s("Elimina") : String(localized: "Elimina tutti e \(list.count) i file"), role: .destructive) { keeper.check(core, root: Self.trialRoot, asked: list) }
                Button("Annulla", role: .cancel) {}
            } message: { _ in Text("Si toglie da questo dispositivo e non si può annullare. Ciò che serve a una copia dei dati resta finché c'è la copia.") }
        }
    }
    /// Solo il collaudo: la cartella di prova da usare al posto di quella dell'archivio.
    static var trialRoot: URL?

    #if os(macOS)
    private func export(_ f: LooseFile) {
        let p = NSSavePanel(); p.nameFieldStringValue = f.url.lastPathComponent
        guard p.runModal() == .OK, let to = p.url else { return }
        do { try Data(contentsOf: f.url).write(to: to, options: .atomic) } catch { core.failure = CoreFailure(code: "files", message: error.localizedDescription) }
    }
    #endif

    private func text(_ h: (why: String, count: Int, files: [LooseFile])) -> String {
        h.why == "damaged"
            ? L10n.s("L'archivio non supera il controllo: finché è così WellCraft non toglie nessun file dal disco.")
            : String(localized: "Accanto all'archivio ci sono file che nessuna voce usa: \(h.count). WellCraft non li toglie da solo, perché potrebbero servirti.")
    }
}

/// L'avviso prima di condividere un'immagine che non si riesce a ripulire. Sta qui e non in HealthSystem.swift perché serve anche alla
/// versione pubblica: i testi usati solo dai file «Health…» là si tolgono dal catalogo (scripts/chiavi-solo-salute.py).
extension HealthSharing {
    static var warning: (title: String, text: String, go: String) {
        (L10n.s("Questa immagine contiene dati che non riesco a togliere"),
         L10n.s("Possono dire dove e quando è stata scattata, e con quale telefono. Se la condividi, chi la riceve può leggerli."),
         L10n.s("Condividi lo stesso"))
    }
}
