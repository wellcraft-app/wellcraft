import SwiftUI

// Icone degli alimenti per categoria, disegnate in codice: nostre, nessuna immagine di terzi (DAT-4).
// Una forma semplice per gruppo (frutta, verdura, cereali, latticini, carne, pesce, uova, bevande, dolci, legumi e semi, olio, piatti pronti),
// nel colore dell'area Nutrizione. Decorative: la riga dice già il nome, quindi nascoste a VoiceOver.

enum NutFoodKind: CaseIterable {
    case fruit, vegetable, grain, dairy, meat, fish, egg, drink, sweet, legume, oil, dish, other

    /// Il gruppo di un alimento: prima le parole del nome (valgono anche per gli alimenti scritti dalla persona), poi la categoria del catalogo.
    static func of(name: String, category: String = "") -> NutFoodKind {
        let n = " " + name.lowercased().folding(options: .diacriticInsensitive, locale: nil) + " "
        func has(_ words: [String]) -> Bool { words.contains { n.contains($0) } }
        if has([" uov", " albume", " tuorlo", " frittata"]) { return .egg }
        if has([" yogurt", " latte ", " formaggi", " mozzarella", " parmigian", " ricotta", " burro ", " panna ", " skyr", " kefir", " grana", " pecorino", " scamorza", " mascarpone"]) { return .dairy }
        if has([" olio ", " olio,"]) { return .oil }
        if has([" pizza", " lasagn", " risotto", " panino", " tramezzin", " hamburger", " kebab"]) { return .dish }
        switch category {
        case "Frutta": return .fruit
        case "Verdure": return .vegetable
        case "Cereali e pasta", "Cereali da colazione", "Prodotti da forno": return .grain
        case "Latticini e uova": return .dairy
        case "Pollame", "Maiale", "Manzo", "Agnello, vitello e selvaggina", "Salumi e insaccati": return .meat
        case "Pesce": return .fish
        case "Bevande": return .drink
        case "Dolci", "Snack": return .sweet
        case "Legumi", "Frutta secca e semi": return .legume
        case "Oli e grassi": return .oil
        case "Piatti pronti", "Fast food", "Ristorazione", "Zuppe e salse": return .dish
        default: break
        }
        if has([" mela", " mele", " banan", " arancia", " arance", " pera ", " pere ", " fragol", " uva ", " kiwi", " pesca", " limone", " ananas", " melone", " anguria"]) { return .fruit }
        if has([" pasta", " pane ", " riso ", " farina", " avena", " muesli", " biscott", " cereali", " fette biscottate"]) { return .grain }
        if has([" pollo", " manzo", " maiale", " prosciutto", " bresaola", " salame", " tacchino", " salsiccia"]) { return .meat }
        if has([" tonno", " salmone", " merluzzo", " pesce", " gamberi", " cozze", " orata"]) { return .fish }
        if has([" acqua", " succo", " birra", " vino", " caffe", " te ", " tisana", " cola"]) { return .drink }
        if has([" cioccolat", " gelato", " torta", " merendin", " nutella", " marmellata", " miele"]) { return .sweet }
        if has([" fagioli", " ceci", " lenticchie", " noci", " mandorle", " piselli", " nocciol"]) { return .legume }
        if has([" insalata", " pomodor", " zucchin", " carote", " spinaci", " broccoli", " melanzan", " peperoni", " cipolle", " patate"]) { return .vegetable }
        return .other
    }
}

/// Tracciati su 24 × 24, tratto 1,65 come le icone dell'interfaccia. `fill`: forme piene in tinta leggera; `line`: solo tratto; `dots`: punti pieni (x, y, raggio).
struct NutFoodArt {
    var fill: [String] = [], line: [String] = [], dots: [(CGFloat, CGFloat, CGFloat)] = []

