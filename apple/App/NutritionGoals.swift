import SwiftUI
import UserNotifications
import UniformTypeIdentifiers

// Obiettivi e «Cosa vedere», profilo (metabolismo e fabbisogno), Settimana con grafico, Il calcolo e Piano del nutrizionista.
// Comandi: goals.get/set, profile.get/set, energy, week, plan.get/set_enabled/set_share/import/swap/log. Tutti i calcoli stanno nel nucleo.

// MARK: - Obiettivi

struct NutGoalsScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var kcal = 2000.0
    @State private var protein = 100.0
    @State private var carbs = 250.0
    @State private var fat = 65.0
    @State private var vis = NutVisibility(kcal: true, macros: true, weight: false, bars: true)
    @State private var planOn = false
    /// Chi ha scritto l'obiettivo di oggi, se è stata la tua IA (vedi AIMark.swift).
    @State private var goalBy: String?
    @State private var loaded = false
    @State private var editing: String?
    @State private var text = ""
    @State private var error: String?
    /// Valori già nell'archivio: si scrive solo quando la persona cambia qualcosa.
    @State private var saved = ""
    @State private var base = NutGoalDraft()
    @State private var shares: [String: String] = [:]
    @State private var baseShares: [String: Double] = [:]
    @State private var sharesNote: String?
    private var snapshot: String { "\(kcal)|\(protein)|\(carbs)|\(fat)|\(vis.token)|\(planOn)" }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: "Obiettivi", lead: .close) {
            NutGuideCard(key: "obiettivi", title: "A cosa servono gli obiettivi",
                         text: "Sono calorie e macro al giorno: te li suggerisce WellCraft o li scegli tu. Nei pasti servono a dirti quanto resta da mangiare. Una domanda per volta, con un riepilogo che puoi correggere.",
                         actionTitle: "Imposta con la guida") { router.nutOpen("obiettivi-guida") }
            NutCard(pad: true) {
                NutStepper(title: "\(NutFormat.int(kcal)) kcal", sub: "Energia al giorno", minus: { kcal = max(500, kcal - 50) }, plus: { kcal = min(10000, kcal + 50) },
                           onTitleTap: { edit("kcal", kcal) }, minusLabel: "Meno energia", plusLabel: "Più energia")
                VStack(spacing: 0) {
                    NutRow(title: "Proteine", value: NutFormat.g(protein, digits: 0), chevron: true, minHeight: 50) { edit("protein", protein) }
                    NutRow(title: "Carboidrati", value: NutFormat.g(carbs, digits: 0), chevron: true, minHeight: 50) { edit("carbs", carbs) }.nutTopRule()
                    NutRow(title: "Grassi", value: NutFormat.g(fat, digits: 0), chevron: true, minHeight: 50) { edit("fat", fat) }.nutTopRule()
                }.padding(.top, 4)
            }
            NutLabel("Quota di ogni pasto")
            NutCard {
                VStack(spacing: 0) {
                    ForEach(Array(NutFormat.meals.enumerated()), id: \.element) { i, m in
                        HStack {
                            Text(L10n.s(m)).nutFont(15, .medium)
                            Spacer()
                            NutInput(text: Binding(get: { shares[m] ?? "" }, set: { shares[m] = $0; saveShares() }), unit: "%", placeholder: "0", width: 80, label: String(localized: "Quota di \(m) in percentuale"))
                        }.frame(minHeight: 50).nutTopRule(i > 0)
                    }
                }
            }
            if let sharesNote { NutNote(sharesNote) }
            else { NutNote("Divide l'energia del giorno fra i pasti. Ciò che resta si ridistribuisce sui pasti ancora da mangiare.") }
            // Il digiuno ha un riquadro suo: qui resta la strada.
            NutCard { NutRow(glyph: "timer", title: "Digiuno", detail: "Orari e avvisi, nella Panoramica", chevron: true) { fasting() } }
            NutLabel("Cosa vedere")
            NutCard {
                VStack(spacing: 0) {
                    toggleRow("Calorie", Binding(get: { vis.kcal }, set: { vis.kcal = $0 }))
                    toggleRow("Macronutrienti", Binding(get: { vis.macros }, set: { vis.macros = $0 })).nutTopRule()
                    toggleRow("Peso", Binding(get: { vis.weight }, set: { vis.weight = $0 })).nutTopRule()
                    toggleRow("Barre di avanzamento", Binding(get: { vis.bars }, set: { vis.bars = $0 })).nutTopRule()
                    toggleRow("Piano alimentare", Binding(get: { planOn }, set: { planOn = $0 }), detail: planOn ? L10n.s("Acceso: compare nei pasti") : L10n.s("Spento: non compare nei pasti")).nutTopRule()
                }
            }
            if let error { NutWarn(text: error) }
            AIWrittenMark(by: goalBy, center: true)
            NutNote("Le modifiche si salvano da sole. Nascondere un numero non cancella i dati.", center: true)
            NutCard { NutRow(glyph: "person", title: "Calcola dal tuo profilo", detail: "Metabolismo e fabbisogno stimati", chevron: true) { router.nutOpen("profilo") } }
        }
        .onAppear(perform: load)
        // Cambiati dalla guida, dal profilo, dalla tua IA o da un altro dispositivo: i campi non toccati seguono.
        .onChange(of: core.revision) { if loaded { refresh() } }
        .onChange(of: snapshot) { _, now in if loaded, now != saved { save() } }
        .alert(alertTitle, isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("valore", text: $text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Fatto") { apply() }
            Button("Annulla", role: .cancel) {}
        }
    }

    private var alertTitle: String {
        switch editing { case "kcal": return "Energia al giorno"; case "protein": return "Proteine al giorno"; case "carbs": return "Carboidrati al giorno"; default: return "Grassi al giorno" }
    }

    private func edit(_ key: String, _ v: Double) { text = Fmt.typed(v, digits: 0); editing = key }
    private func apply() {
        let range: ClosedRange<Double> = editing == "kcal" ? 500...10000 : 0...(editing == "carbs" ? 2000 : 1000)
        guard let v = Fmt.read(text, was: ["kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat][editing ?? ""], digits: 0), range.contains(v) else {
            error = String(localized: "Valore non salvato: scrivi un numero fra \(NutFormat.int(range.lowerBound)) e \(NutFormat.int(range.upperBound)).")
            return
        }
        error = nil
        switch editing {
        case "kcal": kcal = v
        case "protein": protein = v
        case "carbs": carbs = v
        default: fat = v
        }
    }

    private func toggleRow(_ title: String, _ on: Binding<Bool>, detail: String? = nil) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 0) {
                Text(L10n.s(title)).nutFont(15, .medium)
                if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub) }
            }
        }.toggleStyle(NutToggleStyle()).frame(minHeight: 50)
    }

    private func load() {
        if !loaded { base = draft }
        refresh()
        loaded = true
    }
    private var draft: NutGoalDraft {
        get { NutGoalDraft(kcal: kcal, protein: protein, carbs: carbs, fat: fat, vis: vis, plan: planOn) }
        nonmutating set { kcal = newValue.kcal; protein = newValue.protein; carbs = newValue.carbs; fat = newValue.fat; vis = newValue.vis; planOn = newValue.plan }
    }
    /// Rilegge l'archivio: ciò che la persona ha cambiato resta, il resto prende il valore salvato. Dopo, `base` è l'archivio.
    private func refresh() {
        let g = core.nutGet("nutrition.goals.get", ["date": core.today])
        var now = base
        if !g.isNull { now.kcal = g["kcal"].double ?? now.kcal; now.protein = g["protein"].double ?? now.protein; now.carbs = g["carbs"].double ?? now.carbs; now.fat = g["fat"].double ?? now.fat; now.vis = NutVisibility(g) }
        now.plan = core.get("nutrition.plan.get", ["date": core.today])["enabled"].bool
        goalBy = g["written_by"].string
        let mine = draft.merged(from: base, to: now)
        base = now; draft = mine
        if mine == now { saved = snapshot }
        let s = core.nutGet("nutrition.goals.meal_shares")
        for m in NutFormat.meals {
            let v = s[m].double ?? 0
            if shares[m] == nil || shares[m] == baseShares[m].map({ Fmt.typed($0, digits: 1) }) { shares[m] = Fmt.typed(v, digits: 1) }
            baseShares[m] = v
        }
    }

    private func fasting() {
        #if os(iOS)
        MacNavigator.shared.show(.nutFast)
        #else
        router.nutBack()
        #endif
    }

    static func unreadable(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty && Fmt.read(text) == nil }

    /// Le quote si salvano quando sommano 100.
    private func saveShares() {
        // Una quota che non si legge non vale zero.
        guard !NutFormat.meals.contains(where: { Self.unreadable(shares[$0] ?? "") }) else { sharesNote = L10n.s("Non ancora salvato: una quota non è un numero."); return }
        var args: [String: Any] = [:]
        var total = 0.0
        for m in NutFormat.meals {
            let v = Fmt.read(shares[m] ?? "", was: baseShares[m], digits: 1) ?? 0
            args[m] = v
            total += v
        }
        guard abs(total - 100) < 0.5 else { sharesNote = String(localized: "Non ancora salvato: le quote sommano \(NutFormat.int(total)), devono fare 100."); return }
        do { try core.run("nutrition.goals.set_meal_shares", args); sharesNote = nil }
        catch let e as CoreFailure { sharesNote = e.message } catch {}
    }

    private func save() {
        do {
            refresh() // l'archivio può essere cambiato da quando la pagina è aperta: si manda solo ciò che ha cambiato la persona
            let mine = draft
            if try mine.write(core, from: base) {
                // Il nucleo decide se il segno resta (solo visibilità cambiata) o no.
                goalBy = core.nutGet("nutrition.goals.get", ["date": core.today])["written_by"].string
            }
            if mine.plan != base.plan { try core.run("nutrition.plan.set_enabled", ["enabled": planOn]) }
            base = mine; saved = snapshot
            error = nil
        } catch let e as CoreFailure { error = e.message } catch { self.error = "Non riesco a salvare." }
    }
}

