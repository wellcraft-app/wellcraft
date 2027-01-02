import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

// Impostazioni · Dati e archivio, prova del carico, attrezzi della palestra. Stessi comandi del telefono:
// `settings.storage`, `settings.export.csv`, `settings.import.csv_*`, `system.export_all/import_all`, `training.plates`, `training.gym.*`.

@MainActor private var areaTitles: [String: String] { MoreData.areaTitles }

private func stamp() -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmm"; return f.string(from: Date()) }
private func bytes(_ n: Int) -> String { n == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

#if os(macOS)
/// Apre una foto o un documento. Un file di altro tipo (arrivato prima di questo controllo) si mostra soltanto nel Finder.
@MainActor func macOpen(_ file: URL) {
    if DataFiles.viewable(file) { NSWorkspace.shared.open(file) } else { NSWorkspace.shared.activateFileViewerSelecting([file]) }
}

/// Scrive un file scelto dalla persona con il pannello di salvataggio. Restituisce l'indirizzo se salvato.
@MainActor func macSave(_ data: Data, name: String, type: UTType) -> URL? {
    let p = NSSavePanel(); p.nameFieldStringValue = name; p.allowedContentTypes = [type]
    guard p.runModal() == .OK, let url = p.url else { return nil }
    return (try? data.write(to: url)) != nil ? url : nil
}
#endif

struct MacDataCard: View {
    /// Nel riquadro aperto il titolo c'è già.
    var bare = false
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var message: String?
    @State private var csvPreview: (text: String, name: String, r: J)?
    @State private var archive: (obj: [String: Any], name: String, rows: Int, folder: URL?)?
    @State private var confirmUndo = false
    /// L'importazione che si sta confermando: se intanto ne arriva un'altra, il nucleo si ferma.
    @State private var undoId: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let st = core.get("settings.storage")
        let areas = st["areas"].array
        let last = core.get("settings.import.last")
        MacCard(title: bare ? nil : "Dati e archivio", icon: bare ? nil : "externaldrive", area: .today) {
            Text("\(bytes(st["total_bytes"].int ?? 0)) di dati sul Mac").deskType(.body, .medium)
            ForEach(areas.filter { ($0["rows"].int ?? 0) > 0 }) { a in
                HStack { Text(L10n.s(areaTitles[a["area"].str] ?? a["area"].str)).deskType(.note).foregroundStyle(t.sub); Spacer()
                    Text(bytes(a["bytes"].int ?? 0)).deskType(.note).monospacedDigit() }
            }
            Divider()
            HStack {
                Button("Esporta tutto…") { exportAll() }.help("Tutti i dati; con foto o documenti, una cartella")
                Menu("Esporta un'area (.csv)") {
                    ForEach(areas.filter { ($0["rows"].int ?? 0) > 0 }) { a in
                        Section(L10n.s(areaTitles[a["area"].str] ?? a["area"].str)) {
                            ForEach(a["tables"].array.filter { ($0["rows"].int ?? 0) > 0 }) { tb in
                                Button("\(tb["name"].str) · \(tb["rows"].int ?? 0) righe") { exportCSV(tb["name"].str) }
                            }
                        }
                    }
                }.frame(width: 200)
            }
            HStack {
                Button("Importa da un file…") { importFile() }.help("File .json esportato da WellCraft, oppure .csv di sedute")
                if !last.isNull { Button("Annulla l'ultima importazione") { undoId = last["id"].string; confirmUndo = true } }
            }
            Color.clear.frame(height: 0).deskBelow(isPresented: Binding(get: { csvPreview != nil }, set: { if !$0 { csvPreview = nil } }), title: "Importa") { csvSheet }
            if let message { Text(L10n.s(message)).deskType(.note).foregroundStyle(t.sub) }
            LooseFiles()
            Text("Prima di ogni importazione si salva una copia dei dati attuali accanto all'archivio.").deskType(.note).foregroundStyle(t.sub)
        }
        .onAppear { FileKeeper.shared.check(core, root: LooseFiles.trialRoot) } // anche subito dopo un'importazione
        .confirmationDialog("Annullare l'ultima importazione?", isPresented: $confirmUndo) {
            Button("Annulla l'importazione", role: .destructive) { if let r = core.perform("settings.import.undo", undoId.map { ["id": $0] } ?? [:]) { message = MoreData.undone(r) } }
        } message: { Text("Le serie importate dal file vengono tolte. Quelle che hai aggiunto o cambiato tu restano.") }
        // Sostituisce tutto: resta una finestra, come le altre conferme senza ritorno.
        .sheet(isPresented: Binding(get: { archive != nil }, set: { if !$0 { archive = nil } })) { archiveSheet }
    }

    private func exportAll() {
        guard let dump = core.perform("system.export_all") else { return }
        var obj = dump.dict; obj["exported_at"] = ISO8601DateFormatter().string(from: Date()); obj["app"] = "WellCraft"
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return }
        if MoreData.attachmentCount(core) > 0, let root = MoreData.filesRoot(core) {
#if os(macOS)
            let p = NSSavePanel(); p.nameFieldStringValue = "wellcraft-\(stamp())"; p.allowedContentTypes = [.folder]
            guard p.runModal() == .OK, let url = p.url else { return }
#endif
#if os(iOS)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("wellcraft-\(stamp())", isDirectory: true)
#endif
            do {
                let (wrapper, missing) = try DataFiles.package(dump: data, root: root, only: MoreData.ownedFiles(core)), lacking = MoreData.lacking(missing, in: data)
                try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
#if os(macOS)
                message = String(localized: "Dati, foto e documenti esportati in \(url.lastPathComponent).") + (lacking.isEmpty ? "" : " " + lacking)
#else
                if !lacking.isEmpty { message = lacking }
                HealthSharing.present([url]) { _, _ in try? FileManager.default.removeItem(at: url) }
#endif
            } catch { message = String(localized: "L'esportazione non è riuscita: \(error.localizedDescription)") }
            return
        }
        // Nessun file da mettere accanto ai dati: se i dati ne nominano, si dice quali restano fuori. Se non si sa, non si esporta.
        let lacking: String
        do { lacking = MoreData.lacking(try MoreData.ownedFiles(core), in: data) } catch { message = String(localized: "L'esportazione non è riuscita: \(error.localizedDescription)"); return }
        if let url = macSave(data, name: "wellcraft-\(stamp()).json", type: .json) {
            message = String(localized: "Esportato in \(url.lastPathComponent).") + (lacking.isEmpty ? "" : " " + lacking)
        }
    }
    private func exportCSV(_ table: String) {
        guard let r = core.perform("settings.export.csv", ["table": table]) else { return }
        if let url = macSave(Data(("\u{feff}" + r["csv"].str).utf8), name: "wellcraft-\(table)-\(stamp()).csv", type: .commaSeparatedText) { message = String(localized: "Tabella \(table) esportata in \(url.lastPathComponent).") }
    }
    private func importFile() {
#if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = [.json, .commaSeparatedText, .plainText, .folder]; p.allowsMultipleSelection = false; p.canChooseDirectories = true
        guard p.runModal() == .OK, let url = p.url else { return }
        read(url)
#else
        PhoneFiles.pick([.json, .commaSeparatedText, .plainText, .folder]) { if let u = $0.first { read(u) } }
#endif
    }
    private func read(_ url: URL) {
        let folder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? url : nil
        guard let data = try? Data(contentsOf: folder?.appendingPathComponent(DataFiles.dumpName) ?? url) else {
            message = folder == nil ? L10n.s("Non riesco a leggere il file.") : String(localized: "Nella cartella manca \(DataFiles.dumpName): non è un'esportazione di WellCraft."); return
        }
        let head = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        if head.hasPrefix("{") {
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], obj["format"] as? String == "wellcraft", let tables = obj["tables"] as? [String: Any] else {
                message = "Il file non è un'esportazione di WellCraft. Non è stato salvato nulla."; return
            }
            if let v = obj["version"] as? Int, v > 1 { message = "Il file viene da una versione più recente di WellCraft. Non è stato salvato nulla."; return }
            archive = (obj, url.lastPathComponent, tables.values.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) }, folder)
        } else {
            let text = String(decoding: data, as: UTF8.self)
            if let r = core.perform("settings.import.csv_preview", ["csv": text]) { DeskUnfold.shared.leave { csvPreview = (text, url.lastPathComponent, r) } }
        }
    }
    /// Copia dei dati attuali accanto all'archivio, prima di sostituirli o aggiungere.
    /// Se la copia non riesce, non si importa nulla.
    private func safetyCopy() -> Bool {
        let failed = "La copia dei dati attuali non è riuscita: non è stato importato nulla."
        guard let dump = core.perform("system.export_all"), let data = try? JSONSerialization.data(withJSONObject: dump.dict) else { message = failed; return false }
        let dir = core.databaseURL.deletingLastPathComponent().appendingPathComponent("Copie", isDirectory: true)
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(String(localized: "prima-dell-importazione-\(f.string(from: Date())).json")), options: .atomic)
            return true
        } catch { message = failed; return false }
    }

    private var csvSheet: some View {
        let p = csvPreview
        return VStack(alignment: .leading, spacing: 12) {
            Text("Importa sedute da \(p?.name ?? "")").deskType(.head, .semibold)
            Text("\(p?.r["sets"].int ?? 0) serie valide in \(p?.r["sessions"].int ?? 0) sedute (\(p?.r["rows"].int ?? 0) righe).").deskType(.note).monospacedDigit()
            let bad = p?.r["bad"].array ?? []
            if !bad.isEmpty {
                Text("\(bad.count) righe non valide, saltate:").deskType(.note, .semibold)
                ScrollView { VStack(alignment: .leading, spacing: 3) { ForEach(Array(bad.prefix(30).enumerated()), id: \.offset) { _, b in
                    Text("Riga \(b["line"].int ?? 0) · \(L10n.s(b["exercise"].str)): \(L10n.core(b["reason"].str))").deskType(.note) } } }.frame(maxHeight: 140)
            }
            HStack { Spacer()
                Button("Annulla") { csvPreview = nil }.deskCancel()
                Button("Importa") {
                    guard safetyCopy() else { csvPreview = nil; return }
                    if let r = core.perform("settings.import.csv_apply", ["csv": p?.text ?? ""]) { message = String(localized: "Importate \(r["sets"].int ?? 0) serie in \(r["sessions"].int ?? 0) sedute.") }
                    csvPreview = nil
                }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled((p?.r["sets"].int ?? 0) == 0)
            }
        }.deskSheet(width: 480, pad: 20)
    }

    private var archiveSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Importare \(archive?.name ?? "")?").deskType(.head, .semibold)
            Text("\(archive?.rows ?? 0) righe. I dati attuali vengono sostituiti da quelli del file. Una copia dei dati attuali resta accanto all'archivio. Se questo Mac è collegato ad altri dispositivi, la sostituzione arriva anche lì.").deskType(.note)
            HStack { Spacer()
                Button("Annulla") { archive = nil }.keyboardShortcut(.cancelAction)
                Button("Sostituisci i miei dati", role: .destructive) {
                    guard let obj = archive?.obj else { return }
                    do { message = MoreData.imported(try MoreData.importAll(core, obj, from: archive?.folder), folder: archive?.folder != nil) }
                    catch { archive = nil; message = (error as? CoreFailure)?.message ?? L10n.s("La copia dei dati attuali non è riuscita: non è stato importato nulla."); return }
                    archive = nil
                }
            }
        }.padding(20).frame(width: 460)
    }
}

