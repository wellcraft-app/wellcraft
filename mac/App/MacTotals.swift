import SwiftUI

// Totali importati: il totale di un giorno senza i suoi pasti e lo storico di allenamento senza le singole serie, su Mac e iPhone.
// Comandi `nutrition.totals.*` e `training.totals.*`. Si mostra ciò che la fonte dichiara: nessuna serie inventata, nessun massimale stimato.
// Se nello stesso giorno ci sono i pasti o la seduta, valgono quelli: il totale si vede e non si somma.

@MainActor enum TotalText {
    static func source(_ s: String) -> String { s == "manual" || s.isEmpty ? L10n.s("Scritto a mano") : s }
    /// «1.850 kcal · Proteine 90 g · Grassi 60 g»: ciò che manca non si scrive.
    static func food(_ x: J) -> String {
        (["\(NutritionWords.kcal(x["kcal"].double ?? 0)) kcal"] + [("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")].compactMap { n, k in x[k].double.map { "\(L10n.s(n)) \(MacFmt.number($0, 1)) g" } }).joined(separator: " · ")
    }
    static func micros(_ x: J) -> String { x["micros"].dict.sorted { $0.key < $1.key }.map { "\($0.key): \(MacFmt.number(($0.value as? NSNumber)?.doubleValue, 2))" }.joined(separator: " · ") }
    /// «4 serie · 32 rip. · carico più alto 80 kg · 2.560 kg · 12 min».
    static func work(_ x: J) -> String {
        [x["sets"].int.map { $0 == 1 ? L10n.s("1 serie") : String(localized: "\($0) serie") }, x["reps"].int.map { String(localized: "\($0) rip.") }, x["max_kg"].double.map { String(localized: "carico più alto \(Fmt.kg($0))") },
         x["volume_kg"].double.map { String(localized: "volume \(MacFmt.number($0)) kg") }, x["seconds"].int.map(time)].compactMap { $0 }.joined(separator: " · ")
    }
    /// I secondi si dicono solo se ci sono.
    static func time(_ s: Int) -> String { s < 60 ? "\(s) s" : s % 60 == 0 ? Fmt.duration(s) : "\(Fmt.duration(s)) \(s % 60) s" }
    static func days(_ n: Int) -> String { n == 1 ? L10n.s("1 giorno") : String(localized: "\(n) giorni") }
}

/// Quanto vale un giorno: i pasti, oppure il totale importato quando pasti non ce ne sono. Mai la somma.
enum DayTotals { static func of(_ day: J) -> J { day["imported"]["counts"].bool ? day["imported"] : day["totals"] } }

extension CoreStore {
    /// Se c'è già un totale scritto a mano; nulla se non si legge, e allora il modulo non salva.
    func writtenTotal(_ cmd: String, _ args: [String: Any]) -> Bool? { try? read(cmd, args).array.contains { $0["source"].str == "manual" } }
    static var unreadTotals: String { L10n.s("Non riesco a leggere i totali di questo giorno. Per non sostituirne uno, non si può salvare.") }
    /// Il giorno ha già un totale scritto a mano? Salvarne un altro lo sostituirebbe: se non si riesce a leggere non si salva, e si dice.
    func handTotal(_ cmd: String, _ args: [String: Any]) -> Bool {
        do { return try read(cmd, args).array.contains { $0["source"].str == "manual" } } catch { failure = error as? CoreFailure; return true }
    }
}

/// Una riga con i comandi a destra; dove non ci stanno vanno sotto.
private struct TotalLine<Trail: View>: View {
    let title: String, detail: String
    var first = false
    @ViewBuilder let trail: Trail
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if !first { DeskLine() }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14) { words(t).frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, alignment: .leading); HStack(spacing: 14) { trail }.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { words(t).frame(maxWidth: .infinity, alignment: .leading); LibFlow(spacing: 14) { trail } }
            }.buttonStyle(.deskLink).padding(.vertical, 10)
        }.accessibilityElement(children: .contain)
    }
    private func words(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title).deskType(.body, .semibold).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty { Text(verbatim: detail).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
        }
    }
}

private struct TotalPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 16) { content }.frame(maxWidth: 900, alignment: .leading).padding(.horizontal, DeskTouch.least > 0 ? 16 : 24).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .topLeading) }
    }
}