/// I campi del profilo a schermo.
struct NutProfileFields: Equatable {
    var height = "", year = "", sex = "M", activity = 1.55, change = 0.0
    /// Ciò che si scrive per i campi non toccati dopo `base`: il valore che c'è adesso nell'archivio. Altezza e anno scritti adesso li aggiunge chi salva.
    func kept(from base: Self, stored: J) -> [String: Any] {
        var a: [String: Any] = ["sex": sex == base.sex ? stored["sex"].string ?? sex : sex, "activity": activity == base.activity ? stored["activity"].double ?? activity : activity,
                                "weekly_change_kg": change == base.change ? stored["weekly_change_kg"].double ?? change : change]
        if height == base.height, let v = stored["height_cm"].double { a["height_cm"] = v }
        if year == base.year, let v = stored["birth_year"].int { a["birth_year"] = v }
        return a
    }
    /// Com'è l'archivio dopo una scrittura riuscita: un'altezza o un anno non validi non sono stati scritti, e restano quelli di `base`.
    func written(over base: Self, height okHeight: Bool, year okYear: Bool) -> Self {
        var n = self; if !okHeight { n.height = base.height }; if !okYear { n.year = base.year }; return n
    }
}

/// Gli obiettivi della pagina, per distinguere ciò che ha cambiato la persona da ciò che è cambiato nell'archivio.
struct NutGoalDraft: Equatable {
    var kcal = 2000.0, protein = 100.0, carbs = 250.0, fat = 65.0
    var vis = NutVisibility(kcal: true, macros: true, weight: false, bars: true)
    var plan = false
    static func == (a: Self, b: Self) -> Bool { a.kcal == b.kcal && a.protein == b.protein && a.carbs == b.carbs && a.fat == b.fat && a.vis.token == b.vis.token && a.plan == b.plan }
    /// Scrive ciò che la persona ha cambiato rispetto a `old`. Falso se non c'era niente da scrivere.
    @MainActor func write(_ core: CoreStore, from old: Self) throws -> Bool {
        guard (kcal, protein, carbs, fat) != (old.kcal, old.protein, old.carbs, old.fat) || vis.token != old.vis.token else { return false }
        // Solo i campi toccati: il resto lo rilegge il nucleo, perché durante uno scambio quello che ha la pagina può essere già vecchio.
        let now = Set(vis.token.split(separator: ",").map(String.init)), was = Set(old.vis.token.split(separator: ",").map(String.init))
        var args: [String: Any] = ["date_from": core.today, "on": now.subtracting(was).sorted(), "off": was.subtracting(now).sorted()]
        for (k, a, b) in [("kcal", kcal, old.kcal), ("protein", protein, old.protein), ("carbs", carbs, old.carbs), ("fat", fat, old.fat)] where a != b { args[k] = a }
        if try core.run("nutrition.goals.change", args)["saved"].bool { return true }
        // Nessun obiettivo ancora: il primo si scrive intero.
        try core.run("nutrition.goals.set", ["date_from": core.today, "kcal": kcal, "protein": protein, "carbs": carbs, "fat": fat, "visible": vis.token])
        return true
    }
    /// Solo le calorie, da oggi: il resto lo rilegge il nucleo. Se l'obiettivo non si legge non si scrive niente al suo posto.
    @MainActor static func calories(_ core: CoreStore, _ kcal: Double) throws {
        if try core.run("nutrition.goals.change", ["date_from": core.today, "kcal": kcal, "on": [String](), "off": [String]()])["saved"].bool { return }
        try core.run("nutrition.goals.set", ["date_from": core.today, "kcal": kcal, "protein": 100, "carbs": 250, "fat": 65, "visible": "kcal,macros,bars"])
    }
    /// I numeri toccati sul Mac, da oggi; senza un obiettivo, il primo intero.
    @MainActor static func touched(_ core: CoreStore, _ now: [String: Double], from old: J) throws {
        let mine = now.filter { $0.value != old[$0.key].double ?? 0 }
        if try core.run("nutrition.goals.change", ["date_from": core.today, "on": [String](), "off": [String]()].merging(mine) { $1 })["saved"].bool { return }
        try core.run("nutrition.goals.set", ["date_from": core.today].merging(now) { $1 })
    }
    /// Questa bozza dopo che l'archivio è passato da `old` a `new`: i campi non toccati seguono.
    func merged(from old: Self, to new: Self) -> Self {
        var m = self
        if kcal == old.kcal { m.kcal = new.kcal }
        if protein == old.protein { m.protein = new.protein }
        if carbs == old.carbs { m.carbs = new.carbs }
        if fat == old.fat { m.fat = new.fat }
        if vis.kcal == old.vis.kcal { m.vis.kcal = new.vis.kcal }
        if vis.macros == old.vis.macros { m.vis.macros = new.vis.macros }
        if vis.weight == old.vis.weight { m.vis.weight = new.vis.weight }
        if vis.bars == old.vis.bars { m.vis.bars = new.vis.bars }
        if plan == old.plan { m.plan = new.plan }
        return m
    }
}

// MARK: - Profilo

