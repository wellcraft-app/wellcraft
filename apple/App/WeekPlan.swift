import SwiftUI

// La settimana unica di pesistica, cardio e mobilità. La compone e la controlla il nucleo (`week.get`, `week.check`): qui si mostra, si
// sposta una seduta quando lo chiede la persona e si scrivono le frasi nella lingua dell'app. L'app non sposta mai niente da sola.

/// Una seduta in un giorno; `day` 0 = senza giorno.
struct WeekItem: Identifiable, Equatable {
    let area: String, session: Int?, index: Int, name: String, sport: String?, meters: Double?, seconds: Int?, days: [Int], heavy: Bool, day: Int
    var id: String { "\(area)|\(session ?? -1)|\(index)|\(day)" }
    init(_ j: J, day: Int) {
        area = j["area"].str; session = j["id"].int; index = j["index"].int ?? 0; name = j["name"].str; sport = j["sport"].string
        meters = j["target_m"].double; seconds = j["target_s"].int; days = j["weekdays"].array.compactMap(\.int); heavy = j["heavy"].bool; self.day = day
    }
    func same(_ j: J) -> Bool { area == j["area"].str && index == (j["index"].int ?? 0) && session == j["id"].int }

    static func all(_ week: J) -> [WeekItem] {
        week["days"].array.flatMap { d in d["items"].array.map { WeekItem($0, day: d["day"].int ?? 0) } } + week["unscheduled"].array.map { WeekItem($0, day: 0) }
    }
    /// Ciò che si trascina: un testo con un prefisso suo, così un altro testo lasciato sopra un giorno non fa niente.
    var payload: String { "wellcraft-settimana|" + id }
    static func dropped(_ text: [String], in week: J) -> WeekItem? { text.first.flatMap { s in all(week).first { $0.payload == s } } }
}

// MARK: - Le frasi

@MainActor enum WeekText {
    private static let names = ["lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato", "domenica"]
    static func day(_ d: Int) -> String { (1...7).contains(d) ? L10n.s(names[d - 1]) : "" }
    static func days(_ l: [Int]) -> String { l.map(day).joined(separator: ", ") }
    static func area(_ a: String) -> String { L10n.s(a == "strength" ? "Pesistica" : a == "mobility" ? "Mobilità" : "Cardio") }
    static func icon(_ a: String) -> String { a == "strength" ? "train" : a == "mobility" ? "body" : "pulse" }

    /// Il nome di una seduta. Quelli dati dal nucleo si traducono; quelli scritti dalla persona restano com'è.
    static func name(_ s: String) -> String {
        if !L10n.isItalian, s.hasPrefix("Mobilità "), let n = Int(s.dropFirst(9)) { return String(localized: "Mobilità \(n)") }
        return L10n.s(s)
    }
    /// «Corsa, 3 a settimana», come lo propone la guida.
    static func plan(_ s: String) -> String {
        let end = " a settimana"
        guard !L10n.isItalian, s.hasSuffix(end), let comma = s.range(of: ", ", options: .backwards), let n = Int(s[comma.upperBound...].dropLast(end.count)) else { return L10n.s(s) }
        return String(localized: "\(L10n.s(String(s[..<comma.lowerBound]))), \(n) a settimana")
    }
    static func detail(_ x: WeekItem) -> String {
        if let m = x.meters { return CardioText.mine(m, x.sport ?? "run") }
        if let s = x.seconds { return Fmt.duration(s) }
        return area(x.area)
    }

    private static func before(_ d: Int) -> Int { d == 1 ? 7 : d - 1 }
    private static func after(_ d: Int) -> Int { d % 7 + 1 }

