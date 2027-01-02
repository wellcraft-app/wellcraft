import SwiftUI

// I widget di Nutrizione: il giorno, l'acqua, il peso e i sette giorni. I pasti stanno in `MacDiaryDayView`.
// Nessun colore di giudizio: oltre l'obiettivo una barra resta solo piena.

extension View {
    /// Comandi o parole a destra del titolo di un `DeskTile`, quando non basta la sua azione.
    func deskTileTrail<V: View>(@ViewBuilder _ trail: () -> V) -> some View {
        overlay(alignment: .topTrailing) {
            trail().frame(height: 32).padding(.top, DeskTileMetrics.pad).padding(.trailing, DeskTileMetrics.side).environment(\.deskArea, .nutrition)
        }
    }
}

enum MacNutritionShow {
    /// «Cosa vedere», scelto negli obiettivi: `kcal`, `macros`, `bars`. Senza obiettivo si vede tutto.
    static func has(_ goal: J, _ key: String) -> Bool { goal.isNull || goal["visible"].string?.contains(key) ?? true }
    static let macros = [("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")]
    /// Le righe dei sette giorni.
    static func rows(_ goal: J) -> [(String, String)] { (has(goal, "kcal") ? [("Calorie", "kcal")] : []) + (has(goal, "macros") && has(goal, "bars") ? macros : []) }
}

/// Calorie, macro e altri valori del giorno aperto. Più largo, gli altri valori si vedono subito.
struct MacNutritionDayTile: View {
    let day: J, title: String
    let isToday: Bool
    let cell: DeskCell
    let goals: () -> Void
    @State private var others = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    /// Con i caratteri molto grandi, sul telefono, ogni cosa va sotto l'altra.
    private var big: Bool { DeskTouch.least > 0 && type.isAccessibilitySize }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), goal = day["goal"], values = day["nutrients"].array
        let kcal = MacNutritionShow.has(goal, "kcal"), macros = MacNutritionShow.has(goal, "macros")
        let wide = cell.inside > 560, room = wide || !kcal || !macros || DeskTouch.least > 0 && cell.span == .large, swapped = others && !room
        // Sul telefono la larghezza è sempre quella di una colonna: in «Ampio» gli altri valori vanno sotto.
        let phone = DeskTouch.least > 0, more = phone && cell.span == .large
        let small = !phone && cell.inside < 310, go = goal.isNull ? "Imposta un obiettivo" : "Obiettivi"
        let layout = !wide && (small || !kcal || big) ? AnyLayout(VStackLayout(spacing: small ? 10 : 18)) : AnyLayout(HStackLayout(spacing: wide ? 36 : phone ? 18 : 26))
        DeskTile(icon: "food", title: title, area: .nutrition, action: (go, go, goals)) {
            if day.isNull { Text(verbatim: "—").deskType(.big, .semibold).accessibilityHidden(true) }
            else {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 0) {
                        if swapped { list(values, t) }
                        else {
                            layout {
                                if kcal { ring(goal, small ? 104 : wide ? 150 : big ? 190 : phone && (goal["kcal"].double ?? 0) <= 0 ? 84 : 124, t).padding(6) }
                                if macros { VStack(spacing: small ? 8 : 14) { ForEach(MacNutritionShow.macros, id: \.1) { macro($0.0, $0.1, goal, t) } }.frame(maxWidth: .infinity) }
                                if room, !more { list(values, t) }
                            }
                            if more { list(values, t).padding(.top, 14) }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !day["imported"].isNull { DayTotalLine(imported: day["imported"]).padding(.top, 10).padding(.bottom, 4) }
                    footer(goal, kcal: kcal, link: !room && !values.isEmpty, swapped, t)
                }
            }
        }.animation(CraftMotion.animation(.content), value: others)
    }

    private func ring(_ goal: J, _ side: CGFloat, _ t: CraftTheme) -> some View {
        let value = DayTotals.of(day)["kcal"].double ?? 0, aim = goal["kcal"].double ?? 0
        return ZStack {
            if aim > 0 { MacRing(value: value, goal: aim, tint: t.accent(.nutrition)) }
            VStack(spacing: 1) {
                Text(NutritionWords.kcal(value)).deskType(.big, .semibold).tracking(-0.6).monospacedDigit()
                Text(aim > 0 ? String(localized: "di \(NutritionWords.kcal(aim)) kcal") : isToday ? L10n.s("kcal oggi") : "kcal").deskType(.note).foregroundStyle(t.sub)
            }
        }.dynamicTypeSize(...DynamicTypeSize.accessibility1).frame(width: side, height: side).accessibilityElement(children: .combine)
    }
    /// Senza obiettivo, o se la persona non vuole le barre, resta il numero.
    @ViewBuilder private func macro(_ name: String, _ key: String, _ goal: J, _ t: CraftTheme) -> some View {
        let sum = DayTotals.of(day), value = sum[key].double ?? 0, ref = goal[key].double.flatMap { $0 > 0 ? $0 : nil }
        // Il totale importato può non avere questo valore: resta assente, non è zero.
        let known = sum[key].double != nil
        if known, let ref, MacNutritionShow.has(goal, "bars") { MacMacroBar(name: name, value: value, goal: ref, tint: t.accent(.nutrition)) }
        else { line(name, (known ? MacFmt.number(value) : "—") + (ref.map { " / \(MacFmt.number($0))" } ?? "") + " g", t) }
    }
    private func line(_ name: String, _ value: String, _ t: CraftTheme) -> some View {
        HStack { Text(L10n.s(name)).foregroundStyle(t.sub); Spacer(minLength: 6); Text(value).monospacedDigit() }.deskType(.note).accessibilityElement(children: .combine)
    }
    private func list(_ values: [J], _ t: CraftTheme) -> some View {
        VStack(spacing: 9) { ForEach(values, id: \.["key"].str) { n in line(n["label"].str, n["grams"].double.map { "\(Fmt.n($0, digits: n["key"].str == "salt" ? 2 : 1)) g" } ?? "—", t) } }.frame(maxWidth: .infinity)
    }

    /// Quanto è stato mangiato e l'obiettivo li dice l'anello; ciò che è pianificato si dice a parte, perché non è contato.
    @ViewBuilder private func footer(_ goal: J, kcal: Bool, link: Bool, _ swapped: Bool, _ t: CraftTheme) -> some View {
        let planned = day["planned_kcal"].double ?? 0
        let note = kcal && planned > 0 && !swapped ? String(localized: "\(NutritionWords.kcal(planned)) kcal pianificate, escluse dal totale") : nil
        if note != nil || link {
            let row = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
            DeskLine().padding(.top, DeskTouch.least > 0 ? 12 : 0).padding(.bottom, DeskTouch.least > 0 ? 4 : 10)
            row {
                if let note { Text(note).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true); if !big { Spacer(minLength: 0) } }
                if link { Button(others ? L10n.s("Nascondi gli altri valori") : L10n.s("Altri valori")) { others.toggle() }.buttonStyle(.deskLink).fixedSize() }
            }.frame(minHeight: 26)
        }
    }
}

