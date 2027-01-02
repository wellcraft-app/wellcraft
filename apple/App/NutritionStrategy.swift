import SwiftUI

// Strategia: riepilogo della settimana, programma (calorie e macro per ogni giorno), obiettivo di peso e storico.
// I numeri li sceglie la persona: WellCraft li registra, li mostra e fa i conti, senza proporne. Comandi: nutrition.strategy.*,
// nutrition.goals.set_program, nutrition.weight_goals.*.

private let weekdayNames = ["Lunedì", "Martedì", "Mercoledì", "Giovedì", "Venerdì", "Sabato", "Domenica"]
private func kindTitle(_ k: String) -> String { ["lose": L10n.s("Perdere peso"), "gain": L10n.s("Prendere peso"), "maintain": L10n.s("Mantenere il peso")][k] ?? L10n.s("Peso") }

struct NutStrategyScreen: View {
    @Binding var section: NutSection
    /// Sul telefono si apre sopra la pagina di Nutrizione: serve «Indietro».
    var pushed = false
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var confirmReopen: J?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let s = core.nutGet("nutrition.strategy.get", ["date": core.today])
        NutScreen(title: "Nutrizione", large: !pushed, lead: pushed ? .back : .none, trailing: NutTrail(icon: "target", label: "Obiettivi e cosa vedere") { router.nutOpen("obiettivi") }) {
            NutSectionPicker(section: $section)
            checkin(s["checkin"], t)
            NutLabel("Programma")
            programCard(s["program"], t)
            NutLabel("Obiettivo di peso")
            weightCard(s["weight_goal"], t)
            let old = s["history"].array
            if !old.isEmpty {
                NutLabel("Obiettivi passati")
                NutCard { VStack(spacing: 0) { ForEach(Array(old.enumerated()), id: \.offset) { i, g in historyRow(g, t).nutTopRule(i > 0) } } }
            }
            NutCard {
                VStack(spacing: 0) {
                    NutRow(glyph: "doc", title: "Piano alimentare", detail: "Cosa mangiare nei prossimi giorni", chevron: true) { router.nutOpen("piano-guida") }
                    NutRow(glyph: "week", title: "Come si stima il dispendio", chevron: true) { router.nutOpen("calcolo") }.nutTopRule()
                }
            }
            NutNote("WellCraft calcola e suggerisce; tu confermi o cambi. Per una malattia segui il medico.", center: true)
        } dock: { NutSearchDock() }.home()
        .confirmationDialog("Riaprire questo obiettivo?", isPresented: Binding(get: { confirmReopen != nil }, set: { if !$0 { confirmReopen = nil } }), titleVisibility: .visible) {
            Button("Riapri") { if let id = confirmReopen?["id"].int { core.perform("nutrition.weight_goals.reopen", ["id": id, "date": core.today]) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Quello in corso, se c'è, si chiude oggi.") }
    }

    private func checkin(_ c: J, _ t: CraftTheme) -> some View {
        Button { router.nutOpen("controllo") } label: {
            HStack(spacing: 12) {
                NutGlyph(name: c["due"].bool ? "calendar" : "tick", size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Riepilogo della settimana").nutFont(17, .semibold).tracking(-0.3).foregroundStyle(t.ink)
                    Text(L10n.s(c["due"].bool ? L10n.s("Da vedere") : String(localized: "Visto \(c["days_since"].int == 0 ? "oggi" : Fmt.date(c["last"].str, .medium))"))).nutFont(13).foregroundStyle(t.sub)
                }
                Spacer(minLength: 4)
                CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
            }.padding(16).background(RoundedRectangle(cornerRadius: 22).fill(t.surface).shadow(color: t.nutShadow, radius: 5, y: 2))
        }.buttonStyle(CraftPressStyle())
    }

    private func programCard(_ p: J, _ t: CraftTheme) -> some View {
        let days = p["days"].array
        return NutCard(pad: true) {
            if days.isEmpty {
                Text("Nessun programma").nutFont(17, .semibold).tracking(-0.3)
                Text("Scegli quante calorie e quanti macro per ogni giorno della settimana.").nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                NutButton(title: "Crea il programma") { router.nutOpen("programma") }.padding(.top, 12)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(L10n.s(p["uniform"].bool ? L10n.s("Uguale tutti i giorni") : L10n.s("Diverso per giorno"))).nutFont(17, .semibold).tracking(-0.3)
                    Spacer()
                    Text("\(NutFormat.int(p["average_kcal"].double)) kcal in media").nutFont(13).foregroundStyle(t.sub)
                }
                NutProgramGrid(days: days, today: core.today).padding(.top, 14)
                if !p["written_by"].str.isEmpty { Text("Scritto da \(p["written_by"].str)").nutFont(13).foregroundStyle(t.sub).padding(.top, 10) }
                NutButton(title: "Modifica il programma", style: .ghost) { router.nutOpen("programma") }.padding(.top, 14)
            }
        }
    }

    @ViewBuilder private func weightCard(_ g: J, _ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            if g.isNull {
                Text("Nessun obiettivo in corso").nutFont(17, .semibold).tracking(-0.3)
                Text("Scegli il peso che vuoi raggiungere o mantenere, e il ritmo.").nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                NutButton(title: "Nuovo obiettivo") { router.nutOpen("peso-obiettivo") }.padding(.top, 12)
            } else {
                Text(L10n.s(kindTitle(g["kind"].str))).nutFont(15).foregroundStyle(t.sub)
                Text(L10n.s(Fmt.n(g["target_kg"].double, digits: 1) + " kg")).nutFont(34, .semibold).tracking(-1.3)
                if let p = g["progress"].double {
                    NutBar(value: p).padding(.top, 10)
                    HStack {
                        Text("Da \(Fmt.n(g["start_kg"].double, digits: 1))")
                        Spacer()
                        if let c = g["current_kg"].double { Text(L10n.s(g["reached"].bool ? String(localized: "Raggiunto: \(Fmt.n(c, digits: 1)) kg") : String(localized: "Ora \(Fmt.n(c, digits: 1)) kg"))) }
                    }.nutFont(13).foregroundStyle(t.sub).padding(.top, 6)
                } else if let c = g["current_kg"].double { Text("Ora \(Fmt.n(c, digits: 1)) kg").nutFont(13).foregroundStyle(t.sub) }
                VStack(spacing: 0) {
                    if let w = g["weekly_kg"].double, w > 0, g["kind"].str != "maintain" {
                        NutRow(title: "Ritmo", value: String(localized: "\(Fmt.n(w, digits: 2)) kg a settimana") + (g["weekly_pct"].double.map { " · \(Fmt.n($0, digits: 2)) %" } ?? ""), minHeight: 50).nutTopRule()
                    }
                    if let d = g["at_pace_on"].string { NutRow(title: "A questo ritmo", value: Fmt.date(d, .full), minHeight: 50).nutTopRule() }
                    NutRow(title: "Cominciato", value: Fmt.date(g["start_date"].str, .medium), minHeight: 50).nutTopRule()
                }.padding(.top, 12)
                HStack(spacing: 8) {
                    NutButton(title: "Modifica", style: .ghost) { router.nutOpen("peso-obiettivo", ["id": g.id]) }
                    NutButton(title: "Nuovo", style: .ghost) { router.nutOpen("peso-obiettivo") }
                }.padding(.top, 8)
            }
        }
    }

