import SwiftUI

// Diario del giorno (radice di Nutrizione), un giorno qualsiasi aperto dalla settimana e il dettaglio di un pasto.
// Dati dal nucleo: nutrition.diary.day, nutrition.goals, nutrition.energy, nutrition.plan.get.

/// Cosa mostrare, dall'impostazione «Cosa vedere» (nutrition.goals.visible).
struct NutVisibility {
    var kcal = true, macros = true, weight = false, bars = true
    init(_ goal: J) {
        guard !goal.isNull else { return }
        let tokens = Set(goal["visible"].str.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        kcal = tokens.contains("kcal")
        macros = tokens.contains("macros") || tokens.contains("protein")
        weight = tokens.contains("weight")
        bars = tokens.contains("bars")
    }
    init(kcal: Bool, macros: Bool, weight: Bool, bars: Bool) { self.kcal = kcal; self.macros = macros; self.weight = weight; self.bars = bars }
    var token: String { [kcal ? "kcal" : nil, macros ? "macros" : nil, weight ? "weight" : nil, bars ? "bars" : nil].compactMap { $0 }.joined(separator: ",") }
}

struct NutDiaryScreen: View {
    @ScaledMetric private var typeScale: CGFloat = 100
    let startDate: String
    var root = false
    /// Solo per i confronti con il design: nasconde i numeri come con «Cosa vedere» spento; `empty` mostra il primo uso.
    var hideNumbers = false
    var forceEmpty = false
    /// Alla radice, il selettore Cruscotto · Diario · Strategia.
    var section: Binding<NutSection>?
    var pushed = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    /// Il giorno scelto nella striscia; senza scelta vale quello d'ingresso.
    @State private var picked: String?
    @State private var plannedError: String?
    @State private var askWaterGoal = false
    @State private var waterGoalText = ""
    private var date: String { picked ?? startDate }
    /// 0 = per pasti, 1 = per ore.
    @AppStorage("nut.diary.hours") private var byHours = 0
    @State private var showCalendar = false
    @State private var showMenu = false

    init(date: String, root: Bool = false, hideNumbers: Bool = false, forceEmpty: Bool = false, section: Binding<NutSection>? = nil, pushed: Bool = false) {
        self.section = section; self.pushed = pushed
        startDate = date; self.root = root; self.hideNumbers = hideNumbers; self.forceEmpty = forceEmpty
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = core.nutGet("nutrition.diary.day", ["date": date])
        let goal = day["goal"]
        let vis = hideNumbers ? NutVisibility(kcal: false, macros: false, weight: false, bars: false) : NutVisibility(goal)
        let meals = forceEmpty ? [] : day["meals"].array
        let logged = meals.filter { !$0["items"].array.isEmpty && !$0["planned"].bool }
        let isToday = date == core.today
        let plan = core.nutGet("nutrition.plan.get", ["date": date])
        let planOn = plan["enabled"].bool
        let planned = meals.filter { !$0["items"].array.isEmpty && $0["planned"].bool }
        let next = nextMeal(meals)
        NutScreen(title: root ? L10n.s("Nutrizione") : Fmt.date(date, .weekday), large: root && !pushed, lead: root && !pushed ? .none : .back,
                  trailing: NutTrail(icon: "ellipsis", label: "Altre azioni sui pasti", system: true) { showMenu = true },
                  pinned: forceEmpty || !(vis.kcal || vis.macros) ? nil : AnyView(pinnedBar(day, goal: goal, vis: vis, t: t))) {
            if let section { NutSectionPicker(section: section) }
            dayStrip(t: t)
            if isToday && !forceEmpty { fastCard(t: t) }
            // Le calorie del giorno stanno sempre in cima, anche a diario vuoto e anche senza obiettivo.
            if vis.kcal || vis.macros {
                energyCard(day, goal: goal, vis: vis, meals: forceEmpty ? [] : meals, isToday: isToday, t: t)
            }
            if logged.isEmpty && (forceEmpty || meals.allSatisfy { $0["items"].array.isEmpty }) {
                emptyState(goal: goal, t: t)
            } else {
                if !(vis.kcal || vis.macros) {
                    NutCard(pad: true) { NutRuler(events: events(meals), now: nowMark(isToday)) }
                }
                NutChips(items: ["Per pasti", "Per ore"], selection: $byHours)
                // I pasti previsti si vedono tutti: il primo con il pulsante principale, gli altri sotto.
                if byHours == 0 { if let next, isToday || date > core.today { nextMealCard(next, target: vis.kcal ? meals.first { $0["meal"].str == next.meal }?["target_kcal"].double : nil, items: planned.first { $0["meal"].str == next.meal }?["items"].array ?? [], vis: vis, t: t) }
                ForEach(planned.filter { p in !(p["meal"].str == next?.meal && (isToday || date > core.today)) }, id: \.id) { m in plannedCard(m, vis: vis, t: t) }
                if let plannedError { NutWarn(text: plannedError) }
                ForEach(logged, id: \.id) { m in mealCard(m, vis: vis, t: t) }
                } else { NutTimeline(date: date, meals: meals, showKcal: vis.kcal) { openItem($0) } }
                if vis.macros { nutrientsCard(day["nutrients"].array, t: t) }
                waterCard(t: t)
                if vis.weight { weightCard() }
                NutPantryOffer(date: date)
                linksCard(planOn: planOn)
            }
        } dock: { NutSearchDock(date: isToday ? nil : date) }.home()
        .sheet(isPresented: $showCalendar) {
            NutCalendarSheet(date: date) { picked = $0; showCalendar = false }
        }
        .confirmationDialog("Pasti", isPresented: $showMenu, titleVisibility: .hidden) {
            Button("Copia i pasti del giorno prima") { let r = Self.copyYesterday(core, day, date: date); plannedError = r }
            Button("Vai a un giorno") { showCalendar = true }
            Button("Cosa vedere") { router.nutOpen("obiettivi") }
            Button("Annulla", role: .cancel) {}
        }
    }

