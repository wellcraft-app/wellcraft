#if os(macOS) || !WC_STORE
import SwiftUI

// Tre cose di Salute che prima finivano in una nota: farmaci e integratori, «Su di te», composizione corporea. Comandi `health.medicines.*`,
// `health.about.*`, `health.composition.*`. Si registra e si mostra ciò che la persona ha scritto: niente dosi calcolate, interazioni, fasce, frecce
// o commenti. Senza dati i riquadri non ci sono: si comincia da «Aggiungi». «Da prendere oggi» è in MacDoses.swift.

/// I riquadri di Salute di adesso: quelli di sempre, più quelli per chi ha scritto qualcosa.
enum HealthRecords {
    static let widgets = [DeskWidget(top: "prendere", .small, .wide), DeskWidget("farmaci", .small, .wide), DeskWidget("dite", .small, .wide), DeskWidget("composizione", .small, .wide, start: .wide)]
    static let names = ["prendere": "Da prendere oggi", "farmaci": "Farmaci e integratori", "dite": "Su di te", "composizione": "Composizione corporea"]
    private static let commands = ["farmaci": "health.medicines.list", "dite": "health.about.list", "composizione": "health.composition.list"]
    @MainActor static func has(_ id: String, _ core: CoreStore) -> Bool { id == "prendere" ? Doses.exist(core) : commands[id].map { !core.get($0).array.isEmpty } ?? true }
    @MainActor static func now(_ core: CoreStore) -> [DeskWidget] { widgets.filter { has($0.id, core) } }
    /// Tutti i riquadri della pagina, nell'ordine di partenza: «Da prendere oggi» si usa più volte al giorno e sta in cima.
    @MainActor static func page(_ core: CoreStore) -> [DeskWidget] { let l = now(core); return l.filter(\.top) + MacHealthPage.widgets + l.filter { !$0.top } }
}

/// Una riga come la mostrano i riquadri e gli elenchi.
private struct RecordRow: Identifiable { let id: Int, title: String, note: String, side: String }

private struct RecordTile: View {
    let icon: String, title: String, add: String
    let cell: DeskCell
    let rows: [RecordRow], total: Int
    /// Che cosa dire quando le righe da mostrare non ci sono, pur avendo voci in archivio.
    var none = ""
    let run: () -> Void
    let list: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), wide = cell.inside > 560
        let n = (cell.span == .wide ? 5 : max(1, cell.rows(50, less: 30))) * (wide ? 2 : 1), some = Array(rows.prefix(n)), half = wide ? (some.count + 1) / 2 : some.count
        DeskTile(icon: icon, title: title, area: .health, action: (title: "Aggiungi", spoken: add, run: run)) {
            VStack(alignment: .leading, spacing: 0) {
                if some.isEmpty { Text(L10n.s(none)).deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
                HStack(alignment: .top, spacing: 30) { column(some.prefix(half), t); if wide, some.count > half { column(some.dropFirst(half), t) } }
                Spacer(minLength: 4)
                Button(total > some.count ? String(localized: "Mostra tutto (\(total))") : L10n.s("Apri l’elenco"), action: list).buttonStyle(.deskLink).accessibilityLabel(Text(verbatim: "\(L10n.s("Apri l’elenco")), \(L10n.s(title))"))
            }
        }
    }
    private func column(_ some: ArraySlice<RecordRow>, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(some.enumerated()), id: \.element.id) { i, r in
                if i > 0 { DeskLine() }
                Button(action: list) {
                    DeskPair {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: r.title).deskType(.body).deskName()
                            if !r.note.isEmpty { Text(verbatim: r.note).deskType(.note).foregroundStyle(t.sub).deskName() }
                        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    } second: { Text(verbatim: r.side).deskType(.note).foregroundStyle(t.sub).monospacedDigit() }.deskHeight(49).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(Text(verbatim: [r.title, r.note, r.side].filter { !$0.isEmpty }.joined(separator: ", ")))
            }
        }.frame(maxWidth: .infinity, alignment: .top)
    }
}