/// Il peso scritto nel profilo. «Usa questo peso» e poi l'uscita dalla pagina sono lo stesso peso: la seconda volta non se ne scrive un altro.
struct NutWeight {
    /// `day`: il giorno in cui si è scritto. Corretto dopo mezzanotte, resta di quel giorno.
    let id: Int, text: String, day: String
    static func weight(_ text: String) -> Double? { Fmt.read(text).flatMap { (30...300).contains($0) ? $0 : nil } }
    static func lost(_ text: String, _ why: String) -> CoreFailure { CoreFailure(code: "weight", message: "\(L10n.s("Non salvato: "))\(L10n.s("Peso")) \(text) kg. \(L10n.s(why))") }
    /// Restituisce il motivo se non si è salvato.
    @MainActor static func save(_ core: CoreStore, _ text: String, _ done: inout NutWeight?) -> String? {
        guard !text.isEmpty, text != done?.text else { return nil }
        // Si scrive anche se intanto un peso c'è già: chi lo ha scritto lo crede salvato.
        guard let w = weight(text) else { return "Peso non salvato: scrivi un numero fra 30 e 300 kg." }
        let day = done?.day ?? core.today
        var a: [String: Any] = ["date": day, "kind": "weight", "value": w, "unit": "kg"]
        if let done { a["id"] = done.id }
        do { done = NutWeight(id: try core.run("training.body.save", a)["id"].int ?? 0, text: text, day: day); return nil } catch { return error.localizedDescription }
    }
}

struct NutProfileScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var height = ""
    @State private var year = ""
    @State private var sex = "M"
    @State private var activity = 1.55
    @State private var change = -0.25
    @State private var weight = ""
    @State private var weighed: NutWeight?
    @State private var loaded = false
    @State private var error: String?
    @State private var saved = ""
    private var snapshot: String { "\(height)|\(year)|\(sex)|\(activity)|\(change)" }

    private static let levels: [(Double, String)] = [(1.2, "Sedentario"), (1.375, "Leggera"), (1.55, "Moderata"), (1.725, "Alta"), (1.9, "Molto alta")]
    private static let changes: [Double] = [-0.5, -0.25, 0, 0.25, 0.5]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let energy = core.nutGet("nutrition.energy", ["date": core.today])
        NutScreen(title: "Il tuo profilo") {
            NutCard {
                VStack(spacing: 0) {
                    row("Altezza") { NutInput(text: $height, unit: "cm", placeholder: "0", label: "Altezza in centimetri") }
                    row("Anno di nascita") { NutInput(text: $year, unit: "", placeholder: "1990", label: "Anno di nascita") }.nutTopRule()
                    row("Sesso") { seg(["M": L10n.s("Uomo"), "F": L10n.s("Donna")], order: ["M", "F"]) }.nutTopRule()
                    if energy.isNull || core.nutGet("nutrition.profile.get").isNull || !weight.isEmpty {
                        row("Peso", detail: CraftStore.noHealth ? L10n.s("Il tuo peso di oggi") : L10n.s("Se Salute non ha una misura")) { NutInput(text: $weight, unit: "kg", placeholder: "0", label: "Peso in chilogrammi") }.nutTopRule()
                        if !weight.isEmpty { NutButton(title: "Usa questo peso", style: .text) { saveWeight(report: true) }.nutTopRule() }
                    }
                }
            }
            NutLabel("Attività")
            NutCard {
                VStack(spacing: 0) {
                    ForEach(Array(Self.levels.enumerated()), id: \.offset) { i, l in
                        Button { activity = l.0 } label: {
                            HStack(spacing: 11) {
                                Circle().strokeBorder(activity == l.0 ? t.action : t.edge, lineWidth: activity == l.0 ? 7 : 2).frame(width: 22, height: 22)
                                Text(L10n.s(l.1)).nutFont(15, .medium); Spacer(); Text("× \(Fmt.n(l.0, digits: 3))").nutFont(13).foregroundStyle(t.sub)
                            }.frame(minHeight: 50).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(activity == l.0 ? [.isSelected] : []).nutTopRule(i > 0)
                    }
                }
            }
            NutLabel("Variazione di peso a settimana")
            NutCard(pad: true) {
                HStack(spacing: 6) {
                    ForEach(Self.changes, id: \.self) { c in
                        Button { change = c } label: {
                            Text(L10n.s(c == 0 ? "0" : NutFormat.signed(c, digits: 2).replacingOccurrences(of: " ", with: ""))).nutFont(14, change == c ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(change == c ? t.nutFood : t.ink)
                                .frame(maxWidth: .infinity, minHeight: nutControl).background(Capsule().fill(change == c ? t.nutFood.opacity(0.1) : t.background))
                                .overlay(Capsule().stroke(change == c ? t.nutFood : Color.clear, lineWidth: 1)).contentShape(Rectangle()).frame(minHeight: 44)
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(change == c ? [.isSelected] : [])
                    }
                }
                Text("kg a settimana. Meno è una dieta più lenta: 0,25 kg sono circa 275 kcal al giorno.").nutFont(13).foregroundStyle(t.sub).padding(.top, 8)
            }
            if let error { NutWarn(text: error) }
            if energy.isNull {
                NutCard(pad: true) { NutEmpty(icon: "person", title: "Completa il profilo", text: "Servono altezza, anno di nascita, sesso e un peso (scritto qui).") }
            } else {
                NutLabel("Stima")
                NutCard {
                    VStack(spacing: 0) {
                        sum("Metabolismo basale", NutFormat.int(energy["bmr"].double) + " kcal", detail: String(localized: "Peso \(Fmt.kg(energy["weight_kg"].double)) · formula di Mifflin–St Jeor"))
                        sum("Dispendio con l'attività", NutFormat.int(energy["tdee"].double) + " kcal").nutTopRule()
                        sum("Per la variazione scelta", NutFormat.signed(energy["delta_kcal"].double ?? 0) + " kcal").nutTopRule()
                        HStack { Text("Obiettivo suggerito").nutFont(17, .semibold); Spacer(); Text(L10n.s(Fmt.kcal(energy["target_kcal"].double))).nutFont(17, .semibold) }
                            .frame(minHeight: 50).overlay(alignment: .top) { Rectangle().fill(t.ink).frame(height: 2) }
                    }
                }
                NutNote("È una stima: cambia col peso e con l'attività.")
            }
        } dock: {
            if !energy.isNull, let target = energy["target_kcal"].double {
                NutDock(solid: true) { NutButton(title: String(localized: "Usa \(NutFormat.int(target)) kcal come obiettivo")) { useTarget(target) } }
            }
        }
        .onAppear(perform: load)
        .onChange(of: snapshot) { _, now in if loaded, now != saved { saveProfile() } }
        // Il peso si scrive uscendo (o con «Usa questo peso»): salvarlo a ogni cifra registrerebbe numeri a metà.
        .onDisappear { saveWeight(report: false) }
        // Un peso che non si legge non si può scrivere uscendo: prima si chiede.
        .leaveAsks(NutWeight.weight(weight) == nil ? weight : "")
    }

    private func row<C: View>(_ title: String, detail: String? = nil, @ViewBuilder _ trailing: () -> C) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return HStack {
            VStack(alignment: .leading, spacing: 0) { Text(L10n.s(title)).nutFont(15, .medium); if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub) } }
            Spacer(); trailing()
        }.frame(minHeight: 50)
    }

    private func seg(_ labels: [String: String], order: [String]) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return HStack(spacing: 3) {
            ForEach(order, id: \.self) { k in
                Button { sex = k } label: {
                    Text(L10n.s(labels[k] ?? k)).nutFont(15, sex == k ? .semibold : .regular).frame(width: 74, height: 36)
                        .background(RoundedRectangle(cornerRadius: 22).fill(sex == k ? t.surface : Color.clear)).overlay(RoundedRectangle(cornerRadius: 22).stroke(sex == k ? t.ink : Color.clear, lineWidth: 1.5)).nutTap()
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(sex == k ? [.isSelected] : [])
            }
        }.background(Capsule().fill(t.background).padding(.vertical, 3))
    }

    private func sum(_ title: String, _ value: String, detail: String? = nil) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) { Text(L10n.s(title)).nutFont(15); if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub) } }
            Spacer(minLength: 8); Text(L10n.s(value)).nutFont(15, .semibold)
        }.frame(minHeight: 44)
    }

    private func load() {
        guard !loaded else { return }
        // Se il profilo non si legge i campi restano fermi: salvarli coprirebbe quello che c'è.
        guard let p = try? core.read("nutrition.profile.get") else { error = CoreStore.unread; return }
        loaded = true
        if !p.isNull {
            height = p["height_cm"].double.map { Fmt.typed($0, digits: 1) } ?? ""; year = p["birth_year"].int.map(String.init) ?? ""
            sex = p["sex"].string ?? "M"; activity = p["activity"].double ?? 1.55; change = p["weekly_change_kg"].double ?? 0
        }
        saved = snapshot; base = fields
    }
    /// I campi come erano all'ultima lettura o scrittura: ciò che la persona non ha toccato resta quello dell'archivio, anche se è cambiato altrove.
    @State private var base = NutProfileFields()
    private var fields: NutProfileFields { NutProfileFields(height: height, year: year, sex: sex, activity: activity, change: change) }

    static var years: ClosedRange<Int> { 1900...max(1900, Calendar(identifier: .gregorian).component(.year, from: Date())) }
    /// Salva appena i campi sono completi; un'altezza o un anno a metà restano nel campo senza essere scritti.
    @discardableResult private func saveProfile(typing free: Bool = true) -> Bool {
        guard loaded, let old = try? core.read("nutrition.profile.get") else { error = CoreStore.unread; return false }
        var args = fields.kept(from: base, stored: old)
        let h = height == base.height ? "" : height.trimmingCharacters(in: .whitespaces), y = year == base.year ? "" : year.trimmingCharacters(in: .whitespaces)
        var problems: [String] = [], okHeight = true, okYear = true
        if !h.isEmpty { if let v = Fmt.read(h, was: old["height_cm"].double, digits: 1), (100...250).contains(v) { args["height_cm"] = v } else { okHeight = false; problems.append("l'altezza va da 100 a 250 cm") } }
        if !y.isEmpty { if let v = Int(y), Self.years.contains(v) { args["birth_year"] = v } else { okYear = false; problems.append("l'anno di nascita ha quattro cifre") } }
        // Un campo non valido tiene il valore già salvato, invece di cancellarlo.
        if args["height_cm"] == nil, !h.isEmpty, let v = old["height_cm"].double { args["height_cm"] = v }
        if args["birth_year"] == nil, !y.isEmpty, let v = old["birth_year"].int { args["birth_year"] = v }
        do {
            try core.run("nutrition.profile.set", args)
            saved = snapshot; base = fields.written(over: base, height: okHeight, year: okYear)
            let typing = free && ((!h.isEmpty && h.count < 3) || (!y.isEmpty && y.count < 4))
            error = problems.isEmpty || typing ? nil : L10n.s("Non salvato: ") + problems.joined(separator: "; ") + "."
            return problems.isEmpty
        } catch let e as CoreFailure { error = e.message } catch { self.error = error.localizedDescription }
        return false
    }

    private func saveWeight(report: Bool) {
        var done = weighed
        let wrong = NutWeight.save(core, weight, &done)
        weighed = done
        if report { error = wrong }
        // Uscendo la pagina non c'è più: si dice fuori. Un peso che non si legge lo si è già chiesto prima di uscire.
        else if let wrong, NutWeight.weight(weight) != nil { core.failure = NutWeight.lost(weight, wrong) }
    }

    private func useTarget(_ target: Double) {
        // Profilo e peso prima: se uno non si salva, o col peso nuovo la stima cambia, si resta qui a vederlo.
        guard saveProfile(typing: false) else { return }
        if !weight.isEmpty, weight != weighed?.text { saveWeight(report: true); if error != nil { return } }
        let now = core.get("nutrition.energy", ["date": core.today])["target_kcal"].double
        guard now == target else { return }
        do { try NutGoalDraft.calories(core, target); router.nutPop(2) }
        catch let e as CoreFailure { error = e.message } catch { self.error = "Non riesco a salvare." }
    }
}