    /// Copia dal giorno prima solo nei pasti ancora vuoti: non raddoppia ciò che c'è già.
    /// Restituisce che cosa dire se non c'era niente. Un guasto si dice da sé (`core.failure`), e ferma la copia.
    static func copyYesterday(_ core: CoreStore, _ day: J, date: String) -> String? {
        // Un giorno che non si legge sembra vuoto: copiarci sopra raddoppierebbe i pasti.
        guard !day.isNull else { core.failure = CoreFailure(code: "store", message: L10n.s("Non riesco a leggere i pasti.")); return nil }
        let meals = day["meals"].array
        let before = NutFormat.shift(date, days: -1)
        var copied = 0
        for m in NutFormat.meals where meals.first(where: { $0["meal"].str == m })?["items"].array.isEmpty ?? true {
            guard let r = core.perform("nutrition.diary.copy_meal", ["from": before, "to": date, "meal": m]) else { return nil }
            copied += r["copied"].int ?? 0
        }
        return copied == 0 ? L10n.s("Non c'era nulla da copiare nei pasti ancora vuoti.") : nil
    }

    // MARK: Striscia dei giorni

    /// La settimana (lunedì–domenica) del giorno scelto. Il punto segna i giorni con qualcosa di registrato.
    @ViewBuilder private func dayStrip(t: CraftTheme) -> some View {
        let monday = NutFormat.monday(of: date)
        let logged = Set(core.nutGet("nutrition.week", ["date": NutFormat.shift(monday, days: 6)])["days"].array.filter { $0["logged"].bool }.map { $0["date"].str })
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                stripArrow("left", "Settimana precedente", t) { picked = NutFormat.shift(date, days: -7) }
                Button { showCalendar = true } label: {
                    HStack(spacing: NutSpace.s) {
                        CraftIcon(name: "calendar", size: 17).foregroundStyle(t.sub)
                        Text(L10n.s(date == core.today ? String(localized: "Oggi, \(Fmt.date(date, .medium))") : Fmt.date(date, .weekday))).nutFont(15, .semibold).lineLimit(1).minimumScaleFactor(0.8)
                    }.foregroundStyle(t.ink).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Apre il calendario")
                if date != core.today {
                    Button { picked = core.today } label: { Text("Oggi").nutFont(14, .semibold).foregroundStyle(t.nutFood).padding(.horizontal, 8).frame(minHeight: 44) }.buttonStyle(CraftPressStyle(scale: 1))
                }
                stripArrow("right", "Settimana successiva", t) { picked = NutFormat.shift(date, days: 7) }
            }
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { k in
                    let d = NutFormat.shift(monday, days: k)
                    let on = d == date
                    Button { picked = d } label: {
                        VStack(spacing: 1) {
                            Text(L10n.s(["lun", "mar", "mer", "gio", "ven", "sab", "dom"][k])).nutFont(13).foregroundStyle(on ? t.nutFood : t.sub)
                            Text(L10n.s(String(Int(d.suffix(2)) ?? 0))).nutFont(15, on || d == core.today ? .semibold : .regular).foregroundStyle(on ? t.nutFood : t.ink)
                            Circle().fill(logged.contains(d) ? t.nutFood : Color.clear).frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? t.nutFood.opacity(0.1) : t.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? t.nutFood : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(Fmt.date(d, .weekday) + (logged.contains(d) ? L10n.s(", con pasti registrati") : ""))).accessibilityAddTraits(on ? [.isSelected] : [])
                }
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func stripArrow(_ icon: String, _ label: String, _ t: CraftTheme, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CraftIcon(name: icon, size: 18).foregroundStyle(t.ink).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(label))
    }

    /// Calorie e macro in una riga, visibili quando il riquadro grande è uscito dallo schermo.
    private func pinnedBar(_ day: J, goal: J, vis: NutVisibility, t: CraftTheme) -> some View {
        let totals = DayTotals.of(day)
        let kcal = totals["kcal"].double ?? 0
        var parts: [String] = []
        if vis.kcal { parts.append(goal["kcal"].double.map { String(localized: "\(NutFormat.int(kcal)) di \(NutFormat.int($0)) kcal") } ?? "\(NutFormat.int(kcal)) kcal") }
        if vis.macros { parts.append(String(localized: "Prot. \(NutFormat.int(totals["protein"].double)) · Carb. \(NutFormat.int(totals["carbs"].double)) · Grassi \(NutFormat.int(totals["fat"].double)) g")) }
        return VStack(spacing: 5) {
            HStack { ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                Text(L10n.s(p)).nutFont(i == 0 ? 15 : 13, i == 0 ? .semibold : .regular).foregroundStyle(i == 0 ? t.ink : t.sub).lineLimit(1).minimumScaleFactor(0.8)
                if i == 0 && parts.count > 1 { Spacer(minLength: 8) }
            } }
            if vis.bars, vis.kcal, let g = goal["kcal"].double, g > 0 { NutBar(value: kcal / g, height: 6) }
        }.padding(.horizontal, 19).padding(.vertical, 8).background(t.surface)
    }

