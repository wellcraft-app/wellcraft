#if os(macOS)
import SwiftUI

// Modalità professionista (M2): pezzi comuni di Clienti, Da validare e Agenda. Comandi `pro.*` del nucleo.
// I dati dei clienti e le note private restano su questo Mac: non entrano nella sincronizzazione né nell'MCP.
// Qui non si interpreta nessun valore: i piani sono testo scritto da una persona o dalla sua IA.

enum MacPro {
    private static let iso: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; return f }()
    private static let isoShort: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"; return f }()

    static func parse(_ s: String) -> Date? { iso.date(from: String(s.prefix(19))) ?? isoShort.date(from: String(s.prefix(16))) }
    static func format(_ d: Date) -> String { iso.string(from: d) }

    /// Con `--demo` (archivio temporaneo per prove e catture) carica i clienti INVENTATI, una volta sola.
    @MainActor static func ensureDemo(_ core: CoreStore) {
        guard CraftLaunch.args.contains("--demo"), core.get("pro.clients.list")["clients"].array.isEmpty else { return }
        if (try? core.call("pro.demo.load")) != nil { core.refresh() }
    }

    static func kind(_ k: String) -> String {
        switch k { case "training": return "Allenamento"; case "nutrition": return "Alimentazione"; default: return "Altro" }
    }
    static func when(_ iso: String) -> String { MacFmt.date(iso) }
    static func whenLong(_ iso: String) -> String { "\(MacFmt.longDate(iso)), \(MacFmt.time(iso))" }
}

/// Segno di stato: icona e parola, mai solo il colore.
struct MacProBadge: View {
    let text: String
    var icon: String? = nil
    var tint: Color = .secondary
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).deskType(.axis, .semibold).accessibilityHidden(true) }
            Text(L10n.s(text)).deskType(.note, .medium)
        }
        .padding(.horizontal, 9).padding(.vertical, 3)
        .foregroundStyle(tint).background(tint.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    static func review(_ r: String) -> MacProBadge {
        switch r {
        case "approved": return .init(text: "Approvato", icon: "checkmark.seal.fill", tint: Color(nsColor: .systemGreen))
        case "corrected": return .init(text: "Corretto", icon: "pencil.circle.fill", tint: Color(nsColor: .systemBlue))
        case "rejected": return .init(text: "Non approvato", icon: "xmark.circle.fill", tint: Color(nsColor: .systemRed))
        default: return .init(text: "Da validare", icon: "clock.fill", tint: Color(nsColor: .systemOrange))
        }
    }
    static var invented: MacProBadge { .init(text: "Caso inventato", icon: "theatermasks.fill", tint: Color(nsColor: .secondaryLabelColor)) }
}

/// Foglio di modifica con le stesse regole di forma delle altre pagine: titolo, Annulla, Salva.
struct MacProSheet<Content: View>: View {
    let title: String
    let canSave: Bool
    var saveTitle = "Salva"
    let save: () -> Void
    let cancel: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(title)).deskType(.big, .semibold)
            DeskForm { content }
            HStack { Spacer(); Button("Annulla", action: cancel); Button(L10n.s(saveTitle), action: save).buttonStyle(.deskPrimary).disabled(!canSave) }
        }.padding(24).frame(width: 480).deskSheet()
    }
}

/// Nome di chi valida: compare nella riga «Visto da …» che legge il cliente.
struct MacProProfileBar: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var editing = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let p = core.get("pro.profile.get")["profile"]
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle").deskType(.body).foregroundStyle(t.sub).accessibilityHidden(true)
            if p.isNull || editing {
                Text(L10n.s(p.isNull ? L10n.s("Scrivi il tuo nome: comparirà accanto a «Visto da» quando validi un piano.") : L10n.s("Il tuo nome:"))).deskType(.note).foregroundStyle(t.sub)
                TextField("Nome e cognome", text: $name).accessibilityLabel("Nome e cognome").textFieldStyle(DeskFieldStyle()).frame(maxWidth: 220).onSubmit(save)
                Button("Salva", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                if editing { Button("Annulla") { editing = false } }
            } else {
                Text("Validi come \(p["name"].str)").deskType(.note).foregroundStyle(t.sub)
                Button("Cambia") { name = p["name"].str; editing = true }.buttonStyle(.deskLink).deskType(.note)
            }
            Spacer()
            Label("I dati dei clienti restano su questo Mac", systemImage: "lock").deskType(.note).foregroundStyle(t.sub)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(t.surface, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16).padding(.bottom, 10)
        .onAppear { MacPro.ensureDemo(core) }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        if core.perform("pro.profile.set", ["name": n]) != nil { editing = false }
    }
}
#endif