    private func historyRow(_ g: J, _ t: CraftTheme) -> some View {
        Button { confirmReopen = g } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(kindTitle(g["kind"].str))).nutFont(15, .medium).foregroundStyle(t.ink)
                    Text("\(Fmt.date(g["start_date"].str, .short)) – \(Fmt.date(g["ended_on"].str, .short))").nutFont(13).foregroundStyle(t.sub)
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(Fmt.n(g["start_kg"].double, digits: 1)) → \(g["end_kg"].double.map { Fmt.n($0, digits: 1) } ?? "—") kg").nutFont(15, .semibold).foregroundStyle(t.ink)
                    Text("traguardo \(Fmt.n(g["target_kg"].double, digits: 1)) kg").nutFont(13).foregroundStyle(t.sub)
                }
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Riapre l'obiettivo")
    }
}

/// Sette colonne, una per giorno: calorie in alto, poi proteine, grassi e carboidrati.
struct NutProgramGrid: View {
    let days: [J]
    let today: String
    var tap: ((Int) -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let top = max(days.compactMap { $0["kcal"].double }.max() ?? 1, 1)
        VStack(spacing: 0) {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let on = d["date"].str == today
                let total = max(1, 4 * (d["protein"].double ?? 0) + 9 * (d["fat"].double ?? 0) + 4 * (d["carbs"].double ?? 0))
                Button { tap?(i) } label: {
                    VStack(spacing: 5) {
                        Text(L10n.s(NutFormat.int(d["kcal"].double))).nutFont(13, .semibold).foregroundStyle(t.ink).lineLimit(1).minimumScaleFactor(0.7)
                        // L'altezza dice le calorie; i tre toni le quote di proteine, grassi e carboidrati.
                        let h = 132 * CGFloat((d["kcal"].double ?? 0) / top)
                        VStack(spacing: 2) {
                            part(d["protein"].double ?? 0, 4, total, h, 0.95, t, dark: true)
                            part(d["fat"].double ?? 0, 9, total, h, 0.55, t, dark: false)
                            part(d["carbs"].double ?? 0, 4, total, h, 0.25, t, dark: false)
                        }.frame(height: h).clipShape(RoundedRectangle(cornerRadius: 8))
                        Text(L10n.weekdayInitials[i]).nutFont(13, on ? .semibold : .regular).foregroundStyle(on ? t.ink : t.sub)
                            .frame(width: 24, height: 24).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? t.ink : .clear, lineWidth: 1.5))
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(CraftPressStyle(scale: 1)).disabled(tap == nil)
                    .accessibilityLabel("\(L10n.s(weekdayNames[i])): \(NutFormat.int(d["kcal"].double)) kcal, proteine \(NutFormat.int(d["protein"].double)), grassi \(NutFormat.int(d["fat"].double)), carboidrati \(NutFormat.int(d["carbs"].double)) grammi")
            }
        }.dynamicTypeSize(...DynamicTypeSize.xLarge)
        HStack(spacing: 12) {
            legend("Proteine", 0.95, t); legend("Grassi", 0.55, t); legend("Carboidrati", 0.25, t)
        }.padding(.top, 10).accessibilityHidden(true)
        }
    }
    private func part(_ g: Double, _ k: Double, _ total: Double, _ h: CGFloat, _ tone: Double, _ t: CraftTheme, dark: Bool) -> some View {
        let ph = max(0, (h - 4) * CGFloat(g * k / total))
        return Rectangle().fill(t.nutFood.opacity(tone)).frame(height: ph)
            .overlay { if ph > 17 { Text(L10n.s(NutFormat.int(g))).nutFont(13).foregroundStyle(dark ? (t.dark ? Color.black : .white) : t.ink).lineLimit(1).minimumScaleFactor(0.7) } }
    }
    private func legend(_ s: String, _ tone: Double, _ t: CraftTheme) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 3).fill(t.nutFood.opacity(tone)).frame(width: 10, height: 10); Text("\(s) (g)").nutFont(13).foregroundStyle(t.sub) }.lineLimit(1).minimumScaleFactor(0.8)
    }
}

