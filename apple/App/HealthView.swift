#if os(macOS) || !WC_STORE
import SwiftUI

// Ingresso dell'area Salute (s1) e primo uso (s9). Valori mostrati e datati, mai interpretati.

/// Radice dell'area (così la chiama CraftRootView). Sull'iPhone è la pagina a una colonna; la vecchia panoramica resta solo dove quella non si compila.
struct HealthView: View {
    var body: some View {
        #if os(iOS) && !WC_STORE
        PhoneHealth()
        #else
        HealthHomeView(forceEmpty: false)
        #endif
    }
}

struct HealthHomeView: View {
    var forceEmpty: Bool
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let _ = CraftPerf.body("salute")
        let p = HealthPalette(dark: scheme == .dark)
        let o = core.get("health.overview", ["date": core.today, "now": HealthFmt.nowISO(core)])
        let empty = forceEmpty || o["empty"].bool
        HealthPage(title: "Salute", root: true, trailingMenu: empty ? nil : AnyView(addMenu)) {
            if empty { firstUse(p) } else { populated(o, p) }
        }
    }

    // MARK: Primo uso (s9)

    @ViewBuilder private func firstUse(_ p: HealthPalette) -> some View {
        HealthEmptyCard(title: "Nessun documento", text: "Aggiungi referti, ricette e certificati. Restano sul telefono.") {
            HealthCTA(title: "Aggiungi il primo documento", icon: "plus", top: 18) { router.show("s2c") }
        }
        HealthCard {
            HealthRows {
                HealthRow(icon: "calendar", title: "Segna un appuntamento", trailing: .chevron, emphasis: true) { router.show("s4b") }
                HealthRow(icon: "bell", title: "Aggiungi una scadenza", trailing: .chevron, emphasis: true) { router.show("s7a") }
                HealthRow(icon: "scale", title: "Annota una misura o una nota", trailing: .chevron, emphasis: true) { router.open("s6") }
            }
        }
    }

    // MARK: Ingresso (s1)

    @ViewBuilder private func populated(_ o: J, _ p: HealthPalette) -> some View {
        let next = o["next_appointment"]
        HealthCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16)) {
            if next.isNull {
                VStack(spacing: 0) {
                    HStack(spacing: 13) {
                        HealthGlyph(icon: "calendar", size: 62, iconSize: 28, radius: 14)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Nessuna visita in arrivo").healthFont(19, .semibold).tracking(-0.4)
                            Text("Segna un appuntamento per prepararlo.").healthFont(15).foregroundStyle(p.sub)
                        }
                        Spacer(minLength: 0)
                    }
                    HealthCTA(title: "Segna un appuntamento", icon: "plus") { router.show("s4b") }
                }
            } else {
                VStack(spacing: 0) {
                    Button { router.open("s4") } label: {
                        HStack(spacing: 13) {
                            HealthDateBox(iso: next["starts_at"].string)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(next["title"].str)).healthFont(19, .semibold).tracking(-0.4)
                                Text(L10n.s(HealthText.near(next["starts_at"].string, today: core.today, then: HealthText.whenPlace(next)))).healthFont(15).foregroundStyle(p.sub)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
                    HealthCTA(title: "Prepara la visita") { router.open("s5:\(next["id"].int ?? 0)") }
                }
            }
        }
        tiles(o, p)
        HealthDashboardSection()
        let dl = o["next_deadline"]
        if !dl.isNull {
            HealthCard {
                HealthRows {
                    HealthRow(icon: HealthKinds.deadlineIcon(kind: dl["kind"].str, title: dl["title"].str), title: dl["title"].str,
                              sub: HealthText.deadlineNear(dl, today: core.today), trailing: .chevron) { router.open("s7") }
                }
            }
        }
        let latest = o["latest_documents"].array
        if !latest.isEmpty {
            HealthCard {
                VStack(spacing: 0) {
                    HealthCardHead(title: "Ultimi documenti")
                    HealthRows {
                        ForEach(latest) { d in
                            HealthRow(icon: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), title: d["title"].str,
                                      sub: "\(HealthFmt.long(d["date"].string)) · \(L10n.kind(d["kind"].str))", trailing: .chevron) { router.open("s3:\(d["id"].int ?? 0)") }
                        }
                    }
                }
            }
        }
    }

    private func tiles(_ o: J, _ p: HealthPalette) -> some View {
        let docs = o["documents_count"].int ?? 0
        let upcoming = o["upcoming_count"].int ?? 0
        let w = o["weight"]
        let consents = o["active_consents"].int ?? 0
        let items: [(String, String, String, String)] = [
            ("folder", "Documenti", docs == 0 ? L10n.s("Vuoto") : docs == 1 ? "1 documento" : String(localized: "\(docs) documenti"), "s2"),
            ("calendar", "Appuntamenti", upcoming == 0 ? L10n.s("Nessuno in arrivo") : String(localized: "\(upcoming) in arrivo"), "s4"),
            ("scale", "Misure", w.isNull ? L10n.s("Nessun valore") : "\(Fmt.n(w["value"].double)) \(w["unit"].str) · \(HealthFmt.relative(w["at"].string, today: core.today) ?? HealthFmt.shortDM(w["at"].string))", "s6"),
            ("shield", "Consensi", consents == 0 ? L10n.s("Nessuno attivo") : consents == 1 ? "1 attivo" : "\(consents) attivi", "s8"),
        ]
        let cols = type.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.flexible(), spacing: 8), GridItem(.flexible())]
        // Chi ha già un consenso attivo deve poterlo rivedere e revocare.
        let shown = items.filter { $0.3 != "s8" || !CraftStore.hidesUnfinished || consents > 0 }
        return LazyVGrid(columns: cols, spacing: 8) {
            ForEach(shown, id: \.1) { it in
                Button { router.open(it.3) } label: {
                    HStack(spacing: 9) {
                        HealthGlyph(icon: it.0)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(it.1)).healthFont(15, .semibold)
                            Text(L10n.s(it.2)).healthFont(13).foregroundStyle(p.sub).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 17).fill(p.surface).shadow(color: p.shadow, radius: 5, y: 3))
                        .contentShape(RoundedRectangle(cornerRadius: 17))
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
            }
        }.padding(.top, 0)
    }

    private var addMenu: some View {
        Menu {
            Button { router.show("s2c") } label: { Label("Nuovo documento", systemImage: "doc.badge.plus") }
            Button { router.show("s4b") } label: { Label("Nuovo appuntamento", systemImage: "calendar.badge.plus") }
            Button { router.show("s6a") } label: { Label("Nuova misura", systemImage: "scalemass") }
            Button { router.show("s6n") } label: { Label("Nuova nota", systemImage: "note.text") }
            Button { router.show("s7a") } label: { Label("Nuova scadenza", systemImage: "bell.badge") }
        } label: { HealthRoundGlyph(icon: "plus") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Aggiungi")
    }
}

