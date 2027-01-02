import SwiftUI

// Libreria esercizi, collegamento con la tua IA e impostazioni da scrivania.

extension CoreStore {
    func setting(_ key: String) -> String { get("settings.get", ["key": key])["value"].str }
    func macBool(_ key: String, default d: Bool = false) -> Bool {
        let v = get("settings.get", ["key": key])["value"]
        return v.isNull ? d : v.str == "true"
    }
    func put(_ key: String, _ value: String) { perform("settings.set", ["key": key, "value": value]) }
}

#if os(macOS)
/// Il server MCP dentro l'app (`Contents/Helpers/wellcraft-mcp`): Claude lo avvia sul Mac, senza rete.
@MainActor enum MacLocalAI {
    static var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/wellcraft-mcp") }
    static var ready: Bool { FileManager.default.isExecutableFile(atPath: tool.path) }
    /// Aperta dal disco immagine o da Download, macOS può spostare l'app: il percorso dato a Claude smetterebbe di valere.
    static var installed: Bool { tool.path.hasPrefix("/Applications/") || tool.path.hasPrefix(NSHomeDirectory() + "/Applications/") }

    /// L'archivio aperto da questa app. Va sempre indicato: senza `--db` il programma apre quello dell'app iOS (`WellCraft/`).
    private static var database: String { CoreStore.shared.openedPath }

    static var command: String { "claude mcp add --scope user wellcraft -- \(quoted(tool.path)) --db \(quoted(database))" }
    static var config: String {
        let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["wellcraft": ["command": tool.path, "args": ["--db", database]]]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Un'estensione per l'app Claude (formato MCPB 0.3). Dentro c'è solo un avvio del programma di questa app, non una copia: così
    /// aggiornando WellCraft si aggiorna anche lui, e non apre mai l'archivio con una versione vecchia.
    static func makeExtension() throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("wellcraft-ia-\(UUID().uuidString)", isDirectory: true)
        let src = dir.appendingPathComponent("estensione", isDirectory: true)
        try fm.createDirectory(at: src.appendingPathComponent("server"), withIntermediateDirectories: true)
        let start = src.appendingPathComponent("server/avvia")
        try "#!/bin/sh\nexec \(quoted(tool.path)) --db \(quoted(database)) \"$@\"\n".write(to: start, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: start.path)
        let manifest: [String: Any] = [
            "manifest_version": "0.3", "name": "wellcraft", "display_name": "WellCraft",
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
            "description": L10n.s("Il tuo diario WellCraft, letto sul Mac"), "author": ["name": "WellCraft"],
            // Con /bin/sh non serve che l'estrazione conservi il permesso di esecuzione.
            "server": ["type": "binary", "entry_point": "server/avvia", "mcp_config": ["command": "/bin/sh", "args": ["${__dirname}/server/avvia"]]],
            "compatibility": ["platforms": ["darwin"]],
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: src.appendingPathComponent("manifest.json"))
        let out = dir.appendingPathComponent("WellCraft.mcpb")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--norsrc", src.path, out.path]
        try zip.run(); zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    /// Prepara l'estensione e la apre in Claude; `say` riceve che cosa fare dopo.
    static func connect(_ say: @escaping @MainActor (String) -> Void) {
        do {
            let file = try makeExtension()
            // Solo con l'app Claude: un altro programma non saprebbe che cosa farne.
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else {
                return say(L10n.s("Non trovo l'app Claude su questo Mac: scaricala da claude.ai, poi riprova."))
            }
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, e in
                Task { @MainActor in say(e == nil ? L10n.s("In Claude tocca «Installa». Poi torna qui e accendi il collegamento.") : L10n.s("Claude non si è aperto. Riprova, oppure usa «Copia per altre app».")) }
            }
        } catch { say(L10n.s("Non sono riuscito a preparare il collegamento. Riprova.")) }
    }
}
#endif

