import SwiftUI
import Charts

// I widget del Diario. Registrano e mostrano: nessun anello, voto, soglia, media o commento.
// Domande, elenco delle voci, meditazione e grafico hanno qui una versione per lo spazio di un widget; dati e regole sono quelli di JournalPage.swift.

/// La scheda di un widget come `DeskTile`, con più di un comando accanto al titolo.
struct MacJournalTile<Trail: View, Content: View>: View {
    let icon: String, title: String
    @ViewBuilder let trail: Trail
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    private var heading: some View { Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader) }
    var body: some View {
        let below = DeskTouch.least > 0 && type.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DeskGlyph(name: icon, area: .mind, size: 32)
                if !below { heading.lineLimit(1) }
                Spacer(minLength: 6)
                trail
            }.frame(height: 32).padding(.bottom, DeskTileMetrics.head - 32)
            if below { heading.fixedSize(horizontal: false, vertical: true).padding(.bottom, 12) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.vertical, DeskTileMetrics.pad).padding(.horizontal, DeskTileMetrics.side)
        .foregroundStyle(CraftTheme(dark: scheme == .dark).ink).environment(\.deskArea, .mind)
    }
}

// MARK: - «Come va oggi?»

/// Le cinque domande con le risposte da 1 a 5. `live` falso: si leggono soltanto.
struct MacJournalScales: View {
    @Binding var answers: [String: Int]
    let live: Bool, wide: Bool
    /// Due righe di bacheca: caselle più basse, perché fra una domanda e l'altra resti aria.
    var low = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    /// Con il dito le caselle sono alte 44 punti e larghe quasi altrettanto; con i caratteri molto grandi la domanda va sopra.
    private var finger: Bool { DeskTouch.least > 0 }
    private var stacked: Bool { finger && type.isAccessibilitySize }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: finger ? 4 : 7))
        VStack(spacing: finger ? 6 : 0) {
            ForEach(JournalScale.allCases) { s in
                shape {
                    Text(s.title).deskType(.body).lineLimit(stacked ? nil : 2).fixedSize(horizontal: false, vertical: true).frame(width: stacked ? nil : finger ? 104 : 140, alignment: .leading)
                    HStack(spacing: finger ? 4 : 7) { ForEach(1...5, id: \.self) { n in mark(s, n, t) } }
                }.frame(maxHeight: .infinity).accessibilityElement(children: .contain).accessibilityLabel(s.title)
            }
        }
    }
    @ViewBuilder private func mark(_ s: JournalScale, _ n: Int, _ t: CraftTheme) -> some View {
        let on = answers[s.rawValue] == n
        let face = Text(verbatim: "\(n)").deskType(.body, .semibold).foregroundStyle(on ? t.onAction : live ? t.ink : t.sub).frame(maxWidth: .infinity).frame(height: live ? max(low ? 26 : 30, DeskTouch.least) : low ? 26 : 30)
            .background(on ? t.accent(.mind) : t.ink.opacity(live ? (t.dark ? 0.10 : 0.06) : 0), in: RoundedRectangle(cornerRadius: 10))
        if live {
            Button { answers[s.rawValue] = on ? nil : n } label: { face.contentShape(Rectangle()) }
                .buttonStyle(CraftPressStyle()).accessibilityLabel("\(s.title), \(n) su 5").accessibilityAddTraits(on ? .isSelected : [])
        } else { face }
    }
}

