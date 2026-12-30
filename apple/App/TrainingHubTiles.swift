import SwiftUI

// Le quattro sezioni di Allenamento accanto alla seduta: Timer, Stretching, Corsa, Misure.
// Ognuna ha il suo ingresso e la sua schermata; la seduta di oggi resta in cima all'ingresso.
struct TrainingHubTiles: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter

    var body: some View {
        let timerOn = !core.taGet("timer2").isNull, stretchOn = !core.taGet("stretch").isNull, runOn = !core.taGet("run").isNull
        let k = core.get("training.stretch.consistency", ["date": core.today])
        let week = core.get("training.history.week", ["date": core.today])
        let weight = core.get("training.body.summary")["weight"]["latest"]
        let km = (week["distance_m"].double ?? 0) / 1000
        let tiles: [(String, String, String, String, String)] = [
            ("timer", "Timer", timerOn ? L10n.s("In corso") : L10n.s("AMRAP, EMOM, Tabata"), "timer", "timer"),
            ("stretch", "Stretching", stretchOn ? L10n.s("In corso") : ((k["days_28"].int ?? 0) > 0 ? String(localized: "\(k["days_28"].int ?? 0) giorni su 28") : L10n.s("Routine pronte")), "body", "stretch"),
            ("corsa", "Corsa", runOn ? L10n.s("In registrazione") : (km > 0 ? String(localized: "\(Fmt.n(km, digits: 1)) km questa settimana") : L10n.s("Registra e piano")), "flag", "corsa"),
            ("misure", "Misure", weight.isNull ? L10n.s("Peso, misure, foto") : "\(Fmt.n(weight["value"].double, digits: 1)) kg", "scale", "misure"),
        ]
        VStack(alignment: .leading, spacing: 0) {
            Text("Strumenti").taFont(16, .semibold).padding(.leading, 5).padding(.top, 18).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(tiles, id: \.0) { tile in
                    Tile(title: tile.1, subtitle: tile.2, icon: tile.3, live: tile.2.hasPrefix("In ")) { router.open(tile.4) }
                }
            }.padding(.top, 8)
        }
    }

    private struct Tile: View {
        let title: String, subtitle: String, icon: String, live: Bool
        let action: () -> Void
        var body: some View {
            TAThemed { t in
                Button(action: action) {
                    VStack(alignment: .leading, spacing: 8) {
                        CraftIcon(name: icon, size: 22).foregroundStyle(t.taTrain)
                            .frame(width: 40, height: 40)
                            .background(t.surface, in: RoundedRectangle(cornerRadius: 12))
                            .background(t.taTrain.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(title)).taFont(17, .semibold)
                            Text(L10n.s(subtitle)).taFont(13).foregroundStyle(live ? t.taTrain : t.sub).multilineTextAlignment(.leading).lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14).frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.taShadowColor, radius: t.taShadowRadius, y: 3))
                    .overlay { if live { RoundedRectangle(cornerRadius: 22).strokeBorder(t.taTrain.opacity(0.30), lineWidth: 1) } }
                    .contentShape(RoundedRectangle(cornerRadius: 22))
                }.buttonStyle(TAPressStyle()).accessibilityElement(children: .combine).accessibilityLabel("\(L10n.s(title)). \(L10n.s(subtitle))")
            }
        }
    }
}
