#if os(macOS) || !WC_STORE
import SwiftUI
import PDFKit
import UserNotifications

// Appuntamenti, preparazione della visita, promemoria con notifica locale, riepilogo PDF.

/// Appuntamento di riferimento quando una rotta non indica un id: il prossimo, altrimenti l'ultimo.
@MainActor func healthDefaultAppointmentID(_ core: CoreStore) -> Int? {
    let future = core.get("health.appointments.list", ["when": "future", "now": HealthFmt.nowISO(core)]).array
    if let a = future.first { return a["id"].int }
    return core.get("health.appointments.list", ["when": "past", "now": HealthFmt.nowISO(core)]).array.first?["id"].int
}

// MARK: - s4 Appuntamenti

struct HealthAppointmentsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let now = HealthFmt.nowISO(core)
        let future = core.get("health.appointments.list", ["when": "future", "now": now]).array
        let past = core.get("health.appointments.list", ["when": "past", "now": now]).array
        let next = future.first
        HealthPage(title: "Appuntamenti", trailingIcon: "plus", trailingAction: { router.show("s4b") },
                   dock: next.map { n in HealthDock(title: "Prepara la visita") { router.open("s5:\(n["id"].int ?? 0)") } }) {
            if future.isEmpty && past.isEmpty {
                HealthEmptyCard(title: "Nessun appuntamento", text: "Segna una visita o un controllo: puoi prepararla e farti ricordare.", icon: "calendar") {
                    HealthCTA(title: "Segna un appuntamento", icon: "plus", top: 18) { router.show("s4b") }
                }
            }
            if let n = next {
                Button { router.show("s4b:\(n["id"].int ?? 0)") } label: {
                    HealthCard(padding: EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)) {
                        HStack(spacing: 13) {
                            HealthDateBox(iso: n["starts_at"].string)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(L10n.s(n["title"].str)).healthFont(19, .semibold).tracking(-0.4)
                                Text(L10n.s(HealthText.whenPlace(n))).healthFont(15).foregroundStyle(p.sub)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Apre l'appuntamento")
            } else if !past.isEmpty {
                HealthNote { Text("Nessun appuntamento in arrivo.") }
            }
            if future.count > 1 {
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Prossimi", count: "\(future.count - 1)")
                        HealthRows { ForEach(Array(future.dropFirst())) { a in row(a, withYear: false) } }
                    }
                }
            }
            ForEach(groupByYear(past), id: \.0) { year, items in
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Passati", count: year)
                        HealthRows { ForEach(items) { a in row(a, withYear: false) } }
                    }
                }
            }
        }
    }

    private func row(_ a: J, withYear: Bool) -> some View {
        var parts = [HealthFmt.dayMonthTime(a["starts_at"].string)]
        if !a["place"].str.isEmpty { parts.append(a["place"].str) }
        if a["status"].str == "cancelled" { parts.append("annullato") }
        return HealthRow(icon: HealthKinds.appointmentIcon(kind: a["kind"].string, title: a["title"].str), title: a["title"].str,
                         sub: parts.joined(separator: " · "), trailing: .chevron) { router.show("s4b:\(a["id"].int ?? 0)") }
            .rowSwipe(delete: {
                if UndoCenter.shared.remove(core, "health.appointments.delete", ["id": a["id"].int ?? 0], name: a["title"].str) { Task { await HealthReminders.sync(core) } }
            })
    }

    private func groupByYear(_ list: [J]) -> [(String, [J])] {
        var out: [(String, [J])] = []
        for a in list {
            let y = HealthFmt.year(a["starts_at"].string)
            if let i = out.firstIndex(where: { $0.0 == y }) { out[i].1.append(a) } else { out.append((y, [a])) }
        }
        return out
    }
}

// MARK: - s4b Appuntamento (nuovo e modifica)

private let healthDurations = [15, 30, 45, 60, 90, 120]

struct HealthAppointmentFormScreen: View {
    let routeID: String
    let appointmentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var loaded = false
    @State private var unread = false
    @State private var title = ""
    @State private var date = Date()
    @State private var minutes = 30
    @State private var place = ""
    @State private var note = ""
    @State private var reminderOn = true
    @State private var reminderMin = -1
    @State private var calendarCopy = false
    @State private var status = "scheduled"
    @State private var reason = ""
    @State private var kind: String?
    /// Chi ha scritto l'appuntamento, se è stata la tua IA (vedi AIMark.swift).
    @State private var writtenBy: String?
    /// Quando e avviso com'erano all'apertura.
    @State private var was: (Date, Int)?
    @State private var error: String?
    /// Cresce dopo la richiesta del permesso: chi mostra se gli avvisi arrivano deve riguardare.
    @State private var asked = 0

