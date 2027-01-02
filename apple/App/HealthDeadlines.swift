#if os(macOS) || !WC_STORE
import SwiftUI

// Scadenze: controlli, vaccini, rinnovi, con promemoria locale.

private let healthRepeatOptions: [(String, Int?)] = [("Non si ripete", nil), ("Ogni 6 mesi", 6), ("Ogni anno", 12), ("Ogni 2 anni", 24), ("Ogni 5 anni", 60)]
private let healthLeadOptions: [(String, Int?)] = [("Nessun avviso", nil), ("Il giorno prima", 1), ("Una settimana prima", 7), ("Due settimane prima", 14), ("Un mese prima", 30)]

// MARK: - s7 Scadenze

struct HealthDeadlinesScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var remindersOn = true
    @State private var asked = 0
    @State private var failed: HealthFailed?

    var body: some View {
        let agenda = core.get("health.agenda", ["now": HealthFmt.nowISO(core)]).array
        let done = core.get("health.deadlines.list").array.filter { !$0["done_at"].isNull }
        HealthPage(title: "Scadenze", trailingIcon: "plus", trailingAction: { router.show("s7a") }) {
            if let failed { HealthRetry(failed: failed) }
            if agenda.isEmpty && done.isEmpty {
                HealthEmptyCard(title: "Nessuna scadenza", text: "Segna controlli, vaccini e rinnovi: ti avvisiamo con una notifica sul telefono.", icon: "bell") {
                    HealthCTA(title: "Aggiungi una scadenza", icon: "plus", top: 18) { router.show("s7a") }
                }
            } else {
                if !agenda.isEmpty {
                    HealthCard {
                        HealthRows { ForEach(agenda, id: \.rowKey) { row($0) } }
                    }
                }
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "bell", title: "Promemoria", sub: "Notifiche sul telefono",
                                  trailing: .view(AnyView(HealthSwitch(isOn: Binding(get: { remindersOn }, set: { setReminders($0) }), label: "Promemoria")))) { setReminders(!remindersOn) }
                    }
                }
                if remindersOn { HealthAlertsOff(again: asked) }
                if !done.isEmpty {
                    HealthCard {
                        VStack(spacing: 0) {
                            HealthCardHead(title: "Fatte", count: "\(done.count)")
                            HealthRows {
                                ForEach(done) { d in
                                    HealthRow(icon: "check", title: d["title"].str, sub: String(localized: "Fatta il \(HealthFmt.long(d["done_at"].string))"), trailing: .chevron) { router.show("s7a:\(d["id"].int ?? 0)") }
                                        .rowSwipe(delete: { remove("health.deadlines.delete", d) })
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { remindersOn = core.get("settings.get", ["key": "reminders.deadlines"])["value"].string != "false" }
    }

    @ViewBuilder private func row(_ it: J) -> some View {
        let id = it["id"].int ?? 0
        if it["type"].str == "appointment" {
            HealthRow(icon: HealthKinds.appointmentIcon(kind: it["kind"].string, title: it["title"].str), title: it["title"].str,
                      sub: "\(HealthFmt.dayMonthTime(it["when"].string))" + (it["place"].str.isEmpty ? "" : " · \(it["place"].str)"), trailing: .chevron) { router.show("s4b:\(id)") }
                .rowSwipe(delete: { remove("health.appointments.delete", it) })
        } else {
            let none = it["when"].str.isEmpty
            let lead = HealthFmt.lead(days: it["remind_days"].int).map { String(localized: "avviso \($0)") }
            let rel = none || it["precision"].str == "month" ? nil : HealthFmt.relative(it["when"].string, today: core.today)
            let when = none ? L10n.s("Nessuna data") : (it["precision"].str == "month" ? HealthFmt.monthYear(it["when"].string) : HealthFmt.long(it["when"].string) + (rel.map { " (\($0))" } ?? ""))
            let extra = it["note"].str.isEmpty ? lead : it["note"].str.lowercased()
            HealthRow(icon: HealthKinds.deadlineIcon(kind: it["kind"].str, title: it["title"].str), title: it["title"].str,
                      sub: [when, none ? nil : extra].compactMap { $0 }.joined(separator: " · "),
                      trailing: none ? .value("Aggiungi data") : .chevron) { router.show("s7a:\(id)") }
                .contextMenu {
                    Button("Segna come fatta") { markDone(id) }
                    Button("Elimina", role: .destructive) { remove("health.deadlines.delete", it) }
                }
                .rowSwipe(delete: { remove("health.deadlines.delete", it) }, other: { markDone(id) }, otherLabel: "Segna fatta")
        }
    }

    private func remove(_ cmd: String, _ it: J) {
        if UndoCenter.shared.remove(core, cmd, ["id": it["id"].int ?? 0], name: it["title"].str) { Task { await HealthReminders.sync(core) } }
    }
    private func markDone(_ id: Int) {
        if let m = core.healthTry("health.deadlines.done", ["id": id, "date": core.today]) {
            failed = HealthFailed(message: String(localized: "Non ho segnato la scadenza come fatta. \(m)")) { markDone(id) }
        } else {
            failed = nil
            Task { await HealthReminders.sync(core) }
        }
    }

    private func setReminders(_ on: Bool) {
        remindersOn = on
        core.perform("settings.set", ["key": "reminders.deadlines", "value": on ? "true" : "false"])
        Task {
            if on { _ = await HealthReminders.requestIfNeeded(); asked += 1 }
            await HealthReminders.sync(core)
        }
    }
}

// MARK: - s7a Scadenza (nuova e modifica)

struct HealthDeadlineFormScreen: View {
    let routeID: String
    let deadlineID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var loaded = false
    @State private var unread = false
    @State private var title = ""
    @State private var kind = "Controllo"
    @State private var hasDate = true
    @State private var monthOnly = false
    @State private var date = Date()
    @State private var repeatMonths: Int?
    @State private var lead: Int? = 14
    @State private var note = ""
    @State private var doneAt: String?
    /// Data e avviso com'erano all'apertura.
    @State private var was: (String, Int)?
    /// Chi ha scritto la scadenza, se è stata la tua IA (vedi AIMark.swift).
    @State private var writtenBy: String?
    @State private var error: String?
    @State private var failed: HealthFailed?

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        HealthSheetHost(routeID, parent: { HealthDeadlinesScreen() }) {
            HealthSheetBody(title: deadlineID == nil ? L10n.s("Nuova scadenza") : L10n.s("Scadenza"), onClose: { healthClose(router) }) {
                HealthCard {
                    HealthRows {
                        HealthField(label: "Titolo") { HealthTextValue(placeholder: "Controllo dentista", text: $title) }
                        HealthField(label: "Tipo") {
                            Menu { ForEach(HealthKinds.deadlineKinds, id: \.self) { k in Button(L10n.kind(k)) { kind = k } } } label: { Text(L10n.kind(kind)).foregroundStyle(p.ink) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        }
                        HealthField(label: "Con una data") { HealthSwitch(isOn: $hasDate, label: "Con una data") }
                        if hasDate {
                            HealthField(label: monthOnly ? L10n.s("Mese") : L10n.s("Data")) {
                                HealthDateValue(date: $date, display: monthOnly ? HealthFmt.monthYear(HealthFmt.day(date)) : HealthFmt.long(HealthFmt.day(date)))
                            }
                            HealthField(label: "Solo mese e anno") { HealthSwitch(isOn: $monthOnly, label: "Solo mese e anno") }
                            HealthField(label: "Ripetizione") { menu(healthRepeatOptions, $repeatMonths) { String(localized: "Ogni \($0) mesi") } }
                            HealthField(label: "Promemoria") { menu(healthLeadOptions, $lead) { String(localized: "\($0) giorni prima") } }
                        }
                        HealthField(label: "Nota") { HealthTextValue(placeholder: "Facoltativa", text: $note) }
                    }
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                if unread { Text(verbatim: CoreStore.unread).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
                HealthCTA(title: "Salva scadenza", enabled: !unread && !title.trimmingCharacters(in: .whitespaces).isEmpty, top: 2) { save() }
                if let id = deadlineID {
                    if doneAt == nil {
                        HealthCTA(title: "Segna come fatta", icon: "check", kind: .alt, top: 0) { mark(id, done: true) }
                    } else {
                        HealthCTA(title: "Riapri", kind: .alt, top: 0) { mark(id, done: false) }
                    }
                    if let failed { HealthRetry(failed: failed) }
                    HealthCTA(title: "Elimina scadenza", kind: .danger, top: 0) { remove(id) }
                }
                if core.get("health.ai.list", ["all": true]).array.contains(where: { $0["tbl"].str == "deadlines" && $0["row_id"].int == deadlineID }) {
                    AIHealthMark(tbl: "deadlines", id: deadlineID)
                } else { AIWrittenMark(by: writtenBy) }
                if !hasDate { HealthFoot(text: "Senza data non c'è avviso: puoi aggiungerla dopo.") }
                else if let lead {
                    let mute = MoreReminders.mute(deadline: date, days: lead, now: Date(), prefs: core.prefs), fresh = deadlineID == nil || was?.0 != HealthFmt.day(date) || was?.1 != lead
                    HealthAlertsOff(mute: fresh ? mute : nil)
                    if mute == nil { HealthFoot(text: "Ti avvisiamo con una notifica sul telefono, alle 9:00.") }
                }
            }
        }.onAppear { load() }.leaveAsks([title, kind, note, "\(date)\(hasDate)\(monthOnly)", "\(repeatMonths ?? 0)|\(lead ?? 0)"])
    }
    private func remove(_ id: Int) {
        guard UndoCenter.shared.remove(core, "health.deadlines.delete", ["id": id], name: title) else { return }
        Task { await HealthReminders.sync(core) }
        healthClose(router)
    }

    /// `other`: un valore scritto altrove che non è fra le scelte si legge com'è, non come la prima voce.
    private func menu(_ options: [(String, Int?)], _ sel: Binding<Int?>, other: (Int) -> String) -> some View {
        Menu {
            ForEach(options, id: \.0) { o in Button(L10n.s(o.0)) { sel.wrappedValue = o.1 } }
        } label: {
            Text(options.first { $0.1 == sel.wrappedValue }.map { L10n.s($0.0) } ?? other(sel.wrappedValue ?? 0)).foregroundStyle(HealthPalette(dark: scheme == .dark).ink).frame(minHeight: 44).contentShape(Rectangle())
        }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = deadlineID {
            guard let d = core.opened("health.deadlines.list", id: id) else { unread = true; return }
            title = d["title"].str; kind = d["kind"].str; note = d["note"].str; doneAt = d["done_at"].string; writtenBy = d["written_by"].string
            hasDate = !d["due"].str.isEmpty; monthOnly = d["precision"].str == "month"
            date = HealthFmt.date(d["due"].string) ?? (HealthFmt.date(core.today) ?? Date())
            repeatMonths = d["repeat_months"].int; lead = d["remind_days"].int; was = (HealthFmt.day(date), lead ?? 0)
        } else {
            date = Calendar.current.date(byAdding: .month, value: 1, to: HealthFmt.date(core.today) ?? Date()) ?? Date()
        }
    }

    private func mark(_ id: Int, done: Bool) {
        if let m = core.healthTry(done ? "health.deadlines.done" : "health.deadlines.reopen", done ? ["id": id, "date": core.today] : ["id": id]) {
            failed = HealthFailed(message: (done ? L10n.s("Non ho segnato la scadenza come fatta. ") : L10n.s("Non ho riaperto la scadenza. ")) + m) { mark(id, done: done) }
        } else {
            failed = nil
            Task { await HealthReminders.sync(core) }
            healthClose(router)
        }
    }

    private func save() {
        var args: [String: Any] = ["title": title, "kind": kind, "note": note, "due": hasDate ? HealthFmt.day(date) : ""]
        if hasDate {
            if let r = repeatMonths { args["repeat_months"] = r }
            if let l = lead { args["remind_days"] = l }
            if monthOnly { args["precision"] = "month" }
        }
        if let id = deadlineID { args["id"] = id }
        do {
            try core.run("health.deadlines.save", args)
            Task { if lead != nil && hasDate { _ = await HealthReminders.requestIfNeeded() }; await HealthReminders.sync(core) }
            healthClose(router)
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }
}
#endif