/// Acqua del giorno aperto. Più largo, anche i sei giorni prima.
struct MacWaterTile: View {
    let date: String
    let cell: DeskCell
    @Binding var settings: Bool
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), blue = t.accent(.training), wide = cell.inside > 520
        let water = core.get("nutrition.water.day", ["date": date]), ml = water["ml"].double ?? 0, goal = water["goal_ml"].double.flatMap { $0 > 0 ? $0 : nil }
        DeskTile(icon: "drop", title: "Acqua", area: .nutrition, action: ("Traguardo", "Traguardo dell’acqua", { settings = true })) {
            // Sul telefono «Largo» mette i giorni sotto.
            let phone = DeskTouch.least > 0, below = phone && cell.span == .wide
            let shape = below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 32))
            shape {
                HStack(alignment: .top, spacing: 18) {
                // Senza traguardo non c'è un «pieno»: il bicchiere dice solo se c'è acqua o no.
                NutritionGlass(level: goal.map { ml / $0 } ?? (ml > 0 ? 0.5 : 0), tint: blue, line: 3).frame(width: 50, height: 80).padding(.top, 4)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ml == 1000 ? L10n.s("1 litro") : String(localized: "\(NutritionWords.litres(ml, minDigits: 1)) litri")).deskType(.big, .semibold).tracking(-0.6).monospacedDigit()
                    if let goal {
                        Text(goal == 1000 ? L10n.s("di 1 litro") : String(localized: "di \(NutritionWords.litres(goal, minDigits: 0)) litri")).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    }
                    Spacer(minLength: phone ? 6 : 0)
                    DeskMenus(spacing: 20) {
                        Button("+ 250 ml") { add(250) }.accessibilityLabel("Aggiungi 250 ml d’acqua")
                        if ml > 0 { Button("− 250 ml") { add(-250) }.accessibilityLabel("Togli 250 ml") }
                    }.buttonStyle(.deskLink)
                }
                }.frame(maxWidth: wide ? 280 : .infinity, alignment: .leading)
                if wide || below { days(goal, blue, t).frame(height: below ? 124 : nil).dynamicTypeSize(...(phone ? DynamicTypeSize.xLarge : .accessibility5)) }
            }
        }
        .deskUnfold(isPresented: $settings, .inside(least: 230), title: "Acqua") { MacWaterGoalSheet { settings = false } }
    }
    private func add(_ ml: Double) { core.perform("nutrition.water.add", ["date": date, "ml": ml]) }

    private func days(_ goal: Double?, _ blue: Color, _ t: CraftTheme) -> some View {
        let list = (-6...0).map { MacFmt.shift(date, days: $0) }.map { (day: $0, ml: core.get("nutrition.water.day", ["date": $0])["ml"].double ?? 0) }
        let top = max(goal ?? 0, list.map(\.ml).max() ?? 0, 1)
        return HStack(spacing: 8) {
            ForEach(list, id: \.day) { d in
                VStack(spacing: 3) {
                    Text(d.ml > 0 ? NutritionWords.litres(d.ml, minDigits: 1) : "—").deskType(.note).monospacedDigit().foregroundStyle(d.ml > 0 ? t.ink : t.sub)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 6).fill(blue.opacity(0.12)).overlay(alignment: .bottom) { RoundedRectangle(cornerRadius: 6).fill(blue).frame(height: g.size.height * max(0, d.ml) / top) }
                    }.frame(maxWidth: 44)
                    Text(d.day == core.today ? L10n.s("oggi") : NutritionWords.weekday(d.day, "EEE")).deskType(.note, d.day == date ? .semibold : .regular).foregroundStyle(d.day == date ? t.ink : t.sub)
                }.lineLimit(1).frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore).accessibilityLabel(NutritionWords.weekday(d.day)).accessibilityValue(d.ml == 1000 ? L10n.s("1 litro") : String(localized: "\(NutritionWords.litres(d.ml, minDigits: 1)) litri"))
            }
        }
    }
}