#if os(macOS)
struct MacSettingsView: View {
    @Environment(\.deskRoom) private var room
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var editingReminder: Int?
    @State private var language = L10n.chosen
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let reminders = core.get("settings.reminders.list").array.filter { !JournalReminders.isJournal($0["kind"].str) }
        let n = DeskLayout.columns(room ?? 900)
        ScrollView {
            VStack(alignment: .leading, spacing: DeskBoardMetrics.gap) {
                row(n >= 2) { look(t); areas(t) }
                row(n >= 2) { reminderCard(reminders, t); VStack(spacing: DeskBoardMetrics.gap) { name(t); contacts } }
                if !CraftStore.hidesUnfinished { row(n >= 2 && DeskUpdates.shared.available) { role(t); if DeskUpdates.shared.available { DeskUpdateCard() } } }
                else if DeskUpdates.shared.available { DeskUpdateCard() }
            }.padding(.horizontal, DeskBoardMetrics.side).padding(.vertical, 8).padding(.bottom, 24).frame(maxWidth: 1400).frame(maxWidth: .infinity)
        }.background(MacStyle.window)
    }
    /// Due schede affiancate, alte quanto la più lunga; una sotto l'altra se lo spazio non basta.
    @ViewBuilder private func row<C: View>(_ two: Bool, @ViewBuilder _ c: () -> C) -> some View {
        if two { HStack(alignment: .top, spacing: DeskBoardMetrics.gap) { c() }.fixedSize(horizontal: false, vertical: true) } else { VStack(spacing: DeskBoardMetrics.gap) { c() } }
    }
    private func look(_ t: CraftTheme) -> some View {
        MacCard(title: "Aspetto e lingua", icon: "paintbrush", area: .today, fill: true) {
            picker("Tema", "appearance.scheme", [("system", "Come il sistema"), ("light", "Chiaro"), ("dark", "Scuro")], "system")
            picker("Distanza", "units.distance", [("km", "km"), ("mi", "mi")], "km")
            HStack {
                Text("Lingua").deskType(.body); Spacer()
                DeskSegment(selection: Binding(get: { language }, set: { language = $0; L10n.chosen = $0 }),
                            options: L10n.choices.map { ($0.0, L10n.s($0.1)) })
            }
            Text("La lingua cambia dopo aver chiuso e riaperto WellCraft.").deskType(.note).foregroundStyle(t.sub)
        }
    }
    private func areas(_ t: CraftTheme) -> some View {
        MacCard(title: "Aree visibili", icon: "eye", area: .today, fill: true) {
            toggle("Allenamento", "areas.training", true); toggle("Nutrizione", "areas.nutrition", true); toggle("Salute", "areas.health", true); toggle("Diario", "areas.mind", true)
            Text("Valgono anche sul telefono.").deskType(.note).foregroundStyle(t.sub)
        }
    }
    private func name(_ t: CraftTheme) -> some View {
        MacCard(title: "Come ti chiami", icon: "person.crop.circle", area: .today, fill: true) {
            text("Nome", "profile.name")
            Text("Altezza e anno di nascita si cambiano in Nutrizione › Obiettivi.").deskType(.note).foregroundStyle(t.sub)
        }
    }
    private var contacts: some View { MacCard(title: "Contatti", icon: "envelope", area: .today, fill: true) { DeskPhone { MoreSuggestionRow() } } }
    private func role(_ t: CraftTheme) -> some View {
        MacCard(title: "Visuale", icon: "person.2", area: .today, fill: true) {
            DeskSegment(selection: Binding(get: { core.macRole }, set: { core.setMacRole($0) }), options: MacRole.allCases.map { ($0, $0.title) }, fill: true)
            Text("Decide quali aree vedi nella barra: le tue, quelle da professionista o tutte.").deskType(.note).foregroundStyle(t.sub)
        }
    }
    private func reminderCard(_ reminders: [J], _ t: CraftTheme) -> some View {
        MacCard(title: "Promemoria", icon: "bell", area: .today, fill: true) {
                toggle("Promemoria attivi", "reminders.enabled", true)
            MacReminderPlace(on: core.macBool("reminders.enabled", default: true))
            ForEach(reminders, id: \.id) { r in
                HStack {
                    Toggle("", isOn: Binding(get: { r["enabled"].bool }, set: { if core.perform("settings.reminders.set_enabled", ["id": r["id"].int ?? 0, "enabled": $0]) != nil { MacReminderPlace.changed(core, on: $0) } })).toggleStyle(DeskSwitch(bare: true)).accessibilityLabel(L10n.s(r["title"].str))
                    Text(L10n.s(r["title"].str)).deskType(.body); Spacer()
                    Text(L10n.s(((r["time"].string ?? "") + (r["weekdays"].string.flatMap { $0.isEmpty ? nil : " · " + Self.dayNames($0) } ?? "")))).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    Button { edit(r["id"].int ?? 0) } label: { Image(systemName: "pencil") }.buttonStyle(.deskIcon).help("Modifica il promemoria").deskOpener(editingReminder == r["id"].int)
                    Button(role: .destructive) { UndoCenter.shared.removeReminder(core, r) } label: { Image(systemName: "minus.circle") }.buttonStyle(.deskIcon).help("Elimina il promemoria")
                }.deskBelow(item: reminder(r["id"].int ?? 0), title: "Modifica promemoria") { t in MacReminderForm(id: t.id) { editingReminder = nil } }
            }
            if editingReminder == nil || editingReminder == 0 {
                Button { edit(0) } label: { Label("Nuovo promemoria", systemImage: "plus") }.deskOpener(editingReminder == 0).deskBelow(item: reminder(0), title: "Nuovo promemoria") { t in MacReminderForm(id: t.id) { editingReminder = nil } }
            }
        }
    }
    /// Il modulo si apre sotto la sua riga.
    private func reminder(_ id: Int) -> Binding<MacReminderTarget?> { Binding(get: { editingReminder == id ? MacReminderTarget(id: id) : nil }, set: { editingReminder = $0?.id }) }
    private func edit(_ id: Int) { DeskUnfold.shared.leave { editingReminder = id } }
    /// «1,3,5» → «Lun, Mer, Ven»; tutti i giorni → «ogni giorno».
    static func dayNames(_ list: String) -> String {
        let names = ["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"]
        let d = list.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1...7).contains($0) }.sorted()
        return d.count == 7 ? L10n.s("ogni giorno") : d.map { L10n.s(names[$0 - 1]) }.joined(separator: ", ")
    }
    private func picker(_ title: String, _ key: String, _ options: [(String, String)], _ d: String) -> some View {
        HStack {
            Text(L10n.s(title)).deskType(.body); Spacer()
            DeskPick { Picker(L10n.s(title), selection: Binding(get: { core.setting(key).isEmpty ? d : core.setting(key) }, set: { core.put(key, $0) })) {
                ForEach(options, id: \.0) { Text(L10n.s($0.1)).tag($0.0) }
            } }
        }
    }
    private func text(_ title: String, _ key: String, _ fallback: String = "") -> some View {
        HStack {
            Text(L10n.s(title)).deskType(.body); Spacer()
            MacSettingText(key: key, fallback: fallback).accessibilityLabel(L10n.s(title))
        }
    }
    private func toggle(_ title: String, _ key: String, _ d: Bool) -> some View {
        HStack {
            Text(L10n.s(title)).deskType(.body); Spacer()
            Toggle(L10n.s(title), isOn: Binding(get: { core.macBool(key, default: d) }, set: { core.put(key, $0 ? "true" : "false") })).toggleStyle(DeskSwitch(bare: true)).accessibilityLabel(L10n.s(title))
        }
    }
}

