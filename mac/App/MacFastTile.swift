import SwiftUI

// Digiuno: un riquadro suo, separato dall'acqua. Solo orari e tempo che manca: nessuna soglia, nessun conteggio di giorni riusciti.

/// Accende e spegne la finestra dei pasti. Da spenta gli orari restano nel nucleo, e il riquadro resta dov'è.
@MainActor enum FastSwitch {
    static let widget = "digiuno"
    static func read(_ core: CoreStore) -> J { core.get("nutrition.fast.get", ["time": core.nowTime]) }
    @discardableResult static func on(_ core: CoreStore, _ from: String, _ to: String, remind: Bool? = nil) -> Bool {
        var a: [String: Any] = ["from": from, "to": to]
        if let remind { a["remind"] = remind }
        guard core.perform("nutrition.fast.set", a) != nil else { return false }
        // Chi lo accende da «Nascosti» lo vuole vedere.
        place(core) { $0.hidden.remove(widget) }
        reminders(core); return true
    }
    static func off(_ core: CoreStore) {
        guard core.perform("nutrition.fast.set", ["off": true]) != nil else { return }
        // Spento torna fra quelli da aggiungere: chi lo spegne dal riquadro deve poterlo riaccendere lì, senza che si sposti.
        place(core) { if !$0.hidden.contains(widget) { $0.added = ($0.added ?? []).union([widget]) } }
        reminders(core)
    }
    private static func place(_ core: CoreStore, _ edit: (inout DeskLayout) -> Void) {
        let widgets = MacNutritionPage.widgets(goal: core.get("nutrition.week", ["date": core.today])["goal"])
        var l = DeskBoards.shared.layout(MacNutritionPage.board, widgets); let was = l
        edit(&l)
        if l != was { DeskBoards.shared.change(MacNutritionPage.board, widgets) { $0 = l } }
    }
    /// Gli avvisi sono del telefono: seguono gli orari di adesso.
    private static func reminders(_ core: CoreStore) {
        #if os(iOS)
        let f = read(core), on = f["enabled"].bool && f["remind"].bool, from = f["from"].str, to = f["to"].str
        Task { await NutFastReminders.sync(on: on, from: from, to: to) }
        #endif
    }
}

struct MacFastTile: View {
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var hours = false

    var body: some View {
        let phone = DeskTouch.least > 0, below = phone && cell.span == .wide, wide = !phone && cell.inside > 520
        DeskTile(icon: "timer", title: "Digiuno", area: .nutrition, action: ("Orari", "Orari del digiuno", { hours = true })) {
            // Il conto scorre da solo.
            TimelineView(.everyMinute) { _ in
                let t = CraftTheme(dark: scheme == .dark), f = FastSwitch.read(core)
                let shape = below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                shape {
                    now(f, t, phone: phone).frame(maxWidth: wide ? 280 : .infinity, alignment: .leading)
                    if wide || below { days(t, most: phone ? 7 : min(7, max(1, cell.rows(20)))).frame(maxWidth: .infinity, alignment: .topLeading) }
                }
            }
        }
        .deskUnfold(isPresented: $hours, .inside(least: 230), title: "Digiuno") { MacFastSheet { hours = false } }
    }