// MARK: - Settimana

struct NutWeekScreen: View {
    @State private var metric = 0
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let w = core.nutGet("nutrition.week", ["date": core.today])
        let days = w["days"].array
        let key = ["kcal", "protein", "carbs", "fat"][metric]
        let unit = metric == 0 ? "kcal" : "g"
        let goal = w["goal"][key].double
        let maxV = max(days.compactMap { $0[key].double }.max() ?? 0, goal ?? 0, 1)
        let adaptive = core.nutGet("nutrition.energy.adaptive", ["date": core.today])
        let scale = maxV * 1.06
        NutScreen(title: "Settimana") {
            NutGuideCard(key: "settimana", title: "A cosa serve la settimana",
                         text: "Mostra giorno per giorno quanto hai registrato, con l'obiettivo come riferimento. Più giorni registri, più il grafico dice. Per pianificare i prossimi giorni c'è il piano.",
                         actionTitle: "Pianifica i pasti") { router.nutOpen("piano-guida") }
            if days.isEmpty || w["logged_days"].int == 0 {
                NutCard(pad: true) { NutEmpty(icon: "week", title: "Ancora nessun giorno", text: "Appena registri qualche pasto, qui compare l'andamento della settimana.") }
            } else {
                NutChips(items: ["Energia", "Proteine", "Carbo", "Grassi"], selection: $metric)
                NutCard(pad: true) {
                    NutStack(alignment: .firstTextBaseline) {
                        Text("\(Fmt.date(days.first?["date"].str, .short)) – \(Fmt.date(days.last?["date"].str, .short))").nutFont(20, .semibold).tracking(-0.6)
                        Spacer(minLength: 6)
                        if let goal {
                            HStack(spacing: 6) { DashLine().stroke(t.nutFood, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])).frame(width: 20, height: 2); Text("Obiettivo \(NutFormat.int(goal)) \(L10n.s(unit))").nutFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8) }
                        }
                    }
                    NutWeekChart(days: days, key: key, unit: unit, goal: goal, scale: scale) { router.nutOpen("giorno", ["date": $0]) }
                    NutNote(String(localized: "In \(metric == 0 ? "kcal" : "grammi"). Oggi è in corso, fuori dalla media.")).padding(.top, 10).padding(.horizontal, 0)
                }
                if adaptive["enough"].bool {
                    NutCard(pad: true) {
                        Button { router.nutOpen("calcolo") } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                HStack { Text("Dispendio stimato").nutFont(20, .semibold).tracking(-0.6); Spacer(); CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub) }
                                NutAdaptiveBody(e: adaptive)
                            }.contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Mostra come si calcola")
                    }
                } else {
                    estimateCard(w["estimate"], energy: w["energy"], t: t)
                }
            }
            if adaptive["weight_trend"].array.count > 1 { NutWeightTrend(points: adaptive["weight_trend"].array) }
            habitsCard(core.nutGet("nutrition.habits", ["date": core.today]), t: t)
        }
    }

    /// Ultimi 30 giorni in quadratini: pieno = fatto. Nessuna serie di giorni e nessun premio.
    private func habitsCard(_ h: J, t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text("Ultimi 30 giorni").nutFont(20, .semibold).tracking(-0.6)
            ForEach([("Pasti registrati", "logged"), ("Pesate", "weighed")], id: \.1) { title, key in
                HStack { Text(L10n.s(title)).nutFont(15); Spacer(); Text("\(h["\(key)_days"].int ?? 0) giorni").nutFont(13).foregroundStyle(t.sub) }.padding(.top, 10)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 15), spacing: 4) {
                    ForEach(h["days"].array, id: \.id) { d in
                        RoundedRectangle(cornerRadius: 4).fill(d[key].bool ? t.nutFood : t.background).aspectRatio(1, contentMode: .fit)
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel("\(L10n.s(title)): \(h["\(key)_days"].int ?? 0) giorni su 30")
            }
        }
    }

    private func estimateCard(_ e: J, energy: J, t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Button { router.nutOpen("calcolo") } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack { Text("Dispendio stimato").nutFont(20, .semibold).tracking(-0.6); Spacer(); CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub) }
                    if e["enough"].bool { EstimateBody(e: e) }
                    else {
                        Text("Servono almeno 3 giorni completi e la variazione di peso per stimare il dispendio.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
                        if !energy.isNull { sumRow("Dal profilo", Fmt.kcal(energy["tdee"].double), t: t).padding(.top, 8) }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Mostra come si calcola")
        }
    }

    private func sumRow(_ a: String, _ b: String, t: CraftTheme) -> some View {
        HStack { Text(L10n.s(a)).nutFont(15); Spacer(); Text(L10n.s(b)).nutFont(15, .semibold) }.frame(minHeight: 40).nutTopRule()
    }
}

