import SwiftUI

// Dettaglio del gestionale Mac: vista del telefono incorporata dove va bene così, tabelle ordinabili dove serve.
// Titolo e azioni stanno nella testata di pagina (DeskStyle.swift), le tabelle sono righe in una scheda bianca, testi mai sotto i 13 pt.

struct MacDetail: View {
    let view: MacView
    var body: some View {
        Group {
            if view.hasBar { page } else { page.deskBar { EmptyView() } }
        }.environment(\.deskView, view).environment(\.deskTitle, view.heading).environment(\.deskArea, view.area.craft).environment(\.deskParent, view.parent)
    }
    @ViewBuilder private var page: some View {
        switch view {
        case .trainHome: MacTrainingPage()
        case .trainStrength, .trainProgress: MacStrengthPage()
        case .trainCardio, .trainRun: MacMovePage(kind: .cardio)
        case .trainSports: MacMovePage(kind: .sports)
        case .trainIntervals, .trainTimers: MacIntervalsPage()
        case .trainMobility: MacMobilityPage()
        case .trainExercises: MacExercisesView()
        case .nutHome, .nutDiary, .nutWeek, .nutHydration, .nutFast: MacNutritionPage()
        #if os(macOS)
        case .moreHome, .aiStatus, .sync: MacSettingsHome()
        #else
        case .moreHome, .aiStatus, .sync: PhoneSettingsHome()
        #endif
        case .todayDay, .todayOverview, .todayWeek, .todayAdherence: MacTodayPage()
        case .trainPrograms: MacProgramsEditor()
        #if os(iOS)
        case .trainHistory: PhoneHistory()
        #else
        case .trainHistory: MacHistoryView()
        #endif
        case .trainLibrary: MacLibraryView()
        case .trainMeasures: MacBodyMeasuresView()
        #if os(iOS)
        // Le schermate del telefono, senza la loro testata: quella dell'area c'è già.
        case .nutFoods, .nutSaved, .nutPlan, .nutShopping, .nutPantry: PhoneNutTab(view: view)
        #else
        case .nutPlan: MacPlanView()
        case .nutFoods: MacFoodsView()
        case .nutSaved: MacSavedView()
        case .nutShopping: MacShoppingView()
        case .nutPantry: MacPantryView()
        #endif
        case .trainDocs: MacDocsView(area: .training)
        case .nutDocs: MacDocsView(area: .nutrition)
        case .trainWorkout: MacWorkoutView()
        case .nutGoals: MacGoalsView()
        case .nutSteps: MacStepsView()
        case .nutTotals: MacDayTotalsView()
        case .trainTotals: MacExerciseTotalsView()
        #if os(macOS) || !WC_STORE
        case .healthOverview, .healthMeasures, .healthAppointments, .healthDeadlines, .healthJournal, .healthAccess, .healthDocuments, .healthConsents: MacHealthPage()
        #else
        case .healthOverview, .healthMeasures, .healthAppointments, .healthDeadlines, .healthJournal, .healthAccess, .healthDocuments, .healthConsents: EmptyView()
        #endif
        case .mindHome, .mindCheckin, .mindWrite: MacJournalWithAI()
        case .mindPlan, .mindPeople: MacJournalWithAI(at: .kept)
        case .aiWritten: MacAIWrittenView()
        case .aiLog: MacAILogView()
        #if os(macOS)
        case .clients: MacClientsView()
        case .review: MacReviewView()
        case .agenda: MacAgendaView()
        #else
        case .clients, .review, .agenda: EmptyView()   // il lato del professionista è solo sul computer
        #endif
        #if os(macOS)
        case .settings: MacSettingsView()
        #else
        case .settings: PhoneSettingsHome()
        #endif
        }
    }
}

struct MacEmptyState: View {
    let icon: String, title: String, text: String
    var note: String? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskArea) private var area
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 10) {
            DeskIcon(name: icon, size: 30).foregroundStyle(t.accent(area)).frame(width: 68, height: 68)
                .background(t.accent(area).opacity(0.12), in: RoundedRectangle(cornerRadius: 20)).padding(.bottom, 4)
            Text(L10n.s(title)).deskType(.big, .semibold)
            Text(L10n.s(text)).deskType(.body).foregroundStyle(t.sub).multilineTextAlignment(.center).frame(maxWidth: 420)
            if let note {
                Text(L10n.s(note)).deskType(.note, .medium).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(t.surface, in: Capsule()).overlay(Capsule().stroke(t.rule))
            }
        }
        .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).background(MacStyle.window)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tabelle ordinabili

