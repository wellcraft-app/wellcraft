import SwiftUI

// Ricerca online di alimenti su Open Food Facts (N1): per codice a barre alla scansione e, solo con un tocco, per nome e marca.
// Il nucleo Rust non ha rete: qui si scarica la risposta, poi nutrition.foods.save_off la controlla e la salva con marca, porzione e fonte.
// Regole:
// - Spenta di base. Si accende da Impostazioni › Dati sul telefono o, la prima volta, dall'avviso che dice cosa esce dal telefono.
// - Esce solo il codice del prodotto (o il testo cercato), mai altro. Nessun account, nessun cookie, nessuna email della persona.
// - Mai mentre si scrive: la ricerca per nome parte solo dal tocco su «Cerca online».
// - Per nome si usa search.openfoodfacts.org, come su Windows: il vecchio /cgi/search.pl dal 31-12-2026 chiede un account.
// - I limiti di frequenza del servizio sono rispettati qui (finestra mobile) e, se risponde 429, ci si ferma per un minuto.

enum NutOnline {
    /// Impostazioni (nucleo, `settings`): chiavi `privacy.*`, che l'MCP non può cambiare.
    static let enabledKey = "privacy.food_online"
    static let toldKey = "privacy.food_online_told"

    /// Indirizzo di contatto del progetto per lo User-Agent chiesto da Open Food Facts. Nessuno è ancora stato scelto:
    /// finché è nil non si manda alcuna email. Mai l'indirizzo della persona.
    static let projectContact: String? = nil

    static let attribution = "Dati di Open Food Facts (openfoodfacts.org), contributori e licenza ODbL. Possono contenere errori; non per uso medico."

    @MainActor static var warning: String { String(localized: "Per trovare un prodotto, WellCraft chiede a Open Food Facts (un servizio esterno) solo il codice a barre o il testo che cerchi. Il servizio vede l’indirizzo di rete del dispositivo. Non parte nulla mentre scrivi: solo quando tocchi «Cerca online» o leggi un codice che non è già tra i tuoi alimenti. Puoi spegnerlo in Impostazioni › \(MoreFmt.dataPage).") }

    @MainActor static func isOn(_ core: CoreStore) -> Bool { core.prefs.bool(enabledKey) }
    @MainActor static func turnOn(_ core: CoreStore) { core.setPref(toldKey, "true"); core.setPref(enabledKey, "true") }

    enum Failure: Error, Equatable {
        case offline
        case slowDown(seconds: Int)
        case unknown
        case server
        var message: String {
            switch self {
            case .offline: return "Non c’è rete, o Open Food Facts non risponde."
            case .slowDown(let s): return String(localized: "Troppe richieste a Open Food Facts: riprova fra \(s) secondi.")
            case .unknown: return "Open Food Facts non ha questo prodotto."
            case .server: return "Open Food Facts ha risposto in modo inatteso."
            }
        }
    }

    // MARK: Limiti di frequenza

    /// Finestra mobile: al massimo `limit` richieste ogni `window` secondi. Margine sotto i limiti pubblicati dal servizio
    /// (15 letture di prodotto e 10 ricerche al minuto per indirizzo).
    actor Gate {
        private var stamps: [Date] = []
        private var pausedUntil: Date?
        let limit: Int
        let window: TimeInterval
        init(limit: Int, window: TimeInterval = 60) { self.limit = limit; self.window = window }

        /// nil = si può partire (e la richiesta è contata); altrimenti i secondi da aspettare.
        func take(now: Date = Date()) -> Int? {
            if let p = pausedUntil, p > now { return Int(p.timeIntervalSince(now).rounded(.up)) }
            stamps.removeAll { now.timeIntervalSince($0) >= window }
            if stamps.count >= limit, let first = stamps.first { return max(1, Int((window - now.timeIntervalSince(first)).rounded(.up))) }
            stamps.append(now)
            return nil
        }
        /// Il servizio ha chiesto di rallentare (429): pausa piena.
        func backOff(seconds: TimeInterval = 60, now: Date = Date()) { pausedUntil = now.addingTimeInterval(seconds) }
    }

    static let productGate = Gate(limit: 10)
    static let searchGate = Gate(limit: 5)

    // MARK: Richieste

    /// Le uniche informazioni chieste al servizio: nome, marca, valori e porzione.
    private static let fields = "code,product_name,product_name_it,brands,serving_quantity,nutriments"

    static func userAgent(version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") -> String {
        #if os(macOS)
        return "WellCraft/\(version) (app per Mac)"
        #else
        return String(localized: "WellCraft/\(version) (app per iPhone)") + (projectContact.map { " (\($0))" } ?? "")
        #endif
    }

    static func productURL(code: String) -> URL? {
        let digits = code.filter(\.isNumber)
        guard (8...14).contains(digits.count) else { return nil }
        var c = URLComponents(string: "https://world.openfoodfacts.org/api/v2/product/\(digits).json")
        c?.queryItems = [URLQueryItem(name: "fields", value: fields)]
        return c?.url
    }

