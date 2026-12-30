#if os(macOS) || !WC_STORE
import SwiftUI

// Panoramica Salute: pannello corpo descrittivo + card misure + trend, ispirata al meccanismo
// MediFlex (corpo che ancora, misure a lato, andamento nel tempo) e ridisegnata da zero con
// palette e componenti Salute esistenti. Nessun asset altrui, nessuna mappa muscolare: il corpo è `HealthBodyMap`.
// Valori registrati e datati, mai interpretati: niente gauge, soglie o score.
// Archivio personale senza finalità clinica, fuori dalla build App Store come il resto di Salute.

/// Sezione «Panoramica» dentro l'ingresso Salute. Legge `health.dashboard` dal core:
/// card solo per i tipi di misura registrati, empty onesto se l'archivio misure è vuoto.
struct HealthDashboardSection: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let d = core.get("health.dashboard")
        if d["empty"].bool {
            HealthCard {
                VStack(alignment: .leading, spacing: 4) {
                    HealthCardHead(title: "Panoramica")
                    Text("Nessuna misura in archivio. Quando ne annoti una, qui la ritrovi con il suo andamento nel tempo.")
                        .healthFont(15).foregroundStyle(p.sub)
                        .padding(.horizontal, 17).padding(.bottom, 14)
                }
            }
        } else {
            HealthCard {
                VStack(alignment: .leading, spacing: 0) {
                    HealthCardHead(title: "Panoramica", count: d["cards"].array.count == 1 ? L10n.s("1 misura") : String(localized: "\(d["cards"].array.count) misure"))
                    HealthBodyMap(marks: d["cards"].array.map { c in
                        .init(id: c["kind"].str, label: L10n.s(HealthKinds.measure(c["kind"].str).label), value: HealthMeasureCard.value(c, c["latest"]) + " " + c["unit"].str)
                    }, callouts: !type.isAccessibilitySize) { router.open("s6:\($0)") }
                        .frame(height: 380)
                        .padding(.horizontal, 17).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(d["cards"].array) { card in
                            Button { router.open("s6:\(card["kind"].str)") } label: {
                                HealthMeasureCard(card: card, today: core.today)
                            }
                            .buttonStyle(CraftPressStyle(scale: 1))
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 14)
                    Text("Valori registrati da te, con la loro data. WellCraft li conserva, non li interpreta.")
                        .healthFont(13).foregroundStyle(p.sub)
                        .padding(.horizontal, 17).padding(.bottom, 14)
                }
            }
        }
    }
}

/// Card di una misura: ultimo valore con data, differenza fattuale dalla registrazione
/// precedente e andamento delle ultime registrazioni. Nessun colore di giudizio.
private struct HealthMeasureCard: View {
    let card: J
    let today: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let meta = HealthKinds.measure(card["kind"].str)
        let latest = card["latest"]
        HStack(alignment: .top, spacing: 12) {
            HealthGlyph(icon: meta.icon, size: 36, iconSize: 20, radius: 11)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(L10n.s(meta.label)).healthFont(15, .semibold)
                    Spacer(minLength: 0)
                    Text(Self.value(card, latest)).healthFont(17, .semibold).monospacedDigit()
                    Text(card["unit"].str).healthFont(13).foregroundStyle(p.sub)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text(dateText(latest)).healthFont(13).foregroundStyle(p.sub)
                    Spacer(minLength: 0)
                    HealthSparkline(points: card["points"].array)
                        .frame(width: 72, height: 22)
                }
                // Su una riga sua: accanto alla data e alla linea andrebbe a capo parola per parola.
                if let delta = deltaText(meta) {
                    Text(delta).healthFont(13).foregroundStyle(p.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(p.tint(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }

    static func value(_ card: J, _ m: J) -> String {
        if card["kind"].str == "pressure" {
            return "\(Fmt.n(m["value"].double, digits: 0))/\(Fmt.n(m["value2"].double, digits: 0))"
        }
        return Fmt.n(m["value"].double, digits: HealthKinds.measure(card["kind"].str).digits)
    }

    private func dateText(_ m: J) -> String {
        HealthFmt.relative(m["at"].string, today: today) ?? HealthFmt.shortDM(m["at"].string)
    }

    /// «−0,5 kg (prima: 8 dic)»: differenza tra due registrazioni. Per la pressione, massima e minima: «−2/+3 mmHg».
    private func deltaText(_ meta: HealthKinds.Measure) -> String? {
        guard let delta = card["delta"].double else { return nil }
        let low = card["kind"].str == "pressure" ? card["delta2"].double : nil
        guard delta != 0 || (low ?? 0) != 0 else { return nil }
        let signed = { (v: Double) in (v > 0 ? "+" : v < 0 ? "−" : "") + Fmt.n(abs(v), digits: meta.digits) }
        let change = signed(delta) + (low.map { "/" + signed($0) } ?? "") + " " + card["unit"].str
        return String(localized: "\(change) (prima: \(HealthFmt.shortDM(card["previous"]["at"].string)))")
    }
}

/// Andamento delle ultime registrazioni: linea nei token Salute, punti reali, nessuna soglia.
/// Con meno di due punti non disegna nulla: un punto solo non è un andamento.
private struct HealthSparkline: View {
    let points: [J]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let values = points.compactMap { $0["value"].double }
        GeometryReader { geo in
            if values.count >= 2, let lo = values.min(), let hi = values.max() {
                let span = max(hi - lo, 0.0001)
                let stepX = geo.size.width / CGFloat(values.count - 1)
                let pts = values.enumerated().map { i, v in
                    CGPoint(x: CGFloat(i) * stepX,
                            y: geo.size.height - 3 - CGFloat((v - lo) / span) * (geo.size.height - 6))
                }
                Path { path in
                    path.move(to: pts[0])
                    pts.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(p.health, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if let last = pts.last {
                    Circle().fill(p.health).frame(width: 6, height: 6).position(last)
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: values.count)
        .accessibilityHidden(true)
    }
}
#endif
