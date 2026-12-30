import SwiftUI

// Radice di Nutrizione: Cruscotto · Diario · Strategia, con la barra di ricerca fissa in basso.
// Cruscotto: tre schede da sfogliare (settimana, bilancio, oggi) e le sezioni con i riquadri piccoli; ordine e visibilità in
// `nutrition.layout.*`. Tutti i conti vengono dal nucleo (`nutrition.dashboard.get`): qui si disegna soltanto.

enum NutSection: String, CaseIterable {
    case dashboard, diary, strategy
    var title: String { switch self { case .dashboard: return "Cruscotto"; case .diary: return "Pasti"; case .strategy: return "Strategia" } }
}

/// Radice dell'area. Riapre la parte lasciata l'ultima volta; la prima volta il cruscotto.
struct NutritionView: View {
    var forced: NutSection?
    @EnvironmentObject private var core: CoreStore
    @AppStorage("nut.section") private var saved = NutSection.dashboard.rawValue
    @State private var here: NutSection?
    var body: some View {
        let first = forced ?? NutSection(rawValue: saved) ?? .dashboard
        // Legato allo stato, non a due funzioni: quelle sembrano sempre diverse e fanno ricalcolare la pagina per niente.
        let pick = $here[or: first]
        // Sul telefono la radice è NutritionPhonePage: con `forced` questa vista è aperta sopra di lei.
        #if os(iOS)
        let pushed = forced != nil
        #else
        let pushed = false
        #endif
        Group {
            switch here ?? first {
            case .dashboard: NutDashboardScreen(section: pick, pushed: pushed)
            case .diary: NutDiaryScreen(date: core.today, root: true, section: pick, pushed: pushed)
            case .strategy: NutStrategyScreen(section: pick, pushed: pushed)
            }
        }.onChange(of: here) { _, s in if let s { saved = s.rawValue } }
    }
}

private extension Optional where Wrapped == NutSection {
    subscript(or other: NutSection) -> NutSection {
        get { self ?? other }
        set { self = newValue }
    }
}

/// Le tre parti dell'area, in un solo controllo.
struct NutSectionPicker: View {
    @Binding var section: NutSection
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 2) {
            ForEach(NutSection.allCases, id: \.self) { s in
                let on = s == section
                Button { section = s } label: {
                    Text(L10n.s(s.title)).nutFont(15, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .bottom) { if on { Capsule().fill(t.nutFood).frame(height: 2).padding(.horizontal, 18) } else { Rectangle().fill(t.rule).frame(height: 1) } }
                        .contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Barra fissa in basso: cerca, codice a barre e il «+» delle scorciatoie.
struct NutSearchDock: View {
    var date: String?
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                Button { router.nutOpen("registra", ["tab": "cerca", "date": date]) } label: {
                    HStack(spacing: NutSpace.s) {
                        CraftIcon(name: "search", size: 20).foregroundStyle(t.ink)
                        Text("Cerca un alimento").nutFont(15).foregroundStyle(t.sub).lineLimit(1)
                        Spacer(minLength: 0)
                    }.padding(.leading, 16).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1))
                icon("barcode", "Leggi un codice a barre", t) { router.nutOpen("registra", ["tab": "scansiona", "date": date]) }.padding(.trailing, 6)
            }
            .background {
                // Si vede alta 38 pt: i pulsanti dentro si toccano su 44.
                ZStack {
                    if reduceTransparency { Capsule().fill(t.surface) } else { Capsule().fill(.regularMaterial); Capsule().fill(t.nutGlass) }
                }
                .overlay(Capsule().stroke(t.nutShine, lineWidth: 1))
                .craftGlassShadow(Capsule(), .black.opacity(t.dark ? 0.24 : 0.1), radius: 7, y: 4)
                .padding(.vertical, 3)
            }
            Button { router.nutOpen("scorciatoie", ["date": date]) } label: {
                CraftIcon(name: "plus", size: 20).foregroundStyle(t.onAction).frame(width: nutControl, height: nutControl).background(Circle().fill(t.action)).nutTap()
            }.buttonStyle(CraftPressStyle()).accessibilityLabel("Scorciatoie")
        }.padding(.horizontal, 6).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
    private func icon(_ name: String, _ label: String, _ t: CraftTheme, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CraftIcon(name: name, size: 21).foregroundStyle(t.ink).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(label))
    }
}

// MARK: - Cruscotto