/// L'elenco completo: gruppi con un titolo, righe con «Modifica» ed «Elimina».
private struct RecordCard<Head: View>: View {
    struct Part: Identifiable { let id: String; let rows: [RecordRow] }
    let title: String, empty: String, first: String, command: String
    let parts: [Part]
    /// I giorni e gli orari segnati di una voce, dove ci sono.
    var history: ((Int) -> Void)?
    let edit: (Int) -> Void
    @ViewBuilder let head: Head
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HealthPanel(title: title) { Button("Aggiungi") { edit(0) } } content: {
            if parts.allSatisfy(\.rows.isEmpty) { DeskEmpty(text: empty, action: (title: first, run: { edit(0) })) } else {
                head
                ForEach(parts.filter { !$0.rows.isEmpty }) { p in
                    if !p.id.isEmpty { Text(L10n.kind(p.id)).deskType(.body, .semibold).foregroundStyle(t.sub).accessibilityAddTraits(.isHeader).padding(.top, 16).padding(.bottom, 2) }
                    ForEach(Array(p.rows.enumerated()), id: \.element.id) { i, r in
                        HealthLine(title: r.title, detail: r.note, first: i == 0) {
                            Text(verbatim: r.side).deskType(.body).foregroundStyle(t.sub).monospacedDigit().lineLimit(2).deskLead(130)
                        } trail: {
                            if let history { Button("Storico") { history(r.id) }.accessibilityLabel(Text("Storico, \(r.title)")) }
                            Button("Modifica") { edit(r.id) }.accessibilityLabel(Text("Modifica, \(r.title)"))
                            Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, command, ["id": r.id], name: r.title) { MacHealthAlerts.changed(core) } }.accessibilityLabel(Text("Elimina, \(r.title)"))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Farmaci e integratori

enum MedicineText {
    /// «una e mezza compresse · a colazione»: le parole della persona, una dopo l'altra.
    static func dose(_ m: J) -> String { [amount(m["dose"].str, m["unit"].str), m["taken"].str].filter { !$0.isEmpty }.joined(separator: " · ") }
    /// «mezza» + «compressa», ma anche «mezza compressa» scritto per intero: l'unità non si ripete.
    static func amount(_ dose: String, _ unit: String) -> String { dose.isEmpty ? unit : unit.isEmpty || dose.localizedCaseInsensitiveContains(unit) ? dose : "\(dose) \(unit)" }
    static func days(_ d: [Int]) -> String { d.sorted().map(day).joined(separator: ", ") }
    /// 1 lunedì … 7 domenica, per esteso nella lingua dell'app.
    static func day(_ n: Int) -> String { let f = DateFormatter(); f.locale = L10n.locale; return f.standaloneWeekdaySymbols[n % 7] }
    static func others(_ m: J) -> String {
        m["other_days"].array.map { o in
            let what = [o["dose"].str.isEmpty ? "" : amount(o["dose"].str, m["unit"].str), o["taken"].str].filter { !$0.isEmpty }.joined(separator: " · ")
            return "\(days(o["days"].array.compactMap(\.int))): \(what)"
        }.joined(separator: "; ")
    }
    static func period(_ m: J) -> String {
        let a = m["starts"].str, b = m["ends"].str
        if m["status"].str == "never" { return L10n.s("Mai iniziato") }
        if !a.isEmpty, !b.isEmpty { return String(localized: "Dal \(HealthFmt.short(a)) al \(HealthFmt.short(b))") }
        return !a.isEmpty ? String(localized: "Dal \(HealthFmt.short(a))") : !b.isEmpty ? String(localized: "Fino al \(HealthFmt.short(b))") : ""
    }
    static func bell(_ m: J) -> String {
        guard m["remind"].bool, m["active"].bool else { return "" }
        let days = m["remind_days"].array.compactMap(\.int), times = m["remind_times"].array.map(\.str).joined(separator: ", ")
        return String(localized: "Promemoria: \(times)") + (days.isEmpty || days.count == 7 ? "" : " (\(Self.days(days)))")
    }
}

struct HealthMedicinesTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let all = core.get("health.medicines.list", ["today": core.today]).array
        let rows = all.filter { $0["active"].bool }.map { m in RecordRow(id: m["id"].int ?? 0, title: m["name"].str, note: MedicineText.dose(m), side: m["starts"].str.isEmpty ? "" : String(localized: "Dal \(HealthFmt.short(m["starts"].str))")) }
        RecordTile(icon: "list", title: "Farmaci e integratori", add: "Aggiungi un farmaco o un integratore", cell: cell, rows: rows, total: all.count, none: "Niente in corso.", run: { ask(.medicine(0)) }, list: { list(.medicines, nil) })
    }
}

struct HealthMedicinesCard: View {
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let all = core.get("health.medicines.list", ["today": core.today]).array
        let rows = { (on: Bool) in all.filter { $0["active"].bool == on }.map { m in
            let from = m["prescriber"].str.isEmpty ? "" : String(localized: "Prescritto da \(m["prescriber"].str)")
            return RecordRow(id: m["id"].int ?? 0, title: m["name"].str, note: [L10n.s(m["kind"].str == "supplement" ? "Integratore" : "Farmaco"), MedicineText.dose(m), MedicineText.others(m), from, MedicineText.bell(m), m["note"].str].filter { !$0.isEmpty }.joined(separator: " · "), side: MedicineText.period(m))
        } }
        RecordCard(title: "Farmaci e integratori", empty: "Scrivi che cosa prendi, con le tue parole.", first: "Aggiungi il primo", command: "health.medicines.delete", parts: [.init(id: "In corso", rows: rows(true)), .init(id: "Conclusi", rows: rows(false))], history: { ask(.doses($0)) }, edit: { ask(.medicine($0)) }) {
            Text("WellCraft mostra ciò che hai scritto: non controlla dosi e interazioni. Per ogni dubbio chiedi al medico o al farmacista.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Un giorno diverso dagli altri, com'è nel modulo.
private struct OtherDay: Identifiable, Equatable { let id = UUID(); var day = 7, dose = "", taken = "" }

struct MedicineForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var kind = "medicine"
    @State private var name = ""
    @State private var dose = ""
    @State private var unit = ""
    @State private var taken = ""
    @State private var others: [OtherDay] = []
    @State private var hasStart = false
    @State private var start = Date()
    @State private var hasEnd = false
    @State private var end = Date()
    @State private var who = ""
    @State private var note = ""
    @State private var status = "current"
    @State private var remind = false
    @State private var times: [Date] = []
    @State private var days: Set<Int> = []
    @State private var show = false
    @State private var place = MedicineAlert.device
    @State private var off = false
    @State private var loaded = false
    @State private var unread = false

    private static func clock(_ d: Date) -> String { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
    private static func clock(_ s: String) -> Date { let p = s.split(separator: ":").compactMap { Int($0) }; return Calendar.current.date(bySettingHour: p.first ?? 8, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date() }
    private var ready: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !(hasStart && hasEnd && healthDay.string(from: end) < healthDay.string(from: start))
            && others.allSatisfy { !($0.dose + $0.taken).trimmingCharacters(in: .whitespaces).isEmpty }
            && timed
    }
    private var timed: Bool { !open || !remind || !times.isEmpty }
    /// Il promemoria vale solo per una voce in corso.
    private var open: Bool { status == "current" && !(hasEnd && healthDay.string(from: end) < core.today) }

    var body: some View {
        FormSheet(title: L10n.s(id == 0 ? "Nuovo farmaco o integratore" : "Modifica farmaco o integratore"), canSave: ready, unread: unread, save: save, cancel: close) {
            Picker("Tipo", selection: $kind) { Text("Farmaco").tag("medicine"); Text("Integratore").tag("supplement") }.deskRow("Tipo", menu: true)
            TextField("Nome", text: $name, prompt: Text("")).deskRow("Nome")
            TextField("Dose", text: $dose, prompt: Text("")).deskRow("Dose")
            TextField("Unità", text: $unit, prompt: Text("compresse, gocce, mg…")).deskRow("Unità")
            TextField("Quando", text: $taken, prompt: Text("per esempio: a colazione"), axis: .vertical).lineLimit(1...3).deskRow("Quando", multiline: true)
            ForEach($others) { $o in other($o) }
            Button("Aggiungi un giorno diverso") { others.append(OtherDay()) }.buttonStyle(.deskLink)
            Toggle("Ha una data di inizio", isOn: $hasStart).deskType(.body)
            if hasStart { DatePicker("Dal", selection: $start, displayedComponents: .date).deskRow("Dal") }
            Toggle("Ha una data di fine", isOn: $hasEnd).deskType(.body)
            if hasEnd { DatePicker("Al", selection: $end, in: (hasStart ? start : .distantPast)..., displayedComponents: .date).deskRow("Al") }
            TextField("Prescritto da", text: $who, prompt: Text("")).deskRow("Prescritto da")
            Picker("Stato", selection: $status) { Text("In corso").tag("current"); Text("Concluso").tag("ended"); Text("Prescritto, mai iniziato").tag("never") }.deskRow("Stato", menu: true)
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...4).deskRow("Nota", multiline: true)
            if open { schedule; reminder }
        }
        .onAppear(perform: load).task { off = await MacHealthAlerts.denied() }
        .deskDraft([kind, name, dose, unit, taken, others.map { "\($0.day)\($0.dose)\($0.taken)" }.joined(), "\(hasStart)\(hasEnd)", healthDay.string(from: start), healthDay.string(from: end), who, note, status, "\(remind)\(show)\(place)", times.map(Self.clock).joined(), "\(days.sorted())"])
    }
    private func other(_ o: Binding<OtherDay>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Giorno", selection: o.day) { ForEach(1...7, id: \.self) { Text(verbatim: MedicineText.day($0).capitalizedFirst).tag($0) } }.deskRow("Giorno", menu: true)
            TextField("Dose in quel giorno", text: o.dose, prompt: Text("")).deskRow("Dose in quel giorno")
            TextField("Quando in quel giorno", text: o.taken, prompt: Text("")).deskRow("Quando in quel giorno")
            Button("Togli questo giorno") { others.removeAll { $0.id == o.wrappedValue.id } }.buttonStyle(.deskLink)
        }.padding(.leading, 14).overlay(alignment: .leading) { Rectangle().fill(DeskSub()).opacity(0.3).frame(width: 2) }
    }
    private func written(_ i: Int) -> String { i < times.count ? Self.clock(times[i]) : "" }
    /// Orari e giorni valgono anche senza promemoria: sono quelli di «Da prendere oggi».
    @ViewBuilder private var schedule: some View {
        ForEach(times.indices, id: \.self) { i in
            HStack(spacing: 10) {
                // L'orario tolto può essere ancora a schermo per un istante.
                DatePicker("Orario", selection: Binding(get: { i < times.count ? times[i] : Date() }, set: { if i < times.count { times[i] = $0 } }), displayedComponents: .hourAndMinute).labelsHidden()
                Button("Togli") { if i < times.count { times.remove(at: i) } }.buttonStyle(.deskLink).accessibilityLabel(Text("Togli l’orario \(written(i))"))
            }.deskRow(i == 0 ? "Orari" : "", named: false)
        }
        if times.count < 8 { Button("Aggiungi un orario") { times.append(Self.clock(times.isEmpty ? "08:00" : "20:00")) }.buttonStyle(.deskLink) }
        VStack(alignment: .leading, spacing: 6) {
            if times.isEmpty { Text("Senza un orario la segni quando vuoi, anche più volte al giorno.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            Text("Nessun giorno scelto vuol dire ogni giorno.").deskType(.note).foregroundStyle(DeskSub())
            LibFlow(spacing: 8) {
                ForEach(1...7, id: \.self) { d in
                    Toggle(isOn: Binding(get: { days.contains(d) }, set: { if $0 { days.insert(d) } else { days.remove(d) } })) { Text(verbatim: String(MedicineText.day(d).prefix(3)).capitalizedFirst) }
                        .toggleStyle(.button).frame(minHeight: DeskTouch.least).accessibilityLabel(Text(verbatim: MedicineText.day(d)))
                }
            }
        }
    }
    @ViewBuilder private var reminder: some View {
        Toggle("Promemoria", isOn: $remind.animation(CraftMotion.animation(.content))).deskType(.body)
            // Il promemoria ha bisogno di un orario: se non ce n'è uno si parte dalle otto, e si vede.
            .onChange(of: remind) { _, on in if on, times.isEmpty { times = [Self.clock("08:00")] } }
        if remind {
            if times.isEmpty { Text("Per il promemoria serve almeno un orario.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            Picker("Dove suona", selection: $place) { Text("Solo su iPhone").tag("phone"); Text("Solo sul Mac").tag("mac"); Text("Su tutti e due").tag("both") }.deskRow("Dove suona", menu: true)
            Toggle("Mostra il nome nella notifica", isOn: $show).deskType(.body)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: said).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                if let q = quiet { Text(verbatim: q).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
                if off, place == "both" || place == MedicineAlert.device {
                    #if os(iOS)
                    Text("Le notifiche di WellCraft sono spente su questo telefono: l’avviso non può arrivare.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                    #else
                    Text("Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                    #endif
                    Button("Apri le impostazioni") { HealthReminders.openSettings() }.buttonStyle(.deskLink)
                }
                if !core.prefs.bool("reminders.enabled", true) { Text("I promemoria sono spenti in Impostazioni: questo non suona finché non li riaccendi.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
    private var said: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return show && !n.isEmpty ? String(localized: "La notifica dirà: «\(n)». La può leggere chi vede il tuo schermo.") : String(localized: "La notifica dirà solo l’ora: «\(MedicineAlert.title([times.first.map(Self.clock) ?? "08:00"]))». Niente nome né dose.")
    }
    private var quiet: String? {
        let from = core.prefs.str("reminders.quiet_from", "22:00"), to = core.prefs.str("reminders.quiet_to", "08:00")
        let moved = times.map(Self.clock).filter { t in let r = MoreReminders.shiftOutOfQuiet(t, from: from, to: to); return String(format: "%02d:%02d", r.0 ?? 0, r.1 ?? 0) != t }
        return moved.isEmpty ? nil : String(localized: "\(moved.joined(separator: ", ")) è nelle ore di silenzio: arriva alle \(to).")
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        start = healthDay.date(from: core.today) ?? Date(); end = start
        guard id != 0 else { return }
        guard let m = core.opened("health.medicines.get", ["id": id, "today": core.today]) else { unread = true; return }
        kind = m["kind"].str; name = m["name"].str; dose = m["dose"].str; unit = m["unit"].str; taken = m["taken"].str; who = m["prescriber"].str; note = m["note"].str; status = m["status"].str
        // Più giorni con la stessa dose: nel modulo una riga per giorno.
        others = m["other_days"].array.flatMap { o in o["days"].array.compactMap(\.int).map { OtherDay(day: $0, dose: o["dose"].str, taken: o["taken"].str) } }
        if let d = healthDay.date(from: m["starts"].str) { hasStart = true; start = d }
        if let d = healthDay.date(from: m["ends"].str) { hasEnd = true; end = d }
        remind = m["remind"].bool; show = m["remind_name"].bool; days = Set(m["remind_days"].array.compactMap(\.int))
        if remind { place = m["remind_on"].str }
        times = m["remind_times"].array.map { Self.clock($0.str) }
    }
    private func save() {
        let on = remind && open
        var a: [String: Any] = ["today": core.today, "kind": kind, "name": name, "dose": dose, "unit": unit, "taken": taken, "prescriber": who, "note": note, "status": status,
                                "starts": hasStart ? healthDay.string(from: start) : "", "ends": hasEnd ? healthDay.string(from: end) : "",
                                "other_days": others.map { ["days": [$0.day], "dose": $0.dose, "taken": $0.taken] as [String: Any] }, "remind": on]
        if open { a["remind_times"] = times.map(Self.clock); a["remind_days"] = days.sorted() }
        if on { a["remind_name"] = show; a["remind_on"] = place }
        if id != 0 { a["id"] = id }
        if core.perform("health.medicines.save", a) != nil { MacHealthAlerts.changed(core, ask: on && (place == "both" || place == MedicineAlert.device)); close() }
    }
}

// MARK: - Su di te

enum AboutText {
    static let kinds: [(id: String, one: String, many: String)] = [("allergy", "Allergia", "Allergie"), ("intolerance", "Intolleranza", "Intolleranze"), ("condition", "Condizione", "Condizioni"), ("surgery", "Intervento o ricovero", "Interventi e ricoveri"),
                                                                   ("family", "Familiarità", "Familiarità"), ("donation", "Donazione", "Donazioni"), ("other", "Altro", "Altro")]
    /// «2019», «Marzo 2019» o il giorno intero, come l'ha scritta la persona.
    static func date(_ s: String) -> String { s.count == 4 ? s : s.count == 7 ? HealthFmt.monthYear("\(s)-01") : HealthFmt.short(s) }
}

struct HealthAboutTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let all = core.get("health.about.list").array
        let rows = all.map { x in RecordRow(id: x["id"].int ?? 0, title: x["text"].str, note: L10n.kind(AboutText.kinds.first { $0.id == x["kind"].str }?.one ?? "Altro"), side: x["date"].str.isEmpty ? "" : AboutText.date(x["date"].str)) }
        RecordTile(icon: "person", title: "Su di te", add: "Aggiungi una voce su di te", cell: cell, rows: rows, total: all.count, run: { ask(.about(0)) }, list: { list(.about, nil) })
    }
}

struct HealthAboutCard: View {
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        let all = core.get("health.about.list").array
        let parts = AboutText.kinds.map { k in
            RecordCard<EmptyView>.Part(id: k.many, rows: all.filter { $0["kind"].str == k.id }.map { x in RecordRow(id: x["id"].int ?? 0, title: x["text"].str, note: [x["note"].str, x["document_title"].str].filter { !$0.isEmpty }.joined(separator: " · "), side: x["date"].str.isEmpty ? "" : AboutText.date(x["date"].str)) })
        }
        RecordCard(title: "Su di te", empty: "Allergie, intolleranze, interventi, familiarità: ciò che vuoi ritrovare in un posto solo.", first: "Aggiungi la prima voce", command: "health.about.delete", parts: parts, edit: { ask(.about($0)) }) { EmptyView() }
    }
}

struct AboutForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var kind = "allergy"
    @State private var text = ""
    @State private var how = "none"
    @State private var date = Date()
    @State private var note = ""
    @State private var document = 0
    @State private var loaded = false
    @State private var unread = false
    var body: some View {
        let docs = core.get("health.documents.list").array
        FormSheet(title: L10n.s(id == 0 ? "Nuova voce su di te" : "Modifica voce"), canSave: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, unread: unread, save: save, cancel: close) {
            Picker("Tipo", selection: $kind) { ForEach(AboutText.kinds, id: \.id) { Text(L10n.kind($0.one)).tag($0.id) } }.deskRow("Tipo", menu: true)
            if kind == "family" { Text("Scrivi solo ciò che serve a te, senza nomi di altre persone.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            TextField("Che cosa", text: $text, prompt: Text(""), axis: .vertical).lineLimit(1...4).deskRow("Che cosa", multiline: true)
            Picker("Data", selection: $how) { Text("Nessuna").tag("none"); Text("Solo l’anno").tag("year"); Text("Mese e anno").tag("month"); Text("Giorno preciso").tag("day") }.deskRow("Data", menu: true)
            if how == "day" { DatePicker("Giorno", selection: $date, displayedComponents: .date).deskRow("Giorno") }
            if how == "month" { Picker("Mese", selection: part(.month)) { ForEach(1...12, id: \.self) { Text(verbatim: Self.month($0)).tag($0) } }.deskRow("Mese", menu: true) }
            if how == "month" || how == "year" { Picker("Anno", selection: part(.year)) { ForEach(Array(1920...year()).reversed(), id: \.self) { Text(verbatim: "\($0)").tag($0) } }.deskRow("Anno", menu: true) }
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(2...4).deskRow("Nota", multiline: true)
            if !docs.isEmpty { Picker("Documento", selection: $document) { Text("Nessuno").tag(0); ForEach(docs) { Text(verbatim: $0["title"].str).tag($0["id"].int ?? 0) } }.deskRow("Documento", menu: true) }
        }.onAppear(perform: load).deskDraft([kind, text, how, healthDay.string(from: date), note, "\(document)"])
    }
    private static func month(_ n: Int) -> String { let f = DateFormatter(); f.locale = L10n.locale; return f.standaloneMonthSymbols[n - 1].capitalizedFirst }
    /// L'anno più alto fra cui scegliere: questo, o quello già scritto se è dopo.
    private func year() -> Int { max(Int(core.today.prefix(4)) ?? 2026, Calendar.current.component(.year, from: date)) }
    /// Mese o anno della data, senza portarsi dietro un giorno che in quel mese non c'è.
    private func part(_ c: Calendar.Component) -> Binding<Int> {
        Binding(get: { Calendar.current.component(c, from: date) }, set: { v in
            var d = Calendar.current.dateComponents([.year, .month], from: date); d.day = 1
            if c == .year { d.year = v } else { d.month = v }
            date = Calendar.current.date(from: d) ?? date
        })
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        date = healthDay.date(from: core.today) ?? Date()
        guard id != 0 else { return }
        guard let x = core.opened("health.about.list", id: id) else { unread = true; return }
        kind = x["kind"].str; text = x["text"].str; note = x["note"].str; document = x["document_id"].int ?? 0
        let d = x["date"].str
        how = d.isEmpty ? "none" : d.count == 4 ? "year" : d.count == 7 ? "month" : "day"
        date = healthDay.date(from: d.count == 4 ? "\(d)-01-01" : d.count == 7 ? "\(d)-01" : d) ?? date
    }
    private func save() {
        let full = healthDay.string(from: date)
        var a: [String: Any] = ["kind": kind, "text": text, "note": note, "date": how == "none" ? "" : how == "year" ? String(full.prefix(4)) : how == "month" ? String(full.prefix(7)) : full, "document_id": document == 0 ? NSNull() : document as Any]
        if id != 0 { a["id"] = id }
        if core.perform("health.about.save", a) != nil { close() }
    }
}

// MARK: - Composizione corporea

struct BodyValue: Identifiable {
    let id: String, label: String, unit: String, max: Double
    static let all: [BodyValue] = [
        .init(id: "weight_kg", label: "Peso", unit: "kg", max: 700), .init(id: "fat_pct", label: "Massa grassa", unit: "%", max: 100), .init(id: "fat_kg", label: "Massa grassa", unit: "kg", max: 500),
        .init(id: "lean_kg", label: "Massa magra", unit: "kg", max: 500), .init(id: "lean_pct", label: "Massa magra", unit: "%", max: 100), .init(id: "muscle_kg", label: "Massa muscolare", unit: "kg", max: 500),
        .init(id: "water_l", label: "Acqua corporea", unit: "L", max: 500), .init(id: "water_pct", label: "Acqua corporea", unit: "%", max: 100), .init(id: "phase_deg", label: "Angolo di fase", unit: "°", max: 90),
        .init(id: "cell_kg", label: "Massa cellulare", unit: "kg", max: 500), .init(id: "cell_pct", label: "Massa cellulare", unit: "%", max: 100), .init(id: "bone_kg", label: "Massa ossea", unit: "kg", max: 100),
        .init(id: "bmr_kcal", label: "Metabolismo basale", unit: "kcal", max: 20000)]
    static func of(_ id: String) -> BodyValue { all.first { $0.id == id } ?? .init(id: id, label: id, unit: "", max: .infinity) }
    func written(_ v: Double?) -> String { v.map { "\(MacFmt.number($0, 2)) \(unit)" } ?? "—" }
    /// «Massa grassa (kg)»: due voci hanno lo stesso nome e unità diverse.
    var full: String { "\(L10n.s(label)) (\(unit))" }
    static func filled(_ r: J) -> [BodyValue] { all.filter { r[$0.id].double != nil } }
    static func line(_ r: J) -> String { filled(r).map { "\(L10n.s($0.label)) \($0.written(r[$0.id].double))" }.joined(separator: " · ") }
}

struct HealthCompositionTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), last = core.get("health.composition.list").array.first ?? J(nil), wide = cell.inside > 560
        let values = BodyValue.filled(last), shown = Array(values.prefix(cell.span == .wide ? 13 : max(1, cell.rows(30, less: 52))))
        DeskTile(icon: "body", title: "Composizione corporea", area: .health, action: (title: "Aggiungi", spoken: "Aggiungi una rilevazione", run: { ask(.reading(0)) })) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: [HealthFmt.short(last["date"].str), last["method"].str].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(t.sub).deskName()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 30, alignment: .leading), count: wide ? 2 : 1), alignment: .leading, spacing: 0) {
                    ForEach(shown) { v in
                        DeskPair { Text(L10n.s(v.label)).deskType(.body).frame(maxWidth: .infinity, alignment: .leading) } second: { Text(verbatim: v.written(last[v.id].double)).deskType(.body, .semibold).monospacedDigit() }
                            .deskHeight(30).accessibilityElement(children: .combine)
                    }
                }
                Spacer(minLength: 0)
                Button("Rilevazioni e grafici") { list(.composition, nil) }.buttonStyle(.deskLink)
            }
        }
    }
}

struct HealthCompositionCard: View {
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var charts = false
    var body: some View {
        let all = core.get("health.composition.list").array
        let rows = all.map { r in RecordRow(id: r["id"].int ?? 0, title: r["method"].str.isEmpty ? L10n.s("Rilevazione") : r["method"].str, note: [BodyValue.line(r), r["note"].str].filter { !$0.isEmpty }.joined(separator: "\n"), side: HealthFmt.short(r["date"].str)) }
        RecordCard(title: "Composizione corporea", empty: "Scrivi i valori come li dà l’apparecchio o il referto.", first: "Aggiungi la prima rilevazione", command: "health.composition.delete", parts: [.init(id: charts ? "Rilevazioni" : "", rows: rows)], edit: { ask(.reading($0)) }) {
            if all.count > 1 {
                DeskSegment(selection: $charts.animation(CraftMotion.animation(.content)), options: [(false, "Elenco"), (true, "Grafici")]).accessibilityLabel("Come vedere le rilevazioni").padding(.bottom, 10)
                if charts { BodyCharts().transition(.opacity) }
            }
        }
    }
}

/// Un grafico per valore e, dentro lo stesso valore, uno per metodo: due apparecchi diversi non fanno una linea sola.
struct BodyCharts: View {
    var tint: CraftArea = .health
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("health.composition.series").array.flatMap { s in s["methods"].array.filter { $0["points"].array.count > 1 }.map { (v: BodyValue.of(s["key"].str), m: $0) } }
        VStack(alignment: .leading, spacing: 14) {
            if all.isEmpty { Text("Per un grafico servono almeno due rilevazioni con lo stesso metodo.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DeskTouch.least > 0 ? 260 : 340), spacing: 28, alignment: .top)], alignment: .leading, spacing: 24) {
                ForEach(Array(all.enumerated()), id: \.offset) { _, x in
                    let points = DeskChart.points(x.m["points"].array, date: { $0["date"].str }, value: "value")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: x.v.full).deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
                        Text(verbatim: x.m["method"].str.isEmpty ? L10n.s("Metodo non indicato") : x.m["method"].str).deskType(.note).foregroundStyle(t.sub)
                        DeskChart(points: points, name: L10n.s(x.v.label), unit: x.v.unit, tint: t.accent(tint), digits: 2, scale: LabAxis.domain(points.map(\.value))).frame(height: 170)
                    }
                }
            }
        }
    }
}