    // MARK: Stati

    @ViewBuilder private func emptyState(goal: J, t: CraftTheme) -> some View {
        NutCard(pad: true) {
            VStack(spacing: 0) {
                Text("Nessun pasto registrato").nutFont(20, .semibold).tracking(-0.6).frame(maxWidth: .infinity)
                NutButton(title: "Aggiungi alimento") { router.nutOpen("aggiungi", ["meal": NutFormat.suggestedMeal(now: core.nowTime), "date": date == core.today ? nil : date]) }.padding(.top, 14)
            }
        }
        if !forceEmpty { waterCard(t: t) }
        if goal.isNull || forceEmpty {
            NutCard { NutRow(glyph: "target", title: "Scegli un obiettivo", chevron: true) { router.nutOpen("obiettivi") } }
        } else {
            NutCard { NutRow(glyph: "week", title: "Settimana", chevron: true) { router.nutOpen("settimana") } }
        }
        if !forceEmpty {
            NutCard {
                NutRow(glyph: "pot", title: "Ricette e pasti salvati", chevron: true) { router.nutOpen("salvati", ["meal": NutFormat.suggestedMeal(now: core.nowTime), "date": date == core.today ? nil : date]) }.nutTopRule(false)
                NutRow(glyph: "list", title: "Lista della spesa", chevron: true) { router.nutOpen("spesa") }.nutTopRule()
                NutRow(glyph: "pot", title: "Credenza", chevron: true) { router.nutOpen("credenza", [:]) }.nutTopRule()
            }
        }
    }

    // MARK: Energia

    private func energyCard(_ day: J, goal: J, vis: NutVisibility, meals: [J], isToday: Bool, t: CraftTheme) -> some View {
        let totals = DayTotals.of(day)
        let kcal = totals["kcal"].double ?? 0
        let gk = goal["kcal"].double
        return NutCard(pad: true) {
            if vis.kcal {
                NutStack(alignment: .firstTextBaseline) {
                    // La stessa formula della pagina di oggi: quanto si è mangiato e l'obiettivo, senza dire quanto manca.
                    VStack(alignment: .leading, spacing: -2) {
                        Text(L10n.s(NutFormat.int(kcal))).nutFont(34, .semibold).tracking(-1.3).lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: kcal))
                        Text(gk.map { String(localized: "di \(NutFormat.int($0)) kcal") } ?? L10n.s("kcal mangiate")).nutFont(13).foregroundStyle(t.sub)
                    }
                    Spacer(minLength: 6)
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(gk.map { String(localized: "\(NutFormat.int(kcal)) di \(NutFormat.int($0)) kcal") } ?? String(localized: "\(NutFormat.int(kcal)) kcal mangiate"))
                if vis.bars, let gk, gk > 0 { NutBar(value: kcal / gk, height: 14).padding(.top, 10) }
                if gk == nil {
                    Button { router.nutOpen("obiettivi") } label: {
                        HStack(spacing: 8) {
                            CraftIcon(name: "target", size: 18).foregroundStyle(t.nutFood)
                            Text("Scegli un obiettivo").nutFont(15, .semibold).foregroundStyle(t.nutFood).multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
                        }.frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).padding(.top, 8)
                }
            }
            if vis.macros, goal.isNull {
                Text("Prot. \(NutFormat.int(totals["protein"].double)) · Carb. \(NutFormat.int(totals["carbs"].double)) · Grassi \(NutFormat.int(totals["fat"].double)) g").nutFont(13).foregroundStyle(t.sub).padding(.top, vis.kcal ? 6 : 0)
            }
            if vis.macros, !goal.isNull {
                VStack(spacing: 0) {
                    macro("Proteine", totals["protein"].double ?? 0, goal["protein"].double ?? 0, vis, t)
                    macro("Carboidrati", totals["carbs"].double ?? 0, goal["carbs"].double ?? 0, vis, t)
                    macro("Grassi", totals["fat"].double ?? 0, goal["fat"].double ?? 0, vis, t)
                }.padding(.top, NutSpace.s).nutTopRule().padding(.top, vis.kcal ? 12 : 0)
            }
            NutRuler(events: events(meals), now: nowMark(isToday)).padding(.horizontal, 5).padding(.top, 2)
        }
    }

    private func macro(_ name: String, _ v: Double, _ goal: Double, _ vis: NutVisibility, _ t: CraftTheme) -> some View {
        NutStack(spacing: 10) {
            Text(L10n.s(name)).nutFont(15).nutWidth(104, .leading)
            if vis.bars { NutBar(value: goal > 0 ? v / goal : 0, height: 8) } else { Spacer() }
            (Text(L10n.s(NutFormat.int(v))).font(.system(size: 15 * typeScale / 100, weight: .semibold)).foregroundStyle(t.ink) + Text(" di \(NutFormat.int(goal)) g").font(.system(size: 13 * typeScale / 100)).foregroundStyle(t.sub))
                .modifier(NutValueColumn(fixed: vis.bars))
        }.frame(minHeight: 34).accessibilityElement(children: .ignore).accessibilityLabel("\(L10n.s(name)): \(NutFormat.int(v)) di \(NutFormat.int(goal)) grammi")
    }

