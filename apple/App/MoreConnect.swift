import SwiftUI

// «Aggiungi WellCraft alla tua IA»: un tocco apre l'app giusta, con l'indirizzo già compilato o già copiato.
// L'indirizzo pubblico del server MCP si passa alla compilazione (`WC_CONNECTOR_HOST`, vedi Info.plist): non sta nel repository.
// Cosa permette ogni app (verificato il 10-12-2026):
//   Claude   link ufficiale che apre il modulo già compilato; resta una conferma.
//   ChatGPT  nessun link compilato: si copia l'indirizzo e si apre la pagina dei plugin.
//   Muse     niente modulo: si chiede in chat, quindi si copia la richiesta pronta.
//   Gemini   solo account personali negli Stati Uniti e in inglese, dal sito.

enum MoreConnector: String, CaseIterable, Identifiable {
    case claude, muse, chatgpt, gemini
    var id: String { rawValue }

    static var url: String? {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "WCConnectorHost") as? String, !host.isEmpty else { return nil }
        return "https://\(host)/mcp"
    }

    var name: String {
        switch self { case .claude: return "Claude"; case .chatgpt: return "ChatGPT"; case .muse: return "Muse"; case .gemini: return "Gemini" }
    }
    var detail: String {
        switch self {
        case .claude: return "Un tocco e una conferma"
        case .chatgpt: return "Copia l'indirizzo e apre i plugin"
        case .muse: return "Copia la richiesta da incollare in chat"
        case .gemini: return "Per ora solo negli Stati Uniti"
        }
    }
    /// Cosa fare dopo il tocco: si legge prima di uscire dall'app.
    var steps: String {
        switch self {
        case .claude: return "Si apre Claude con nome e indirizzo già scritti. Tocca «Aggiungi», poi «Collega» e scrivi la tua frase d'accesso."
        case .chatgpt: return "L'indirizzo è negli appunti. In ChatGPT tocca +, «Add custom MCP server» e incollalo. Serve un piano che lo permetta."
        case .muse: return "La richiesta è negli appunti. Incollala in una chat nuova di Muse. Non abbiamo ancora verificato che l'accesso riesca."
        case .gemini: return "L'indirizzo è negli appunti. In Gemini dal computer: Impostazioni, Connected Apps, «Custom apps». Oggi Google lo offre solo negli Stati Uniti e in inglese."
        }
    }
    func clipboard(_ url: String) -> String? {
        switch self {
        case .claude: return nil
        case .muse: return String(localized: "Crea un connettore personalizzato per WellCraft, il mio diario di allenamento e alimentazione. È un server MCP remoto (streamable HTTP) con accesso OAuth: \(url). Chiedimi conferma prima di scrivere o modificare qualcosa.")
        case .chatgpt, .gemini: return url
        }
    }
    func destination(_ url: String) -> URL? {
        switch self {
        case .claude:
            var c = URLComponents(string: "https://claude.ai/customize/connectors")!
            c.queryItems = [.init(name: "modal", value: "add-custom-connector"), .init(name: "connectorName", value: "WellCraft")]
            // Il formato documentato vuole l'indirizzo codificato per intero (anche «:» e «/»).
            let coded = url.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? url
            c.percentEncodedQuery = (c.percentEncodedQuery ?? "") + "&connectorUrl=" + coded
            return c.url
        case .chatgpt: return URL(string: "https://chatgpt.com/plugins")
        case .muse: return URL(string: "https://muse.ai")
        case .gemini: return URL(string: "https://gemini.google.com")
        }
    }
}

/// Pagina «Collega la tua IA», aperta dalla prima scheda di Altro.
struct MoreConnectScreen: View {
    @EnvironmentObject private var router: CraftRouter
    var body: some View {
        MorePage(title: "Collega la tua IA") {
            MoreConnectCard()
            MoreLabel(text: "Permessi")
            MoreCard(spacing: 6) { MoreRow(icon: "shield", title: "Che cosa può vedere e cambiare", dense: true) { router.open("s8") } }
        }
    }
}

struct MoreConnectCard: View {
    @Environment(\.openURL) private var openURL
    @State private var reachable: Bool?
    @State private var chosen: MoreConnector?

    var body: some View {
        // Senza l'indirizzo di un server proprio (l'app che si scarica) la IA si collega sul Mac, in locale.
        if MoreConnector.url == nil {
            MoreCard(pad: true, spacing: 0) {
                Text("La tua IA lavora sul Mac").todayFont(20, .semibold).tracking(-0.5)
                MoreBody(text: "In WellCraft per Mac apri «La tua IA» e collega Claude: legge e scrive lì, con i permessi che scegli tu. Ciò che scrive arriva sul telefono con la sincronizzazione.")
                MoreNote(text: "Ciò che la IA legge arriva al suo fornitore.")
            }
        } else { remote }
    }

    @ViewBuilder private var remote: some View {
        MoreCard(pad: true, spacing: 0) {
            Text("La tua IA").todayFont(20, .semibold).tracking(-0.5)
            MoreBody(text: "Vede i dati che scegli e, se lo permetti, li aggiorna.")
            MoreButton(title: "Collega Claude", style: reachable == true ? .primary : .off) { chosen = .claude }.disabled(reachable != true).padding(.top, 8)
            MoreButton(title: "Collega Muse", style: .ghost) { chosen = .muse }.disabled(reachable != true).opacity(reachable == true ? 1 : 0.5)
            MoreNote(text: status)
            if reachable == false, MoreConnector.url != nil {
                MoreButton(title: "Riprova", style: .text) { Task { await check() } }
            }
        }
        MoreLabel(text: "Altre IA")
        MoreCard(spacing: 8) {
            ForEach([MoreConnector.chatgpt, .gemini]) { c in
                MoreRow(title: c.name, detail: c.detail, dense: true) { chosen = c }
                    .disabled(reachable != true).opacity(reachable == true ? 1 : 0.5)
            }
        }
        .task { await check() }
        .alert(chosen.map { String(localized: "Aggiungi a \($0.name)") } ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), presenting: chosen) { c in
            Button("Continua") { go(c) }
            Button("Annulla", role: .cancel) {}
        } message: { Text($0.steps + L10n.s("\n\nI dati che l'IA legge escono verso il suo fornitore.")) }
    }

    private var status: String {
        if MoreConnector.url == nil { return "In questa versione manca l'indirizzo del tuo server." }
        switch reachable {
        case nil: return "Controllo se il tuo server risponde…"
        case true?: return "Il tuo server risponde."
        case false?: return "Il tuo server non risponde: l'accesso da internet è spento, oppure sei senza rete."
        }
    }

    /// Senza accesso il server risponde 401 o 405: basta per sapere che c'è.
    private func check() async {
        guard let s = MoreConnector.url, let u = URL(string: s) else { reachable = false; return }
        reachable = nil
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        r.httpMethod = "GET"
        let code = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode
        reachable = code == 401 || code == 405
    }

    private func go(_ c: MoreConnector) {
        guard let s = MoreConnector.url, let u = c.destination(s) else { return }
        if let text = c.clipboard(s) { MoreClipboard.copy(text) }
        openURL(u)
    }
}