    private var editing: Bool { appointmentID != nil }
    private var timeDate: Binding<Date> { $date }

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let id = appointmentID
        HealthSheetHost(routeID, parent: { HealthAppointmentsScreen() }) {
            HealthSheetBody(title: editing ? L10n.s("Appuntamento") : L10n.s("Nuovo appuntamento"), onClose: { healthClose(router) }) {
                HealthCard {
                    HealthRows {
                        HealthField(label: "Titolo") { HealthTextValue(placeholder: "Controllo dentista", text: $title) }
                        HealthField(label: "Data") { HealthDateValue(date: $date, display: HealthFmt.weekdayShort(HealthFmt.day(date))) }
                        HealthField(label: "Ora") { HealthDateValue(date: timeDate, display: HealthFmt.time(HealthFmt.iso(date)), components: [.hourAndMinute]) }
                        HealthField(label: "Durata") {
                            Menu {
                                ForEach(healthDurations, id: \.self) { m in Button(L10n.s(durationText(m))) { minutes = m } }
                            } label: { Text(L10n.s(durationText(minutes))).foregroundStyle(p.ink) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        }
                        HealthField(label: "Luogo") { HealthTextValue(placeholder: "Studio o indirizzo", text: $place) }
                        if editing {
                            HealthField(label: "Stato") {
                                Menu {
                                    Button("Programmato") { status = "scheduled" }
                                    Button("Eseguito") { status = "done" }
                                    Button("Annullato") { status = "cancelled" }
                                } label: { Text(L10n.s(statusText)).foregroundStyle(p.ink) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                            }
                            if status == "cancelled" { HealthField(label: "Motivo") { HealthTextValue(placeholder: "Facoltativo", text: $reason) } }
                        }
                    }
                }
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "bell", title: "Promemoria", sub: reminderOn ? nil : "Spento",
                                  trailing: .view(AnyView(HealthSwitch(isOn: $reminderOn, label: "Promemoria")))) { reminderOn.toggle() }
                        if reminderOn {
                            Menu {
                                Picker("Quando", selection: $reminderMin) {
                                    ForEach(HealthReminderTimes.choices, id: \.self) { Text(HealthReminderTimes.text($0)).tag($0) }
                                    // Un avviso scelto altrove resta fra le scelte: aprire il modulo non lo cambia.
                                    if !HealthReminderTimes.choices.contains(reminderMin) { Text(HealthReminderTimes.text(reminderMin)).tag(reminderMin) }
                                }
                            } label: { HealthRow(icon: "timer", title: "Quando", sub: HealthReminderTimes.text(reminderMin), trailing: .chevron) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                        }
                        HealthRow(icon: "calendar", title: "Copia nel Calendario del telefono", sub: calendarCopy ? L10n.s("Dopo il salvataggio scegli il Calendario") : L10n.s("Spento di base"),
                                  trailing: .view(AnyView(HealthSwitch(isOn: $calendarCopy, label: "Copia nel Calendario")))) { calendarCopy.toggle() }
                    }
                }
                if reminderOn { HealthAlertsOff(again: asked, mute: !editing || was?.0 != date || was?.1 != reminderMin ? MoreReminders.mute(visit: date, minutes: reminderMin, now: Date(), prefs: core.prefs) : nil) }
                HealthCard { HealthRows { HealthField(label: "Nota") { HealthTextValue(placeholder: "Portare la radiografia", text: $note) } } }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                if unread { Text(verbatim: CoreStore.unread).healthFont(13).foregroundStyle(HealthPalette(dark: scheme == .dark).danger).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6) }
                HealthCTA(title: "Salva appuntamento", enabled: !unread && !title.trimmingCharacters(in: .whitespaces).isEmpty, top: 2) { save() }
                if editing { HealthCTA(title: "Elimina appuntamento", kind: .danger, top: 0) { remove() } }
                if core.get("health.ai.list", ["all": true]).array.contains(where: { $0["tbl"].str == "appointments" && $0["row_id"].int == appointmentID }) {
                    AIHealthMark(tbl: "appointments", id: appointmentID)
                } else { AIWrittenMark(by: writtenBy) }
                HealthFoot(text: "Non prenota e non avvisa lo studio.")
            }
        }.onAppear { load() }.leaveAsks([title, "\(date)", place, note, reason, status, "\(minutes)|\(reminderOn)|\(reminderMin)|\(calendarCopy)"])
            .onChange(of: reminderOn) { _, on in if on, loaded { Task { _ = await HealthReminders.requestIfNeeded(); asked += 1 } } }
    }

    /// Via anche la preparazione; «Annulla» in basso rimette tutto.
    private func remove() {
        guard let id = appointmentID, UndoCenter.shared.remove(core, "health.appointments.delete", ["id": id], name: title) else { return }
        Task { await HealthReminders.sync(core) }
        healthClose(router)
    }

    private var statusText: String { status == "done" ? L10n.s("Eseguito") : status == "cancelled" ? L10n.s("Annullato") : L10n.s("Programmato") }
    private func durationText(_ m: Int) -> String { m >= 60 && m % 60 == 0 ? "\(m / 60) h" : "\(m) min" }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = appointmentID {
            guard let a = core.opened("health.appointments.get", ["id": id]) else { unread = true; return }
            title = a["title"].str; date = HealthFmt.date(a["starts_at"].string) ?? Date(); minutes = a["minutes"].int ?? 30
            place = a["place"].str; note = a["note"].str; status = a["status"].str.isEmpty ? "scheduled" : a["status"].str
            reason = a["cancel_reason"].str; kind = a["kind"].string; writtenBy = a["written_by"].string
            if let r = a["reminder_min"].int { reminderOn = true; reminderMin = r } else { reminderOn = false }
            was = (date, reminderOn ? reminderMin : 0)
        } else {
            let base = HealthFmt.date(core.today) ?? Date()
            date = Calendar.current.date(bySettingHour: 9, minute: 30, second: 0, of: Calendar.current.date(byAdding: .day, value: 1, to: base) ?? base) ?? base
            // Catture con --demo e --snapshot: il modulo compilato del design (s4b).
            if HealthDemoPrep.active, let d = HealthFmt.date("2027-01-18T09:30:00") {
                title = "Controllo dentista"; date = d; place = "Studio C"; note = "Portare la radiografia"
            }
        }
    }

    private func inferKind() -> String {
        let t = title.lowercased()
        if t.contains("dentist") { return "Dentista" }
        if t.contains("prelievo") || t.contains("analisi") { return "Prelievo" }
        if t.contains("vaccin") { return "Vaccino" }
        if t.contains("fisio") || t.contains("terapia") { return "Terapia" }
        return kind ?? "Controllo"   // in archivio il tipo è in italiano, si traduce solo a schermo
    }

    private func save() {
        var args: [String: Any] = ["title": title, "kind": inferKind(), "place": place, "starts_at": HealthFmt.iso(date),
                                   "minutes": minutes, "note": note]
        args["reminder_min"] = reminderOn ? reminderMin as Any : NSNull()
        if let id = appointmentID { args["id"] = id }
        do {
            let r = try core.run("health.appointments.save", args)
            let saved = r["id"].int ?? appointmentID ?? 0
            if editing {
                try core.run("health.appointments.status", ["id": saved, "status": status, "reason": status == "cancelled" ? reason : ""])
            }
            let wanted = reminderOn && status == "scheduled"
            Task { if wanted { _ = await HealthReminders.requestIfNeeded() }; await HealthReminders.sync(core) }
            let copy = calendarCopy
            let snapshot = (title, date, minutes, place, note)
            healthClose(router)
            if copy { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { shareICS(snapshot) } }
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
    }

    /// Copia nel Calendario: un file .ics che il sistema apre in Calendario (nessun permesso speciale).
    private func shareICS(_ a: (String, Date, Int, String, String)) {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd'T'HHmmss"
        let end = a.1.addingTimeInterval(Double(a.2) * 60)
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n") }
        let text = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//WellCraft//Salute//IT", "BEGIN:VEVENT", String(localized: "UID:\(UUID().uuidString)@wellcraft"),
                    String(localized: "DTSTAMP:\(f.string(from: Date()))"), String(localized: "DTSTART:\(f.string(from: a.1))"), String(localized: "DTEND:\(f.string(from: end))"), String(localized: "SUMMARY:\(esc(a.0))"),
                    String(localized: "LOCATION:\(esc(a.3))"), String(localized: "DESCRIPTION:\(esc(a.4))"), "END:VEVENT", "END:VCALENDAR"].joined(separator: "\r\n")
        // Il titolo della visita non entra nel percorso.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("WellCraft.ics")
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else {
            core.failure = CoreFailure(code: "ics", message: "Non sono riuscito a preparare il file per il Calendario. Riprova.")
            return
        }
        HealthSharing.present([url]) { _, _ in }
    }
}

