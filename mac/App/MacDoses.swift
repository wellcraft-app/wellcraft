#if os(macOS) || !WC_STORE
import SwiftUI

// «Da prendere oggi»: ciò che la persona ha scritto per oggi, in ordine di orario, e un tocco per segnare «Preso». Comandi `health.medicines.day`,
// `mark`, `unmark`, `history`. Si mostrano solo fatti: ciò che non è segnato resta vuoto, senza parole, colori o conti.

@MainActor enum Doses {
    /// Il riquadro c'è se c'è qualcosa in corso, o se oggi è già stato segnato qualcosa.
    static func exist(_ core: CoreStore) -> Bool { current(core) || !day(core, core.today).isEmpty }
    static func current(_ core: CoreStore) -> Bool { core.get("health.medicines.list", ["today": core.today]).array.contains { $0["active"].bool } }
    static func day(_ core: CoreStore, _ day: String) -> [J] { core.get("health.medicines.day", ["date": day]).array }

    /// `day` è il giorno che si sta guardando: se passa la mezzanotte fra lo sguardo e il tocco, vale quello.
    static func mark(_ core: CoreStore, _ d: J, _ day: String) {
        var a: [String: Any] = ["id": d["id"].int ?? 0, "date": day, "today": max(day, core.today), "taken_at": HealthFmt.nowISO(core)]
        if !d["time"].str.isEmpty { a["time"] = d["time"].str }
        if core.perform("health.medicines.mark", a) != nil { MacHealthAlerts.changed(core) }
    }
    static func unmark(_ core: CoreStore, _ m: J) {
        if core.perform("health.medicines.unmark", ["mark_id": m["id"].int ?? 0]) != nil { MacHealthAlerts.changed(core) }
    }
    static func kind(_ d: J) -> String { L10n.s(d["kind"].str == "supplement" ? "Integratore" : "Farmaco") }
    static func note(_ d: J) -> String { [kind(d), MedicineText.dose(d)].filter { !$0.isEmpty }.joined(separator: " · ") }
}

// MARK: - Riquadro

struct HealthDosesTile: View {
    let cell: DeskCell
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var every = false

    /// Una riga: la stessa voce torna a ogni suo orario.
    private struct Row: Identifiable { let d: J; var id: String { "\(d["id"].int ?? 0)|\(d["time"].str)" } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), day = core.today, all = Doses.day(core, day).map { Row(d: $0) }
        let wide = cell.inside > 560, most = cell.span == .wide ? 16 : 8
        let rows = every ? all : Array(all.prefix(most)), half = wide ? (rows.count + 1) / 2 : rows.count
        DeskTile(icon: "check", title: "Da prendere oggi", area: .health, action: (title: "Aggiungi", spoken: "Aggiungi un farmaco o un integratore", run: { ask(.medicine(0)) })) {
            VStack(alignment: .leading, spacing: 0) {
                if all.isEmpty { empty(t) }
                HStack(alignment: .top, spacing: 30) {
                    column(rows.prefix(half), day)
                    if wide, rows.count > half { column(rows.dropFirst(half), day) }
                }
                Spacer(minLength: 4)
                DeskLinks {
                    if all.count > most {
                        Button(every ? L10n.s("Mostra meno") : String(localized: "Mostra tutto (\(all.count))")) { withAnimation(CraftMotion.animation(.content)) { every.toggle() } }
                    }
                    Button("Giorni e orari segnati") { ask(.doses(0)) }
                }.buttonStyle(.deskLink)
            }
        }
        // Con l'app aperta a mezzanotte il riquadro passa al giorno nuovo. L'avviso del sistema può arrivare da un altro thread.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in core.refresh() }
    }
    @ViewBuilder private func empty(_ t: CraftTheme) -> some View {
        if Doses.current(core) { Text("Per oggi non c’è niente di scritto.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6) }
        else { DeskInvite(text: "Scrivi che cosa prendi, con le tue parole.", said: "Aggiungi un farmaco o un integratore") { ask(.medicine(0)) }.padding(.bottom, 6) }
    }
    private func column(_ rows: ArraySlice<Row>, _ day: String) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                if i > 0 { DeskLine() }
                if r.d["time"].str.isEmpty { DoseFree(d: r.d, day: day) } else { DoseTimed(d: r.d, day: day) }
            }
        }.frame(maxWidth: .infinity, alignment: .top)
    }
}

