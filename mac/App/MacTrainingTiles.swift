import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// I widget di Allenamento. Ognuno riceve i dati già letti dalla pagina e lo spazio che ha: mostra le righe che ci stanno
// e una voce per il resto. Fogli e comandi li apre la pagina, così restano raggiungibili anche con il widget nascosto.

#if os(macOS)
private typealias DeskFont = NSFont
#else
private typealias DeskFont = UIFont
#endif
/// Quanto è alto davvero un testo a una certa larghezza: serve per sapere quante righe restano sotto.
private func height(_ s: String, _ type: DeskType, _ weight: DeskFont.Weight = .regular, width: CGFloat, most: Int = 3) -> CGFloat {
    guard !s.isEmpty, width > 0 else { return 0 }
    #if os(macOS)
    let f = NSFont.systemFont(ofSize: type.rawValue, weight: weight), line = ceil(f.ascender - f.descender + f.leading)
    #else
    let f = UIFontMetrics.default.scaledFont(for: UIFont.systemFont(ofSize: type.rawValue + 2, weight: weight)), line = ceil(f.lineHeight + f.leading)
    #endif
    let h = (s as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: f], context: nil).height
    return min(ceil(h), line * CGFloat(most)) + 1
}
private enum Rows {
    /// `tight` per gli esercizi della seduta: cinque stanno nel formato Alto, come nel disegno.
    static let one: CGFloat = 36, tight: CGFloat = 32, foot: CGFloat = 28
    /// Quante righe con il filo in mezzo stanno in `room`.
    static func fit(_ room: CGFloat, _ high: CGFloat = Rows.one) -> Int { max(0, Int((room + 1) / (high + 1))) }
}

/// Righe alte uguali, divise da un filo, in una o più colonne riempite una dopo l'altra.
private struct MacTrainingRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let each: Int
    var high = Rows.one
    var loose = false
    @ViewBuilder let row: (Item) -> Row
    var body: some View {
        let n = max(1, each), columns = max(1, (items.count + n - 1) / n)
        HStack(alignment: .top, spacing: 28) {
            ForEach(0..<columns, id: \.self) { c in
                VStack(spacing: 0) {
                    ForEach(Array(items.dropFirst(c * n).prefix(n).enumerated()), id: \.element.id) { i, x in
                        if i > 0 { DeskLine() }
                        if loose { row(x).deskLoose(high) } else { row(x).deskHeight(high) }
                    }
                }.frame(maxWidth: .infinity, alignment: .top)
            }
        }
    }
}

// MARK: - Seduta

/// La scritta sopra la colonna dei pesi: sono quelli dell'ultima volta, non l'obiettivo di oggi. A voce lo dice già ogni riga.
struct LastTime: View {
    static let high: CGFloat = 18
    static func any(_ l: [TrainingLine]) -> Bool { l.contains { $0.last != "—" } }
    /// Con la scritta sopra, un esercizio mai fatto ha una lineetta: senza, le sue ripetizioni sembrerebbero quelle dell'ultima volta.
    static func value(_ l: TrainingLine, _ past: Bool) -> String { "\(l.sets) × \(l.reps)" + (past ? " · \(l.last)" : "") }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text("ultima volta").deskType(.note).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(maxWidth: .infinity, alignment: .trailing).accessibilityHidden(true)
    }
}

/// La seduta in corso, la prossima, il giorno scelto dalla scheda, oppure che cosa fare quando non c'è una scheda.
struct MacTrainingSessionTile: View {
    let active: J, next: J, preview: J
    let day: Int
    /// Le sedute di forza recenti, per dire se oggi se n'è già fatta una.
    let strength: [J]
    /// Con «Settimana» nascosta, che le sedute previste sono finite lo si dice qui.
    let weekHidden: Bool
    let cell: DeskCell
    let edit: (Int?) -> Void
    let all: () -> Void
    let back: () -> Void
    let free: () -> Void
    /// Sceglie quale seduta fare la prossima volta; nessuno se la scheda ne ha una sola.
    var choose: (() -> Void)?
    /// Sul telefono e in Grande: i giorni fra cui scegliere, in cima al riquadro.
    var days: [TrainingDay] = []
    var pick: (Int) -> Void = { _ in }
    /// Il giorno scelto dalla fila diventa la prossima seduta.
    var promote: () -> Void = {}
    /// Sul telefono «Mostra altri» allunga il riquadro con gli esercizi che mancano.
    @State private var whole = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme

    private struct Line: Identifiable { let id: Int; let name, value, spoken: String }
    private struct Facts {
        var name: String, detail = "", notes: [String] = []
        var rest = J(nil), first = J(nil), lines: [Line] = []
        /// Le righe che non ci stanno si vedono in un foglio; in una seduta libera le mostra «Riprendi».
        var more = false, empty = false, free = true
        /// Nelle righe c'è il peso dell'ultima volta: una scritta sopra la colonna lo dice.
        var past = false
        var button: String, spoken: String, run: () -> Void
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let picked = active.isNull && !next.isNull && day != next["day"]["id"].int
        DeskTile(icon: "train", title: !active.isNull ? "In corso" : picked ? "Seduta" : "Prossima seduta", area: .training,
                 action: picked ? (days.isEmpty ? (title: "Torna alla prossima", spoken: "Torna alla prossima", run: back) : (title: "Rendila la prossima", spoken: "Rendila la prossima", run: promote)) : active.isNull && !next.isNull ? choose.map { (title: "Scegli un’altra", spoken: "Scegli un’altra seduta", run: $0) } : nil) {
            if !active.isNull { layout(running(), t) }
            else if !next.isNull {
                // Insieme, altrimenti ognuno dei due prende metà dell'altezza e fra loro resta un vuoto.
                VStack(alignment: .leading, spacing: 14) {
                    if days.count > 1 { chooser(t) }
                    layout(planned(), t)
                }
            }
            // Una lettura fallita non deve sembrare «non hai una scheda».
            else if let programs = try? core.read("training.programs.list") { layout(none(programs.array), t) }
            else { DeskEmpty(text: "Non sono riuscito a leggere la scheda.", action: ("Riprova", { core.refresh() })) }
        }
    }

    // MARK: che cosa dire

    private func planLines() -> [Line] {
        let all = MacTrainingPage.lines(preview, core), past = LastTime.any(all)
        return all.map { l in Line(id: l.id, name: l.name, value: LastTime.value(l, past), spoken: l.spoken) }
    }
    private func running() -> Facts {
        let name = L10n.s(active["name"].str), own = active["exercises"].array
        var f = Facts(name: name, detail: String(localized: "La seduta è in corso: \(active["sets_done"].int ?? 0) serie fatte su \(active["sets_total"].int ?? 0)"),
                      button: "Riprendi", spoken: "\(L10n.s("Riprendi")), \(name)", run: { nav.ask(.resume) })
        f.free = false
        if active["program_day_id"].int != nil, !preview["exercises"].array.isEmpty { f.first = preview["exercises"][0]; f.lines = planLines(); f.more = true; f.past = LastTime.any(MacTrainingPage.lines(preview, core)) }
        else {
            // Una seduta libera non ha una scheda da mostrare: gli esercizi scelti, con le serie fatte.
            f.first = own.first ?? J(nil)
            f.lines = own.enumerated().map { i, e in
                let sets = e["sets"].array.filter { $0["set_type"].str != "warmup" }, done = sets.filter { $0["done"].bool }.count, name = L10n.s(e["name"].str)
                return Line(id: i, name: name, value: "\(done) / \(sets.count)", spoken: "\(name), \(String(localized: "\(done) serie fatte su \(sets.count)"))")
            }
        }
        return f
    }
    private func planned() -> Facts {
        let name = L10n.s(preview["name"].str), isNext = day == next["day"]["id"].int, minutes = preview["estimated_min"].int ?? 0
        var words: [String] = []
        if minutes > 0 { words.append(String(localized: "Circa \(minutes) minuti")) }
        if preview["deload"].bool { words.append(L10n.s("settimana di scarico")) }
        var f = Facts(name: name, detail: words.joined(separator: " · "), button: "Inizia seduta", spoken: "\(L10n.s("Inizia seduta")), \(name)", run: { nav.ask(.session(day)) })
        let week = core.get("training.history.week", ["date": core.today]), aim = week["planned"].int ?? 0
        if !isNext { f.notes = [L10n.s("Non è la prossima seduta: l’ordine della scheda non cambia.")] }
        else if let done = strength.first(where: { $0["started_at"].str.hasPrefix(core.today) }) { f.notes = [String(localized: "Oggi hai già fatto \(L10n.s(done["name"].str)). Questa è la prossima.")] }
        else if weekHidden, aim > 0, (week["strength_sessions"].int ?? 0) >= aim { f.notes = [L10n.s("Da lunedì hai già fatto tutte le sedute previste in una settimana.")] }
        if isNext { f.rest = next["rest_first"] }
        f.first = preview["exercises"].array.first ?? J(nil)
        f.lines = planLines(); f.more = true; f.empty = f.lines.isEmpty; f.past = LastTime.any(MacTrainingPage.lines(preview, core))
        return f
    }
    private func none(_ programs: [J]) -> Facts {
        if let now = programs.first(where: { $0["active"].bool }) {
            return Facts(name: L10n.s("La scheda è ancora vuota"), detail: String(localized: "«\(L10n.s(now["name"].str))» non ha ancora giorni con esercizi."),
                         button: "Modifica scheda", spoken: L10n.s("Modifica scheda"), run: { edit(now["id"].int) })
        }
        let detail = L10n.s("Con una scheda qui trovi ogni volta la seduta da fare.")
        return programs.isEmpty
            ? Facts(name: L10n.s("Non hai ancora una scheda"), detail: detail, button: "Crea una scheda", spoken: L10n.s("Crea una scheda"), run: { nav.show(.trainPrograms); nav.newProgramRequest += 1 })
            : Facts(name: L10n.s("Nessuna scheda attiva"), detail: detail, button: "Scegli una scheda", spoken: L10n.s("Scegli una scheda"), run: { nav.show(.trainPrograms) })
    }