/// I sette giorni della settimana. Ogni colonna è larga almeno 44 pt e cresce con il testo: quando non ci stanno tutte
/// scorrono, partendo da oggi, e una riga dice che si può scorrere.
private struct NutWeekChart: View {
    let days: [J]
    let key: String
    let unit: String
    let goal: Double?
    let scale: Double
    let open: (String) -> Void
    @State private var width: CGFloat = 0
    /// Quanto è cresciuto il testo (1 = misura normale).
    @ScaledMetric(relativeTo: .body) private var grow: CGFloat = 1
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let col = max(44 * max(grow, 1), width / 7)
        let scrolls = width > 0 && col * 7 > width + 1
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: scrolls) {
                columns(col, t).frame(width: col * 7)
            }.defaultScrollAnchor(.trailing).scrollDisabled(!scrolls).scrollClipDisabled(!scrolls)
            if scrolls {
                HStack(spacing: 4) {
                    CraftIcon(name: "left", size: 16).accessibilityHidden(true)
                    Text("Scorri per vedere gli altri giorni").nutFont(13)
                }.foregroundStyle(t.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func columns(_ col: CGFloat, _ t: CraftTheme) -> some View {
        VStack(spacing: 4) {
            GeometryReader { g in
                let h = g.size.height
                ZStack(alignment: .bottomLeading) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                            let v = d[key].double ?? 0
                            Button { open(d["date"].str) } label: {
                                ZStack(alignment: .bottom) {
                                    Color.clear
                                    Group {
                                        if i == days.count - 1 {
                                            UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).strokeBorder(t.edge, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                        } else { UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).fill(t.action) }
                                    }.frame(height: barHeight(v, h)).padding(.horizontal, 4)
                                }.contentShape(Rectangle())
                            }.buttonStyle(CraftPressStyle(scale: 1)).frame(width: col).accessibilityLabel("\(Fmt.date(d["date"].str, .weekday)): \(NutFormat.int(v)) \(unit)").accessibilityHint("Apre i pasti del giorno")
                        }
                    }
                    if let goal {
                        DashLine().stroke(t.nutFood, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])).frame(height: 2).offset(y: -CGFloat(goal / scale) * h).allowsHitTesting(false)
                    }
                    // I numeri stanno sopra la linea dell'obiettivo, che altrimenti li attraversa.
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                            let v = d[key].double ?? 0
                            Text(L10n.s(NutFormat.int(v))).nutFont(13, .medium).foregroundStyle(t.ink).padding(.horizontal, 1).background(t.surface).fixedSize()
                                .padding(.bottom, barHeight(v, h) + 3).frame(width: col)
                        }
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
                // Il numero della colonna più alta esce sopra, non sotto l'asse.
                .frame(height: h, alignment: .bottom)
                .overlay(alignment: .bottom) { Rectangle().fill(t.edge).frame(height: 1) }
            }.frame(height: 196).padding(.top, 32 * max(grow, 1))
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let last = i == days.count - 1
                    VStack(spacing: 0) {
                        Text(L10n.s(last ? "oggi" : weekday(d["date"].str))); Text(L10n.s(String(Int(d["date"].str.suffix(2)) ?? 0)))
                    }.nutFont(13, last ? .semibold : .regular).foregroundStyle(last ? t.ink : t.sub).frame(width: col)
                }
            }.accessibilityHidden(true)
        }
    }

    private func barHeight(_ v: Double, _ h: CGFloat) -> CGFloat { max(0, CGFloat(v / scale) * h) }
    private func weekday(_ iso: String) -> String {
        guard let d = CoreStore.dayFormatter.date(from: iso) else { return "" }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "EEE"
        return f.string(from: d).replacingOccurrences(of: ".", with: "")
    }
}

/// Dispendio adattivo: cifra, fascia di incertezza e, se ci sono più settimane, l'andamento.
private struct NutAdaptiveBody: View {
    @ScaledMetric private var typeScale: CGFloat = 100
    let e: J
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let low = e["low_kcal"].double ?? 0, high = e["high_kcal"].double ?? 0
        VStack(alignment: .leading, spacing: 0) {
            (Text(L10n.s(NutFormat.int(e["expenditure_kcal"].double) + " kcal")).font(.system(size: 34 * typeScale / 100, weight: .semibold)).tracking(-1.3) + Text(" al giorno").font(.system(size: 15 * typeScale / 100)).foregroundStyle(t.sub)).padding(.top, 2)
            Text("Probabilmente fra \(NutFormat.int(low)) e \(NutFormat.int(high)) kcal").nutFont(13).foregroundStyle(t.sub)
            if e["series"].array.count > 1 { chart(e["series"].array, t: t).frame(height: 90).padding(.top, 10) }
            Text("Da \(e["logged_days"].int ?? 0) giorni registrati e \(e["weighings"].int ?? 0) pesate negli ultimi \(e["window_days"].int ?? 28).").nutFont(13).foregroundStyle(t.sub).padding(.top, 8)
        }
    }

    /// La fascia è l'incertezza, la linea la stima.
    private func chart(_ points: [J], t: CraftTheme) -> some View {
        let lo = points.compactMap { $0["low"].double }.min() ?? 0
        let hi = points.compactMap { $0["high"].double }.max() ?? 1
        return Canvas { ctx, size in
            func p(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: size.width * CGFloat(i) / CGFloat(points.count - 1), y: size.height * CGFloat(1 - (v - lo) / max(1, hi - lo)))
            }
            var band = Path()
            for (i, x) in points.enumerated() { i == 0 ? band.move(to: p(i, x["high"].double ?? 0)) : band.addLine(to: p(i, x["high"].double ?? 0)) }
            for (i, x) in points.enumerated().reversed() { band.addLine(to: p(i, x["low"].double ?? 0)) }
            band.closeSubpath()
            ctx.fill(band, with: .color(t.nutFood.opacity(0.18)))
            var line = Path()
            for (i, x) in points.enumerated() { i == 0 ? line.move(to: p(i, x["value"].double ?? 0)) : line.addLine(to: p(i, x["value"].double ?? 0)) }
            ctx.stroke(line, with: .color(t.nutFood), lineWidth: 2)
        }
        .accessibilityLabel("Andamento del dispendio stimato nelle ultime settimane")
    }
}