    /// Le parole della persona e i prodotti venduti in Italia. I segni che la ricerca leggerebbe come comandi diventano spazi.
    static func searchURL(query: String) -> URL? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        let words = q.split { !($0.isLetter || $0.isNumber || "%,.".contains($0)) }.filter { $0.contains { $0.isLetter || $0.isNumber } }.map { $0.lowercased() }
        guard q.count >= 2, q.count <= 80, !words.isEmpty else { return nil }
        var c = URLComponents(string: "https://search.openfoodfacts.org/search")
        c?.queryItems = [
            URLQueryItem(name: "q", value: words.joined(separator: " ") + " countries:\"en:italy\""), URLQueryItem(name: "langs", value: "it,en"),
            URLQueryItem(name: "page_size", value: "20"), URLQueryItem(name: "fields", value: fields),
        ]
        return c?.url
    }

    /// Le cifre, se il testo è un codice a barre.
    static func barcode(in text: String) -> String? {
        let c = text.filter { !$0.isWhitespace && $0 != "-" }
        return (8...14).contains(c.count) && c.allSatisfy { $0.isASCII && $0.isNumber } ? c : nil
    }
    /// L'alimento di qui con il codice scritto nella ricerca: allora non si chiede niente al servizio.
    @MainActor static func known(_ text: String, core: CoreStore) -> J? {
        guard let code = barcode(in: text), let f = try? core.call("nutrition.foods.barcode", ["code": code]), !f.isNull else { return nil }
        return f
    }

    /// Chi scarica: sostituibile nei test, che non usano mai la rete.
    typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)

    static var live: Transport = { request in
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.timeoutIntervalForRequest = 10
        cfg.waitsForConnectivity = false
        let (data, response) = try await URLSession(configuration: cfg).data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.server }
        return (data, http)
    }

    private static func get(_ url: URL, gate: Gate, transport: Transport) async throws -> J {
        if let wait = await gate.take() { throw Failure.slowDown(seconds: wait) }
        var request = URLRequest(url: url)
        request.setValue(userAgent(), forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let data: Data, http: HTTPURLResponse
        do { (data, http) = try await transport(request) } catch { throw Failure.offline }
        if http.statusCode == 429 { await gate.backOff(); throw Failure.slowDown(seconds: 60) }
        guard http.statusCode == 200 || http.statusCode == 404 else { throw Failure.server }
        guard data.count < 2_000_000, let obj = try? JSONSerialization.jsonObject(with: data) else { throw Failure.server }
        return J(obj)
    }

    /// Il prodotto di un codice a barre, come lo dà il servizio (`{ status, product }`).
    static func product(code: String, transport: Transport = live) async throws -> J {
        guard let url = productURL(code: code) else { throw Failure.unknown }
        return try await get(url, gate: productGate, transport: transport)
    }

    /// Prodotti che corrispondono a un testo (nome, marca, o le cifre di un codice a barre): ognuno è già nella forma che `save_off` accetta.
    static func search(_ text: String, transport: Transport = live) async throws -> [J] {
        if let code = barcode(in: text) {
            let p = try await product(code: code, transport: transport)["product"]
            guard !title(p).isEmpty else { throw Failure.unknown }
            return [J((p.raw as? [String: Any] ?? [:]).merging(["code": code]) { $1 })]
        }
        guard let url = searchURL(query: text) else { throw Failure.unknown }
        return try products(try await get(url, gate: searchGate, transport: transport))
    }
    /// Una risposta senza `hits` non è una ricerca senza risultati. Qui le marche arrivano come elenco («xx:tre-mulini»): diventano un testo.
    static func products(_ answer: J) throws -> [J] {
        guard let hits = answer["hits"].raw as? [Any] else { throw Failure.server }
        return hits.compactMap { h in
            guard var p = h as? [String: Any], !J(p)["code"].str.isEmpty, !title(J(p)).isEmpty else { return nil }
            if let l = p["brands"] as? [Any] {
                p["brands"] = l.compactMap { $0 as? String }.map { b in
                    (b.firstIndex(of: ":").map { String(b[b.index(after: $0)...]) } ?? b).split { $0 == "-" || $0.isWhitespace }.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
                }.filter { !$0.isEmpty }.joined(separator: ", ")
            }
            return J(p)
        }
    }

    /// Salva con il nucleo un prodotto scaricato. `saved` e `known` hanno `food`, `incomplete` ha `draft`.
    @MainActor static func store(_ product: J, code: String, core: CoreStore) -> J? {
        core.perform("nutrition.foods.save_off", ["code": code, "product": product.raw ?? [:]])
    }

    /// Titolo e marca di un prodotto della ricerca, per la riga di risultato.
    static func title(_ p: J) -> String {
        let n = p["product_name_it"].str.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? p["product_name"].str.trimmingCharacters(in: .whitespaces) : n
    }
    static func brand(_ p: J) -> String { p["brands"].str.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "" }
}

// MARK: - Avviso del primo uso

/// Avviso che dice cosa esce dal telefono; accende l'interruttore solo se la persona lo accetta.
struct NutOnlineAsk: View {
    @EnvironmentObject private var core: CoreStore
    let t: CraftTheme
    let action: String
    let accepted: () -> Void

    var body: some View {
        NutCard(pad: true) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cercare online?").nutFont(17, .semibold).tracking(-0.3)
                Text(L10n.s(NutOnline.warning)).nutFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                NutButton(title: action) { NutOnline.turnOn(core); accepted() }.padding(.top, 4)
            }
        }
    }
}
