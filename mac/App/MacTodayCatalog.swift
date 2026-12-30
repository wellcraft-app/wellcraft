import SwiftUI

// Il catalogo di Oggi: i riquadri delle pagine, uno per uno, da aggiungere anche qui. Sono gli stessi componenti delle pagine e leggono
// gli stessi dati: niente copie. Si offrono solo quelli delle aree in uso. Restano nelle loro pagine:
// - Timer, Timer pronti e Sequenze: avviano un conteggio che ha la sua pagina;
// - la seduta con la sua scheda, Attività e gli elenchi filtrati: aprono moduli che dipendono dai filtri della pagina;
// - Rileggi (Diario): in Oggi non si mostra mai un testo scritto.

struct TodayExtra: Identifiable {
    let id: String
    let area: CraftArea
    let name: String, about: String
    let widget: DeskWidget
    init(_ id: String, _ area: CraftArea, _ name: String, _ about: String, _ spans: DeskSpan...) { self.id = id; self.area = area; self.name = name; self.about = about; widget = DeskWidget(id, extra: spans) }
    /// Le misure sono quelle che il riquadro ha nella sua pagina: si leggono da lì, così non divergono.
    init(_ id: String, _ area: CraftArea, _ name: String, _ about: String, as home: String, _ page: [DeskWidget]) {
        let w = page.first { $0.id == home }
        self.id = id; self.area = area; self.name = name; self.about = about; widget = DeskWidget(id, extra: w?.spans ?? [], start: w?.start)
    }

    @MainActor static func all(_ core: CoreStore) -> [TodayExtra] {
        let areas = MacShellRules.areas(core), parts = TrainAreas.active(core)
        var out: [TodayExtra] = []
        if areas.contains(.training) {
            let home = MacTrainingPage.widgets(core), force = MacStrengthPage.widgets, move = MacMovePage.widgets(.cardio, plan: true)
            out += parts.map { TodayExtra("train.parte.\($0.rawValue)", .training, $0.title, "La prossima cosa da fare, la settimana e il comando per registrare.", as: "parte-\($0.rawValue)", home) }
            out += [TodayExtra("train.settimana", .training, "Settimana e costanza", "Che cosa hai fatto, giorno per giorno.", as: "settimana", home)]
            if parts.contains(.strength) {
                out += [TodayExtra("train.muscoli", .training, "Muscoli allenati", "Le serie di ogni muscolo in questa settimana.", as: "muscoli", force),
                        TodayExtra("train.esercizi", .training, "I tuoi esercizi", "Il carico negli esercizi che fai di più.", as: "esercizi", force),
                        TodayExtra("train.forza", .training, "Settimana di forza", "Sedute, tempo e volume della settimana.", as: "settimana", force),
                        TodayExtra("train.palestra", .training, "La mia palestra", "Attrezzi, dischi e recupero di base.", as: "palestra", force)]
            }
            if parts.contains(.cardio) {
                out += [TodayExtra("train.cardio", .training, "Settimana di cardio", "Volte, tempo e distanza, sport per sport.", as: "settimana", move),
                        TodayExtra("train.passo", .training, "Andamento del cardio", "Distanza, tempo o passo nel periodo che scegli.", as: "andamento", move)]
                if TrainAreas.on(core, CardioSport.of("run")) { out.append(TodayExtra("train.corsa", .training, "Piano di corsa", "Le uscite del piano, dalla prossima.", as: "piano", move)) }
            }
            if parts.contains(.mobility) { out.append(TodayExtra("train.mobilita", .training, "Mobilità, le ultime volte", "Le sequenze fatte, dalla più recente.", as: "fatte", MacMobilityPage.widgets)) }
        }
        if areas.contains(.nutrition) {
            let goal = core.get("nutrition.week", ["date": core.today])["goal"], food = MacNutritionPage.widgets(goal: goal)
            out += [TodayExtra("nut.pasti", .nutrition, "Pasti", "I pasti di oggi, con il comando per aggiungere.", as: "pasti", food),
                    TodayExtra("nut.acqua", .nutrition, "Acqua", "Quanto hai bevuto oggi, e i bicchieri da aggiungere.", as: "acqua", food),
                    TodayExtra("nut.digiuno", .nutrition, "Digiuno", "Da che ora a che ora mangi, e quanto manca.", as: "digiuno", food),
                    TodayExtra("nut.peso", .nutrition, "Peso", "L’ultimo peso e la sua linea.", as: "peso", food)]
            if !MacNutritionShow.rows(goal).isEmpty { out.append(TodayExtra("nut.sette", .nutrition, "Ultimi 7 giorni", "Calorie e macro, un giorno accanto all’altro.", as: "sette", food)) }
            out.append(TodayExtra("nut.costanza", .nutrition, "Costanza in Nutrizione", "In quali giorni hai registrato qualcosa.", as: "costanza", food))
        }
        #if os(macOS) || !WC_STORE
        if areas.contains(.health) {
            let health = MacHealthPage.widgets
            out += [TodayExtra("health.misure", .health, "Ultime misure", "L’ultimo valore di ogni misura, con la sua data.", as: "misure", health),
                    TodayExtra("health.agenda", .health, "In agenda", "Tutte le visite e le scadenze aperte.", as: "agenda", health),
                    TodayExtra("health.note", .health, "Note di Salute", "Le ultime note che hai scritto.", as: "note", health),
                    TodayExtra("health.documenti", .health, "Documenti di Salute", "Gli ultimi documenti aggiunti.", as: "documenti", health),
                    TodayExtra("health.esami", .health, "Esami del sangue", "I valori copiati dai tuoi referti.", as: "esami", health),
                    TodayExtra("health.dosi", .health, "Da prendere oggi", "Farmaci e integratori di oggi, da segnare quando li prendi.", as: "prendere", HealthRecords.widgets)]
        }
        #endif
        if areas.contains(.mind) {
            let mind = MacJournalPage.widgets
            out += [TodayExtra("mind.tempo", .mind, "Tempo per te", "I minuti dedicati a scrittura e meditazione.", as: "tempo", mind),
                    TodayExtra("mind.scrivi", .mind, "Scrivi", "Le pratiche di scrittura, da aprire con un clic.", as: "scrivi", mind),
                    TodayExtra("mind.medita", .mind, "Medita", "Le pause e le meditazioni guidate.", as: "medita", mind),
                    TodayExtra("mind.checkin", .mind, "I tuoi check-in", "Una linea per domanda, nel periodo che scegli.", as: "risposte", mind)]
        }
        return out
    }
}