struct NutDashboardScreen: View {
    @Binding var section: NutSection
    /// Sul telefono si apre sopra la pagina di Nutrizione: serve «Indietro».
    var pushed = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let _ = CraftPerf.body("nutrizione")
        let d = core.nutGet("nutrition.dashboard.get", ["date": core.today])
        let hero = core.nutGet("nutrition.layout.get", ["group": "hero"]).array.filter { $0["visible"].bool }.map { $0["id"].str }
        let sections = core.nutGet("nutrition.layout.get", ["group": "sections"]).array.map { $0["id"].str }
        let tiles = core.nutGet("nutrition.layout.get", ["group": "tiles"]).array.filter { $0["visible"].bool }.map { $0["id"].str }
        NutScreen(title: "Nutrizione", large: !pushed, lead: pushed ? .back : .none,
                  trailing: NutTrail(icon: "slider.horizontal.3", label: "Personalizza il cruscotto", system: true) { router.nutOpen("personalizza") }) {
            NutSectionPicker(section: $section)
            if !hero.isEmpty { NutHeroPager(ids: hero, data: d) }
            ForEach(sections, id: \.self) { s in sectionView(s, tiles: tiles.filter { NutDashboardLayout.section(of: $0) == s }, d: d, t: t) }
        } dock: { NutSearchDock() }.home()
    }

    @ViewBuilder private func sectionView(_ id: String, tiles: [String], d: J, t: CraftTheme) -> some View {
        if !tiles.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                NutLabel(NutDashboardLayout.sectionTitles[id] ?? id)
                Spacer()
                if let all = NutDashboardLayout.seeAll[id] {
                    Button { if let area = all.area { router.open(all.route, area: area) } else { router.nutOpen(all.route) } } label: {
                        Text("Vedi tutto").nutFont(14, .semibold).foregroundStyle(t.nutFood).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Vedi tutto: \(NutDashboardLayout.sectionTitles[id] ?? id)")
                }
            }.frame(minHeight: 44).padding(.bottom, -8)
            switch id {
            case "nutrients": NutNutrientsTile(day: d["week"].array.first { $0["date"].str == core.today } ?? J(nil))
            case "other": NutDataTile()
            default:
                // Due riquadri per riga; uno solo prende tutta la larghezza.
                ForEach(Array(stride(from: 0, to: tiles.count, by: 2)), id: \.self) { i in
                    HStack(alignment: .top, spacing: 10) {
                        tile(tiles[i], d)
                        if i + 1 < tiles.count { tile(tiles[i + 1], d) }
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private func tile(_ id: String, _ d: J) -> some View {
        switch id {
        case "expenditure":
            let e = d["expenditure"]
            NutTile(title: "Dispendio", sub: "Ultimi 7 giorni", value: e["enough"].bool ? NutFormat.int(e["value"].double) : nil, unit: "kcal",
                    missing: "Servono più pasti e pesate", action: { router.nutOpen("calcolo") }) {
                NutSpark(points: e["series"].array.map { ($0["value"].double, $0["low"].double, $0["high"].double) })
            }
        case "trend":
            let p = d["trend"].array
            NutTile(title: "Peso di fondo", sub: "Ultimi 7 giorni", value: p.last?["trend"].double.map { Fmt.n($0, digits: 1) }, unit: "kg",
                    missing: "Nessuna pesata", action: { router.nutOpen("settimana") }) {
                NutSpark(points: p.map { ($0["trend"].double, nil, nil) })
            }
        case "weighing", "logging":
            let key = id == "weighing" ? "weighed" : "logged"
            let days = d["habits"]["days"].array
            let monday = NutFormat.monday(of: core.today)
            let n = days.filter { $0["date"].str >= monday && $0[key].bool }.count
            NutTile(title: id == "weighing" ? L10n.s("Pesate") : L10n.s("Pasti registrati"), sub: "Ultimi 30 giorni", value: String(localized: "\(n) di 7"), unit: "questa settimana",
                    missing: "", action: { router.nutOpen("settimana") }) { NutDots(on: days.map { $0[key].bool }) }
        case "weight", "body_fat":
            let list = d["measures"][id].array
            NutTile(title: id == "weight" ? L10n.s("Peso") : L10n.s("Grasso corporeo"), sub: String(localized: "Ultime \(max(list.count, 1) == 1 ? "misure" : String(localized: "\(list.count) misure"))"), value: list.last?["value"].double.map { Fmt.n($0, digits: 1) },
                    unit: list.last?["unit"].str ?? "", missing: "Nessuna misura", action: { router.open("misure", area: .training) }) {
                NutSpark(points: list.map { ($0["value"].double, nil, nil) })
            }
        case "steps":
            let s = d["steps"].array
            let avg = s.isEmpty ? nil : s.reduce(0) { $0 + ($1["count"].double ?? 0) } / Double(s.count)
            NutTile(title: "Passi", sub: "Ultimi 7 giorni", value: avg.map { NutFormat.int($0) }, unit: "in media",
                    missing: "Tocca per scriverli", action: { router.nutOpen("passi") }) {
                NutMiniBars(values: (0..<7).map { k in s.first { $0["date"].str == NutFormat.shift(core.today, days: k - 6) }?["count"].double })
            }
        default: EmptyView()
        }
    }
}

/// Che cosa sta dove nel cruscotto: un posto solo per la pagina e per «Personalizza».
enum NutDashboardLayout {
    static let sectionTitles = ["analysis": L10n.s("Andamento"), "habits": L10n.s("Abitudini"), "body": L10n.s("Misure del corpo"), "nutrients": L10n.s("Nutrienti di oggi"), "general": L10n.s("Attività"), "other": L10n.s("Dati")]
    static let heroTitles = ["week": L10n.s("Settimana"), "balance": L10n.s("Bilancio energetico"), "today": L10n.s("Oggi")]
    static let tileTitles = ["expenditure": L10n.s("Dispendio"), "trend": L10n.s("Peso di fondo"), "weighing": L10n.s("Pesate"), "logging": L10n.s("Pasti registrati"), "weight": L10n.s("Peso"), "body_fat": L10n.s("Grasso corporeo"),
                             "nutrients": L10n.s("Nutrienti"), "steps": L10n.s("Passi"), "data": L10n.s("Alimenti, importazione, esportazione")]
    static let seeAll: [String: (route: String, area: CraftArea?)] = ["analysis": ("settimana", nil), "habits": ("settimana", nil), "body": ("misure", .training), "nutrients": ("giorno", nil)]
    static func section(of tile: String) -> String {
        switch tile {
        case "expenditure", "trend": return "analysis"
        case "weighing", "logging": return "habits"
        case "weight", "body_fat": return "body"
        case "nutrients": return "nutrients"
        case "steps": return "general"
        default: return "other"
        }
    }
}

// MARK: - Schede da sfogliare

struct NutHeroPager: View {
    let ids: [String]
    let data: J
    @State private var page: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(ids, id: \.self) { id in
                        card(id).containerRelativeFrame(.horizontal).id(id)
                    }
                }.scrollTargetLayout().padding(.vertical, 6)
            }.scrollTargetBehavior(.viewAligned).scrollPosition(id: $page).padding(.vertical, -6)
            if ids.count > 1 {
                HStack(spacing: 0) {
                    ForEach(ids, id: \.self) { id in
                        let on = (page ?? ids.first) == id
                        Button { withAnimation(CraftMotion.animation(.section)) { page = id } } label: {
                            Capsule().fill(on ? t.ink : t.edge).frame(width: on ? 16 : 6, height: 6).frame(width: 30, height: 28).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(NutDashboardLayout.heroTitles[id] ?? id)).accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }
            }
        }
    }
    @ViewBuilder private func card(_ id: String) -> some View {
        switch id {
        case "week": NutWeekCard(days: data["week"].array)
        case "balance": NutBalanceCard(b: data["balance"])
        default: NutTodayCard(day: data["week"].array.first { $0["date"].str == data["date"].str } ?? J(nil))
        }
    }
}