/// Peso di fondo: i punti sono le pesate, la linea la media mobile giornaliera.
private struct NutWeightTrend: View {
    let points: [J]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let values = points.flatMap { [$0["trend"].double, $0["weight"].double].compactMap { $0 } }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let now = points.last?["trend"].double ?? 0
        NutCard(pad: true) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Fmt.n(now, digits: 1)) kg").nutFont(28, .semibold).tracking(-1)
                Text("peso di fondo").nutFont(15).foregroundStyle(t.sub)
            }
            Canvas { ctx, size in
                func p(_ i: Int, _ v: Double) -> CGPoint {
                    CGPoint(x: 3 + (size.width - 6) * CGFloat(i) / CGFloat(points.count - 1), y: 3 + (size.height - 6) * CGFloat(1 - (v - lo) / max(0.5, hi - lo)))
                }
                var line = Path()
                for (i, x) in points.enumerated() {
                    if let w = x["weight"].double { let c = p(i, w); ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(t.sub.opacity(0.7))) }
                    let c = p(i, x["trend"].double ?? 0)
                    i == 0 ? line.move(to: c) : line.addLine(to: c)
                }
                ctx.stroke(line, with: .color(t.nutFood), lineWidth: 2.5)
            }
            .frame(height: 110).padding(.top, 8)
            .accessibilityLabel("Andamento del peso: media di fondo da \(Fmt.n(points.first?["trend"].double ?? 0, digits: 1)) a \(Fmt.n(now, digits: 1)) chili")
            HStack {
                Text(L10n.s(Fmt.date(points.first?["date"].str ?? "", .short))); Spacer(); Text(L10n.s(Fmt.date(points.last?["date"].str ?? "", .short)))
            }.nutFont(13).foregroundStyle(t.sub)
            Text("I punti sono le pesate, la linea è la media mobile.").nutFont(13).foregroundStyle(t.sub).padding(.top, 6)
        }
    }
}

/// Cifra grande, media mangiata e contributo del peso (Settimana e Il calcolo).
private struct EstimateBody: View {
    @ScaledMetric private var typeScale: CGFloat = 100
    let e: J
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let delta = e["delta_kcal"].double ?? 0
        VStack(alignment: .leading, spacing: 0) {
            (Text(L10n.s(NutFormat.int(e["expenditure_kcal"].double) + " kcal")).font(.system(size: 34 * typeScale / 100, weight: .semibold)).tracking(-1.3) + Text(" al giorno").font(.system(size: 15 * typeScale / 100)).foregroundStyle(t.sub)).padding(.top, 2)
            row("Media mangiata", String(localized: "\(e["complete_days"].int ?? 0) giorni completi"), NutFormat.int(e["average_kcal"].double) + " kcal", t).padding(.top, 12)
            row(String(localized: "Dal peso: \(NutFormat.minus(e["weekly_change_kg"].double ?? 0)) kg a settimana"), nil, NutFormat.signed(-delta) + " kcal", t).nutTopRule()
            Text("Stima: cambia con più dati.").nutFont(13).foregroundStyle(t.sub).padding(.top, 8).padding(.horizontal, 5)
        }
    }
    private func row(_ a: String, _ detail: String?, _ b: String, _ t: CraftTheme) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) { Text(L10n.s(a)).nutFont(15); if let detail { Text(L10n.s(detail)).nutFont(13).foregroundStyle(t.sub) } }
            Spacer(minLength: 6); Text(L10n.s(b)).nutFont(15, .semibold)
        }.frame(minHeight: 40).padding(.vertical, 4).overlay(alignment: .top) { Rectangle().fill(t.rule).frame(height: 1) }
    }
}

private struct DashLine: Shape {
    func path(in r: CGRect) -> Path { var p = Path(); p.move(to: .init(x: 0, y: r.midY)); p.addLine(to: .init(x: r.width, y: r.midY)); return p }
}

// MARK: - Il calcolo