/// Nelle misure di Allenamento: l'ultima rilevazione e i grafici, solo se Salute è accesa e c'è qualcosa. Si scrive da Salute.
struct BodyFromHealth: View {
    @EnvironmentObject private var core: CoreStore
    @State private var charts = false
    var body: some View {
        let all = core.prefs.bool("areas.health", true) ? core.get("health.composition.list").array : []
        if let last = all.first {
            MacCard(title: "Composizione corporea", area: .training) {
                Text(verbatim: [HealthFmt.short(last["date"].str), last["method"].str].filter { !$0.isEmpty }.joined(separator: " · ")).deskType(.note).foregroundStyle(DeskSub())
                Text(verbatim: BodyValue.line(last)).deskType(.body).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                if all.count > 1 {
                    Button(charts ? "Nascondi i grafici" : "Mostra i grafici") { withAnimation(CraftMotion.animation(.content)) { charts.toggle() } }.buttonStyle(.deskLink)
                    if charts { BodyCharts(tint: .training) }
                }
                Text("Si aggiunge e si corregge in Salute.").deskType(.note).foregroundStyle(DeskSub())
            }
        }
    }
}

struct ReadingForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var date = Date()
    @State private var method = ""
    @State private var values: [String: String] = [:]
    @State private var note = ""
    @State private var was = J(nil)
    @State private var loaded = false
    @State private var unread = false
    private func number(_ v: BodyValue) -> Double? { Fmt.read(values[v.id] ?? "", was: was[v.id].double, digits: 3).flatMap { $0.isFinite && $0 > 0 && $0 <= v.max ? $0 : nil } }
    private func blank(_ v: BodyValue) -> Bool { (values[v.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    private var ready: Bool { BodyValue.all.contains { !blank($0) } && BodyValue.all.allSatisfy { blank($0) || number($0) != nil } }
    var body: some View {
        FormSheet(title: L10n.s(id == 0 ? "Nuova rilevazione" : "Modifica rilevazione"), canSave: ready, unread: unread, save: save, cancel: close) {
            DatePicker("Data", selection: $date, in: ...Date(), displayedComponents: .date).deskRow("Data")
            TextField("Metodo o apparecchio", text: $method, prompt: Text("")).deskRow("Metodo o apparecchio")
            Text("Scrivi solo i valori che hai. Il peso e la percentuale di massa grassa finiscono anche fra le tue misure.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            ForEach(BodyValue.all) { v in
                HStack(spacing: 8) {
                    TextField(v.full, text: Binding(get: { values[v.id] ?? "" }, set: { values[v.id] = $0 }), prompt: Text("")).accessibilityLabel(Text(verbatim: v.full)).multilineTextAlignment(.trailing).deskWidth(DeskTouch.least > 0 ? 84 : 110).deskDigits()
                    Text(verbatim: v.unit).deskType(.body).foregroundStyle(DeskSub()).deskWidth(52)
                }.deskRow(v.label, named: false)
            }
            TextField("Nota", text: $note, prompt: Text(""), axis: .vertical).lineLimit(1...4).deskRow("Nota", multiline: true)
        }.onAppear(perform: load).deskDraft([healthDay.string(from: date), method, note] + BodyValue.all.map { values[$0.id] ?? "" })
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        date = min(healthDay.date(from: core.today) ?? Date(), Date())
        guard id != 0 else { return }
        guard let r = core.opened("health.composition.list", id: id) else { unread = true; return }
        was = r; method = r["method"].str; note = r["note"].str; date = healthDay.date(from: r["date"].str) ?? date
        for v in BodyValue.all { if let x = r[v.id].double { values[v.id] = Fmt.typed(x, digits: 3) } }
    }
    private func save() {
        guard ready else { return }
        var a: [String: Any] = ["date": healthDay.string(from: date), "method": method, "note": note]
        for v in BodyValue.all {
            // Ciò che non è cambiato non si riscrive: resta com'era, con tutte le cifre.
            let now = number(v)
            if id == 0 ? now != nil : now != was[v.id].double { a[v.id] = now.map { $0 as Any } ?? NSNull() }
        }
        if id != 0 { a["id"] = id }
        if core.perform("health.composition.save", a) != nil { close() }
    }
}
#endif