/// Il traguardo dell'acqua: lo scrive la persona, nessuno lo propone. Vuoto, si toglie.
struct MacWaterGoalSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Traguardo dell’acqua").deskType(.head, .semibold).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                TextField("Traguardo in millilitri", text: $text).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(120).deskDigits()
                    .labelsHidden().focused($typing).onSubmit(save).accessibilityLabel("Traguardo in millilitri")
                Text("ml al giorno")
            }
            Text(L10n.s(wrong ? "Scrivi un numero fra 0 e 10.000." : "Vuoto, nessun traguardo.")).deskType(.note).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Annulla", action: close).deskCancel()
                Button("Salva", action: save).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction)
            }
        }.deskDraft(text).deskSheet(width: 360, pad: 24, inside: 420)
        .onAppear { if let g = goal { text = Fmt.typed(g, digits: 0) }; typing = true }
    }
    private var goal: Double? { core.get("nutrition.water.day", ["date": core.today])["goal_ml"].double.flatMap { $0 > 0 ? $0 : nil } }
    private func save() {
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        guard let v = empty ? 0 : Fmt.read(text, was: goal, digits: 0), (0...10_000).contains(v) else { wrong = true; return }
        if core.perform("nutrition.water.set_goal", ["ml": v]) != nil { close() }
    }
}

