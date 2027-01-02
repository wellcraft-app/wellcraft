import SwiftUI

// Guide di primo uso per obiettivi, piano alimentare, piano del nutrizionista e settimana.
// Calorie e macro si calcolano, si suggeriscono e si impostano. Fuori resta solo la cura di malattie.
// Rotte: obiettivi-guida · piano-guida · pianifica
// Comandi: nutrition.goals.get/set, nutrition.plan.get, nutrition.diary.day/add/update/delete, settings.get.

/// Riquadro «a cosa serve» che compare la prima volta in una schermata e si toglie con un tocco.
struct NutGuideCard: View {
    let key: String
    let title: String
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
    @AppStorage private var hidden: Bool
    @Environment(\.colorScheme) private var scheme

    init(key: String, title: String, text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.key = key; self.title = title; self.text = text; self.actionTitle = actionTitle; self.action = action
        _hidden = AppStorage(wrappedValue: false, "nut.guide.\(key)")
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if !hidden {
            NutCard(pad: true) {
                Text(L10n.s(title)).nutFont(17, .semibold).tracking(-0.3)
                Text(L10n.s(text)).nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                HStack(spacing: 8) {
                    if let actionTitle, let action { NutButton(title: actionTitle, style: .primary, action: action) }
                    NutButton(title: "Ho capito", style: actionTitle == nil ? .primary : .ghost) { withAnimation(.easeOut(duration: 0.2)) { hidden = true } }
                }.padding(.top, 10)
            }
        }
    }
}

// MARK: - Obiettivi, una domanda per volta