private struct TotalPick: Identifiable, Equatable { let id: String; var date = "", source = "manual", name = "" }

private struct NumberRow: View {
    let title: String, unit: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            TextField(L10n.s(title), text: $text, prompt: Text("")).accessibilityLabel(Text(verbatim: unit.isEmpty ? L10n.s(title) : "\(L10n.s(title)) (\(unit))")).multilineTextAlignment(.trailing).deskWidth(DeskTouch.least > 0 ? 84 : 110).deskDigits()
            Text(verbatim: unit).deskType(.body).foregroundStyle(DeskSub()).deskWidth(44)
        }.deskRow(title, named: false)
    }
}
/// Un campo numerico facoltativo: vuoto è assente, non zero.
private struct NumberBox: Equatable {
    var text = "", was: Double?
    init(_ v: Double? = nil) { was = v; text = v.map { Fmt.typed($0, digits: 3) } ?? "" }
    var blank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    var value: Double? { Fmt.read(text, was: was, digits: 3).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
    var ok: Bool { blank || value != nil }
    var arg: Any { value.map { $0 as Any } ?? NSNull() }
}

// MARK: - Nutrizione

struct MacDayTotalsView: View {
    @EnvironmentObject private var core: CoreStore
    @State private var form: TotalPick?
    @State private var most = 60
    var body: some View {
        let list = core.get("nutrition.totals.list").array
        TotalPage {
            MacCard(area: .nutrition) {
                Text("Per i giorni di cui conosci solo il totale, senza i singoli pasti. Se in un giorno ci sono anche i pasti, valgono i pasti: il totale resta qui e non si somma.").deskType(.body).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                Button("Aggiungi un totale") { form = TotalPick(id: "new") }.buttonStyle(.deskPrimary).deskBelow(item: pick("new"), title: "Totale di un giorno") { _ in DayTotalForm(pick: nil) { form = nil } }
            }
            if !list.isEmpty {
                MacCard(title: list.count == 1 ? L10n.s("1 totale importato") : String(localized: "\(list.count) totali importati"), area: .nutrition) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.prefix(most).enumerated()), id: \.element.key) { i, x in
                            let p = TotalPick(id: x.key, date: x["date"].str, source: x["source"].str), day = Fmt.date(p.date, .full)
                            let why = x["has_meals"].bool ? L10n.s("Ci sono i pasti: valgono quelli") : x["counts"].bool ? "" : L10n.s("Vale il totale aggiunto per ultimo")
                            TotalLine(title: day, detail: [TotalText.food(x), TotalText.micros(x), [TotalText.source(p.source), why, x["note"].str].filter { !$0.isEmpty }.joined(separator: " · ")].filter { !$0.isEmpty }.joined(separator: "\n"), first: i == 0) {
                                Button("Modifica") { form = p }.accessibilityLabel(Text("Modifica, \(day)"))
                                Button("Elimina", role: .destructive) { _ = UndoCenter.shared.remove(core, "nutrition.totals.delete", ["date": p.date, "source": p.source], name: "\(L10n.s("Totale importato")), \(Fmt.date(p.date, .short))") }.accessibilityLabel(Text("Elimina, \(day)"))
                            }.deskBelow(item: pick(p.id), title: "Totale di un giorno") { DayTotalForm(pick: $0) { form = nil } }
                        }
                    }
                    if list.count > most { Button("Mostra altri giorni") { most += 60 }.buttonStyle(.deskLink) }
                }
            }
        }
    }
    private func pick(_ id: String) -> Binding<TotalPick?> { Binding(get: { form?.id == id ? form : nil }, set: { form = $0 }) }
}
private extension J { var key: String { "\(self["date"].str)|\(self["source"].str)|\(self["name"].str)" } }

