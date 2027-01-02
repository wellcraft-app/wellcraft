import SwiftUI

// Nutrizione da scrivania: i pasti di un giorno (dentro la pagina `MacNutritionPage`), la scelta di un alimento, gli obiettivi.

/// I pasti del giorno scelto (`nav.dayOffset`), nel loro widget: una riga per pasto, le voci si aprono sotto e allora l'elenco scorre dentro la cella.
/// Il giorno si cambia dalla testata della pagina.
struct MacDiaryDayView: View {
    /// Pasto su cui aprire l'aggiunta, chiesto da fuori (Oggi, «Registra»): la vista lo prende e lo azzera.
    @Binding var ask: MealAsk?
    let cell: DeskCell
    /// Aperto su tutta la riga: i quattro pasti interi, con quantità, calorie e macro. Chiude con questo.
    var whole: (() -> Void)?
    /// Un giorno fisso, quando non è la pagina a scegliere.
    var day: String?
    @Environment(\.deskSlot) private var slot
    @State private var all = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    #endif
    @State private var adding: Meal?
    @State private var open = Set<String>()
    /// L'ultimo pasto aperto: l'elenco ci arriva da solo.
    @State private var last: String?
    @State private var quickSheet: QuickTarget?
    @State private var picking = false
    @State private var picked = Set<String>()
    @State private var confirmRemove = false

    /// `day`: il giorno della voce che si modifica. Cambiando giorno a modulo aperto, la voce resta nel suo.
    private struct QuickTarget: Identifiable { let id = UUID(); let entry: J?; var day: String? }
    private struct Meal: Identifiable { let id: String }
    private var date: String { day ?? MacFmt.shift(core.today, days: nav.dayOffset) }
    private var wide: Bool { cell.inside > 560 }
    /// Sul telefono scorre la pagina, non il riquadro, e ogni riga è alta quanto le serve.
    private let phone = DeskTouch.least > 0
    /// Con i caratteri molto grandi, sul telefono, i numeri vanno sotto il nome.
    private var big: Bool { phone && type.isAccessibilitySize }
    /// Nell'ordine della giornata.
    private static let meals = ["Colazione", "Pranzo", "Spuntino", "Cena"]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = core.get("nutrition.diary.day", ["date": date]), list = day["meals"].array
        let scrolls = !phone && whole == nil && list.contains { !$0["items"].array.isEmpty && (picking || open.contains($0["meal"].str)) }
        DeskTile(icon: "pot", title: "Pasti", area: .nutrition) {
            VStack(alignment: .leading, spacing: 0) {
                if picking { bulkBar(day, t).padding(.bottom, 8) }
                if day.isNull { DeskEmpty(text: "Non riesco a leggere i pasti.", action: (title: "Riprova", run: { core.refresh() })) }
                else if scrolls {
                    ScrollViewReader { proxy in
                        ScrollView { rows(day, fill: false, t).padding(.trailing, 6) }.scrollBounceBehavior(.basedOnSize)
                            .onAppear { reach(proxy) }.onChange(of: last) { _, _ in reach(proxy) }
                    }
                } else if whole != nil || phone { rows(day, fill: false, t) } else { rows(day, fill: true, t).frame(maxHeight: .infinity) }
                // Scalare dalla credenza: sul Mac il riquadro ha un'altezza sua, e la proposta intera sta in quello aperto.
                if phone || whole != nil { NutPantryOffer(date: date, main: false, bare: true) }
                else if slot != nil, !core.get("pantry.pending", ["date": date])["items"].array.isEmpty {
                    Button("Scala dalla credenza…") { all = true }.buttonStyle(.deskLink).padding(.top, 6)
                }
            }.fixedSize(horizontal: false, vertical: phone)
        }
        .deskTileTrail { commands }
        .deskUnfold(isPresented: $all, title: "Pasti", bare: true) {
            MacDiaryDayView(ask: .constant(nil), cell: DeskCell(span: .full, width: slot?.full ?? 900, height: 600), whole: { all = false })
        }
        // ⌘L, come dice l'elenco delle scorciatoie: vale anche quando «Voce rapida» sta nel menu.
        .background { Button("Voce rapida") { quickSheet = QuickTarget(entry: nil) }.keyboardShortcut("l").opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        .deskUnfold(item: $quickSheet, .inside(least: 440), title: "Voce rapida") { q in MacQuickEntrySheet(date: q.day ?? date, existing: q.entry) { quickSheet = nil } }
        .deskUnfold(item: $adding, .inside(), title: "Aggiungi un alimento") { m in picker(m.id) }
        .onAppear(perform: takeAsk)
        .onChange(of: ask) { _, _ in takeAsk() }
        .onChange(of: nav.dayOffset) { _, _ in picked = [] }
    }