    static func of(_ k: NutFoodKind) -> NutFoodArt {
        switch k {
        case .fruit:   // mela con foglia
            return .init(fill: ["M12 8.2C10.6 7.2 9.2 6.8 7.9 7.1C5.2 7.6 3.9 10.2 4.2 13.3C4.6 17.2 7 20.8 9.4 20.8C10.4 20.8 11 20.3 12 20.3C13 20.3 13.6 20.8 14.6 20.8C17 20.8 19.4 17.2 19.8 13.3C20.1 10.2 18.8 7.6 16.1 7.1C14.8 6.8 13.4 7.2 12 8.2Z", "M13.9 5.5C14.3 3.7 15.8 2.7 17.8 2.8C17.6 4.7 16 5.9 13.9 5.5Z"], line: ["M12 8.2C12 6.8 11.7 5.6 10.9 4.4", "M7.4 11.2C6.9 12.8 7.2 14.8 8 16.4"])
        case .vegetable:   // carota
            return .init(fill: ["M14.9 9.1C13 7.2 10.6 7.6 9.3 9.6L3.6 19.2C3.1 20.1 3.9 20.9 4.8 20.4L14.4 14.7C16.4 13.4 16.8 11 14.9 9.1Z"],
                         line: ["M14.9 9.1C14.3 6.8 14.9 4.7 16.5 3.2", "M14.9 9.1L20.2 3.8", "M14.9 9.1C17.2 9.7 19.3 9.1 20.8 7.5", "M9.6 11.8L11.4 13.6", "M7.2 15.7L8.5 17"])
        case .grain:   // spiga
            return .init(fill: ["M12 8.4C10.2 6.8 10.2 4.2 12 2.4C13.8 4.2 13.8 6.8 12 8.4Z"] + [13.0, 17.6].flatMap { y -> [String] in
                [-1.0, 1.0].map { d in "M12 \(y)C\(12 + d * 2.6) \(y) \(12 + d * 4.8) \(y - 1.7) \(12 + d * 5) \(y - 4.6)C\(12 + d * 2.2) \(y - 4.4) 12 \(y - 2.7) 12 \(y)Z" } }, line: ["M12 21.6V8.4"])
        case .dairy:   // bottiglia di latte
            return .init(fill: ["M9.2 3H14.8V6.6C14.8 8.4 17 9.4 17 12V19C17 20.1 16.1 21 15 21H9C7.9 21 7 20.1 7 19V12C7 9.4 9.2 8.4 9.2 6.6Z"], line: ["M9.2 5.6H14.8", "M7 14C8.7 12.8 10.3 12.8 12 14C13.7 15.2 15.3 15.2 17 14"])
        case .meat:   // bistecca con l'osso
            return .init(fill: ["M4.2 10.4C4.6 6.4 8.4 3.8 12.6 4.3C17 4.8 20.4 7.9 20 11.6C19.7 14.6 17.2 15.2 15.2 16.3C13 17.5 12 20 8.9 19.9C5.4 19.8 3.8 15 4.2 10.4Z"], line: ["M7.5 10C7.5 8.8 8.4 8 9.5 8C10.6 8 11.5 8.8 11.5 10C11.5 11.2 10.6 12 9.5 12C8.4 12 7.5 11.2 7.5 10Z", "M14.2 7.8C16 8.2 17 9.4 16.8 11.2"])
        case .fish:
            return .init(fill: ["M2.8 12C5.2 8 8.6 6.2 12 6.2C14.9 6.2 17 8.4 18 10.4L21.4 7.6C20.6 10.6 20.6 13.4 21.4 16.4L18 13.6C17 15.6 14.9 17.8 12 17.8C8.6 17.8 5.2 16 2.8 12Z"], line: ["M10.4 9C11.6 10.9 11.6 13.1 10.4 15", "M13.8 10.6C14.4 11.5 14.4 12.5 13.8 13.4"], dots: [(7.4, 11, 1)])
        case .egg:
            return .init(fill: ["M12 3C8.4 3 5.4 9 5.4 13.9C5.4 18.1 8.4 21 12 21C15.6 21 18.6 18.1 18.6 13.9C18.6 9 15.6 3 12 3Z"], line: ["M8.8 13C8.9 10.9 9.6 9 10.8 7.6"])
        case .drink:   // bicchiere con cannuccia
            return .init(fill: ["M6 8H18L16.9 19.3C16.8 20.3 16 21 15 21H9C8 21 7.2 20.3 7.1 19.3Z"], line: ["M6.5 12.6H17.5", "M12 8L13.4 3H16.8"])
        case .sweet:   // biscotto morso
            return .init(fill: ["M12.6 3.5C7.8 3.2 3.5 7.1 3.5 12C3.5 16.7 7.3 20.5 12 20.5C16.7 20.5 20.5 16.7 20.5 12C18.6 12.5 17 11.3 17 9.4C14.8 9.8 13.2 8.3 13.8 6.4C12.9 5.9 12.4 4.8 12.6 3.5Z"], dots: [(8.6, 9.6, 1), (8.4, 15, 1), (12.6, 12.8, 1), (15.2, 16.2, 1)])
        case .legume:   // fagiolo
            return .init(fill: ["M7.4 4.6C10.6 2.4 14 4 15.2 6.6C16 8.4 17.2 8.8 18.6 9.6C21.4 11.2 21.6 15.4 19 18.2C15.8 21.6 10 21 6.6 17.2C3.2 13.4 3.4 7.4 7.4 4.6Z"], line: ["M8 8.6C7.4 11.2 8.4 13.8 10.6 15.6"])
        case .oil:   // bottiglia con la goccia
            return .init(fill: ["M10.4 5.4H13.6V8.2C13.6 10 16.8 10.8 16.8 13.8V19C16.8 20.1 15.9 21 14.8 21H9.2C8.1 21 7.2 20.1 7.2 19V13.8C7.2 10.8 10.4 10 10.4 8.2Z", "M12 13C12 13 10.2 15.1 10.2 16.4C10.2 17.4 11 18.2 12 18.2C13 18.2 13.8 17.4 13.8 16.4C13.8 15.1 12 13 12 13Z"], line: ["M10.2 2.8H13.8"])
        case .dish, .other:   // piatto con posate
            return .init(fill: ["M6.9 12C6.9 9.2 9.2 6.9 12 6.9C14.8 6.9 17.1 9.2 17.1 12C17.1 14.8 14.8 17.1 12 17.1C9.2 17.1 6.9 14.8 6.9 12Z"], line: ["M9.7 12C9.7 10.7 10.7 9.7 12 9.7", "M2.2 4.5V8C2.2 9 2.8 9.7 3.6 9.7C4.4 9.7 5 9 5 8V4.5", "M3.6 4.5V19.5", "M20 19.5V4.5C21.5 5.8 22 8.6 21.9 12.6H20"])
        }
    }

