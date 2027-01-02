import SwiftUI

// «Diario»: la nota veloce nella testata e cinque widget. «Come va oggi?» è sempre di oggi; il giorno che si rilegge
// è uno, `nav.mindOffset`: lo muovono «Rileggi», il suo foglio e ⌘[ ⌘]. Ciò che si scrive di nuovo nasce sempre oggi.
// I widget stanno in MacJournalTiles.swift. Ciò che un widget nascosto non mostra più si apre da «Altro».

struct MacJournalPage: View {
    enum Place { case kept }
    /// Dove si arriva da un collegamento vecchio; nullo, dall'inizio.
    var at: Place?
    /// Apre la propria IA accanto, sul Diario. Nullo: il comando non c'è.
    var ask: (() -> Void)?
    @ObservedObject private var open = OpenDrafts.shared
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var boards = DeskBoards.shared
    @State private var editor: PsycheEditor?
    @State private var session: Meditation.Session?
    @State private var sheet: MacJournalSheet.Kind?
    /// Il riquadro in cui si apre la voce o la pausa.
    @State private var home = "scrivi"
    @AppStorage(TimeSpan.key) private var span = TimeSpan.week.rawValue
    /// Si sta correggendo il check-in di oggi.
    @State private var editing = false
    /// Il check-in di oggi, chiesto mentre il suo widget è nascosto: si vede finché non è salvato o chiuso.
    @State private var called = false

    static let widgets = [DeskWidget("tempo", .wide), DeskWidget("checkin", .high), DeskWidget("scrivi", .tall, .large), DeskWidget("medita", .small, .wide), DeskWidget("rileggi", .small, .wide), DeskWidget("risposte", .full)]
    private static let names = ["tempo": "Tempo per te", "checkin": "Come va oggi?", "scrivi": "Scrivi", "medita": "Medita", "rileggi": "Rileggi", "risposte": "I tuoi check-in"]
    private var date: String { MacFmt.shift(core.today, days: nav.mindOffset) }
    /// Senza il suo widget, il check-in di oggi compare in cima quando lo si chiede.
    private var noCheckin: Bool { boards.layout(CraftArea.mind.rawValue, Self.widgets).hidden.contains("checkin") }
    private var asks: (() -> Void)? { AIPermits(core: core).has("mind", .read) ? ask : nil }

    var body: some View {
        ScrollViewReader { proxy in
            // La frase di aiuto sta sotto il titolo: resta anche con tutti i widget nascosti.
            DeskBoardPage(area: .mind, title: "Diario", caption: L10n.s("Se stai male, contatta qualcuno di fiducia o i servizi di emergenza."), place: .mind, widgets: Self.widgets,
                          name: { L10n.s(Self.names[$0] ?? $0) }, lead: notice, summon: editor != nil || session != nil ? home : sheet?.home ?? (called ? "checkin" : nil), trail: { Group { more(proxy) }.deskPart(.head) }) { id, cell in
                // Ognuno è alto quanto ciò che contiene; il grafico dichiara la sua altezza.
                tile(id, cell)
                    .deskUnfold(item: here($sheet, id) { $0.home }, title: Self.names[id] ?? "Diario") { k in
                        MacJournalSheet(kind: k, checkinHere: noCheckin, ask: asks) { nav.mindOffset = 0; if noCheckin { called = true }; editing = true }
                    }
                    .deskUnfold(item: here($editor, id) { _ in home }, title: Self.names[id] ?? "Diario") { MacPsycheEntryEditor(editor: $0) }
                    .deskUnfold(item: here($session, id) { _ in home }, title: "Meditazione guidata") { MeditationSheet(session: $0) }
                    .deskSnug()
            }
            .onAppear { if at == .kept { sheet = .kept }; take(proxy); takeJournal() }
            .onChange(of: nav.journal != nil) { _, on in if on { takeJournal() } }
            .onChange(of: editing) { _, on in if !on { called = false } }
            .onChange(of: nav.pending) { take(proxy) }
        }
    }
    /// Ciò che si apre nel riquadro `id`.
    private func here<T>(_ b: Binding<T?>, _ id: String, _ home: @escaping (T) -> String) -> Binding<T?> {
        Binding(get: { b.wrappedValue.flatMap { home($0) == id ? $0 : nil } }, set: { b.wrappedValue = $0 })
    }
    /// Un riquadro già aperto si chiude prima; con modifiche non salvate decide la persona.
    private func show(_ k: MacJournalSheet.Kind) { DeskUnfold.shared.leave { sheet = k } }

