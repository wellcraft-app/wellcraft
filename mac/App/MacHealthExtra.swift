#if os(macOS) || !WC_STORE
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import PDFKit

// Salute · allegati e condivisioni dei documenti, preparazione della visita. Comandi: `health.documents.get/save`,
// `health.shares.add/revoke/revoke_all`, `health.appointments.get`, `health.prep.add/toggle/delete`.
// Il nucleo salva solo il nome relativo del file; i file stanno accanto all'archivio, in Salute/Documenti.

enum MacHealthFiles {
    @MainActor static var directory: URL {
        let d = CoreStore.shared.databaseURL.deletingLastPathComponent().appendingPathComponent("Salute", isDirectory: true).appendingPathComponent("Documenti", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func type(_ ext: String) -> String? {
        let e = ext.lowercased()
        if e == "pdf" { return "pdf" }
        return ["png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "webp"].contains(e) ? "image" : nil
    }
    @MainActor static func url(_ name: String?) -> URL? {
        guard let name = DataFiles.safeName(name) else { return nil }
        let u = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
}

struct MacDocumentPanel: View {
    let id: Int?
    /// Apre il modulo del documento: il file si sceglie, si cambia e si toglie lì.
    let edit: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var recipient = ""
    @State private var channel = "Email"

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id {
            let d = core.get("health.documents.get", ["id": id])
            let file = MacHealthFiles.url(d["file_path"].string)
            let shares = d["shares"].array
            let active = shares.filter { $0["revoked_at"].isNull }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.s(d["title"].str)).deskType(.big, .semibold)
                        Text([L10n.kind(d["kind"].str), MacFmt.date(d["date"].str), d["facility"].str].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub)
                        Text(L10n.s([d["tags"].str.isEmpty ? "" : L10n.s("Etichette: ") + d["tags"].str, (d["shared"].int ?? 0) > 0 ? L10n.s("Condiviso") : L10n.s("Solo tuo")].filter { !$0.isEmpty }.joined(separator: " · "))).deskType(.note).foregroundStyle(t.sub)
                    }
                    MacCard(title: "File allegato", icon: "paperclip", area: .health) {
                        if let file {
                            if d["file_type"].str == "pdf", let doc = PDFDocument(url: file), let img = doc.page(at: 0)?.thumbnail(of: CGSize(width: 440, height: 520), for: .mediaBox) {
                                DeskPhoto.image(img).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 8))
                            } else if let img = DeskPhoto.read(file) {
                                img.resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            DeskLinks { Button("Apri") { macOpen(file) }; DeskReveal(file: file)
                                Button("Cambia file…", action: edit) }
                        } else {
                            Text(L10n.s(d["file_path"].str.isEmpty ? "Nessun file allegato." : L10n.s(DeskTouch.least > 0 ? "Il file non si trova su questo telefono (forse è sul computer)." : "Il file non si trova su questo Mac (forse è sul telefono)."))).deskType(.body).foregroundStyle(t.sub)
                            Button("Allega un PDF o un'immagine…", action: edit)
                        }
                    }
                    MacCard(title: "Condivisioni", icon: "square.and.arrow.up", area: .health) {
                        if shares.isEmpty { Text("Mai condiviso.").deskType(.body).foregroundStyle(t.sub) }
                        ForEach(shares) { s in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(HealthConsentText.recipient(s["recipient"].str)) · \(s["channel"].str)").deskType(.body)
                                    Text(L10n.s(s["revoked_at"].isNull ? String(localized: "dal \(MacFmt.date(s["at"].str))") + (s["expires"].str.isEmpty ? "" : String(localized: " · fino al \(MacFmt.date(s["expires"].str))")) : String(localized: "revocata il \(MacFmt.date(s["revoked_at"].str))")))
                                        .deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                                }
                                Spacer()
                                if s["revoked_at"].isNull { Button("Revoca") { core.perform("health.shares.revoke", ["id": s["id"].int ?? 0]) }.buttonStyle(.deskIcon) }
                            }
                        }
                        if active.count > 1 { Button("Revoca tutte (\(active.count))", role: .destructive) { core.perform("health.shares.revoke_all", ["document_id": id]) } }
                        Divider()
                        DeskSide {
                            TextField("A chi", text: $recipient).accessibilityLabel("A chi").textFieldStyle(DeskFieldStyle())
                            DeskPick { Picker("Mezzo", selection: $channel) { ForEach(["Email", "Messaggio", "Di persona", "Portale", "Altro"], id: \.self) { Text(L10n.kind($0)) } } }
                            Button("Registra") { if core.perform("health.shares.add", ["document_id": id, "recipient": recipient, "channel": channel]) != nil { recipient = "" } }
                                .disabled(recipient.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        Text("Qui si registra a chi hai dato il documento: il file non parte da WellCraft.").deskType(.note).foregroundStyle(t.sub)
                    }
                }.padding(16)
            }.background(MacStyle.window)
        } else {
            MacEmptyState(icon: "doc.text", title: "Scegli un documento", text: "File allegato e condivisioni compaiono qui.")
        }
    }
}
#endif