    private func events(_ meals: [J]) -> [(pos: Double, planned: Bool)] {
        meals.compactMap { m in
            guard !m["items"].array.isEmpty, let p = NutFormat.rulerPos(m["time"].str) else { return nil }
            return (p, m["planned"].bool)
        }
    }
    private func nowMark(_ isToday: Bool) -> (time: String, pos: Double)? {
        guard isToday, let p = NutFormat.rulerPos(core.nowTime) else { return nil }
        return (core.nowTime, p)
    }

    // MARK: Prossimo pasto

    /// Il pasto previsto del giorno, oppure il prossimo dei tre principali ancora vuoto.
    private func nextMeal(_ meals: [J]) -> (meal: String, time: String)? {
        if let p = meals.first(where: { !$0["items"].array.isEmpty && $0["planned"].bool }) { return (p["meal"].str, p["time"].str) }
        guard date >= core.today else { return nil }
        let now = core.nowTime
        for name in ["Colazione", "Pranzo", "Cena"] {
            let m = meals.first { $0["meal"].str == name }
            let tm = NutFormat.defaultTimes[name] ?? "12:00"
            if m?["items"].array.isEmpty ?? true, date > core.today || tm >= NutFormat.shift(minutes: -120, of: now) { return (name, tm) }
        }
        return nil
    }

