#if os(macOS) || !WC_STORE
import SwiftUI

// Gli esami che la persona segue: una scelta sola per il riquadro, per i grafici e per le stelle dell'elenco esteso.
// I nomi stanno in una tabella di Salute (`labs.favorites.*`); nelle preferenze solo periodo, vista e filtro.

/// La scelta in vigore. Senza preferiti valgono i primi quattro con più di un valore; se non ce ne sono, i primi quattro.
struct LabPick {
    /// Al posto di un esame da aprire: l'elenco esteso si apre sui grafici, o con il filtro «Preferiti». Le chiavi degli esami hanno sempre «|».
    static let toCharts = "grafici", toStarred = "preferiti"
    let all: [LabSeries], chosen: [LabSeries], ids: Set<String>
    /// La persona non ha ancora scelto.
    let fresh: Bool

    init(_ all: [LabSeries], saved: [String]) {
        let by = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), mine = saved.compactMap { by[$0] }
        self.all = all; fresh = mine.isEmpty
        chosen = mine.isEmpty ? Self.start(all) : mine
        ids = Set(chosen.map(\.id))
    }
    /// Una volta per disegno: chi lo chiede lo passa giù.
    @MainActor init(_ core: CoreStore) { self.init(LabSeries.all(core), saved: core.get("labs.favorites.list").array.map { $0["key"].str }) }

    private static func start(_ all: [LabSeries]) -> [LabSeries] {
        let many = all.filter { $0.rows.lazy.filter(LabSeries.numeric).prefix(2).count > 1 }
        return Array(LabSeries.recent(many.isEmpty ? all : many).prefix(4))
    }
    func starred(_ s: LabSeries) -> Bool { !fresh && ids.contains(s.id) }

    // MARK: Cambiare: sempre una scrittura sola

    enum Write: Equatable { case none, save([String], on: Bool), order([String]) }
    /// Dalla lista. Se la persona parte dai quattro iniziali, quelli diventano suoi insieme al cambiamento.
    func change(_ id: String, _ on: Bool) -> Write {
        guard fresh else { return .save([id], on: on) }
        let now = chosen.map(\.id).filter { $0 != id } + (on ? [id] : [])
        return now.isEmpty ? .none : .save(now, on: true)
    }
    func sorted(_ keys: [String]) -> Write { fresh ? .save(keys, on: true) : .order(keys) }
    func moved(_ id: String, _ by: Int) -> Write {
        var keys = chosen.map(\.id)
        guard let i = keys.firstIndex(of: id), keys.indices.contains(i + by) else { return .none }
        keys.swapAt(i, i + by); return sorted(keys)
    }
    @MainActor func write(_ w: Write, _ core: CoreStore) {
        switch w {
        case .none: break
        case .order(let keys): core.perform("labs.favorites.order", ["keys": keys])
        case .save(let keys, let on):
            let by = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            core.perform("labs.favorites.save", ["items": keys.compactMap { by[$0] }.map { ["name": $0.name, "unit": $0.unit] }, "on": on])
        }
    }
}

enum LabOrder: String { case picked, date, name }

/// Periodo, vista e filtro: preferenze normali, senza nomi di esami.
@MainActor enum LabPrefs {
    // Senza l'animazione del selettore: la scrittura ridisegna tutta la finestra, e a muoversi deve essere solo ciò che cambia.
    private static func still(_ write: () -> Void) { withTransaction(Transaction(animation: nil), write) }

    static func months(_ core: CoreStore) -> Binding<Int> {
        Binding(get: { let n = Int(core.setting("labs.months")) ?? 0; return [6, 12].contains(n) ? n : 0 }, set: { n in still { core.put("labs.months", "\(n)") } })
    }
    static func charts(_ core: CoreStore) -> Binding<Bool> { Binding(get: { core.setting("labs.view") != "list" }, set: { on in still { core.put("labs.view", on ? "charts" : "list") } }) }
    /// Finché la persona non lo cambia: «Preferiti» se ce ne sono.
    static func order(_ core: CoreStore, fresh: Bool) -> Binding<LabOrder> {
        Binding(get: { LabOrder(rawValue: core.setting("labs.filter")) ?? (fresh ? .date : .picked) }, set: { x in still { core.put("labs.filter", x.rawValue) } })
    }
    /// Il primo giorno del periodo; vuoto è tutto.
    static func from(_ months: Int, _ core: CoreStore) -> String {
        months == 0 ? "" : healthDay.string(from: Calendar.current.date(byAdding: .month, value: -months, to: healthDay.date(from: core.today) ?? Date()) ?? Date())
    }
}

