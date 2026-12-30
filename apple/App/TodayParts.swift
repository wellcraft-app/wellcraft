import SwiftUI

// Moduli di Oggi. Ogni dato arriva da `today.day`; nessun valore è scritto qui.

private extension CraftArea {
    var openLabel: String { L10n.s("Apri ") + title }
}

// MARK: - Riepiloghi d'area

struct TodaySummaries: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let day: J
    @Binding var expanded: CraftArea?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        CraftCard {
            VStack(spacing: 0) {
                // Psiche ha la sua riga solo quando il nucleo la conta.
                ForEach([CraftArea.training, .nutrition, .health, .mind].filter { $0 == .mind ? item(.mind) != nil : $0.isAvailable }) { area in
                    row(area)
                    if expanded == area { panel(area).padding(.bottom, 8) }
                }
            }
        }
    }

    private var next: J { day["training"]["next"] }
    private var nutrition: J { day["nutrition"] }
    private var appointment: J { day["health"]["next_appointment"] }

    /// Ciò che oggi era previsto in un'area, con il conteggio; se non c'è niente, che cosa viene dopo.
    private func item(_ area: CraftArea) -> J? { day["completion"]["items"].array.first { $0["area"].str == area.rawValue } }
    private func count(_ area: CraftArea) -> String {
        if let i = item(area) { return TodayCount.text(i) }
        switch area {
        case .training: return next.isNull ? L10n.s("Nessuna scheda") : String(localized: "Prossima: \(L10n.s(next["day"]["name"].str))")
        case .nutrition: return String(localized: "\(TodayFormat.kcal(nutrition["kcal"].double ?? 0)), nessun obiettivo")
        default: return appointment.isNull ? L10n.s("Nessuna visita in programma") : String(localized: "Prossima visita \(Fmt.date(appointment["starts_at"].string, .short))")
        }
    }

    private func row(_ area: CraftArea) -> some View {
        Button { expanded = expanded == area ? nil : area } label: {
            HStack(spacing: 8) {
                CraftIcon(name: area.icon, size: 22).foregroundStyle(t.accent(area)).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    TodayCount.line(area.title, count(area), t)
                    if let i = item(area) { TodayBar(value: i["value"].double ?? 0, tint: t.accent(area)) }
                }
                Image(systemName: expanded == area ? "chevron.up" : "chevron.down").todayFont(13, .semibold).foregroundStyle(t.sub).accessibilityHidden(true)
            }.padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine).accessibilityValue(L10n.s(expanded == area ? L10n.s("Espanso") : L10n.s("Compresso")))
    }

    private func panel(_ area: CraftArea) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                switch area {
                case .training:
                    Text("Prossime sedute").fontWeight(.semibold)
                    Text(L10n.s(next.isNull ? L10n.s("Non c'è una scheda attiva.") : next["order"].array.map(\.str).joined(separator: " → "))).foregroundStyle(t.sub)
                case .nutrition:
                    Text("Nutrienti di oggi").fontWeight(.semibold)
                    VStack(alignment: .leading, spacing: 2) {
                        nutrient("Proteine", "protein"); nutrient("Carboidrati", "carbs"); nutrient("Grassi", "fat")
                    }.foregroundStyle(t.sub)
                case .mind:
                    Text("Conta solo se il check-in c'è, mai che cosa hai scritto.").foregroundStyle(t.sub)
                default:
                    if appointment.isNull {
                        Text("Nessuna visita in programma").fontWeight(.semibold)
                        Text("Aggiungi un appuntamento dalla Salute.").foregroundStyle(t.sub)
                    } else {
                        Text(L10n.s(appointment["title"].str)).fontWeight(.semibold)
                        Text(L10n.s(visitLine)).foregroundStyle(t.sub)
                    }
                }
                Button { openDetail(area) } label: {
                    HStack(spacing: 4) { Text(L10n.s(detailLabel(area))); Image(systemName: "chevron.right").todayFont(12, .semibold) }
                        .todayFont(15, .medium).foregroundStyle(t.accent(area))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1))
            }.todayFont(15).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 32)
    }

    /// Dal pannello espanso al dettaglio nell'area: prima della seduta, diario del giorno, preparazione della visita.
    private func openDetail(_ area: CraftArea) {
        switch area {
        case .training: router.go(.training, next.isNull ? "nuovo" : "prima")
        case .nutrition: router.go(.nutrition, "giorno~date=\(day["date"].string ?? CoreStore.shared.today)")
        case .health:
            if let id = appointment["id"].int { router.go(.health, "s5:\(id)") } else { router.go(.health, "s4") }
        default: router.select(area)
        }
    }

    private func detailLabel(_ area: CraftArea) -> String {
        switch area {
        case .training: return next.isNull ? L10n.s("Crea una scheda") : L10n.s("Prima della seduta")
        case .nutrition: return "Diario di oggi"
        case .health: return appointment.isNull ? L10n.s("Appuntamenti") : L10n.s("Prepara la visita")
        case .mind: return L10n.s("Apri Diario")
        default: return area.openLabel
        }
    }

    private func nutrient(_ name: String, _ key: String) -> some View {
        let v = Fmt.n(DayTotals.of(nutrition)[key].double ?? 0, digits: 0)
        let goal = nutrition["goal"][key].double
        return Text("\(name) · \(v) g" + (goal.map { String(localized: " di \(Fmt.n($0, digits: 0)) g") } ?? ""))
    }

    private var visitLine: String {
        let at = appointment["starts_at"].str
        var s = String(localized: "\(TodayFormat.weekdayDay(at)), ore \(Fmt.time(at))")
        if !appointment["place"].str.isEmpty { s += " · \(appointment["place"].str)" }
        return s
    }
}