    /// La frase di un conflitto, composta dai campi. In italiano è già pronta nel nucleo, e la prova controlla che siano uguali.
    static func text(_ c: J, _ week: J) -> String { L10n.isItalian ? c["text"].str : composed(c, week) ?? L10n.core(c["text"].str) }
    static func composed(_ c: J, _ week: J) -> String? {
        let all = WeekItem.all(week), who = c["sessions"].array, d = c["day"].int ?? 0
        let a = name(who.first?["name"].str ?? ""), heavy = Set(all.filter(\.heavy).map(\.day))
        switch c["rule"].str {
        case "R3":
            let one = before(d), two = before(one)
            if heavy.contains(one) { return String(localized: "«\(a)» è il giorno dopo le gambe (\(day(one))).") }
            return String(localized: "«\(a)» è due giorni dopo le gambe (\(day(two))), e hai cominciato da poco con i pesi.")
        case "R6":
            if c["level"].str == "conflict" { return String(localized: "«\(a)» e le gambe sono lo stesso giorno (\(day(d))).") }
            return String(localized: "Il giorno dopo «\(a)» ci sono le gambe (\(day(after(d)))).")
        case "R7":
            guard let x = all.first(where: { $0.same(who.first ?? J(nil)) }) else { return nil }
            let lifts = Set(all.filter { $0.area == "strength" }.map(\.day))
            return String(localized: "«\(a)» ha tenute di oltre 60 secondi nello stesso giorno dei pesi (\(days(x.days.filter(lifts.contains)))).")
        case "R11":
            guard who.count == 2, let long = all.first(where: { $0.same(who[1]) }), let e = long.days.first(where: { $0 == d || before($0) == d || before(d) == $0 }) else { return nil }
            let b = name(who[1]["name"].str)
            if e == d { return String(localized: "«\(a)» e «\(b)» sono lo stesso giorno (\(day(d))).") }
            return String(localized: "«\(a)» e «\(b)» sono in giorni attaccati (\(day(d)) e \(day(e))).")
        case "R4":
            if let run = c["target_m"].double, let top = c["longest_m"].double {
                return String(localized: "«\(a)» è di \(CardioText.mine(run)); la corsa più lunga degli ultimi 30 giorni è di \(CardioText.mine(top)).")
            }
            return String(localized: "«\(a)» supera di oltre il 10% la corsa più lunga degli ultimi 30 giorni.")
        case "R12", "R13": return L10n.s(c["text"].str)
        default: return nil
        }
    }
    static func label(_ p: J, _ week: J) -> String { L10n.isItalian ? p["label"].str : composed(p, in: week) ?? L10n.s(p["label"].str) }
    static func composed(_ p: J, in week: J) -> String? {
        switch p["kind"].str {
        case "move":
            guard let x = WeekItem.all(week).first(where: { $0.same(p) }) else { return nil }
            return String(localized: "Fai «\(name(x.name))» \(day(p["to"].int ?? 0)) invece di \(day(p["from"].int ?? 0))")
        case "target": return String(localized: "Porta il lungo a \(CardioText.mine(p["target_m"].double ?? 0))")
        default: return nil
        }
    }
    static func note(_ p: J) -> String {
        [p["note"].string.map(L10n.s), p["new_day"].bool ? L10n.s("È un giorno che non avevi indicato.") : nil].compactMap { $0 }.joined(separator: " ")
    }
    static func tip(_ x: J, _ week: J) -> String { L10n.isItalian ? x["text"].str : composed(tip: x, week) ?? L10n.core(x["text"].str) }
    static func composed(tip x: J, _ week: J) -> String? {
        let l = days(x["days"].array.compactMap(\.int))
        switch x["rule"].str {
        case "R2":
            if week["priority"].str == "cardio" { return String(localized: "Pesistica e cardio nello stesso giorno (\(l)): prima il cardio, poi i pesi. Oppure lascia almeno 3 ore fra i due.") }
            return String(localized: "Pesistica e cardio nello stesso giorno (\(l)): prima i pesi, poi il cardio. Oppure lascia almeno 3 ore fra i due.")
        case "R7": return String(localized: "Mobilità e pesistica nello stesso giorno (\(l)): fai la mobilità dopo i pesi.")
        default: return nil
        }
    }
    static func moved(_ x: WeekItem, _ to: Int?) -> String {
        to.map { String(localized: "Nuovo giorno per «\(name(x.name))»: \(day($0))") } ?? String(localized: "Giorno tolto a «\(name(x.name))»: \(day(x.day))")
    }

    static func waiting(_ c: J) -> Bool { c["level"].str == "conflict" && !c["kept"].bool }
    /// I conflitti aperti che riguardano un'area. Le gambe (R3, R6) sono di pesistica e cardio; il giorno libero (R12) è di tutte e due.
    static func open(_ week: J, _ area: String) -> [J] {
        week["conflicts"].array.filter { c in
            guard waiting(c) else { return false }
            if ["R3", "R6", "R12"].contains(c["rule"].str) { return area == "cardio" || area == "strength" }
            return c["sessions"].array.contains { $0["area"].str == area }
        }
    }
}