/// Quando avvisare di una visita, in minuti prima. -1 è il giorno prima alle 18:00.
enum HealthReminderTimes {
    static let choices = [30, 60, 120, -1, 1440]
    static func text(_ m: Int) -> String {
        switch m {
        case -1: return L10n.s("Il giorno prima alle 18:00")
        case 60: return L10n.s("1 ora prima")
        case 120: return L10n.s("2 ore prima")
        case 1440: return L10n.s("1 giorno prima, alla stessa ora")
        default: return String(localized: "\(m) minuti prima")
        }
    }
}

extension MoreReminders {
    /// Perché un avviso di Salute scelto adesso non suonerà. Conta quando suona, non l'ora chiesta: un'ora passata che il silenzio tiene
    /// ancora in attesa suona.
    enum Mute { case off, past, quiet
        var words: String {
            switch self {
            case .off: L10n.s("I promemoria sono spenti in Impostazioni: questo resta salvato ma non suona.")
            case .past: L10n.s("L’ora di questo avviso è già passata: non suonerà.")
            case .quiet: L10n.s("Con le tue ore di silenzio questo avviso non può suonare.")
            }
        }
    }
    static func mute(_ wanted: Date?, limit: Date, now: Date, prefs: MorePrefs) -> Mute? {
        guard let wanted else { return nil }
        if !prefs.bool("reminders.enabled", true) { return .off }
        if outOfQuiet(wanted, limit: limit, now: now, from: prefs.str("reminders.quiet_from", "22:00"), to: prefs.str("reminders.quiet_to", "08:00")) > now { return nil }
        return wanted > now ? .quiet : .past
    }
    /// Una visita. `minutes` come nel nucleo: -1 è «il giorno prima alle 18:00», 0 nessun avviso.
    static func mute(visit start: Date, minutes: Int, now: Date, prefs: MorePrefs) -> Mute? {
        let cal = Calendar.current, eve = cal.date(byAdding: .day, value: -1, to: start).flatMap { cal.date(bySettingHour: 18, minute: 0, second: 0, of: $0) }
        return mute(minutes == 0 ? nil : minutes > 0 ? start.addingTimeInterval(-60 * Double(minutes)) : eve, limit: start, now: now, prefs: prefs)
    }
    /// Una scadenza: alle 9 di `days` giorni prima.
    static func mute(deadline day: Date, days: Int, now: Date, prefs: MorePrefs) -> Mute? {
        let cal = Calendar.current, due = cal.startOfDay(for: day)
        return mute(days <= 0 ? nil : cal.date(byAdding: .day, value: -days, to: due).flatMap { cal.date(bySettingHour: 9, minute: 0, second: 0, of: $0) }, limit: due, now: now, prefs: prefs)
    }
}