    private func nextMealCard(_ n: (meal: String, time: String), target: Double?, items: [J], vis: NutVisibility, t: CraftTheme) -> some View {
        NutCard {
            VStack(spacing: 0) {
                plannedHeader(n.meal, time: n.time, t: t)
                if let target, target > 0 { Text("Per questo pasto circa \(NutFormat.int(target)) kcal").nutFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 6) }
                plannedRows(items, vis: vis)
                NutButton(title: String(localized: "Aggiungi a \(L10n.s(n.meal))")) { router.nutOpen("aggiungi", ["meal": n.meal, "date": date == core.today ? nil : date]) }.padding(.top, 4).padding(.bottom, items.isEmpty ? 10 : 0)
                if !items.isEmpty { NutButton(title: "Ho mangiato questo: registra", style: .text) { register(items) } }
            }
        }
    }

    private func plannedCard(_ m: J, vis: NutVisibility, t: CraftTheme) -> some View {
        NutCard {
            VStack(spacing: 0) {
                plannedHeader(m["meal"].str, time: m["time"].str, t: t)
                plannedRows(m["items"].array, vis: vis)
                NutButton(title: "Ho mangiato questo: registra", style: .text) { register(m["items"].array) }.nutTopRule()
            }
        }
    }

    private func plannedHeader(_ meal: String, time: String, t: CraftTheme) -> some View {
        Button { router.nutOpen("pasto", ["meal": meal, "date": date == core.today ? nil : date]) } label: {
            HStack(spacing: 10) {
                NutGlyph(name: "food")
                Text(L10n.s(meal)).nutFont(17, .semibold).tracking(-0.3)
                Spacer()
                Text(L10n.s(time.isEmpty ? "prevista" : String(localized: "prevista \(time)"))).nutFont(13).foregroundStyle(t.sub)
                CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Apre il pasto")
    }

    /// Cosa è previsto, in due righe: il dettaglio sta nel pasto, e il pulsante principale resta in vista.
    @ViewBuilder private func plannedRows(_ items: [J], vis: NutVisibility) -> some View {
        if !items.isEmpty {
            NutRow(title: items.map { L10n.s($0["name"].str) }.joined(separator: ", "),
                   detail: vis.kcal ? Fmt.kcal(items.reduce(0) { $0 + ($1["kcal"].double ?? 0) }) + L10n.s(" pianificate") : nil, minHeight: 44).nutTopRule()
        }
    }

    private func register(_ items: [J]) {
        do {
            for it in items { try core.run("nutrition.diary.update", ["id": it["id"].int ?? 0, "planned": false]) }
            plannedError = nil
        } catch let e as CoreFailure { plannedError = String(localized: "Registrazione interrotta: \(e.message)") } catch { plannedError = L10n.s("Registrazione interrotta.") }
    }

    // MARK: Pasti

    private func mealCard(_ m: J, vis: NutVisibility, t: CraftTheme) -> some View {
        let name = m["meal"].str
        return NutCard {
            VStack(spacing: 0) {
                Button { router.nutOpen("pasto", ["meal": name, "date": date == core.today ? nil : date]) } label: {
                    HStack(spacing: 10) {
                        NutGlyph(name: "food")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(L10n.s(name)).nutFont(17, .semibold).tracking(-0.3)
                            if !m["time"].str.isEmpty { Text(L10n.s(m["time"].str)).nutFont(13).foregroundStyle(t.sub) }
                        }
                        Spacer(minLength: 6)
                        if vis.kcal { Text(L10n.s(m["target_kcal"].double.map { String(localized: "\(NutFormat.int(m["kcal"].double)) di \(NutFormat.int($0)) kcal") } ?? Fmt.kcal(m["kcal"].double))).nutFont(13).foregroundStyle(t.sub) }
                        CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
                    }.frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(vis.kcal ? String(localized: "\(L10n.s(name)), \(Fmt.kcal(m["kcal"].double)). Apre il pasto") : String(localized: "\(L10n.s(name)). Apre il pasto"))
                VStack(spacing: 0) {
                    ForEach(Array(m["items"].array.enumerated()), id: \.element.id) { i, it in
                        NutRow(title: it["name"].str, detail: itemDetail(it), value: vis.kcal ? Fmt.kcal(it["kcal"].double) : nil, minHeight: 50) { openItem(it) }.nutTopRule()
                    }
                }
            }
        }
    }

    private func openItem(_ it: J) {
        let day = date == core.today ? nil : date
        if it["quick"].bool { router.nutOpen("veloce", ["id": it["quick_id"].string, "date": date]) }
        else { router.nutOpen("scheda", ["entry": it.id, "date": day]) }
    }

    private func itemDetail(_ it: J) -> String {
        // Lo stato si dice solo quando non è «mangiato»: previsto, saltato, condiviso, buttato, avanzato
        // restano nel diario ma non contano nei totali, e la riga deve farlo capire senza aprire la voce.
        let state = NutDiaryStatus.label(it["status"].str)
        if it["quick"].bool { return state.map { L10n.s("Scritto a mano") + " · \($0)" } ?? L10n.s("Scritto a mano") }
        let q = NutFormat.quantity(grams: it["grams"].double ?? 0, portionG: it["portion_g"].double, recipe: !it["recipe_id"].isNull)
        return state.map { "\(q) · \($0)" } ?? q
    }

    /// Fibre, zuccheri, saturi e sale del giorno. Se per qualche voce il dato manca, lo si dice.
    @ViewBuilder private func nutrientsCard(_ list: [J], t: CraftTheme) -> some View {
        if list.contains(where: { !$0["grams"].isNull }) {
            NutCard {
                VStack(spacing: 0) {
                    HStack { Text("Altri valori").nutFont(17, .semibold).tracking(-0.3); Spacer() }.frame(minHeight: 50)
                    ForEach(list, id: \.id) { n in
                        let missing = n["missing"].int ?? 0
                        HStack {
                            Text(L10n.s(n["label"].str)).nutFont(15)
                            Spacer()
                            Text(L10n.s(n["grams"].isNull ? L10n.s("dato assente") : (missing > 0 ? L10n.s("almeno ") : "") + NutFormat.g(n["grams"].double, digits: n["key"].str == "salt" ? 2 : 1))).nutFont(13).foregroundStyle(t.sub)
                        }.frame(minHeight: 36).nutTopRule().accessibilityElement(children: .combine)
                    }
                    if list.contains(where: { ($0["missing"].int ?? 0) > 0 }) {
                        Text("«Almeno»: per qualche alimento il dato non c'è.").nutFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    }
                }
            }
        }
    }

    /// La finestra del digiuno, solo se la persona l'ha accesa in Obiettivi.
    @ViewBuilder private func fastCard(t: CraftTheme) -> some View {
        // Il conto scorre da solo: la scheda si rilegge a ogni minuto.
        TimelineView(.everyMinute) { _ in
            let f = core.get("nutrition.fast.get", ["time": core.nowTime])
            if f["enabled"].bool {
                let left = f["minutes_left"].int ?? 0
                let open = f["eating"].bool
                let whole = open ? f["window_minutes"].int ?? 0 : 1440 - (f["window_minutes"].int ?? 0)
                let span = left >= 60 ? "\(left / 60) h \(left % 60) min" : "\(left) min"
                NutCard(pad: true) {
                    Button { router.nutOpen("obiettivi") } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(L10n.s(span)).nutFont(28, .semibold).tracking(-1)
                                Text(L10n.s(open ? L10n.s("alla chiusura") : L10n.s("all'apertura"))).nutFont(15).foregroundStyle(t.sub)
                                Spacer()
                                CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
                            }
                            NutBar(value: whole > 0 ? Double(whole - left) / Double(whole) : 0, height: 8)
                            Text("Si mangia dalle \(f["from"].str) alle \(f["to"].str)").nutFont(13).foregroundStyle(t.sub)
                        }.contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Acqua: un bicchiere da 250 ml a tocco; il traguardo c'è solo se la persona lo scrive.
    private func waterCard(t: CraftTheme) -> some View {
        let w = core.nutGet("nutrition.water.day", ["date": date])
        let ml = w["ml"].double ?? 0
        let goal = w["goal_ml"].double
        return NutCard(pad: true) {
            HStack(spacing: 8) {
                Button { waterGoalText = goal.map { Fmt.typed($0, digits: 0) } ?? ""; askWaterGoal = true } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Acqua").nutFont(17, .semibold).tracking(-0.3)
                        Text("\(NutFormat.int(ml)) ml" + (goal.map { String(localized: " di \(NutFormat.int($0))") } ?? L10n.s(" · tocca per un traguardo"))).nutFont(13).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Cambia il traguardo")
                waterButton("−", "Togli 250 millilitri", t) { core.perform("nutrition.water.add", ["date": date, "ml": -250]) }.disabled(ml == 0).opacity(ml == 0 ? 0.4 : 1)
                waterButton("+250", "Aggiungi 250 millilitri", t) { core.perform("nutrition.water.add", ["date": date, "ml": 250]) }
            }
            if let goal, goal > 0 { NutBar(value: ml / goal, height: 8).padding(.top, 10) }
        }
        .alert("Traguardo dell'acqua", isPresented: $askWaterGoal) {
            TextField("millilitri", text: $waterGoalText)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("Fatto") {
                let text = waterGoalText.trimmingCharacters(in: .whitespaces)
                core.perform("nutrition.water.set_goal", ["ml": text.isEmpty ? 0 : (Fmt.plain(text) ?? -1)])
            }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Millilitri al giorno. Lascia vuoto per toglierlo.") }
    }

    private func waterButton(_ title: String, _ label: String, _ t: CraftTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.s(title)).nutFont(15, .semibold).foregroundStyle(t.ink).frame(minWidth: 48, minHeight: 44).padding(.horizontal, 4)
                .background(Capsule().fill(t.background))
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }

    private func weightCard() -> some View {
        let e = core.nutGet("nutrition.energy", ["date": date])
        return NutCard { NutRow(glyph: "scale", title: "Peso", detail: CraftStore.noHealth ? L10n.s("Dall'ultima misura") : L10n.s("Dall'ultima misura in Salute"), value: e.isNull ? "—" : Fmt.kg(e["weight_kg"].double)) }
    }

    private func linksCard(planOn: Bool) -> some View {
        NutCard {
            VStack(spacing: 0) {
                NutRow(glyph: "week", title: "Settimana", chevron: true) { router.nutOpen("settimana") }
                NutRow(glyph: "pot", title: "Ricette e pasti salvati", chevron: true) { router.nutOpen("salvati", ["meal": NutFormat.suggestedMeal(now: core.nowTime), "date": date == core.today ? nil : date]) }.nutTopRule()
                NutRow(glyph: "list", title: "Lista della spesa", chevron: true) { router.nutOpen("spesa") }.nutTopRule()
                NutRow(glyph: "pot", title: "Credenza", chevron: true) { router.nutOpen("credenza", [:]) }.nutTopRule()
                NutRow(glyph: "target", title: "Obiettivi e cosa vedere", chevron: true) { router.nutOpen("obiettivi") }.nutTopRule()
                if planOn { NutRow(glyph: "doc", title: "Piano alimentare", chevron: true) { router.nutOpen("piano", ["date": date]) }.nutTopRule() }
            }
        }
    }
}

extension NutFormat {
    /// Il lunedì della settimana di una data AAAA-MM-GG.
    static func monday(of iso: String) -> String {
        guard let d = CoreStore.dayFormatter.date(from: iso) else { return iso }
        return shift(iso, days: -((Calendar(identifier: .gregorian).component(.weekday, from: d) + 5) % 7))
    }

    /// «HH:MM» spostata di qualche minuto, per confrontare le ore come testo.
    static func shift(minutes: Int, of time: String) -> String {
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count >= 2 else { return time }
        let m = max(0, min(23 * 60 + 59, p[0] * 60 + p[1] + minutes))
        return String(format: "%02d:%02d", m / 60, m % 60)
    }
}

// MARK: - Il giorno per ore

/// Una riga per ora, con ciò che si è mangiato e un «+» per aggiungere a quell'ora.
struct NutTimeline: View {
    let date: String
    let meals: [J]
    let showKcal: Bool
    let open: (J) -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let items = meals.flatMap { $0["items"].array }
        func hour(_ it: J) -> Int? { Int(it["time"].str.prefix(2)) }
        let hours = items.compactMap(hour)
        let first = min(6, hours.min() ?? 6), last = max(22, hours.max() ?? 22)
        let now = date == core.today ? Int(core.nowTime.prefix(2)) : nil
        let loose = items.filter { hour($0) == nil }
        return NutCard {
            VStack(spacing: 0) {
                if !loose.isEmpty { row("—", loose, hour: nil, now: false, t) }
                ForEach(first...last, id: \.self) { h in
                    row(String(format: "%02d", h), items.filter { hour($0) == h }, hour: h, now: h == now, t).nutTopRule(h > first || !loose.isEmpty)
                }
            }
        }
    }
    private func row(_ label: String, _ list: [J], hour: Int?, now: Bool, _ t: CraftTheme) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(L10n.s(label)).nutFont(15, now ? .semibold : .regular).foregroundStyle(now ? t.nutFood : t.sub).nutWidth(28, .leading).frame(minHeight: 44)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(list, id: \.id) { it in
                    Button { open(it) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(it["name"].str)).nutFont(15, .medium).foregroundStyle(t.ink).lineLimit(1)
                                Text(L10n.s(it["time"].str + (it["planned"].bool ? L10n.s(" · pianificato") : ""))).nutFont(13).foregroundStyle(t.sub)
                            }
                            Spacer(minLength: 6)
                            if showKcal { Text(L10n.s(Fmt.kcal(it["kcal"].double))).nutFont(13).foregroundStyle(t.sub) }
                        }.frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).opacity(it["planned"].bool ? 0.6 : 1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let hour {
                Button { router.nutOpen("registra", ["tab": "cerca", "time": String(format: "%02d:00", hour), "date": date == core.today ? nil : date]) } label: {
                    CraftIcon(name: "plus", size: 17).foregroundStyle(t.sub).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Aggiungi alle \(L10n.s(label))")
            }
        }.frame(minHeight: 44)
    }
}