/// Cornice uguale per le tre schede: titolo, contenuto, scelta in fondo.
private struct NutHeroFrame<Content: View>: View {
    let title: String
    let detail: String
    let options: [String]
    @Binding var mode: Int
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.s(title)).nutFont(17, .semibold).tracking(-0.3)
                Spacer(minLength: 6)
                Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub).lineLimit(1)
            }
            content.frame(maxHeight: .infinity).padding(.top, 12)
            HStack(spacing: 4) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                    Button { mode = i } label: {
                        Text(L10n.s(o)).nutFont(14, mode == i ? .semibold : .regular).foregroundStyle(mode == i ? t.ink : t.sub).frame(maxWidth: .infinity, minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 8).fill(mode == i ? t.background : .clear)).frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(mode == i ? [.isSelected] : [])
                }
            }.padding(.top, 8)
        }
        .padding(16).frame(height: 372).dynamicTypeSize(...DynamicTypeSize.xLarge)
        .background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.nutShadow, radius: 5, y: 2))
    }
}

let nutMetrics: [(key: String, title: String, unit: String)] = [("kcal", "Energia", "kcal"), ("protein", "Proteine", "g"), ("carbs", "Carboidrati", "g"), ("fat", "Grassi", "g")]

/// La settimana in una griglia: quattro righe (energia e macro) per sette giorni. Ogni casella si riempie fino all'obiettivo del giorno.
struct NutWeekCard: View {
    let days: [J]
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @AppStorage("nut.hero.remaining") private var mode = 0
    @State private var picked: String?
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let date = picked ?? core.today
        let day = days.first { $0["date"].str == date } ?? days.last ?? J(nil)
        NutHeroFrame(title: "Settimana", detail: date == core.today ? L10n.s("Oggi") : Fmt.date(date, .weekday), options: ["Consumato", "Rimanente"], mode: $mode) {
            VStack(spacing: 8) {
                ForEach(nutMetrics, id: \.key) { m in
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            ForEach(Array(days.enumerated()), id: \.offset) { _, d in cell(d, m.key, on: d["date"].str == date, t) }
                        }
                        value(day, m, t).frame(width: 92, alignment: .leading)
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(Array(days.enumerated()), id: \.offset) { k, d in
                            Text(L10n.weekdayInitials[min(k, 6)]).nutFont(13, d["date"].str == date ? .semibold : .regular).foregroundStyle(d["date"].str == date ? t.ink : t.sub).frame(maxWidth: .infinity)
                        }
                    }
                    Button { router.nutOpen("giorno", ["date": date]) } label: { Text("Apri il giorno").nutFont(13, .medium).foregroundStyle(t.nutFood).frame(width: 92, alignment: .leading).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
                }
            }
        }
    }
    private func cell(_ d: J, _ key: String, on: Bool, _ t: CraftTheme) -> some View {
        let goal = d["goal"][key].double ?? 0, v = d[key].double ?? 0
        let eaten = goal > 0 ? v / goal : (v > 0 ? 1 : 0)
        let shown = min(1, max(0, mode == 0 ? eaten : (goal > 0 ? 1 - eaten : 0)))
        let future = d["date"].str > core.today
        return Button { picked = d["date"].str } label: {
            GeometryReader { g in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 8).fill(t.background)
                    Rectangle().fill(t.nutFood.opacity(mode == 0 ? 0.75 : 0.35)).frame(height: g.size.height * (future && mode == 1 ? 0 : shown))
                    // Oltre l'obiettivo: un filo in alto, non un colore d'allarme.
                    if eaten > 1.02 { Rectangle().fill(t.ink).frame(height: 2).frame(maxHeight: .infinity, alignment: .top) }
                }.clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? t.ink : .clear, lineWidth: 1.5))
            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1))
            .accessibilityLabel("\(Fmt.date(d["date"].str, .weekday)): \(NutFormat.int(v))" + (goal > 0 ? String(localized: " di \(NutFormat.int(goal))") : ""))
    }
    private func value(_ day: J, _ m: (key: String, title: String, unit: String), _ t: CraftTheme) -> some View {
        let v = day[m.key].double ?? 0, goal = day["goal"][m.key].double
        let left = (goal ?? 0) - v
        return VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(m.title)).nutFont(13).foregroundStyle(t.sub).lineLimit(1)
            Text("\(NutFormat.int(mode == 0 || goal == nil ? v : abs(left))) \(m.unit)").nutFont(16, .semibold).lineLimit(1).minimumScaleFactor(0.7)
            if let goal { Text(L10n.s(mode == 0 ? String(localized: "di \(NutFormat.int(goal))") : (left >= 0 ? "rimanenti" : "oltre"))).nutFont(13).foregroundStyle(t.sub).lineLimit(1) }
        }.accessibilityElement(children: .combine)
    }
}

