import SwiftUI

// Impostazioni: aspetto, unità e profilo, promemoria (Altro v6 · s5).

extension CoreStore {
    /// Interruttore legato a un'impostazione booleana del nucleo.
    func flag(_ key: String, _ d: Bool = false) -> Binding<Bool> {
        Binding(get: { self.prefs.bool(key, d) }, set: { self.setPref(key, $0 ? "true" : "false") })
    }
}

// MARK: - Aspetto

struct MoreAppearanceScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var language = L10n.chosen
    var body: some View {
        let p = core.prefs
        MorePage(title: "Aspetto") {
            MoreCard(pad: true, spacing: 0) {
                Text("Tema").todayFont(15, .medium)
                MoreSegments(options: [("system", "Automatico"), ("light", "Chiaro"), ("dark", "Scuro")],
                             selection: Binding(get: { p.scheme }, set: { core.setPref("appearance.scheme", $0) }))
            }
            MoreNote(text: "Automatico segue il tema chiaro o scuro del dispositivo.").padding(.bottom, 12)
            MoreCard(pad: true, spacing: 0) {
                Text("Lingua").todayFont(15, .medium)
                MoreSegments(options: L10n.choices,
                             selection: Binding(get: { language }, set: { language = $0; L10n.chosen = $0 }))
            }
            MoreNote(text: "La lingua cambia dopo aver chiuso e riaperto WellCraft.")
            MoreLabel(text: "Aree visibili")
            MoreCard(spacing: 8) {
                MoreToggleRow(icon: "train", area: .train, title: "Allenamento", isOn: core.flag("areas.training", true))
                MoreToggleRow(icon: "food", area: .food, title: "Nutrizione", isOn: core.flag("areas.nutrition", true))
                if !CraftStore.noHealth { MoreToggleRow(icon: "health", area: .health, title: "Salute", isOn: core.flag("areas.health", true)) }
                if CraftArea.mind.isAvailable { MoreToggleRow(icon: "mind", area: .mind, title: "Diario", isOn: core.flag("areas.mind", true)) }
            }
            MoreNote(text: "Oggi e Impostazioni restano sempre. Le aree spente non compaiono nella barra in basso; i loro dati restano.")
        }
    }
}

// MARK: - Unità e profilo