/// Calendario del mese per saltare a un giorno.
struct NutCalendarSheet: View {
    let date: String
    let pick: (String) -> Void
    @State private var day = Date()
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 12) {
            DatePicker("Giorno", selection: $day, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(t.nutFood).environment(\.locale, L10n.locale)
            NutButton(title: "Vai a questo giorno") { pick(CoreStore.dayFormatter.string(from: day)) }
        }.padding(18).background(t.background).foregroundStyle(t.ink)
            .presentationDetents([.medium, .large])
            .onAppear { if let d = CoreStore.dayFormatter.date(from: date) { day = d } }
    }
}

// MARK: - Un giorno qualsiasi (aperto dalla settimana)

struct NutDayScreen: View {
    let date: String
    var body: some View { NutDiaryScreen(date: date, root: false) }
}

// MARK: - Dettaglio di un pasto

struct NutMealScreen: View {
    let meal: String
    let date: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copyChoices = false
    @State private var info: String?
    /// Ciò che è stato tolto, per «Annulla» per qualche secondo.
    @State private var undo: (text: String, items: [J])?
    @State private var undoTask: Task<Void, Never>?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = core.nutGet("nutrition.diary.day", ["date": date])
        let m = day["meals"].array.first { $0["meal"].str == meal } ?? J(nil)
        let items = m["items"].array
        let pending = items.filter { $0["planned"].bool }
        let planned = m["planned"].bool && !items.isEmpty
        NutScreen(title: meal, trailing: NutTrail(icon: "plus", label: String(localized: "Aggiungi a \(L10n.s(meal))"), action: { router.nutOpen("aggiungi", ["meal": meal, "date": date == core.today ? nil : date]) })) {
            if items.isEmpty {
                NutCard(pad: true) { NutEmpty(icon: "food", title: "Nessun alimento", text: String(localized: "Aggiungi quello che mangi: \(L10n.s(meal).lowercased()) resta in questa pagina.")) }
            } else {
                NutCard {
                    VStack(spacing: 0) {
                        HStack {
                            Text(L10n.s(planned ? String(localized: "Previsto per le \(m["time"].str)") : (m["time"].str.isEmpty ? "" : String(localized: "Alle \(m["time"].str)")))).nutFont(13).foregroundStyle(t.sub)
                            Spacer()
                            Text(L10n.s(Fmt.kcal(m["kcal"].double))).nutFont(15, .semibold)
                        }.frame(minHeight: 44)
                        ForEach(items, id: \.id) { it in
                            NutRow(title: it["name"].str, detail: NutDiaryStatus.detail(it),
                                   value: Fmt.kcal(it["kcal"].double), chevron: true, minHeight: 48) {
                                if it["quick"].bool { router.nutOpen("veloce", ["id": it["quick_id"].string, "date": date]) }
                                else { router.nutOpen("scheda", ["entry": it.id, "date": date == core.today ? nil : date]) }
                            }.nutTopRule()
                        }
                    }
                }
                if !planned {
                    NutNote(String(localized: "Proteine \(NutFormat.int(items.reduce(0) { $0 + ($1["protein"].double ?? 0) })) g · Carboidrati \(NutFormat.int(items.reduce(0) { $0 + ($1["carbs"].double ?? 0) })) g · Grassi \(NutFormat.int(items.reduce(0) { $0 + ($1["fat"].double ?? 0) })) g"))
                }
                if let info { NutNote(info, center: true) }
                if !planned && !pending.isEmpty { NutButton(title: String(localized: "Registra le voci pianificate (\(pending.count))"), style: .ghost) { register(pending) } }
                NutLabel(String(localized: "Altro per \(L10n.s(meal))"))
                NutCard {
                    VStack(spacing: 0) {
                        NutRow(glyph: "calendar", title: String(localized: "Copia \(L10n.s(meal).lowercased()) in un altro giorno"), detail: "Duplica queste voci su domani, su oggi o da ieri", chevron: true, minHeight: 50) { copyChoices = true }
                        NutRow(glyph: "pot", title: String(localized: "Salva \(L10n.s(meal).lowercased()) per riusarlo"), detail: "Lo ritrovi in «Ricette e pasti salvati»", chevron: true, minHeight: 50) { saveAsMeal(items) }.nutTopRule()
                        NutRow(glyph: "trash", title: String(localized: "Togli tutto da \(L10n.s(meal))"), detail: "Per qualche secondo puoi annullare", minHeight: 50) { clearAll(items) }.nutTopRule()
                    }
                }
            }
        } dock: {
            if planned {
                NutDock { NutButton(title: "Registra nei pasti") { register(items) } }
            } else {
                NutDock { NutButton(title: String(localized: "Aggiungi a \(L10n.s(meal))")) { router.nutOpen("aggiungi", ["meal": meal, "date": date == core.today ? nil : date]) } }
            }
        }
        .confirmationDialog("Copia \(L10n.s(meal).lowercased()) in un altro giorno", isPresented: $copyChoices, titleVisibility: .visible) {
            if NutFormat.shift(date, days: 1) != core.today { Button("Su domani (\(Fmt.date(NutFormat.shift(date, days: 1), .short)))") { copy(to: NutFormat.shift(date, days: 1)) } }
            if date != core.today { Button("Su oggi (\(Fmt.date(core.today, .short)))") { copy(to: core.today) } }
            if date == core.today { Button("Da ieri a oggi") { copyFrom(NutFormat.shift(date, days: -1)) } }
            Button("Annulla", role: .cancel) {}
        }
        .overlay(alignment: .bottom) {
            if let undo {
                HStack(spacing: 10) {
                    Text(L10n.s(undo.text)).nutFont(15).foregroundStyle(.white).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("undo.action") { restore(undo) }.nutFont(15, .semibold).foregroundStyle(Color(hex: 0xA8E0B8)).frame(minWidth: 60, minHeight: 44).contentShape(Rectangle())
                }
                .padding(.horizontal, 16).padding(.vertical, 4)
                .background(Color(hex: 0x23262D), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 14).padding(.bottom, 84)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
            }
        }
    }

    /// Toglie tutte le voci del pasto senza chiedere conferma: l'azione si annulla per sette secondi.
    private func clearAll(_ items: [J]) {
        let snapshot = items
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) {
            guard core.perform("nutrition.diary.clear_meal", ["date": date, "meal": meal]) != nil else { return }
            undo = (String(localized: "Tolte \(snapshot.count) \(snapshot.count == 1 ? "voce" : "voci") da \(L10n.s(meal))"), snapshot)
        }
        undoTask?.cancel()
        undoTask = Task {
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            if !Task.isCancelled { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { undo = nil } }
        }
    }

    /// Rimette le voci com'erano: alimenti con la stessa quantità, ora e stato «previsto»; le voci veloci con i loro valori.
    /// Ciò che non torna resta nell'avviso, e «Annulla» si può premere ancora: solo per quelle voci.
    private func restore(_ u: (text: String, items: [J])) {
        undoTask?.cancel()
        let left = Self.giveBack(core, u.items, date: date, meal: meal)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { undo = left.isEmpty ? nil : (L10n.s("Qualche voce non si è potuta rimettere."), left) }
    }
    /// Rimette le voci nel pasto una per una; restituisce quelle che non sono tornate.
    static func giveBack(_ core: CoreStore, _ items: [J], date: String, meal: String) -> [J] {
        items.filter { it in
            var a: [String: Any] = ["date": date, "meal": meal]
            if !it["status"].str.isEmpty { a["status"] = it["status"].str }
            if let tm = it["time"].string { a["time"] = tm }
            guard it["quick"].bool else {
                a["items"] = [["food_id": it["food_id"].int ?? 0, "grams": it["grams"].double ?? 0]]
                return core.perform("nutrition.diary.add", a) == nil
            }
            a["label"] = it["label"].str
            for k in ["kcal", "protein", "carbs", "fat", "grams", "alcohol"] { if let v = it[k].double { a[k] = v } }
            if it["estimated"].bool { a["estimated"] = true }
            return core.perform("nutrition.diary.quick_save", a) == nil
        }
    }

    private func copy(to target: String) {
        guard target != date else { info = "Il pasto è già in questo giorno."; return }
        if let r = core.perform("nutrition.diary.copy_meal", ["from": date, "to": target, "meal": meal]) { info = String(localized: "Copiati \(r["copied"].int ?? 0) alimenti nei pasti del \(Fmt.date(target, .medium)).") }
    }
    private func copyFrom(_ source: String) {
        if let r = core.perform("nutrition.diary.copy_meal", ["from": source, "to": date, "meal": meal]) {
            info = (r["copied"].int ?? 0) == 0 ? String(localized: "Ieri non c'è nulla in \(L10n.s(meal).lowercased()).") : String(localized: "Copiati \(r["copied"].int ?? 0) alimenti da ieri.")
        }
    }
    private func saveAsMeal(_ items: [J]) {
        let day = Fmt.date(date, .short)
        let list = items.filter { !$0["quick"].bool && $0["status"].str == "eaten" }.map { ["food_id": $0["food_id"].int ?? 0, "grams": $0["grams"].double ?? 0] as [String: Any] }
        if core.perform("nutrition.meals.save", ["name": String(localized: "\(L10n.s(meal)) del \(L10n.s(day))"), "items": list]) != nil { info = String(localized: "Salvato come «\(L10n.s(meal)) del \(L10n.s(day))» in «Ricette e pasti salvati».") }
    }
    private func register(_ items: [J]) {
        do {
            for it in items { try core.run("nutrition.diary.update", ["id": it["id"].int ?? 0, "planned": false]) }
            router.back()
        } catch let e as CoreFailure { info = String(localized: "Registrazione interrotta: \(e.message)") } catch { info = L10n.s("Registrazione interrotta.") }
    }
}

