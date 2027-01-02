import SwiftUI

// «Hai un suggerimento?»: si scrive nell'app, poi «Inviacelo via mail» apre l'email già compilata.
// La invia la persona dalla sua posta: l'app non manda nulla da sola e aggiunge solo destinatario, oggetto e ciò che è nel modulo.

enum MoreSuggestion: String, CaseIterable {
    case idea, problem, question
    var title: String {
        switch self {
        case .idea: return L10n.s("Idea")
        case .problem: return L10n.s("Problema")
        case .question: return L10n.s("Domanda")
        }
    }
    /// Il testo intero passa nell'indirizzo: ogni segno che non sia una lettera o una cifra si codifica, a capo compresi.
    func mail(_ text: String) -> URL? {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: "\r\n")
        guard let s = "WellCraft: \(title)".addingPercentEncoding(withAllowedCharacters: safe),
              let b = body.addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
        return URL(string: "mailto:\(CraftLinks.contact)?subject=\(s)&body=\(b)")
    }
}

#if os(iOS)
/// L'invito principale di Impostazioni sul telefono: un riquadro pieno, sopra tutti gli altri.
struct MoreSuggestionCard: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var open = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), shape = RoundedRectangle(cornerRadius: DeskTileMetrics.radius)
        Button { open = true } label: {
            HStack(spacing: 14) {
                CraftIcon(name: "pencil", size: 22).frame(width: 44, height: 44).background(t.onAction.opacity(0.16), in: RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hai un suggerimento?").deskType(.big, .semibold).tracking(-0.4)
                    Text("Un’idea, un problema, una domanda").deskType(.body)
                }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                CraftIcon(name: "chev", size: 16).accessibilityHidden(true)
            }.foregroundStyle(t.onAction).padding(.horizontal, DeskTileMetrics.side).padding(.vertical, 18)
                .background(t.accent(.today), in: shape).contentShape(shape)
        }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            // Come la bacheca sotto: oltre, su una colonna le parole si spezzano.
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .sheet(isPresented: $open) { MoreSuggestionForm { open = false }.environmentObject(core).environmentObject(router) }
    }
}
#endif

/// La riga in Impostazioni (Desk): apre il modulo.
struct MoreSuggestionRow: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var open = false
    var body: some View {
        MoreRow(icon: "pencil", title: "Hai un suggerimento?", detail: "Un’idea, un problema, una domanda", dense: true) { open = true }
            .sheet(isPresented: $open) {
                #if os(macOS)
                DeskPhone { MoreSuggestionForm { open = false } }.environmentObject(core).environmentObject(router).frame(width: 480, height: 560)
                #else
                MoreSuggestionForm { open = false }.environmentObject(core).environmentObject(router)
                #endif
            }
    }
}

struct MoreSuggestionForm: View {
    var close: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var scheme
    @State private var kind = MoreSuggestion.idea
    @State private var text = ""
    /// `true`: l'email si è aperta. `false`: su questo dispositivo la posta non si apre.
    @State private var opened: Bool?
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let t = MoreStyle(scheme).t
        MorePage(title: "Hai un suggerimento?", kind: .modal, onBack: close) {
            MoreSegments(options: MoreSuggestion.allCases.map { ($0, $0.title) }, selection: $kind)
            MoreCard(pad: true, spacing: 0) {
                TextField(L10n.s("Che cosa miglioreresti?"), text: $text, axis: .vertical).lineLimit(6...14)
                    .textFieldStyle(.plain).todayFont(17).tint(t.ink).accessibilityLabel("Il tuo suggerimento")
            }
            MoreNote(text: "Si apre un’email con questo testo: la controlli e la invii tu. Non scrivere dati sulla tua salute.")
            if opened == true { MoreNote(text: "Email pronta nella tua app di posta: manca solo l’invio.") }
            if opened == false {
                MoreWarn(lead: "Non si apre la posta. ", strong: String(localized: "Scrivi a \(CraftLinks.contact)"), tail: ".")
                MoreButton(title: "Copia il testo", style: .ghost) { copy() }
            }
        } foot: {
            MoreButton(title: "Inviacelo via mail", style: empty ? .off : .primary) {
                guard let u = kind.mail(text) else { return }
                openURL(u) { opened = $0 }
            }.disabled(empty)
        }.leaveAsks(opened == true ? "" : text)
    }

    private func copy() {
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