@MainActor enum TodayFormat {
    /// 1320 → «1.320»: il formato italiano di sistema non raggruppa le migliaia a quattro cifre.
    static func thousands(_ v: Double) -> String {
        let i = Int(v.rounded()); let digits = Array(String(abs(i)))
        var out = ""
        for (k, c) in digits.enumerated() { if k > 0 && (digits.count - k) % 3 == 0 { out += (L10n.isItalian ? "." : ",") }; out.append(c) }
        return (i < 0 ? "−" : "") + out
    }
    static func kcal(_ v: Double?) -> String { v.map { thousands($0) + " kcal" } ?? "—" }
    /// «2027-09-12» → «12 set 2027».
    static func dateYear(_ iso: String?) -> String {
        guard let iso, let d = CoreStore.dayFormatter.date(from: String(iso.prefix(10))) else { return "—" }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "d MMM yyyy"
        return f.string(from: d)
    }
    /// Distanza da oggi: «oggi», «domani», «tra 3 giorni», «scaduta da 2 giorni».
    static func relative(_ iso: String?) -> String? {
        guard let iso, let d = CoreStore.dayFormatter.date(from: String(iso.prefix(10))),
              let today = CoreStore.dayFormatter.date(from: CoreStore.shared.today),
              let n = Calendar.current.dateComponents([.day], from: today, to: d).day else { return nil }
        switch n {
        case 0: return "oggi"
        case 1: return "domani"
        case -1: return "scaduta ieri"
        case ..<0: return String(localized: "scaduta da \(-n) giorni")
        default: return String(localized: "tra \(n) giorni")
        }
    }
    /// «2026-12-10T16:00:00» → «Giovedì 10 dicembre».
    static func weekdayDay(_ iso: String) -> String {
        guard let d = CoreStore.dayFormatter.date(from: String(iso.prefix(10))) else { return "—" }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "EEEE d MMMM"
        return f.string(from: d).capitalizedFirst
    }
}

// MARK: - La giornata

