#if os(iOS)
import SwiftUI
import Charts

// Allenamento sul telefono: le schede e i riquadri sono quelli del Mac. Qui sta solo ciò che su un telefono è diverso:
// lo Storico su una colonna, la corsa con il GPS e il timer che continua quando si guarda altro.

/// La scheda aperta: la stessa anche dopo essere passati da un'altra sezione.
struct PhoneTraining: View {
    @ObservedObject private var nav = MacNavigator.shared
    var body: some View {
        let _ = CraftPerf.body("allenamento")
        MacDetail(view: nav.view.area == .training && (nav.view.tabbed || nav.view.isHome) ? nav.view : .trainHome)
            .onAppear { DeskTimer.shared.wake() }
    }
}

/// La corsa che si sta registrando: si vede in ogni scheda di Allenamento e un tocco la riapre.
struct PhoneRunning: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if !core.taGet("run").isNull {
            let t = CraftTheme(dark: scheme == .dark)
            Button { router.open("corsa", area: .training) } label: {
                HStack(spacing: 12) {
                    DeskGlyph(name: "flag", area: .training, size: 32)
                    Text("Corsa in registrazione").deskType(.body, .semibold).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    CraftIcon(name: "chev", size: 14).foregroundStyle(t.sub)
                }.padding(.horizontal, DeskTileMetrics.side).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 56)
                    .background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius)).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine)
        }
    }
}

/// Il timer in corso, sopra la barra, quando si guarda altro.
struct PhoneTimerPill: View {
    @ObservedObject var bar: SectionBar
    @ObservedObject private var timer = DeskTimer.shared
    @ObservedObject private var nav = MacNavigator.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shown = timer.kind != nil && !(bar.area == .training && nav.view == timer.view)
        ZStack {
            if shown {
                let t = CraftTheme(dark: scheme == .dark), p = timer.phase
                Button { nav.show(timer.view) } label: {
                    HStack(spacing: 10) {
                        CraftIcon(name: timer.paused ? "pause" : "timer", size: 17).foregroundStyle(t.accent(.training))
                        Text(p.finished ? L10n.s("Finito") : p.label).deskType(.body, .semibold).lineLimit(1)
                        Text(DeskTimer.text(p.finished ? timer.elapsed : p.remaining ?? p.into)).deskType(.head, .semibold).monospacedDigit().fixedSize()
                    }.foregroundStyle(t.ink).padding(.horizontal, 16).frame(minHeight: 44).background(t.surface, in: Capsule()).overlay(Capsule().strokeBorder(t.rule))
                        .shadow(color: .black.opacity(t.dark ? 0.4 : 0.14), radius: 12, y: 4).contentShape(Capsule())
                }.buttonStyle(CraftPressStyle()).dynamicTypeSize(...DynamicTypeSize.accessibility1).padding(.horizontal, 16)
                    .accessibilityLabel("\(L10n.s("Timer")), \(timer.name)").accessibilityValue(p.finished ? L10n.s("Finito") : p.label).accessibilityHint("Torna al timer")
                    .transition(DeskMotion.calm ? .opacity : .offset(y: 12).combined(with: .opacity))
            }
        }.animation(DeskMotion.pop, value: shown)
    }
}

/// Il posto della barra in basso e, quando si vede, della pastiglia del timer: così i pulsanti fissi delle pagine salgono e non restano sotto.
struct PhoneTimerRoom: View {
    let area: CraftArea
    @ObservedObject private var timer = DeskTimer.shared
    @ObservedObject private var nav = MacNavigator.shared
    var body: some View {
        let pill = timer.kind != nil && !(area == .training && nav.view == timer.view)
        Color.clear.frame(height: SectionTabs.height + (pill ? 54 : 0)).allowsHitTesting(false)
    }
}

/// Più palestre, ciascuna con i suoi attrezzi: il foglio di prima.
struct PhoneGyms: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { TAGymSheet { dismiss() } }
}

// MARK: - Storico

