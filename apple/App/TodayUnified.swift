import SwiftUI

// Oggi: la checklist leggera. I dati arrivano da `today.day`; qui solo presentazione.
// I testi di Salute e Psiche stanno in HealthToday.swift e PsycheToday.swift: così la build Store li toglie.

// MARK: - Checklist leggera

/// Poche voci che l'utente spunta a mano. Non è un voto e non alimenta nessun punteggio:
/// serve a chiudere la giornata con calma, anche lasciando voci aperte.
struct TodayChecklistCard: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    let date: String
    let items: [J]
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    static let labels: [String: String] = {
        var l = [
            "diary": "Pasti registrati",
            "workout": "Allenamento o riposo scelto",
            "tomorrow": "Domani è a posto così",
        ]
        #if os(macOS) || !WC_STORE
        l["sleep"] = HealthToday.sleepItem
        #endif
        return l
    }()

    var body: some View {
        CraftCard {
            VStack(alignment: .leading, spacing: 2) {
                Text("Checklist di oggi").todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 4)
                ForEach(items.filter { !(CraftStore.noHealth && $0["item"].str == "sleep") }, id: \.self) { item in row(item) }
            }
        }
    }

    private func row(_ item: J) -> some View {
        let key = item["item"].str
        let done = item["done"].bool
        return Button {
            core.perform("today.checklist.set", ["date": date, "item": key, "done": !done])
        } label: {
            HStack(spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .todayFont(20).foregroundStyle(done ? t.action : t.sub).accessibilityHidden(true)
                Text(L10n.s(Self.labels[key] ?? key)).todayFont(15)
                    .foregroundStyle(done ? t.sub : t.ink)
                    .strikethrough(done)
                Spacer(minLength: 4)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1))
            .accessibilityElement(children: .combine)
            .accessibilityValue(done ? L10n.s("Fatta") : L10n.s("Da fare"))
            .accessibilityHint(done ? L10n.s("Tocca per riaprire") : L10n.s("Tocca per spuntare"))
    }
}
