import SwiftUI

// Oggi: quanto è stato fatto di ciò che era previsto. Anello della testata, barre, «Come sta andando», record e calendario.
// Solo conteggi, dal nucleo (`today.day`, `today.month`, `training.records.week`).

/// «60%» e, per la voce, «60 per cento di ciò che era previsto».
enum TodayPercent {
    static func text(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    static func spoken(_ v: Double) -> String { String(localized: "\(Int((v * 100).rounded())) per cento di ciò che era previsto") }
}

/// L'anello da 76 punti nella testata: bianco sul gradiente, senza voci previste non c'è.
struct TodayRing: View {
    let value: Double
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.28), lineWidth: 8)
            Circle().trim(from: 0, to: value).stroke(.white, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(L10n.s(TodayPercent.text(value))).todayFont(17, .semibold).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 12)
        }.padding(4).frame(width: 76, height: 76)
            .accessibilityElement(children: .ignore).accessibilityLabel("Oggi").accessibilityValue(L10n.s(TodayPercent.spoken(value)))
    }
}

/// Barra di un'area: quanta parte del previsto.
struct TodayBar: View {
    let value: Double
    let tint: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Capsule().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    if value > 0 { Capsule().fill(tint).frame(width: max(8, g.size.width * min(1, value))) }
                }
            }.accessibilityHidden(true)
    }
}

// MARK: - L'agenda

/// Una voce dell'agenda con il suo stato in parole. In sola lettura se `action` manca.
struct TodayAgendaRow: View {
    let entry: J
    var action: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }
    private var area: CraftArea { CraftArea(rawValue: entry["area"].str) ?? .today }

    static func state(_ e: J) -> String {
        let done = e["state"].str == "done"
        switch e["kind"].str {
        case "meal": return TodayFormat.kcal(e["kcal"].double) + L10n.s(done ? " registrate" : " previste")
        case "workout":
            if !done { return "In corso" }
            return e["duration_s"].isNull ? L10n.s("Fatta") : String(localized: "Fatta · \(Fmt.duration(e["duration_s"].int))")
        case "session": return "Prevista oggi"
        case "deadline": return done ? L10n.s("Fatta") : L10n.s("Scade in giornata")
        default: return done ? L10n.s("Fatta") : L10n.s("In programma")
        }
    }

    var body: some View {
        if let action {
            Button(action: action) { row }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine)
                .accessibilityHint(L10n.s("Apri ") + area.title)
        } else {
            row.accessibilityElement(children: .combine)
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Text(L10n.s(entry["time"].string ?? "")).todayFont(13).foregroundStyle(t.sub).frame(minWidth: 48, alignment: .leading)
            CraftIcon(name: area.icon, size: 18).foregroundStyle(t.accent(area))
                .frame(width: 20).accessibilityHidden(true)
            let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(entry["title"].str)).todayFont(15, .medium)
                    if !entry["place"].str.isEmpty { Text(L10n.s(entry["place"].str)).todayFont(13).foregroundStyle(t.sub) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.s(Self.state(entry))).todayFont(13).foregroundStyle(t.sub).multilineTextAlignment(textSize >= .xxLarge ? .leading : .trailing).layoutPriority(1)
            }
        }.padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle()).overlay(alignment: .top) { t.rule.frame(height: 1) }
    }
}

// MARK: - Come sta andando