struct MacReminderTarget: Identifiable { let id: Int }

/// Dove suonano i promemoria che non sono del Diario, o perché qui non possono suonare. `one`: sotto il modulo di uno solo.
struct MacReminderPlace: View {
    let on: Bool
    var one = false
    @EnvironmentObject private var core: CoreStore
    @State private var access = NotificationAccess.allowed
    #if DEBUG
    /// Per il collaudo, che non chiede niente al sistema.
    static var pretend: NotificationAccess?
    #endif
    private static func here(_ core: CoreStore) -> Bool { core.get("settings.reminders.on_computer")["rings"].bool }
    /// Dopo aver acceso, spento o cambiato un promemoria. Il permesso si chiede solo accendendone uno che suona qui.
    static func changed(_ core: CoreStore, on: Bool) { MacHealthAlerts.changed(core, ask: on && here(core)) }

    var body: some View {
        let here = Self.here(core)
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.s(words(here))).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            if on, here, access == .undetermined { Button("Consenti le notifiche") { Task { _ = await MoreReminders.requestAccess(); await look(); MacHealthAlerts.changed(core) } }.buttonStyle(.deskLink) }
            if on, here, access == .denied { Button("Apri le impostazioni") { HealthReminders.openSettings() }.buttonStyle(.deskLink) }
        }
        .task(id: core.revision) { await look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }
    private func words(_ here: Bool) -> String {
        if !on { return "Spento, non arriva nessun avviso." }
        if !here { return one ? "Questo promemoria suona sul telefono collegato, non su questo Mac." : "Questi promemoria suonano sul telefono collegato, non su questo Mac." }
        switch access {
        case .denied: return "Le notifiche di WellCraft sono spente su questo Mac: l’avviso non può arrivare."
        case .undetermined: return "Per sentire i promemoria su questo Mac, consenti le notifiche."
        case .allowed where core.get("settings.reminders.on_computer")["others"].bool:
            return one ? "Questo promemoria suona su ogni computer collegato. Se colleghi un telefono, suona lì." : "Questi promemoria suonano su ogni computer collegato. Se colleghi un telefono, suonano lì."
        case .allowed: return one ? "Questo promemoria suona su questo Mac. Se colleghi un telefono, suona lì." : "Questi promemoria suonano su questo Mac. Se colleghi un telefono, suonano lì."
        }
    }
    private func look() async {
        #if DEBUG
        if let p = Self.pretend { access = p; return }
        #endif
        access = JournalReminders.testing ? .allowed : await MoreReminders.access()
    }
}