    // MARK: come disporlo

    private func chooser(_ t: CraftTheme) -> some View {
        LibFlow(spacing: 8) {
            ForEach(days) { d in
                let on = d.id == day
                Button { if !on { pick(d.id) } } label: {
                    HStack(spacing: 6) {
                        if d.done { CraftIcon(name: "tick", size: 14) }
                        Text(d.name).deskType(.body, on ? .semibold : .medium).lineLimit(1)
                    }.foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 14).frame(minHeight: max(30, DeskTouch.least))
                        .background(on ? t.action : t.ink.opacity(t.dark ? 0.12 : 0.06), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(CraftPressStyle()).accessibilityLabel(String(localized: "Mostra \(d.name)"))
                    .accessibilityValue([d.done ? L10n.s("fatta") : L10n.s("da fare"), d.when].filter { !$0.isEmpty }.joined(separator: ", ")).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.onChange(of: day) { _, _ in whole = false }
    }

    @ViewBuilder private func layout(_ f: Facts, _ t: CraftTheme) -> some View {
        let wide = cell.inside > 560 && !f.lines.isEmpty, width = wide ? (cell.inside - 28) / 2 : cell.inside
        if wide {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    figure(f, t).frame(maxWidth: .infinity, minHeight: 60, idealHeight: 150, maxHeight: .infinity).background(plate(t), in: RoundedRectangle(cornerRadius: 14)).padding(.bottom, 12)
                    words(f, t); under(f, t); buttons(f)
                }.frame(width: width)
                list(f, cell.inner, t).frame(maxWidth: .infinity, alignment: .top)
            }
        } else {
            // Un nome lungo prende tutta la larghezza al posto della figura.
            let drawn = !f.first.isNull && height(f.name, .big, .semibold, width: width - 110, most: 9) < 60
            let side = drawn ? width - 110 : width
            let words_: CGFloat = height(f.name, .big, .semibold, width: side) + height(f.detail, .note, width: side) + 3
            let rest: CGFloat = f.rest.isNull ? 0 : height(restText(f), .note, width: width) + 34
            let notes = f.notes.map { height($0, .note, width: width) + 8 }.reduce(0, +)
            let used = max(drawn ? 80 : 0, words_) + notes + rest + 8 + 56   // 8 sopra le righe, 56 il pulsante con il suo margine
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 18) {
                    if drawn { figure(f, t).frame(width: 92, height: 80).background(plate(t), in: RoundedRectangle(cornerRadius: 14)) }
                    words(f, t)
                }
                under(f, t)
                if f.empty { DeskEmpty(text: "Questo giorno non ha ancora esercizi.").padding(.top, 8) }
                if f.lines.isEmpty { Spacer(minLength: 8) }
                else { list(f, DeskTouch.least > 0 ? (whole ? .greatestFiniteMagnitude : CGFloat(min(6, f.lines.count)) * (Rows.tight + 1) + (f.lines.count > 6 ? Rows.foot : 0) + (f.past ? LastTime.high : 0)) : cell.inner - used, t).padding(.top, 8).frame(maxHeight: .infinity, alignment: .top) }
                buttons(f)
            }
        }
    }
    private func plate(_ t: CraftTheme) -> Color { t.dark ? t.ink.opacity(0.08) : t.background }
    private func figure(_ f: Facts, _ t: CraftTheme) -> some View { TAExerciseFigure(name: f.first["name"].str, muscle: f.first["muscle"].str).padding(5) }
    private func words(_ f: Facts, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(f.name).deskType(.big, .semibold).tracking(-0.6).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(f.name)
            if !f.detail.isEmpty { Text(f.detail).deskType(.note).foregroundStyle(t.sub).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
        }
    }
    private func restText(_ f: Facts) -> String { String(localized: "Nella scheda prima c’è un riposo: \(L10n.s(f.rest["name"].str)).") }
    @ViewBuilder private func under(_ f: Facts, _ t: CraftTheme) -> some View {
        ForEach(f.notes, id: \.self) { Text($0).deskType(.note).foregroundStyle(t.sub).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
        if !f.rest.isNull {
            VStack(alignment: .leading, spacing: 0) {
                Text(restText(f)).deskType(.note).foregroundStyle(t.sub).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Button("Segna il riposo fatto") { core.perform("training.rest.done", ["program_day_id": f.rest["id"].int ?? 0]) }.buttonStyle(.deskLink)
            }.padding(.top, 8)
        }
    }
    @ViewBuilder private func list(_ f: Facts, _ room: CGFloat, _ t: CraftTheme) -> some View {
        let room = f.past ? room - LastTime.high : room
        let enough = room > 100_000 || Rows.fit(room, Rows.tight) >= f.lines.count, fit = enough ? f.lines.count : Rows.fit(f.more ? room - Rows.foot : room, Rows.tight), left = f.lines.count - fit
        VStack(alignment: .leading, spacing: 0) {
            if fit > 0 {
                if f.past { LastTime() }
                MacTrainingRows(items: Array(f.lines.prefix(fit)), each: fit, high: Rows.tight) { l in
                    DeskPair {
                        Text(l.name).deskType(.body, .medium).deskName().help(l.name)
                    } second: {
                        Text(verbatim: l.value).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
                    }.accessibilityElement(children: .ignore).accessibilityLabel(l.spoken)
                }
            }
            if left > 0, f.more { Button(String(localized: "Mostra altri \(left)"), action: { if DeskTouch.least > 0 { withAnimation(DeskMotion.reflow) { whole = true } } else { all() } }).buttonStyle(.deskLink).padding(.top, 2) }
            if whole, f.lines.count > 6 { Button("Mostra meno") { withAnimation(DeskMotion.reflow) { whole = false } }.buttonStyle(.deskLink).padding(.top, 2) }
        }
    }
    private func buttons(_ f: Facts) -> some View {
        DeskMenus(spacing: 14) {
            Button(action: f.run) { Text(L10n.s(f.button)).frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).accessibilityLabel(f.spoken)
            // Sul telefono è un riquadro a parte.
            if f.free, DeskTouch.least == 0 { Button("Seduta libera", action: free).buttonStyle(.deskLink).fixedSize() }
        }.padding(.top, 10)
    }
}