/// Colonna del valore di un macro: larga quanto serve al testo scelto.
private struct NutValueColumn: ViewModifier {
    let fixed: Bool
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder func body(content: Content) -> some View {
        // Con i caratteri di accessibilità la riga è in colonna: il valore va a capo invece di troncarsi.
        if type.isAccessibilitySize { content.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
        else if fixed { content.nutWidth(86, .trailing).lineLimit(1).minimumScaleFactor(0.8) }
        else { content.lineLimit(1).minimumScaleFactor(0.8) }
    }
}

/// Stato di una voce del diario, come lo chiama il nucleo (`status`): solo `eaten` conta nei totali.
/// Qui sta solo come si dice in italiano sulle righe; cambiare stato da interfaccia è rimandato
/// (vedi REPORT della verticale Diario): per ora lo cambiano il nucleo e l'IA collegata.
enum NutDiaryStatus {
    /// Come si dice lo stato, o nil per «mangiato» (il caso normale non ha bisogno di etichette).
    static func label(_ status: String) -> String? {
        switch status {
        case "planned": return L10n.s("pianificato")
        case "skipped": return L10n.s("saltato")
        case "shared": return L10n.s("condiviso")
        case "discarded": return L10n.s("buttato")
        case "leftover": return L10n.s("avanzato")
        default: return nil
        }
    }

    /// Riga di dettaglio di una voce nel pasto: quantità (o «Scritto a mano») più lo stato, se c'è.
    static func detail(_ it: J) -> String {
        let base = it["quick"].bool ? L10n.s("Scritto a mano") : NutFormat.quantity(grams: it["grams"].double ?? 0, portionG: it["portion_g"].double, recipe: !it["recipe_id"].isNull)
        return label(it["status"].str).map { "\(base) · \($0)" } ?? base
    }
}