struct NutCalcScreen: View {
    @State private var error: String?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let w = core.nutGet("nutrition.week", ["date": core.today])
        let e = w["estimate"]
        let a = core.nutGet("nutrition.energy.adaptive", ["date": core.today])
        NutScreen(title: "Il calcolo") {
            if a["weight_trend"].array.count > 1 { NutWeightTrend(points: a["weight_trend"].array) }
            if a["enough"].bool {
                NutCard(pad: true) {
                    Text("Dispendio stimato").nutFont(20, .semibold).tracking(-0.6)
                    NutAdaptiveBody(e: a)
                }
                NutCard(pad: true) {
                    Text("Come si calcola").nutFont(20, .semibold).tracking(-0.6)
                    Text("Quello che mangi in media, corretto con quanto cambia il peso. Si assume che 1 kg valga circa 7.700 kcal: è una convenzione.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6).padding(.bottom, 8)
                    line("Media mangiata al giorno", NutFormat.int(a["average_kcal"].double) + " kcal", t)
                    line(String(localized: "Peso: \(NutFormat.minus(a["weekly_change_kg"].double ?? 0)) kg a settimana"), NutFormat.signed(a["from_weight_kcal"].double ?? 0) + " kcal", t)
                    line("Dispendio", NutFormat.int(a["expenditure_kcal"].double) + " kcal", t)
                    Text("La fascia si allarga se i giorni o le pesate variano molto. Non vede ciò che non registri.").nutFont(13).foregroundStyle(t.sub).padding(.top, 8)
                }
                useCard(a["target_kcal"].double, "Dal dispendio misurato, con la variazione di peso scelta nel profilo.", t)
            } else {
                NutNote(String(localized: "La stima che si adatta al peso parte con \(a["need_logged_days"].int ?? 6) giorni registrati e \(a["need_weighings"].int ?? 4) pesate su due settimane (ora \(a["logged_days"].int ?? 0) e \(a["weighings"].int ?? 0))."))
            }
            if !a["enough"].bool { NutCard(pad: true) {
                Text("Dispendio stimato").nutFont(20, .semibold).tracking(-0.6)
                if e["enough"].bool { EstimateBody(e: e) }
                else { Text("Servono almeno 3 giorni completi registrati e la variazione di peso nel profilo.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6) }
            } }
            if e["enough"].bool && !a["enough"].bool {
                NutCard(pad: true) {
                    Text("Come si calcola").nutFont(20, .semibold).tracking(-0.6)
                    Text("Si assume che 1 kg di peso valga circa 7.700 kcal: è una convenzione.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6).padding(.bottom, 8)
                    line("\(NutFormat.minus(abs(e["weekly_change_kg"].double ?? 0))) kg × 7.700 kcal", NutFormat.int(e["weekly_kcal"].double) + " kcal", t).padding(.top, 0)
                    line(String(localized: "\(NutFormat.int(e["weekly_kcal"].double)) kcal : 7 giorni"), NutFormat.int(abs(e["delta_kcal"].double ?? 0)) + " kcal", t)
                }
            }
            let energy = w["energy"]
            if !energy.isNull {
                NutCard(pad: true) {
                    Text("Dal profilo").nutFont(20, .semibold).tracking(-0.6)
                    Text("Con la formula di Mifflin–St Jeor e il livello di attività.").nutFont(15).foregroundStyle(t.sub).padding(.top, 6).padding(.bottom, 8)
                    line("Metabolismo basale", NutFormat.int(energy["bmr"].double) + " kcal", t)
                    line("Con l'attività", NutFormat.int(energy["tdee"].double) + " kcal", t)
                }
                if !a["enough"].bool { useCard(energy["target_kcal"].double, "Dal profilo, con la variazione di peso scelta.", t) }
            }
            if let error { NutWarn(text: error) }
        }
    }

    @ViewBuilder private func useCard(_ target: Double?, _ why: String, _ t: CraftTheme) -> some View {
        if let target {
            let same = core.nutGet("nutrition.goals.get", ["date": core.today])["kcal"].double == target
            NutCard(pad: true) {
                Text("Obiettivo suggerito: \(NutFormat.int(target)) kcal").nutFont(17, .semibold)
                Text(L10n.s(why)).nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                NutButton(title: same ? L10n.s("È il tuo obiettivo") : L10n.s("Usa questo obiettivo"), style: .ghost, enabled: !same) { use(target) }.padding(.top, 10)
            }
        }
    }

    /// Cambia le calorie da oggi; i macro restano quelli di adesso.
    private func use(_ target: Double) {
        do {
            try NutGoalDraft.calories(core, target)
            error = nil
        } catch let e as CoreFailure { error = e.message } catch { self.error = "Non riesco a salvare." }
    }

    private func line(_ a: String, _ b: String, _ t: CraftTheme) -> some View {
        HStack { Text(L10n.s(a)).nutFont(15); Spacer(); Text(L10n.s(b)).nutFont(15, .semibold) }.frame(minHeight: 44).nutTopRule()
    }
}

// MARK: - Piano del nutrizionista

/// Registrare il piano mette le sue voci al posto di quelle previste in quei pasti: se ne spariscono, prima si chiede.
struct PlanLog {
    let days: [(date: String, meal: String?)], gone: [String]
    static func text(_ gone: [String]) -> String { String(localized: "Registrando il piano, queste voci previste escono dai pasti: \(gone.joined(separator: ", ")).") }
    /// «Oggi» e «Domani» solo se lo sono davvero: aperto dal diario di un altro giorno, il piano dice la data in cui si registra.
    static func tab(_ day: String, today: String) -> String { day == today ? "Oggi" : day == NutFormat.shift(today, days: 1) ? "Domani" : Fmt.date(day, .short) }
    static func title(_ day: String, today: String) -> String {
        let full = Fmt.date(day, .full)
        return day == today ? L10n.s("Registrare fra i pasti?") : String(localized: "Registrare fra i pasti di \(L10n.isItalian ? full.lowercased() : full)?")
    }
    /// Com'è andata: quanto è entrato e che cosa è rimasto fuori.
    static func said(_ total: Int, _ left: [String]) -> String {
        let out = left.isEmpty ? nil : String(localized: "Non registrati, perché non sono in catalogo: \(left.joined(separator: ", ")).")
        let done = total > 0 ? String(localized: "Registrati \(total) alimenti fra i pasti.") : nil
        return done == nil && out == nil ? L10n.s("Quei pasti sono già registrati.") : [done, out].compactMap { $0 }.joined(separator: " ")
    }

    /// Le voci previste che il piano non rimette uguali, con la stessa regola di `plan_log_removes` nel nucleo. Lancia se non si legge.
    @MainActor static func removes(_ core: CoreStore, _ date: String, meal: String?) throws -> [String] {
        let plan = try core.read("nutrition.plan.get", ["date": date])["items"].array.filter { !$0["food_id"].isNull }
        var out = Set<String>()
        func key(_ x: J) -> String { "\(x["food_id"].int ?? 0)|\(x["grams"].double ?? 0)" }
        for m in try core.read("nutrition.diary.day", ["date": date])["meals"].array where meal == nil || m["meal"].str == meal {
            let back = plan.filter { ($0["meal"].string ?? "Cena") == m["meal"].str }.map(key)
            // Un pasto che il piano non ha, o ha solo con alimenti fuori catalogo, non si tocca. Le voci veloci restano.
            guard !back.isEmpty else { continue }
            let own = m["items"].array.filter { !$0["quick"].bool }, eaten = Set(own.filter { $0["status"].str == "eaten" }.map(key))
            // Due previste e una sola nel piano: una sparisce. Se è già mangiata, il piano non la rimette.
            for (k, l) in Dictionary(grouping: own.filter { $0["planned"].bool }, by: key) where l.count > (eaten.contains(k) ? 0 : back.filter { $0 == k }.count) { out.insert(L10n.s(l[0]["name"].str)) }
        }
        return out.sorted()
    }
}

struct NutPlanScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var tab = 0
    @State private var importing = false
    @State private var message: String?
    @State private var swapOpen = false
    @State private var swapItems: [J] = []
    @State private var swapTitle = ""
    @State private var swapTarget: Int?
    @State private var shareOpen = false
    @State private var confirmOff = false
    @State private var pending: [String: Any]?
    @State private var pendingText = ""
    @State private var asked: PlanLog?

    private var baseDate: String { route["date"] ?? core.today }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let date = tab == 1 ? NutFormat.shift(baseDate, days: 1) : baseDate
        let plan = core.nutGet("nutrition.plan.get", ["date": date, "scope": tab == 2 ? "week" : "day"])
        let on = plan["enabled"].bool || route["show"] == "on"
        NutScreen(title: on ? L10n.s("Il tuo piano") : L10n.s("Piano")) {
            if pending != nil { previewCard(t) }
            if !on { offState(plan, t) } else { onState(plan, date: date, t: t) }
            if let message { NutWarn(text: message) }
        } dock: {
            if !on {
                NutDock(solid: true) {
                    if plan["has_plan"].bool { NutButton(title: "Accendi il piano") { core.perform("nutrition.plan.set_enabled", ["enabled": true]) } }
                    else { NutButton(title: "Importa il piano da un file") { importing = true } }
                }
            } else if tab == 0 {
                NutDock(solid: true) { NutButton(title: "Registra nei pasti", enabled: !plan["items"].array.isEmpty) { log(date) } }
            }
        }
        // «piano~show=anteprima»: un piano inventato per il confronto a schermo, senza scegliere un file.
        .onAppear { if route["show"] == "anteprima" { propose(["author": L10n.s("Studio di prova"), "items": [["date": core.today, "meal": L10n.s("Cena"), "name": L10n.s("Orzo perlato"), "grams": 80]]]) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in importFile(result) }
        .confirmationDialog("\(swapTitle): quale alimento cambiare?", isPresented: $swapOpen, titleVisibility: .visible) {
            ForEach(swapItems, id: \.id) { it in Button("\(L10n.s(it["name"].str)) · \(NutFormat.g(it["grams"].double, digits: 0))") { swapTarget = it["id"].int; pickReplacement() } }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Far vedere i pasti a \(plan["author"].str.isEmpty ? L10n.s("chi ha scritto il piano") : plan["author"].str)?", isPresented: $shareOpen, titleVisibility: .visible) {
            Button("Sì, può vederlo") { core.perform("nutrition.plan.set_share", ["share": true]) }
            Button("No, resta mio") { core.perform("nutrition.plan.set_share", ["share": false]) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Per ora non è collegato nulla: la scelta vale quando ci sarà un collegamento.") }
        .confirmationDialog(PlanLog.title(baseDate, today: core.today), isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), titleVisibility: .visible, presenting: asked) { a in
            Button("Registra e togli") { a.days.forEach { write($0.date) } }
            Button("Annulla", role: .cancel) {}
        } message: { a in Text(verbatim: PlanLog.text(a.gone)) }
        .confirmationDialog("Spegnere il piano?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Spegni il piano") { core.perform("nutrition.plan.set_enabled", ["enabled": false]) }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Il piano resta nel telefono, ma non compare più nei pasti.") }
    }

    private func previewCard(_ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text("Importare questo piano?").nutFont(20, .semibold).tracking(-0.6)
            Text(L10n.s(pendingText)).nutFont(15).foregroundStyle(t.sub).padding(.top, 6)
            NutButton(title: "Importa il piano") { confirmImport() }.padding(.top, 12)
            NutButton(title: "Annulla", style: .text) { pending = nil }
        }
    }

    @ViewBuilder private func offState(_ plan: J, _ t: CraftTheme) -> some View {
        NutGuideCard(key: "piano", title: "A cosa serve il piano",
                     text: "È l'elenco di cosa mangiare nei prossimi giorni: lo scrivi tu, lo importi o lo crei con la tua IA. Compare fra i pasti come «previsto» e riempie la spesa.",
                     actionTitle: "Scegli come averlo") { router.nutOpen("piano-guida") }
        NutCard(pad: true) {
            VStack(spacing: 6) {
                Text("Piano alimentare spento").nutFont(20, .semibold).tracking(-0.6).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                if !CraftStore.hidesUnfinished { Text("Accenderlo non fa vedere nulla al professionista.").nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center) }
                if !plan["has_plan"].bool { Text("Non c'è ancora un piano: puoi importarlo da un file.").nutFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 4) }
            }
        }
        // Design s8: da spento solo «Accendi il piano»; un altro file si importa dal piano acceso.
    }