/// Una riga sola: si comincia senza scheda, e gli esercizi si aggiungono strada facendo.
struct FreeSessionTile: View {
    let run: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: run) {
            HStack(spacing: 10) {
                DeskGlyph(name: "plus", area: .training, size: 32)
                Text("Seduta libera").deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                CraftIcon(name: "chev", size: 16).opacity(0.5).accessibilityHidden(true)
            }.foregroundStyle(t.ink).padding(.horizontal, DeskTileMetrics.side).padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Seduta libera").accessibilityHint("Aggiungi gli esercizi mentre ti alleni").modifier(DeskHeadMenu())
    }
}

// MARK: - Muscoli

/// Le serie per muscolo delle ultime quattro settimane: lo stesso periodo con cui si apre il foglio «Serie per muscolo».
struct MacTrainingMusclesTile: View {
    let cell: DeskCell
    let all: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private static let bar: CGFloat = 36, caption: CGFloat = 22

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), wide = cell.inside > 560
        let list = core.get("training.muscles", ["from": MacFmt.shift(core.today, days: -28), "to": core.today]).array
        let sets = Dictionary(list.map { ($0["muscle"].str, $0["sets"].int ?? 0) }, uniquingKeysWith: +)
        // Accanto alla figura ci stanno tante righe quante l'altezza; sotto, quelle che le lasciano almeno 180 punti.
        let room = cell.inner - Self.caption, fit = max(1, Int((wide ? room : room - 180) / Self.bar)), shown = Array(list.prefix(fit))
        let figure = wide ? cell.inner : room - max(1, CGFloat(shown.count)) * Self.bar
        // `MacBodyMapView` è alta 1,08 volte la larghezza, più la riga «Fronte, Retro».
        let map = MacBodyMapView(sets: sets, width: max(60, min(wide ? 300 : cell.inside, (figure - 28) / 1.08)))
        DeskTile(icon: "body", title: "Muscoli allenati", area: .training, action: ("Dettagli", "Serie per muscolo", all)) {
            if wide {
                HStack(alignment: .center, spacing: 28) { map; VStack(alignment: .leading, spacing: 0) { bars(shown, t, week: true) } }
            } else {
                VStack(spacing: 0) { map.frame(maxWidth: .infinity, maxHeight: .infinity); bars(shown, t, week: false) }
            }
        }
    }
    @ViewBuilder private func bars(_ list: [J], _ t: CraftTheme, week: Bool) -> some View {
        let top = max(1, list.compactMap { $0["sets"].double }.max() ?? 1), tint = t.accent(.training)
        Text("Ultime 4 settimane").deskType(.note).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading).deskHeight(Self.caption, .top)
        if list.isEmpty { Text("Nessuna serie nel periodo.").deskType(.body).foregroundStyle(t.sub).frame(maxWidth: .infinity, minHeight: Self.bar, alignment: .leading) }
        ForEach(list) { m in
            let n = m["sets"].int ?? 0
            VStack(spacing: 5) {
                HStack {
                    Text(L10n.kind(m["muscle"].str)).deskType(.note).deskLines(1)
                    Spacer(minLength: 8)
                    Text(week ? String(localized: "\(n) serie · \(MacFmt.number(m["per_week"].double, 1)) a settimana") : n == 1 ? L10n.s("1 serie") : String(localized: "\(n) serie")).deskType(.note, .semibold).monospacedDigit().fixedSize()
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.16))
                        DrawIn { p in Capsule().fill(tint).frame(width: max(4, g.size.width * CGFloat(Double(n) / top) * p)) }
                    }
                }.frame(height: 7)
            }.deskLoose(Self.bar, .top, most: week ? 1.6 : 1).accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Scheda