/// Bilancio su 30 giorni: quanto si è mangiato in media e quanto manca o avanza rispetto al dispendio o all'obiettivo.
struct NutBalanceCard: View {
    let b: J
    @Environment(\.colorScheme) private var scheme
    @AppStorage("nut.hero.balance") private var mode = 0
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let target = mode == 0 ? b["expenditure_kcal"].double : b["goal_kcal"].double
        let diff = mode == 0 ? b["minus_expenditure"].double : b["minus_goal"].double
        let days = b["days"].array
        NutHeroFrame(title: "Bilancio energetico", detail: "30 giorni", options: ["Dispendio", "Obiettivo"], mode: $mode) {
            VStack(alignment: .leading, spacing: 10) {
                chart(days, target: target, t)
                HStack {
                    Text(L10n.s(Fmt.date(days.first?["date"].str, .short))); Spacer(); Text("oggi")
                }.nutFont(13).foregroundStyle(t.sub)
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    stat("Mangiato", b["average_kcal"].double.map { NutFormat.int($0) }, t)
                    sign("−", t)
                    stat(mode == 0 ? L10n.s("Dispendio") : L10n.s("Obiettivo"), target.map { NutFormat.int($0) }, t)
                    sign("=", t)
                    stat("Differenza", diff.map { NutFormat.signed($0) }, t)
                }
                Text(L10n.s(target == nil ? (mode == 0 ? L10n.s("Per il dispendio servono più pasti e pesate.") : L10n.s("Nessun obiettivo in questi giorni.")) : String(localized: "kcal al giorno, media di \(b["logged_days"].int ?? 0) giorni registrati"))).nutFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
    private func sign(_ s: String, _ t: CraftTheme) -> some View { Text(L10n.s(s)).nutFont(17).foregroundStyle(t.sub).padding(.horizontal, 2) }
    private func stat(_ title: String, _ v: String?, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            Text(L10n.s(v ?? "N/D")).nutFont(20, .semibold).tracking(-0.5).foregroundStyle(v == nil ? t.sub : t.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(L10n.s(title)).nutFont(13).foregroundStyle(t.sub)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
    private func chart(_ days: [J], target: Double?, _ t: CraftTheme) -> some View {
        let top = max(days.compactMap { $0["kcal"].double }.max() ?? 0, target ?? 0, 1) * 1.08
        return Canvas { ctx, size in
            let step = size.width / CGFloat(max(days.count, 1))
            for (i, d) in days.enumerated() {
                let h = size.height * CGFloat((d["kcal"].double ?? 0) / top)
                let w = step * 0.62
                // Un giorno senza registrazioni è un trattino sulla base, non uno zero.
                let r = d["logged"].bool ? CGRect(x: step * CGFloat(i) + (step - w) / 2, y: size.height - h, width: w, height: h) : CGRect(x: step * CGFloat(i) + (step - w) / 2, y: size.height - 1.5, width: w, height: 1.5)
                ctx.fill(Path(roundedRect: r, cornerRadius: min(2.5, r.height / 2)), with: .color(d["logged"].bool ? t.nutFood.opacity(i == days.count - 1 ? 0.4 : 0.75) : t.edge))
            }
            if let target {
                let y = size.height * CGFloat(1 - target / top)
                var p = Path(); p.move(to: .init(x: 0, y: y)); p.addLine(to: .init(x: size.width, y: y))
                ctx.stroke(p, with: .color(t.ink), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
            }
        }.frame(maxHeight: .infinity).accessibilityLabel("Calorie mangiate negli ultimi 30 giorni")
    }
}

/// Oggi: ciò che resta o ciò che si è mangiato, con i macro.
struct NutTodayCard: View {
    let day: J
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var router: CraftRouter
    /// Parte da «Consumato». Chi ha scelto «Rimanente» lo ritrova: la scelta sta sul telefono, non nell'archivio.
    @AppStorage("nut.hero.today") private var mode = 0
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let v = day["kcal"].double ?? 0, goal = day["goal"]["kcal"].double
        NutHeroFrame(title: "Oggi", detail: Fmt.date(day["date"].str, .weekday), options: ["Consumato", "Rimanente"], mode: $mode) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                if let goal {
                    let left = goal - v
                    Text(L10n.s(NutFormat.int(mode == 0 ? v : abs(left)))).nutFont(48, .semibold).tracking(-2).contentTransition(.numericText(value: v)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(L10n.s(mode == 0 ? L10n.s("kcal mangiate") : (left >= 0 ? L10n.s("kcal rimanenti") : L10n.s("kcal oltre l'obiettivo")))).nutFont(15).foregroundStyle(t.sub)
                    NutBar(value: mode == 0 ? v / goal : max(0, left) / goal, height: 12).padding(.top, 14)
                    HStack {
                        Text("Mangiate \(NutFormat.int(v))"); Spacer(); Text("Obiettivo \(NutFormat.int(goal))")
                    }.nutFont(13).foregroundStyle(t.sub).padding(.top, 6)
                } else {
                    Text(L10n.s(NutFormat.int(v))).nutFont(48, .semibold).tracking(-2)
                    Text("kcal mangiate").nutFont(15).foregroundStyle(t.sub)
                    Button { router.nutOpen("obiettivi") } label: { Text("Imposta un obiettivo").nutFont(15, .semibold).foregroundStyle(t.nutFood).frame(minHeight: 44) }.buttonStyle(CraftPressStyle(scale: 1))
                }
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    ForEach(nutMetrics.dropFirst(), id: \.key) { m in
                        let x = day[m.key].double ?? 0, g = day["goal"][m.key].double
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.s(m.title)).nutFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8)
                            Text("\(NutFormat.int(mode == 0 ? x : g.map { abs($0 - x) } ?? x)) g").nutFont(17, .semibold)
                            NutBar(value: g.map { $0 > 0 ? (mode == 0 ? x / $0 : max(0, $0 - x) / $0) : 0 } ?? 0, height: 6)
                            Text(L10n.s(g.map { mode == 0 ? String(localized: "di \(NutFormat.int($0)) g") : ($0 >= x ? "rimanenti" : "oltre") } ?? " ")).nutFont(13).foregroundStyle(t.sub)
                        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

// MARK: - Riquadri piccoli

struct NutTile<Chart: View>: View {
    let title: String
    let sub: String
    let value: String?
    let unit: String
    let missing: String
    let action: () -> Void
    @ViewBuilder var chart: Chart
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).nutFont(15, .semibold).tracking(-0.2).lineLimit(1).minimumScaleFactor(0.8)
                Text(L10n.s(sub)).nutFont(13).foregroundStyle(t.sub).lineLimit(1)
                chart.frame(height: 52).frame(maxWidth: .infinity).padding(.vertical, 10)
                Spacer(minLength: 0)
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(L10n.s(value)).nutFont(18, .semibold).tracking(-0.4)
                        Text(L10n.s(unit)).nutFont(13).foregroundStyle(t.sub)
                    }.lineLimit(1).minimumScaleFactor(0.7)
                } else { Text(L10n.s(missing)).nutFont(13).foregroundStyle(t.sub).lineLimit(2) }
            }
            .foregroundStyle(t.ink).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.nutShadow, radius: 5, y: 2))
        }.buttonStyle(CraftPressStyle()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .accessibilityLabel("\(L10n.s(title)): \(value.map { "\($0) \(unit)" } ?? missing)").accessibilityAddTraits(.isButton)
    }
}