/// Il cerchio di una dose: vuoto, o pieno con la spunta nel colore dell'area.
private struct DoseRing: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ZStack {
            Circle().strokeBorder(t.sub.opacity(0.7), lineWidth: 1.5)
            if on {
                Circle().fill(t.accent(.health)).overlay { CraftIcon(name: "tick", size: 14).foregroundStyle(t.dark ? Color(hex: 0x12151A) : .white) }.transition(.opacity)
            }
        }.frame(width: 24, height: 24).accessibilityHidden(true)
    }
}

/// Con un orario: tutta la riga segna, un altro tocco toglie il segno. L'altezza e le colonne non cambiano.
private struct DoseTimed: View {
    let d: J, day: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        // Con i caratteri molto grandi l'orario va sotto il nome, a sinistra.
        let big = DeskTouch.least > 0 && type.isAccessibilitySize
        let mark = d["marks"].array.first, at = mark.map { Fmt.time($0["taken_at"].str) }
        Button { if let mark { Doses.unmark(core, mark) } else { Doses.mark(core, d, day) } } label: {
            DeskPair {
                HStack(spacing: 12) {
                    DoseRing(on: mark != nil)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: d["name"].str).deskType(.body, .medium).deskName()
                        Text(verbatim: Doses.note(d)).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                    }.multilineTextAlignment(.leading)
                }.frame(maxWidth: .infinity, alignment: .leading)
            } second: {
                VStack(alignment: big ? .leading : .trailing, spacing: 1) {
                    Text(verbatim: d["time"].str).deskType(.body, .semibold).monospacedDigit()
                    // Il posto delle parole c'è già prima del tocco: il nome accanto non si stringe.
                    ZStack(alignment: big ? .leading : .trailing) {
                        Text("Preso alle \("00:00")").hidden()
                        if let at { Text("Preso alle \(at)").transition(.opacity) }
                    }.deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                }.fixedSize().padding(.leading, big ? 36 : 0)
            }.padding(.vertical, 7).frame(minHeight: 55).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle(scale: 1)).animation(CraftMotion.animation(.fade), value: at)
        .accessibilityLabel(Text(verbatim: [d["name"].str, Doses.note(d), d["time"].str].joined(separator: ", ")))
        .accessibilityValue(Text(verbatim: at.map { String(localized: "Preso alle \($0)") } ?? ""))
        .accessibilityHint(mark == nil ? L10n.s("Segna Preso") : L10n.s("Toglie il segno"))
        .accessibilityAddTraits(mark == nil ? [] : .isSelected)
    }
}

/// Senza orario: si segna quando si vuole, anche più volte. Ogni orario segnato si toglie con un tocco. Il comando c'è sempre: la riga non cresce al primo segno.
private struct DoseFree: View {
    let d: J, day: String
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), marks = d["marks"].array, name = d["name"].str
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).deskType(.body, .medium).deskName()
                Text(verbatim: Doses.note(d)).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            }
            LibFlow(spacing: 8) {
                Button { Doses.mark(core, d, day) } label: { pill(t.accent(.health).opacity(t.dark ? 0.24 : 0.12)) { CraftIcon(name: "plus", size: 13); Text("Preso ora") } }
                    .foregroundStyle(t.accent(.health)).accessibilityLabel(Text("Preso ora, \(name)"))
                ForEach(marks) { m in
                    let at = Fmt.time(m["taken_at"].str)
                    Button { Doses.unmark(core, m) } label: { pill(t.ink.opacity(t.dark ? 0.12 : 0.07)) { Text(verbatim: at).monospacedDigit(); CraftIcon(name: "x", size: 11).foregroundStyle(t.sub) } }
                        .accessibilityLabel(Text("Preso alle \(at), \(name)")).accessibilityHint(L10n.s("Toglie il segno")).transition(.opacity)
                }
            }.buttonStyle(CraftPressStyle())
        }
        .padding(.vertical, 9).padding(.leading, 36).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .contain)
        .animation(CraftMotion.animation(.content), value: marks.map(\.id))
    }
    private func pill<L: View>(_ fill: Color, @ViewBuilder _ label: () -> L) -> some View {
        HStack(spacing: 6) { label() }.deskType(.note, .medium).padding(.horizontal, 12).frame(minHeight: max(28, DeskTouch.least)).background(fill, in: Capsule()).contentShape(Capsule())
    }
}

