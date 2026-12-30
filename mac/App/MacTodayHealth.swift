#if os(macOS) || !WC_STORE
import SwiftUI

/// Salute in Oggi: ciò che è in arrivo, le ultime cose registrate e, se avanza posto, due azioni. Solo nomi e date, mai un valore:
/// lo schermo di Oggi lo vedono anche altri. Nessun commento e nessuna scadenza passata.
struct MacTodayHealthTile: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme

    struct Row: Identifiable {
        enum Kind { case visit, deadline, doses, labs, document, measure, note, addVisit, addDocument
            var action: Bool { self == .addVisit || self == .addDocument }
        }
        let kind: Kind, id: String, title: String, when: String
        var row = 0, item: String?
    }

    // MARK: Che cosa c'è

    /// Visite e scadenze insieme, in ordine di data: da adesso in poi, comprese quelle di oggi non ancora passate.
    @MainActor static func next(_ core: CoreStore) -> [HealthAgendaItem] {
        let today = String(core.today.prefix(10)), now = core.nowTime
        return HealthAgendaItem.open(core).filter { x in
            guard !x.late, !x.when.isEmpty else { return false }
            guard x.visit, x.when.prefix(10) == today else { return true }
            let at = MacFmt.time(x.when)
            return at.isEmpty || at >= now
        }
    }
    @MainActor static func exists(_ core: CoreStore) -> Bool { !next(core).isEmpty || !recent(core).isEmpty }
    @MainActor static func coming(_ core: CoreStore) -> [Row] {
        var out = next(core).prefix(4).map { Row(kind: $0.visit ? .visit : .deadline, id: $0.id, title: $0.title, when: when($0, core.today), row: $0.row) }
        // Farmaci e integratori si vedono in Oggi solo se la persona ha aggiunto «Da prendere oggi». Qui solo l'orario, senza nomi.
        let w = DeskWidget("health.dosi", extra: [.small])
        if !DeskBoards.shared.layout("today", [w]).shown([w]).isEmpty, let d = Doses.day(core, core.today).first(where: { $0["time"].str >= core.nowTime && $0["marks"].array.isEmpty }) {
            out.append(Row(kind: .doses, id: "dosi", title: L10n.s("Da prendere oggi"), when: d["time"].str))
        }
        return out
    }
    /// L'ultimo gruppo di esami, l'ultimo documento e l'ultima fra misure e note: di ognuno il nome e la data. Il testo di una nota non si mostra.
    @MainActor static func recent(_ core: CoreStore) -> [Row] {
        let today = String(core.today.prefix(10))
        func past(_ d: String) -> Bool { !d.isEmpty && d.prefix(10) <= today }
        var out: [(at: String, row: Row)] = []
        func add(_ kind: Row.Kind, _ id: String, _ title: String, _ at: String, row: Int = 0, item: String? = nil) {
            out.append((String(at.prefix(10)), Row(kind: kind, id: id, title: title, when: HealthDays.short(at, today: core.today), row: row, item: item)))
        }
        if let s = LabSeries.recent(LabSeries.all(core).filter { past($0.last["date"].str) }).first { add(.labs, "esami", L10n.s("Esami del sangue"), s.last["date"].str) }
        if let d = core.get("health.documents.list").array.filter({ past($0["date"].str) }).max(by: { $0["date"].str < $1["date"].str }) { add(.document, "documento", d["title"].str, d["date"].str, row: d["id"].int ?? 0) }
        let measure = HealthSeries.all(core).filter { past($0.rows[0].at) }.max { $0.rows[0].at < $1.rows[0].at }
        let note = core.get("health.journal.list").array.filter { past($0["at"].str) }.max { $0["at"].str < $1["at"].str }
        if let note, note["at"].str > measure?.rows[0].at ?? "" { add(.note, "nota", L10n.s("Nota di Salute"), note["at"].str, row: note["id"].int ?? 0) }
        else if let measure { add(.measure, "misura", L10n.s(measure.kind.label), measure.rows[0].at, item: measure.id) }
        return out.enumerated().sorted { ($1.element.at, $0.offset) < ($0.element.at, $1.offset) }.map(\.element.row)
    }
    @MainActor private static var actions: [Row] {
        [Row(kind: .addVisit, id: "piu-visita", title: L10n.s("Aggiungi una visita"), when: L10n.s("Data, luogo e che cosa portare")),
         Row(kind: .addDocument, id: "piu-documento", title: L10n.s("Aggiungi un documento"), when: L10n.s("Un PDF o una foto"))]
    }
    private static func when(_ x: HealthAgendaItem, _ today: String) -> String {
        if x.month { return CoreStore.dayFormatter.date(from: x.when.prefix(7) + "-01").map { Fmt.italian("MMMM yyyy").string(from: $0) } ?? x.when }
        guard x.when.prefix(10) == today.prefix(10) else { return Fmt.date(String(x.when.prefix(10)), .short) }
        let at = x.visit ? MacFmt.time(x.when) : ""
        return at.isEmpty ? L10n.s("Oggi") : "\(L10n.s("Oggi")), \(at)"
    }

    // MARK: Quante righe

    static let line: CGFloat = 40, act: CGFloat = 54, head: CGFloat = 28
    /// Che cosa si mostra. `side`: due colonne.
    struct Plan: Equatable {
        var next = 0, recent = 0, acts = 0, side = false
        var titled: Bool { next > 0 && recent > 0 }
        var height: CGFloat {
            let h = titled ? MacTodayHealthTile.head : 0, l = MacTodayHealthTile.line, a = MacTodayHealthTile.act * CGFloat(acts)
            guard side else { return CGFloat(next + recent) * l + h * 2 + a }
            return next == 0 || recent == 0 ? max(CGFloat(next + recent) * l, a) : max(CGFloat(next) * l, CGFloat(recent) * l + a) + h
        }
    }
    /// Quante righe stanno in `room`, nell'ordine deciso: in arrivo, di recente, azioni. Senza `room`, quelle che il riquadro chiede per sé: al
    /// massimo cinque voci, così da solo non allunga chi gli sta accanto.
    static func plan(_ next: Int, _ recent: Int, side: Bool, room: CGFloat?) -> Plan {
        var p = Plan(side: side)
        func fits(_ q: Plan) -> Bool { room.map { q.height <= $0 + 0.5 } ?? (side ? true : q.next + q.recent <= 5) }
        func grow(_ key: WritableKeyPath<Plan, Int>, _ most: Int) { while p[keyPath: key] < most { var q = p; q[keyPath: key] += 1; guard fits(q) else { return }; p = q } }
        grow(\.next, next); grow(\.recent, recent)
        if room != nil { grow(\.acts, 2) }
        return p
    }

    // MARK: Disegno

    var body: some View {
        let next = Self.coming(core), recent = Self.recent(core), side = cell.inside > 560
        DeskTile(icon: "health", title: "Salute", area: .health, action: ("Apri", "Apri Salute", { nav.show(.healthOverview) })) {
            if DeskTouch.least > 0 {
                // Una colonna che scorre: niente vicini da pareggiare, si vede tutto. Con poche voci anche le azioni.
                rows(Plan(next: next.count, recent: recent.count, acts: next.count + recent.count < 3 ? 2 : 0, side: side), next, recent)
            } else {
                let own = Self.plan(next.count, recent.count, side: side, room: nil).height
                GeometryReader { g in rows(Self.plan(next.count, recent.count, side: side, room: max(g.size.height, own)), next, recent) }
                    .frame(minHeight: own, idealHeight: own, maxHeight: .infinity)
            }
        }
    }
    @ViewBuilder private func rows(_ p: Plan, _ next: [Row], _ recent: [Row]) -> some View {
        let a = Array(next.prefix(p.next)), b = Array(recent.prefix(p.recent)), c = Array(Self.actions.prefix(p.acts))
        if p.side {
            HStack(alignment: .top, spacing: 32) {
                if p.titled { block("In arrivo", a); block("Di recente", b + c) }
                else { block(nil, a + b); if !c.isEmpty { block(nil, c) } }
            }.frame(maxWidth: .infinity, alignment: .top)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if p.titled { block("In arrivo", a); block("Di recente", b + c) } else { block(nil, a + b + c) }
            }.frame(maxWidth: .infinity, alignment: .top)
        }
    }
    private func block(_ title: String?, _ list: [Row]) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return VStack(alignment: .leading, spacing: 0) {
            if let title { Text(L10n.s(title)).deskType(.note, .semibold).foregroundStyle(t.sub).deskHeight(Self.head, .bottomLeading).accessibilityAddTraits(.isHeader) }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                Group { if r.kind.action { action(r, t) } else { entry(r, t) } }.overlay(alignment: .top) { if i > 0 { DeskLine() } }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private func entry(_ r: Row, _ t: CraftTheme) -> some View {
        Button { open(r) } label: {
            HStack(spacing: 12) {
                CraftIcon(name: Self.icon(r.kind), size: 19).foregroundStyle(t.accent(.health)).frame(width: 24).accessibilityHidden(true)
                DeskPair { Text(verbatim: r.title).deskType(.body, .medium).deskName().multilineTextAlignment(.leading) }
                    second: { Text(verbatim: r.when).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize() }
            }.frame(maxWidth: .infinity).deskHeight(max(Self.line, DeskTouch.least)).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).help(r.title)
            .accessibilityLabel([r.kind == .visit ? L10n.s("Visita") : r.kind == .deadline ? L10n.s("Scadenza") : r.kind == .document ? L10n.s("Documento") : "", r.title, r.when].filter { !$0.isEmpty }.joined(separator: ", "))
    }
    private func action(_ r: Row, _ t: CraftTheme) -> some View {
        Button { open(r) } label: {
            HStack(spacing: 12) {
                CraftIcon(name: Self.icon(r.kind), size: 19).foregroundStyle(t.accent(.health)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) { Text(verbatim: r.title).deskType(.body, .medium); Text(verbatim: r.when).deskType(.note).foregroundStyle(t.sub).lineLimit(1) }
                Spacer(minLength: 4)
                CraftIcon(name: "chev", size: 14).foregroundStyle(t.sub)
            }.deskHeight(Self.act).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(r.title).accessibilityHint(r.when)
    }
    static func icon(_ k: Row.Kind) -> String {
        switch k { case .visit, .addVisit: return "calendar"; case .deadline: return "flag"; case .document, .addDocument: return "doc"; case .labs: return "flask"; case .note: return "pencil"; case .measure, .doses: return "health" }
    }
    private func open(_ r: Row) {
        switch r.kind {
        case .visit: nav.ask(.appointment(r.row))
        case .deadline: nav.ask(.deadline(r.row))
        case .addVisit: nav.ask(.visit)
        case .doses: health { $0.adding = .doses(0) }
        case .labs: health { $0.adding = .all(.labs) }
        case .measure: health { $0.item = r.item; $0.adding = .all(.measures) }
        case .note: health { $0.adding = .note(r.row) }
        case .document: health { $0.adding = .document(r.row, nil, visit: nil) }
        case .addDocument: health { $0.adding = .document(0, nil, visit: nil) }
        }
    }
    private func health(_ then: @escaping (HealthSpot) -> Void) { DeskUnfold.shared.leave { nav.show(.healthOverview); then(HealthSpot.shared) } }
}
#endif