/// La scheda che si segue, con il menu per cambiarla, e i suoi giorni: un clic li mostra al posto della prossima seduta. Se non ci stanno
/// tutti, quelli intorno alla prossima.
struct MacTrainingProgramTile: View {
    let days: [TrainingDay]
    /// Il giorno da tenere in vista.
    let current: Int
    let week: Int, cycles: Int
    let cell: DeskCell
    let edit: () -> Void, pick: (Int) -> Void, all: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), columns = cell.inside > 560 ? 2 : 1
        // Le settimane del ciclo stanno nel foglio: qui solo a che punto si è.
        // Il nome con il menu, e in fondo la settimana.
        let head: CGFloat = 50 + 36, list = core.get("training.programs.list").array
        let foot = cycles > 1 || days.count > Rows.fit(cell.inner - head) * columns
        // Dove c'è posto lo si dice: saltare una seduta non la toglie dal giro.
        let told: CGFloat = DeskTouch.least == 0 && cell.tall ? 44 : 0, each = max(1, Rows.fit(cell.inner - head - told - (foot ? Rows.foot : 0))), most = each * columns
        let from = max(0, min(days.firstIndex { $0.id == current } ?? 0, days.count - most))
        DeskTile(icon: "doc", title: "Programmazione attiva", area: .training, action: list.contains { $0["active"].bool } ? ("Modifica", "Modifica scheda", edit) : nil) {
            VStack(alignment: .leading, spacing: 10) {
                if list.isEmpty { DeskEmpty(text: "Nessuna scheda. Generane una, o scrivila tu da «Schede».") } else { PlanHead(area: .strength, list: list) }
                if !days.isEmpty { if DeskTouch.least > 0 { phone(t) } else { desk(t, foot: foot, told: told, each: each, most: most, from: from) } }
                PlanFoot(area: .strength)
            }
        }
    }
    /// Sul telefono i giorni si scelgono nel riquadro della seduta: qui resta a che punto è la scheda, e come cambiarla.
    private func phone(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if cycles > 1 { Text(String(localized: "Settimana \(week) di \(cycles) del ciclo")).deskType(.body, .medium).monospacedDigit() }
                Text("Le spunte seguono il giro della scheda, non la settimana: le sedute saltate restano le prossime.").deskType(.note).foregroundStyle(t.sub)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
    private func desk(_ t: CraftTheme, foot: Bool, told: CGFloat, each: Int, most: Int, from: Int) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                MacTrainingRows(items: Array(days.dropFirst(from).prefix(most)), each: each, loose: true) { row($0, t) }
                if told > 0 { Text("Le spunte seguono il giro della scheda, non la settimana: le sedute saltate restano le prossime.").deskType(.note).foregroundStyle(t.sub).lineLimit(2).frame(height: 44, alignment: .bottomLeading) }
                if foot {
                    HStack(spacing: 12) {
                        if cycles > 1 {
                            let s = String(localized: "Settimana \(week) di \(cycles) del ciclo")
                            Text(s).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskLines(1).accessibilityElement(children: .ignore).accessibilityLabel(s)
                            Spacer(minLength: 0)
                        }
                        Button("Vedi tutto", action: all).buttonStyle(.deskLink).fixedSize().accessibilityLabel("Tutta la scheda")
                    }.frame(height: Rows.foot, alignment: .bottom)
                }
            }
    }
    @ViewBuilder private func row(_ d: TrainingDay, _ t: CraftTheme) -> some View {
        let line = HStack(spacing: 10) {
            if d.done { CraftIcon(name: "tick", size: 16).foregroundStyle(t.accent(.training)) }
            Text(d.name).deskType(.body, d.rest ? .regular : .medium).foregroundStyle(d.done || d.rest ? t.sub : t.ink).deskLines(1)
            Spacer(minLength: 8)
            Text(d.when).deskType(.note).foregroundStyle(t.sub).lineLimit(1).fixedSize()
        }.frame(maxHeight: .infinity).padding(.horizontal, 6).background(t.ink.opacity(d.shown ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, -6)
        if d.rest { line.accessibilityElement(children: .combine) }
        else {
            Button { pick(d.id) } label: { line.contentShape(Rectangle()) }.buttonStyle(CraftPressStyle()).help(d.name)
                .accessibilityLabel(String(localized: "Mostra \(d.name)"))
                .accessibilityValue([d.done ? L10n.s("fatta") : L10n.s("da fare"), d.when].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityAddTraits(d.shown ? .isSelected : [])
        }
    }
}

// MARK: - Fogli

/// Ciò che in un widget non sta tutto: un titolo, l'elenco intero e «Chiudi».
struct MacTrainingListSheet<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).deskType(.big, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 10)
            // Largo quanto si legge e alto quanto le righe: si scorre solo oltre il limite.
            DeskScrollOnMac(high: 560) { VStack(alignment: .leading, spacing: 14) { content }.padding(20).deskPanel().padding(.horizontal, 18).padding(.vertical, 6) }
            HStack { Spacer(); Button("Chiudi", action: close).deskCancel() }.padding(.horizontal, 20).padding(.vertical, 12)
        }.deskSheet(width: 560, inside: 560)
    }
}

/// `CardioForm` in un foglio; per un'attività già salvata, sotto c'è anche «Elimina» (recuperabile).
struct MacCardioSheet: View {
    var entry: J?
    /// La scheda da cui si registra: propone i suoi sport.
    var area: TrainArea?
    /// La seduta della programmazione che si sta registrando.
    var session: J?
    var deleted: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @DeskDismiss private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            CardioForm(entry: entry, session: session, choices: area == .cardio ? TrainAreas.activeSports(core) : area == .sports ? [CardioSport.of("other")] : TrainAreas.loggable(core))
            if let entry, let id = entry["id"].int {
                HStack {
                    Button("Elimina l’attività", role: .destructive) {
                        if UndoCenter.shared.remove(core, "training.workout.delete", ["id": id], name: CardioText.title(entry)) { deleted(); dismiss() }
                    }.buttonStyle(.deskLink)
                    Spacer()
                }.padding(.horizontal, 24).padding(.bottom, 14)
            }
        }.background(CraftTheme(dark: scheme == .dark).surface)
    }
}