/// Il peso: l'ultimo misurato, il confronto con quattro settimane prima e la linea (cinque settimane; più largo, tre mesi). Nessun commento.
struct MacWeightTile: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var weighing = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // Sul telefono «Largo» mette la linea dei tre mesi sotto; con i caratteri molto grandi ci va sempre.
        let phone = DeskTouch.least > 0, below = phone && (cell.span == .wide || type.isAccessibilitySize)
        let t = CraftTheme(dark: scheme == .dark), wide = cell.inside > 520 || phone && cell.span == .wide
        let list = NutritionWeighing.list(core.get("training.body.list", ["kind": "weight"]).array), last = list.first
        let points = Array(list.prefix { ago($0.date) <= (wide ? 91 : 35) }.reversed())
        let again = last?.date == core.today
        DeskTile(icon: "scale", title: "Peso", area: .nutrition, action: (again ? "Correggi" : "Registra", again ? "Correggi il peso di oggi" : "Registra il peso", { weighing = true })) {
            if let last {
                let shape = below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 20))
                shape {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(Fmt.n(last.kg, digits: 1)) kg").deskType(.big, .semibold).tracking(-0.6).monospacedDigit()
                        ForEach(notes(list, last, wide), id: \.self) { Text($0).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                    }.frame(width: points.count < 2 || below ? nil : wide ? 210 : phone ? 132 : 116, alignment: .leading)
                    if points.count > 1 {
                        VStack(spacing: 4) {
                            chart(points, t).frame(height: phone ? (below ? 120 : 76) : nil).frame(maxHeight: wide ? .infinity : 70 + (phone ? 50 : 0))
                            if wide { HStack { Text(Fmt.date(points[0].date, .short)); Spacer(); Text(Fmt.date(last.date, .short)) }.deskType(.axis).foregroundStyle(t.sub).accessibilityHidden(true) }
                        }
                    }
                }.frame(maxHeight: .infinity)
            } else { Text("Nessun peso registrato.").deskType(.body).foregroundStyle(t.sub) }
        }
        .deskUnfold(isPresented: $weighing, .inside(least: 230), title: "Peso") {
            // La linea resta dov'era; in Piccolo non c'è posto, e resta l'ultimo peso.
            MacWeightSheet(last: last, line: points.count > 1 && (wide || phone) ? AnyView(chart(points, t).frame(height: phone ? 76 : 64)) : nil, wide: wide && !phone) { weighing = false }
        }
        .onChange(of: nav.pending, initial: true) { _, _ in
            // Un attimo dopo: il riquadro deve già stare al suo posto perché il modulo si apra lì.
            if nav.take({ $0 == .weight }) != nil { Task { @MainActor in try? await Task.sleep(nanoseconds: 120_000_000); weighing = true } }
        }
    }
    private func ago(_ iso: String) -> Int { MacFmt.daysBetween(iso, core.today) }
    private func notes(_ list: [NutritionWeighing], _ last: NutritionWeighing, _ wide: Bool) -> [String] {
        let then = list.first { ago($0.date) >= 28 }.flatMap { ago($0.date) <= 35 && $0.id != last.id ? $0 : nil }
        let past = then.map { String(localized: "\(Fmt.n($0.kg, digits: 1)) kg quattro settimane fa") }, when = String(localized: "Ultima misura: \(Fmt.date(last.date))")
        return wide ? [past, when].compactMap { $0 } : [past ?? when]
    }
    private func chart(_ points: [NutritionWeighing], _ t: CraftTheme) -> some View {
        let values = points.map(\.kg), low = values.min() ?? 0, high = values.max() ?? 0
        // Almeno due chili di scala: mezzo chilo di differenza non deve sembrare un precipizio.
        let span = max(high - low, 2), base = (low + high - span) / 2
        let first = ago(points[0].date), length = Double(max(1, first - ago(points[points.count - 1].date)))
        let spots = points.map { p in (x: Double(first - ago(p.date)) / length, y: (p.kg - base) / span) }
        return GeometryReader { g in
            let width = Double(g.size.width) - 12, tall = Double(g.size.height) - 12
            let at = spots.map { s in CGPoint(x: 6 + width * s.x, y: 6 + tall * (1 - s.y)) }
            DrawIn { p in Path { path in path.addLines(at) }.trim(from: 0, to: p).stroke(t.accent(.nutrition), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)) }
            Circle().fill(t.accent(.nutrition)).frame(width: 11, height: 11).lightsUp(after: 0.6).position(at[at.count - 1])
            ChartProbe(spots: zip(points, at).map { p, c in ChartSpot(x: c.x, y: c.y, text: "\(Fmt.date(p.date, .short)) · \(Fmt.n(p.kg, digits: 1)) kg") })
        }
        .accessibilityElement().accessibilityLabel("Andamento del peso")
        .accessibilityValue(String(localized: "Da \(Fmt.n(values.first, digits: 1)) a \(Fmt.n(values.last, digits: 1)) kg"))
    }
}