struct TodayDayCard: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let day: J
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    private var timeline: [J] { day["timeline"].array }
    private var logged: Int { day["nutrition"]["logged_meals"].int ?? 0 }

    var body: some View {
        CraftCard {
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("La giornata").todayFont(20, .semibold).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(L10n.s(logged == 0 ? L10n.s("Nessun pasto registrato") : logged == 1 ? L10n.s("1 pasto registrato") : String(localized: "\(logged) pasti registrati")))
                        .todayFont(13).multilineTextAlignment(.trailing).foregroundStyle(t.sub)
                }
                DayRuler(ruler: day["ruler"], label: rulerLabel).padding(.horizontal, 4)
                let agenda = day["agenda"].array
                if agenda.isEmpty {
                    TodayEmptyDay()
                } else {
                    VStack(spacing: 0) { ForEach(agenda, id: \.self) { e in TodayAgendaRow(entry: e) { openEntry(e, area(e)) } } }
                }
            }
        }
    }

    private var rulerLabel: String {
        var parts = [L10n.s("Giornata dalle 06:00 alle 22:00.")]
        for e in timeline {
            let time = e["time"].str
            switch e["kind"].str {
            case "meal": parts.append(String(localized: "\(e["title"].str) alle \(time) \(e["planned"].bool ? L10n.s("prevista") : L10n.s("registrata"))."))
            case "workout": parts.append(String(localized: "\(e["title"].str) alle \(time)."))
            default: parts.append(String(localized: "\(e["title"].str) alle \(time), in programma."))
            }
        }
        let now = day["ruler"]["now"]
        if !now.isNull { parts.append(String(localized: "Ora sono le \(now["time"].str).")) }
        return parts.joined(separator: " ")
    }

    private func area(_ e: J) -> CraftArea { CraftArea(rawValue: e["area"].str) ?? .today }

    /// Ogni voce apre la sua schermata: il pasto, la seduta fatta, la preparazione della visita.
    private func openEntry(_ e: J, _ a: CraftArea) {
        switch e["kind"].str {
        case "meal":
            let meal = e["title"].str.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? e["title"].str
            router.go(.nutrition, String(localized: "pasto~meal=\(L10n.s(meal))~date=\(CoreStore.shared.today)"))
        case "workout":
            if e["state"].str == "active" { router.go(.training, "seduta") }
            else if let id = e["id"].int { LibBridge.shared.workoutId = id; router.go(.training, "dettaglio") } else { router.select(a) }
        case "session": router.go(.training, "prima")
        case "deadline": router.go(.health, "s7")
        case "appointment":
            if let id = e["id"].int { router.go(.health, "s5:\(id)") } else { router.select(a) }
        default: router.select(a)
        }
    }
}

/// Righello 06–22 con pasti, sedute, appuntamenti e segno «adesso»: posizioni calcolate dal nucleo (`ruler`).
struct DayRuler: View {
    @Environment(\.colorScheme) private var scheme
    let ruler: J
    let label: String

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let now = ruler["now"]
        VStack(spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: .init(x: 0, y: 48)); p.addLine(to: .init(x: g.size.width, y: 48))
                        for i in 0...32 { let x = g.size.width * Double(i) / 32; p.move(to: .init(x: x, y: 43)); p.addLine(to: .init(x: x, y: 48)) }
                    }.stroke(t.edge, lineWidth: 1)
                    ForEach(Array(ruler["events"].array.enumerated()), id: \.offset) { _, e in
                        let planned = e["planned"].bool, pos = e["pos"].double ?? 0
                        Circle().fill(planned ? t.surface : t.accent(.nutrition))
                            .overlay(Circle().stroke(t.accent(.nutrition), style: StrokeStyle(lineWidth: 1.5, dash: planned ? [2, 2] : [])))
                            .frame(width: 9, height: 9).offset(x: g.size.width * pos - 4.5, y: 33)
                    }
                    if !now.isNull {
                        let x = g.size.width * (now["pos"].double ?? 0)
                        Rectangle().fill(t.ink).frame(width: 2, height: 49).offset(x: x - 1)
                        Text(L10n.s(now["time"].str)).todayFont(13, .medium).padding(.horizontal, 7).padding(.vertical, 2)
                            .foregroundStyle(t.surface).background(t.ink, in: RoundedRectangle(cornerRadius: 7))
                            .position(x: min(max(x, 24), g.size.width - 24), y: 10)
                    }
                }
            }.frame(height: 49)
            HStack { ForEach(["06", "10", "14", "18", "22"], id: \.self) { hour in Text(L10n.s(hour)); if hour != "22" { Spacer() } } }
                .todayFont(13).foregroundStyle(t.sub)
        }.accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(label))
    }
}