private struct DayTotalForm: View {
    let pick: TotalPick?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var date = Date()
    @State private var kcal = NumberBox()
    @State private var protein = NumberBox()
    @State private var carbs = NumberBox()
    @State private var fat = NumberBox()
    @State private var note = ""
    @State private var loaded = false
    @State private var unread = false
    /// Il giorno ha già un totale scritto a mano: salvando si sostituisce, e va detto. Nulla se non si legge.
    private var taken: Bool? { let d = healthDay.string(from: date); return pick != nil ? false : core.writtenTotal("nutrition.totals.list", ["from": d, "to": d]) }
    var body: some View {
        let taken = self.taken
        FormSheet(title: L10n.s(pick == nil ? "Totale di un giorno" : "Modifica il totale"), canSave: kcal.value != nil && [protein, carbs, fat].allSatisfy(\.ok) && taken == false, unread: unread, save: save, cancel: close) {
            if let pick { Text(verbatim: Fmt.date(pick.date, .full)).deskType(.body, .semibold).frame(minHeight: 36) } else { DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data") }
            NumberRow(title: "Calorie", unit: "kcal", text: $kcal.text)
            NumberRow(title: "Proteine", unit: "g", text: $protein.text)
            NumberRow(title: "Carboidrati", unit: "g", text: $carbs.text)
            NumberRow(title: "Grassi", unit: "g", text: $fat.text)
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(1...4).deskRow("Nota", multiline: true)
            Text(verbatim: taken == nil ? CoreStore.unreadTotals : L10n.s(taken == true ? "Questo giorno ha già un totale: modificalo dall’elenco." : "Proteine, carboidrati e grassi possono mancare: restano vuoti, non diventano zero.")).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }.onAppear(perform: load).deskDraft([pick == nil ? healthDay.string(from: date) : "", kcal.text, protein.text, carbs.text, fat.text, note])
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        date = min(healthDay.date(from: core.today) ?? Date(), Date())
        guard let pick else { return }
        guard let x = core.opened("nutrition.totals.list", ["from": pick.date, "to": pick.date])?.array.first(where: { $0["source"].str == pick.source }) else { unread = true; return }
        kcal = NumberBox(x["kcal"].double); protein = NumberBox(x["protein"].double); carbs = NumberBox(x["carbs"].double); fat = NumberBox(x["fat"].double); note = x["note"].str
    }
    private func save() {
        let d = healthDay.string(from: date); if pick == nil, core.handTotal("nutrition.totals.list", ["from": d, "to": d]) { return }
        let a: [String: Any] = ["date": pick?.date ?? healthDay.string(from: date), "source": pick?.source ?? "manual", "kcal": kcal.arg, "protein": protein.arg, "carbs": carbs.arg, "fat": fat.arg, "note": note]
        if core.perform("nutrition.totals.save", a) != nil { close() }
    }
}

/// La riga del giorno in Nutrizione: c'è solo se quel giorno ha un totale importato, anche quando valgono i pasti.
struct DayTotalLine: View {
    let imported: J
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(L10n.s("Totale importato")): \(TotalText.food(imported))").deskType(.note, .medium).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(verbatim: imported["has_meals"].bool ? L10n.s("Ci sono i pasti: valgono quelli") : TotalText.source(imported["source"].str)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                Button("Apri") { nav.show(.nutTotals) }.buttonStyle(.deskLink).accessibilityLabel("Apri i totali importati")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Allenamento

struct MacExerciseTotalsView: View {
    @EnvironmentObject private var core: CoreStore
    @State private var names = false
    @State private var form: TotalPick?
    @State private var link: TotalPick?
    @State private var most = 40
    var body: some View {
        let days = core.get("training.totals.days").array
        TotalPage {
            MacCard(area: .training) {
                Text("Lo storico di cui conosci solo i totali, senza le singole serie. Se in un giorno c’è anche una seduta di forza, vale la seduta: il totale resta qui e non si somma.").deskType(.body).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                Button("Aggiungi un totale") { form = TotalPick(id: "new") }.buttonStyle(.deskPrimary).deskBelow(item: pick("new"), title: "Totale di un esercizio") { _ in ExerciseTotalForm(pick: nil) { form = nil } }
            }
            if !days.isEmpty {
                DeskSegment(selection: $names, options: [(false, "Per giorno"), (true, "Per esercizio")]).accessibilityLabel("Come vedere i totali")
                if names { exercises } else { list(days) }
            }
        }
    }
    private func pick(_ id: String) -> Binding<TotalPick?> { Binding(get: { form?.id == id ? form : nil }, set: { form = $0 }) }