/// Lo Storico del Mac su una colonna: stessi filtri, stesso grafico, stesse righe. Un tocco apre la seduta.
struct PhoneHistory: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var kept = TrainKept.shared
    /// Quante righe: con centinaia di sedute l'elenco intero pesa a ogni apertura.
    @State private var most = 30

    var body: some View {
        DeskBoardPage(area: .training, board: "training.storico", title: "Allenamento", place: .training, widgets: [], name: { $0 }, lead: AnyView(list), trail: { TrainMore() }) { _, _ in EmptyView() }
    }

    private var list: some View {
        let t = CraftTheme(dark: scheme == .dark), tint = t.accent(.training)
        let every = core.get("training.history.brief").array, kind = kept.history, query = kept.query.trimmingCharacters(in: .whitespaces)
        let areas = TrainArea.allCases.filter { a in TrainAreas.on(core, a) || every.contains { $0["area"].str == a.rawValue } }
        let rows = every.filter { (kind == "all" || $0["area"].str == kind) && (query.isEmpty || L10n.s($0["name"].str).localizedCaseInsensitiveContains(query)) }.sorted { $0["started_at"].str > $1["started_at"].str }
        let totals = (kind == "all" || kind == "strength") && query.isEmpty ? core.get("training.totals.days").array : []
        // Un giorno importato che ha anche la sua seduta non si somma due volte.
        let added = totals.filter { $0["counts"].bool }.map { J(["started_at": $0["date"].str, "volume_kg": $0["volume_kg"].double ?? 0]) }
        let bars = Self.weeks(rows + added, today: core.today), week = core.get("training.history.week", ["date": core.today])
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DeskGlyph(name: "calendar", area: .training, size: 32)
                Text("Storico").deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
            }.padding(.bottom, 10)
            Text("Questa settimana: \(week["sessions"].int ?? 0) attività · \(MacFmt.number(week["volume_kg"].double)) kg di volume · \(Fmt.duration(week["duration_s"].int))")
                .deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                CraftIcon(name: "search", size: 16).foregroundStyle(t.sub)
                TextField(L10n.s("Cerca una seduta"), text: $kept.query).textFieldStyle(.plain).deskType(.body).accessibilityLabel("Cerca una seduta")
                if !kept.query.isEmpty {
                    Button { kept.query = "" } label: { CraftIcon(name: "x", size: 14).foregroundStyle(t.sub).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Cancella la ricerca")
                }
            }.padding(.leading, 14).frame(minHeight: 44).background(t.ink.opacity(t.dark ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 12)).padding(.top, 12)
            DeskPick { Picker("Tipo", selection: $kept.history) { Text("Tutte").tag("all"); ForEach(areas) { Text(L10n.s($0.title)).tag($0.rawValue) } } }.fixedSize().padding(.top, 10)
            Text(verbatim: kind == "all" || kind == "strength" ? String(localized: "\(rows.count) sedute · volume \(MacFmt.number(rows.reduce(0) { $0 + ($1["volume_kg"].double ?? 0) })) kg") : String(localized: "\(rows.count) attività"))
                .deskType(.note).foregroundStyle(t.sub).monospacedDigit().padding(.top, 10)
            TotalsNote(days: totals).padding(.top, 4)
            if bars.contains(where: { $0.volume > 0 }) {
                Chart(bars, id: \.start) { w in
                    BarMark(x: .value(L10n.s("Settimana"), MacFmt.moment(w.start) ?? .distantPast, unit: .weekOfYear, calendar: Calendar(identifier: .iso8601)), y: .value(L10n.s("Volume (kg)"), w.volume)).foregroundStyle(tint)
                        .accessibilityLabel(Text(verbatim: "\(L10n.s("Settimana")) \(MacFmt.date(w.start))")).accessibilityValue(Text(verbatim: "\(MacFmt.number(w.volume)) kg"))
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .chartReading(bars.compactMap { w in MacFmt.moment(w.start).map { ChartValue(date: $0.addingTimeInterval(3.5 * 86_400), value: w.volume, text: "\(String(localized: "Settimana del \(MacFmt.date(w.start))")) · \(MacFmt.number(w.volume)) kg") } })
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .drawnOnce().frame(height: 130).padding(.top, 12)
            }
            if rows.isEmpty { DeskEmpty(text: query.isEmpty && kind == "all" ? "Le sedute concluse compaiono qui, con serie e volume." : "Nessuna seduta con questi filtri.").padding(.top, 12) }
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.prefix(most).enumerated()), id: \.element.id) { i, r in if i > 0 { DeskLine() }; line(r, t) }
            }.padding(.top, 8)
            if rows.count > most { Button("Mostra altre sedute") { most += 60 }.buttonStyle(.deskLink) }
        }
        .padding(.horizontal, DeskTileMetrics.side).padding(.vertical, DeskTileMetrics.pad).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius)).dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .onChange(of: kept.history) { _, _ in most = 30 }
    }
    private func line(_ r: J, _ t: CraftTheme) -> some View {
        let area = TrainArea(rawValue: r["area"].str) ?? .strength, sets = r["sets"].int ?? 0, volume = r["volume_kg"].double ?? 0
        let kind = area == .cardio ? L10n.s(CardioSport.of(r["sport"].str).name) : L10n.s(area.title)
        let facts = [sets > 0 ? String(localized: "\(sets) serie") : "", volume > 0 ? "\(MacFmt.number(volume)) kg" : "", (r["distance_m"].double ?? 0) > 0 ? CardioText.mine(r["distance_m"].double ?? 0, r["sport"].str) : "", Fmt.duration(r["duration_s"].int)].filter { !$0.isEmpty }
        return Button {
            LibBridge.shared.workoutId = r["id"].int
            router.open("dettaglio", area: .training)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(r["name"].str)).deskType(.body, .medium).foregroundStyle(t.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: "\(MacFmt.date(r["started_at"].str)) · \(kind)").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    Text(verbatim: facts.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                CraftIcon(name: "chev", size: 14).foregroundStyle(t.sub)
            }.padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 60).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
            .rowSwipe(delete: { UndoCenter.shared.remove(core, "training.workout.delete", ["id": r["id"].int ?? 0], name: L10n.s(r["name"].str)) })
    }
    /// Il volume settimana per settimana, da lunedì; una settimana senza sedute lascia il suo posto vuoto. Al massimo sei mesi: oltre, le barre non si distinguono.
    private static func weeks(_ rows: [J], today: String) -> [(start: String, volume: Double)] {
        let monday = CoreStore.shared.get("training.history.week", ["date": today])["from"].str
        guard !monday.isEmpty else { return [] }
        let n = 26, first = MacFmt.shift(monday, days: -7 * (n - 1))
        var v = [Double](repeating: 0, count: n)
        for r in rows where r["started_at"].str >= first { let i = trainWeek(r, from: first); if v.indices.contains(i) { v[i] += r["volume_kg"].double ?? 0 } }
        let from = v.firstIndex { $0 > 0 } ?? 0
        return (from..<n).map { (MacFmt.shift(first, days: 7 * $0), v[$0]) }
    }
}
#endif