/// Ore di sonno e nota da scrivere, sotto le domande o accanto.
struct MacJournalSleepNote: View {
    @Binding var draft: PsycheDraft
    let fromHealth: Bool, slept: J, wide: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            if !wide { DeskLine().padding(.top, 6).padding(.bottom, 4) }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ore di sonno").deskType(.body)
                    if fromHealth { Text("da Salute").deskType(.note).foregroundStyle(t.sub) }
                }.help(fromHealth ? L10n.s("Viene da Salute. Se lo cambi, nel Diario vale quello che scrivi.") : "")
                Spacer(minLength: 4)
                number($draft.hours, t).accessibilityLabel("Ore di sonno, ore")
                Text(verbatim: "h").deskType(.note).foregroundStyle(t.sub).accessibilityHidden(true)
                number($draft.minutes, t).accessibilityLabel("Ore di sonno, minuti")
                Text(verbatim: "min").deskType(.note).foregroundStyle(t.sub).accessibilityHidden(true)
            }.deskHeight(max(38, DeskTouch.least))
            if let gone = SleepTimes.gone(slept, draft) { Text(verbatim: gone).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            note(t).padding(.top, wide ? 20 : 14)
        }
    }
    private func note(_ t: CraftTheme) -> some View {
        HStack(alignment: wide ? .top : .center, spacing: 12) {
            Text("Nota").deskType(.body).padding(.top, wide ? 6 : 0).accessibilityHidden(true)
            TextField("", text: $draft.note, prompt: Text("Se vuoi").foregroundColor(t.sub), axis: .vertical).textFieldStyle(.plain).deskType(.body).lineLimit(wide ? 5 : 1, reservesSpace: wide)
                .padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: DeskTouch.least).background(field(t), in: RoundedRectangle(cornerRadius: 10)).accessibilityLabel("Nota del check-in")
        }
    }
    private func field(_ t: CraftTheme) -> Color { t.ink.opacity(t.dark ? 0.10 : 0.06) }
    private func number(_ v: Binding<String>, _ t: CraftTheme) -> some View {
        TextField("", text: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = String($0.filter(\.isNumber).prefix(2)) })).textFieldStyle(.plain).deskType(.body, .medium).monospacedDigit().multilineTextAlignment(.center)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(width: max(38, DeskTouch.least), height: max(30, DeskTouch.least)).background(field(t), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - «Scrivi»

/// Le cinque voci, ognuna col suo promemoria. `detail`: anche la domanda con cui si apre.
struct MacJournalWriteRows: View {
    let detail: Bool
    let write: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), prompts = detail ? core.get("mind.prompts")["prompts"].array : []
        VStack(spacing: 0) {
            ForEach(Array(JournalPractice.writing.enumerated()), id: \.element) { i, p in
                if i > 0 { DeskLine() }
                HStack(spacing: 4) {
                    Button { write(p.prompt) } label: {
                        HStack(spacing: 12) {
                            JournalIcon(practice: p).foregroundStyle(t.accent(.mind)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title).deskType(.body, .medium).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: DeskTouch.least > 0)
                                if let q = prompts.first(where: { $0["key"].str == p.prompt })?["text"].str { Text(L10n.s(q)).deskType(.note).foregroundStyle(t.sub).multilineTextAlignment(.leading).deskLines(2) }
                            }
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(p.title)
                    JournalBell(practice: p).padding(.trailing, -6)
                }.frame(minHeight: DeskTouch.least > 0 ? nil : detail ? 60 : 52, maxHeight: .infinity)
            }
        }
    }
}

// MARK: - «Medita»

/// Una cosa da fare per fermarsi: la seduta che tocca in un percorso, un respiro o una pausa.
struct MacJournalPause: Identifiable {
    let id: String, title: String, detail: String, icon: String
    var session: Meditation.Session?
    /// Sul telefono la durata sta su una riga sua: col punto in mezzo, andando a capo, il punto resterebbe appeso.
    var about = ""
    var rows: String { session.map { "\(about)\n\(String(localized: "\($0.minutes) min"))" } ?? detail }
    /// Prima i percorsi che in questa versione hanno la voce, poi i respiri e le pause.
    @MainActor static func all(_ core: CoreStore) -> [MacJournalPause] {
        let heard = core.get("mind.entries.list", ["kind": "pause", "limit": 200])["entries"].array.compactMap { $0["prompt"].string }.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let guided = Meditation.paths.compactMap { p -> MacJournalPause? in
            guard let s = Meditation.next(p.id, done: heard) else { return nil }
            let days = Meditation.sessions.filter { $0.path == p.id }, day = (days.firstIndex { $0.id == s.id } ?? 0) + 1
            let about = days.count > 1 ? String(localized: "Giorno \(day) di \(days.count): \(s.title)") : p.about
            return MacJournalPause(id: p.id, title: p.title, detail: about + " · " + String(localized: "\(s.minutes) min"), icon: "mind", session: s, about: about)
        }
        return guided + core.get("mind.prompts")["prompts"].array.filter { ["breathing", "pause"].contains($0["kind"].str) }.map {
            MacJournalPause(id: $0["key"].str, title: L10n.s($0["title"].str), detail: L10n.s($0["text"].str), icon: $0["kind"].str == "pause" ? "pause" : "lungs")
        }
    }
}