    private func takeAsk() {
        guard let a = ask else { return }
        ask = nil
        let planned = core.get("nutrition.diary.day", ["date": date])["meals"].array.first { $0["meal"].str == a.meal }?["items"].array.contains { $0["planned"].int == 1 } ?? false
        if planned, !a.food { show(a.meal) } else { add(a.meal) }
    }
    /// Sul telefono si apre la sua schermata, che ha anche la fotocamera e la ricerca online.
    private func add(_ meal: String) {
        #if os(iOS)
        router.nutAdd(meal, day: date)
        #else
        adding = Meal(id: meal)
        #endif
    }
    private func show(_ meal: String) { open.insert(meal); last = meal }
    private func toggle(_ meal: String) { if open.contains(meal) { open.remove(meal); last = nil } else { show(meal) } }
    private func reach(_ proxy: ScrollViewProxy) {
        guard let last else { return }
        DispatchQueue.main.async { withAnimation(CraftMotion.animation(.content)) { proxy.scrollTo(last, anchor: .top) } }
    }

    /// I comandi meno usati: scritti dove c'è posto, altrimenti in un menu.
    @ViewBuilder private var commands: some View {
        HStack(spacing: 14) { choices; expand }
    }
    @ViewBuilder private var expand: some View {
        if let whole { Button("Chiudi", action: whole).buttonStyle(.deskLink) }
        else if slot != nil {
            Button { all = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.buttonStyle(.deskIcon).help(L10n.s("Apri tutti i pasti")).accessibilityLabel("Apri tutti i pasti").deskOpener(all)
        }
    }
    @ViewBuilder private var choices: some View {
        if picking { Button("Fine selezione") { pick(false) }.buttonStyle(.deskLink) }
        else if wide {
            HStack(spacing: 16) {
                Button("Voce rapida") { quickSheet = QuickTarget(entry: nil) }
                Button("Seleziona") { pick(true) }
            }.buttonStyle(.deskLink)
        } else {
            Menu {
                Button("Voce rapida") { quickSheet = QuickTarget(entry: nil) }
                Button("Seleziona") { pick(true) }
            } label: { Image(systemName: "ellipsis").accessibilityLabel("Altri comandi dei pasti") }
                .menuStyle(.button).buttonStyle(.deskIcon).menuIndicator(.hidden).fixedSize().help(L10n.s("Altri comandi dei pasti")).accessibilityLabel("Altri comandi dei pasti")
        }
    }
    private func pick(_ on: Bool) { picking = on; picked = [] }

    private func rows(_ day: J, fill: Bool, _ t: CraftTheme) -> some View {
        let showKcal = day["goal"].isNull || day["goal"]["visible"].string?.contains("kcal") ?? true
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.meals, id: \.self) { name in
                if let m = day["meals"].array.first(where: { $0["meal"].str == name }) { meal(m, showKcal, fill: fill, t) }
            }
        }
    }

    /// Modifica in blocco: gli stessi comandi della riga (`diary.update`, `diary.delete`, `diary.quick_delete`), applicati a più voci.
    private func bulkBar(_ day: J, _ t: CraftTheme) -> some View {
        let items = day["meals"].array.flatMap { $0["items"].array }.filter { picked.contains($0.id) }
        let plain = items.filter { !$0["quick"].bool }
        return VStack(alignment: .leading, spacing: 0) {
            DeskMenus(spacing: 14) {
                Text(picked.isEmpty ? L10n.s("Seleziona le voci") : picked.count == 1 ? L10n.s("1 selezionata") : String(localized: "\(picked.count) selezionate")).deskType(.note, .semibold).lineLimit(1)
                Spacer(minLength: 0)
                Button("Tutte") { picked = Set(day["meals"].array.flatMap { $0["items"].array }.map(\.id)) }
                Button("Nessuna") { picked = [] }.disabled(picked.isEmpty)
            }
            DeskMenus(spacing: 14) {
                Menu("Sposta in…") {
                    ForEach(Self.meals, id: \.self) { meal in
                        Button(L10n.s(meal)) { plain.forEach { move($0, meal) }; picked = [] }
                    }
                }.menuStyle(.button).menuIndicator(.hidden).disabled(plain.isEmpty).fixedSize()
                Button(wide ? L10n.s("Segna come mangiate") : L10n.s("Mangiate")) { plain.filter { $0["planned"].int == 1 }.forEach(eat); picked = [] }
                    .disabled(!plain.contains { $0["planned"].int == 1 }).accessibilityLabel("Segna come mangiate")
                Button(wide ? L10n.s("Togli dai pasti") : L10n.s("Togli"), role: .destructive) { confirmRemove = true }.disabled(items.isEmpty).accessibilityLabel("Togli dai pasti")
            }
        }
        .buttonStyle(.deskLink)
        .confirmationDialog(items.count == 1 ? L10n.s("Togliere la voce dai pasti?") : String(localized: "Togliere \(items.count) voci dai pasti?"), isPresented: $confirmRemove) {
            Button("Togli", role: .destructive) {
                for it in items { if it["quick"].bool { core.perform("nutrition.diary.quick_delete", ["id": it["quick_id"].int ?? 0]) } else { core.perform("nutrition.diary.delete", ["id": it["id"].int ?? 0]) } }
                picked = []
            }
        }
    }

    private func move(_ it: J, _ meal: String) { core.perform("nutrition.diary.update", ["id": it["id"].int ?? 0, "meal": meal]) }
    private func eat(_ it: J) { core.perform("nutrition.diary.update", ["id": it["id"].int ?? 0, "planned": false]) }

    /// `fill`: chiusi, i pasti si dividono l'altezza della cella; aperti, ognuno prende la sua.
    private func meal(_ m: J, _ showKcal: Bool, fill: Bool, _ t: CraftTheme) -> some View {
        let name = m["meal"].str, items = m["items"].array
        let expanded = !items.isEmpty && (whole != nil || picking || open.contains(name))
        let eaten = m["eaten_kcal"].double ?? 0, planned = m["planned_kcal"].double ?? 0
        let kcal = !showKcal ? "" : eaten > 0 && planned > 0 ? String(localized: "\(NutritionWords.kcal(eaten)) kcal, \(NutritionWords.kcal(planned)) pianificate") : eaten > 0 || planned == 0 ? String(localized: "\(NutritionWords.kcal(eaten)) kcal") : String(localized: "\(NutritionWords.kcal(planned)) kcal pianificate")
        let summary = items.prefix(6).map { L10n.s($0["name"].str) }.joined(separator: ", ")
        // Più largo, anche le quantità.
        let detail = wide || phone && cell.span == .large ? items.prefix(6).map { L10n.s($0["name"].str) + ($0["quick"].bool ? "" : " \(MacFmt.number($0["grams"].double)) g") }.joined(separator: ", ") : summary
        let label = String(localized: "Aggiungi a \(L10n.s(name))")
        let pending = items.filter { $0["planned"].int == 1 && !$0["quick"].bool }
        let line = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        let side = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: big ? .leading : .trailing, spacing: 0))
        return VStack(alignment: .leading, spacing: 0) {
            if name != Self.meals[0] { DeskLine() }
            line {
                if items.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.s(name)).deskType(.body, .semibold)
                        Text(date == core.today ? L10n.s("Da registrare") : L10n.s("Niente registrato.")).deskType(.note).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button("Aggiungi") { add(name) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel(label).deskOpener(adding?.id == name)
                } else {
                    Button { toggle(name) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(L10n.s(name)).deskType(.body, .semibold)
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").deskType(.note).foregroundStyle(t.sub)
                            }
                            Text(detail).deskType(.note).foregroundStyle(t.sub).lineLimit(fill || phone ? 2 : 1).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: phone)
                        }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(name)).accessibilityValue([summary, kcal].filter { !$0.isEmpty }.joined(separator: ", "))
                    .accessibilityHint(expanded ? L10n.s("Chiude le voci") : L10n.s("Mostra le voci"))
                    HStack(spacing: 10) {
                    side {
                        // Il numero lo dice già il pulsante a VoiceOver; con il puntatore apre anche lui.
                        ForEach(kcal.isEmpty ? [] : wide ? [kcal] : amounts(eaten, planned), id: \.self) { Text($0).deskType(.body).monospacedDigit() }.onTapGesture { toggle(name) }.accessibilityHidden(true)
                        if !pending.isEmpty, !picking { Button("Mangiato") { pending.forEach(eat) }.buttonStyle(.deskLink).accessibilityLabel(String(localized: "Mangiato, \(L10n.s(name))")) }
                    }.lineLimit(big ? 2 : 1).fixedSize(horizontal: !big, vertical: true)
                    if big { Spacer(minLength: 0) }
                    Button { add(name) } label: { Image(systemName: "plus") }.buttonStyle(.deskIcon).help(label).accessibilityLabel(label).deskOpener(adding?.id == name)
                    }
                }
            }.padding(.vertical, fill ? 0 : 8).frame(maxHeight: fill ? .infinity : nil)
            if expanded {
                VStack(alignment: .leading, spacing: wide ? 6 : 12) {
                    ForEach(items, id: \.id) { it in itemRow(it, showKcal, t) }
                    if whole != nil { Text(verbatim: macros(items)).deskType(.note, .semibold).monospacedDigit() }
                    if showKcal, let target = m["target_kcal"].double { Text("Riferimento del pasto: \(NutritionWords.kcal(target)) kcal").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                    #if os(iOS)
                    // Copiare in un altro giorno, salvare per riusarlo, togliere tutto: la schermata del pasto.
                    Button("Altro per \(L10n.s(name))") { router.nutOpen("pasto", ["meal": name, "date": date]) }.buttonStyle(.deskLink)
                    #endif
                }.padding(.leading, phone ? 0 : 12).padding(.bottom, 10)
            }
        }.animation(CraftMotion.animation(.content), value: items.map(\.id))
    }
    /// I macro di ciò che è stato mangiato.
    private func macros(_ items: [J]) -> String {
        let eaten = items.filter { $0["status"].str == "eaten" }
        return MacNutritionShow.macros.map { m in "\(L10n.s(m.0)) \(MacFmt.number(eaten.reduce(0) { $0 + ($1[m.1].double ?? 0) })) g" }.joined(separator: " · ")
    }
    /// In una colonna il registrato e il previsto stanno uno sotto l'altro.
    private func amounts(_ eaten: Double, _ planned: Double) -> [String] {
        (eaten > 0 || planned == 0 ? [String(localized: "\(NutritionWords.kcal(eaten)) kcal")] : []) + (planned > 0 ? [String(localized: "\(NutritionWords.kcal(planned)) pianificate")] : [])
    }

    private static let statuses = ["skipped": "saltato", "shared": "condiviso", "discarded": "buttato", "leftover": "avanzato"]

    private func itemRow(_ it: J, _ showKcal: Bool, _ t: CraftTheme) -> some View {
        let quick = it["quick"].bool, planned = it["planned"].int == 1
        let name = L10n.s(it["name"].str)
        let words = VStack(alignment: .leading, spacing: 2) {
            #if os(iOS)
            // Il nome apre la scheda, con tutti i valori.
            Button { quick ? quickSheet = QuickTarget(entry: it, day: date) : router.nutOpen("scheda", ["entry": it.id, "date": date]) } label: {
                Text(name).deskType(.body).italic(planned).foregroundStyle(t.ink).multilineTextAlignment(.leading).deskLines(2).frame(maxWidth: .infinity, minHeight: DeskTouch.least, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint(quick ? L10n.s("Modifica la voce rapida") : L10n.s("Vedi i valori"))
            #else
            Text(name).deskType(.body).italic(planned).lineLimit(2).help(name)
            #endif
            if planned {
                HStack(spacing: 8) {
                    Text("pianificato").deskType(.note).foregroundStyle(t.sub)
                    if !quick { Button("Mangiato") { eat(it) }.buttonStyle(.deskLink).accessibilityLabel("Mangiato, \(name)") }
                }
            } else if let other = Self.statuses[it["status"].str] { Text(L10n.s(other)).deskType(.note).foregroundStyle(t.sub) }
        }.frame(maxWidth: .infinity, alignment: .leading)
        let kcal = Text("\(MacFmt.number(it["kcal"].double)) kcal").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
        return HStack(alignment: wide ? .center : .top, spacing: 10) {
            if picking {
                Toggle("", isOn: Binding(get: { picked.contains(it.id) }, set: { if $0 { picked.insert(it.id) } else { picked.remove(it.id) } })).labelsHidden().toggleStyle(DeskCheck()).accessibilityLabel("Seleziona, \(name)")
            }
            if wide {
                words
                amount(it, name, quick, t)
                if showKcal { kcal.frame(minWidth: 68, alignment: .trailing) }
            } else {
                // In una colonna la quantità va sotto il nome.
                VStack(alignment: .leading, spacing: 4) {
                    words
                    HStack(spacing: 8) { amount(it, name, quick, t); Spacer(minLength: 0); if showKcal { kcal } }
                }
            }
            #if os(macOS)
            Button(role: .destructive) { core.removeEntry(it) } label: { Image(systemName: "minus.circle") }.buttonStyle(.deskIcon).help("Togli dai pasti").accessibilityLabel("Togli, \(name)")
            #endif
        }
        .rowSwipe(delete: picking ? nil : { core.removeEntry(it) }, deleteLabel: "Togli")
        .contextMenu {
            if !quick { Menu("Sposta in…") { ForEach(Self.meals, id: \.self) { meal in Button(L10n.s(meal)) { move(it, meal) } } } }
            Button("Togli dai pasti", role: .destructive) { core.removeEntry(it) }
        }
    }

    @ViewBuilder private func amount(_ it: J, _ name: String, _ quick: Bool, _ t: CraftTheme) -> some View {
        if quick {
            Button { quickSheet = QuickTarget(entry: it, day: date) } label: { Image(systemName: "pencil") }.buttonStyle(.deskIcon).help("Modifica la voce rapida").accessibilityLabel("Modifica, \(name)")
        } else {
            MacGramsField(grams: it["grams"].double ?? 0) { g in core.perform("nutrition.diary.update", ["id": it["id"].int ?? 0, "grams": g]) }.accessibilityLabel("Grammi, \(name)")
            Text("g").deskType(.note).foregroundStyle(t.sub)
        }
    }

    private func picker(_ meal: String) -> some View {
        let day = date
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Aggiungi a \(L10n.s(meal))").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                DeskLeaveButton { adding = nil }
            }.padding(.bottom, 10)
            // Tutti insieme o nessuno: è una chiamata sola.
            MacFoodPicker(target: L10n.s(meal), date: day) { picks in
                guard core.perform("nutrition.diary.add", ["date": day, "meal": meal, "items": picks.map { ["food_id": $0.id, "grams": $0.grams] as [String: Any] }]) != nil else { return false }
                show(meal); adding = nil; return true
            }
        }.deskSheet(width: 520, pad: 16, inside: 720)
    }
}

