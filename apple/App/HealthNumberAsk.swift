#if os(macOS) || !WC_STORE
import SwiftUI

/// Una misura di Salute scritta come «36.612»: migliaia o decimali? Queste misure non hanno un limite massimo che fermi quella sbagliata,
/// quindi lo dice la persona, come negli Esami. La risposta riscrive il campo in modo che si legga in un modo solo.
struct HealthNumberAsk: View {
    @Binding var text: String
    /// Il numero di partenza: un campo non toccato non si chiede.
    var was: Double?

    static func open(_ text: String, _ was: Double? = nil) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return LabUnclear.unclear(t) && was.map { Fmt.typed($0, digits: 3) != t } ?? true
    }
    static func answer(_ text: String, thousands: Bool) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        return thousands ? t.filter { $0 != "." && $0 != "," } : L10n.isItalian ? t.replacingOccurrences(of: ".", with: ",") : t.replacingOccurrences(of: ",", with: ".")
    }
    var body: some View {
        if Self.open(text, was) {
            let r = LabAsk.readings(text)
            VStack(alignment: .leading, spacing: 6) {
                Text("«\(text.trimmingCharacters(in: .whitespaces))» è \(r.thousands) o \(r.decimals)? Scegli, poi salva.").deskType(.note).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { text = Self.answer(text, thousands: true) } label: { Text(verbatim: r.thousands) }
                    Button { text = Self.answer(text, thousands: false) } label: { Text(verbatim: r.decimals) }
                }.buttonStyle(.desk)
            }.padding(.bottom, 6)
        }
    }
}
#endif