struct MacReminderForm: View {
    @EnvironmentObject private var core: CoreStore
    let id: Int
    let close: () -> Void
    @State private var kind = "custom"
    @State private var title = ""
    @State private var time = Date()
    @State private var days: Set<Int> = []
    @State private var body_ = ""
    @State private var lead = 0
    @State private var enabled = true
    @State private var loaded = false
    private let kinds = [("training", "Allenamento"), ("nutrition", "Nutrizione"), ("appointment", "Appuntamento"), ("backup", "Copia dei dati"), ("custom", "Altro")]
    private let names = ["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(id == 0 ? L10n.s("Nuovo promemoria") : L10n.s("Modifica promemoria"))).deskType(.big, .semibold)
            DeskForm {
                Picker("Tipo", selection: $kind) { ForEach(kinds, id: \.0) { Text(L10n.kind($0.1)).tag($0.0) } }.deskRow("Tipo", menu: true)
                TextField("Titolo", text: $title, prompt: Text("")).deskRow("Titolo")
                DatePicker("Ora", selection: $time, displayedComponents: .hourAndMinute).deskRow("Ora")
                HStack { ForEach(0..<7, id: \.self) { d in Toggle(L10n.s(names[d]), isOn: Binding(get: { days.contains(d + 1) }, set: { if $0 { days.insert(d + 1) } else { days.remove(d + 1) } })).toggleStyle(DeskChip()) } }
                Text(L10n.s(days.isEmpty ? L10n.s("Senza giorni scelti vale ogni giorno.") : "")).deskType(.note).foregroundStyle(DeskSub())
                TextField("Testo", text: $body_, axis: .vertical).lineLimit(1...3).deskRow("Testo", multiline: true)
                if kind == "appointment" || kind == "backup" { DeskStep(String(localized: "Anticipo: \(lead) giorni"), value: $lead, in: 0...30) }
                Toggle("Acceso", isOn: $enabled)
            }
            if enabled { MacReminderPlace(on: core.macBool("reminders.enabled", default: true), one: true) }
            HStack { Spacer(); Button("Annulla", action: close); Button("Salva", action: save).buttonStyle(.deskPrimary).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.deskDraft([kind, title, "\(time)", "\(days.sorted())", body_, "\(lead)", "\(enabled)"]).deskSheet(width: 520, pad: 24)
        .onAppear {
            guard !loaded, id != 0 else { return }
            let r = core.get("settings.reminders.get", ["id": id])
            kind = r["kind"].str; title = r["title"].str; body_ = r["body"].str; lead = r["lead_days"].int ?? 0; enabled = r["enabled"].bool
            days = Set(r["weekdays"].str.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
            let f = DateFormatter(); f.dateFormat = "HH:mm"; time = f.date(from: r["time"].str) ?? Date(); loaded = true
        }
    }
    private func save() {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"
        var a: [String: Any] = ["kind": kind, "title": title, "time": f.string(from: time), "enabled": enabled, "weekdays": days.sorted().map(String.init).joined(separator: ","), "body": body_]
        if kind == "appointment" || kind == "backup" { a["lead_days"] = lead }
        if id != 0 { a["id"] = id }
        if core.perform("settings.reminders.save", a) != nil { MacReminderPlace.changed(core, on: enabled); close() }
    }
}
#endif

/// Campo di testo di un'impostazione: salva con Invio o quando si esce dal campo.
struct MacSettingText: View {
    let key: String
    var fallback = ""
    @EnvironmentObject private var core: CoreStore
    @State private var value = ""
    @FocusState private var focus: Bool
    var body: some View {
        TextField("", text: $value).textFieldStyle(DeskFieldStyle()).frame(width: 170).multilineTextAlignment(.trailing).focused($focus)
            .onSubmit(save).onAppear { value = effective }
            .onChange(of: focus) { _, f in if !f { save() } }
    }
    /// Il valore che vale davvero: quello scritto, o il predefinito del nucleo.
    private var effective: String { core.setting(key).isEmpty ? fallback : core.setting(key) }
    private func save() {
        guard value != effective else { return }
        if value.isEmpty || value == fallback { core.perform("settings.delete", ["key": key]) } else { core.put(key, value) }
    }
}