// MARK: - Prossima seduta

struct TodayNextSession: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let next: J
    /// Seduta già avviata e non chiusa: «Inizia» diventa «Riprendi».
    var active: J = J(nil)
    @State private var open = false
    @State private var startError: String?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Prossima seduta").todayFont(20, .semibold).padding([.top, .horizontal], 16).accessibilityAddTraits(.isHeader)
            if next.isNull { noProgram } else { card }
        }.background(t.surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private var lastSet: String {
        let s = next["top_set"]
        guard !s.isNull else { return "Nessuna serie registrata" }
        return String(localized: "\(Fmt.n(s["load_kg"].double)) kg × \(s["reps"].int ?? 0) rip.")
    }

    /// Il primo esercizio della seduta, con il disegno del catalogo. Senza esercizi, l'icona dell'allenamento.
    @ViewBuilder private var figure: some View {
        if let first = next["day"]["exercises"].array.first { TAThumb(figure: FigureView(exercise: first), small: true) }
        else { CraftIcon(name: "train", size: 28).foregroundStyle(t.accent(.training)).frame(width: 60, height: 52) }
    }

    private var card: some View {
        VStack(spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 12) {
                    figure
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(next["day"]["name"].str)).todayFont(17, .semibold)
                        Text("\(next["first_exercise"].str) · Ultima serie").todayFont(13).foregroundStyle(t.sub)
                        Text(L10n.s(lastSet)).todayFont(15, .medium)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down").todayFont(13, .semibold)
                        .foregroundStyle(t.sub)
                }.padding(.horizontal, 16).padding(.bottom, 16).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityValue(L10n.s(open ? L10n.s("Espanso") : L10n.s("Compresso")))
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    after.todayFont(13).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading)
                    Button { router.go(.training, "prima") } label: {
                        HStack(spacing: 4) { Text("Prima della seduta"); Image(systemName: "chevron.right").todayFont(12, .semibold) }
                            .todayFont(15, .medium).foregroundStyle(t.accent(.training))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1))
                    TodayButton(title: active.isNull ? L10n.s("Inizia") : L10n.s("Riprendi")) { start() }
                    if let startError {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("La seduta non è partita").todayFont(15, .semibold)
                                Text(L10n.s(startError)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Button("Riprova") { start() }.buttonStyle(CraftPressStyle()).todayFont(15, .semibold)
                                .foregroundStyle(t.accent(.training)).frame(minHeight: 44)
                        }.padding(.top, 8).accessibilityElement(children: .contain)
                    }
                }.padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
    }

    /// Avvia la seduta del giorno indicato dalla sequenza (o riprende quella aperta) e apre la seduta in Allenamento.
    private func start() {
        if active.isNull {
            guard let dayId = next["day"]["id"].int else { startError = "La scheda non ha un giorno da avviare."; return }
            if case .failure(let e) = core.taTry("training.workout.start", ["program_day_id": dayId]) { startError = e.message; return }
        }
        startError = nil
        router.go(.training, "seduta")
    }

    /// «Dopo Spinta A vengono **Tirata A** e **Gambe A**.»
    private var after: Text {
        let order = next["order"].array.map(\.str)
        guard let first = order.first else { return Text("") }
        let rest = Array(order.dropFirst())
        if rest.isEmpty { return Text("La scheda ha una sola seduta: \(first).") }
        var text = Text("Dopo \(first) \(rest.count == 1 ? L10n.s("viene") : L10n.s("vengono")) ")
        for (i, name) in rest.enumerated() {
            text = text + Text(L10n.s(name)).bold()
            if i < rest.count - 2 { text = text + Text(", ") } else if i == rest.count - 2 { text = text + Text(" e ") }
        }
        return text + Text(".")
    }

    private var noProgram: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Non hai ancora una scheda attiva.").todayFont(15, .medium)
            Text("Creane uno e qui comparirà la prossima seduta della sequenza.").todayFont(13).foregroundStyle(t.sub)
            Button { router.go(.training, "nuovo") } label: {
                Text("Crea una scheda").todayFont(15, .medium).foregroundStyle(t.accent(.training))
                    .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1))
        }.padding(.horizontal, 16).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Moduli facoltativi: peso e scadenze

