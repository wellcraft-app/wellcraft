import SwiftUI

// Cruscotto di Allenamento: la settimana, gli ultimi allenamenti, peso, abitudini, misure, muscoli, esercizi, passi.
// Una sola lettura (training.dashboard.get); ordine e visibilità dei riquadri in training.layout.*.

struct TrainingCDashboard: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var scope = 0
    @State private var arranging = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let d = core.get("training.dashboard.get", ["date": core.today, "scope": scope == 0 ? "active" : "all"])
        let tiles = core.get("training.layout.get", ["group": "tiles"]).array.filter { $0["visible"].bool }
            // Cattura della metà di sotto: `--lower` con `--demo` e `--snapshot`.
            .filter { !TrainingDemoPrep.has("--lower") || ["muscles", "exercises", "steps", "measures"].contains($0["id"].str) }
        LibPage(title: "Cruscotto", trailingIcon: "gear", trailingLabel: "Personalizza il cruscotto", trailingAction: { arranging = true }) {
            week(d, t).padding(.top, 4)
            ForEach(tiles) { x in tile(x["id"].str, d, t).padding(.top, 12) }
        }
        .onAppear { if TrainingDemoPrep.has("--arrange") { arranging = true } }
        .sheet(isPresented: $arranging) {
            LibSheet(title: "Riquadri", confirm: nil, onCancel: { arranging = false }, cancel: "Chiudi") {
                CKLayoutEditor(group: "tiles", names: Self.names)
            }.environmentObject(core)
        }
    }

    static let names = ["workouts": L10n.s("Ultimi allenamenti"), "weight": L10n.s("Peso"), "habits": L10n.s("Abitudini"), "measures": L10n.s("Misure"), "muscles": L10n.s("Muscoli"), "exercises": L10n.s("Esercizi"), "steps": L10n.s("Passi")]

    private func week(_ d: J, _ t: CraftTheme) -> some View {
        let w = d["week"], p = d["program_week"]
        return LibCard(current: true) {
            HStack(alignment: .firstTextBaseline) {
                Text("Questa settimana").taFont(20, .semibold).tracking(-0.64).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !p.isNull { Text("Settimana \(p["week"].int ?? 1) di \(p["cycles"].int ?? 1)").taFont(13).foregroundStyle(t.sub) }
            }
            LibSeg(items: ["Scheda attiva", "Tutte le sedute"], sel: $scope).padding(.top, 10)
            HStack(alignment: .top, spacing: 14) {
                figure("Muscoli", w["muscles"], t)
                figure("Serie", w["sets"], t)
                figure("Esercizi", w["exercises"], t)
            }.padding(.top, 14)
        }
    }
    private func figure(_ title: String, _ v: J, _ t: CraftTheme) -> some View {
        let done = v["done"].int ?? 0, goal = v["goal"].int
        return VStack(alignment: .leading, spacing: 2) {
            Text(L10n.s(title)).taFont(13).foregroundStyle(t.sub)
            Text("\(done)").taFont(28, .semibold).tracking(-1)
            if let goal {
                CKBar(value: goal == 0 ? 0 : Double(done) / Double(goal)).padding(.vertical, 3)
                Text("di \(goal)").taFont(13).foregroundStyle(t.sub)
                Text(v["left"].int == 0 ? L10n.s("completati") : String(localized: "\(v["left"].int ?? 0) rimasti")).taFont(13).foregroundStyle(t.sub)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func tile(_ id: String, _ d: J, _ t: CraftTheme) -> some View {
        switch id {
        case "workouts":
            let list = d["workouts"].array
            card("Ultimi allenamenti", list.isEmpty ? "" : L10n.s("serie per seduta"), { router.open("storico") }, t) {
                if list.isEmpty { none("Le sedute finite compaiono qui.", t) } else {
                    CKColumns(items: list.map { (String(Int($0["date"].str.suffix(2)) ?? 0), Double($0["sets"].int ?? 0)) }, label: String(localized: "Serie delle ultime \(list.count) sedute"))
                }
            }
        case "weight":
            let list = d["weight"].array
            card("Peso", "valori e media di 7 pesate", { router.open("misure") }, t) {
                if let last = list.last {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(Fmt.n(last["trend"].double, digits: 1)) kg").taFont(24, .semibold).tracking(-0.8)
                        Text("media · \(Fmt.date(last["date"].str, .short))").taFont(13).foregroundStyle(t.sub)
                    }
                    CKLine(values: list.map { $0["trend"].double ?? 0 }, dots: list.map { $0["value"].double ?? 0 },
                           label: String(localized: "Andamento del peso, da \(Fmt.n(list.first?["trend"].double)) a \(Fmt.n(last["trend"].double)) kg")).frame(height: 84).padding(.top, 6)
                } else { none("Ancora nessuna pesata.", t) }
            }
        case "habits":
            let h = d["habits"], days = h["days"].array
            card("Abitudini", "ultimi 30 giorni", nil, t) {
                HStack(alignment: .top, spacing: 20) {
                    habit("Allenamenti", String(localized: "\(h["trained_week"].int ?? 0) questa settimana"), days.map { $0["trained"].bool }, t)
                    habit("Pesate", String(localized: "\(h["weighed_week"].int ?? 0) di 7 questa settimana"), days.map { $0["weighed"].bool }, t)
                }
            }
        case "measures":
            let list = d["measures"].array
            card("Misure", "", { router.open("misure") }, t) {
                if list.isEmpty { none("Ancora nessuna misura.", t) } else {
                    CKLines(count: min(4, list.count)) { i in
                        let m = list[i]
                        HStack {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(kindLabel(m["kind"].str))).taFont(15, .medium)
                                Text(L10n.s(Fmt.date(m["date"].str, .short))).taFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(Fmt.n(m["value"].double, digits: 1)) \(m["unit"].str)").taFont(15, .semibold)
                        }.frame(minHeight: 48).accessibilityElement(children: .combine)
                    }
                }
            }
        case "muscles":
            let list = d["muscles"].array
            card("Muscoli", "serie negli ultimi 7 giorni", { router.open("muscoli") }, t) {
                if list.isEmpty { none("Nessuna serie negli ultimi 7 giorni.", t) } else {
                    HStack(alignment: .center, spacing: 14) {
                        TABodyMapView(sets: Dictionary(list.map { ($0["muscle"].str, $0["sets"].int ?? 0) }, uniquingKeysWith: { a, _ in a }))
                        VStack(spacing: 0) {
                            ForEach(Array(list.prefix(6).enumerated()), id: \.offset) { _, m in
                                HStack {
                                    Text(L10n.kind(m["muscle"].str)).taFont(15, .medium).frame(maxWidth: .infinity, alignment: .leading)
                                    Text("\(m["sets"].int ?? 0)").taFont(15).foregroundStyle(t.sub)
                                }.frame(minHeight: 28).accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
        case "exercises":
            let list = d["exercises"].array
            card("Esercizi", "carico nelle ultime 7 volte", nil, t) {
                if list.isEmpty { none("Servono serie con un carico.", t) } else {
                    CKLines(count: list.count) { i in
                        let e = list[i], s = e["sessions"].array
                        Button { LibBridge.shared.exerciseId = e["id"].int; router.open("scheda") } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(L10n.s(e["name"].str)).taFont(15, .medium).multilineTextAlignment(.leading)
                                    Text(L10n.s(s.last.map { "\(LibNum.kg($0["load_kg"].double)) × \($0["reps"].int ?? 0)" } ?? "")).taFont(13).foregroundStyle(t.sub)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                CKLine(values: s.compactMap { $0["load_kg"].double }, label: "Andamento del carico").frame(width: 96, height: 32)
                            }.frame(minHeight: 56).contentShape(Rectangle())
                        }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink)
                    }
                }
            }
        default:
            let list = d["steps"].array
            card("Passi", list.isEmpty ? "" : L10n.s("ultimi 7 giorni"), nil, t) {
                if list.isEmpty { none("Nessun dato sui passi.", t) } else {
                    CKColumns(items: list.map { (String(Int($0["date"].str.suffix(2)) ?? 0), Double($0["count"].int ?? 0)) }, label: "Passi negli ultimi 7 giorni")
                }
            }
        }
    }

    private func none(_ s: String, _ t: CraftTheme) -> some View { Text(L10n.s(s)).taFont(15).foregroundStyle(t.sub) }

    private func card<C: View>(_ title: String, _ sub: String, _ open: (() -> Void)?, _ t: CraftTheme, @ViewBuilder _ content: () -> C) -> some View {
        let inner = content()
        return LibCard {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.s(title)).taFont(17, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub).lineLimit(1)
                Spacer(minLength: 0)
                if let open {
                    Button(action: open) { Text("Vedi tutto").taFont(14, .semibold).foregroundStyle(t.libTrain).frame(minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(TAPressStyle()).accessibilityLabel("Vedi tutto: \(L10n.s(title))").padding(.vertical, -12)
                }
            }.padding(.bottom, 10)
            inner
        }
    }

    private func habit(_ title: String, _ sub: String, _ on: [Bool], _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.s(title)).taFont(15, .medium)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 10), spacing: 3) {
                ForEach(on.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 3).fill(on[i] ? t.libTrain : t.ink.opacity(0.10)).aspectRatio(1, contentMode: .fit)
                }
            }
            Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(L10n.s(title)): \(on.filter { $0 }.count) giorni su 30, \(L10n.s(sub))")
    }
}