    @ViewBuilder private func tile(_ id: String, _ cell: DeskCell) -> some View {
        switch id {
        // Sul telefono il riquadro si adatta a ciò che contiene: i quadretti dei giorni ci sono sempre, come sul Mac.
        case "tempo": MacJournalTile(icon: "week", title: "Tempo per te", trail: { if DeskTouch.least == 0 { DeskSegment(selection: $span, options: TimeSpan.allCases.map { ($0.rawValue, $0.title) }) } }) { TimeForYou(wide: cell.inside > 480, short: !cell.tall && DeskTouch.least == 0) }
        case "checkin": MacJournalCheckin(date: core.today, saved: core.get("mind.checkin.get", ["date": core.today])["checkin"], editing: $editing, cell: cell).id("\(core.today) \(open.era)")
        case "scrivi": MacJournalTile(icon: "pencil", title: "Scrivi", trail: { EmptyView() }) { MacJournalWriteRows(detail: cell.span == .large) { write($0) } }
        case "medita": MacJournalMeditateTile(cell: cell, start: start) { show(.pauses) }
        case "rileggi": MacJournalRereadTile(date: date, cell: cell, ask: asks, go: { nav.mindDay($0, core) }, open: { e in DeskUnfold.shared.leave { home = "rileggi"; editor = PsycheEditor.reading(e, core) } }, day: { show(.day) }, search: { show(.search) })
        default: MacJournalAnswersTile(cell: cell)
        }
    }
    /// L'avviso che il Diario non si sincronizza: decide lui se mostrarsi, qui si evita solo uno spazio vuoto.
    private var notice: AnyView? {
        let choice = core.get("privacy.get")["choices"].array.first { $0["purpose"].str == "journal" }
        return choice.map { $0["granted"].bool } == false ? AnyView(PsycheSyncNotice()) : nil
    }

    @ViewBuilder private func more(_ proxy: ScrollViewProxy) -> some View {
        if called { Button("Nascondi \(L10n.s("Come va oggi?"))") { editing = false; called = false } }
        Menu {
            Button("Check-in di oggi") { checkin(proxy) }
            Menu("Scrivi") {
                ForEach(JournalPractice.writing) { p in Button(p.title) { write(p.prompt) } }
                Divider()
                Button("Promemoria") { show(.write) }
            }
            Button("Medita o fai una pausa") { show(.pauses) }
            Divider()
            Button("Rileggi un giorno") { show(.day) }
            Button("Cerca nel Diario") { show(.search) }
            if let asks { Button("Rileggi con la tua IA", action: asks) }
            Button("I tuoi check-in") { show(.answers) }
            if JournalKept.hasAny(core) { Button("Ciò che avevi già scritto") { show(.kept) } }
        } label: { DeskOther() }.accessibilityLabel("Altro")
    }

    private func checkin(_ proxy: ScrollViewProxy) {
        DeskUnfold.shared.leave {
            nav.mindOffset = 0
            if noCheckin { called = true }
            editing = true; scroll(proxy, "checkin")
        }
    }
    /// Dopo un giro: la pagina deve prima avere l'altezza nuova.
    private func scroll(_ proxy: ScrollViewProxy, _ id: String) { DispatchQueue.main.async { proxy.scrollTo("widget-\(id)", anchor: .center) } }
    private func take(_ proxy: ScrollViewProxy) {
        guard let g = nav.take({ $0 == .checkin || $0 == .write }) else { return }
        if g == .checkin { checkin(proxy) } else { write("journal.free") }
    }
    private func takeJournal() {
        guard let g = nav.journal else { return }
        nav.journal = nil
        switch g { case .write(let k): write(k); case .pause(let p): if let p { start(p) } else { show(.pauses) } }
    }
    private func write(_ key: String, in id: String = "scrivi") { DeskUnfold.shared.leave { nav.mindOffset = 0; home = id; editor = PsycheEditor.writing(key, core) } }
    private func start(_ p: MacJournalPause) {
        guard let s = p.session else { write(p.id, in: "medita"); return }
        DeskUnfold.shared.leave { home = "medita"; session = s }
    }
}