struct NutGoalsGuideScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var step = 0
    @State private var kcal = 2000.0
    @State private var protein = 100.0
    @State private var carbs = 250.0
    @State private var fat = 65.0
    @State private var loaded = false
    @State private var visible = "kcal,macros,bars"
    @State private var message: String?
    @State private var editingFromSummary = false
    @State private var editing: String?
    @State private var text = ""

    private struct Q { let key: String; let title: String; let text: String; let unit: String; let step: Double; let range: ClosedRange<Double> }
    private let questions = [
        Q(key: "kcal", title: "Quante kcal al giorno?", text: "È il numero che vedrai in alto nei pasti, quello che resta da mangiare.", unit: "kcal", step: 50, range: 500...10000),
        Q(key: "protein", title: "Quante proteine?", text: "In grammi al giorno. Se non ti interessa, lascia il valore com'è: puoi anche nasconderlo da «Cosa vedere».", unit: "g", step: 5, range: 0...1000),
        Q(key: "carbs", title: "Quanti carboidrati?", text: "In grammi al giorno.", unit: "g", step: 10, range: 0...2000),
        Q(key: "fat", title: "Quanti grassi?", text: "In grammi al giorno.", unit: "g", step: 5, range: 0...1000),
    ]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: step < questions.count ? String(localized: "Obiettivi · \(step + 1) di \(questions.count + 1)") : L10n.s("Obiettivi · riepilogo"), lead: .close) {
            if step < questions.count { question(questions[step], t) } else { summary(t) }
            if let message { NutWarn(text: message) }
        } dock: {
            NutDock(solid: true) {
                if step < questions.count {
                    NutButton(title: editingFromSummary ? L10n.s("Torna al riepilogo") : L10n.s("Avanti")) { advance() }
                    if step > 0 && !editingFromSummary { NutButton(title: "Indietro", style: .text) { step -= 1 } }
                } else {
                    NutButton(title: "Salva gli obiettivi") { save() }
                }
            }
        }
        .onAppear(perform: load).leaveAsks([visible, "\(kcal)|\(protein)|\(carbs)|\(fat)"])
        .alert("Scrivi il valore", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("valore", text: $text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Fatto") { applyText() }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func value(_ key: String) -> Double { ["kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat][key] ?? 0 }
    private func set(_ key: String, _ v: Double) {
        guard let q = questions.first(where: { $0.key == key }) else { return }
        let c = min(max(v, q.range.lowerBound), q.range.upperBound)
        switch key { case "kcal": kcal = c; case "protein": protein = c; case "carbs": carbs = c; default: fat = c }
    }

    @ViewBuilder private func question(_ q: Q, _ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text(L10n.s(q.title)).nutFont(24, .semibold).tracking(-0.8)
            Text(L10n.s(q.text)).nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
            NutStepper(title: "\(Fmt.n(value(q.key), digits: 0)) \(q.unit)", sub: nil,
                       minus: { set(q.key, value(q.key) - q.step) }, plus: { set(q.key, value(q.key) + q.step) },
                       onTitleTap: { text = Fmt.typed(value(q.key), digits: 0); editing = q.key },
                       minusLabel: "Meno", plusLabel: "Più").padding(.top, 14)
        }
        if q.key == "kcal" {
            let e = core.nutGet("nutrition.energy", ["date": core.today])
            if let target = e["target_kcal"].double {
                NutCard(pad: true) {
                    Text("Suggerito per te: \(NutFormat.int(target)) kcal").nutFont(17, .semibold)
                    Text("Dal tuo profilo, con proteine \(NutFormat.int(e["target_macros"]["protein"].double)) g, carboidrati \(NutFormat.int(e["target_macros"]["carbs"].double)) g e grassi \(NutFormat.int(e["target_macros"]["fat"].double)) g.").nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                    NutButton(title: "Usa questo obiettivo", style: .ghost) {
                        set("kcal", target)
                        for k in ["protein", "carbs", "fat"] { if let v = e["target_macros"][k].double { set(k, v) } }
                    }.padding(.top, 10)
                }
            }
            NutCard { NutRow(glyph: "person", title: e.isNull ? L10n.s("Calcola le tue calorie") : L10n.s("Cambia il calcolo"), detail: "Altezza, età, attività e ritmo", chevron: true) { router.nutOpen("profilo") } }
        }
        NutNote("È una stima per la forma fisica. Per una malattia segui il medico.")
    }

    @ViewBuilder private func summary(_ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text("Ecco i tuoi obiettivi").nutFont(24, .semibold).tracking(-0.8)
            Text("Tocca una riga per cambiarla. Salvando valgono da oggi.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
        }
        NutCard {
            VStack(spacing: 0) {
                ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                    NutRow(title: ["kcal": L10n.s("Energia"), "protein": L10n.s("Proteine"), "carbs": L10n.s("Carboidrati"), "fat": L10n.s("Grassi")][q.key] ?? q.key,
                           value: "\(Fmt.n(value(q.key), digits: 0)) \(q.unit)", chevron: true) { editingFromSummary = true; step = i }.nutTopRule(i > 0)
                }
            }
        }
        let fromMacros = protein * 4 + carbs * 4 + fat * 9
        NutNote(String(localized: "Per confronto: proteine, carboidrati e grassi indicati fanno circa \(Fmt.n(fromMacros, digits: 0)) kcal."))
    }

    private func applyText() {
        defer { editing = nil }
        guard let key = editing, let v = Fmt.read(text, was: value(key), digits: 0),
              let q = questions.first(where: { $0.key == key }), q.range.contains(v) else {
            message = "Valore non accettato: scrivi un numero nei limiti previsti."; return
        }
        message = nil
        set(key, v)
    }

    private func advance() {
        if editingFromSummary { editingFromSummary = false; step = questions.count } else { step += 1 }
    }

    private func load() {
        guard !loaded else { return }
        // Se l'obiettivo non si legge la guida resta sui numeri di partenza: salvarli lo coprirebbe.
        guard let g = try? core.read("nutrition.goals.get", ["date": core.today]) else { message = CoreStore.unread; return }
        loaded = true
        if !g.isNull {
            kcal = g["kcal"].double ?? kcal; protein = g["protein"].double ?? protein; carbs = g["carbs"].double ?? carbs; fat = g["fat"].double ?? fat
            if !g["visible"].str.isEmpty { visible = g["visible"].str }
            base = draft
        }
    }

    /// L'obiettivo com'era all'apertura, se c'era: si scrive solo ciò che la persona ha cambiato, perché intanto l'archivio può essere andato avanti.
    @State private var base: NutGoalDraft?
    private var draft: NutGoalDraft { NutGoalDraft(kcal: kcal, protein: protein, carbs: carbs, fat: fat, vis: NutVisibility(J(["visible": visible]))) }

    private func save() {
        guard loaded else { return load() }
        do {
            if let base { _ = try draft.write(core, from: base) }
            else { try core.run("nutrition.goals.set", ["date_from": core.today, "kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat, "visible": visible]) }
            router.nutBack()
        } catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a salvare." }
    }
}

// MARK: - Come vuoi avere il tuo piano?

struct NutPlanChooserScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let plan = core.nutGet("nutrition.plan.get", ["date": core.today, "scope": "week"])
        let mcpOn = core.get("settings.get", ["key": "mcp.enabled"])["value"].str == "true"
        NutScreen(title: "Il tuo piano", lead: .back) {
            NutCard(pad: true) {
                Text("Come vuoi avere il tuo piano?").nutFont(24, .semibold).tracking(-0.8)
                Text("Un piano è l'elenco di cosa mangiare nei prossimi giorni. Compare nei pasti come «previsto» e riempie la lista della spesa. Scegli da dove arriva.")
                    .nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
            }
            option(t, glyph: "pencil", title: "Lo faccio io", text: "Scegli tu gli alimenti dei prossimi giorni, pasto per pasto.", button: "Pianifica i pasti") { router.nutOpen("pianifica") }
            option(t, glyph: "doc", title: "Ho già un piano", text: "Importi il file che hai. WellCraft lo mostra e lo usa per registrare, senza cambiarlo. Il file è un JSON con «author» e «items»: per ogni alimento data, pasto, nome e grammi.", button: plan["has_plan"].bool ? L10n.s("Apri il piano") : L10n.s("Importa il piano da un file")) { router.nutOpen("piano") }
            option(t, glyph: "link", title: "Lo creo con la mia IA", text: L10n.s("WellCraft non prepara piani: importa quello che crei con la tua IA. ") + (mcpOn
                   ? L10n.s("Il collegamento è acceso. Quando il piano ti va bene, scrivi nella chat: «importa il mio piano in WellCraft». WellCraft le chiede di mostrarti prima l'anteprima e di aspettare la tua conferma; il piano arriva qui con il segno «Scritto dalla tua IA».")
                   : L10n.s("Prima collega la tua IA da Impostazioni → La tua IA. Poi crea il piano in una chat e scrivi: «importa il mio piano in WellCraft». WellCraft le chiede di mostrarti prima l'anteprima e di aspettare la tua conferma.")),
                   button: mcpOn ? L10n.s("Apri La tua IA") : L10n.s("Collega la tua IA")) { router.open("s8", area: .more) }
            NutNote("Il piano lo scrive chi scegli tu. Per una malattia segui il medico.", center: true)
        }
    }

    private func option(_ t: CraftTheme, glyph: String, title: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        NutCard(pad: true) {
            HStack(spacing: 10) { NutGlyph(name: glyph); Text(L10n.s(title)).nutFont(17, .semibold).tracking(-0.3) }
            Text(L10n.s(text)).nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
            NutButton(title: button, style: .ghost, action: action).padding(.top, 10)
        }
    }
}