    private func now(_ f: J, _ t: CraftTheme, phone: Bool) -> some View {
        let on = f["enabled"].bool, from = f["from"].str, to = f["to"].str, left = f["minutes_left"].int ?? 0
        let title = !on ? L10n.s("Spento") : f["eating"].bool ? String(localized: "Si mangia fino alle \(to)") : String(localized: "Digiuno fino alle \(from)")
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).deskType(.big, .semibold).tracking(-0.6).monospacedDigit().lineLimit(phone ? 2 : 1).minimumScaleFactor(0.75)
            if on { Text("Mancano \(Self.span(left))").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            if !from.isEmpty { Text("Si mangia dalle \(from) alle \(to)").deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
            else { Text("Scegli da che ora a che ora mangi.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: phone ? 6 : 0)
            Group {
                if on { Button("Spegni") { FastSwitch.off(core) }.accessibilityLabel("Spegni il digiuno") }
                else { Button("Accendi") { if from.isEmpty { hours = true } else { FastSwitch.on(core, from, to) } }.accessibilityLabel("Accendi il digiuno") }
            }.buttonStyle(.deskLink)
        }
    }
    static func span(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min" }

    /// Gli orari dei pasti degli ultimi giorni, come sono stati registrati.
    private func days(_ t: CraftTheme, most: Int) -> some View {
        let list = core.get("nutrition.fast.history", ["date": core.today, "days": most])["days"].array
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(list, id: \.["date"].str) { d in
                let day = d["date"].str, times = d["times"].array.map(\.str)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(day == core.today ? L10n.s("oggi") : NutritionWords.weekday(day, "EEE d")).foregroundStyle(t.sub).frame(minWidth: 52, alignment: .leading)
                    Text(verbatim: times.isEmpty ? "—" : times.joined(separator: " · ")).lineLimit(DeskTouch.least > 0 ? nil : 1)
                }.deskType(.note).monospacedDigit()
                .accessibilityElement(children: .ignore).accessibilityLabel(NutritionWords.weekday(day))
                .accessibilityValue(times.isEmpty ? L10n.s("Nessun orario") : String(localized: "Pasti alle \(times.joined(separator: ", "))"))
            }
        }
    }
}

/// Da che ora a che ora si mangia. Sul telefono anche gli avvisi all'apertura e alla chiusura.
struct MacFastSheet: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var from = "12:00"
    @State private var to = "20:00"
    @State private var remind = false
    @State private var loaded = false
    @State private var note: String?
    @State private var was: [String] = []

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), on = FastSwitch.read(core)["enabled"].bool
        VStack(alignment: .leading, spacing: 12) {
            Text("Orari in cui mangi").deskType(.head, .semibold).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                field("Dalle", $from)
                Text("alle").foregroundStyle(t.sub).accessibilityHidden(true)
                field("Alle", $to)
            }
            #if os(iOS)
            Toggle(isOn: Binding(get: { remind }, set: { ask($0) })) {
                VStack(alignment: .leading, spacing: 0) { Text("Avvisami").deskType(.body); Text("All'apertura e alla chiusura").deskType(.note).foregroundStyle(t.sub) }
            }.toggleStyle(DeskSwitch())
            #endif
            if let note { Text(L10n.s(note)).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Annulla", action: close).deskCancel()
                Button(L10n.s(on ? "Salva" : "Accendi"), action: save).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction)
            }
        }.deskUnsaved(loaded && was != [from, to, "\(remind)"]).deskSheet(width: 360, pad: 24, inside: 420)
        .onAppear {
            guard !loaded else { return }
            let f = FastSwitch.read(core)
            if !f["from"].str.isEmpty { from = f["from"].str; to = f["to"].str }
            remind = f["remind"].bool; was = [from, to, "\(remind)"]; loaded = true
        }
    }
    @ViewBuilder private func field(_ name: LocalizedStringKey, _ value: Binding<String>) -> some View {
        #if os(iOS)
        DatePicker(name, selection: Binding(get: { Self.clock.date(from: value.wrappedValue) ?? Date() }, set: { value.wrappedValue = Self.clock.string(from: $0) }), displayedComponents: .hourAndMinute).labelsHidden()
        #else
        TextField(name, text: value).textFieldStyle(DeskFieldStyle()).labelsHidden().deskWidth(70).onSubmit(save).accessibilityLabel(name)
        #endif
    }
    #if os(iOS)
    private static let clock: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"; return f }()
    /// L'avviso si accende solo se il telefono dà il permesso.
    private func ask(_ on: Bool) {
        guard on else { remind = false; return }
        Task { if await NutFastReminders.request() { remind = true; note = nil } else { note = "Le notifiche sono spente per WellCraft: si accendono nelle Impostazioni del dispositivo." } }
    }
    #endif
    /// «9:30» si scrive anche senza lo zero.
    private static func hour(_ s: String) -> String? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ".", with: ":").split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return String(format: "%02d:%02d", p[0], p[1])
    }
    private func save() {
        guard let a = Self.hour(from), let b = Self.hour(to), a != b else { note = "Scrivi due orari diversi, per esempio 12:00 e 20:00."; return }
        #if os(iOS)
        let ok = FastSwitch.on(core, a, b, remind: remind)
        #else
        let ok = FastSwitch.on(core, a, b)
        #endif
        if ok { was = [from, to, "\(remind)"]; close() }
    }
}