/// Ciò che si è registrato accanto a ciò che si era scelto: al massimo tre righe. Senza un piano non compare.
struct TodayProgressCard: View {
    let facts: [J]
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        if !facts.isEmpty {
            CraftCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Come sta andando").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                    ForEach(facts, id: \.self) { f in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(title(f))).todayFont(15, .medium)
                                Text(L10n.s(detail(f))).todayFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(L10n.s(done(f))).todayFont(17, .semibold)
                                Text(L10n.s(planned(f))).todayFont(13).foregroundStyle(t.sub).multilineTextAlignment(.trailing)
                            }
                        }.padding(.top, 8).overlay(alignment: .top) { t.rule.frame(height: 1) }.accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
    private func title(_ f: J) -> String {
        switch f["key"].str { case "sessions": return "Sedute"; case "kcal": return "Media al giorno"; default: return "Peso" }
    }
    private func detail(_ f: J) -> String {
        switch f["key"].str {
        case "sessions": return "In questa settimana"
        case "kcal":
            let n = f["days"].int ?? 0
            return n == 1 ? L10n.s("Un giorno registrato negli ultimi 7") : String(localized: "\(n) giorni registrati negli ultimi 7")
        default: return String(localized: "Misurato il \(Fmt.date(f["date"].string, .medium))")
        }
    }
    private func done(_ f: J) -> String {
        switch f["key"].str {
        case "sessions": return "\(f["done"].int ?? 0)"
        case "kcal": return TodayFormat.kcal(f["done"].double)
        default: return "\(Fmt.n(f["done"].double)) kg"
        }
    }
    private func planned(_ f: J) -> String {
        switch f["key"].str {
        case "sessions": return String(localized: "previste \(f["planned"].int ?? 0)")
        case "kcal": return String(localized: "obiettivo \(TodayFormat.kcal(f["planned"].double))")
        default: return String(localized: "obiettivo \(Fmt.n(f["planned"].double)) kg")
        }
    }
}

/// Record della settimana: solo se ce ne sono.
struct TodayRecordsCard: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        let list = core.get("training.records.week", ["date": core.today])["records"].array
        if !list.isEmpty {
            CraftCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Record della settimana").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                    ForEach(list.prefix(3), id: \.self) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(r["name"].str)).todayFont(15, .medium)
                                Text("Massimale stimato \(Fmt.n(r["estimated_1rm"].double)) kg, prima \(Fmt.n(r["previous"].double)) kg").todayFont(13).foregroundStyle(t.sub)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(Fmt.n(r["load_kg"].double, digits: 2)) kg × \(r["reps"].int ?? 0)").todayFont(15, .semibold)
                        }.padding(.top, 8).overlay(alignment: .top) { t.rule.frame(height: 1) }.accessibilityElement(children: .combine)
                    }
                    if list.count > 3 { Text(L10n.s(list.count == 4 ? L10n.s("E un altro.") : String(localized: "E altri \(list.count - 3)."))).todayFont(13).foregroundStyle(t.sub) }
                }
            }
        }
    }
}

// MARK: - Calendario del mese

struct TodayMonthCard: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    /// nil = il mese in corso.
    @State private var month: String?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    static func read(_ core: CoreStore, _ month: String?) -> J {
        core.get("today.month", month.map { ["date": core.today, "month": $0] } ?? ["date": core.today])
    }

    var body: some View {
        let m = Self.read(core, month)
        let days = m["days"].array
        if let first = days.first?["date"].string, let d = CoreStore.dayFormatter.date(from: first) {
            CraftCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 0) {
                        Text(L10n.s(Fmt.italian("LLLL yyyy").string(from: d).capitalizedFirst)).todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 8)
                        step("chevron.left", "Mese prima", m["previous"].string)
                        step("chevron.right", "Mese dopo", m["next"].string)
                    }
                    // Lunedì = 0.
                    let lead = (Calendar.current.component(.weekday, from: d) + 5) % 7
                    let weeks = (lead + days.count + 6) / 7
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(Array(L10n.weekdayInitials.enumerated()), id: \.offset) { _, n in
                                Text(n).todayFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity)
                            }
                        }.accessibilityHidden(true)
                        ForEach(0..<weeks, id: \.self) { w in
                            HStack(spacing: 0) {
                                ForEach(0..<7, id: \.self) { k in
                                    let i = w * 7 + k - lead
                                    if days.indices.contains(i) { TodayMonthCell(day: days[i], number: i + 1, today: days[i]["date"].str == core.today) { open(days[i]) } }
                                    else { Color.clear.frame(maxWidth: .infinity, minHeight: 44) }
                                }
                            }
                        }
                    }
                    Text(L10n.s("L'anello è quanto hai fatto di ciò che era previsto.") + (m["goal_current"].bool ? L10n.s(" Nei giorni in cui non c'era un obiettivo vale quello attuale.") : ""))
                        .todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func open(_ d: J) { router.show("giorno:\(d["date"].str)") }

    private func step(_ icon: String, _ label: String, _ to: String?) -> some View {
        Button { if let to { month = to } } label: {
            Image(systemName: icon).todayFont(15, .semibold).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).disabled(to == nil).opacity(to == nil ? 0.3 : 1).accessibilityLabel(L10n.s(label))
    }
}