    @ViewBuilder private func list(_ days: [J]) -> some View {
        let some = Array(days.prefix(most)), from = some.last?["date"].str ?? ""
        let rows = Dictionary(grouping: core.get("training.totals.list", ["from": from]).array) { "\($0["date"].str)|\($0["source"].str)" }
        LazyVStack(spacing: 16) {
            ForEach(some, id: \.key) { d in
                MacCard(title: Fmt.date(d["date"].str, .full), area: .training) {
                    ExerciseTotalsOf(day: d, rows: rows["\(d["date"].str)|\(d["source"].str)"] ?? []) { x in form = TotalPick(id: x.key, date: x["date"].str, source: x["source"].str, name: x["name"].str) } below: { x, line in
                        AnyView(line.deskBelow(item: pick(x.key), title: "Totale di un esercizio") { ExerciseTotalForm(pick: $0) { form = nil } })
                    }
                }
            }
        }
        if days.count > most { Button("Mostra altri giorni") { most += 40 }.buttonStyle(.deskLink) }
    }
    private var exercises: some View {
        let all = core.get("training.totals.names").array
        return MacCard(title: "Nomi della fonte", area: .training) {
            Text("Collega un nome al suo esercizio della libreria: i giorni importati compaiono nel suo grafico. Decidi tu, l’app non collega da sola.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            LazyVStack(spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.element.key) { i, x in
                    let p = TotalPick(id: x.key, source: x["source"].str, name: x["name"].str), on = x["exercise_id"].int != nil
                    TotalLine(title: p.name, detail: [on ? String(localized: "Collegato a \(L10n.s(x["exercise"].str))") : L10n.s("Non collegato"), TotalText.days(x["days"].int ?? 0), TotalText.source(p.source)].joined(separator: " · "), first: i == 0) {
                        Button(on ? "Cambia" : "Collega") { link = p }.accessibilityLabel(Text(on ? "Cambia, \(p.name)" : "Collega, \(p.name)"))
                        if on { Button("Scollega") { join(p, nil) }.accessibilityLabel(Text("Scollega, \(p.name)")) }
                    }.deskBelow(item: Binding(get: { link?.id == p.id ? link : nil }, set: { link = $0 }), title: "Collega un esercizio") { q in MacExercisePicker(close: { link = nil }) { e in join(q, e["id"].int); link = nil } }
                }
            }
        }
    }
    private func join(_ p: TotalPick, _ id: Int?) { core.perform("training.totals.link", ["source": p.source, "name": p.name, "exercise_id": id.map { $0 as Any } ?? NSNull()]) }
}

/// Gli esercizi di un giorno importato, come li dà la fonte.
struct ExerciseTotalsOf: View {
    let day: J, rows: [J]
    var edit: ((J) -> Void)?
    var below: (J, AnyView) -> AnyView = { $1 }
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let why = day["has_session"].bool ? L10n.s("C’è una seduta: vale quella") : day["counts"].bool ? "" : L10n.s("Vale il totale aggiunto per ultimo")
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: [L10n.s("Totali importati"), TotalText.source(day["source"].str), why].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(rows.enumerated()), id: \.element.key) { i, x in
                let name = x["name"].str, linked = x["exercise"].str.isEmpty || L10n.s(x["exercise"].str) == name ? "" : L10n.s(x["exercise"].str)
                below(x, AnyView(TotalLine(title: name, detail: [linked, TotalText.work(x), x["note"].str].filter { !$0.isEmpty }.joined(separator: "\n"), first: i == 0) {
                    if let edit {
                        Button("Modifica") { edit(x) }.accessibilityLabel(Text("Modifica, \(name)"))
                        Button("Elimina", role: .destructive) { _ = UndoCenter.shared.remove(core, "training.totals.delete", ["date": x["date"].str, "source": x["source"].str, "name": name], name: name) }.accessibilityLabel(Text("Elimina, \(name)"))
                    }
                }))
            }
        }
    }
}