/// Calcolo dei dischi per lato: il nucleo (`training.plates`) fa il calcolo, qui si scrive il peso totale.
struct MacPlatesTry: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var total = 60.0
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let bar = Double(core.setting("training.bar_kg").replacingOccurrences(of: ",", with: ".")) ?? 20
        let avail = core.setting("training.plates").split(whereSeparator: { ",; ".contains($0) }).compactMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        var args: [String: Any] = ["total": total, "bar": bar]
        if !avail.isEmpty { args["available"] = avail }
        let r = total > bar ? core.get("training.plates", args) : J(nil)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Quali dischi mettere").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
            HStack { Text("Carico totale").deskType(.body); Spacer()
                TextField("", value: $total, format: .number).accessibilityLabel("Carico totale").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing); Text("kg").foregroundStyle(t.sub) }
            if r.isNull { Text("Il carico deve superare il peso del bilanciere.").deskType(.note).foregroundStyle(t.sub) }
            else {
                let per = r["per_side"].array.compactMap { $0.double }
                Text(L10n.s(per.isEmpty ? L10n.s("Solo il bilanciere.") : L10n.s("Per lato: ") + per.map { MacFmt.number($0, 2) }.joined(separator: " + ") + " kg")).deskType(.head, .semibold).monospacedDigit()
                if let rem = r["remainder"].double, rem > 0.001 { Text("Restano \(MacFmt.number(rem, 2)) kg non coperti dai dischi.").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            }
        }
    }
}

/// Attrezzatura della palestra: interruttori per attrezzo (`training.gym.list/set`). Filtra la libreria e la generazione dei programmi.
struct MacGymGear: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let gear = core.get("training.gym.list").array
        VStack(alignment: .leading, spacing: 12) {
            Text("La tua palestra").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
            Text("Spegni gli attrezzi che non hai: la libreria e la creazione delle schede li escludono.").deskType(.note).foregroundStyle(t.sub)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(gear) { g in
                    Toggle(gearName(g["name"].str), isOn: Binding(get: { g["available"].bool }, set: { core.perform("training.gym.set", ["name": g["name"].str, "available": $0]) })).toggleStyle(DeskCheck()).deskType(.body)
                }
            }
        }
    }
}