/// Il periodo dei grafici, uno per tutti.
struct LabPeriod: View {
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let months = LabPrefs.months(core)
        DeskSegment(selection: months, options: [(6, "6 mesi"), (12, "Un anno"), (0, "Tutto")]).accessibilityLabel("Periodo")
            .animation(CraftMotion.animation(.content), value: months.wrappedValue)
    }
}

// MARK: - Scegliere

/// «N esami scelti»: apre la lista.
struct LabChooser: View {
    let count: Int
    @Binding var open: Bool
    var body: some View {
        let said = count == 1 ? L10n.s("1 esame scelto") : String(localized: "\(count) esami scelti")
        Button { open = true } label: { HStack(spacing: 6) { Text(verbatim: said); CraftIcon(name: "down", size: 12) } }
            .buttonStyle(.desk).fixedSize().accessibilityLabel("Scegli gli esami").accessibilityValue(Text(verbatim: said))
            .modifier(LabPickerAt(open: $open))
    }
}

/// La lista, attaccata a una vista che resta mentre si sceglie: sul Mac accanto, sul telefono in un foglio.
struct LabPickerAt: ViewModifier {
    @Binding var open: Bool
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(isPresented: $open) {
            NavigationStack {
                LabPicker().padding(.horizontal, 16).padding(.top, 8)
                    .navigationTitle("Scegli gli esami").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fatto") { open = false } } }
            }
            .environmentObject(core).presentationDetents([.medium, .large]).presentationBackground(CraftTheme(dark: scheme == .dark).background)
        }
        #else
        content.popover(isPresented: $open, arrowEdge: .bottom) { LabPicker().padding(16).environmentObject(core) }
        #endif
    }
}

struct LabPicker: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var sorting = false
    /// Gli esami scelti all'apertura stanno in cima e lì restano: spuntando, nessuna riga cambia posto sotto il dito.
    @State private var first: [String]?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), pick = LabPick(core)
        VStack(alignment: .leading, spacing: 10) {
            DeskSegment(selection: $sorting, options: [(false, "Scegli"), (true, "Ordine")]).accessibilityLabel("Scegli gli esami")
            if sorting { order(pick, t) } else { choose(pick, t) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        #if os(macOS)
        // Un'altezza sola: né la ricerca né le spunte la cambiano.
        .frame(width: 380, height: min(480, 150 + CGFloat(pick.all.count) * 34))
        #endif
        .foregroundStyle(t.ink).deskControls().environment(\.deskArea, .health)
        .onAppear { if first == nil { first = pick.chosen.map(\.id) } }
    }

    @ViewBuilder private func choose(_ pick: LabPick, _ t: CraftTheme) -> some View {
        let shown = rows(pick)
        TextField("Cerca un esame", text: $query).textFieldStyle(DeskFieldStyle()).accessibilityLabel("Cerca un esame")
        if shown.isEmpty { Text("Nessun esame con questo nome.").deskType(.body).foregroundStyle(t.sub) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { s in
                    Toggle(isOn: Binding(get: { pick.ids.contains(s.id) }, set: { on in let now = LabPick(core); now.write(now.change(s.id, on), core) })) { LabNamed(series: s) }
                        .toggleStyle(DeskCheck()).accessibilityLabel(Text(verbatim: s.spoken)).padding(.vertical, DeskTouch.least > 0 ? 2 : 6)
                        // Un esame solo e nessuna scelta: togliendolo non resterebbe niente da mostrare.
                        .disabled(pick.fresh && pick.chosen.count == 1 && pick.ids.contains(s.id))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.scrollDismissesKeyboard(.immediately)
        if pick.fresh { Text("Finché non scegli, vedi i primi quattro.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
    }
    private func rows(_ pick: LabPick) -> [LabSeries] {
        let top = first ?? pick.chosen.map(\.id), place = Dictionary(top.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let head = pick.all.filter { place[$0.id] != nil }.sorted { (place[$0.id] ?? 0) < (place[$1.id] ?? 0) }
        let all = head + pick.all.filter { place[$0.id] == nil }, q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.name.localizedStandardContains(q) }
    }

    @ViewBuilder private func order(_ pick: LabPick, _ t: CraftTheme) -> some View {
        Text("Trascina per cambiare l’ordine.").deskType(.note).foregroundStyle(t.sub)
        List {
            ForEach(pick.chosen) { s in
                HStack(spacing: 10) {
                    LabNamed(series: s); Spacer(minLength: 0)
                    #if os(macOS)
                    Image(systemName: "line.3.horizontal").foregroundStyle(t.sub).accessibilityHidden(true)
                    #endif
                }
                .frame(minHeight: max(28, DeskTouch.least)).contentShape(Rectangle())
                .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: s.spoken))
                .accessibilityActions {
                    Button("Sposta prima") { step(s.id, -1) }
                    Button("Sposta dopo") { step(s.id, 1) }
                }
                .listRowBackground(Color.clear)
            }
            .onMove { from, to in
                var keys = pick.chosen.map(\.id); keys.move(fromOffsets: from, toOffset: to)
                if keys != pick.chosen.map(\.id) { pick.write(pick.sorted(keys), core) }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        #if os(iOS)
        .environment(\.editMode, .constant(.active))
        #endif
    }
    private func step(_ id: String, _ by: Int) { let now = LabPick(core); now.write(now.moved(id, by), core) }
}

/// Il nome con la sua unità: lo stesso esame in % e in g/dL sono due voci.
private struct LabNamed: View {
    let series: LabSeries
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: series.name).deskType(.body).deskLines(2).multilineTextAlignment(.leading)
            Text(verbatim: LabUnit.shown(series.unit)).deskType(.note).foregroundStyle(DeskSub()).fixedSize()
        }
    }
}

// MARK: - Grafici

/// I grafici in righe uguali, senza una riga con un grafico solo se si può evitare. Le viste restano le stesse quando cambia il numero.
struct LabGrid: Layout {
    let per: Int
    static let across: CGFloat = 28, gap: CGFloat = 20
    /// Quanti per riga e quanti in tutto, dalla sola larghezza: l'altezza del riquadro segue.
    static func plan(_ width: CGFloat, _ count: Int, least: CGFloat = DeskTouch.least > 0 ? 260 : 280) -> (per: Int, shown: Int) {
        let fit = max(1, Int((width + across) / (least + across))), shown = min(count, fit == 1 ? 4 : fit * 3), lines = max(1, (shown + fit - 1) / fit)
        return (max(1, (shown + lines - 1) / lines), shown)
    }
    private func measure(_ width: CGFloat, _ s: Subviews) -> (one: CGFloat, rows: [CGFloat]) {
        let one = max(0, (width - Self.across * CGFloat(per - 1)) / CGFloat(per))
        let rows = stride(from: 0, to: s.count, by: per).map { i in
            s[i..<min(i + per, s.count)].map { $0.sizeThatFits(ProposedViewSize(width: one, height: nil)).height }.max() ?? 0
        }
        return (one, rows)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 300, m = measure(w, subviews)
        return CGSize(width: w, height: m.rows.reduce(0, +) + Self.gap * CGFloat(max(0, m.rows.count - 1)))
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(b.width, subviews)
        var y = b.minY
        for (r, h) in m.rows.enumerated() {
            for i in (r * per)..<min((r + 1) * per, subviews.count) {
                let x = b.minX + CGFloat(i - r * per) * (m.one + Self.across)
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: m.one, height: nil))
            }
            y += h + Self.gap
        }
    }
}