/// Barra sottile di avanzamento.
struct CKBar: View {
    let value: Double
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(t.ink.opacity(0.10))
                Capsule().fill(t.libTrain).frame(width: g.size.width * min(1, max(0, value)))
            }
        }.frame(height: 4).accessibilityHidden(true)
    }
}

/// Colonne con il valore sopra e l'etichetta sotto.
struct CKColumns: View {
    let items: [(String, Double)]
    let label: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let top = max(1, items.map(\.1).max() ?? 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(items.indices, id: \.self) { i in
                VStack(spacing: 3) {
                    Text(L10n.s(taThousands(Int(items[i].1)))).taFont(13).lineLimit(1).minimumScaleFactor(0.7)
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(t.libTrain).frame(height: max(2, 56 * items[i].1 / top))
                    Text(L10n.s(items[i].0)).taFont(13).foregroundStyle(t.sub)
                }.frame(maxWidth: 44).frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(label + ": " + items.map { "\(Int($0.1))" }.joined(separator: ", ")))
    }
}

/// Linea sobria, con i valori singoli come punti facoltativi.
struct CKLine: View {
    let values: [Double]
    var dots: [Double] = []
    let label: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Canvas { ctx, size in
            let all = values + dots
            guard let lo = all.min(), let hi = all.max() else { return }
            let span = max(hi - lo, 0.001)
            func at(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: values.count < 2 ? size.width / 2 : 4 + (size.width - 8) * CGFloat(i) / CGFloat(values.count - 1),
                        y: hi == lo ? size.height / 2 : 4 + (size.height - 8) * CGFloat(1 - (v - lo) / span))
            }
            for (i, v) in dots.enumerated() {
                let p = at(i, v)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(t.edge))
            }
            var path = Path()
            for (i, v) in values.enumerated() { i == 0 ? path.move(to: at(i, v)) : path.addLine(to: at(i, v)) }
            ctx.stroke(path, with: .color(t.libTrain), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let v = values.last {
                let p = at(values.count - 1, v)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(t.libTrain))
            }
        }.accessibilityElement().accessibilityLabel(L10n.s(label))
    }
}