    /// Tracciato SVG con comandi assoluti M, L, H, V, C, Z.
    static func path(_ d: String, _ u: CGFloat) -> Path {
        var p = Path(), n: [CGFloat] = [], cmd: Character = "M", num = ""
        func flushNumber() { if let v = Double(num) { n.append(CGFloat(v) * u) }; num = "" }
        func run() {
            flushNumber()
            switch cmd {
            case "M" where n.count >= 2: p.move(to: CGPoint(x: n[0], y: n[1]))
            case "L" where n.count >= 2: p.addLine(to: CGPoint(x: n[0], y: n[1]))
            case "H" where n.count >= 1: p.addLine(to: CGPoint(x: n[0], y: p.currentPoint?.y ?? 0))
            case "V" where n.count >= 1: p.addLine(to: CGPoint(x: p.currentPoint?.x ?? 0, y: n[0]))
            case "C" where n.count >= 6: p.addCurve(to: CGPoint(x: n[4], y: n[5]), control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
            case "Z": p.closeSubpath()
            default: break
            }
            n = []
        }
        for (i, c) in d.enumerated() {
            if c.isLetter { if i > 0 { run() }; cmd = c } else if c == " " { flushNumber() } else { num.append(c) }
        }
        run(); return p
    }
}

struct NutFoodIcon: View {
    let kind: NutFoodKind
    var size: CGFloat = 36
    @Environment(\.colorScheme) private var scheme

    init(name: String, category: String = "", size: CGFloat = 36) { kind = NutFoodKind.of(name: name, category: category); self.size = size }

    var body: some View {
        let c = CraftTheme(dark: scheme == .dark).nutFood, art = NutFoodArt.of(kind)
        Canvas { ctx, box in
            let u = min(box.width, box.height) / 24, line = StrokeStyle(lineWidth: 1.65 * u, lineCap: .round, lineJoin: .round)
            for d in art.fill { let p = NutFoodArt.path(d, u); ctx.fill(p, with: .color(c.opacity(0.2))); ctx.stroke(p, with: .color(c), style: line) }
            for d in art.line { ctx.stroke(NutFoodArt.path(d, u), with: .color(c), style: line) }
            for (x, y, r) in art.dots { ctx.fill(Path(ellipseIn: CGRect(x: (x - r) * u, y: (y - r) * u, width: 2 * r * u, height: 2 * r * u)), with: .color(c)) }
        }
        .frame(width: size * 0.62, height: size * 0.62)
        .frame(width: size, height: size)
        .background(c.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.31))
        .accessibilityHidden(true)
    }
}
