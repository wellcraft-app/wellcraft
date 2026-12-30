import SwiftUI

/// Gli avvisi su ciò che un'IA ha copiato o riordinato. Stanno tutti qui, in italiano e in inglese: per cambiarli si tocca solo questo file.
/// Non passano dal catalogo dei testi, così restano uno accanto all'altro.
enum DocNotice {
    static func said(_ it: String, _ en: String) -> String { L10n.isItalian ? it : en }

    #if WC_REFERTI
    /// Valori copiati da un referto. Solo nella copia di prova.
    static var values: String { said(
        "Ricontrolla ogni documento. Questi valori li ha copiati un'IA e possono essere sbagliati: numero, virgola, unità o data. Confrontali con l'originale. Finché non confermi, non entrano nel grafico né nel PDF.",
        "Check every document. An AI copied these values and they may be wrong: number, decimal point, unit or date. Compare them with the original. Until you confirm, they stay out of the chart and the PDF.") }
    /// Il segno discreto accanto a un valore già controllato, nel dettaglio e nel PDF.
    static func checked(_ day: String, corrected: Bool) -> String { corrected
        ? said("letto dall'IA, corretto e controllato da te il \(day)", "read by the AI, corrected and checked by you on \(day)")
        : said("letto dall'IA, controllato da te il \(day)", "read by the AI, checked by you on \(day)") }
    #endif
    /// Schede e piani riordinati.
    static var text: String { said(
        "Ricontrolla ogni documento. Questo testo l'ha copiato un'IA e può essere sbagliato: esercizi, serie, quantità o giorni. Confrontalo con l'originale. Finché non confermi, non entra fra i tuoi documenti.",
        "Check every document. An AI copied this text and it may be wrong: exercises, sets, amounts or days. Compare it with the original. Until you confirm, it stays out of your documents.") }
    static var confirm: String { said("Ho controllato", "I’ve checked it") }
    static func unread(_ n: Int) -> String { n == 1 ? said("1 punto non si legge: guardalo sull'originale.", "1 spot is unreadable: look at it on the original.") : said("\(n) punti non si leggono: guardali sull'originale.", "\(n) spots are unreadable: look at them on the original.") }
}

/// L'avviso grande, sopra l'elenco. Uno solo per schermata.
struct DocNoticeView: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(t.ink).accessibilityHidden(true)
            Text(verbatim: text).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16).background(t.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14)).accessibilityElement(children: .combine)
    }
}
