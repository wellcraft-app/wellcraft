import Foundation

/// Localizzazione top-10 EU.
/// Sorgente italiano; fallback di sistema: lingua dispositivo -> inglese -> italiano.
/// Le chiavi vivono in Localizable.xcstrings (apple/App, gruppo condiviso iPhone+Desk,
/// verificato da scripts/controllo-localizzazione.py).
enum L10n {
    /// Lingue nel pacchetto: it (sorgente) ed en. Le altre otto restano in `apple/Localizzazioni-in-attesa`
    /// (fuori dal bundle) finché non sono complete e riviste da madrelingua.
    static let shippedLocales = ["it", "en"]

    /// Lingua dell'app: quella scelta da iOS tra le lingue del pacchetto (mai la lingua del telefono se non c'è).
    /// Cambia mentre l'app è aperta solo con `start(in:)`, al primissimo avvio.
    private(set) static var code: String = {
        let l = Bundle.main.preferredLocalizations.first ?? "it"
        return shippedLocales.contains(String(l.prefix(2))) ? String(l.prefix(2)) : "it"
    }()
    static var isItalian: Bool { code == "it" }
    /// Iniziali dei giorni, da lunedì: la lettera sola non si può tradurre dal catalogo (M = martedì o mercoledì).
    static var weekdayInitials: [String] { isItalian ? ["L", "M", "M", "G", "V", "S", "D"] : ["M", "T", "W", "T", "F", "S", "S"] }

    /// Il tipo di una voce (documento, scadenza, promemoria): qui «Altro» è un tipo, non il menu «Altro», che in inglese è «More».
    static func kind(_ k: String) -> String { k == "Altro" && !isItalian ? "Other" : s(k) }

    /// Locale per date, numeri e selettori: segue la lingua dell'app, non quella del telefono.
    /// Così con il telefono in tedesco l'app è tutta italiana, date e selettori compresi.
    static var locale: Locale { Locale(identifier: code == "en" ? "en_GB" : "it_IT") }

    /// Da dove si leggono i testi. È il pacchetto dell'app, che sa già la lingua; dopo `start(in:)` la cartella della lingua scelta.
    private(set) static var bundle = Bundle.main
    /// La lingua scelta al primissimo avvio: vale subito, senza riaprire. I `Text` la prendono da `\.locale`, il resto da `bundle`;
    /// dall'avvio dopo la dà il sistema, da `chosen`. Va chiamata prima di mostrare altro. Con un archivio di prova non resta.
    @MainActor static func start(in c: String) {
        if CraftLaunch.remembers { chosen = c }
        guard c != code, let b = Bundle.main.path(forResource: c, ofType: "lproj").flatMap(Bundle.init(path:)) else { return }
        code = c; bundle = b
    }

    /// Scelta dalle impostazioni di WellCraft: "system", "it" o "en". È la stessa `AppleLanguages` dell'app
    /// che scrive iOS in Impostazioni › App › Lingua. Vale dalla riapertura: `code` si legge all'avvio.
    static var chosen: String {
        get {
            let own = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
            let first = (own?["AppleLanguages"] as? [String])?.first.map { String($0.prefix(2)) }
            return first.flatMap { shippedLocales.contains($0) ? $0 : nil } ?? "system"
        }
        set {
            if newValue == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
            else { UserDefaults.standard.set([newValue], forKey: "AppleLanguages") }
        }
    }
    static let choices = [("system", "Automatico"), ("it", "Italiano"), ("en", "English")]

    static func text(_ key: String) -> String {
        String(localized: String.LocalizationValue(key))
    }