/// Riga generica di una tabella: testo da mostrare (`c`) e chiave di ordinamento (`k`) per colonna.
struct MacRecord: Identifiable, Hashable {
    let id: String
    var c: [String]
    var k: [String]
    init(id: String, _ c: [String], sort: [String]? = nil) { self.id = id; self.c = c; self.k = sort ?? c }
    private func text(_ a: [String], _ i: Int) -> String { i < a.count ? a[i] : "" }
    var c0: String { text(c, 0) }; var c1: String { text(c, 1) }; var c2: String { text(c, 2) }
    var c3: String { text(c, 3) }; var c4: String { text(c, 4) }; var c5: String { text(c, 5) }
    var k0: String { text(k, 0) }; var k1: String { text(k, 1) }; var k2: String { text(k, 2) }
    var k3: String { text(k, 3) }; var k4: String { text(k, 4) }; var k5: String { text(k, 5) }
}

/// Tabella nativa con colonne ordinabili (fino a sei). `right` elenca le colonne numeriche, allineate a destra.
struct MacRecordTable: View {
    let columns: [String]
    let records: [MacRecord]
    var right: Set<Int> = []
    var emptyTitle = "Niente da mostrare"
    var emptyText = ""
    var rowAction: (title: String, title2: String, run: (MacRecord) -> Void, isSecond: (MacRecord) -> Bool)?
    @State private var order: [KeyPathComparator<MacRecord>]
    @State private var selection: Set<String> = []
    @Environment(\.colorScheme) private var scheme

    init(columns: [String], records: [MacRecord], right: Set<Int> = [], descending: Bool = false, emptyTitle: String = "Niente da mostrare", emptyText: String = "",
         rowAction: (title: String, title2: String, run: (MacRecord) -> Void, isSecond: (MacRecord) -> Bool)? = nil) {
        self.columns = columns; self.records = records; self.right = right
        self.emptyTitle = emptyTitle; self.emptyText = emptyText; self.rowAction = rowAction
        _order = State(initialValue: [KeyPathComparator(\MacRecord.k0, order: descending ? .reverse : .forward)])
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if records.isEmpty {
                MacEmptyState(icon: "tray", title: emptyTitle, text: emptyText, note: "Nessun dato")
            } else {
                DeskTable(records.sorted(using: order), selection: $selection, sortOrder: $order) {
                    DeskColumn(title(0), sortUsing: KeyPathComparator(\MacRecord.k0)) { r in cell(r.c0, 0) }
                    DeskColumn(title(1), sortUsing: KeyPathComparator(\MacRecord.k1)) { r in cell(r.c1, 1) }
                    DeskColumn(title(2), sortUsing: KeyPathComparator(\MacRecord.k2)) { r in cell(r.c2, 2) }
                    DeskColumn(title(3), sortUsing: KeyPathComparator(\MacRecord.k3)) { r in cell(r.c3, 3) }
                    DeskColumn(title(4), sortUsing: KeyPathComparator(\MacRecord.k4)) { r in cell(r.c4, 4) }
                    DeskColumn(title(5), sortUsing: KeyPathComparator(\MacRecord.k5)) { r in cell(r.c5, 5) }
                    DeskColumn("") { r in
                        if let a = rowAction {
                            Button(L10n.s(a.isSecond(r) ? a.title2 : a.title)) { a.run(r) }.buttonStyle(.deskLink)
                        }
                    }.width(rowAction == nil ? 0 : 110)
                }
                .deskType(.note)
            }
        }
        .background(MacStyle.window)
    }
    private func title(_ i: Int) -> String { i < columns.count ? columns[i] : "" }
    @ViewBuilder private func cell(_ s: String, _ i: Int) -> some View {
        Text(L10n.s(s)).monospacedDigit().frame(maxWidth: .infinity, alignment: right.contains(i) ? .trailing : .leading)
    }
}

