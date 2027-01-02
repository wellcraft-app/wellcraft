import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Piano alimentare del nutrizionista e calcolo del fabbisogno. Comandi `nutrition.plan.*`, `profile.*`, `energy*`:
// i valori (BMR, dispendio, obiettivo) li calcola il nucleo, qui si mostrano.

struct MacPlanView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var swapping: Int?
    @State private var selection: Set<String> = []
    @State private var message: String?
    @State private var importPreview: (J, [String: Any])?
    @State private var asked: PlanLog?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let anchor = MacFmt.shift(core.today, days: nav.weekOffset * 7)
        let plan = core.get("nutrition.plan.get", ["date": anchor, "scope": "week"])
        let items = plan["items"].array
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Toggle("Piano acceso", isOn: Binding(get: { plan["enabled"].bool }, set: { core.perform("nutrition.plan.set_enabled", ["enabled": $0]) })).disabled(!plan["has_plan"].bool)
                if !CraftStore.hidesUnfinished { Toggle("Condividi i pasti con chi lo ha scritto", isOn: Binding(get: { plan["share_diary"].bool }, set: { core.perform("nutrition.plan.set_share", ["share": $0]) })).disabled(!plan["has_plan"].bool) }
                Spacer()
                if let a = plan["author"].string { Text("\(a)" + (plan["updated"].string.map { String(localized: " · aggiornato \(MacFmt.date($0))") } ?? "")).deskType(.note).foregroundStyle(t.sub) }
                AIWrittenMark(by: plan["written_by"].string)
            }.deskType(.note).padding(.horizontal, 24).padding(.vertical, 12)
            if plan["has_plan"].bool && !plan["enabled"].bool {
                HStack(spacing: 10) {
                    Image(systemName: "pause.circle").foregroundStyle(t.sub).accessibilityHidden(true)
                    Text("Il piano è spento: non compare in Oggi e non conta nei pasti. Qui lo vedi come anteprima.").deskType(.note)
                    Spacer()
                    Button("Accendi il piano") { core.perform("nutrition.plan.set_enabled", ["enabled": true]) }
                }.padding(.horizontal, 16).padding(.vertical, 10).background(t.surface, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 16)
            }
            actionBar(items, t)
                .deskBelow(isPresented: Binding(get: { swapping != nil }, set: { if !$0 { swapping = nil } }), title: "Sostituisci l'alimento") { swap }
                .deskBelow(item: Binding(get: { importPreview.map { P(id: "p", r: $0.0, args: $0.1) } }, set: { if $0 == nil { importPreview = nil } }), title: "Importa il piano") { p in incoming(p) }
                .padding(.trailing, 16)
            // Anche con la tastiera o «Seleziona tutto» contano solo le voci: il nome di un pasto non è una voce da registrare.
            List(selection: Binding(get: { selection }, set: { new in selection = new.intersection(items.map(\.id)) })) {
                ForEach(Self.ordered(items.map { $0["date"].str }), id: \.self) { day in
                    let ofDay = items.filter { $0["date"].str == day }
                    Section(L10n.s(MacFmt.longDate(day).prefix(1).uppercased() + MacFmt.longDate(day).dropFirst())) {
                        ForEach(Self.ordered(ofDay.map { $0["meal"].str }), id: \.self) { meal in
                            let rows = ofDay.filter { $0["meal"].str == meal }
                            HStack(spacing: 8) {
                                Text(L10n.s(meal)).deskType(.body, .semibold)
                                Text(L10n.s(rows.first?["time"].str ?? "")).deskType(.note).monospacedDigit().foregroundStyle(t.sub)
                                Spacer()
                            }.padding(.top, 4).selectionDisabled() // il titolo del pasto non è una voce: sceglierlo non registrava niente
                            ForEach(rows) { i in
                                HStack {
                                    Text(L10n.s(i["name"].str)).foregroundStyle(i["food_id"].isNull || selection.contains(i.id) ? AnyShapeStyle(DeskSub()) : AnyShapeStyle(t.ink))
                                    Spacer()
                                    Text("\(MacFmt.number(i["grams"].double)) g").monospacedDigit().foregroundStyle(DeskSub())
                                }.padding(.leading, 14).deskSelected(selection.contains(i.id)).tag(i.id)
                            }
                        }
                    }
                }
            }
            .deskList().padding(.trailing, 16)
            .contextMenu(forSelectionType: String.self) { ids in
                if ids.count == 1, let id = ids.first.flatMap(Int.init) { Button("Sostituisci l'alimento…") { swapping = id } }
                if !ids.isEmpty { Button("Registra fra i pasti") { log(ids, items) } }
            } primaryAction: { ids in if ids.count == 1 { swapping = ids.first.flatMap(Int.init) } }
            .overlay { if items.isEmpty { emptyWeek(plan, t) } }
        }
        .background(MacStyle.window)
        // «Sostituisci» riguarda una riga di questa settimana: cambiandola si chiude.
        .onChange(of: nav.weekOffset) { swapping = nil }
        .confirmationDialog("Registrare fra i pasti?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked) { a in
            Button("Registra e togli") { write(a) }
            Button("Annulla", role: .cancel) {}
        } message: { a in Text(verbatim: PlanLog.text(a.gone)) }
        .deskBar {
            Button { nav.weekOffset -= 1 } label: { Image(systemName: "chevron.left") }.help(L10n.s("Settimana precedente")).accessibilityLabel("Settimana precedente")
            if nav.weekOffset != 0 { Button { nav.weekOffset = 0 } label: { Label("Questa settimana", systemImage: "calendar") } }
            Button { nav.weekOffset += 1 } label: { Image(systemName: "chevron.right") }.help(L10n.s("Settimana successiva")).accessibilityLabel("Settimana successiva")
            Button { chooseFile() } label: { Label("Importa il piano", systemImage: "square.and.arrow.down") }
            NutMore()
        }
    }
    private var swap: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sostituisci l'alimento").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
            MacFoodPicker(single: true) { picks in
                guard let p = picks.first, core.perform("nutrition.plan.swap", ["id": swapping ?? 0, "food_id": p.id, "grams": p.grams]) != nil else { return false }
                swapping = nil; return true
            }
            HStack { Spacer(); DeskLeaveButton { swapping = nil } }
        }.deskSheet(width: 400, pad: 16, inside: 640)
    }
    private func incoming(_ p: P) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Text("Importa il piano").deskType(.big, .semibold)
                Text("\(p.r["count"].int ?? 0) alimenti in \(p.r["days"].int ?? 0) giorni.").deskType(.note).monospacedDigit()
                if let prev = p.r["previous_author"].string { Text("Sostituisce il piano di \(prev) (\(p.r["replaced"].int ?? 0) voci).").deskType(.note) }
                if !p.r["unknown"].array.isEmpty { Text(L10n.s("Non in catalogo: ") + p.r["unknown"].array.map { $0.str }.joined(separator: ", ")).deskType(.note).foregroundStyle(DeskSub()) }
                HStack { Spacer()
                    Button("Annulla") { importPreview = nil }
                    Button("Importa") { var a = p.args; a["preview"] = false; core.perform("nutrition.plan.import", a); importPreview = nil }.buttonStyle(.deskPrimary)
                }
            }.deskSheet(width: 460, pad: 20)
    }
    /// Settimana più vicina (in avanti o indietro, fino a un anno) che ha pasti nel piano.
    private func nearestWeek() -> Int? {
        for d in 1...52 {
            for off in [nav.weekOffset + d, nav.weekOffset - d] {
                let a = MacFmt.shift(core.today, days: off * 7)
                if !core.get("nutrition.plan.get", ["date": a, "scope": "week"])["items"].array.isEmpty { return off }
            }
        }
        return nil
    }

    /// Chiavi nell'ordine in cui compaiono, senza doppioni.
    private static func ordered(_ keys: [String]) -> [String] { var seen = Set<String>(); return keys.filter { seen.insert($0).inserted } }

    private func actionBar(_ items: [J], _ t: CraftTheme) -> some View {
        // Solo ciò che si vede: una riga scelta in un'altra settimana non si sostituisce né si registra da qui.
        let selection = selection.intersection(items.map(\.id))
        return HStack(spacing: 12) {
            Text(L10n.s(selection.isEmpty ? L10n.s("Seleziona una o più righe per agire sui pasti.") : selection.count == 1 ? L10n.s("1 selezionata") : String(localized: "\(selection.count) selezionate"))).deskType(.note).foregroundStyle(t.sub)
            if let message { Text(L10n.s(message)).deskType(.note).foregroundStyle(t.sub) }
            Spacer()
            Button("Sostituisci…") { swapping = selection.first.flatMap(Int.init) }.disabled(selection.count != 1)
            Button("Registra fra i pasti") { log(selection, items) }.disabled(selection.isEmpty)
        }.padding(.horizontal, 12).padding(.vertical, 6)
    }

    /// Registra i pasti (giorno e pasto) delle righe scelte.
    private func log(_ ids: Set<String>, _ items: [J]) {
        var seen = Set<String>(), days: [(date: String, meal: String?)] = []
        for i in items where ids.contains(i.id) && seen.insert(i["date"].str + "|" + i["meal"].str).inserted { days.append((i["date"].str, i["meal"].str)) }
        do {
            let gone = try days.flatMap { try PlanLog.removes(core, $0.date, meal: $0.meal) }
            let all = PlanLog(days: days, gone: Set(gone).sorted())
            message = nil
            if gone.isEmpty { write(all) } else { asked = all }
        } catch { message = error.localizedDescription }
    }

    private func write(_ p: PlanLog) {
        var total = 0, left: [String] = []
        for d in p.days {
            // Il motivo lo dice l'avviso.
            guard let r = core.perform("nutrition.plan.log", ["date": d.date, "meal": d.meal ?? ""]) else { message = total > 0 ? String(localized: "Registrati \(total) alimenti fra i pasti.") : nil; return }
            total += r["logged"].int ?? 0
            for n in r["skipped"].array.map({ L10n.s($0.str) }) where !left.contains(n) { left.append(n) }
        }
        message = PlanLog.said(total, left)
    }

    @ViewBuilder private func emptyWeek(_ plan: J, _ t: CraftTheme) -> some View {
        if plan["has_plan"].bool {
            let near = nearestWeek()
            VStack(spacing: 14) {
                MacEmptyState(icon: "list.clipboard", title: "Nessun pasto in questa settimana", text: near == nil ? L10n.s("Cambia settimana con le frecce.") : L10n.s("Il piano ha pasti in un'altra settimana."))
                if let near { Button("Vai alla settimana del piano") { nav.weekOffset = near }.buttonStyle(.deskPrimary).padding(.bottom, 60) }
            }
        } else {
            MacEmptyState(icon: "list.clipboard", title: "Nessun piano", text: "Importa un piano alimentare da un file JSON.")
        }
    }
    private struct P: Identifiable { let id: String; let r: J; let args: [String: Any] }

    private func chooseFile() {
#if os(macOS)
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]; p.allowsMultipleSelection = false
        if p.runModal() == .OK, let url = p.url { read(url) }