private struct TodayMonthCell: View {
    let day: J
    let number: Int
    let today: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let value = day["completion"]["value"].double
        let future = day["future"].bool
        Button(action: action) {
            ZStack {
                if today { Circle().fill(t.accent(.today).opacity(0.14)).padding(4) }
                if let value {
                    Circle().stroke(t.rule, lineWidth: 3).padding(4)
                    if value > 0 {
                        Circle().trim(from: 0, to: value).stroke(t.accent(.today), style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)).padding(4)
                    }
                }
                Text("\(number)").todayFont(15, today ? .semibold : .regular).foregroundStyle(future ? t.sub : t.ink).minimumScaleFactor(0.7).lineLimit(1).padding(8)
                // Un giorno che deve venire con qualcosa in agenda.
                if future && !day["agenda"].array.isEmpty { Circle().fill(t.accent(.health)).frame(width: 5, height: 5).offset(y: 15) }
            }.frame(width: 44, height: 44).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(Fmt.date(day["date"].string, .medium) + (today ? L10n.s(", oggi") : "")))
            .accessibilityValue(L10n.s(value.map(TodayPercent.spoken) ?? (future ? (day["agenda"].array.isEmpty ? L10n.s("Niente in programma") : L10n.s("Qualcosa in programma")) : L10n.s("Niente di previsto"))))
    }
}

/// Un giorno del calendario, in sola lettura.
struct TodayPastDay: View {
    let date: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        let d = TodayMonthCard.read(core, String(date.prefix(7)))["days"].array.first { $0["date"].str == date } ?? J(nil)
        let items = d["completion"]["items"].array, agenda = d["agenda"].array
        CraftPage(title: Fmt.date(date, .medium).capitalizedFirst) {
            if !items.isEmpty {
                CraftCard {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(items, id: \.self) { i in
                            let area = CraftArea(rawValue: i["area"].str) ?? .today
                            VStack(alignment: .leading, spacing: 8) {
                                TodayCount.line(area.title, TodayCount.text(i), t)
                                TodayBar(value: i["value"].double ?? 0, tint: t.accent(area))
                            }.accessibilityElement(children: .combine)
                        }
                        if d["goal_current"].bool {
                            Text("Quel giorno non c'era un obiettivo: qui vale quello attuale.").todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            CraftCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("La giornata").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                    if agenda.isEmpty {
                        Text(L10n.s(d["future"].bool ? L10n.s("Niente in programma.") : L10n.s("Niente di registrato."))).todayFont(15).foregroundStyle(t.sub)
                    } else {
                        VStack(spacing: 0) { ForEach(agenda, id: \.self) { TodayAgendaRow(entry: $0) } }
                    }
                }
            }
        }
    }
}

/// I conteggi in parole: «1.320 di 2.200 kcal», «1 di 2 fatte».
@MainActor enum TodayCount {
    static func text(_ i: J) -> String {
        let done = i["done"], total = i["total"]
        switch i["area"].str {
        case "nutrition": return String(localized: "\(TodayFormat.thousands(done.double ?? 0)) di \(TodayFormat.kcal(total.double))")
        case "training": return done.int == 1 ? L10n.s("Seduta fatta") : L10n.s("Seduta prevista")
        case "mind": return done.int == 1 ? L10n.s("Check-in fatto") : L10n.s("Check-in da fare")
        default: return String(localized: "\(done.int ?? 0) di \(total.int ?? 0) ") + (total.int == 1 ? L10n.s("fatta") : L10n.s("fatte"))
        }
    }
    static func line(_ title: String, _ count: String, _ t: CraftTheme) -> some View {
        TodayCountLine(title: title, count: count, sub: t.sub)
    }
}

struct TodayCountLine: View {
    let title: String
    let count: String
    let sub: Color
    @Environment(\.dynamicTypeSize) private var textSize
    var body: some View {
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        layout {
            Text(L10n.s(title)).todayFont(15, .medium).frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.s(count)).todayFont(13).foregroundStyle(sub).multilineTextAlignment(textSize >= .xxLarge ? .leading : .trailing).layoutPriority(1)
        }
    }
}
