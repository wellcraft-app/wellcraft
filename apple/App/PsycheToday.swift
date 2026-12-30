import SwiftUI

// Psiche dentro Oggi. Sta in un file `Psyche…` perché la build Store toglie dal pacchetto i testi usati solo qui.

// MARK: - Psiche

/// Psiche in Oggi: check-in fatto o no e roadmap minima del giorno (tipo e ora).
/// Niente valori, note o testi, nessun voto: il dettaglio resta nella sezione Psiche.
/// Un solo pulsante: Psiche è una schermata sola, più scorciatoie porterebbero tutte allo stesso punto.
struct TodayMindCard: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let mind: J
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    static let about = "Check-in e voci di oggi, senza voti"
    static let labels: [String: String] = [
        "journal": "Scrittura", "thought_dump": "Pensiero libero", "gratitude": "Gratitudine",
        "values": "Cosa voglio", "evening": "Prima di dormire", "breathing": "Respiro", "pause": "Pausa",
    ]

    var body: some View {
        CraftCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Diario").todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
                Text(mind["checkin_done"].bool ? L10n.s("Check-in di oggi registrato.") : L10n.s("Check-in di oggi non ancora registrato."))
                    .todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                ForEach(mind["entries"].array, id: \.self) { entry in
                    HStack(spacing: 8) {
                        Text(entry["time"].str).todayFont(13).foregroundStyle(t.sub)
                        Text(L10n.s(Self.labels[entry["kind"].str] ?? entry["kind"].str)).todayFont(15)
                        if let minutes = entry["minutes"].int, minutes > 0 {
                            Text("\(minutes) min").todayFont(13).foregroundStyle(t.sub)
                        }
                        Spacer(minLength: 4)
                    }.accessibilityElement(children: .combine)
                }
                Button { router.select(.mind) } label: {
                    Text("Apri Diario").todayFont(15, .medium).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1))
            }
        }
    }
}