/// Un riquadro di un'altra pagina dentro Oggi. Ciò che nella sua pagina apre un modulo complesso, qui porta a quella pagina.
struct TodayExtraTile: View {
    let id: String
    let cell: DeskCell
    /// L'anteprima del catalogo: si guarda e basta.
    var preview = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @State private var sheet: Sheet?
    @State private var water = false
    @State private var meal: MealAsk?
    @AppStorage(TimeSpan.key) private var span = TimeSpan.week.rawValue

    private enum Sheet: Identifiable {
        case log(TrainArea), muscles, load(Int), gym
        var id: String { switch self { case .log(let a): return "log-\(a.rawValue)"; case .muscles: return "muscles"; case .load(let e): return "load-\(e)"; case .gym: return "gym" } }
        var title: String { switch self { case .log(let a): return a.title; case .muscles: return "Muscoli allenati"; case .load: return "I tuoi esercizi"; case .gym: return "La mia palestra" } }
    }

    var body: some View {
        if preview { tile } else {
            tile.deskUnfold(item: $sheet, title: sheet?.title ?? "", bare: true) { s in
                switch s {
                case .log(let a): MacCardioSheet(area: a)
                case .muscles: MacMuscleSheet { sheet = nil }
                case .load(let e): MacLoadSheet(exercise: e) { sheet = nil }
                case .gym: MacGymSettings { sheet = nil }
                }
            }
        }
    }