/// Linea sottile con la fascia d'incertezza, se c'è.
struct NutSpark: View {
    let points: [(v: Double?, low: Double?, high: Double?)]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = points.compactMap { p in p.v.map { (v: $0, low: p.low ?? $0, high: p.high ?? $0) } }
        Canvas { ctx, size in
            guard list.count > 1 else {
                var p = Path(); p.move(to: .init(x: 0, y: size.height / 2)); p.addLine(to: .init(x: size.width, y: size.height / 2))
                ctx.stroke(p, with: .color(t.edge), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                if list.count == 1 { ctx.fill(Path(ellipseIn: CGRect(x: size.width - 6, y: size.height / 2 - 3, width: 6, height: 6)), with: .color(t.nutFood)) }
                return
            }
            let lo = list.map(\.low).min()!, hi = list.map(\.high).max()!, span = max(hi - lo, 0.4)
            func p(_ i: Int, _ v: Double) -> CGPoint { .init(x: 3 + (size.width - 6) * CGFloat(i) / CGFloat(list.count - 1), y: 4 + (size.height - 8) * CGFloat(1 - (v - lo) / span)) }
            var band = Path(); band.addLines(list.indices.map { p($0, list[$0].high) } + list.indices.reversed().map { p($0, list[$0].low) }); band.closeSubpath()
            ctx.fill(band, with: .color(t.nutFood.opacity(0.14)))
            var line = Path(); line.addLines(list.indices.map { p($0, list[$0].v) })
            ctx.stroke(line, with: .color(t.nutFood), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let e = p(list.count - 1, list[list.count - 1].v)
            ctx.fill(Path(ellipseIn: CGRect(x: e.x - 3, y: e.y - 3, width: 6, height: 6)), with: .color(t.nutFood))
        }.accessibilityHidden(true)
    }
}

/// Trenta quadratini, dieci per riga: pieno = fatto.
struct NutDots: View {
    let on: [Bool]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Canvas { ctx, size in
            let gap: CGFloat = 4, w = min((size.width - gap * 9) / 10, (size.height - gap * 2) / 3)
            for (i, x) in on.enumerated() {
                let r = CGRect(x: CGFloat(i % 10) * (w + gap), y: CGFloat(i / 10) * (w + gap), width: w, height: w)
                ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(x ? t.nutFood.opacity(0.8) : t.background))
            }
        }.accessibilityHidden(true)
    }
}