private struct ExerciseTotalForm: View {
    let pick: TotalPick?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var date = Date()
    @State private var name = ""
    @State private var exercise: Int?
    @State private var searching = false
    @State private var sets = NumberBox()
    @State private var reps = NumberBox()
    @State private var top = NumberBox()
    @State private var volume = NumberBox()
    @State private var minutes = NumberBox()
    @State private var note = ""
    @State private var loaded = false
    @State private var unread = false
    private var all: [NumberBox] { [sets, reps, top, volume, minutes] }
    private var clean: String { name.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    private var taken: Bool? { let d = healthDay.string(from: date); return pick != nil || clean.isEmpty ? false : core.writtenTotal("training.totals.list", ["from": d, "to": d, "name": clean]) }
    var body: some View {
        let taken = self.taken
        FormSheet(title: L10n.s(pick == nil ? "Totale di un esercizio" : "Modifica il totale"), canSave: !clean.isEmpty && all.allSatisfy(\.ok) && all.contains { !$0.blank } && taken == false, unread: unread, save: save, cancel: close) {
            if let pick { Text(verbatim: "\(pick.name) · \(Fmt.date(pick.date, .full))").deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true).frame(minHeight: 36) } else {
                DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data")
                TextField("Esercizio", text: Binding(get: { name }, set: { name = $0; exercise = nil }), prompt: Text("")).deskRow("Esercizio")
                Button("Scegli dalla libreria") { searching = true }.buttonStyle(.deskLink)
                    .deskBelow(isPresented: $searching, title: "Scegli un esercizio") { MacExercisePicker(close: { searching = false }) { e in name = L10n.s(e["name"].str); exercise = e["id"].int; searching = false } }
            }
            NumberRow(title: "Serie", unit: "", text: $sets.text)
            NumberRow(title: "Ripetizioni", unit: "", text: $reps.text)
            NumberRow(title: "Carico più alto", unit: "kg", text: $top.text)
            NumberRow(title: "Volume", unit: "kg", text: $volume.text)
            NumberRow(title: "Durata", unit: "min", text: $minutes.text)
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(1...4).deskRow("Nota", multiline: true)
            Text(verbatim: taken == nil ? CoreStore.unreadTotals : L10n.s(taken == true ? "Questo esercizio ha già un totale in quel giorno: modificalo dall’elenco." : "Scrivi solo ciò che sai: il resto resta vuoto.")).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }.onAppear(perform: load).deskDraft([pick == nil ? healthDay.string(from: date) : "", name, note] + all.map(\.text))
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        date = min(healthDay.date(from: core.today) ?? Date(), Date())
        guard let pick else { return }
        guard let x = core.opened("training.totals.list", ["from": pick.date, "to": pick.date, "name": pick.name])?.array.first(where: { $0["source"].str == pick.source }) else { unread = true; return }
        name = pick.name; note = x["note"].str
        sets = NumberBox(x["sets"].double); reps = NumberBox(x["reps"].double); top = NumberBox(x["max_kg"].double); volume = NumberBox(x["volume_kg"].double); minutes = NumberBox(x["seconds"].double.map { $0 / 60 })
    }
    private func save() {
        let d = healthDay.string(from: date); if pick == nil, core.handTotal("training.totals.list", ["from": d, "to": d, "name": clean]) { return }
        var a: [String: Any] = ["date": pick?.date ?? healthDay.string(from: date), "source": pick?.source ?? "manual", "name": pick?.name ?? clean, "sets": sets.arg, "reps": reps.arg, "max_kg": top.arg, "volume_kg": volume.arg,
                                "seconds": minutes.value.map { ($0 * 60).rounded() as Any } ?? NSNull(), "note": note]
        if pick == nil, let exercise { a["exercise_id"] = exercise }
        if core.perform("training.totals.save", a) != nil { close() }
    }
}

/// «Totali importati» nello Storico: quanti giorni, e il collegamento alla pagina. Senza dati non c'è.
struct TotalsNote: View {
    let days: [J]
    @EnvironmentObject private var nav: MacNavigator
    var body: some View {
        if !days.isEmpty {
            HStack(spacing: 10) {
                Text(verbatim: "\(L10n.s("Totali importati")): \(TotalText.days(Set(days.map { $0["date"].str }).count))").deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                Button("Apri") { nav.show(.trainTotals) }.buttonStyle(.deskLink).accessibilityLabel("Apri i totali importati")
            }
        }
    }
}
