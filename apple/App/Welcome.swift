import SwiftUI

/// Le parole della pagina di benvenuto, le stesse su Mac e iPhone. BOZZA: il testo va approvato prima della pubblicazione.
enum WelcomeWords {
    static var what: String {
        CraftStore.noHealth ? L10n.s("Allenamento, alimentazione e diario in un posto solo. Registri quello che fai e lo ritrovi quando ti serve.")
            : L10n.s("Allenamento, alimentazione, salute e diario in un posto solo. Registri quello che fai e lo ritrovi quando ti serve.")
    }
    static var yours: String {
        // Nella versione pubblica per iPhone la tua IA lavora solo dal Mac: qui non si promette altro.
        CraftStore.noHealth ? L10n.s("I tuoi dati stanno sui tuoi dispositivi: decidi tu se sincronizzarli o, dal Mac, farli leggere alla tua IA.")
            : L10n.s("I tuoi dati stanno sui tuoi dispositivi: decidi tu se sincronizzarli o farli leggere alla tua IA.")
    }
}

#if os(macOS)
/// Il benvenuto sul Mac: sta nella schermata delle condizioni, prima di esse. Nessuna casella e nessun consenso qui.
struct DeskWelcomePage: View {
    let start: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            VStack(spacing: 18) {
                CraftLogoMark(lineWidth: 9).frame(width: 168, height: 84).accessibilityHidden(true)
                Text("WellCraft").font(.system(size: 40, weight: .semibold)).tracking(-1.4).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, 28)
            .background { LinearGradient(stops: CraftArea.today.bandStops, startPoint: .leading, endPoint: .trailing)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)) }
            VStack(spacing: 14) {
                Text(verbatim: WelcomeWords.what).deskType(.head).lineSpacing(3)
                Text(verbatim: WelcomeWords.yours).deskType(.body).lineSpacing(3).foregroundStyle(t.sub)
                Button("Inizia", action: start).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).padding(.top, 14)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440).padding(.horizontal, 28).padding(.vertical, 40)
        }
    }
}
#endif
