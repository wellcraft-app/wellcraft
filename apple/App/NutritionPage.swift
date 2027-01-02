import SwiftUI

// Pezzi della pagina Nutrizione, uguali su Mac e iPhone: quanto manca, il bicchiere, i sette giorni, il peso.
// Solo parole e disegno: i dati arrivano già letti dal nucleo e le azioni tornano alla pagina. Nessun voto né colore di giudizio.

enum NutritionWords {
    static func kcal(_ v: Double) -> String { Fmt.n(v.rounded(), digits: 0) }
    /// Una formula sola, uguale sotto e sopra l'obiettivo e per ogni giorno: «1.110 di 2.250 kcal».
    static func amount(_ eaten: Double, of goal: Double?) -> String {
        goal.flatMap { $0 > 0 ? $0 : nil }.map { String(localized: "\(kcal(eaten)) di \(kcal($0)) kcal") } ?? String(localized: "\(kcal(eaten)) kcal")
    }
    static func litres(_ ml: Double, minDigits: Int) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(minDigits...2)).locale(L10n.locale)) }
    static func date(_ iso: String) -> Date? { CoreStore.dayFormatter.date(from: iso) }
    static func weekday(_ iso: String, _ format: String = "EEEE d") -> String { date(iso).map { Fmt.italian(format).string(from: $0) } ?? iso }
}

/// Un comando scritto, senza riquadro: il colore dell'area e almeno 30 punti (44 sul telefono) da toccare.
struct NutritionLink: View {
    let title: String
    var quiet = false
    let run: () -> Void
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    static let side: CGFloat = 44
    #else
    static let side: CGFloat = 30
    #endif
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: run) {
            Text(L10n.s(title)).todayFont(14, .semibold).foregroundStyle(quiet ? t.sub : t.accent(.nutrition)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: Self.side == 44 ? 44 : nil, minHeight: Self.side).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1))
    }
}

/// Le calorie mangiate sull'obiettivo: lo stesso anello in Oggi e in Nutrizione.
struct NutritionRing: View {
    let kcal: Double, aim: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), tint = t.accent(.nutrition)
        ZStack {
            if aim > 0 {
                Circle().stroke(tint.opacity(0.16), lineWidth: 11)
                DrawIn { p in Circle().trim(from: 0, to: min(1, kcal / aim) * p).stroke(tint, style: StrokeStyle(lineWidth: 11, lineCap: .round)).rotationEffect(.degrees(-90)) }
            }
            VStack(spacing: 1) {
                Text(NutritionWords.kcal(kcal)).todayFont(22, .semibold).tracking(-0.6).monospacedDigit()
                Text(aim > 0 ? String(localized: "di \(NutritionWords.kcal(aim)) kcal") : L10n.s("kcal oggi")).todayFont(12).foregroundStyle(t.sub)
            }.lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 14).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }.frame(width: 120, height: 120).padding(6).accessibilityElement(children: .combine)
    }
}