private extension MacNavigator {
    /// Il giorno da rileggere: mai oltre oggi.
    func mindDay(_ day: String, _ core: CoreStore) { mindOffset = min(0, MacFmt.daysBetween(core.today, day)) }
}
private extension PsycheEditor {
    /// Una voce nuova, dalla sua chiave di `mind.prompts`.
    @MainActor static func writing(_ key: String, _ core: CoreStore) -> PsycheEditor? { core.get("mind.prompts")["prompts"].array.first { $0["key"].str == key }.map { PsycheEditor(prompt: $0) } }
    @MainActor static func reading(_ e: J, _ core: CoreStore) -> PsycheEditor {
        PsycheEditor(entry: core.get("mind.entries.get", ["id": e["id"].int ?? 0])["entry"], prompts: core.get("mind.prompts")["prompts"].array)
    }
}
/// Una voce e la meditazione, aperte da dentro un altro riquadro del Diario: chiudendo si torna lì.
private struct MacJournalEditors: ViewModifier {
    @Binding var editor: PsycheEditor?
    @Binding var session: Meditation.Session?
    @EnvironmentObject private var core: CoreStore
    func body(content: Content) -> some View {
        content.deskUnfold(item: $editor, title: "Diario") { MacPsycheEntryEditor(editor: $0).environmentObject(core) }
            .deskUnfold(item: $session, title: "Meditazione guidata") { MeditationSheet(session: $0).environmentObject(core) }
    }
}

// MARK: - I fogli

/// Ciò che non sta in un widget: un giorno intero, la ricerca, tutte le pause, i promemoria, il grafico grande, le cose conservate.
struct MacJournalSheet: View {
    enum Kind: String, Identifiable {
        case day, search, write, pauses, answers, kept
        var id: String { rawValue }
        /// Il riquadro in cui si apre.
        var home: String { switch self { case .day, .search, .kept: return "rileggi"; case .write: return "scrivi"; case .pauses: return "medita"; case .answers: return "risposte" } }
    }
    let kind: Kind
    /// Il check-in di oggi si compila qui, perché il suo widget è nascosto.
    let checkinHere: Bool
    let ask: (() -> Void)?
    /// Chiude e porta al check-in di oggi nella pagina.
    let correct: () -> Void
    @ObservedObject private var open = OpenDrafts.shared
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @DeskDismiss() private var dismiss
    @Environment(\.deskPanelToken) private var token
    @State private var editor: PsycheEditor?
    @State private var session: Meditation.Session?
    /// Il giorno di cui si sta correggendo il check-in: cambiando giorno si richiude da solo.
    @State private var editing: String?
    @State private var searching: Bool
    @State private var days = 28