struct NutMiniBars: View {
    let values: [Double?]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let top = max(values.compactMap { $0 }.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                RoundedRectangle(cornerRadius: 3).fill(v == nil ? t.edge : t.nutFood.opacity(0.75)).frame(maxWidth: .infinity).frame(height: v.map { max(3, 52 * CGFloat($0 / top)) } ?? 2)
            }
        }.frame(maxHeight: .infinity, alignment: .bottom).accessibilityHidden(true)
    }
}

/// Energia e macro di oggi con la tacca dell'obiettivo.
struct NutNutrientsTile: View {
    let day: J
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutCard(pad: true) {
            VStack(spacing: 14) {
                ForEach(nutMetrics, id: \.key) { m in
                    let v = day[m.key].double ?? 0, g = day["goal"][m.key].double ?? 0
                    VStack(spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(L10n.s(m.title)).nutFont(15)
                            Spacer()
                            Text(L10n.s(NutFormat.int(v))).nutFont(15, .semibold)
                            Text(L10n.s(g > 0 ? String(localized: "di \(NutFormat.int(g)) \(m.unit)") : m.unit)).nutFont(13).foregroundStyle(t.sub)
                        }
                        NutGoalBar(value: v, goal: g)
                    }.accessibilityElement(children: .combine)
                }
            }
        }.contentShape(Rectangle()).onTapGesture { router.nutOpen("giorno") }
    }
}

/// Barra con la tacca dell'obiettivo all'80 %: così si vede anche ciò che sta oltre.
struct NutGoalBar: View {
    let value: Double
    let goal: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            let mark = g.size.width * 0.8
            ZStack(alignment: .leading) {
                Capsule().fill(t.background).frame(height: 8)
                Capsule().fill(t.nutFood.opacity(0.8)).frame(width: goal > 0 ? min(g.size.width, mark * value / goal) : 0, height: 8)
                if goal > 0 { RoundedRectangle(cornerRadius: 1).fill(t.ink).frame(width: 2, height: 14).offset(x: mark - 1) }
            }.frame(maxHeight: .infinity)
        }.frame(height: 14).accessibilityHidden(true)
    }
}

/// Alimenti propri, importazione ed esportazione.
struct NutDataTile: View {
    @EnvironmentObject private var router: CraftRouter
    var body: some View {
        NutCard {
            VStack(spacing: 0) {
                NutRow(glyph: "pot", title: "Ricette, alimenti e pasti salvati", chevron: true) { router.nutOpen("salvati") }
                NutRow(glyph: "list", title: "Lista della spesa", chevron: true) { router.nutOpen("spesa") }.nutTopRule()
                NutRow(glyph: "food", title: "Credenza", chevron: true) { router.nutOpen("credenza") }.nutTopRule()
                NutRow(glyph: "upload", title: "Importa ed esporta i dati", chevron: true) { router.open("s4", area: .more) }.nutTopRule()
            }
        }
    }
}

// MARK: - Passi scritti a mano