// MARK: - I giorni

/// Sette colonne sul Mac, un elenco dei giorni dove non ci stanno e sul telefono. `move`: il giorno nuovo, o nessuno.
struct WeekBoard: View {
    let week: J
    /// L'area da mettere in evidenza.
    var focus: String?
    var movable: (WeekItem) -> Bool = { $0.session != nil }
    let move: (WeekItem, Int?) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 900
    @State private var over: Int?
    private var wide: Bool { DeskTouch.least == 0 && width > 760 }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = WeekItem.all(week)
        VStack(alignment: .leading, spacing: 18) {
            if wide {
                HStack(alignment: .top, spacing: 8) { ForEach(1...7, id: \.self) { d in column(d, all.filter { $0.day == d }, t) } }.fixedSize(horizontal: false, vertical: true)
            } else if week["has_days"].bool {
                VStack(spacing: 0) {
                    ForEach(1...7, id: \.self) { d in
                        if d > 1 { DeskLine() }
                        row(d, all.filter { $0.day == d }, t)
                    }
                }.padding(.horizontal, 14).background(t.surface, in: RoundedRectangle(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(t.rule, lineWidth: 1) }
            }
            loose(all, t)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func column(_ d: Int, _ list: [WeekItem], _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(WeekText.day(d)).deskType(.note, .semibold).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            if list.isEmpty { Text("Libero").deskType(.note).foregroundStyle(t.sub) }
            ForEach(list) { chip($0, t) }
            Spacer(minLength: 0)
        }
        .padding(8).frame(maxWidth: .infinity, minHeight: 170, maxHeight: .infinity, alignment: .topLeading)
        .background(t.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(over == d ? t.accent(.training) : t.rule, lineWidth: over == d ? 2 : 1) }
        .contentShape(Rectangle())
        .modifier(WeekDrop(drop: { drop($0, d) }, over: { on in if on { over = d } else if over == d { over = nil } }))
        .accessibilityElement(children: .contain).accessibilityLabel(WeekText.day(d))
    }
    private func row(_ d: Int, _ list: [WeekItem], _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WeekText.day(d)).deskType(.note, .semibold).foregroundStyle(t.sub).accessibilityAddTraits(.isHeader)
            if list.isEmpty { Text("Libero").deskType(.body).foregroundStyle(t.sub) }
            ForEach(list) { line($0, t) }
        }
        .padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        .modifier(WeekDrop(drop: { drop($0, d) }, over: { _ in }))
        .accessibilityElement(children: .contain).accessibilityLabel(WeekText.day(d))
    }
    private func drop(_ text: [String], _ d: Int) -> Bool {
        guard let x = WeekItem.dropped(text, in: week), movable(x), !x.days.contains(d) else { return false }
        move(x, d); return true
    }

    private func tint(_ x: WeekItem, _ t: CraftTheme) -> Color { focus == nil || focus == x.area ? t.accent(.training) : t.sub }
    private func words(_ x: WeekItem, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(WeekText.name(x.name)).deskType(.body, .semibold).foregroundStyle(t.ink)
            Text(WeekText.detail(x)).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
        }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
    }
    /// In una colonna: nome sopra, il menu del giorno sotto.
    private func chip(_ x: WeekItem, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            words(x, t).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            HStack(spacing: 4) {
                CraftIcon(name: WeekText.icon(x.area), size: 15).foregroundStyle(tint(x, t))
                Spacer(minLength: 0)
                if movable(x) { WeekDayMenu(item: x, move: move) { CraftIcon(name: "down", size: 14, said: said(x)) }.buttonStyle(.desk) }
            }
        }
        .padding(8).background(tint(x, t).opacity(t.dark ? 0.20 : 0.10), in: RoundedRectangle(cornerRadius: 11)).contentShape(RoundedRectangle(cornerRadius: 11))
        .modifier(WeekDrag(payload: movable(x) ? x.payload : nil))
    }
    private func said(_ x: WeekItem) -> String { String(localized: "Cambia giorno, \(WeekText.name(x.name))") }
    /// In un elenco: tutta la riga apre il menu del giorno.
    @ViewBuilder private func line(_ x: WeekItem, _ t: CraftTheme, number: Int? = nil) -> some View {
        let content = HStack(spacing: 10) {
            if let number { Text(verbatim: "\(number)").deskType(.body, .semibold).monospacedDigit().foregroundStyle(t.sub) }
            CraftIcon(name: WeekText.icon(x.area), size: 18).foregroundStyle(tint(x, t))
            words(x, t)
            Spacer(minLength: 6)
            if number != nil, x.day > 0 { Text(WeekText.day(x.day)).deskType(.note).foregroundStyle(t.sub) }
            if movable(x) { CraftIcon(name: "down", size: 14).foregroundStyle(t.sub) }
        }.padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: max(40, DeskTouch.least), alignment: .leading)
            .background(tint(x, t).opacity(t.dark ? 0.20 : 0.10), in: RoundedRectangle(cornerRadius: 11)).contentShape(RoundedRectangle(cornerRadius: 11))
        if movable(x) {
            WeekDayMenu(item: x, move: move) { content }.buttonStyle(CraftPressStyle(scale: 1))
                .accessibilityLabel("\(WeekText.name(x.name)), \(WeekText.detail(x))").accessibilityHint("Cambia giorno")
                .modifier(WeekDrag(payload: x.payload))
        } else { content.accessibilityElement(children: .combine) }
    }

    /// Le sedute senza giorno, nell'ordine consigliato. Se nessuna ha un giorno, l'ordine è di tutta la settimana.
    @ViewBuilder private func loose(_ all: [WeekItem], _ t: CraftTheme) -> some View {
        let without = all.filter { $0.day == 0 }
        let order = week["order"].array.compactMap { o in all.first { $0.same(o) } }
        let list = order.isEmpty ? without : order.filter { $0.day == 0 }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Senza giorno").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                    Text(order.isEmpty ? "Falle quando vuoi, oppure scegli un giorno." : "Nell’ordine consigliato. Falle quando vuoi, oppure scegli un giorno.").deskType(.note).foregroundStyle(t.sub)
                }.fixedSize(horizontal: false, vertical: true)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, x in line(x, t, number: order.isEmpty ? nil : i + 1) }
            }.frame(maxWidth: wide ? 520 : .infinity, alignment: .leading)
        }
    }
}

