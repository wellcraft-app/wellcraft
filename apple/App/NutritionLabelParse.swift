import Foundation

// Lettura della tabella nutrizionale dal testo riconosciuto da Vision (Nutrition label).
// Solo logica sul testo, nessuna immagine e nessuna rete: si prova da riga di comando.
// Prende i valori «per 100 g» (o «per 100 ml»). Ciò che non si legge con sicurezza resta vuoto: lo scrive la persona.

struct NutLabelValues: Equatable {
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var sugar: Double?
    var saturated: Double?
    var fiber: Double?
    var salt: Double?
    /// Porzione dichiarata in etichetta, in grammi (se leggibile).
    var portion: Double?

    var isEmpty: Bool { kcal == nil && protein == nil && carbs == nil && fat == nil }
    var hasCore: Bool { kcal != nil && protein != nil && carbs != nil && fat != nil }

    /// Avvisi che la persona deve vedere: valori che non tornano fra loro.
    var warnings: [String] {
        var w: [String] = []
        if let p = protein, let c = carbs, let f = fat, p + c + f > 100.5 { w.append("Proteine, carboidrati e grassi superano 100 g: controlla i valori.") }
        if let c = carbs, let s = sugar, s > c + 0.5 { w.append("Gli zuccheri superano i carboidrati.") }
        if let f = fat, let s = saturated, s > f + 0.5 { w.append(L10n.s("I grassi saturi superano i grassi.")) }
        if let k = kcal, k > 900 { w.append("L’energia supera 900 kcal per 100 g.") }
        if let k = kcal, let p = protein, let c = carbs, let f = fat {
            let est = 4 * p + 4 * c + 9 * f + 2 * (fiber ?? 0)
            if est > 20, abs(est - k) > max(40, 0.25 * min(est, k)) { w.append(String(localized: "Le calorie non tornano con i macro (circa \(Int(est.rounded())) kcal): controlla.")) }
        }
        return w
    }
}

enum NutLabelParser {
    /// Una riga di testo = le parole che stanno alla stessa altezza, da sinistra a destra.
    static func parse(rows: [String]) -> NutLabelValues {
        var v = NutLabelValues()
        // Quale colonna è «per 100 g»? Di solito la prima; se l'intestazione nomina la porzione prima dei 100 g, è la seconda.
        var column = 0
        for r in rows {
            let l = r.lowercased()
            if let a = l.range(of: "100 ?(g|ml)", options: .regularExpression), let b = l.range(of: "por[sz]ion|per (un |1 )?(pezzo|vasetto|fetta|biscott)", options: .regularExpression) {
                column = b.lowerBound < a.lowerBound ? 1 : 0
                break
            }
        }
        var lastWasFat = false
        for raw in rows {
            let l = normalize(raw)
            if l.contains("valori nutrizional") || l.contains("per 100") && !l.contains("energia") && numbers(in: l).count < 2 { continue }
            if let s = servingGrams(l), v.portion == nil { v.portion = s }
            if l.contains("energia") || l.contains("valore energetico") || l.contains("kcal") || l.contains("kj") {
                if v.kcal == nil, let k = energy(l, column: column) { v.kcal = k }
                lastWasFat = false
                continue
            }
            let isSub = l.hasPrefix("di cui") || l.hasPrefix("- ") || l.contains("di cui")
            // Prima dei saturi: «monoinsaturi» e «polinsaturi» contengono «saturi».
            if l.contains("insaturi") || l.contains("polioli") || l.contains("amido") {
                continue
            } else if l.contains("zuccher") {
                if v.sugar == nil { v.sugar = grams(l, column: column) }
            } else if l.contains("saturi") || (lastWasFat && l.contains("acidi grassi")) {
                if v.saturated == nil { v.saturated = grams(l, column: column) }
            } else if l.contains("grassi") && !isSub {
                if v.fat == nil { v.fat = grams(l, column: column) }
                lastWasFat = true
                continue
            } else if l.contains("carboidrat") || l.contains("glucidi") {
                if v.carbs == nil { v.carbs = grams(l, column: column) }
            } else if l.contains("fibr") {
                if v.fiber == nil { v.fiber = grams(l, column: column) }
            } else if l.contains("protein") {
                if v.protein == nil { v.protein = grams(l, column: column) }
            } else if l.hasPrefix("sale") || l.contains(" sale") || l.contains("sodio") && !l.contains("sale") {
                if l.contains("sodio") && !l.contains("sale") {
                    // Sodio in mg o g → sale (×2,5), solo se manca il sale.
                    if v.salt == nil, let na = grams(l, column: column, mgOk: true) { v.salt = (na * 2.5 * 100).rounded() / 100 }
                } else if v.salt == nil { v.salt = grams(l, column: column) }
            }
            lastWasFat = false
        }
        return v
    }