/// Ordine e visibilità delle voci di un gruppo (training.layout.*).
struct CKLayoutEditor: View {
    let group: String
    let names: [String: String]
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let items = core.get("training.layout.get", ["group": group]).array.map { ($0["id"].str, $0["visible"].bool) }
        LibCard(pad: libTight) {
            CKLines(count: items.count) { i in
                let name = names[items[i].0] ?? items[i].0
                HStack(spacing: 2) {
                    CKToggle(title: name, on: Binding(get: { items[i].1 }, set: { v in var x = items; x[i].1 = v; save(x) }))
                    arrow("su", name, -90, items, i, -1)
                    arrow("giù", name, 90, items, i, 1)
                }.frame(minHeight: 52)
            }
        }
        Button { core.perform("training.layout.reset", ["group": group]) } label: {
            Text("Ripristina").taFont(15, .semibold).foregroundStyle(t.libTrain).frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(TAPressStyle()).accessibilityLabel("Ripristina ordine e voci")
    }
    private func save(_ x: [(String, Bool)]) {
        core.perform("training.layout.set", ["group": group, "items": x.map { ["id": $0.0, "visible": $0.1] as [String: Any] }])
    }
    private func arrow(_ dir: String, _ name: String, _ deg: Double, _ items: [(String, Bool)], _ i: Int, _ by: Int) -> some View {
        let off = !items.indices.contains(i + by)
        return Button { var x = items; x.swapAt(i, i + by); CraftMotion.run { save(x) } } label: {
            CraftIcon(name: "right", size: 18).rotationEffect(.degrees(deg)).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).disabled(off).opacity(off ? 0.3 : 1).accessibilityLabel("Sposta \(dir): \(L10n.s(name))")
    }
}