/// Riquadro data (.datebox): «gio 10 dic».
struct HealthDateBox: View {
    let iso: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        VStack(spacing: 0) {
            Text(L10n.s(HealthFmt.weekday3(iso)))
            Text(L10n.s(HealthFmt.dayNumber(iso))).healthFont(24, .semibold).lineSpacing(0).lineLimit(1)
            Text(L10n.s(HealthFmt.month3(iso)))
        }.healthFont(13).foregroundStyle(p.health).lineLimit(1).frame(minWidth: 62).fixedSize(horizontal: true, vertical: false).padding(.vertical, 7)
            .background(p.tint(0.09), in: RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
    }
}

/// Testi ricorrenti dell'area.
enum HealthText {
    /// «16:00 · Studio A»
    static func whenPlace(_ ap: J) -> String {
        [HealthFmt.time(ap["starts_at"].string), ap["place"].str].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// «Tra 6 giorni, 16:00 · Studio A»; oltre i 90 giorni resta solo `then`.
    static func near(_ iso: String?, today: String, then: String) -> String {
        HealthFmt.relative(iso, today: today).map { "\($0.capitalizedFirst), \(then)" } ?? then
    }
    /// «Scade tra 9 giorni · 13 dicembre 2026». Oltre i 90 giorni, o con il solo mese, resta la data.
    static func deadlineNear(_ d: J, today: String) -> String {
        guard d["precision"].str != "month", let near = HealthFmt.relative(d["due"].string, today: today) else { return String(localized: "Scade \(deadlineWhen(d, article: true))") }
        return String(localized: "Scade \(near) · \(HealthFmt.long(d["due"].string))")
    }
    /// «12 marzo 2027» oppure «giugno 2029» (data solo a mese) oppure «senza data».
    static func deadlineWhen(_ d: J, article: Bool = false) -> String {
        let due = d["due"].str
        if due.isEmpty { return L10n.s("senza data") }
        if d["precision"].str == "month" { let m = L10n.isItalian ? HealthFmt.monthYear(due).lowercased() : HealthFmt.monthYear(due); return article ? String(localized: "a \(m)") : m }
        return article ? String(localized: "il \(HealthFmt.long(due))") : HealthFmt.long(due)
    }
}
#endif
