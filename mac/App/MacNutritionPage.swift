import SwiftUI

/// Nutrizione sul Mac: nella testata il giorno e la nota veloce; sotto i widget del giorno, dei pasti, dell'acqua,
/// del digiuno, del peso e dei sette giorni. Alimenti, ricette, piano, spesa e credenza sono schede; il peso si legge e si scrive solo qui (A-12).
struct MacNutritionPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif
    @ObservedObject private var boards = DeskBoards.shared
    @State private var ask: MealAsk?
    @State private var choosing = false
    @State private var settings = false
    /// Un widget nascosto, aperto dalla testata o da un collegamento: si vede in cima finché serve, senza rimetterlo nella disposizione.
    @State private var away: String?
    @State private var width: CGFloat = 0
    private var date: String { MacFmt.shift(core.today, days: nav.dayOffset) }

    static let board = CraftArea.nutrition.rawValue
    /// I sette giorni ci sono solo se la persona vuole vedere calorie o barre. Il digiuno si vede da solo a chi l'ha acceso, dopo l'acqua
    /// anche in una disposizione già salvata (senza riscriverla); agli altri si propone in «Personalizza».
    static func widgets(goal: J) -> [DeskWidget] {
        let on = CoreStore.shared.get("nutrition.fast.get", ["time": "12:00"])["enabled"].bool
        var fast = on ? DeskWidget(FastSwitch.widget, .small, .wide) : DeskWidget(FastSwitch.widget, extra: [.small, .wide])
        fast.after = "acqua"
        return [DeskWidget("oggi", .tall, .large), DeskWidget("pasti", .tall, .large), DeskWidget("acqua", .small, .wide), fast, DeskWidget("peso", .small, .wide)]
            + (MacNutritionShow.rows(goal).isEmpty ? [] : [DeskWidget("sette", .full)]) + [DeskWidget("costanza", .full, .tall)]
    }

    var body: some View {
        // Le barre seguono il giorno aperto quando è fuori dagli ultimi sette.
        let week = core.get("nutrition.week", ["date": nav.dayOffset < -6 ? date : core.today])
        let widgets = Self.widgets(goal: week["goal"]), hidden = boards.layout(Self.board, widgets).put(away: widgets).map(\.id)
        let narrow = width > 0 && width < 1130
        ScrollViewReader { proxy in
            DeskBoardPage(area: .nutrition, title: "Nutrizione", detail: dayTitle(short: narrow && DeskTouch.least == 0), place: .nutrition, widgets: widgets, name: { name($0, week) }, summon: away, trail: { Group { trail(narrow, hidden.filter { id in !widgets.contains { $0.id == id && $0.extra } }, week) }.deskPart(.head) }) { id, cell in
                tile(id, cell, week)
            }
            .onAppear { takeSpot(proxy, hidden); takePending(proxy, hidden) }
            .onChange(of: nav.nutritionSpot) { _, _ in takeSpot(proxy, hidden) }
            .onChange(of: nav.pending) { _, _ in takePending(proxy, hidden) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: hidden) { _, now in if let id = away, !now.contains(id) { away = nil } }
    }

    // MARK: Widget

    private func name(_ id: String, _ week: J) -> String {
        switch id {
        case "oggi": return L10n.s("Calorie e macro")   // Il titolo del widget è il giorno, e cambia.
        case "pasti": return L10n.s("Pasti")
        case "acqua": return L10n.s("Acqua")
        case "digiuno": return L10n.s("Digiuno")
        case "peso": return L10n.s("Peso")
        case "costanza": return L10n.s("Costanza")
        default:
            let end = week["days"].array.last?["date"].str ?? core.today
            return end == core.today ? L10n.s("Ultimi 7 giorni") : String(localized: "7 giorni fino al \(Fmt.date(end, .medium))")
        }
    }
    @ViewBuilder private func tile(_ id: String, _ cell: DeskCell, _ week: J) -> some View {
        switch id {
        case "oggi": MacNutritionDayTile(day: core.get("nutrition.diary.day", ["date": date]), title: tileDay(short: cell.inside < 310), isToday: nav.dayOffset == 0, cell: cell) { away = nil; nav.show(.nutGoals) }.deskSnug()
        case "pasti": MacDiaryDayView(ask: $ask, cell: cell).deskSnug()
        case "acqua": MacWaterTile(date: date, cell: cell, settings: $settings).deskSnug()
        case "digiuno": MacFastTile(cell: cell).deskSnug()
        case "peso": MacWeightTile(cell: cell).deskSnug()
        case "costanza": MacConstancyTile(area: .nutrition, cell: cell) { away = nil; nav.dayOffset = MacFmt.daysBetween(core.today, $0) }.deskSnug()
        default: MacNutritionWeekTile(week: week, title: name(id, week), selected: date, cell: cell) { away = nil; nav.dayOffset = MacFmt.daysBetween(core.today, $0) }.deskSnug()
        }
    }
    // MARK: Il giorno

    /// «Ieri, giovedì 24 dicembre»: il giorno che si sta guardando, sempre nella testata.
    private func dayTitle(short: Bool) -> String { NutDay.title(core.today, nav.dayOffset, short: short) }
    private func tileDay(short: Bool) -> String {
        switch nav.dayOffset {
        case 0: return L10n.s("Oggi")
        case -1: return L10n.s("Ieri")
        case 1: return L10n.s("Domani")
        default: return NutritionWords.weekday(date, short ? "EEE d" : "EEEE d").capitalizedFirst
        }
    }

    // MARK: Testata

    private var calendar: some View {
        DatePicker("Scegli un giorno", selection: Binding(get: { CoreStore.dayFormatter.date(from: date) ?? Date() }, set: {
            nav.dayOffset = MacFmt.daysBetween(core.today, CoreStore.dayFormatter.string(from: $0)); choosing = false
        }), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().padding(14).foregroundStyle(Color.primary)
            #if os(iOS)
            .frame(minWidth: 320).environment(\.locale, L10n.locale).presentationCompactAdaptation(.popover)
            #endif
    }
    @ViewBuilder private func trail(_ narrow: Bool, _ hidden: [String], _ week: J) -> some View {
        if let id = away { Button("Nascondi \(name(id, week))") { DeskUnfold.shared.leave { away = nil } } }
        #if os(macOS)
        if nav.dayOffset != 0 { Button { nav.dayOffset = 0 } label: { Label("Torna a oggi", systemImage: "arrow.uturn.backward") }.accessibilityLabel("Torna a oggi").help("Torna a oggi") }
        #endif
        let before = Button { nav.dayOffset -= 1 } label: { Image(systemName: "chevron.left") }.help("Giorno precedente").accessibilityLabel("Giorno precedente")
        let after = Button { nav.dayOffset += 1 } label: { Image(systemName: "chevron.right") }.help("Giorno successivo").accessibilityLabel("Giorno successivo")
        #if os(macOS)
        HStack(spacing: 4) {
            before
            Button { choosing = true } label: { Image(systemName: "calendar") }.help("Scegli un giorno").accessibilityLabel("Scegli un giorno")
                .popover(isPresented: $choosing, arrowEdge: .bottom) { calendar }
            after
        }
        #else
        // Il calendario è nel menu qui accanto: con sei pulsanti la fila non entrava negli iPhone più stretti.
        before
        after
        #endif
        #if os(iOS)
        NutMore {
            Button("Scegli un giorno") { choosing = true }
            if nav.dayOffset != 0 { Button("Torna a oggi") { nav.dayOffset = 0 } }
            Divider()
        } end: { if !hidden.isEmpty { Section("Nascosti") { put(hidden, week) } } }
            .modifier(PhoneDayPicker(open: $choosing) { calendar })
        #else
        NutMore { EmptyView() } end: { if narrow, !hidden.isEmpty { Section("Nascosti") { put(hidden, week) } } }
        if !narrow, !hidden.isEmpty { Menu("Nascosti") { put(hidden, week) }.help(L10n.s("Apri un riquadro nascosto")) }
        #endif
    }
    private func put(_ hidden: [String], _ week: J) -> some View { ForEach(hidden, id: \.self) { id in Button(name(id, week)) { DeskUnfold.shared.leave { away = id } } } }

    // MARK: Richieste da altre pagine

    /// «Acqua» e «Digiuno intermittente» da ⌘K o dalla chat: si va al loro riquadro. Se non c'è, compare in cima.
    private func takeSpot(_ proxy: ScrollViewProxy, _ hidden: [String]) {
        guard let id = nav.nutritionSpot else { return }
        nav.nutritionSpot = nil
        if hidden.contains(id) { away = id } else { DispatchQueue.main.async { CraftMotion.run { proxy.scrollTo("widget-\(id)", anchor: .center) } } }
    }

    /// Da Oggi, da «Registra» o da ⌘K: un pasto preciso, oppure quello proposto dall'ora. Se i pasti sono nascosti compaiono in cima.
    private func takePending(_ proxy: ScrollViewProxy, _ hidden: [String]) {
        // Il modulo del peso lo apre il suo riquadro: qui basta che ci sia.
        if nav.pending == .weight, hidden.contains("peso") { away = "peso" }
        let go = nav.take { switch $0 { case .meal, .food: return true; default: return false } }
        let want: MealAsk
        switch go {
        case .meal(let name): want = MealAsk(meal: name, food: false)
        case .food: want = MealAsk(meal: NutFormat.suggestedMeal(now: core.nowTime), food: true)
        default: return
        }
        guard hidden.contains("pasti") else {
            ask = want
            DispatchQueue.main.async { CraftMotion.run { proxy.scrollTo("widget-pasti", anchor: .center) } }
            return
        }
        away = "pasti"
        // Prima compare il riquadro, poi ciò che gli si apre dentro.
        Task { @MainActor in try? await Task.sleep(nanoseconds: 120_000_000); if away == "pasti" { ask = want } }
    }
}

/// «Altro» di Nutrizione, uguale in tutte le schede: ciò che non è una scheda. Sul telefono anche le sue pagine in più.
struct NutMore<Start: View, End: View>: View {
    @ViewBuilder let start: Start
    @ViewBuilder let end: End
    @EnvironmentObject private var nav: MacNavigator
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif
    var body: some View {
        Menu {
            start
            Button("Obiettivi") { nav.show(.nutGoals) }
            Button("Passi") { nav.show(.nutSteps) }
            Button("Totali importati") { nav.show(.nutTotals) }
            Button("Documenti") { nav.show(.nutDocs) }
            #if os(iOS)
            Divider()
            Button("Settimana") { router.nutOpen("settimana") }
            Button("Andamento e programma") { router.nutOpen("cruscotto") }
            #endif
            end
        } label: { DeskOther() }.accessibilityLabel("Altro")
    }
}
extension NutMore where Start == EmptyView, End == EmptyView { init() { self.init(start: { EmptyView() }, end: { EmptyView() }) } }

/// Il giorno scelto in Nutrizione, detto allo stesso modo in Panoramica, Alimenti e Ricette.
enum NutDay {
    static func title(_ today: String, _ offset: Int, short: Bool) -> String {
        let date = MacFmt.shift(today, days: offset)
        let d = NutritionWords.weekday(date, (short ? "EEEE d MMM" : "EEEE d MMMM") + (date.prefix(4) == today.prefix(4) ? "" : " yyyy"))
        switch offset {
        case 0: return String(localized: "Oggi, \(d)")
        case -1: return String(localized: "Ieri, \(d)")
        case 1: return String(localized: "Domani, \(d)")
        default: return d.capitalizedFirst
        }
    }
    /// Il pulsante dice dove finisce ciò che si aggiunge: «Aggiungi», oppure «Aggiungi a ieri».
    static func add(_ today: String, _ offset: Int) -> String {
        switch offset {
        case 0: return L10n.s("Aggiungi")
        case -1: return L10n.s("Aggiungi a ieri")
        case 1: return L10n.s("Aggiungi a domani")
        default: return String(localized: "Aggiungi a \(NutritionWords.weekday(MacFmt.shift(today, days: offset), "EEEE d MMM"))")
        }
    }
    /// Il titolo del riquadro che aggiunge.
    static func meals(_ today: String, _ offset: Int) -> String {
        switch offset {
        case 0: return L10n.s("Aggiungi ai pasti di oggi")
        case -1: return L10n.s("Aggiungi ai pasti di ieri")
        case 1: return L10n.s("Aggiungi ai pasti di domani")
        default: return String(localized: "Aggiungi ai pasti di \(NutritionWords.weekday(MacFmt.shift(today, days: offset), "EEEE d MMM"))")
        }
    }
}

/// Il peso di oggi: se c'è già si corregge quella misura, senza aggiungerne una seconda. Titolo e linea restano, sotto una riga sola.
struct MacWeightSheet: View {
    let last: NutritionWeighing?
    var line: AnyView?
    var wide = false
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var typing: Bool
    private var today: NutritionWeighing? { last?.date == core.today ? last : nil }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let row = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                DeskGlyph(name: "scale", area: .nutrition, size: 32)
                Text("Peso").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
            }
            line
            row {
                HStack(spacing: 8) {
                    TextField("Peso in chilogrammi", text: $text).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(80).deskDigits()
                        .labelsHidden().focused($typing).onSubmit(save).accessibilityLabel("Peso in chilogrammi")
                    Text("kg")
                }
                if let last { Text("Ultimo: \(Fmt.n(last.kg, digits: 1)) kg, \(Fmt.date(last.date))").deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Spacer(minLength: 0)
                    Button("Annulla", action: close).deskCancel()
                    Button("Salva", action: save).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if wrong { Text("Scrivi un peso fra 25 e 350 kg.").deskType(.note) }
        }.deskDraft(text).deskSheet(width: 360, pad: 24, inside: wide ? .infinity : 420)
        .onAppear { if let today { text = Fmt.typed(today.kg, digits: 1) }; typing = true }
    }

    private func save() {
        guard let v = Fmt.read(text, was: today?.kg, digits: 1), (25...350).contains(v) else { wrong = true; return }
        var a: [String: Any] = ["date": core.today, "kind": "weight", "value": v, "unit": "kg", "source": "manual"]
        if let today { a["id"] = today.id }
        if core.perform("training.body.save", a) != nil { close() }
    }
}

#if os(iOS)
/// Il calendario si apre dal menu vero, non dalla sua copia nella testata ferma.
private struct PhoneDayPicker<Days: View>: ViewModifier {
    @Binding var open: Bool
    @ViewBuilder let days: Days
    @Environment(\.deskBandCopy) private var copy
    func body(content: Content) -> some View {
        if copy == nil { content.popover(isPresented: $open, arrowEdge: .top) { days } } else { content }
    }
}
#endif
