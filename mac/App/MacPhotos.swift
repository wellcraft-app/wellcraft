import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import UniformTypeIdentifiers

// Foto dei progressi: file accanto all'archivio (cartella Foto), nel nucleo solo la data e il percorso relativo.
// Comandi: `training.photos.list/add/delete`.

struct MacPhotosStrip: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var shown: J?

    private var folder: URL {
        let d = core.databaseURL.deletingLastPathComponent().appendingPathComponent("Foto", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func file(_ rel: String) -> URL { folder.appendingPathComponent(DataFiles.safePhoto(rel) ?? "assente") }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let photos = core.get("training.photos.list").array
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Foto dei progressi").deskType(.body, .semibold)
                Text("\(photos.count)").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                Spacer()
                Button { add() } label: { Label("Aggiungi una foto…", systemImage: "photo.badge.plus") }
            }
            if photos.isEmpty { Text("Nessuna foto. Restano su questo Mac, accanto all'archivio.").deskType(.note).foregroundStyle(t.sub) }
            else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(photos) { p in
                            VStack(spacing: 3) {
                                Button { DeskUnfold.shared.leave { shown = p } } label: {
                                    Group {
                                        if let img = DeskPhoto.read(file(p["path"].str)) { img.resizable().scaledToFill() }
                                        else { Image(systemName: "photo").foregroundStyle(t.sub) }
                                    }.frame(width: 84, height: 104).background(t.surface).clipShape(RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain).accessibilityLabel("Foto del \(MacFmt.date(p["date"].str))")
                                Text(L10n.s(MacFmt.date(p["date"].str))).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
        .deskBelow(item: $shown, title: "Foto dei progressi") { p in
            VStack(spacing: 12) {
                if let img = DeskPhoto.read(file(p["path"].str)) { img.resizable().scaledToFit().frame(maxWidth: 520, maxHeight: 520) }
                Text(L10n.s(MacFmt.longDate(p["date"].str))).deskType(.body)
                HStack {
                    Button("Elimina", role: .destructive) {
                        // Il file va via con la voce, quando «Annulla» non è più possibile.
                        if UndoCenter.shared.remove(core, "training.photos.delete", ["id": p["id"].int ?? 0], name: String(localized: "Foto del \(MacFmt.date(p["date"].str))")) { shown = nil }
                    }
                    Spacer()
                    Button("Apri con Anteprima") { macOpen(file(p["path"].str)) }
                    Button("Chiudi") { shown = nil }
                }
            }.frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func add() {
        #if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let u = p.url { keep(u) }
        #else
        PhoneFiles.pick([.image]) { if let u = $0.first { keep(u) } }
        #endif
    }
    private func keep(_ src: URL) {
        let name = UUID().uuidString + "." + (src.pathExtension.isEmpty ? "jpg" : src.pathExtension.lowercased())
        do { try FileManager.default.copyItem(at: src, to: folder.appendingPathComponent(name)) } catch { core.failure = CoreFailure(code: "files", message: String(localized: "La foto non si può leggere: \(error.localizedDescription)")); return }
        ImageClean.clean(fileAt: folder.appendingPathComponent(name))
        if core.perform("training.photos.add", ["date": core.today, "path": "Foto/" + name]) == nil { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}