struct MacJournalMeditateTile: View {
    let cell: DeskCell
    let start: (MacJournalPause) -> Void
    let all: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), list = MacJournalPause.all(core), side = cell.inside > 480
        let phone = DeskTouch.least > 0, across = cell.inside > 640 ? 2 : 1, rows = side ? cell.rows(36) : phone ? (cell.span == .wide ? 3 : 0) : cell.rows(36, less: 124)
        MacJournalTile(icon: "lungs", title: "Medita", trail: { EmptyView() }) {
            let shape = side ? AnyLayout(HStackLayout(alignment: .top, spacing: 32)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            shape {
                if let p = list.first { next(p, t).frame(width: side ? cell.inside * 0.3 : nil).frame(maxWidth: side ? nil : .infinity, maxHeight: side || phone || rows == 0 ? .infinity : 110, alignment: .leading) }
                if rows > 0 {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .leading), count: across), spacing: 0) {
                        ForEach(Array(list.dropFirst().prefix(rows * across))) { p in row(p, t) }
                    }
                }
            }
        }
    }
    private func next(_ p: MacJournalPause, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(p.title).deskType(.big, .semibold).tracking(-0.6).deskName()
            Text(p.detail).deskType(.note).foregroundStyle(t.sub).deskLines(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            DeskMenus(spacing: 14) {
                Button("Inizia") { start(p) }.accessibilityLabel("\(L10n.s("Inizia")), \(p.title)")
                Button("Tutti i percorsi", action: all)
            }.buttonStyle(.deskLink).fixedSize()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func row(_ p: MacJournalPause, _ t: CraftTheme) -> some View {
        Button { start(p) } label: {
            HStack(spacing: 10) {
                CraftIcon(name: p.icon, size: 18).foregroundStyle(t.accent(.mind)).frame(width: 22)
                Text(p.title).deskType(.body, .medium).multilineTextAlignment(.leading).deskName()
                Spacer(minLength: 4)
                if let s = p.session { Text("\(s.minutes) min").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            }.deskHeight(36).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).help(p.detail).accessibilityLabel(p.title).accessibilityHint(p.detail)
    }
}

/// Tutti i percorsi, i respiri e le pause, nel loro foglio.
struct MacJournalPauseList: View {
    let start: (MacJournalPause) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let list = MacJournalPause.all(core), guided = list.filter { $0.session != nil }
        if !guided.isEmpty { group("Meditazione guidata", guided) }
        group("Respiro e pause", list.filter { $0.session == nil })
    }
    private func group(_ title: String, _ list: [MacJournalPause]) -> some View {
        MacCard(title: title, area: .mind) {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                    DeskRow(title: p.title, detail: DeskTouch.least > 0 ? p.rows : p.detail, first: i == 0) { Button("Inizia") { start(p) }.accessibilityLabel("\(L10n.s("Inizia")), \(p.title)") }
                }
            }
        }
    }
}

// MARK: - «Rileggi»