struct NutStepsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var date = Date()
    @State private var days = 28
    @State private var shown = 31
    @State private var message: String?
    private var day: String { CoreStore.dayFormatter.string(from: date) }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), period = StepsPeriod(core, days: days)
        NutScreen(title: "Passi") {
            NutCard {
                DatePicker("Giorno", selection: $date, in: ...Date(), displayedComponents: .date).nutFont(15, .medium).frame(minHeight: 50)
                HStack { Text("Passi").nutFont(15, .medium); Spacer(); NutInput(text: $text, unit: "passi", placeholder: "0", label: "Passi del giorno") }.frame(minHeight: 50).nutTopRule()
            }
            if let message { NutWarn(text: message) }
            NutCard {
                HStack {
                    Text("Storico").nutFont(17, .semibold).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Picker("Periodo", selection: $days) { ForEach(TrainPeriod.options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) } }.labelsHidden().tint(t.accent(.nutrition))
                }.frame(minHeight: 50)
                if period.rows.isEmpty { Text("Nessun passo in questo periodo").nutFont(15).foregroundStyle(t.sub).padding(.bottom, 14) } else {
                    Text(verbatim: period.summary).nutFont(15).monospacedDigit().padding(.bottom, 10)
                    if period.bars.count > 1 {
                        Text(verbatim: period.caption).nutFont(13).foregroundStyle(t.sub).padding(.bottom, 6)
                        StepsChart(period: period, tint: t.accent(.nutrition)).frame(height: 180).padding(.bottom, 14)
                    }
                }
            }
            if !period.rows.isEmpty {
                NutCard {
                    let list = Array(period.rows.reversed())
                    VStack(spacing: 0) {
                        ForEach(Array(list.prefix(shown).enumerated()), id: \.offset) { i, s in NutRow(title: Fmt.date(s["date"].str, .full), value: NutFormat.int(s["count"].double)).nutTopRule(i > 0) }
                        if list.count > shown { Button("Mostra altri giorni") { shown += 62 }.nutFont(15, .semibold).frame(maxWidth: .infinity, minHeight: 50).nutTopRule() }
                    }
                }
            }
            NutNote(CraftStore.noHealth ? L10n.s("I passi si scrivono qui, o li scrive la tua IA.") : L10n.s("La lettura automatica da Apple Salute non è ancora attiva: per ora i passi si scrivono qui, o li scrive la tua IA."))
        } dock: {
            NutDock(solid: true) {
                NutButton(title: "Salva", enabled: !text.trimmingCharacters(in: .whitespaces).isEmpty) {
                    do { try core.run("nutrition.steps.save", ["date": day, "count": Int(text.filter(\.isNumber)) ?? -1]); router.nutBack() }
                    catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a salvare." }
                }
            }
        }
        .onAppear { date = CoreStore.dayFormatter.date(from: core.today) ?? Date(); load() }
        .onChange(of: day) { _, _ in load() }
        .onChange(of: days) { _, _ in shown = 31 }
    }
    /// Il valore già scritto per quel giorno, da correggere.
    private func load() { text = core.get("nutrition.steps.list", ["from": day, "to": day])[0]["count"].int.map(String.init) ?? "" }
}

// MARK: - Personalizza

struct NutCustomizeScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    /// `shortcuts` personalizza le scorciatoie, altrimenti il cruscotto.
    var shortcuts = false
    private struct Item: Equatable { var id: String; var visible: Bool }
    @State private var hero: [Item] = []
    @State private var sections: [Item] = []
    @State private var tiles: [Item] = []
    @State private var keys: [Item] = []
    /// Scorciatoie che il nucleo elenca ancora ma l'app non ha più: si salvano com'erano.
    @State private var gone: [Item] = []
    @State private var loaded = false
    @State private var confirmReset = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: shortcuts ? L10n.s("Scorciatoie") : L10n.s("Personalizza"), lead: .close) {
            if shortcuts {
                NutCard { VStack(spacing: 0) { ForEach(keys.indices, id: \.self) { i in row(NutShortcut.titles[keys[i].id] ?? keys[i].id, $keys, i, t).nutTopRule(i > 0) } } }
            } else {
                NutLabel("In primo piano")
                NutCard { VStack(spacing: 0) { ForEach(hero.indices, id: \.self) { i in row(NutDashboardLayout.heroTitles[hero[i].id] ?? hero[i].id, $hero, i, t).nutTopRule(i > 0) } } }
                ForEach(sections.indices, id: \.self) { i in
                    let id = sections[i].id
                    HStack(spacing: 0) {
                        NutLabel(NutDashboardLayout.sectionTitles[id] ?? id)
                        Spacer()
                        arrows(NutDashboardLayout.sectionTitles[id] ?? id, $sections, i, t)
                    }.padding(.bottom, -8)
                    NutCard {
                        VStack(spacing: 0) {
                            let mine = tiles.indices.filter { NutDashboardLayout.section(of: tiles[$0].id) == id }
                            ForEach(Array(mine.enumerated()), id: \.element) { n, k in
                                Toggle(isOn: $tiles[k].visible) { Text(L10n.s(NutDashboardLayout.tileTitles[tiles[k].id] ?? tiles[k].id)).nutFont(15, .medium) }
                                    .toggleStyle(NutToggleStyle()).frame(minHeight: 50).nutTopRule(n > 0)
                            }
                        }
                    }
                }
            }
            NutButton(title: "Ripristina", style: .text) { confirmReset = true }
        } dock: { NutDock(solid: true) { NutButton(title: "Salva") { save() } } }
        .onAppear(perform: load)
        .confirmationDialog("Rimettere l'ordine di partenza?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Ripristina", role: .destructive) {
                for g in shortcuts ? ["shortcuts"] : ["hero", "sections", "tiles"] { core.perform("nutrition.layout.reset", ["group": g]) }
                loaded = false; load()
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func row(_ title: String, _ list: Binding<[Item]>, _ i: Int, _ t: CraftTheme) -> some View {
        HStack(spacing: 0) {
            arrows(title, list, i, t).padding(.leading, -10)
            Toggle(isOn: list[i].visible) { Text(L10n.s(title)).nutFont(15, .medium).padding(.leading, 4) }.toggleStyle(NutToggleStyle()).frame(minHeight: 50)
        }
    }

    private func arrows(_ title: String, _ list: Binding<[Item]>, _ i: Int, _ t: CraftTheme) -> some View {
        HStack(spacing: 0) {
            arrow("chevron.up", String(localized: "Sposta su \(L10n.s(title))"), enabled: i > 0, t) { list.wrappedValue.swapAt(i, i - 1) }
            arrow("chevron.down", String(localized: "Sposta giù \(L10n.s(title))"), enabled: i < list.wrappedValue.count - 1, t) { list.wrappedValue.swapAt(i, i + 1) }
        }
    }
    private func arrow(_ icon: String, _ label: String, enabled: Bool, _ t: CraftTheme, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { action() } } label: {
            Image(systemName: icon).nutFont(14, .semibold).foregroundStyle(t.ink).frame(width: 40, height: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).disabled(!enabled).opacity(enabled ? 1 : 0.25).accessibilityLabel(L10n.s(label))
    }

    private func read(_ group: String) -> [Item] { core.nutGet("nutrition.layout.get", ["group": group]).array.map { Item(id: $0["id"].str, visible: $0["visible"].bool) } }
    private func load() {
        guard !loaded else { return }
        loaded = true
        if shortcuts { let all = read("shortcuts"); keys = all.filter { NutShortcut.titles[$0.id] != nil }; gone = all.filter { NutShortcut.titles[$0.id] == nil } } else { hero = read("hero"); sections = read("sections"); tiles = read("tiles") }
    }
    private func save() {
        for (g, list) in shortcuts ? [("shortcuts", keys + gone)] : [("hero", hero), ("sections", sections), ("tiles", tiles)] {
            guard core.perform("nutrition.layout.set", ["group": g, "items": list.map { ["id": $0.id, "visible": $0.visible] as [String: Any] }]) != nil else { return }
        }
        router.nutBack()
    }
}