    init(kind: Kind, checkinHere: Bool, ask: (() -> Void)?, correct: @escaping () -> Void) {
        self.kind = kind; self.checkinHere = checkinHere; self.ask = ask; self.correct = correct
        _searching = State(initialValue: kind == .search)
    }
    private var date: String { MacFmt.shift(core.today, days: nav.mindOffset) }
    /// La propria IA si apre nella finestra: prima si chiude il foglio.
    private var asks: (() -> Void)? {
        guard let ask else { return nil }
        return { dismiss(); ask() }
    }
    private var title: String { switch kind { case .day, .search: return "Diario"; case .write: return "Scrivi"; case .pauses: return "Medita o fai una pausa"; case .answers: return "I tuoi check-in"; case .kept: return "Diario" } }
    private var height: CGFloat { switch kind { case .write, .answers: return 470; default: return 640 } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L10n.s(title)).deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Chiudi") { dismiss() }.deskCancel()
            }.padding(.horizontal, token == nil ? 24 : 0).padding(.bottom, 14).padding(.top, token == nil ? 14 : 0)
            ScrollViewReader { proxy in
                if token != nil { VStack(alignment: .leading, spacing: 14) { content(proxy) } }
                else { ScrollView { VStack(alignment: .leading, spacing: 14) { content(proxy) }.padding(.horizontal, 20).padding(.top, 2).padding(.bottom, 24) } }
            }
        }
        .environment(\.deskArea, .mind).deskSheet(width: 720, height: height)
        .modifier(MacJournalEditors(editor: $editor, session: $session))
    }

    @ViewBuilder private func content(_ proxy: ScrollViewProxy) -> some View {
        switch kind {
        case .day, .search: day(proxy)
        case .write: MacCard(area: .mind) { MacJournalWriteRows(detail: true, write: write).deskHeight(330) }
        case .pauses: MacJournalPauseList { p in if let s = p.session { session = s } else { write(p.id) } }
        case .answers: answers
        case .kept: MacCard(area: .mind) { JournalKept(open: true) }
        }
    }
    private func write(_ key: String) { nav.mindOffset = 0; editor = PsycheEditor.writing(key, core) }

    @ViewBuilder private func day(_ proxy: ScrollViewProxy) -> some View {
        let o = core.get("mind.overview", ["date": date]), saved = o["checkin"], today = date == core.today
        if !searching {
            MacCard(area: .mind) { JournalWeek(week: o["week"].array, selected: date, today: core.today) { nav.mindDay($0, core) }.frame(maxWidth: .infinity) }
            // Un check-in salvato si legge nell'elenco del giorno; quello di oggi sta nella pagina, se il suo widget c'è.
            if today ? checkinHere : saved.isNull || editing == date || nav.mindDrafts[date] != nil {
                MacJournalCheckin(date: date, saved: saved, editing: Binding(get: { editing == date }, set: { editing = $0 ? date : nil })).id("\(date) \(open.era)").id("check-in")
            }
        }
        MacJournalReread(date: date, overview: o, searching: $searching, ask: asks, go: { nav.mindDay($0, core) }, open: { editor = PsycheEditor.reading($0, core) }) {
            if today, !checkinHere { dismiss(); correct() } else { editing = date; DispatchQueue.main.async { proxy.scrollTo("check-in", anchor: .top) } }
        }
        if !searching {
            if JournalKept.hasAny(core) { MacCard(area: .mind) { JournalKept() } }
            JournalHelp().padding(.horizontal, 6).padding(.top, 4)
        }
    }
    @ViewBuilder private var answers: some View {
        let span: [String: Any] = ["from": MacFmt.shift(core.today, days: 1 - days), "to": core.today, "limit": 92]
        let rows = core.get("mind.checkin.list", span)["checkins"].array
        MacCard(area: .mind) {
            DeskSegment(selection: $days, options: [(7, "7 giorni"), (28, "28 giorni"), (90, "90 giorni")])
                #if os(iOS)
                .onAppear { days = JournalCurve.days(core) }   // il periodo adatto a quanti check-in ci sono
                #endif
            if rows.isEmpty { DeskEmpty(text: "In questo periodo non ci sono check-in. Quando ne salvi uno, le risposte compaiono qui.") }
            else { JournalChart(checkins: rows, nights: core.get("sleep.list", span).array, days: days, today: core.today) }
        }
    }
}

// MARK: - «Come va oggi?»

/// Aperto se oggi non c'è ancora; salvato, si legge. In un giorno passato vuoto resta una riga: non è un compito rimasto indietro.
/// Con `cell` è il widget; senza, la scheda nel foglio di un giorno. Bozza e salvataggio sono gli stessi.
struct MacJournalCheckin: View {
    let date: String
    let saved: J
    @Binding var editing: Bool
    var cell: DeskCell?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var state = JournalDraft()