/// Il giorno che si rilegge: prima, dopo, o scelto dal calendario.
struct MacJournalStepper: View {
    let date: String
    let go: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var choosing = false
    var body: some View {
        let today = date == core.today, words = today ? L10n.s("Oggi") : JournalWords.day(date)
        HStack(spacing: 2) {
            Button { go(MacFmt.shift(date, days: -1)) } label: { CraftIcon(name: "back", size: 16) }.buttonStyle(.deskIcon).help("Giorno precedente").accessibilityLabel("Giorno precedente")
            Button { choosing = true } label: { Text(words).deskType(.body, .semibold).lineLimit(1).fixedSize().padding(.horizontal, 4).frame(minHeight: 30).contentShape(Rectangle()) }
                .buttonStyle(CraftPressStyle()).help("Scegli un giorno").accessibilityLabel("Scegli un giorno").accessibilityValue(words)
                .popover(isPresented: $choosing) { calendar }
            Button { go(MacFmt.shift(date, days: 1)) } label: { CraftIcon(name: "right", size: 16) }.buttonStyle(.deskIcon).disabled(today).help("Giorno successivo").accessibilityLabel("Giorno successivo")
        }
    }
    private var calendar: some View {
        let now = CoreStore.dayFormatter.date(from: core.today) ?? Date()
        return VStack(spacing: 8) {
            DatePicker("Scegli un giorno", selection: Binding(get: { CoreStore.dayFormatter.date(from: date) ?? now }, set: { go(CoreStore.dayFormatter.string(from: $0)); choosing = false }), in: ...now, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            if date != core.today { Button("Torna a oggi") { go(core.today); choosing = false }.buttonStyle(.deskLink) }
        }.padding(14)
        #if os(iOS)
        .frame(minWidth: 320).environment(\.locale, L10n.locale).presentationCompactAdaptation(.popover)
        #endif
    }
}

/// Le ultime cose scritte nel giorno scelto. L'elenco intero, con «Elimina», è nel foglio del giorno.
struct MacJournalRereadTile: View {
    let date: String
    let cell: DeskCell
    let ask: (() -> Void)?
    let go: (String) -> Void
    let open: (J) -> Void
    let day: () -> Void
    let search: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    /// Dalla più recente; il sonno, che non è uno scritto, per ultimo.
    private var items: [JournalItem] {
        let all = JournalItem.day(core.get("mind.overview", ["date": date]), sleep: JournalCheckin.sleep(core, date), reflections: core.get("reflections.list", ["from": date, "to": date, "limit": 200]).array, date: date)
            .filter { !(date == core.today && $0.kind == .checkin) }   // Quello di oggi sta già in «Come va oggi?».
        let written = all.filter { $0.kind == .entry || $0.kind == .checkin }
        return Array(written.reversed()) + all.filter { $0.kind == .reflection } + all.filter { $0.kind == .sleep }
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), wide = cell.inside > 480, list = items
        let fit = max(1, cell.rows(40, less: wide ? 28 : 62)), across = wide ? 2 : 1
        MacJournalTile(icon: "doc", title: "Rileggi", trail: {
            if wide { MacJournalStepper(date: date, go: go).padding(.trailing, 8) }
            Button("Cerca", action: search).buttonStyle(.deskLink).fixedSize()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                if !wide { MacJournalStepper(date: date, go: go).deskHeight(32).padding(.leading, -8) }
                if list.isEmpty { Text(date == core.today ? "Oggi non c’è ancora niente." : "In questo giorno non hai scritto.").deskType(.body).foregroundStyle(t.sub).padding(.top, 6) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .leading), count: across), spacing: 0) {
                    ForEach(Array(list.prefix(fit * across))) { m in row(m, t) }
                }
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { whole; if let ask { Button("Rileggi con la tua IA", action: ask) } }
                    whole
                }.buttonStyle(.deskLink)
            }
        }
    }
    private var whole: some View { Button("Apri il giorno", action: day).fixedSize() }
    private func row(_ m: JournalItem, _ t: CraftTheme) -> some View {
        let words = m.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return Button { if m.kind == .entry { open(m.row) } else { day() } } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: words).deskType(.body, .medium).multilineTextAlignment(.leading).deskName()
                Text(verbatim: [m.detail, m.time].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub).multilineTextAlignment(.leading).deskName()
            }.frame(maxWidth: .infinity, alignment: .leading).deskHeight(40).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("\(L10n.s("Apri")), \(m.spoken)").accessibilityValue(String(words.prefix(200)))
    }
}

// MARK: - «I tuoi check-in»