/// Un pasto chiesto da un'altra pagina. Un pasto già previsto si apre per confermarlo; `food` chiede comunque di aggiungere un alimento.
struct MealAsk: Equatable { let meal: String, food: Bool }

/// Campo dei grammi di una voce: salva con Invio e quando si va altrove (A-09).
struct MacGramsField: View {
    let grams: Double
    let commit: (Double) -> Void
    @State private var value: Double = 0
    @FocusState private var focused: Bool
    private func save() { if value > 0, value != grams { commit(value) } else { value = grams } }
    var body: some View {
        TextField("", value: $value, format: .number).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(64).deskDigits()
            .focused($focused).onSubmit(save).onChange(of: focused) { was, now in if was, !now { save() } }
            .onDisappear { if value > 0, value != grams { commit(value) } }
            .onAppear { value = grams }
            .onChange(of: grams) { _, g in value = g }
    }
}

extension CoreStore {
    /// L'alimento con un id proprio: una voce del catalogo mai usata si crea adesso (`catalog.adopt`), come fa l'iPhone (A-04).
    func ownFood(_ f: J) -> J? {
        if f["id"].int != nil { return f }
        guard let c = f["catalog_id"].int, let id = perform("catalog.adopt", ["id": c])?["food_id"].int else { return nil }
        var d = f.dict; d["id"] = id; d["catalog_id"] = nil
        return J(d)
    }
    /// Toglie una voce del diario, normale o rapida, con «Annulla».
    @MainActor func removeEntry(_ it: J) {
        let quick = it["quick"].bool
        UndoCenter.shared.remove(self, quick ? "nutrition.diary.quick_delete" : "nutrition.diary.delete", ["id": (quick ? it["quick_id"].int : it["id"].int) ?? 0], name: L10n.s(it["name"].str))
    }
}