    @ViewBuilder private var tile: some View {
        switch id {
        case let p where p.hasPrefix("train.parte."):
            if let a = TrainArea(rawValue: String(p.dropFirst(12))) {
                let (week, all, from) = history
                TrainAreaTile(area: a, rows: TrainAreas.rows(all, a, core), from: from, start: week["from"].str, week: week, cell: cell) { sheet = .log(a) }
            }
        case "train.settimana": let (week, all, _) = history; TrainWeekTile(week: week, all: all, cell: cell)
        case "train.muscoli": MacTrainingMusclesTile(cell: cell) { sheet = .muscles }
        case "train.esercizi": MacMyExercisesTile(cell: cell, load: { sheet = .load($0) })
        case "train.forza": MacStrengthWeekTile(week: history.0, cell: cell)
        case "train.palestra": MacGymTile(cell: cell) { sheet = .gym }
        case "train.cardio": MoveWeekTile(area: .cardio, cell: cell)
        case "train.passo": MoveTrendAlone(cell: cell)
        case "train.corsa": RunPlanTile(cell: cell) { nav.show(.trainCardio) }
        case "train.mobilita": TrainDoneTile(area: .mobility, title: "Mobilità, le ultime volte", cell: cell)
        case "nut.pasti": MacDiaryDayView(ask: $meal, cell: cell, day: core.today)
        case "nut.acqua": MacWaterTile(date: core.today, cell: cell, settings: $water)
        case "nut.digiuno": MacFastTile(cell: cell)
        case "nut.peso": MacWeightTile(cell: cell)
        case "nut.sette": MacNutritionWeekTile(week: core.get("nutrition.week", ["date": core.today]), title: L10n.s("Ultimi 7 giorni"), selected: core.today, cell: cell, open: day)
        case "nut.costanza": MacConstancyTile(area: .nutrition, cell: cell, open: day)
        #if os(macOS) || !WC_STORE
        case "health.misure": HealthMeasuresTile(cell: cell, list: list, ask: ask)
        case "health.agenda": HealthAgendaTile(cell: cell, list: list, add: { nav.ask(.visit) }, on: { _ in nav.ask(.visit) })
        case "health.note": HealthNotesTile(cell: cell, list: list, ask: ask)
        case "health.documenti": HealthDocumentsTile(cell: cell, list: list, ask: ask)
        case "health.esami": HealthLabsTile(cell: cell, list: list, ask: ask)
        case "health.dosi": HealthDosesTile(cell: cell, ask: ask)
        #endif
        case "mind.tempo": MacJournalTile(icon: "week", title: "Tempo per te", trail: { if DeskTouch.least == 0 { DeskSegment(selection: $span, options: TimeSpan.allCases.map { ($0.rawValue, $0.title) }) } }) { TimeForYou(wide: cell.inside > 480, short: !cell.tall && DeskTouch.least == 0) }
        case "mind.scrivi": MacJournalTile(icon: "pencil", title: "Scrivi", trail: { EmptyView() }) { MacJournalWriteRows(detail: cell.span == .large) { nav.write($0) } }
        case "mind.medita": MacJournalMeditateTile(cell: cell, start: { nav.pause($0) }) { nav.pause(nil) }
        case "mind.checkin": MacJournalAnswersTile(cell: cell)
        default: EmptyView()
        }
    }
    /// La settimana, le attività delle ultime dodici e da quando: le stesse letture della Panoramica.
    private var history: (J, [J], String) {
        let week = core.get("training.history.week", ["date": core.today]), from = MacFmt.shift(week["from"].str, days: -7 * (MacTrainingPage.weeks - 1))
        return (week, core.get("training.history.brief", ["from": from]).array, from)
    }
    private func day(_ d: String) { nav.show(.nutHome); nav.dayOffset = MacFmt.daysBetween(core.today, d) }
    #if os(macOS) || !WC_STORE
    private func list(_ l: HealthList, _ item: String?) {
        guard l == .labs, let item else { return health(l) }
        DeskUnfold.shared.leave { nav.show(.healthOverview); HealthSpot.shared.item = item; HealthSpot.shared.adding = .all(.labs) }
    }
    private func health(_ l: HealthList) {
        let p: HealthSpot.Place
        switch l { case .labs: p = .labs; case .agenda: p = .agenda; case .notes: p = .notes; case .documents: p = .documents; default: p = .measures }
        DeskUnfold.shared.leave { nav.show(.healthOverview); HealthSpot.shared.ask(p) }
    }
    private func ask(_ s: HealthSheet) {
        switch s {
        case .measure: nav.ask(.measure)
        case .visit, .visitOn, .deadline: nav.ask(.visit)
        case .note: health(.notes)
        case .document: health(.documents)
        case .lab, .labExport: health(.labs)
        case .medicine, .doses: DeskUnfold.shared.leave { nav.show(.healthOverview); HealthSpot.shared.adding = s }
        default: health(.measures)
        }
    }
    #endif
}

/// Il catalogo, nella pagina mentre la si personalizza: chiuso è una riga, aperto si divide per area e si cerca.
struct TodayCatalog: View {
    let page: String
    let widgets: [DeskWidget]
    let own: [(id: String, area: CraftArea, name: String, about: String)]
    let tile: (String, DeskCell) -> AnyView
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var boards = DeskBoards.shared
    @Environment(\.colorScheme) private var scheme
    @State private var open = false
    @State private var search = ""