// MARK: - Lo faccio io: pianificare i pasti dei prossimi giorni

struct NutPlannerScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var editing: J?
    @State private var gramsText = ""
    @State private var message: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: "Pianifica i pasti", lead: .back) {
            NutNote("Tocca «+» per scegliere un alimento. I pasti pianificati compaiono nei pasti come previsti e vanno nella lista della spesa.")
            if let message { NutWarn(text: message) }
            ForEach(0..<7, id: \.self) { offset in
                let date = NutFormat.shift(core.today, days: offset)
                let day = core.nutGet("nutrition.diary.day", ["date": date])
                NutLabel(offset == 0 ? L10n.s("Oggi") : (offset == 1 ? L10n.s("Domani") : Fmt.date(date, .weekday)))
                NutCard {
                    VStack(spacing: 0) {
                        ForEach(Array(NutFormat.meals.enumerated()), id: \.element) { i, meal in
                            let items = day["meals"].array.first { $0["meal"].str == meal && $0["planned"].bool }?["items"].array ?? []
                            VStack(alignment: .leading, spacing: 0) {
                                HStack {
                                    Text(L10n.s(meal)).nutFont(15, .semibold)
                                    Spacer()
                                    Button { add(date: date, meal: meal) } label: {
                                        CraftIcon(name: "plus", size: 18).foregroundStyle(t.ink).frame(width: 44, height: 44).contentShape(Rectangle())
                                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Aggiungi un alimento a \(L10n.s(meal).lowercased()) di \(offset == 0 ? L10n.s("oggi") : Fmt.date(date, .weekday))")
                                }
                                ForEach(items, id: \.id) { it in
                                    HStack(spacing: 4) {
                                        Button { editing = it; gramsText = Fmt.typed(it["grams"].double ?? 0, digits: 1) } label: {
                                            HStack { Text(L10n.s(it["name"].str)).nutFont(15); Spacer(minLength: 6); Text(L10n.s(NutFormat.g(it["grams"].double, digits: 0))).nutFont(13).foregroundStyle(t.sub) }
                                                .frame(minHeight: 44).contentShape(Rectangle())
                                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Cambia la quantità")
                                    }.rowSwipe(delete: { UndoCenter.shared.remove(core, "nutrition.diary.delete", ["id": it["id"].int ?? 0], name: L10n.s(it["name"].str)) }, deleteLabel: "Togli")
                                }
                            }.padding(.vertical, 2).nutTopRule(i > 0)
                        }
                    }
                }
            }
        }
        .alert("Quanti grammi?", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("grammi", text: $gramsText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Fatto") {
                if let id = editing?["id"].int, let g = Fmt.read(gramsText, was: editing?["grams"].double, digits: 1), g > 0 {
                    core.perform("nutrition.diary.update", ["id": id, "grams": g]); message = nil
                } else { message = "Scrivi un numero di grammi maggiore di zero." }
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    /// Sceglie l'alimento dalla ricerca e lo mette come previsto, con la sua porzione (o 100 g): la quantità si cambia toccandolo.
    private func add(date: String, meal: String) {
        let c = core
        NutPicker.shared.onPick = { food in
            let grams = food["portion_g"].double.flatMap { $0 > 0 ? $0 : nil } ?? 100
            c.perform("nutrition.diary.add", ["date": date, "meal": meal, "time": NutFormat.defaultTimes[meal] ?? "12:00", "planned": true, "items": [["food_id": food["id"].int ?? 0, "grams": grams]]])
        }
        router.nutOpen("aggiungi", ["mode": "pick"])
    }
}