/// Il menu del giorno: con il mouse, con la tastiera e con VoiceOver fa ciò che fa il trascinamento.
private struct WeekDayMenu<L: View>: View {
    let item: WeekItem
    let move: (WeekItem, Int?) -> Void
    @ViewBuilder let label: L
    var body: some View {
        Menu {
            ForEach((1...7).filter { !item.days.contains($0) }, id: \.self) { d in Button(WeekText.day(d)) { move(item, d) } }
            if item.day > 0 {
                Divider()
                Button(item.days.count > 1 ? "Togli da questo giorno" : "Senza giorno") { move(item, nil) }
            }
        } label: { label }.menuStyle(.button).menuIndicator(.hidden)
    }
}
/// Il trascinamento c'è solo sul Mac: sul telefono fermerebbe lo scorrimento.
private struct WeekDrag: ViewModifier {
    let payload: String?
    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        if let payload { content.draggable(payload) } else { content }
        #else
        content
        #endif
    }
}
private struct WeekDrop: ViewModifier {
    let drop: ([String]) -> Bool, over: (Bool) -> Void
    func body(content: Content) -> some View {
        #if os(macOS)
        content.dropDestination(for: String.self) { items, _ in drop(items) } isTargeted: { over($0) }
        #else
        content
        #endif
    }
}

// MARK: - Conflitti e consigli