// MARK: - Scorciatoie

enum NutShortcut {
    static let titles = ["search": L10n.s("Cerca"), "barcode": L10n.s("Codice"), "weight": L10n.s("Peso"), "recipes": L10n.s("Ricette"), "quick": L10n.s("Veloce"), "photos": L10n.s("Foto"), "measures": L10n.s("Misure")]
    static let icons = ["search": "search", "barcode": "barcode", "weight": "scale", "recipes": "pot", "quick": "timer", "photos": "photo", "measures": "ruler"]
}

struct NutShortcutsScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var askWeight = false
    @State private var weight = ""
    @State private var message: String?
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let ids = core.nutGet("nutrition.layout.get", ["group": "shortcuts"]).array.filter { $0["visible"].bool }.map { $0["id"].str }.filter { NutShortcut.titles[$0] != nil }
        NutScreen(title: "Aggiungi", lead: .close, trailing: NutTrail(icon: "slider.horizontal.3", label: "Personalizza le scorciatoie", system: true) { router.nutOpen("personalizza", ["group": "shortcuts"]) }) {
            if let message { NutNote(message, center: true) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(ids, id: \.self) { id in
                    Button { go(id) } label: {
                        VStack(spacing: NutSpace.s) {
                            CraftIcon(name: NutShortcut.icons[id] ?? "plus", size: 24).foregroundStyle(t.nutFood)
                            Text(L10n.s(NutShortcut.titles[id] ?? id)).nutFont(15, .medium).foregroundStyle(t.ink).lineLimit(1).minimumScaleFactor(0.8)
                        }.frame(maxWidth: .infinity, minHeight: 92).background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.nutShadow, radius: 5, y: 2))
                    }.buttonStyle(CraftPressStyle())
                }
            }.dynamicTypeSize(...DynamicTypeSize.xxLarge).padding(.top, 4)
            NutCard {
                VStack(spacing: 0) {
                    NutRow(glyph: "flask", title: "Acqua, +250 ml", chevron: false) { if let w = core.perform("nutrition.water.add", ["date": date, "ml": 250]) { message = String(localized: "Acqua: \(NutFormat.int(w["ml"].double)) ml.") } }
                    NutRow(glyph: "target", title: "Obiettivi", chevron: true) { router.nutOpen("obiettivi") }.nutTopRule()
                }
            }
        }
        .alert("Quanto pesi?", isPresented: $askWeight) {
            TextField("chili", text: $weight)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Registra") {
                let v = Double(weight.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
                guard v >= 25, v <= 350 else { message = "Scrivi un peso fra 25 e 350 kg."; return }
                if core.perform("training.body.save", ["date": date, "kind": "weight", "value": v, "unit": "kg", "source": "manual"]) != nil { message = String(localized: "Peso registrato: \(Fmt.kg(v)).") }
            }
            Button("Annulla", role: .cancel) {}
        }
    }
    private var date: String { route["date"] ?? core.today }
    private func go(_ id: String) {
        switch id {
        case "search": router.nutOpen("registra", ["tab": "cerca", "date": route["date"]])
        case "barcode": router.nutOpen("registra", ["tab": "scansiona", "date": route["date"]])
        case "quick": router.nutOpen("registra", ["tab": "veloce", "date": route["date"]])
        case "recipes": router.nutOpen("registra", ["tab": "raccolta", "date": route["date"]])
        case "weight": weight = ""; askWeight = true
        default: router.open("misure", area: .training)
        }
    }
}