/// Una linea per domanda nel periodo scelto. Dove manca la risposta la linea si interrompe.
struct MacJournalAnswersTile: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @State private var on: Set<JournalScale> = [.mood]
    #else
    @State private var on: Set<JournalScale> = [.mood, .stress]
    #endif
    #if os(iOS)
    /// Finché non si sceglie un periodo vale quello adatto a quanti check-in ci sono.
    @State private var chosen: Int?
    private var days: Int { get { chosen ?? JournalCurve.days(core) } nonmutating set { chosen = newValue } }
    private var span: Binding<Int> { Binding { days } set: { days = $0 } }
    #else
    @State private var days = 28
    private var span: Binding<Int> { $days }
    #endif
    @State private var picked: String?
    private static let spans = [(7, "7 giorni"), (28, "28 giorni"), (90, "90 giorni")]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let range: [String: Any] = ["from": MacFmt.shift(core.today, days: 1 - days), "to": core.today, "limit": 92]
        let list = core.get("mind.checkin.list", range)["checkins"].array
        let rows = Dictionary(list.map { ($0["date"].str, $0) }, uniquingKeysWith: { a, _ in a })
        MacJournalTile(icon: "week", title: "I tuoi check-in", trail: { period }) {
            if list.isEmpty { DeskEmpty(text: "In questo periodo non ci sono check-in. Quando ne salvi uno, le risposte compaiono qui.") }
            else {
                VStack(alignment: .leading, spacing: 4) {
                    MacJournalPlot(rows: rows, span: JournalChart.span(days, core.today), on: on, tall: cell.tall, picked: $picked).frame(minHeight: DeskTouch.least > 0 ? 170 : 110, idealHeight: DeskTouch.least > 0 ? 170 : 130)
                    // Puntando un giorno, al posto delle linee si leggono le sue risposte.
                    Group { if let picked { reading(picked, rows, t) } else { choice(t) } }.frame(maxWidth: .infinity, alignment: .leading).deskHeight(26)
                }
            }
        }
    }
    @ViewBuilder private var period: some View {
        if cell.inside > 480 { DeskSegment(selection: span, options: Self.spans) }
        else {
            Menu(L10n.s(Self.spans.first { $0.0 == days }?.1 ?? "")) { ForEach(Self.spans, id: \.0) { s in Button(L10n.s(s.1)) { days = s.0 } } }
                .menuStyle(.button).buttonStyle(.deskLink).fixedSize().accessibilityLabel("Periodo")
        }
    }
    private func choice(_ t: CraftTheme) -> some View {
        #if os(iOS)
        // Vanno a capo: una linea spenta fuori dal bordo non si troverebbe.
        LibFlow(spacing: 16) { ForEach(JournalScale.allCases) { s in key(s, t) } }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
        #else
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { ForEach(JournalScale.allCases) { s in key(s, t) } }
            Menu("Scegli le linee") { ForEach(JournalScale.allCases) { s in Toggle(s.title, isOn: Binding(get: { on.contains(s) }, set: { _ in flip(s) })) }.toggleStyle(.automatic) }
                .menuStyle(.button).buttonStyle(.deskLink).fixedSize()
        }
        #endif
    }
    private func flip(_ s: JournalScale) { if on.contains(s) { on.remove(s) } else { on.insert(s) } }
    private func key(_ s: JournalScale, _ t: CraftTheme) -> some View {
        let lit = on.contains(s)
        return Button { flip(s) } label: {
            HStack(spacing: 6) {
                ZStack {
                    Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 20, y: 6)) }.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: s.dash))
                    s.symbol.frame(width: 8, height: 8)
                }.frame(width: 20, height: 12).foregroundStyle(lit ? s.tint(t) : t.edge.opacity(0.6))
                Text(s.title).deskType(.note, lit ? .semibold : .regular).foregroundStyle(lit ? s.tint(t) : t.sub).fixedSize()
            }.deskHeight(26).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).help(L10n.s(lit ? "Nascondi la linea" : "Mostra la linea"))
            .accessibilityLabel("Linea \(s.title)").accessibilityValue(L10n.s(lit ? "Acceso" : "Spento")).accessibilityAddTraits(.isToggle)
    }
    private func reading(_ day: String, _ rows: [String: J], _ t: CraftTheme) -> some View {
        let row = rows[day] ?? J(nil), said = JournalScale.allCases.filter(on.contains).compactMap { s in row[s.rawValue].int.map { "\(s.title) \($0)" } }
        let night = JournalCheckin.sleep(core, day)["minutes"].int.map { "\(L10n.s("Ore di sonno")) \(JournalWords.duration($0))" }
        func line(_ parts: [String]) -> some View { Text(verbatim: "\(JournalWords.day(day)): " + (parts.isEmpty ? L10n.s("nessuna risposta") : parts.joined(separator: " · "))).deskType(.note).foregroundStyle(t.sub).lineLimit(1) }
        return ViewThatFits(in: .horizontal) { line(said + [night].compactMap { $0 }); line(said) }
    }
}

/// Il disegno delle linee, alto quanto lo spazio che c'è. Punti, tratti e segni sono quelli di `JournalChart`.
private struct MacJournalPlot: View {
    let rows: [String: J]
    let span: [String]
    let on: Set<JournalScale>
    let tall: Bool
    @Binding var picked: String?
    @Environment(\.colorScheme) private var scheme