struct TodayWeightCard: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let weight: J
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        Button { router.go(.training, "misure") } label: {
            TodayWidget(title: "Peso") {
                if weight.isNull {
                    Text("Nessuna misura registrata").todayFont(15)
                } else {
                    Text("\(Fmt.n(weight["value"].double)) \(weight["unit"].str)").todayFont(20, .semibold)
                    Text(L10n.s(detail)).todayFont(13).foregroundStyle(t.sub)
                }
            }
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine).accessibilityHint("Apre peso e misure")
    }
    private var detail: String {
        let on = Fmt.date(weight["date"].string, .short)
        guard let c = weight["change"].double else { return on }
        return "\(on) · " + (c == 0 ? L10n.s("invariato") : "\(c > 0 ? "+" : "−")\(Fmt.n(abs(c))) \(weight["unit"].str)")
    }
}

/// Riquadro piccolo: nome, poi due o tre righe. Due stanno affiancati.
private struct TodayWidget<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.s(title)).todayFont(13, .medium).foregroundStyle(t.sub)
            content
        }.multilineTextAlignment(.leading).padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 22)).contentShape(RoundedRectangle(cornerRadius: 22))
    }
}

struct TodayDeadlinesCard: View {
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    let items: [J]
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        Button { router.go(.health, "s7") } label: {
            TodayWidget(title: "Scadenze") {
                if items.isEmpty { Text("Nessuna in arrivo").todayFont(15) }
                ForEach(items.prefix(2), id: \.self) { d in
                    Text(L10n.s(d["title"].str)).todayFont(15, .medium)
                    Text(L10n.s(when(d))).todayFont(13).foregroundStyle(t.sub)
                }
                if items.count > 2 { Text("E altre").todayFont(13).foregroundStyle(t.sub) }
            }
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine).accessibilityHint("Apre le scadenze")
    }
    /// «12 mar 2027 · tra 92 giorni»; se la data è un mese, solo quello.
    private func when(_ d: J) -> String {
        if d["precision"].str == "month", let on = CoreStore.dayFormatter.date(from: String(d["due"].str.prefix(10))) {
            return Fmt.italian("MMMM yyyy").string(from: on) + (d["overdue"].bool ? L10n.s(", scaduta") : "")
        }
        return [TodayFormat.dateYear(d["due"].string), TodayFormat.relative(d["due"].string)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Comando principale di una scheda: pieno, alto 36 punti, con un bersaglio da 44.
struct TodayButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).todayFont(15, .semibold).foregroundStyle(t.onAction).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 36).background(t.action, in: RoundedRectangle(cornerRadius: 12))
                .padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle())
    }
}

/// La misura di un testo condiviso: sul Mac una delle cinque della Desk, sull'iPhone quella scritta.
func craftSize(_ size: CGFloat) -> CGFloat {
    #if os(macOS)
    DeskType.snap(size)
    #else
    size
    #endif
}

/// Testo di Oggi che segue le dimensioni di sistema (stesso schema di `nutFont` e `taFont`).
struct TodayFontModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    init(_ size: CGFloat, _ weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
    }
    func body(content: Content) -> some View { content.font(.system(size: craftSize(size), weight: weight)) }
}

extension View {
    func todayFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(TodayFontModifier(size, weight)) }
}