    @ViewBuilder private func onState(_ plan: J, date: String, t: CraftTheme) -> some View {
        NutChips(items: [PlanLog.tab(baseDate, today: core.today), PlanLog.tab(NutFormat.shift(baseDate, days: 1), today: core.today), "Settimana"], selection: $tab)
        let items = plan["items"].array
        if items.isEmpty {
            NutCard(pad: true) { NutEmpty(icon: "doc", title: tab == 2 ? L10n.s("Niente in questa settimana") : L10n.s("Niente in programma"), text: "Il piano non ha pasti per questo periodo.") }
        } else {
            ForEach(groups(items), id: \.key) { g in
                NutCard {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            NutGlyph(name: "food")
                            Text(L10n.s(g.meal)).nutFont(17, .semibold).tracking(-0.3)
                            if tab == 2 { Text(L10n.s(Fmt.date(g.date, .weekday))).nutFont(13).foregroundStyle(t.sub) }
                            Spacer(); Text(L10n.s(g.time)).nutFont(13).foregroundStyle(t.sub)
                        }.frame(minHeight: 50)
                        ForEach(Array(g.items.enumerated()), id: \.element.id) { i, it in
                            HStack { Text(L10n.s(it["name"].str)).nutFont(15); Spacer(); Text(L10n.s(NutFormat.g(it["grams"].double, digits: 0))).nutFont(13).foregroundStyle(t.sub) }.frame(minHeight: 44).nutTopRule()
                        }
                        NutButton(title: "Cambia un alimento", style: .text) { swapItems = g.items; swapTitle = g.meal; swapOpen = true }
                            .accessibilityLabel("Cambia un alimento di \(L10n.s(g.meal).lowercased())").nutTopRule()
                    }
                }
            }
        }
        // Un piano scritto dalla tua IA non ha qualcuno a cui far vedere il diario: la riga non serve.
        let byAI = !plan["written_by"].str.isEmpty
        if !byAI && !CraftStore.hidesUnfinished { NutCard { NutRow(glyph: "lock", title: String(localized: "\(plan["author"].str.isEmpty ? L10n.s("Chi ha scritto il piano") : plan["author"].str) vede i pasti: \(plan["share_diary"].bool ? L10n.s("Sì") : L10n.s("No"))"), value: "Gestisci", chevron: true) { shareOpen = true } } }
        if byAI { NutNote(L10n.s("Scritto dalla tua IA") + (plan["updated"].str.isEmpty ? "" : String(localized: " · aggiornato il \(longDate(plan["updated"].str))")), center: true) }
        else if !plan["author"].str.isEmpty { NutNote(String(localized: "Scritto da \(plan["author"].str)") + (plan["updated"].str.isEmpty ? "" : String(localized: " · aggiornato il \(longDate(plan["updated"].str))")), center: true) }
        NutCard { NutRow(glyph: "list", title: "Spesa per questo piano", detail: "Cosa comprare nei prossimi giorni", chevron: true) { router.nutOpen("spesa") } }
        HStack { NutButton(title: "Importa un altro file", style: .text) { importing = true }; NutButton(title: "Spegni il piano", style: .text) { confirmOff = true } }
    }

    private func longDate(_ iso: String) -> String {
        let d = Fmt.date(iso, .medium)
        return d.hasPrefix("1 ") ? "1° " + d.dropFirst(2) : d
    }

    private struct Group { let key: String; let date: String; let meal: String; let time: String; let items: [J] }
    private func groups(_ items: [J]) -> [Group] {
        var out: [Group] = []
        for it in items {
            let key = it["date"].str + "|" + it["meal"].str
            if let i = out.firstIndex(where: { $0.key == key }) { out[i] = Group(key: key, date: out[i].date, meal: out[i].meal, time: out[i].time, items: out[i].items + [it]) }
            else { out.append(Group(key: key, date: it["date"].str, meal: it["meal"].str, time: it["time"].str, items: [it])) }
        }
        return out
    }

    private func pickReplacement() {
        guard let target = swapTarget else { return }
        let c = core
        NutPicker.shared.onPick = { food in c.perform("nutrition.plan.swap", ["id": target, "food_id": food["id"].int ?? 0]) }
        router.nutOpen("aggiungi", ["mode": "pick"])
    }

    private func log(_ date: String) {
        do {
            let gone = try PlanLog.removes(core, date, meal: nil)
            if gone.isEmpty { write(date) } else { asked = PlanLog(days: [(date, nil)], gone: gone) }
        } catch { message = error.localizedDescription }
    }

    private func write(_ date: String) {
        guard let r = core.perform("nutrition.plan.log", ["date": date]) else { return }
        let skipped = r["skipped"].array.map { L10n.s($0.str) }
        if skipped.isEmpty { router.nutPop(1) }
        else { message = PlanLog.said(r["logged"].int ?? 0, skipped) }
    }

    private func propose(_ args: [String: Any]) {
        do {
            var check = args
            check["preview"] = true
            let p = try core.run("nutrition.plan.import", check)
            var text = String(localized: "Alimenti nel file: \(p["count"].int ?? 0).")
            if let old = p["replaced"].int, old > 0 { text += String(localized: " Sostituisce il piano di ora (\(old)).") }
            let unknown = p["unknown"].array.map(\.str)
            if !unknown.isEmpty { text += String(localized: " Non sono fra i tuoi alimenti: \(unknown.prefix(5).joined(separator: ", "))\(unknown.count > 5 ? "…" : "").") }
            pendingText = text
            pending = args
            message = nil
        } catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a leggere il piano." }
    }

    private func confirmImport() {
        guard let args = pending else { return }
        pending = nil
        do { _ = try core.run("nutrition.plan.import", args) } catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a importare il piano." }
    }

    /// File JSON: { "author": "Studio A", "updated": "2026-12-01", "items": [{ "date", "meal", "time", "name", "grams" }] }
    private func importFile(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], obj["items"] is [Any] else {
                message = "Il file non ha il formato del piano: serve un oggetto con «items»."; return
            }
            var args = obj
            if args["author"] == nil { args["author"] = url.deletingPathExtension().lastPathComponent }
            propose(args)
        } catch { message = "Non riesco a leggere il file." }
    }
}

/// Due notifiche locali al giorno per la finestra di digiuno. Spente finché la persona non le chiede.
@MainActor
enum NutFastReminders {
    private static let ids = ["wc.nutri.fast.open", "wc.nutri.fast.close"]

    static func request() async -> Bool {
        guard Bundle.main.bundleIdentifier != nil else { return false }
        return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Dalla finestra che c'è adesso nell'archivio: se non c'è più, gli avvisi si tolgono.
    static func sync(_ core: CoreStore) async {
        // Se non si legge, gli avvisi che ci sono restano: toglierli li spegnerebbe senza dirlo.
        guard let w = try? window(core) else { return }
        await sync(on: w.on, from: w.from, to: w.to)
    }
    /// All'avvio: gli avvisi già in attesa qui prendono i testi e la lingua di adesso. Dove non ce ne sono non se ne accendono.
    static func renew(_ core: CoreStore) async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        if await UNUserNotificationCenter.current().pendingNotificationRequests().contains(where: { ids.contains($0.identifier) }) { await sync(core) }
    }
    static func window(_ core: CoreStore) throws -> (on: Bool, from: String, to: String) {
        let f = try core.read("nutrition.fast.get", ["time": core.nowTime])
        return (f["enabled"].bool && f["remind"].bool, f["from"].str, f["to"].str)
    }

    static func sync(on: Bool, from: String, to: String) async {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        guard on else { return }
        for (id, time, text) in [(ids[0], from, NoticeText.fast(opens: true, other: to)), (ids[1], to, NoticeText.fast(opens: false, other: from))] {
            let parts = time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let c = UNMutableNotificationContent(); c.title = text.title; c.body = text.body; c.sound = .default
            var when = DateComponents(); when.hour = parts[0]; when.minute = parts[1]
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
        }
    }
}