/// Sette giorni, una colonna per giorno: calorie e macro rispetto all'obiettivo. Una colonna apre il suo giorno.
struct MacNutritionWeekTile: View {
    let week: J, title: String, selected: String
    let cell: DeskCell
    let open: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private let names: CGFloat = 84, gap: CGFloat = 5

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), goal = week["goal"], days = week["days"].array, rows = MacNutritionShow.rows(goal)
        // Sul telefono una colonna è larga quanto un dito: del giorno c'è l'iniziale, e i numeri si leggono aprendolo.
        let phone = DeskTouch.least > 0, space: CGFloat = phone ? 5 : 8
        let column = (cell.inside - names - 7 * space) / 7, two = !phone && cell.tall && column < 100
        let head: CGFloat = two ? 36 : 18, count = CGFloat(max(1, rows.count))
        let bar = min(cell.tall ? 46 : 34, max(12, (cell.inner - head - gap * count) / count))
        DeskTile(icon: "week", title: title, area: .nutrition) {
            if !days.contains(where: { $0["logged"].bool }) {
                Text("Qui compaiono i giorni in cui registri i pasti.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: space) {
                    VStack(alignment: .leading, spacing: gap) {
                        Color.clear.frame(height: head)
                        ForEach(rows, id: \.1) { Text(L10n.s($0.0)).deskType(.note).foregroundStyle(t.sub).lineLimit(1).frame(height: bar) }
                    }.frame(width: names, alignment: .leading).accessibilityHidden(true)
                    ForEach(days, id: \.["date"].str) { d in day(d, rows, days, goal, column, head, bar, two, t) }
                }.frame(maxHeight: .infinity).dynamicTypeSize(...(phone ? DynamicTypeSize.large : .accessibility5))
                if days.contains(where: { $0["imported"].bool }) { Text("Una lineetta sotto il giorno: totale importato").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                if phone { Text(goal.isNull ? L10n.s("Barra piena: il giorno più alto") : L10n.s("Barra piena: l’obiettivo")).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
        .deskTileTrail {
            if cell.inside > 480, days.contains(where: { $0["logged"].bool }) {
                Text(goal.isNull ? L10n.s("Barra piena: il giorno più alto") : L10n.s("Barra piena: l’obiettivo")).deskType(.note).foregroundStyle(t.sub)
            }
        }
    }
    private func spoken(_ r: (String, String), _ d: J) -> String {
        guard let v = d[r.1].double else { return "\(L10n.s(r.0)) —" }
        return r.1 == "kcal" ? String(localized: "\(NutritionWords.kcal(v)) kcal") : "\(L10n.s(r.0)) \(MacFmt.number(v)) g"
    }
    private func day(_ d: J, _ rows: [(String, String)], _ days: [J], _ goal: J, _ column: CGFloat, _ head: CGFloat, _ bar: CGFloat, _ two: Bool, _ t: CraftTheme) -> some View {
        let iso = d["date"].str, logged = d["logged"].bool, on = iso == selected, tint = t.accent(.nutrition)
        let total = logged && MacNutritionShow.has(goal, "kcal") ? NutritionWords.kcal(d["kcal"].double ?? 0) : nil
        let imported = d["imported"].bool, said = (imported ? L10n.s("Totale importato") + ": " : "") + (logged ? rows.map { spoken($0, d) }.joined(separator: ", ") : L10n.s("Niente di registrato"))
        let label = two ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
        return Button { open(iso) } label: {
            VStack(spacing: gap) {
                label {
                    Text(DeskTouch.least > 0 ? NutritionWords.weekday(iso, "EEEEE").uppercased() : iso == core.today ? L10n.s("oggi") : NutritionWords.weekday(iso, "EEE")).deskType(.note, on ? .bold : .regular).foregroundStyle(on ? t.ink : t.sub)
                    // Il totale si legge dove ci sta; altrove è nel suggerimento e aprendo il giorno.
                    if let total, two || column >= 100 { Text(verbatim: column >= 130 ? "\(total) kcal" : total).deskType(.note).foregroundStyle(on ? t.ink : t.sub).monospacedDigit() }
                }.lineLimit(1).frame(height: head).overlay(alignment: .bottom) { if imported { Rectangle().fill(t.sub).frame(width: 16, height: 1.5).offset(y: 2) } }
                ForEach(rows, id: \.1) { r in
                    let full = goal[r.1].double.flatMap { $0 > 0 ? $0 : nil } ?? max(1, days.compactMap { $0[r.1].double }.max() ?? 1)
                    GeometryReader { g in
                        Rectangle().fill(tint.opacity(logged ? 0.16 : 0.07)).overlay(alignment: .leading) {
                            DrawIn(delay: Double(days.firstIndex { $0["date"].str == iso } ?? 0) * 0.05) { p in Rectangle().fill(tint).frame(width: logged ? g.size.width * min(1, max(0, (d[r.1].double ?? 0) / full)) * p : 0) }
                        }
                    }
                    .frame(height: bar).clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay { if on { RoundedRectangle(cornerRadius: 7).stroke(t.ink, lineWidth: 2) } }
                }
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle(scale: 1)).help("\(NutritionWords.weekday(iso)): \(said)")
        .accessibilityLabel("Apri \(NutritionWords.weekday(iso))").accessibilityValue(said).accessibilityAddTraits(on ? .isSelected : [])
    }
}