    /// Nome italiano → inglese degli alimenti e degli esercizi del catalogo (e delle porzioni): `names_en.json`, generato da
    /// `data/scripts/build_names_en.py`. In archivio restano i nomi italiani: si traduce solo ciò che si mostra.
    private static let names: [String: String] = {
        guard let url = Bundle.main.url(forResource: "names_en", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    /// I cataloghi usano l'apostrofo dritto; un nome salvato può averlo curvo.
    private static func name(_ it: String) -> String? { names[it] ?? (it.contains("’") ? names[it.replacingOccurrences(of: "’", with: "'")] : nil) }

    /// Testo italiano (la chiave del catalogo) → testo nella lingua dell'app. Poi si prova tra i nomi del catalogo di alimenti
    /// ed esercizi. Senza voce resta com'è: i nomi scritti dalla persona non si traducono mai.
    /// Va usato dove un `String` arriva a `Text`, `Label`, `Button`: i letterali passano da soli.
    static func s(_ it: String) -> String {
        if isItalian || it.isEmpty { return it }
        let miss = "\u{1}"
        let direct = bundle.localizedString(forKey: it, value: miss, table: nil)
        return direct != miss ? direct : name(it) ?? it
    }

    /// Elenco separato da virgole («Spalle, Tricipiti»): si traduce voce per voce.
    static func list(_ it: String) -> String {
        isItalian ? it : it.components(separatedBy: ", ").map(s).joined(separator: ", ")
    }

    /// Messaggio del nucleo (testo italiano scritto in Rust) → testo nella lingua dell'app.
    /// Senza parametri è una chiave del catalogo; con parametri si cerca il modello (`CoreMessages`) che combacia.
    static func core(_ it: String) -> String {
        if isItalian || it.isEmpty { return it }
        let miss = "\u{1}"
        let direct = bundle.localizedString(forKey: it, value: miss, table: nil)
        if direct != miss { return direct }
        for (re, key) in coreRegexes {
            let ns = it as NSString
            guard let m = re.firstMatch(in: it, range: NSRange(location: 0, length: ns.length)) else { continue }
            let args = (1..<m.numberOfRanges).map { i -> CVarArg in
                ns.substring(with: m.range(at: i)).components(separatedBy: ", ").map(word).joined(separator: ", ")
            }
            let fmt = bundle.localizedString(forKey: key, value: key, table: nil)
            return String(format: fmt, arguments: args)
        }
        return it
    }

    /// Un pezzo dentro una frase del nucleo: il nucleo scrive minuscoli muscoli e obiettivi, che nel catalogo hanno l'iniziale maiuscola.
    private static func word(_ a: String) -> String {
        let same = s(a); if same != a { return same }
        let big = a.prefix(1).uppercased() + a.dropFirst(), found = s(big)
        return found == big ? a : found.prefix(1).lowercased() + found.dropFirst()
    }

    /// I modelli di `CoreMessages` compilati una volta, dal più specifico (più testo fisso) al più generico.
    private static let coreRegexes: [(NSRegularExpression, String)] = CoreMessages.templates
        .sorted { $0.replacingOccurrences(of: "%@", with: "").count > $1.replacingOccurrences(of: "%@", with: "").count }
        .compactMap { key in
            let parts = key.components(separatedBy: "%@").map(NSRegularExpression.escapedPattern(for:))
            guard let re = try? NSRegularExpression(pattern: "^" + parts.joined(separator: "(.+?)") + "$", options: [.dotMatchesLineSeparators]) else { return nil }
            return (re, key)
        }

    /// Plurali CLDR dal catalogo (categorie per lingua, niente concatenazioni).
    static func count(_ key: String, _ value: Int) -> String {
        String.localizedStringWithFormat(bundle.localizedString(forKey: key, value: nil, table: nil), value)
    }

    // Formati: sempre locale utente via Foundation, mai hardcodati.
    // Il core continua a scambiare ISO AAAA-MM-GG e numeri con punto.
    static func date(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().locale(locale))
    }

    static func number(_ value: Double, fractionDigits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(fractionDigits)).locale(locale))
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}

extension String {
    /// Al posto di quello di Foundation in tutta l'app: legge dalla lingua dell'app anche quando si è scelta adesso (`L10n.start`).
    init(localized key: String.LocalizationValue) { self.init(localized: key, table: nil, bundle: L10n.bundle, locale: .current, comment: nil) }
}