    private struct Entry: Identifiable { let id: String, area: CraftArea, name: String, about: String, span: DeskSpan }
    private var entries: [Entry] {
        let l = own.map { o in Entry(id: o.id, area: o.area, name: L10n.s(o.name), about: L10n.s(o.about), span: widgets.first { $0.id == o.id }?.start ?? .small) }
            + TodayExtra.all(core).map { Entry(id: $0.id, area: $0.area, name: L10n.s($0.name), about: L10n.s($0.about), span: $0.widget.start) }
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? l : l.filter { ($0.name + " " + $0.about + " " + L10n.s($0.area.title)).localizedStandardContains(q) }
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), shown = Set(boards.layout(page, widgets).shown(widgets).map(\.id))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aggiungi un riquadro").deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader)
                    Text("Da tutte le aree che usi. Resta anche nella sua pagina.").deskType(.note).foregroundStyle(t.sub)
                }
                Spacer(minLength: 12)
                #if os(macOS)
                if open { TextField("Cerca un riquadro", text: $search, prompt: Text("Cerca un riquadro")).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 240).accessibilityLabel("Cerca un riquadro") }
                #endif
                Button(open ? "Chiudi" : "Sfoglia") { withAnimation(DeskMotion.pop) { open.toggle(); search = "" } }.buttonStyle(.desk).fixedSize().accessibilityLabel(open ? "Chiudi il catalogo" : "Sfoglia i riquadri")
            }
            #if os(iOS)
            if open { TextField("Cerca un riquadro", text: $search, prompt: Text("Cerca un riquadro")).textFieldStyle(DeskFieldStyle()).accessibilityLabel("Cerca un riquadro").padding(.top, 12) }
            #endif
            if open {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        let all = entries
                        if all.isEmpty { Text("Nessun riquadro con queste parole.").deskType(.body).foregroundStyle(t.sub) }
                        ForEach(CraftArea.allCases.filter { a in all.contains { $0.area == a } }, id: \.self) { a in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(L10n.s(a.title)).deskType(.body, .semibold).foregroundStyle(t.accent(a)).accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 360), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                                    ForEach(all.filter { $0.area == a }) { e in card(e, shown.contains(e.id), t) }
                                }
                            }
                        }
                    }.padding(.top, 16)
                }.frame(height: 430).transition(.opacity)
            }
        }
        .padding(.vertical, DeskTileMetrics.pad).padding(.horizontal, DeskTileMetrics.side).foregroundStyle(t.ink)
        .background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
    }

    private func card(_ e: Entry, _ on: Bool, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            preview(e, t)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: e.name).deskType(.body, .semibold).lineLimit(1)
                    Text(verbatim: e.about).deskType(.note).foregroundStyle(t.sub).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if on { HStack(spacing: 4) { CraftIcon(name: "tick", size: 15).accessibilityHidden(true); Text("C’è già") }.deskType(.note, .semibold).foregroundStyle(t.sub).frame(minHeight: 32).fixedSize() }
                else {
                    Button("Aggiungi") {
                        withAnimation(DeskMotion.reflow) { boards.change(page, widgets) { $0.add(e.id) } }
                        AccessibilityNotification.Announcement(String(localized: "\(e.name), aggiunto in fondo")).post()
                    }.buttonStyle(.desk).fixedSize().accessibilityLabel("\(L10n.s("Aggiungi")), \(e.name)")
                }
            }
        }.accessibilityElement(children: .contain)
    }
    /// Il riquadro vero, rimpicciolito: si vede che cosa si aggiunge, con i propri dati. Non si tocca e non si legge due volte.
    private func preview(_ e: Entry, _ t: CraftTheme) -> some View {
        let cell = DeskCell(span: e.span, width: e.span.columns > 1 ? 700 : 400, height: e.span.rows(3) > 1 ? 386 : 186)
        return GeometryReader { g in
            let k = min(g.size.width / cell.width, g.size.height / cell.height)
            tile(e.id, cell).frame(width: cell.width, height: cell.height).background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius)).clipShape(RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
                .scaleEffect(k).frame(width: g.size.width, height: g.size.height)
        }.frame(height: 128).padding(8).background(t.background, in: RoundedRectangle(cornerRadius: 14)).allowsHitTesting(false).disabled(true).accessibilityHidden(true)
    }
}