// MARK: - Riepilogo della settimana

struct NutCheckinScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let s = core.nutGet("nutrition.strategy.get", ["date": core.today])
        let c = s["checkin"]
        NutScreen(title: "Riepilogo", lead: .close) {
            NutCard(pad: true) {
                Text("\(Fmt.date(c["from"].str, .short)) – \(Fmt.date(c["to"].str, .short))").nutFont(15).foregroundStyle(t.sub)
                Text("\(c["logged_days"].int ?? 0) giorni registrati su 7").nutFont(24, .semibold).tracking(-0.8)
                VStack(spacing: 0) {
                    NutRow(title: "Mangiato in media", value: c["average_kcal"].double.map { "\(NutFormat.int($0)) kcal" } ?? "—").nutTopRule()
                    NutRow(title: "Obiettivo in media", value: c["goal_kcal"].double.map { "\(NutFormat.int($0)) kcal" } ?? "—").nutTopRule()
                    NutRow(title: "Peso di fondo", value: trend(c)).nutTopRule()
                }.padding(.top, 12)
            }
            NutNote("Vuoi cambiare qualcosa per la settimana che viene? Se va bene così, tocca «Tieni tutto com'è».")
            NutCard {
                VStack(spacing: 0) {
                    NutRow(glyph: "week", title: "Cambia il programma", chevron: true) { done(); router.nutOpen("programma") }
                    NutRow(glyph: "scale", title: "Cambia l'obiettivo di peso", chevron: true) { done(); router.nutOpen("peso-obiettivo", ["id": s["weight_goal"].isNull ? nil : s["weight_goal"].id]) }.nutTopRule()
                }
            }
        } dock: { NutDock(solid: true) { NutButton(title: "Tieni tutto com'è") { if done() { router.nutBack() } } } }
    }
    @discardableResult private func done() -> Bool { core.perform("nutrition.strategy.checkin", ["date": core.today]) != nil }
    private func trend(_ c: J) -> String {
        guard let a = c["trend_from"].double, let b = c["trend_to"].double else { return "—" }
        return "\(Fmt.n(a, digits: 1)) → \(Fmt.n(b, digits: 1)) kg"
    }
}