    private func date(_ day: String?) -> Date { day.flatMap { CoreStore.dayFormatter.date(from: $0) } ?? Date() }
    private var ticks: [Date] { let n = DeskTouch.least > 0 ? 3 : span.count == 7 ? 6 : 4; return (0...n).map { date(span[($0 * (span.count - 1)) / n]) } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), first = date(span.first), last = date(span.last)
        Chart {
            if let picked { RuleMark(x: .value(L10n.s("Giorno"), date(picked))).foregroundStyle(t.edge).lineStyle(StrokeStyle(lineWidth: 1)).accessibilityHidden(true) }
            ForEach(JournalScale.allCases.filter(on.contains)) { s in
                ForEach(JournalChart.points(s, rows, span)) { p in
                    #if os(macOS)
                    line(p, s, t)
                    #endif
                    dot(p, s, t)
                }
            }
        }
        .chartXScale(domain: first.addingTimeInterval(-43_200)...last.addingTimeInterval(43_200), range: .plotDimension(startPadding: 10, endPadding: 18))
        .chartYScale(domain: 0.7...5.3).chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: tall ? [1, 2, 3, 4, 5] : [1, 3, 5]) { v in
                AxisGridLine().foregroundStyle(t.rule)
                AxisValueLabel { if let n = v.as(Int.self) { Text(verbatim: "\(n)").deskType(.axis).foregroundStyle(t.sub) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: ticks) { v in
                AxisValueLabel(anchor: DeskTouch.least > 0 && v.index == ticks.count - 1 ? .topTrailing : .top) { if let d = v.as(Date.self) { Text(verbatim: Fmt.italian("d MMM").string(from: d)).deskType(.axis).foregroundStyle(t.sub) } }
            }
        }
        #if os(iOS)
        .chartBackground { JournalCurves(rows: rows, span: span, on: on, proxy: $0) }
        #endif
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    #if os(iOS)
                    .onTapGesture { at in let was = picked; point(at, proxy, g); if picked == was { picked = nil } }
                    #endif
                    .onContinuousHover { phase in if case .active(let at) = phase { point(at, proxy, g) } else { picked = nil } }
                    .accessibilityHidden(true)   // i valori li leggono i punti
            }
        }
        .frame(maxHeight: .infinity)
        .dynamicTypeSize(...(DeskTouch.least > 0 ? DynamicTypeSize.xxLarge : .accessibility5))
        .drawnOnce()
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.s("I tuoi check-in"))
    }
    private func point(_ at: CGPoint, _ proxy: ChartProxy, _ g: GeometryProxy) {
        guard let f = proxy.plotFrame, let d: Date = proxy.value(atX: at.x - g[f].origin.x), let first = span.first, let last = span.last else { return }
        // Il giorno più vicino, dentro il periodo.
        let day = max(first, min(CoreStore.dayFormatter.string(from: d.addingTimeInterval(43_200)), last))
        if picked != day { picked = day }
    }
    private func line(_ p: JournalChart.Point, _ s: JournalScale, _ t: CraftTheme) -> some ChartContent {
        // La serie cambia dopo un giorno senza risposta: la linea non unisce i vuoti.
        LineMark(x: .value(L10n.s("Giorno"), p.day), y: .value(s.title, Double(p.value) + s.nudge), series: .value(L10n.s("Voce"), "\(s.rawValue) \(p.run)"))
            .foregroundStyle(s.tint(t)).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: s.dash))
            .accessibilityHidden(true)
    }
    private func dot(_ p: JournalChart.Point, _ s: JournalScale, _ t: CraftTheme) -> some ChartContent {
        PointMark(x: .value(L10n.s("Giorno"), p.day), y: .value(s.title, Double(p.value) + JournalCurve.nudge(s, on)))
            .symbol(s.symbol).symbolSize(span.count > 28 ? 14 : tall ? 44 : 26).foregroundStyle(s.tint(t))
            .accessibilityLabel(Text(verbatim: "\(s.title), \(Fmt.date(CoreStore.dayFormatter.string(from: p.day)))")).accessibilityValue(Text("\(p.value) su 5"))
    }
}