/// Quanto manca, i macro con il loro riferimento e gli obiettivi. Rispetta ciò che la persona ha scelto di vedere.
struct NutritionSummary: View {
    let day: J
    let isToday: Bool
    let goals: () -> Void
    @State private var others = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let goal = day["goal"]
        let shows = { (key: String) in goal.isNull || goal["visible"].string?.contains(key) ?? true }
        let words = NutritionWords.amount(DayTotals.of(day)["kcal"].double ?? 0, of: goal["kcal"].double)
        let planned = day["planned_kcal"].double ?? 0
        let aim = goal["kcal"].double ?? 0, ring = shows("kcal") && shows("bars") && aim > 0
        VStack(alignment: .leading, spacing: 14) {
            let head = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            head {
                VStack(alignment: .leading, spacing: 2) {
                    if shows("kcal") {
                        Text(words).todayFont(22, .semibold).tracking(-0.6).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                        if planned > 0 { Text("\(NutritionWords.kcal(planned)) kcal pianificate, escluse dal totale").todayFont(13).foregroundStyle(t.sub).monospacedDigit() }
                    } else {
                        Text(isToday ? L10n.s("I macro di oggi") : L10n.s("I macro del giorno")).todayFont(18, .semibold).accessibilityAddTraits(.isHeader)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                NutritionLink(title: goal.isNull ? "Imposta un obiettivo" : "Obiettivi", run: goals)
            }
            if ring {
                let row = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 20))
                row {
                    NutritionRing(kcal: DayTotals.of(day)["kcal"].double ?? 0, aim: aim)
                    if shows("macros") { VStack(spacing: 12) { macros(goal, true, t, narrow: true) }.frame(maxWidth: .infinity) }
                }
            } else if shows("macros") {
                let bars = shows("bars")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 22) { macros(goal, bars, t) }
                    VStack(spacing: 10) { macros(goal, bars, t) }
                }
            }
            if !day["nutrients"].array.isEmpty {
                NutritionLink(title: others ? "Nascondi gli altri valori" : "Altri valori") { others.toggle() }
                if others {
                    ForEach(day["nutrients"].array, id: \.id) { n in
                        HStack {
                            Text(L10n.s(n["label"].str)).foregroundStyle(t.sub)
                            Spacer()
                            Text(n["grams"].double.map { "\(Fmt.n($0, digits: n["key"].str == "salt" ? 2 : 1)) g" } ?? "—").monospacedDigit()
                        }.todayFont(13).accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .animation(CraftMotion.animation(.content), value: others)
        .animation(CraftMotion.animation(.number), value: words)
    }

    @ViewBuilder private func macros(_ goal: J, _ bars: Bool, _ t: CraftTheme, narrow: Bool = false) -> some View {
        ForEach([("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")], id: \.1) { pair in
            let (name, key) = pair
            let value = DayTotals.of(day)[key].double ?? 0, ref = goal[key].double
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(L10n.s(name))
                    Spacer(minLength: 4)
                    Text(Fmt.n(value, digits: 0) + (ref.map { " / \(Fmt.n($0, digits: 0))" } ?? "") + " g").monospacedDigit()
                }.todayFont(13).lineLimit(narrow ? 1 : nil).minimumScaleFactor(narrow ? 0.75 : 1).fixedSize(horizontal: false, vertical: true)
                if bars, let ref, ref > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(t.accent(.nutrition).opacity(0.16))
                            DrawIn { p in Capsule().fill(t.accent(.nutrition)).frame(width: g.size.width * min(1, value / ref) * p) }
                        }
                    }.frame(height: 7).accessibilityHidden(true)
                }
            }.frame(minWidth: narrow ? 0 : 140, maxWidth: .infinity).accessibilityElement(children: .combine)
        }
    }
}