// MARK: - Programma per giorno

/// Il programma che si sta scrivendo. «Uguale» e «Per giorno» hanno i loro numeri: passando dall'uno all'altro, e fino a quando si salva, non si perde niente.
struct NutProgramDraft: Equatable {
    struct Day: Equatable { var kcal = "", protein = "", carbs = "", fat = "" }
    private(set) var uniform: Bool
    var one: Day, days: [Day]
    /// Il lunedì da cui è partito «Uguale», e se i sette giorni hanno numeri propri.
    private var seed: Day, own: Bool
    init(_ l: [Day] = [], uniform: Bool = true) {
        days = (0..<7).map { l.indices.contains($0) ? l[$0] : Day() }
        one = days[0]; seed = days[0]; own = !uniform; self.uniform = uniform
    }
    mutating func show(uniform x: Bool) {
        guard x != uniform else { return }
        uniform = x
        if x {
            own = days.contains { $0 != days[0] }
            if !own || one == seed { one = days[0]; seed = one }
        } else if !own { days = Array(repeating: one, count: 7) }
    }
    func day(_ k: Int) -> Day { uniform ? one : days[k] }
}

struct NutProgramScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    private typealias Day = NutProgramDraft.Day
    @State private var draft = NutProgramDraft()
    /// I numeri di partenza, con tutte le cifre: chi salva senza toccarli non li arrotonda.
    @State private var was: [J] = []
    @State private var pick = 0
    private var uniform: Bool { draft.uniform }
    @State private var loaded = false
    @State private var message: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = uniform ? $draft.one : $draft.days[pick]
        NutScreen(title: "Programma", lead: .close) {
            NutChips(items: ["Uguale", "Per giorno"], selection: Binding(get: { uniform ? 0 : 1 }, set: { draft.show(uniform: $0 == 0) }))
            if !uniform {
                HStack(spacing: 4) {
                    ForEach(0..<7, id: \.self) { k in
                        let on = k == pick
                        Button { pick = k } label: {
                            VStack(spacing: 2) {
                                Text(L10n.s(String(weekdayNames[k].prefix(3)).lowercased())).nutFont(13).foregroundStyle(on ? t.nutFood : t.sub)
                                Text(L10n.s(draft.days[k].kcal.isEmpty ? "—" : draft.days[k].kcal)).nutFont(13, .semibold).foregroundStyle(t.ink).lineLimit(1).minimumScaleFactor(0.7)
                            }.frame(maxWidth: .infinity, minHeight: 52).background(RoundedRectangle(cornerRadius: 16).fill(t.surface))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(on ? t.nutFood : .clear, lineWidth: 1))
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(weekdayNames[k])).accessibilityAddTraits(on ? [.isSelected] : [])
                    }
                }.dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            NutLabel(uniform ? L10n.s("Tutti i giorni") : L10n.s(weekdayNames[pick]))
            NutCard {
                VStack(spacing: 0) {
                    row("Energia", day.kcal, "kcal")
                    row("Proteine", day.protein, "g").nutTopRule()
                    row("Carboidrati", day.carbs, "g").nutTopRule()
                    row("Grassi", day.fat, "g").nutTopRule()
                }
            }
            let sum = energy(day.wrappedValue)
            if sum > 0 { NutNote(String(localized: "La somma dei macro è \(NutFormat.int(sum)) kcal.")) }
            if let message { NutWarn(text: message) }
            NutNote("Vale da oggi in avanti: i giorni passati tengono l'obiettivo che avevano.")
        } dock: { NutDock(solid: true) { NutButton(title: "Salva il programma") { save() } } }
        .onAppear(perform: load).leaveAsks(draft)
    }
    private func row(_ title: String, _ b: Binding<String>, _ unit: String) -> some View {
        HStack { Text(L10n.s(title)).nutFont(15, .medium); Spacer(); NutInput(text: b, unit: unit, placeholder: "0", label: title) }.frame(minHeight: 50)
    }
    private func n(_ s: String, _ was: Double? = nil) -> Double? { Fmt.read(s, was: was, digits: 1) }
    private func energy(_ d: Day) -> Double {
        let p = n(d.protein) ?? 0, c = n(d.carbs) ?? 0, f = n(d.fat) ?? 0
        return 4 * p + 4 * c + 9 * f
    }
    private func text(_ v: Double?) -> String { v.map { Fmt.typed($0, digits: 1) } ?? "" }
    private func load() {
        guard !loaded else { return }
        loaded = true
        let p = core.nutGet("nutrition.strategy.get", ["date": core.today])["program"]
        was = p["days"].array
        draft = NutProgramDraft(was.map { d in Day(kcal: text(d["kcal"].double), protein: text(d["protein"].double), carbs: text(d["carbs"].double), fat: text(d["fat"].double)) },
                                uniform: p["uniform"].isNull || p["uniform"].bool)
    }
    private func save() {
        var list: [[String: Any]] = []
        for k in 0..<7 {
            let i = uniform ? 0 : k, d = draft.day(k), old = was.indices.contains(i) ? was[i] : J(nil)
            // Un campo vuoto non vale zero (A-11).
            guard let kcal = n(d.kcal, old["kcal"].double), kcal > 0, let p = n(d.protein, old["protein"].double), let c = n(d.carbs, old["carbs"].double), let f = n(d.fat, old["fat"].double) else {
                if !uniform { pick = k }
                message = L10n.s("Scrivi energia, proteine, carboidrati e grassi: un campo vuoto non vale zero.")
                return
            }
            list.append(["weekday": k + 1, "kcal": kcal, "protein": p, "carbs": c, "fat": f])
        }
        do { try core.run("nutrition.goals.set_program", ["date_from": core.today, "days": list]); router.nutBack() }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a salvare." }
    }
}