    private var today: Bool { date == core.today }
    private var title: String { today ? L10n.s("Come va oggi?") : String(localized: "Com’è andata \(Fmt.italian("EEEE d MMMM").string(from: CoreStore.dayFormatter.date(from: date) ?? Date()))?") }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), sleep = JournalCheckin.sleep(core, date)
        let form = editing || nav.mindDrafts[date] != nil || (saved.isNull && today)
        Group {
            if let cell { tile(cell, form, sleep, t) }
            else {
                MacCard(area: .mind) {
                    JournalHead(title: title) { trail(form, t) }
                    if form { fields(sleep) } else { summary(sleep, t) }
                }
            }
        }
        .animation(CraftMotion.animation(.content), value: form)
        .onChange(of: PsycheDraft(saved, sleep: sleep), initial: true) { _, stored in state.receive(stored, day: date, kept: nav.mindDrafts[date]) }
        .onChange(of: state.draft) { if state.loaded { nav.mindDrafts[date] = state.changed ? state.draft : nil } }
    }

    // MARK: nel widget

    private func tile(_ cell: DeskCell, _ form: Bool, _ sleep: J, _ t: CraftTheme) -> some View {
        let wide = cell.inside > 480
        let shape = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 36)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        return MacJournalTile(icon: "mind", title: title, trail: { JournalBell(practice: .checkin).padding(.trailing, -6) }) {
            VStack(alignment: .leading, spacing: 8) {
                if form {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.draft.sleepWrong ? "Scrivi le ore da 0 a 24 e i minuti da 0 a 59." : "1 è il minimo, 5 il massimo. Puoi saltare ciò che vuoi.").deskType(.note).foregroundStyle(state.draft.sleepWrong ? t.ink : t.sub).fixedSize(horizontal: false, vertical: true)
                        shape {
                            MacJournalScales(answers: $state.draft.answers, live: true, wide: wide, low: cell.height < 500)
                            MacJournalSleepNote(draft: $state.draft, fromHealth: sleep["source"].str == "health", slept: sleep, wide: wide)
                        }
                    }
                    #if os(iOS)
                    // La proposta del telefono, con le parole allineate al bordo del riquadro.
                    SleepProposal(invites: true).padding(.horizontal, -16)
                    #endif
                    actions(fill: !wide).padding(.top, cell.height < 500 ? 0 : 6)
                } else {
                    shape {
                        MacJournalScales(answers: .constant(PsycheDraft(saved).answers), live: false, wide: wide)
                        read(sleep, wide, t)
                    }.accessibilityElement(children: .ignore).accessibilityLabel([JournalCheckin.line(saved, sleep: sleep), saved["note"].str].filter { !$0.isEmpty }.joined(separator: ". "))
                    ViewThatFits(in: .horizontal) { HStack(spacing: 12) { commands; Spacer(minLength: 0); when(t) }; DeskMenus(spacing: 12) { commands } }
                    #if os(iOS)
                    SleepProposal(invites: false).padding(.horizontal, -16)
                    #endif
                }
            }
        }
    }
    private func read(_ sleep: J, _ wide: Bool, _ t: CraftTheme) -> some View {
        let note = saved["note"].str
        return VStack(alignment: .leading, spacing: 0) {
            if !wide { DeskLine() }
            HStack { Text("Ore di sonno").deskType(.body); Spacer(minLength: 8); Text(verbatim: sleep["minutes"].int.map { JournalWords.duration($0) } ?? "—").deskType(.body, .semibold).monospacedDigit() }.deskHeight(38)
            if !note.isEmpty { Text(verbatim: note).deskType(.note).foregroundStyle(t.sub).lineLimit(wide ? 12 : 3).fixedSize(horizontal: false, vertical: true).help(note) }
        }
    }

    // MARK: nella scheda

    @ViewBuilder private func trail(_ form: Bool, _ t: CraftTheme) -> some View {
        HStack(spacing: 8) {
            if !form { when(t); commands }
            if today { JournalBell(practice: .checkin) }
        }
    }
    @ViewBuilder private func summary(_ sleep: J, _ t: CraftTheme) -> some View {
        let line = JournalCheckin.line(saved, sleep: sleep)
        // Il sonno senza check-in è già una riga di «Rileggi», subito sotto: qui non si ripete.
        if saved.isNull { Text("In questo giorno non c’è un check-in.").deskType(.body).foregroundStyle(t.sub) }
        else {
            VStack(alignment: .leading, spacing: 4) {
                if !line.isEmpty { Text(verbatim: line).deskType(.body).fixedSize(horizontal: false, vertical: true) }
                if !saved["note"].str.isEmpty { Text(verbatim: saved["note"].str).deskType(.body).foregroundStyle(t.sub).lineLimit(2) }
            }.accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private func fields(_ sleep: J) -> some View {
        JournalQuestions(draft: $state.draft, sleepFromHealth: sleep["source"].str == "health", slept: sleep)
        actions(fill: false).padding(.top, 4)
    }

    // MARK: comandi

    @ViewBuilder private func when(_ t: CraftTheme) -> some View {
        let at = saved["created_at"].str
        if at.hasPrefix(date) { Text("Salvato alle \(Fmt.time(at))").deskType(.note).foregroundStyle(t.sub).fixedSize() }
    }
    @ViewBuilder private var commands: some View {
        let word = L10n.s(saved.isNull ? "Aggiungi" : today ? "Aggiorna" : "Modifica")
        Button(word) { editing = true }.buttonStyle(.desk).fixedSize().accessibilityLabel("\(word), \(L10n.s("Check-in"))")
        // Quello di oggi non è ripetuto in «Rileggi»: si elimina da qui.
        if today, !saved.isNull { Button("Elimina") { JournalItem.checkin(saved, date).remove(core, day: date) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel("\(L10n.s("Elimina")), \(L10n.s("Check-in"))") }
    }
    private func actions(fill: Bool) -> some View {
        DeskMenus(spacing: 10) {
            Button(action: save) { Text("Salva check-in").frame(maxWidth: fill ? .infinity : nil) }.buttonStyle(.deskPrimary).keyboardShortcut(.return, modifiers: .command)
                .disabled(!state.changed || state.draft.sleepWrong).help("Salva il check-in (⌘Invio)")
            if state.changed || editing && !(saved.isNull && today) {
                Button("Annulla") { state.reset(); nav.mindDrafts[date] = nil; editing = false }.buttonStyle(.desk).fixedSize().help("Torna a ciò che è salvato")
            }
        }
    }

    private func save() {
        guard JournalCheckin.save(core, date, state.draft, was: state.base) else { return }
        state.saved(PsycheDraft(core.get("mind.checkin.get", ["date": date])["checkin"], sleep: JournalCheckin.sleep(core, date)), day: date)
        nav.mindDrafts[date] = nil; editing = false
        AccessibilityNotification.Announcement(L10n.s("Check-in salvato")).post()
    }
}

// MARK: - «Rileggi», nel foglio di un giorno

struct MacJournalReread: View {
    let date: String
    let overview: J
    @Binding var searching: Bool
    let ask: (() -> Void)?
    let go: (String) -> Void
    let open: (J) -> Void
    let checkin: () -> Void
    @State private var text = ""
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        MacCard(area: .mind) {
            JournalHead(title: L10n.s("Rileggi")) {
                if searching { Button("Chiudi la ricerca", action: stopSearch).buttonStyle(.deskLink) }
                else { DeskMenus(spacing: 10) { MacJournalStepper(date: date, go: go); Button("Cerca") { searching = true }.buttonStyle(.deskLink) } }
            }
            if searching { field; if !query.isEmpty { JournalSearch(query: query) { stopSearch(); go($0) } } }
            else {
                JournalDayList(date: date, overview: overview, open: open, checkin: checkin)
                if let ask { Button("Rileggi con la tua IA", action: ask).buttonStyle(.deskLink) }
            }
        }
        .task(id: text) {
            // Si cerca quando la persona smette di scrivere.
            if !text.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            if !Task.isCancelled { query = text.trimmingCharacters(in: .whitespaces) }
        }
    }
    private func stopSearch() { searching = false; text = ""; query = "" }
    private var field: some View {
        TextField("Cerca", text: $text, prompt: Text("Una parola che hai scritto")).textFieldStyle(DeskFieldStyle()).focused($typing)
            .accessibilityLabel("Cerca nel Diario").onAppear { typing = true }
    }
}