/// Il nostro bicchiere: pareti che si stringono verso il fondo e l'acqua che sale, con la superficie appena mossa.
private struct NutritionGlassShape: Shape {
    /// 0 vuoto, 1 pieno. Con `water` falso disegna il contorno.
    var level: Double
    var water: Bool
    var animatableData: Double { get { level } set { level = newValue } }
    func path(in r: CGRect) -> Path {
        let inset = r.width * 0.11
        /// Il bordo sinistro all'altezza y.
        func edge(_ y: CGFloat) -> CGFloat { r.minX + inset * (y - r.minY) / r.height }
        var p = Path()
        guard water else {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + inset, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.closeSubpath()
            return p
        }
        guard level > 0 else { return p }
        let y = r.maxY - r.height * 0.9 * min(1, level), left = edge(y), right = r.maxX - (left - r.minX), wave = r.height * 0.035
        p.move(to: CGPoint(x: left, y: y))
        p.addCurve(to: CGPoint(x: right, y: y), control1: CGPoint(x: left + (right - left) * 0.35, y: y - wave), control2: CGPoint(x: left + (right - left) * 0.65, y: y + wave))
        p.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + inset, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Il bicchiere che si riempie: l'acqua sale, oscilla appena e si ferma. Con «Riduci movimento» cambia e basta.
struct NutritionGlass: View {
    let level: Double, tint: Color
    var line: CGFloat = 3.5
    var body: some View {
        ZStack {
            NutritionGlassShape(level: level, water: true).fill(tint.opacity(0.55))
            NutritionGlassShape(level: level, water: false).stroke(tint, style: StrokeStyle(lineWidth: line, lineJoin: .round))
        }
        .animation(CraftMotion.off || CraftMotion.reduced ? nil : .spring(response: 0.55, dampingFraction: 0.58), value: level).accessibilityHidden(true)
    }
}

/// Acqua del giorno: il bicchiere, i litri, «+250 ml». Il traguardo è solo quello scelto dalla persona.
struct NutritionWaterPanel: View {
    let ml: Double
    let goal: Double?
    var title = "Acqua"
    let add: (Double) -> Void
    let settings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Senza traguardo non c'è un «pieno»: il bicchiere dice solo se c'è acqua o no.
        let level = goal.map { $0 > 0 ? ml / $0 : 0 } ?? (ml > 0 ? 0.5 : 0)
        let water = t.accent(.training)
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 24))
        layout {
            NutritionGlass(level: level, tint: water).frame(width: 62, height: 100)
            VStack(alignment: .leading, spacing: 4) {
                if !title.isEmpty { Text(L10n.s(title)).todayFont(13).foregroundStyle(t.sub).accessibilityAddTraits(.isHeader) }
                Text(ml == 1000 ? L10n.s("1 litro") : String(localized: "\(NutritionWords.litres(ml, minDigits: 1)) litri"))
                    .todayFont(28, .semibold).tracking(-0.8).monospacedDigit()
                if let goal {
                    Text(goal == 1000 ? L10n.s("di 1 litro") : String(localized: "di \(NutritionWords.litres(goal, minDigits: 0)) litri")).todayFont(13).foregroundStyle(t.sub).monospacedDigit()
                }
                Button { add(250) } label: {
                    Text("+ 250 ml").todayFont(14, .semibold).foregroundStyle(t.ink).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).frame(minHeight: NutritionLink.side + 4)
                        .background(t.ink.opacity(t.dark ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityLabel("Aggiungi 250 ml d’acqua").padding(.top, 4)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { small }
                    VStack(alignment: .leading, spacing: 0) { small }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private var small: some View {
        if ml > 0 { NutritionLink(title: "Togli 250 ml", quiet: true) { add(-250) } }
        NutritionLink(title: "Traguardo", quiet: true, run: settings)
    }
}

/// Ultimi sette giorni: una barra per giorno da zero, la linea dell'obiettivo, un tocco apre il giorno.
/// Il colore non cambia sopra la linea; un giorno senza registrazioni resta semplicemente senza barra.
struct NutritionWeekBars: View {
    let days: [J]
    let goal: Double?
    let today: String
    let selected: String
    let open: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    private var height: Double { 130 }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let top = max(goal ?? 0, days.compactMap { $0["kcal"].double }.max() ?? 0, 1) * 1.08
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 8); legend(t) }
                VStack(alignment: .leading, spacing: 2) { title; legend(t) }
            }
            if !days.contains(where: { $0["logged"].bool }) {
                Text("Qui compaiono i giorni in cui registri i pasti.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            } else {
                ZStack(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 0) { ForEach(Array(days.enumerated()), id: \.offset) { bar($0.element, top, t) } }
                    if let goal {
                        Path { p in p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 2000, y: 0)) }
                            .stroke(t.ink, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .frame(height: 1).clipped().offset(y: -height * goal / top).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.frame(height: height, alignment: .bottom)
                HStack(spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                        let iso = d["date"].str
                        Text(iso == today ? L10n.s("oggi") : NutritionWords.weekday(iso, "EEE").lowercased())
                            .todayFont(13, iso == selected ? .bold : .regular).foregroundStyle(iso == selected ? t.ink : t.sub)
                            .lineLimit(1).frame(maxWidth: .infinity)
                    }
                // Sette etichette in riga: oltre questa misura non ci starebbero.
                }.dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
            }
        }
    }
    private var title: some View { HStack(spacing: 10) { TileIcon(); Text(days.last.map { $0["date"].str == today } ?? true ? L10n.s("Ultimi 7 giorni") : String(localized: "7 giorni fino al \(Fmt.date(days.last?["date"].str ?? today, .medium))")).todayFont(17, .semibold).tracking(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) } }
    private func legend(_ t: CraftTheme) -> some View {
        Text(goal.map { String(localized: "kcal · tratteggio: \(NutritionWords.kcal($0))") } ?? "kcal").todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
    }
    private func bar(_ d: J, _ top: Double, _ t: CraftTheme) -> some View {
        let iso = d["date"].str, kcal = d["kcal"].double ?? 0, logged = d["logged"].bool
        let value = logged ? (d["imported"].bool ? L10n.s("Totale importato") + ": " : "") + String(localized: "\(NutritionWords.kcal(kcal)) kcal") : L10n.s("Niente di registrato")
        return Button { open(iso) } label: {
            // La colonna intera si tocca, anche quando la barra è bassa o non c'è.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                DrawIn(delay: Double(days.firstIndex { $0["date"].str == iso } ?? 0) * 0.05) { p in
                    RoundedRectangle(cornerRadius: 6).fill(t.accent(.nutrition).opacity(iso == today ? 0.5 : 1)).frame(height: logged ? max(3, height * kcal / top) * p : 0)
                }
            }.padding(.horizontal, 4).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle(scale: 1)).help("\(NutritionWords.weekday(iso)): \(value)")
        .accessibilityLabel("Apri \(NutritionWords.weekday(iso))").accessibilityValue(value)
        .accessibilityAddTraits(iso == selected ? .isSelected : [])
    }
}