/// Un esame: il titolo apre il suo andamento; sotto il grafico oppure, con un valore solo, il valore e la data.
struct LabPlot: View {
    let series: LabSeries, months: Int, from: String
    let open: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), seen = from.isEmpty ? series.rows : series.rows.filter { $0["date"].str >= from }
        VStack(alignment: .leading, spacing: 8) {
            Button { open(series.id) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: series.name).underline(hover).deskType(.body, .semibold).foregroundStyle(t.accent(.health)).deskName().multilineTextAlignment(.leading)
                    Text(verbatim: LabUnit.shown(series.unit)).deskType(.note).foregroundStyle(t.sub).fixedSize()
                }.frame(minHeight: DeskTouch.least).contentShape(Rectangle())
            }
            .buttonStyle(CraftPressStyle(scale: 1)).onHover { hover = $0 }.help(series.name)
            .accessibilityLabel(Text(verbatim: series.spoken)).accessibilityHint("Mostra i valori registrati").accessibilityAddTraits(.isHeader)
            if let last = seen.last {
                if seen.count > 1, seen.contains(where: LabSeries.numeric) {
                    LabChart(series: series, rows: seen, tint: t.accent(.health)).frame(height: 170).id("\(series.id)-\(months)").transition(.opacity)
                    LabOutside(rows: seen)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: LabSeries.written(last)).deskType(.big, .semibold).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: [HealthFmt.long(last["date"].str), seen.count > 1 ? String(localized: "\(seen.count) valori") : ""].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub)
                    }.accessibilityElement(children: .combine)
                }
            } else { Text("Nessun valore in questo periodo.").deskType(.note).foregroundStyle(t.sub) }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
#endif