// MARK: - Storico

/// I giorni e gli orari segnati di una voce. Un giorno senza segno ha solo la sua data.
struct DoseHistory: View {
    let id: Int
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskPanelToken) private var token
    @State private var picked: Int?
    @State private var shown = 30

    var body: some View {
        let all = core.get("health.medicines.list", ["today": core.today]).array, now = picked ?? (id != 0 ? id : all.first?["id"].int ?? 0)
        let marks = now == 0 ? [] : core.get("health.medicines.history", ["id": now]).array, days = Self.days(marks, today: core.today)
        let page = HealthPanel(title: "Giorni e orari segnati") { EmptyView() } content: {
            if all.count > 1 {
                Picker("Voce", selection: Binding(get: { now }, set: { picked = $0; shown = 30 })) { ForEach(all) { Text(verbatim: $0["name"].str).tag($0["id"].int ?? 0) } }.deskRow("Voce", menu: true).padding(.bottom, 6)
            } else if let one = all.first { Text(verbatim: one["name"].str).deskType(.body, .semibold).padding(.bottom, 6) }
            if days.isEmpty { DeskEmpty(text: "Quando segni «Preso», qui restano il giorno e l’orario.") }
            LazyVStack(spacing: 0) {
                ForEach(days.prefix(shown)) { x in
                    if x.id != days.first?.id { DeskLine() }
                    DeskPair(align: .firstTextBaseline) {
                        Text(verbatim: HealthFmt.weekdayShort(x.id)).deskType(.body).foregroundStyle(DeskSub()).monospacedDigit()
                    } second: {
                        VStack(alignment: .trailing, spacing: 3) { ForEach(x.marks) { Text(verbatim: Self.said($0)).deskType(.body).monospacedDigit() } }
                    }.frame(minHeight: 20).padding(.vertical, 8).accessibilityElement(children: .combine)
                }
            }
            if days.count > shown { Button("Mostra altri giorni") { shown += 60 }.buttonStyle(.deskLink).padding(.top, 8) }
        }
        Group {
            if token != nil { page } else {
                VStack(spacing: 0) { ScrollView { page.padding(20) }; HStack { Spacer(); Button("Chiudi", action: close).deskCancel() }.padding(16) }
            }
        }.foregroundStyle(CraftTheme(dark: scheme == .dark).ink).environment(\.deskArea, .health).deskSheet(width: 560, height: 620)
    }

    struct Day: Identifiable { let id: String, marks: [J] }
    /// Da oggi al primo giorno segnato, uno per uno, dal più recente. Dentro il giorno dal più vecchio.
    static func days(_ marks: [J], today: String) -> [Day] {
        let by = Dictionary(grouping: marks) { $0["date"].str }
        guard let first = by.keys.min(), let last = by.keys.max() else { return [] }
        let end = max(today, last)
        return (0...max(0, MacFmt.daysBetween(first, end))).map { n -> Day in
            let d = MacFmt.shift(end, days: -n)
            return Day(id: d, marks: Array((by[d] ?? []).reversed()))
        }
    }
    /// «08:00 · preso alle 08:07». Segnato dopo mezzanotte: anche il giorno del tocco.
    static func said(_ m: J) -> String {
        let at = m["taken_at"].str, time = Fmt.time(at)
        let when = at.hasPrefix(m["date"].str) ? String(localized: "preso alle \(time)") : String(localized: "preso il \(HealthFmt.shortDM(at)) alle \(time)")
        return m["time"].str.isEmpty ? when.capitalizedFirst : "\(m["time"].str) · \(when)"
    }
}
#endif
