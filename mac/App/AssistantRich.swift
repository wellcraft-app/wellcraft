import SwiftUI

/// Una risposta divisa in blocchi: paragrafi, elenchi, titoli, piccole tabelle, testo in caratteri fissi.
enum AssistantBlock: Equatable {
    case text(String), head(String), item(String, mark: String, level: Int), table([[String]]), code(String)

    static func parse(_ s: String) -> [AssistantBlock] {
        var out: [AssistantBlock] = [], para: [String] = [], code: [String]?
        func flush() { if !para.isEmpty { out.append(.text(para.joined(separator: "\n"))); para = [] } }
        let lines = s.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let raw = lines[i], l = raw.trimmingCharacters(in: .whitespaces); i += 1
            if l.hasPrefix("```") { if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }; continue }
            if code != nil { code!.append(raw); continue }
            if l.isEmpty { flush(); continue }
            // Una tabella comincia con due righe: intestazione e trattini.
            if l.hasPrefix("|"), i < lines.count, rule(lines[i]) {
                flush()
                var rows = [cells(l)]; i += 1
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                let n = rows[0].count
                out.append(.table(rows.map { Array(($0 + Array(repeating: "", count: n)).prefix(n)) })); continue
            }
            if let h = l.range(of: "^#{1,6} +", options: .regularExpression) { flush(); out.append(.head(String(l[h.upperBound...]))); continue }
            let level = min(2, raw.prefix { $0 == " " }.count / 2)
            if let b = l.range(of: "^[-*•] +", options: .regularExpression) { flush(); out.append(.item(String(l[b.upperBound...]), mark: "•", level: level)); continue }
            if let b = l.range(of: "^[0-9]{1,3}[.)] +", options: .regularExpression) { flush(); out.append(.item(String(l[b.upperBound...]), mark: l[b].trimmingCharacters(in: .whitespaces), level: level)); continue }
            if l.range(of: "^([-*_])( ?\\1){2,}$", options: .regularExpression) != nil { flush(); continue }
            para.append(raw)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }
    private static func rule(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).range(of: "^\\|?[ :|-]*-[ :|-]*$", options: .regularExpression) != nil && s.contains("|") }
    private static func cells(_ s: String) -> [String] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }; if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

enum AssistantText {
    /// Grassetti e corsivi sì; i collegamenti no: un indirizzo scritto dall'IA non deve portare fuori dati con un clic.
    static func styled(_ s: String) -> AttributedString {
        guard var a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(s) }
        for r in a.runs where r.link != nil { a[r.range].link = nil }
        return a
    }
    static func plain(_ s: String) -> String { String(styled(s).characters) }
}

/// Il testo di una risposta. I collegamenti restano spenti (`AssistantText.styled`).
struct AssistantRich: View, Equatable {
    let text: String
    /// Mentre arriva non si seleziona: ogni pezzo rifarebbe la vista. `fresh`: quanti caratteri in fondo stanno comparendo.
    var still = false, fresh = 0
    /// In un documento una tabella che non ci sta diventa un elenco, invece di scorrere di lato.
    var sheet = false
    nonisolated static func == (a: AssistantRich, b: AssistantRich) -> Bool { a.text == b.text && a.still == b.still && a.fresh == b.fresh && a.sheet == b.sheet }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), blocks = AssistantBlock.parse(text)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in
                let n = i == blocks.count - 1 ? fresh : 0
                switch b {
                case .text(let s): words(s, n, t)
                case .head(let s): Text(AssistantText.styled(s)).todayFont(16, .semibold).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 3).accessibilityAddTraits(.isHeader)
                case .item(let s, let mark, let level):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: mark).todayFont(15).foregroundStyle(t.sub).monospacedDigit().frame(minWidth: 14, alignment: .trailing).accessibilityHidden(mark == "•")
                        words(s, n, t)
                    }.padding(.leading, CGFloat(level) * 16)
                case .table(let rows): if sheet { DocSheetTable(rows: rows) } else { AssistantTable(rows: rows) }
                case .code(let s):
                    ScrollView(.horizontal) { Text(verbatim: s).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).padding(12) }
                        .background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func words(_ s: String, _ n: Int, _ t: CraftTheme) -> some View {
        #if os(macOS)
        let a = AssistantFading.faded(AssistantText.styled(s), n, t.ink)
        #else
        let a = AssistantText.styled(s) // sul telefono non arrivano risposte a pezzi: niente da far comparire
        #endif
        let w = Text(a).todayFont(15).lineSpacing(3)
        Group { if still { w } else { w.textSelection(.enabled) } }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Una tabella piccola: va a capo nelle celle; se le colonne sono tante scorre di lato.
private struct AssistantTable: View {
    let rows: [[String]]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), many = (rows.first?.count ?? 0) > 4
        Group { if many { ScrollView(.horizontal) { grid(t, wide: true) } } else { grid(t, wide: false) } }
            .background(t.surface, in: RoundedRectangle(cornerRadius: 14))
    }
    fileprivate func grid(_ t: CraftTheme, wide: Bool) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rectangle().fill(t.rule).frame(height: 1).gridCellUnsizedAxes(.horizontal).accessibilityHidden(true) }
                GridRow {
                    ForEach(Array(r.enumerated()), id: \.offset) { k, c in
                        Text(AssistantText.styled(c)).todayFont(14, i == 0 ? .semibold : .regular).monospacedDigit().textSelection(.enabled)
                            .fixedSize(horizontal: wide, vertical: true).frame(maxWidth: wide ? nil : .infinity, alignment: number(k) ? .trailing : .leading).padding(.vertical, 8)
                    }
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 4)
    }
    /// Una colonna di soli numeri si allinea a destra.
    private func number(_ k: Int) -> Bool { k > 0 && rows.count > 1 && rows.dropFirst().allSatisfy { r in r[k].isEmpty || r[k].first.map { $0.isNumber || "+-−<>~≈".contains($0) } == true } }
}

/// La tabella di un documento: intera se ci sta, altrimenti una voce per riga con i valori sotto.
private struct DocSheetTable: View {
    let rows: [[String]]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ViewThatFits(in: .horizontal) {
            AssistantTable(rows: rows).grid(t, wide: true).background(t.surface, in: RoundedRectangle(cornerRadius: 14))
            list(t)
        }
    }
    private func list(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(DocTable.entries(rows).enumerated()), id: \.offset) { i, e in
                if let g = e.group { Text(AssistantText.styled(g)).deskType(.note, .semibold).foregroundStyle(t.sub).padding(.top, i == 0 ? 0 : 14).padding(.bottom, 2).accessibilityAddTraits(.isHeader) }
                else if i > 0 { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(AssistantText.styled(e.name)).deskType(.body, .medium)
                    if !e.values.isEmpty { Text(AssistantText.styled(e.values.joined(separator: " · "))).deskType(.note).monospacedDigit() }
                }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)   // Mai `.combine`: unito, il testo selezionabile sparisce per VoiceOver.
            }
        }
    }
}

/// Un testo riordinato com'è da leggere: titolo, paragrafi, tabella. I segni del testo grezzo si vedono solo in «Modifica».
struct DocSheet: View {
    let text: String
    var body: some View { AssistantRich(text: DocTable.shown(text), sheet: true) }
}