struct MoreUnitsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @State private var name = ""
    @State private var heightCm = ""
    @State private var birthYear = ""
    @State private var loaded = false
    @State private var error: String?
    private let allPlates: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]

    var body: some View {
        let p = core.prefs
        MorePage(title: "Unità") {
            MoreCard(pad: true, spacing: 0) {
                seg("Distanza", [("km", "km"), ("mi", "mi")], p.distance) { core.setPref("units.distance", $0) }
            }
            MoreNote(text: "Vale per corsa, camminata, bici ed ellittica: i dati restano gli stessi.")
            MoreLabel(text: "Allenamento")
            MoreCard(spacing: 8) {
                stepRow("Recupero predefinito", value: Self.restText(p.str("training.rest_s", "90")), minus: { stepRest(p, -15) }, plus: { stepRest(p, 15) })
                stepRow("Bilanciere", value: "\(Fmt.n(Double(p.str("training.bar_kg", "20")) ?? 20)) kg", minus: { stepBar(p, -2.5) }, plus: { stepBar(p, 2.5) })
                VStack(alignment: .leading, spacing: 8) {
                    Text("Dischi disponibili (kg)").todayFont(15, .medium)
                    plateChips(p)
                }.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            }
            MoreLabel(text: "Profilo")
            MoreCard(spacing: 8) {
                field("Nome", text: $name, prompt: "Come ti chiami", key: "profile.name")
                field("Altezza (cm)", text: $heightCm, prompt: "175", key: "profile.height_cm", numeric: true)
                field("Anno di nascita", text: $birthYear, prompt: "1990", key: "profile.birth_year", numeric: true)
            }
            if let error { MoreNote(text: error) }
            MoreNote(text: "Altezza e anno di nascita sono gli stessi di Nutrizione e servono ai suoi calcoli. Vanno agli altri tuoi dispositivi solo se accendi «Pasti e allenamenti sugli altri tuoi dispositivi».")
        }
        .onAppear {
            guard !loaded else { return }
            let np = core.get("nutrition.profile.get")
            name = p.str("profile.name"); heightCm = np["height_cm"].double.map { Fmt.typed($0, digits: 1) } ?? ""; birthYear = np["birth_year"].int.map(String.init) ?? ""; loaded = true
        }
    }

    private func seg(_ title: String, _ o: [(String, String)], _ cur: String, set: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(title)).todayFont(15, .medium).padding(.top, 2)
            MoreSegments(options: o, selection: Binding(get: { cur }, set: set))
        }
    }
    static func restText(_ s: String) -> String {
        let n = Int(s) ?? 90
        return n % 60 == 0 ? "\(n / 60) min" : "\(n / 60) min \(n % 60) s"
    }
    private func stepRest(_ p: MorePrefs, _ d: Int) {
        let cur = Int(p.str("training.rest_s", "90")) ?? 90
        core.setPref("training.rest_s", String(min(600, max(15, cur + d))))
    }
    private func stepBar(_ p: MorePrefs, _ d: Double) {
        let cur = Double(p.str("training.bar_kg", "20")) ?? 20
        core.setPref("training.bar_kg", Fmt.n(min(40, max(0, cur + d)), digits: 2).replacingOccurrences(of: ",", with: "."))
    }
    private func stepRow(_ title: String, value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack {
            Text(L10n.s(title)).todayFont(15, .medium)
            Spacer()
            Text(L10n.s(value)).todayFont(15)
            Button(action: minus) { Image(systemName: "minus").frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Diminuisci \(L10n.s(title))")
            Button(action: plus) { Image(systemName: "plus").frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel("Aumenta \(L10n.s(title))")
        }.frame(minHeight: 52)
    }
    private func plateChips(_ p: MorePrefs) -> some View {
        let chosen = Set(p.str("training.plates", "25,20,15,10,5,2.5,1.25").split(separator: ",").compactMap { Double($0) })
        return HStack(spacing: 6) {
            ForEach(allPlates, id: \.self) { v in
                let on = chosen.contains(v)
                Button {
                    var s = chosen; if on { s.remove(v) } else { s.insert(v) }
                    core.setPref("training.plates", s.sorted(by: >).map { String($0) }.joined(separator: ","))
                } label: {
                    Text(L10n.s(Fmt.n(v, digits: 2))).todayFont(13, on ? .semibold : .regular).frame(minWidth: 40, minHeight: 44)
                        .overlay(Capsule().strokeBorder(on ? Color.primary : Color.secondary.opacity(0.5), lineWidth: on ? 1.5 : 1))
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    private func field(_ title: String, text: Binding<String>, prompt: String, key: String, numeric: Bool = false) -> some View {
        MoreProfileField(title: title, text: text, prompt: prompt, numeric: numeric) { save(key, $0) }
    }
    /// Altezza e anno di nascita stanno nel profilo di Nutrizione: si legge, si cambia solo il campo e si riscrive.
    private func saveNutrition(_ key: String, _ t: String) { error = Self.change(core, key, t) }
    /// Il messaggio se non si salva. Un profilo che non si legge non si riscrive: resterebbe solo il campo cambiato.
    static func change(_ core: CoreStore, _ key: String, _ t: String) -> String? {
        guard let p = try? core.read("nutrition.profile.get") else { return CoreStore.unread }
        var cur = p.dict.compactMapValues { $0 is NSNull ? nil : $0 }
        cur.removeValue(forKey: "id")
        let field = key == "profile.height_cm" ? "height_cm" : "birth_year"
        if t.isEmpty { cur.removeValue(forKey: field) }
        else if field == "height_cm", let v = Fmt.read(t, was: (cur[field] as? NSNumber)?.doubleValue, digits: 1) { cur[field] = v }
        else if field == "birth_year", let v = Int(t) { cur[field] = v }
        else { return "Scrivi un numero." }
        do { try core.run("nutrition.profile.set", cur); return nil } catch { return (error as? CoreFailure)?.message ?? CoreStore.unread }
    }
    private func save(_ key: String, _ v: String) {
        let t = v.trimmingCharacters(in: .whitespaces)
        if key != "profile.name" { saveNutrition(key, t); return }
        if t.isEmpty { _ = core.perform("settings.delete", ["key": key]); error = nil; return }
        do { try core.run("settings.set", ["key": key, "value": t.replacingOccurrences(of: ",", with: ".")]); error = nil }
        catch let e as CoreFailure { error = e.message } catch {}
    }
}

// MARK: - Promemoria

struct MoreRemindersScreen: View {
    @EnvironmentObject private var router: CraftRouter
    @EnvironmentObject private var core: CoreStore
    @Environment(\.scenePhase) private var phase
    @State private var access: NotificationAccess = .undetermined
    @State private var scheduled = 0

    var body: some View {
        let p = core.prefs
        let on = p.bool("reminders.enabled", true)
        let list = core.get("settings.reminders.list").array.map(MoreReminder.init).filter { !(CraftStore.noHealth && $0.kind == "appointment") && !JournalReminders.isJournal($0.kind) }
        let next = core.get("health.appointments.list", ["when": "future"])[0]["starts_at"].string
        MorePage(title: "Promemoria") {
            MoreCard(spacing: 0) {
                MoreToggleRow(icon: "bell", title: "Promemoria", isOn: Binding(get: { on }, set: { setMaster($0) }), dense: true)
            }
            if access == .denied && on { deniedCard }
            MoreLabel(text: "Cosa ricordare", dense: true)
            MoreCard(spacing: 6) {
                if list.isEmpty {
                    MoreInfoRow(title: "Nessun promemoria", detail: "Aggiungine uno qui sotto.")
                }
                ForEach(list) { r in reminderRow(r, next: next, masterOn: on) }
                MoreRow(icon: "plus", title: "Nuovo promemoria", dense: true) { router.show("promemoria:nuovo") }
            }
            MoreLabel(text: "Tono", dense: true)
            MoreCard(spacing: 6) {
                MoreToggleRow(icon: "bell", title: "Incoraggiamenti", detail: "Al massimo 2 a settimana", isOn: core.flag("reminders.encourage"), enabled: on, dense: true)
                MoreRow(title: "Ore di silenzio", value: "\(p.str("reminders.quiet_from", "22:00"))–\(p.str("reminders.quiet_to", "08:00"))", dense: true) { router.show("s5q") }
            }
            if access == .allowed && on {
                MoreNote(text: String(localized: "Notifiche programmate su questo dispositivo: \(scheduled). Quelle che cadono nelle ore di silenzio arrivano alla fine."))
            } else if access == .undetermined && on {
                MoreNote(text: "Il sistema ti chiede il permesso alle notifiche quando accendi un promemoria.")
            }
        }
        .task(id: core.revision) { await refreshStatus() }
        .onChange(of: phase) { _, ph in if ph == .active { Task { await refreshStatus() } } }
    }

    private var deniedCard: some View {
        MoreCard(pad: true, spacing: 12) {
            Text("Notifiche non consentite").todayFont(17, .semibold)
            MoreBody(text: "Hai negato le notifiche a WellCraft: i promemoria restano salvati ma non arrivano. Puoi cambiarlo nelle impostazioni del sistema.")
            MoreButton(title: "Apri le impostazioni di sistema", style: .ghost) { MoreReminders.openSystemSettings() }
        }
    }

    private func reminderRow(_ r: MoreReminder, next: String?, masterOn: Bool) -> some View {
        HStack(spacing: 8) {
            Button { router.show("promemoria:\(r.id)") } label: {
                MoreRowLabel(icon: r.glyph.0, area: r.glyph.1, title: r.title, detail: r.subtitle(nextAppointment: next), minHeight: 44)
            }.buttonStyle(.plain).accessibilityHint("Modifica il promemoria")
            MoreSwitch(isOn: Binding(get: { r.enabled }, set: { setEnabled(r, $0) }), label: r.title).disabled(!masterOn)
        }.rowSwipe(delete: { UndoCenter.shared.removeReminder(core, r.raw) })
    }

    private func refreshStatus() async {
        access = await MoreReminders.access()
        scheduled = await MoreReminders.pendingCount()
    }
    private func setMaster(_ v: Bool) {
        core.setPref("reminders.enabled", v ? "true" : "false")
        if v { Task { if await MoreReminders.access() == .undetermined { _ = await MoreReminders.requestAccess() }; MoreReminders.resync(core); try? await Task.sleep(nanoseconds: 400_000_000); await refreshStatus() } }
    }
    private func setEnabled(_ r: MoreReminder, _ v: Bool) {
        guard core.perform("settings.reminders.set_enabled", ["id": r.id, "enabled": v]) != nil else { return }
        Task {
            if v, await MoreReminders.access() == .undetermined { _ = await MoreReminders.requestAccess() }
            MoreReminders.resync(core); try? await Task.sleep(nanoseconds: 400_000_000); await refreshStatus()
        }
    }
}

// MARK: - Modifica di un promemoria (foglio)

struct MoreReminderEditor: View {
    let target: String   // "nuovo" oppure l'id
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var loaded = false
    @State private var kind = "custom"
    @State private var title = ""
    @State private var bodyText = ""
    @State private var time = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var sameAsVisit = true
    @State private var days: Set<Int> = []
    @State private var lead = 1
    @State private var error: String?
    @State private var confirmDelete = false
    private var id: Int? { Int(target) }
    private let kinds = [("custom", "Altro"), ("training", "Allenamento"), ("nutrition", "Pasto"), ("appointment", "Appuntamenti"), ("backup", "Copia dei dati")].filter { !(CraftStore.noHealth && $0.0 == "appointment") }

    var body: some View {
        let t = MoreStyle(scheme).t
        MorePage(title: id == nil ? L10n.s("Nuovo promemoria") : L10n.s("Promemoria"), kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                if id == nil {
                    Picker("Tipo", selection: $kind) { ForEach(kinds, id: \.0) { Text(L10n.kind($0.1)).tag($0.0) } }.pickerStyle(.menu).tint(t.ink).frame(minHeight: 44)
                    Divider()
                }
                TextField("Titolo", text: $title).todayFont(15).frame(minHeight: 44)
                Divider()
                TextField("Testo della notifica (facoltativo)", text: $bodyText).todayFont(15).frame(minHeight: 44)
                if kind == "appointment" {
                    Divider()
                    Stepper(value: $lead, in: 1...7) { Text(L10n.s(lead == 1 ? L10n.s("Il giorno prima") : String(localized: "\(lead) giorni prima"))).todayFont(15) }.frame(minHeight: 44)
                    Divider()
                    Toggle("Alla stessa ora della visita", isOn: $sameAsVisit).todayFont(15).frame(minHeight: 44)
                }
                if kind != "appointment" || !sameAsVisit {
                    Divider()
                    DatePicker("Ora", selection: $time, displayedComponents: .hourAndMinute).todayFont(15).frame(minHeight: 44)
                }
                if kind == "training" || kind == "nutrition" || kind == "custom" {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.s(days.isEmpty ? L10n.s("Ogni giorno") : L10n.s("Solo nei giorni scelti"))).todayFont(13).foregroundStyle(t.sub)
                        HStack(spacing: 4) {
                            ForEach(1...7, id: \.self) { d in
                                let on = days.contains(d)
                                Button { if on { days.remove(d) } else { days.insert(d) } } label: {
                                    Text(L10n.weekdayInitials[d - 1]).todayFont(15, on ? .semibold : .regular)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(on ? t.action : .clear, in: Circle()).foregroundStyle(on ? t.onAction : t.ink)
                                        .overlay(Circle().strokeBorder(on ? .clear : t.edge))
                                }.buttonStyle(.plain).accessibilityLabel(L10n.s(MoreReminder.dayNames[d - 1])).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }.padding(.vertical, 8)
                }
            }
            if let error { MoreNote(text: error) }
        } foot: {
            MoreButton(title: "Salva", action: save)
            if id != nil { MoreButton(title: "Elimina promemoria", style: .danger) { confirmDelete = true } }
        }
        .onAppear(perform: load).leaveAsks([kind, title, bodyText, "\(time)", "\(days.sorted())", "\(lead)\(sameAsVisit)"])
        .alert("Eliminare il promemoria?", isPresented: $confirmDelete) {
            Button("Elimina", role: .destructive) { delete() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Le notifiche già programmate vengono tolte.") }
    }

    private func load() {
        guard !loaded else { return }; loaded = true
        guard let id, let r = Optional(MoreReminder(raw: core.get("settings.reminders.get", ["id": id]))), !r.title.isEmpty else { return }
        kind = r.kind; title = r.title; bodyText = r.body; days = Set(r.weekdays); lead = r.leadDays; sameAsVisit = r.time.isEmpty
        if let d = Self.parse(r.time) { time = d }
    }
    private static func parse(_ s: String) -> Date? {
        let p = s.split(separator: ":"); guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())
    }
    private func save() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        var args: [String: Any] = ["kind": kind, "title": title, "enabled": true, "body": bodyText]
        if kind != "appointment" || !sameAsVisit { args["time"] = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }
        if !days.isEmpty && kind != "appointment" && kind != "backup" { args["weekdays"] = days.sorted().map(String.init).joined(separator: ",") }
        if kind == "appointment" { args["lead_days"] = lead }
        if let id { args["id"] = id; args["enabled"] = MoreReminder(raw: core.get("settings.reminders.get", ["id": id])).enabled }
        do {
            try core.run("settings.reminders.save", args)
            MoreReminders.resync(core)
            Task { if await MoreReminders.access() == .undetermined { _ = await MoreReminders.requestAccess(); MoreReminders.resync(core) } }
            dismiss()
        } catch let e as CoreFailure { error = e.message } catch {}
    }
    private func delete() {
        guard let id, core.perform("settings.reminders.delete", ["id": id]) != nil else { return }
        MoreReminders.resync(core); dismiss()
    }
}

// MARK: - Ore di silenzio (foglio)

struct MoreQuietHoursSheet: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()
    @State private var loaded = false

    var body: some View {
        MorePage(title: "Ore di silenzio", kind: .modal) {
            MoreCard(pad: true, spacing: 0) {
                DatePicker("Dalle", selection: $from, displayedComponents: .hourAndMinute).frame(minHeight: 44)
                Divider()
                DatePicker("Alle", selection: $to, displayedComponents: .hourAndMinute).frame(minHeight: 44)
            }
            MoreNote(text: "In questa fascia le notifiche non suonano: quelle previste arrivano alla fine. Vale anche oltre la mezzanotte.")
        } foot: {
            MoreButton(title: "Salva") {
                let f = Calendar.current.dateComponents([.hour, .minute], from: from), t = Calendar.current.dateComponents([.hour, .minute], from: to)
                if (try? core.run("settings.set_many", ["values": ["reminders.quiet_from": String(format: "%02d:%02d", f.hour ?? 22, f.minute ?? 0), "reminders.quiet_to": String(format: "%02d:%02d", t.hour ?? 8, t.minute ?? 0)]])) != nil {
                    MoreReminders.resync(core); dismiss()
                }
            }
        }
        .onAppear {
            guard !loaded else { return }; loaded = true
            let p = core.prefs
            func d(_ s: String, _ h: Int) -> Date {
                let x = s.split(separator: ":"); let hh = Int(x.first ?? "") ?? h, mm = Int(x.last ?? "") ?? 0
                return Calendar.current.date(bySettingHour: hh, minute: mm, second: 0, of: Date()) ?? Date()
            }
            from = d(p.str("reminders.quiet_from", "22:00"), 22); to = d(p.str("reminders.quiet_to", "08:00"), 8)
        }.leaveAsks([from, to])
    }
}

/// Campo di testo del profilo: salva quando si preme invio o si esce dal campo.
private struct MoreProfileField: View {
    let title: String
    @Binding var text: String
    let prompt: String
    var numeric = false
    var onSave: (String) -> Void
    @FocusState private var focused: Bool
    var body: some View {
        HStack {
            Text(L10n.s(title)).todayFont(15, .medium)
            TextField(L10n.s(prompt), text: $text).multilineTextAlignment(.trailing).todayFont(15).focused($focused)
                #if os(iOS)
                .keyboardType(numeric ? .decimalPad : .default)
                #endif
                .submitLabel(.done).onSubmit { onSave(text) }
                .onChange(of: focused) { _, f in if !f { onSave(text) } }
        }.frame(minHeight: 52)
    }
}