// MARK: - Obiettivo di peso

struct NutWeightGoalScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var start = ""
    @State private var target = ""
    @State private var weekly = ""
    @State private var loaded = false
    @State private var message: String?
    @State private var confirmClose = false
    /// I numeri con cui i campi sono stati riempiti, con tutte le cifre.
    @State private var was: [String: Double] = [:]
    private func n(_ key: String, _ s: String) -> Double? { Fmt.read(s, was: was[key]) }
    private var args: [String: Any] {
        var a: [String: Any] = ["date": core.today, "target_kg": n("target", target) ?? 0]
        if let s = n("start", start) { a["start_kg"] = s }
        if let w = n("weekly", weekly) { a["weekly_kg"] = w }
        if let id = route.int("id") { a["id"] = id }
        return a
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        var probe = args
        probe["preview"] = true
        let dry = n("target", target) == nil ? J(nil) : ((try? core.call("nutrition.weight_goals.save", probe)) ?? J(nil))
        let g = dry["goal"]
        return NutScreen(title: route.int("id") == nil ? L10n.s("Nuovo obiettivo") : L10n.s("Obiettivo di peso"), lead: .close) {
            NutCard {
                VStack(spacing: 0) {
                    row("Peso di partenza", $start, "kg")
                    row("Traguardo", $target, "kg").nutTopRule()
                    row("Ritmo a settimana", $weekly, "kg").nutTopRule()
                }
            }
            if !g.isNull {
                NutCard(pad: true) {
                    Text(L10n.s(kindTitle(g["kind"].str))).nutFont(20, .semibold).tracking(-0.6)
                    if let p = g["weekly_pct"].double, p > 0 { Text("\(Fmt.n(p, digits: 2)) % del peso di partenza a settimana").nutFont(15).foregroundStyle(t.sub).padding(.top, 4) }
                    if let d = g["at_pace_on"].string { Text("A questo ritmo: \(Fmt.date(d, .full).lowercased())").nutFont(15).foregroundStyle(t.sub).padding(.top, 2) }
                }
            }
            if let message { NutWarn(text: message) }
            NutNote("Puoi cambiarli quando vuoi.")
            if route.int("id") != nil { NutButton(title: "Chiudi l'obiettivo", style: .ghost) { confirmClose = true } }
        } dock: { NutDock(solid: true) { NutButton(title: "Salva", enabled: n("target", target) != nil) { save() } } }
        .onAppear(perform: load).leaveAsks([start, target, weekly])
        .confirmationDialog("Chiudere l'obiettivo?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Chiudi l'obiettivo") { if let id = route.int("id"), core.perform("nutrition.weight_goals.close", ["id": id, "date": core.today]) != nil { router.nutBack() } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Resta nello storico e si può riaprire.") }
    }
    private func row(_ title: String, _ b: Binding<String>, _ unit: String) -> some View {
        HStack { Text(L10n.s(title)).nutFont(15, .medium); Spacer(); NutInput(text: b, unit: unit, placeholder: "0", label: title) }.frame(minHeight: 50)
    }
    private func text(_ key: String, _ v: Double?) -> String { v.map { was[key] = $0; return Fmt.typed($0, digits: 2) } ?? "" }
    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = route.int("id"), let g = core.nutGet("nutrition.weight_goals.list", ["date": core.today]).array.first(where: { $0["id"].int == id }) {
            start = text("start", g["start_kg"].double); target = text("target", g["target_kg"].double); weekly = text("weekly", g["weekly_kg"].double)
        } else {
            start = text("start", core.nutGet("nutrition.dashboard.get", ["date": core.today])["measures"]["weight"].array.last?["value"].double)
        }
    }
    private func save() {
        do { try core.run("nutrition.weight_goals.save", args); router.nutBack() }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a salvare." }
    }
}