// MARK: - Obiettivi

struct MacGoalsView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var kcal = 0.0
    @State private var protein = 0.0
    @State private var carbs = 0.0
    @State private var fat = 0.0
    @State private var base = J(nil)
    @State private var loaded = false
    @State private var message: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let goal = core.get("nutrition.goals.get", ["date": core.today])
        MacGrid(minimum: 380) {
            MacCard(title: "Obiettivi giornalieri", icon: "target", area: .nutrition) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    field("Energia", "kcal", $kcal)
                    field("Proteine", "g", $protein)
                    field("Carboidrati", "g", $carbs)
                    field("Grassi", "g", $fat)
                }
                HStack {
                    Button("Salva da oggi") { save() }.buttonStyle(.deskPrimary).disabled(kcal < 500)
                    if let message { Text(L10n.s(message)).deskType(.note).foregroundStyle(t.sub) }
                }
                Text("Vale da oggi in avanti; i giorni passati restano con gli obiettivi di allora.").deskType(.note).foregroundStyle(t.sub)
            }
            MacNeedsCards { kcalValue in kcal = kcalValue }
            MacCard(title: "In vigore", icon: "calendar", area: .nutrition) {
                Text(L10n.s(goal.isNull ? "Nessun obiettivo impostato." : String(localized: "Dal \(MacFmt.date(goal["date_from"].str))"))).deskType(.body)
                if !goal.isNull {
                    Text("\(MacFmt.number(goal["kcal"].double)) kcal · \(L10n.s("P")) \(MacFmt.number(goal["protein"].double)) g · \(L10n.s("C")) \(MacFmt.number(goal["carbs"].double)) g · \(L10n.s("G")) \(MacFmt.number(goal["fat"].double)) g")
                        .deskType(.body).monospacedDigit()
                    if goal["written_by"].string != nil { AIWrittenMark(by: goal["written_by"].string) }
                }
            }
        }
        .onAppear { if !loaded { load(goal) } }
        .onChange(of: goal) { _, now in follow(now) }
    }
    /// Gli obiettivi sono cambiati altrove (la guida, l'iPhone, la tua IA): i campi non toccati seguono, quelli toccati restano come li ha scritti la persona.
    private func follow(_ g: J) {
        func turn(_ v: inout Double, _ k: String) { if v == base[k].double ?? 0 { v = g[k].double ?? 0 } }
        turn(&kcal, "kcal"); turn(&protein, "protein"); turn(&carbs, "carbs"); turn(&fat, "fat"); base = g
    }
    private func field(_ name: String, _ unit: String, _ v: Binding<Double>) -> some View {
        GridRow {
            Text(L10n.s(name)).deskType(.body)
            TextField("", value: v, format: .number).accessibilityLabel(L10n.s(name)).textFieldStyle(DeskFieldStyle()).frame(width: 90).multilineTextAlignment(.trailing)
            Text(L10n.s(unit)).deskType(.note).foregroundStyle(DeskSub())
        }
    }
    private func load(_ g: J) {
        base = g; kcal = g["kcal"].double ?? 0; protein = g["protein"].double ?? 0; carbs = g["carbs"].double ?? 0; fat = g["fat"].double ?? 0; loaded = true
    }
    private func save() {
        // Solo ciò che la persona ha toccato: se l'obiettivo non si è letto, qui ci sono degli zeri.
        do { try NutGoalDraft.touched(core, ["kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat], from: base); message = L10n.s("Salvato") }
        catch { message = nil; core.failure = error as? CoreFailure ?? CoreFailure(code: "internal", message: error.localizedDescription) }
    }
}

// MARK: - Ricette e pasti