/// Le pesate di `training.body.list`, una per giorno, dalla più recente, sempre in chili.
struct NutritionWeighing: Identifiable {
    let id: Int
    let date: String
    let kg: Double
    static func list(_ rows: [J]) -> [NutritionWeighing] {
        var seen = Set<String>()
        return rows.compactMap { r in
            guard let id = r["id"].int, let v = r["value"].double, seen.insert(r["date"].str).inserted else { return nil }
            return NutritionWeighing(id: id, date: r["date"].str, kg: r["unit"].str == "lb" ? v * 0.45359237 : v)
        }
    }
}

/// Il peso: l'ultimo misurato, la linea delle ultime settimane e il confronto con quattro settimane prima. Nessun commento.
struct NutritionWeightPanel: View {
    /// Dalla più recente.
    let list: [NutritionWeighing]
    let today: String
    let add: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let recent = Array(list.prefix { ago($0.date) <= 35 }.reversed())
        VStack(alignment: .leading, spacing: 10) {
            let head = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
            head {
                HStack(spacing: 10) { TileIcon(); Text(list.first.map { String(localized: "Peso: \(Fmt.n($0.kg, digits: 1)) kg") } ?? L10n.s("Peso")).todayFont(17, .semibold).tracking(-0.3).monospacedDigit().accessibilityAddTraits(.isHeader) }
                Spacer(minLength: 8)
                Button(action: add) {
                    Text(list.first?.date == today ? L10n.s("Correggi") : L10n.s("Aggiungi")).todayFont(14, .semibold).foregroundStyle(t.accent(.nutrition)).lineLimit(1).fixedSize()
                        .frame(minHeight: NutritionLink.side).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(list.first?.date == today ? L10n.s("Correggi il peso di oggi") : L10n.s("Registra il peso"))
            }
            if recent.count > 1 { line(recent, t) }
            Text(note).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func ago(_ iso: String) -> Int {
        guard let a = NutritionWords.date(iso), let b = NutritionWords.date(today) else { return 0 }
        return Calendar(identifier: .gregorian).dateComponents([.day], from: a, to: b).day ?? 0
    }
    private var note: String {
        guard let last = list.first else { return L10n.s("Nessun peso registrato.") }
        if let then = list.first(where: { ago($0.date) >= 28 }), ago(then.date) <= 35, then.id != last.id { return String(localized: "\(Fmt.n(then.kg, digits: 1)) kg quattro settimane fa") }
        return String(localized: "Ultima misura: \(Fmt.date(last.date))")
    }
    private func line(_ points: [NutritionWeighing], _ t: CraftTheme) -> some View {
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
        .frame(height: 70).accessibilityElement().accessibilityLabel("Andamento del peso")
        .accessibilityValue(String(localized: "Da \(Fmt.n(values.first, digits: 1)) a \(Fmt.n(values.last, digits: 1)) kg"))
    }
}