    // MARK: Numeri

    /// Minuscole, spazi unici, e gli errori tipici del riconoscimento dentro i numeri (O→0, l/I→1 fra cifre).
    static func normalize(_ s: String) -> String {
        var t = s.lowercased().replacingOccurrences(of: "\u{00A0}", with: " ")
        t = t.replacingOccurrences(of: "kcai", with: "kcal").replacingOccurrences(of: "kca1", with: "kcal").replacingOccurrences(of: "kca l", with: "kcal")
        t = t.replacingOccurrences(of: "(?<=\\d)[oO](?=\\d|\\s*g\\b|,|\\.)", with: "0", options: .regularExpression)
        t = t.replacingOccurrences(of: "(?<![a-z])[oO](?=[,\\.]\\d)", with: "0", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    struct Quantity { let value: Double; let unit: String }

    /// Tutte le quantità «numero + unità» di una riga, nell'ordine. Il «<» davanti si ignora (si prende il numero scritto).
    static func quantities(in l: String) -> [Quantity] {
        guard let re = try? NSRegularExpression(pattern: "(\\d+(?:[.,]\\d+)?)\\s*(kcal|kj|mg|µg|mcg|g|ml)?") else { return [] }
        let ns = l as NSString
        return re.matches(in: l, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let num = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")
            guard let d = Double(num) else { return nil }
            let unit = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2))
            return Quantity(value: d, unit: unit)
        }
    }

    static func numbers(in l: String) -> [Double] { quantities(in: l).map(\.value) }

    /// Energia: preferisce i kcal; altrimenti i kJ divisi 4,184. La colonna scelta è quella «per 100 g»: se non si legge resta vuoto,
    /// perché l'unico valore letto è quello della porzione.
    static func energy(_ l: String, column: Int) -> Double? {
        let q = quantities(in: l)
        let kcal = q.filter { $0.unit == "kcal" }
        if kcal.count > column { let v = kcal[column].value; return v <= 900 ? v : nil }
        // «440 kcal» scritto con il testo staccato: «(440)» dopo i kJ → secondo numero.
        let kj = q.filter { $0.unit == "kj" }
        if kj.count > column { let v = kj[column].value / 4.184; return v <= 900 ? (v * 10).rounded() / 10 : nil }
        return nil
    }

    /// Grammi della colonna scelta; «mg» si converte; senza unità si accetta il numero se la riga ne ha uno solo o due colonne.
    static func grams(_ l: String, column: Int, mgOk: Bool = false) -> Double? {
        let q = quantities(in: l).filter { !["kcal", "kj"].contains($0.unit) }
        guard !q.isEmpty else { return l.contains("tracce") || l.contains("assente") ? 0 : nil }
        // Le percentuali di assunzione di riferimento («%») non hanno unità di peso: si scartano i numeri dopo i valori in g.
        let withUnit = q.filter { ["g", "mg", "µg", "mcg"].contains($0.unit) }
        let pick = withUnit.isEmpty ? q : withUnit
        guard pick.count > column else { return nil }
        let x = pick[column]
        let g = x.unit == "mg" ? x.value / 1000 : x.value
        return g <= 100 ? g : nil
    }

    /// «Porzione 30 g», «una porzione (25 g)», «per porzione di 30 g».
    static func servingGrams(_ l: String) -> Double? {
        guard l.contains("por"), let r = l.range(of: "por[sz]ione[^0-9]{0,24}(\\d+(?:[.,]\\d+)?)\\s*g", options: .regularExpression) else { return nil }
        let q = quantities(in: String(l[r])).first { $0.unit == "g" }
        return q.flatMap { (1...1000).contains($0.value) ? $0.value : nil }
    }
}