/// Un promemoria salvato che non può suonare: dice perché. Se tutto è acceso non si vede.
struct HealthAlertsOff: View {
    /// Cambia quando il permesso può essere cambiato.
    var again = 0
    /// Perché un avviso scelto adesso non suonerà.
    var mute: MoreReminders.Mute?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var denied = false
    var body: some View {
        let p = HealthPalette(dark: scheme == .dark), silent = !core.prefs.bool("reminders.enabled", true)
        VStack(alignment: .leading, spacing: 4) {
            if denied {
                Text("Le notifiche sono spente per WellCraft: il promemoria resta salvato ma non suona.").healthFont(13).foregroundStyle(p.danger).fixedSize(horizontal: false, vertical: true)
                Button { HealthReminders.openSettings() } label: { Text("Apri le impostazioni").healthFont(15, .semibold).foregroundStyle(p.ink).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
            } else if silent {
                Text("I promemoria sono spenti in Impostazioni: questo resta salvato ma non suona.").healthFont(13).foregroundStyle(p.danger).fixedSize(horizontal: false, vertical: true)
            } else if let mute {
                Text(verbatim: mute.words).healthFont(13).foregroundStyle(p.danger).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 6)
            .task(id: "\(again) \(phase)") { denied = await HealthReminders.status() == .denied }
    }
}

// MARK: - s5 Prepara la visita

struct HealthPrepScreen: View {
    let appointmentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var asked = 0
    /// L'avviso com'era prima di spegnerlo: riaccendendo torna quello, non «il giorno prima».
    @State private var before: Int?
    @State private var editing: J?
    @State private var draft = ""

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let id = appointmentID ?? healthDefaultAppointmentID(core) ?? 0
        let a = core.appointment(id)
        if a.isNull {
            HealthPage(title: "Prepara la visita") {
                HealthEmptyCard(title: "Nessuna visita da preparare", text: "Segna un appuntamento per preparare domande e documenti.", icon: "calendar") {
                    HealthCTA(title: "Segna un appuntamento", icon: "plus", top: 18) { router.show("s4b") }
                }
            }
        } else {
            let prep = a["prep"].array
            let questions = prep.filter { $0["kind"].str == "question" }
            let symptoms = prep.filter { $0["kind"].str == "symptom" }
            let docs = prep.filter { $0["kind"].str == "document" }
            let sub = "\(HealthFmt.dayMonthTime(a["starts_at"].string))" + (a["place"].str.isEmpty ? "" : " · \(a["place"].str)")
            let medications = prep.filter { $0["kind"].str == "medication" }
            HealthPage(title: a["status"].str == "scheduled" ? "Prepara la visita" : "Visita", trailingMenu: AnyView(visitMenu(a, id)), dock: HealthDock(title: "Crea riepilogo PDF", icon: "doc") { router.show("s5b:\(id)") }) {
                // Il nome sta nella pagina e non nella testata, dove un titolo lungo verrebbe tagliato.
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: a["title"].str).healthFont(22, .semibold).tracking(-0.5).accessibilityAddTraits(.isHeader)
                    Text(verbatim: sub).healthFont(15).foregroundStyle(p.sub)
                }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 6).padding(.bottom, 4)
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Domande da fare")
                        HealthRows {
                            ForEach(questions) { q in checkRow(q, sub: nil) }
                            HealthRow(icon: "plus", title: "Aggiungi una domanda", trailing: .none) { router.show("s5c:\(id)") }.foregroundStyle(p.sub)
                        }
                    }
                }
                if !symptoms.isEmpty {
                    HealthCard {
                        VStack(spacing: 0) {
                            HealthCardHead(title: "Sintomi da riferire")
                            HealthRows { ForEach(symptoms) { q in checkRow(q, sub: nil) } }
                        }
                    }
                }
                if !medications.isEmpty {
                    HealthCard {
                        VStack(spacing: 0) {
                            HealthCardHead(title: "Farmaci")
                            HealthRows { ForEach(medications) { q in checkRow(q, sub: nil) } }
                        }
                    }
                }
                HealthCard {
                    VStack(spacing: 0) {
                        HealthCardHead(title: "Da portare")
                        HealthRows {
                            ForEach(docs) { d in
                                checkRow(d, sub: d["document_date"].isNull ? nil : HealthFmt.long(d["document_date"].string))
                            }
                            HealthRow(icon: "plus", title: "Aggiungi un documento", trailing: .none) { router.show("s5d:\(id)") }.foregroundStyle(p.sub)
                        }
                    }
                }
                HealthCard {
                    HealthRows {
                        HealthRow(icon: "bell", title: "Promemoria", sub: a["reminder_at"].isNull ? L10n.s("Spento") : HealthFmt.weekdayTime(a["reminder_at"].string),
                                  trailing: .view(AnyView(HealthSwitch(isOn: Binding(get: { !a["reminder_at"].isNull }, set: { setReminder($0, a, id) }), label: "Promemoria")))) { setReminder(a["reminder_at"].isNull, a, id) }
                    }
                }
                if !a["reminder_at"].isNull { HealthAlertsOff(again: asked) }
                if !a["note"].str.isEmpty {
                    HealthCard { Text(verbatim: a["note"].str).healthFont(15).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(16) }
                }
            }
            .alert("Modifica la voce", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
                TextField("Testo", text: $draft)
                Button("Salva") {
                    if let id = editing?["id"].int, !draft.trimmingCharacters(in: .whitespaces).isEmpty { core.perform("health.prep.update", ["id": id, "text": draft]) }
                    editing = nil
                }
                Button("Annulla", role: .cancel) { editing = nil }
            }
        }
    }

    private func checkRow(_ item: J, sub: String?) -> some View {
        let done = item["done"].bool
        let id = item["id"].int ?? 0, sub2 = HealthPalette(dark: scheme == .dark).sub
        let remove = { _ = UndoCenter.shared.remove(core, "health.prep.delete", ["id": id], name: item["text"].str) }
        return HealthRow(title: item["text"].str, sub: sub, trailing: .none, action: { core.perform("health.prep.toggle", ["id": id]) })
            .accessibilityValue(L10n.s(done ? "fatto" : "da fare"))
            .padding(.leading, 33)
            .overlay(alignment: .leading) {
                // Anche il cerchio spunta la voce (prima il tocco sul cerchio cadeva fuori dal pulsante della riga).
                Button { withAnimation(CraftMotion.quick) { _ = core.perform("health.prep.toggle", ["id": id]) } } label: {
                    HealthPick(on: done).frame(width: 44, height: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHidden(true)
            }
            .padding(.trailing, 44)
            .overlay(alignment: .trailing) {
                // Il titolo di un documento si cambia nel documento: qui resta un comando solo, senza menu.
                if item["document_id"].isNull {
                    Menu {
                        Button("Modifica") { draft = item["text"].str; editing = item }
                        Button("Togli", role: .destructive, action: remove)
                    } label: { CraftIcon(name: "dots", size: 18).foregroundStyle(sub2).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(Text("Altro, \(item["text"].str)"))
                } else {
                    Button(action: remove) { CraftIcon(name: "trash", size: 18).foregroundStyle(sub2).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(CraftPressStyle()).help("Togli").accessibilityLabel(Text("Togli, \(item["text"].str)"))
                }
            }
            .rowSwipe(delete: remove, deleteLabel: "Togli")
    }

    private func visitMenu(_ a: J, _ id: Int) -> some View {
        Menu {
            Button("Modifica") { router.show("s4b:\(id)") }
            if a["status"].str == "scheduled" {
                Button("Segna fatta") { status("done", id) }
                Button("Annulla la visita") { status("cancelled", id) }
            } else { Button("Rimetti in programma") { status("scheduled", id) } }
            Button("Elimina", role: .destructive) {
                if UndoCenter.shared.remove(core, "health.appointments.delete", ["id": id], name: a["title"].str) { router.back(); Task { await HealthReminders.sync(core) } }
            }
        } label: { HealthRoundGlyph(icon: "dots") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(Text("Altro, \(a["title"].str)"))
    }
    private func status(_ s: String, _ id: Int) {
        core.perform("health.appointments.status", ["id": id, "status": s])
        Task { await HealthReminders.sync(core) }
    }

    private func setReminder(_ on: Bool, _ a: J, _ id: Int) {
        if on {
            core.perform("health.appointments.reminder", ["id": id, "reminder_min": before ?? -1])
            Task { _ = await HealthReminders.requestIfNeeded(); asked += 1; await HealthReminders.sync(core) }
        } else {
            before = a["reminder_min"].int
            core.perform("health.appointments.reminder", ["id": id])
            Task { await HealthReminders.sync(core) }
        }
    }
}

// MARK: - s5c Aggiungi domanda o sintomo

struct HealthPrepAddScreen: View {
    let routeID: String
    let appointmentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var kind = "question"
    @State private var text = ""
    @State private var error: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let id = appointmentID ?? healthDefaultAppointmentID(core) ?? 0
        HealthSheetHost(routeID, parent: { HealthPrepScreen(appointmentID: id) }) {
            HealthSheetBody(title: "Aggiungi", onClose: { healthClose(router) }) {
                Picker("Che cosa", selection: $kind) { Text("Domanda").tag("question"); Text("Sintomo").tag("symptom") }.pickerStyle(.segmented).labelsHidden()
                HealthCard {
                    TextField(L10n.s(kind == "question" ? L10n.s("Cosa vuoi chiedere?") : L10n.s("Cosa hai notato, e da quando?")), text: $text, axis: .vertical)
                        .lineLimit(2...6).healthFont(15).padding(16).textFieldStyle(.plain)
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                HealthCTA(title: "Aggiungi", enabled: !text.trimmingCharacters(in: .whitespaces).isEmpty, top: 2) {
                    do { try core.run("health.prep.add", ["appointment_id": id, "kind": kind, "text": text]); healthClose(router) }
                    catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
                }
                HealthFoot(text: "Annoti tu: WellCraft non interpreta i sintomi.")
            }
        }
    }
}

// MARK: - s5d Documenti da portare

struct HealthPrepDocumentsScreen: View {
    let routeID: String
    let appointmentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var chosen: Set<Int> = []

    var body: some View {
        let id = appointmentID ?? healthDefaultAppointmentID(core) ?? 0
        let taken = Set(core.appointment(id)["prep"].array.compactMap { $0["document_id"].int })
        let docs = core.get("health.documents.list").array.filter { !taken.contains($0["id"].int ?? -1) }
        HealthSheetHost(routeID, parent: { HealthPrepScreen(appointmentID: id) }) {
            HealthSheetBody(title: "Documenti da portare", onClose: { healthClose(router) }) {
                if docs.isEmpty {
                    HealthEmptyCard(title: "Nessun documento da aggiungere", text: "Aggiungi prima un documento, poi torna qui.") {
                        HealthCTA(title: "Importa un documento", kind: .alt, top: 18) { router.sheet = nil; router.show("s2c") }
                    }
                } else {
                    HealthCard {
                        HealthRows {
                            ForEach(docs) { d in
                                let did = d["id"].int ?? 0
                                HealthRow(icon: HealthKinds.documentIcon(kind: d["kind"].str, title: d["title"].str), title: d["title"].str,
                                          sub: "\(HealthFmt.long(d["date"].string)) · \(d["kind"].str)", trailing: .view(AnyView(HealthPick(on: chosen.contains(did))))) {
                                    if chosen.contains(did) { chosen.remove(did) } else { chosen.insert(did) }
                                }
                            }
                        }
                    }
                    HealthCTA(title: chosen.isEmpty ? L10n.s("Aggiungi") : String(localized: "Aggiungi \(chosen.count)"), enabled: !chosen.isEmpty, top: 2) {
                        for d in docs where chosen.contains(d["id"].int ?? -1) {
                            core.perform("health.prep.add", ["appointment_id": id, "kind": "document", "text": d["title"].str, "document_id": d["id"].int ?? 0])
                        }
                        healthClose(router)
                    }
                }
            }
        }
    }
}

// MARK: - s5b Esporta in PDF

struct HealthExportScreen: View {
    let routeID: String
    let appointmentID: Int?
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var off: Set<String> = []
    @State private var error: String?
    @State private var failed: HealthFailed?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = HealthPalette(dark: scheme == .dark)
        let id = appointmentID ?? healthDefaultAppointmentID(core) ?? 0
        let a = core.get("health.appointments.summary", ["id": id])
        let questions = a["questions"].array
        let symptoms = a["symptoms"].array
        let medicines = a["medications"].array
        let docs = a["documents"].array
        let series = measureSeries(a["measures"].array)
        HealthSheetHost(routeID, parent: { HealthPrepScreen(appointmentID: id) }) {
            HealthSheetBody(title: "Esporta in PDF", onClose: { healthClose(router) }) {
                HealthPaper(title: "Riepilogo visita", line1: a["title"].str, line2: HealthFmt.slashDate(a["starts_at"].string))
                HealthLabel(text: "Cosa entra nel PDF")
                HealthCard {
                    HealthRows {
                        row(key: "q", icon: "list", title: "Domande", sub: questions.isEmpty ? L10n.s("Nessuna domanda") : count(questions.count, "domanda", "domande"), disabled: questions.isEmpty)
                        if !symptoms.isEmpty { row(key: "s", icon: "list", title: "Sintomi", sub: count(symptoms.count, "sintomo", "sintomi")) }
                        if !medicines.isEmpty { row(key: "f", icon: "list", title: "Farmaci", sub: count(medicines.count, "farmaco", "farmaci")) }
                        ForEach(docs) { d in
                            row(key: "d\(d["id"].int ?? 0)", icon: HealthKinds.documentIcon(kind: "", title: d["text"].str), title: d["text"].str,
                                sub: d["document_date"].isNull ? L10n.s("Solo nell'elenco") : HealthFmt.long(d["document_date"].string))
                        }
                        ForEach(series, id: \.kind) { s in
                            row(key: "m\(s.kind)", icon: "scale", title: s.kind == "pressure" ? L10n.s("Pressione annotata") : L10n.s("Peso annotato"), sub: s.detail)
                        }
                    }
                }
                if let error { Text(L10n.s(error)).healthFont(13).foregroundStyle(p.danger).padding(.horizontal, 6) }
                if let failed { HealthRetry(failed: failed) }
                HealthCTA(title: "Condividi il PDF", icon: "share", top: 2) { export(a, questions, symptoms, medicines, docs, series) }
                HealthFoot(text: "Una copia inviata non si può ritirare.")
            }
        }
    }

    struct Series { let kind: String; let title: String; let detail: String; let points: [J]; let unit: String }

    private func measureSeries(_ measures: [J]) -> [Series] {
        var out: [Series] = []
        for s in measures {
            let m = HealthKinds.measure(s["kind"].str)
            let pts = s["points"].array
            let d = pts.count == 1 ? HealthFmt.shortDM(pts[0]["at"].string) : "\(HealthFmt.shortDM(pts.first?["at"].string)) – \(HealthFmt.shortDM(pts.last?["at"].string))"
            out.append(Series(kind: m.id, title: m.label == "Peso" ? L10n.s("Peso") : m.label, detail: "\(pts.count) \(pts.count == 1 ? "valore" : L10n.s("valori")), \(d)", points: pts, unit: m.unit))
        }
        return out
    }

    private func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(L10n.s(n == 1 ? one : many))" }

    private func row(key: String, icon: String, title: String, sub: String, disabled: Bool = false) -> some View {
        let isOn = Binding(get: { !off.contains(key) && !disabled }, set: { if $0 { off.remove(key) } else { off.insert(key) } })
        return HealthRow(icon: icon, title: title, sub: sub, trailing: .view(AnyView(HealthSwitch(isOn: isOn, label: title)))) { isOn.wrappedValue.toggle() }
            .disabled(disabled).opacity(disabled ? 0.5 : 1)
    }

    private func export(_ a: J, _ questions: [J], _ symptoms: [J], _ medicines: [J], _ docs: [J], _ series: [Series]) {
        let page = HealthVisitSummaryPage(
            title: a["title"].str, when: HealthFmt.weekdayTime(a["starts_at"].string), place: a["place"].str,
            questions: off.contains("q") ? [] : questions.map { $0["text"].str },
            symptoms: off.contains("s") ? [] : symptoms.map { $0["text"].str },
            medicines: off.contains("f") ? [] : medicines.map { $0["text"].str },
            documents: docs.filter { !off.contains("d\($0["id"].int ?? 0)") }.map { ($0["text"].str, $0["document_date"].isNull ? "" : HealthFmt.long($0["document_date"].string)) },
            measures: series.filter { !off.contains("m\($0.kind)") }.map { s in
                (s.kind == "pressure" ? L10n.s("Pressione annotata") : L10n.s("Peso annotato"), s.points.map { pt in
                    let v = pt["value2"].isNull ? Fmt.n(pt["value"].double) : "\(Fmt.n(pt["value"].double, digits: 0))/\(Fmt.n(pt["value2"].double, digits: 0))"
                    return "\(HealthFmt.shortDM(pt["at"].string)): \(v) \(s.unit)"
                }) })
        let name = "Riepilogo visita \(HealthFmt.slashDate(a["starts_at"].string).replacingOccurrences(of: "/", with: "-")).pdf"
        guard let url = HealthPDF.render(page, name: name) else { error = "Non sono riuscito a creare il PDF."; return }
        // Allega le pagine dei documenti scelti che hanno un file.
        let final = attach(url, docs: docs.filter { !off.contains("d\($0["id"].int ?? 0)") }) ?? url
        error = nil
        let what = String(localized: "Riepilogo visita del \(HealthFmt.slashDate(a["starts_at"].string))")
        HealthSharing.present([final]) { app, sent in
            guard sent else { return }
            register(what, app ?? L10n.s("Condivisione del sistema"), HealthFmt.nowISO(core))
        }
    }

    /// Il PDF è già partito: «Riprova» riscrive solo la voce del registro.
    private func register(_ what: String, _ channel: String, _ at: String) {
        if let m = core.healthTry("health.access_log.add", ["event": "pdf_exported", "what": what, "detail": channel, "at": at]) {
            failed = HealthFailed(message: String(localized: "Il PDF è stato inviato, ma non è nel registro. \(m)")) { register(what, channel, at) }
        } else {
            failed = nil
            healthClose(router)
        }
    }

    private func attach(_ summary: URL, docs: [J]) -> URL? {
        guard let base = PDFDocument(url: summary) else { return nil }
        var added = false
        for d in docs {
            guard let did = d["document_id"].int else { continue }
            let doc = core.get("health.documents.get", ["id": did])
            guard let u = HealthFiles.url(doc["file_path"].string) else { continue }
            if doc["file_type"].str == "pdf", let src = PDFDocument(url: u) {
                for i in 0..<src.pageCount { if let pg = src.page(at: i) { base.insert(pg, at: base.pageCount); added = true } }
            } else if let img = HealthPlatformImage(contentsOfFile: u.path), let pg = PDFPage(image: img) {
                base.insert(pg, at: base.pageCount); added = true
            }
        }
        guard added else { return nil }
        let out = summary.deletingLastPathComponent().appendingPathComponent(summary.lastPathComponent.replacingOccurrences(of: ".pdf", with: " con documenti.pdf"))
        return base.write(to: out) ? out : nil
    }
}

/// Pagina del riepilogo (A4, bianca): valori elencati e datati, senza giudizi.
struct HealthVisitSummaryPage: View {
    let title: String
    let when: String
    let place: String
    let questions: [String]
    let symptoms: [String]
    let medicines: [String]
    let documents: [(String, String)]
    let measures: [(String, [String])]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Riepilogo visita").todayFont(12, .semibold).foregroundStyle(.gray)
            Text(L10n.s(title)).todayFont(28, .semibold)
            Text(L10n.s([when, place].filter { !$0.isEmpty }.joined(separator: " · "))).todayFont(14)
            if !questions.isEmpty { block("Domande da fare", questions.map { "☐  \($0)" }) }
            if !symptoms.isEmpty { block("Sintomi da riferire", symptoms.map { "•  \($0)" }) }
            if !medicines.isEmpty { block("Farmaci", medicines.map { "•  \($0)" }) }
            if !documents.isEmpty { block("Da portare", documents.map { "☐  \($0.0)" + ($0.1.isEmpty ? "" : " · \($0.1)") }) }
            ForEach(Array(measures.enumerated()), id: \.offset) { _, m in block(m.0, m.1) }
            Spacer(minLength: 24)
            Text("Generato da WellCraft il giorno della visita. I valori sono quelli annotati dalla persona e non sono interpretati.")
                .todayFont(10).foregroundStyle(.gray)
        }.padding(44).foregroundStyle(.black).frame(maxWidth: .infinity, alignment: .leading).background(Color.white)
    }
    private func block(_ head: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.s(head)).todayFont(15, .semibold)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(L10n.s(l)).todayFont(13) }
        }
    }
}
#endif