/// I conflitti con le proposte e «Lascia così»; sotto, e distinti, i consigli.
struct WeekIssues: View {
    let week: J
    let act: (_ conflict: J, _ proposal: J) -> Void
    let keep: (_ conflict: J, _ on: Bool) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = week["conflicts"].array, kept = all.filter { $0["kept"].bool }, tips = week["tips"].array
        let open = all.filter(WeekText.waiting), notes = all.filter { !$0["kept"].bool && $0["level"].str != "conflict" }
        VStack(alignment: .leading, spacing: 18) {
            if !open.isEmpty { group("Da guardare", t) { ForEach(Array(open.enumerated()), id: \.offset) { card($0.element, t) } } }
            if !notes.isEmpty { group("Da sapere", t) { ForEach(Array(notes.enumerated()), id: \.offset) { card($0.element, t) } } }
            if !tips.isEmpty {
                group("Consigli", t) {
                    ForEach(Array(tips.enumerated()), id: \.offset) { _, x in
                        HStack(alignment: .firstTextBaseline, spacing: 8) { CraftIcon(name: "info", size: 14).foregroundStyle(t.sub); Text(WeekText.tip(x, week)).deskType(.body).fixedSize(horizontal: false, vertical: true) }
                    }
                }
            }
            if !kept.isEmpty {
                group("Lasciati così", t) {
                    ForEach(Array(kept.enumerated()), id: \.offset) { _, c in
                        let text = WeekText.text(c, week)
                        DeskPair {
                            Text(text).deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        } second: { Button("Riapri") { keep(c, false) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel("\(L10n.s("Riapri")), \(text)") }
                    }
                }
            }
        }.frame(maxWidth: 720, alignment: .leading)
    }
    private func group<C: View>(_ title: LocalizedStringKey, _ t: CraftTheme, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).deskType(.head, .semibold).accessibilityAddTraits(.isHeader); content() }
    }
    private func card(_ c: J, _ t: CraftTheme) -> some View {
        let text = WeekText.text(c, week), shape = RoundedRectangle(cornerRadius: 14)
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text).deskType(.body, .semibold)
                Text(L10n.s(c["reason"].str)).deskType(.note).foregroundStyle(t.sub)
            }.fixedSize(horizontal: false, vertical: true)
            ForEach(Array(c["proposals"].array.enumerated()), id: \.offset) { _, p in proposal(c, p, t) }
            Button("Lascia così") { keep(c, true) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel("\(L10n.s("Lascia così")), \(text)")
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(t.surface, in: shape).overlay { shape.strokeBorder(t.rule, lineWidth: 1) }
        .accessibilityElement(children: .contain)
    }
    /// Una riga intera: il testo va a capo invece di tagliarsi.
    private func proposal(_ c: J, _ p: J, _ t: CraftTheme) -> some View {
        let note = WeekText.note(p), shape = RoundedRectangle(cornerRadius: 12)
        return Button { act(c, p) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(WeekText.label(p, week)).deskType(.body, .medium).foregroundStyle(t.ink)
                if !note.isEmpty { Text(note).deskType(.note).foregroundStyle(t.sub) }
            }.fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity, minHeight: max(36, DeskTouch.least), alignment: .leading)
                .overlay { shape.strokeBorder(t.rule, lineWidth: 1) }.contentShape(shape)
        }.buttonStyle(CraftPressStyle(scale: 1))
    }
}

/// Dentro un riquadro aperto la pagina scorre già; da sola, o in un foglio, scorre qui.
struct WeekRoom<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.deskPanelToken) private var token
    var body: some View {
        Group {
            if token != nil { content.frame(maxWidth: .infinity, alignment: .topLeading) }
            else { ScrollView { content.padding(20).frame(maxWidth: .infinity, alignment: .topLeading) }.deskSheet(width: 980, height: 720).undoBar(bottom: 24, sheet: true) }
        }.environment(\.deskArea, .training)
    }
}

// MARK: - La settimana attiva

struct WeekPlanView: View {
    let focus: String?
    private var close: (() -> Void)?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @DeskDismiss private var dismiss
    @State private var error: String?