#else
        PhoneFiles.pick([.json]) { if let u = $0.first { read(u) } }
#endif
    }
    private func read(_ url: URL) {
        guard let data = try? Data(contentsOf: url),
              var a = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { message = "Il file non è un JSON del piano."; return }
        a["preview"] = true
        if let r = core.perform("nutrition.plan.import", a) { a["preview"] = false; importPreview = (r, a) }
    }
}

/// Calcolo del fabbisogno e dispendio adattivo: da mettere nella vista Obiettivi.
struct MacNeedsCards: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var height = 0.0
    @State private var birth = 0
    @State private var sex = "M"
    @State private var activity = 1.4
    @State private var weekly = 0.0
    @State private var loaded = false
    @State private var message: String?
    var apply: (Double) -> Void

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let profile = core.get("nutrition.profile.get")
        let energy = core.get("nutrition.energy", ["date": core.today])
        let adaptive = core.get("nutrition.energy.adaptive", ["date": core.today])
        Group {
            MacCard(title: "Fabbisogno", icon: "function", area: .nutrition) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow { Text("Altezza"); TextField("", value: $height, format: .number).accessibilityLabel("Altezza").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing); Text("cm").foregroundStyle(t.sub) }
                    GridRow { Text("Anno di nascita"); TextField("", value: $birth, format: .number.grouping(.never)).accessibilityLabel("Anno di nascita").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing); Text("") }
                    GridRow { Text("Sesso"); DeskPick { Picker("Sesso", selection: $sex) { Text("Uomo").tag("M"); Text("Donna").tag("F") } }; Text("") }
                    GridRow { Text("Attività"); TextField("", value: $activity, format: .number).accessibilityLabel("Attività").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing); Text(L10n.isItalian ? "1,2 – 2,0" : "1.2 – 2.0").foregroundStyle(t.sub) }
                    GridRow { Text("Variazione di peso"); TextField("", value: $weekly, format: .number).accessibilityLabel("Variazione di peso").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing); Text("kg a settimana").foregroundStyle(t.sub) }
                }.deskType(.body)
                HStack {
                    Button("Salva il profilo") {
                        // Un profilo che c'è e non si è letto non si copre con i valori di partenza.
                        guard loaded || (try? core.read("nutrition.profile.get"))?.isNull == true else { message = CoreStore.unread; return }
                        var a: [String: Any] = ["height_cm": height, "sex": sex, "activity": activity, "weekly_change_kg": weekly]
                        if birth > 0 { a["birth_year"] = birth }
                        message = core.perform("nutrition.profile.set", a) != nil ? L10n.s("Profilo salvato") : nil
                    }
                    if let message { Text(L10n.s(message)).deskType(.note).foregroundStyle(t.sub) }
                }
                if energy.isNull { Text("Con altezza, anno di nascita e un peso registrato il nucleo calcola il fabbisogno.").deskType(.note).foregroundStyle(t.sub) }
                else {
                    Divider()
                    Text("Peso \(MacFmt.number(energy["weight_kg"].double)) kg · metabolismo basale \(MacFmt.number(energy["bmr"].double)) · fabbisogno \(MacFmt.number(energy["tdee"].double)) kcal").deskType(.note).monospacedDigit()
                    Text("Con la variazione scelta: \(MacFmt.number(energy["target_kcal"].double)) kcal al giorno (\(MacFmt.number(energy["delta_kcal"].double)))").deskType(.body, .semibold).monospacedDigit()
                    Button("Usa \(MacFmt.number(energy["target_kcal"].double)) kcal come obiettivo") { apply(energy["target_kcal"].double ?? 0) }
                }
            }
            MacCard(title: "Dispendio che si adatta", icon: "chart.line.uptrend.xyaxis", area: .nutrition) {
                if adaptive["enough"].bool {
                    Text("\(MacFmt.number(adaptive["expenditure_kcal"].double)) kcal al giorno").deskType(.big, .semibold).monospacedDigit()
                    Text("Fra \(MacFmt.number(adaptive["low_kcal"].double)) e \(MacFmt.number(adaptive["high_kcal"].double)) · media assunta \(MacFmt.number(adaptive["average_kcal"].double)) kcal · peso \(MacFmt.number(adaptive["weekly_change_kg"].double, 2)) kg a settimana").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    if let target = adaptive["target_kcal"].double { Button("Usa \(MacFmt.number(target)) kcal come obiettivo") { apply(target) } }
                } else {
                    Text("Servono più giorni registrati e più pesate: finora \(adaptive["logged_days"].int ?? 0) giorni e \(adaptive["weighings"].int ?? 0) pesate.").deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                }
            }
        }
        .onAppear { if !loaded, !profile.isNull { height = profile["height_cm"].double ?? 0; birth = profile["birth_year"].int ?? 0; sex = profile["sex"].str.isEmpty ? "M" : profile["sex"].str; activity = profile["activity"].double ?? 1.4; weekly = profile["weekly_change_kg"].double ?? 0; loaded = true } }
    }
}