enum MacFmt {
    static var it: Locale { L10n.locale }
    static func date(_ iso: String) -> String {
        guard iso.count >= 10 else { return iso }
        let f = DateFormatter(); f.locale = it; f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(iso.prefix(10))) else { return iso }
        f.dateFormat = "d MMM yyyy"; return f.string(from: d)
    }
    /// Giorno, e ora se c'è, di una data del nucleo.
    static func moment(_ iso: String) -> Date? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for (p, n) in [("yyyy-MM-dd'T'HH:mm:ss", 19), ("yyyy-MM-dd HH:mm:ss", 19), ("yyyy-MM-dd'T'HH:mm", 16), ("yyyy-MM-dd HH:mm", 16), ("yyyy-MM-dd", 10)] where iso.count >= n {
            f.dateFormat = p
            if let d = f.date(from: String(iso.prefix(n))) { return d }
        }
        return nil
    }
    static func number(_ v: Double?, _ digits: Int = 0) -> String {
        guard var v else { return "" }
        if v == 0 { v = 0 }   // niente «-0»
        let s = v.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(it))
        if !L10n.isItalian { return v.formatted(.number.precision(.fractionLength(0...digits)).locale(it)) }
        guard abs(v) >= 1000 else { return s }   // «1.320» come sul telefono: il formato italiano non raggruppa le quattro cifre
        let parts = s.split(separator: ",", maxSplits: 1).map(String.init), neg = parts[0].hasPrefix("-"), d = Array(parts[0].filter(\.isNumber))
        let whole = d.enumerated().reduce("") { $0 + ($1.offset > 0 && (d.count - $1.offset) % 3 == 0 ? "." : "") + String($1.element) }
        return (neg ? "-" : "") + whole + (parts.count > 1 ? "," + parts[1] : "")
    }
    /// Chiave di ordinamento numerica che si ordina bene come testo.
    static func key(_ v: Double?) -> String { String(format: "%014.3f", v ?? 0) }
    static func minutes(_ start: String, _ end: String) -> Double? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        for p in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = p
            if let a = f.date(from: String(start.prefix(p.count - (p.contains("'T'") ? 2 : 0)))),
               let b = f.date(from: String(end.prefix(p.count - (p.contains("'T'") ? 2 : 0)))) { return b.timeIntervalSince(a) / 60 }
        }
        return nil
    }
    static func shift(_ iso: String, days: Int) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso), let n = Calendar(identifier: .gregorian).date(byAdding: .day, value: days, to: d) else { return iso }
        return f.string(from: n)
    }
    static func review(_ r: String) -> String {
        switch r { case "unreviewed": return "Non ancora visto da un professionista"; case "reviewed": return "Visto da un professionista"; default: return r }
    }
}

// MARK: - Alimenti

// MARK: - La tua IA

struct MacAIWrittenView: View {
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let list = core.get("training.programs.list").array.filter { !$0["written_by"].str.isEmpty }
        let rows = list.map { p in
            MacRecord(id: p.id, [p["name"].str, String(localized: "Scritto dalla tua IA · \(p["written_by"].str)"), CraftStore.hidesUnfinished ? MacFmt.date(p["created_at"].str) : MacFmt.review(p["review"].str), MacFmt.number(p["days"].double)],
                      sort: [p["name"].str, p["written_by"].str, p[CraftStore.hidesUnfinished ? "created_at" : "review"].str, MacFmt.key(p["days"].double)])
        }
        VStack(alignment: .leading, spacing: 0) {
            Text("Schede e piani scritti dalla tua IA tramite il collegamento. Restano tuoi: li puoi aprire e modificare in «Schede».")
                .deskType(.note).foregroundStyle(DeskSub()).padding(.horizontal, 16).padding(.vertical, 8)
            MacRecordTable(columns: ["Scheda", "Autore", CraftStore.hidesUnfinished ? "Data" : "Stato", "Giorni"], records: rows, right: [3],
                           emptyTitle: "Niente scritto dalla tua IA", emptyText: "Quando la tua IA scrive una scheda, la trovi qui con il segno «Scritto dalla tua IA».")
        }
    }
}


/// Il Diario con «Rileggi con la tua IA»: il comando c'è solo se la tua IA è collegata e può leggere il Diario.
private struct MacJournalWithAI: View {
    var at: MacJournalPage.Place?
    @EnvironmentObject private var core: CoreStore
    #if os(macOS)
    @ObservedObject private var ai = Assistant.shared
    #endif
    var body: some View {
        #if os(macOS)
        MacJournalPage(at: at, ask: ai.available && AIPermits(core: core).has("mind", .read) ? { ai.ask(from: .mind) } : nil)
        #else
        MacJournalPage(at: at, ask: nil)
        #endif
    }
}