    init(focus: String? = nil) { self.focus = focus }
    /// Per chi la apre in un foglio suo.
    func closing(_ run: @escaping () -> Void) -> Self { var v = self; v.close = run; return v }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), week = core.get("week.get", ["date": core.today]), empty = WeekItem.all(week).isEmpty
        WeekRoom {
            VStack(alignment: .leading, spacing: 18) {
                DeskPair(align: .firstTextBaseline) {
                    Text("La tua settimana").deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
                } second: { Button("Fine", action: leave).buttonStyle(.desk).fixedSize() }
                if let error { Text(error).deskType(.note, .medium).foregroundStyle(t.color(0xB3261E, 0xF2B8B5)).fixedSize(horizontal: false, vertical: true) }
                if week.isNull { Text("La settimana non si legge adesso.").deskType(.body).foregroundStyle(t.sub) }
                else if empty { Text("Qui compaiono le sedute dei programmi attivi.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                else {
                    WeekBoard(week: week, focus: focus, move: move)
                    WeekIssues(week: week, act: act, keep: keep)
                }
            }
        }
    }
    private func leave() { if let close { close() } else { dismiss() } }

    /// Una scrittura chiesta dalla persona. Se intanto è cambiato qualcosa, si rilegge e si dice.
    private func write(_ cmd: String, _ args: [String: Any]) -> J? {
        do { let r = try core.run(cmd, args.merging(["date": core.today]) { own, _ in own }); error = nil; return r }
        catch let e as CoreFailure { error = e.message; core.refresh(); return nil } catch { return nil }
    }
    private func move(_ x: WeekItem, _ to: Int?) {
        guard let id = x.session, x.day > 0 || to != nil else { return }
        var a: [String: Any] = ["area": x.area, "id": id]
        if x.day > 0 { a["from"] = x.day }
        if let to { a["to"] = to }
        guard let r = write("week.move", a), !r["undo"].isNull else { return }
        let back = r["undo"].dict.merging(["date": core.today]) { own, _ in own }, store = core
        UndoCenter.shared.offer(store, name: WeekText.name(x.name), said: WeekText.moved(x, to)) { store.perform("week.move", back) }
    }
    private func act(_ c: J, _ p: J) {
        switch p["kind"].str {
        case "move":
            guard let from = p["from"].int, let x = WeekItem.all(core.get("week.get", ["date": core.today])).first(where: { $0.same(p) && $0.day == from }) else { return }
            move(x, p["to"].int)
        case "order": keep(c, true)
        case "target": target(p)
        default: leave(); nav.show(p["area"].str == "mobility" ? .trainMobility : .trainCardio)
        }
    }
    private func keep(_ c: J, _ on: Bool) { _ = write("week.keep", ["key": c["key"].str, "on": on]) }
    /// La distanza di una seduta: si salva il programma intero, perché una seduta non nominata si toglierebbe.
    private func target(_ p: J) {
        let plan = core.get("plans.get", ["area": "cardio"]), was = plan["sessions"].array.map(\.dict)
        guard let pid = plan["id"].int, let id = p["id"].int, let m = p["target_m"].double, let k = was.firstIndex(where: { J($0["id"]).int == id }) else { return }
        let head: [String: Any] = ["id": pid, "area": "cardio", "name": plan["name"].str]
        var now = was; now[k]["target_m"] = m
        // Una riga sola cambia, ma si riscrive tutto: se intanto è cambiato altrove non si salva, e nemmeno si annulla sopra.
        guard let done = write("plans.save", head.merging(["sessions": now, "expected": plan["revision"].str]) { _, new in new }) else { return }
        let name = WeekText.name(J(was[k]["name"]).str), store = core
        UndoCenter.shared.offer(store, name: name, said: String(localized: "«\(name)» è di \(CardioText.mine(m))")) { store.perform("plans.save", head.merging(["sessions": was, "expected": done["revision"].str]) { _, new in new }) }
    }
}

// MARK: - L'avviso nei riquadri

/// I conflitti aperti di un'area, in una riga. Senza conflitti non occupa spazio.
struct WeekWarning: View {
    let area: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var open = false

    init(area: String) { self.area = area }

    var body: some View {
        let week = core.get("week.get", ["date": core.today]), list = WeekText.open(week, area)
        // Finché la settimana è aperta la riga resta: risolto l'ultimo conflitto, il foglio non si chiude da solo.
        if !list.isEmpty || open {
            let t = CraftTheme(dark: scheme == .dark)
            DeskPair(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    CraftIcon(name: "calendar", size: 15).foregroundStyle(t.accent(.training))
                    Text(list.count < 2 ? list.first.map { WeekText.text($0, week) } ?? "" : String(localized: "Nella settimana ci sono \(list.count) punti da guardare.")).deskType(.note).foregroundStyle(t.ink).fixedSize(horizontal: false, vertical: true)
                }
            } second: { Button("Vedi la settimana") { open = true }.buttonStyle(.deskLink).fixedSize() }
            // Il foglio nasce anche dentro un riquadro aperto: non ne eredita il posto.
            .sheet(isPresented: $open) { WeekPlanView(focus: area).closing { open = false }.environment(\.deskPanelToken, nil).environment(\.deskSlot, nil) }
        }
    }
}
