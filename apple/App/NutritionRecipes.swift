import SwiftUI

// Ricetta (vista e modifica), Salvati (pasti e ricette), pasto salvato e Nuovo alimento (alimento proprio).
// Comandi: recipes.get/list/save/delete/preview, meals.list/get/save/save_day/rename/delete/add_to_diary, foods.save/get.

/// Bozze non salvate, finché l'app è aperta: chiudere o tornare indietro non perde ciò che si è scritto.
@MainActor enum NutDrafts {
    fileprivate static var recipes: [Int: NutRecipeDraft] = [:]
    fileprivate static var foods: [String: [String]] = [:]
    static func forgetAll() { recipes = [:]; foods = [:] }
}

// MARK: - Ricetta

final class NutRecipeDraft: ObservableObject {
    struct Item: Identifiable { let id = UUID(); var foodId: Int; var name: String; var grams: String; var was: Double? }
    @Published var name = ""
    @Published var servings = 1.0
    @Published var items: [Item] = []
    var loaded = false
    private var original = ""
    private var signature: String { "\(name)|\(servings)|" + items.map { "\($0.foodId):\($0.grams)" }.joined(separator: ",") }
    /// Vero se c'è qualcosa di scritto e non ancora salvato.
    var dirty: Bool { loaded ? signature != original : !name.isEmpty || !items.isEmpty }
    /// Una ricetta che c'è già e non si è letta: i campi sono vuoti e salvarli la coprirebbe.
    func unread(_ id: Int?) -> Bool { id != nil && !loaded }
    /// La ricetta è cambiata altrove (il Mac, la tua IA) da quando si è letta qui.
    func elsewhere(_ r: J) -> Bool { guard loaded, !r.isNull else { return false }; let now = NutRecipeDraft(); now.load(r); return now.original != original }
    /// Senza niente di scritto si prende quella nuova; con una modifica in corso resta la modifica, e la pagina lo dice.
    func follow(_ r: J) { if !dirty, elsewhere(r) { loaded = false }; load(r) }
    func load(_ r: J) {
        guard !loaded, !r.isNull else { return }
        loaded = true
        name = r["name"].str
        servings = r["servings"].double ?? 1
        items = r["items"].array.map { Item(foodId: $0["food_id"].int ?? 0, name: $0["name"].str, grams: Fmt.typed($0["grams"].double ?? 0, digits: 1), was: $0["grams"].double) }
        original = signature
    }
    var payload: [[String: Any]] { items.compactMap { i in Fmt.read(i.grams, was: i.was, digits: 1).map { ["food_id": i.foodId, "grams": $0] } } }
}

struct NutRecipeScreen: View {
    @ScaledMetric private var typeScale: CGFloat = 100
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @StateObject private var draft: NutRecipeDraft
    @State private var editing: Bool
    @State private var portions = 1.0
    @State private var confirmDelete = false
    @State private var error: String?

    init(route: NutRoute) {
        self.route = route
        _editing = State(initialValue: route["new"] != nil || route["edit"] != nil)
        let key = route.int("id") ?? 0
        _draft = StateObject(wrappedValue: NutDrafts.recipes[key] ?? NutRecipeDraft())
    }

    private var recipeId: Int? { route.int("id") }
    private var meal: String { route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime) }
    private var date: String { route["date"] ?? core.today }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let r: J = recipeId.map { core.nutGet("nutrition.recipes.get", ["id": $0]) } ?? J(nil)
        let isNew = recipeId == nil
        Group {
            if editing { editor(r, isNew: isNew, t: t) } else { viewer(r, t: t) }
        }
        .onAppear { draft.follow(r) }
        .onChange(of: draft.elsewhere(r)) { _, on in if on { draft.follow(r) } }
        .onChange(of: r.isNull) { _, gone in if !gone, editing { draft.load(r) } }
        .onDisappear { NutDrafts.recipes[recipeId ?? 0] = draft.dirty ? draft : nil }
    }

    // MARK: Vista

    private func viewer(_ r: J, t: CraftTheme) -> some View {
        let per = r["per_serving"]
        let items = r["items"].array
        return NutScreen(title: r["name"].str.isEmpty ? L10n.s("Ricetta (cucina)") : r["name"].str,
                         trailing: r.isNull ? nil : NutTrail(icon: "pencil", label: "Modifica la ricetta") { draft.load(r); editing = true }) {
            if r.isNull {
                NutCard(pad: true) { NutEmpty(icon: "pot", title: "Ricetta non trovata", text: L10n.s("Potrebbe essere stata cancellata.")) }
            } else {
                NutCard(pad: true) {
                    (Text(L10n.s(NutFormat.int(per["kcal"].double) + " kcal")).font(.system(size: 34 * typeScale / 100, weight: .semibold)).tracking(-1.3) + Text(" a porzione").font(.system(size: 15 * typeScale / 100)).foregroundStyle(t.sub))
                        .accessibilityElement(children: .ignore).accessibilityLabel("\(NutFormat.int(per["kcal"].double)) kcal a porzione")
                    NutTrio(items: [("Proteine", NutFormat.g(per["protein"].double.map { $0.rounded() }, digits: 0)), ("Carboidrati", NutFormat.g(per["carbs"].double.map { $0.rounded() }, digits: 0)), ("Grassi", NutFormat.g(per["fat"].double.map { $0.rounded() }, digits: 0))]).padding(.top, 12)
                    NutStepper(title: portions == 1 ? L10n.s("1 porzione") : String(localized: "\(Fmt.n(portions, digits: 1)) porzioni"), minus: { portions = max(0.5, portions - 0.5) }, plus: { portions = min(20, portions + 0.5) }, minusLabel: "Meno porzioni", plusLabel: "Più porzioni").padding(.top, 12)
                }
                NutLabel(String(localized: "Ingredienti per \(Fmt.n(r["servings"].double, digits: 1)) \(r["servings"].double == 1 ? L10n.s("porzione") : L10n.s("porzioni"))"))
                NutCard {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                            NutRow(title: it["name"].str, detail: NutFormat.g(it["grams"].double), value: Fmt.kcal(it["kcal"].double), minHeight: 50).nutTopRule(i > 0)
                        }
                        HStack { Text("Totale").nutFont(15); Spacer(); Text(L10n.s(Fmt.kcal(r["total"]["kcal"].double))).nutFont(15) }
                            .frame(minHeight: 44).nutTopRule()
                        Button { draft.load(r); editing = true; pickIngredient() } label: {
                            HStack(spacing: 11) { CraftIcon(name: "plus", size: 18); Text("Aggiungi ingrediente").nutFont(15, .medium); Spacer() }
                                .frame(minHeight: 50).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).nutTopRule()
                    }
                }
            }
        } dock: {
            if !r.isNull, let fid = r["food_id"].int {
                NutDock(solid: true) { NutButton(title: nutAddTitle(meal, date)) { add(foodId: fid, per: per) } }
            }
        }
    }

    private func add(foodId: Int, per: J) {
        let grams = (per["grams"].double ?? 0) * portions
        let time = nutEntryTime(core: core, date: date, meal: meal)
        if core.perform("nutrition.diary.add", ["date": date, "meal": meal, "time": time, "items": [["food_id": foodId, "grams": grams]]]) != nil { router.nutPop(Int(route["pop"] ?? "1") ?? 1) }
    }

    // MARK: Modifica

    private func editor(_ r: J, isNew: Bool, t: CraftTheme) -> some View {
        let preview = core.nutGet("nutrition.recipes.preview", ["servings": draft.servings, "items": draft.payload])
        return NutScreen(title: isNew ? L10n.s("Nuova ricetta") : L10n.s("Modifica la ricetta"), lead: .close) {
            if draft.dirty {
                HStack {
                    NutNote("Bozza non salvata: resta qui se chiudi.")
                    Button("Scarta") { discard(r) }.nutFont(13, .semibold).buttonStyle(CraftPressStyle(scale: 1)).frame(minWidth: 60, minHeight: 44)
                }
            }
            NutField(label: "Nome", placeholder: "Per esempio Riso e pollo", text: Binding(get: { draft.name }, set: { draft.name = $0 }))
            NutCard(pad: true) {
                (Text(L10n.s(NutFormat.int(preview["per_serving"]["kcal"].double) + " kcal")).font(.system(size: 34 * typeScale / 100, weight: .semibold)).tracking(-1.3) + Text(" a porzione").font(.system(size: 15 * typeScale / 100)).foregroundStyle(t.sub))
                NutTrio(items: [("Proteine", NutFormat.g(preview["per_serving"]["protein"].double.map { $0.rounded() }, digits: 0)), ("Carboidrati", NutFormat.g(preview["per_serving"]["carbs"].double.map { $0.rounded() }, digits: 0)), ("Grassi", NutFormat.g(preview["per_serving"]["fat"].double.map { $0.rounded() }, digits: 0))]).padding(.top, 12)
                NutStepper(title: "\(Fmt.n(draft.servings, digits: 1)) \(draft.servings == 1 ? L10n.s("porzione") : L10n.s("porzioni"))", sub: "La ricetta è per", minus: { draft.servings = max(1, draft.servings - 1) }, plus: { draft.servings = min(100, draft.servings + 1) }, minusLabel: "Meno porzioni", plusLabel: "Più porzioni").padding(.top, 12)
            }
            NutLabel("Ingredienti")
            NutCard {
                VStack(spacing: 0) {
                    if draft.items.isEmpty { Text("Nessun ingrediente: aggiungine uno.").nutFont(15).foregroundStyle(t.sub).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 50) }
                    ForEach(Array(draft.items.enumerated()), id: \.element.id) { i, it in
                        HStack(spacing: 8) {
                            Text(L10n.s(it.name)).nutFont(15, .medium).lineLimit(2)
                            Spacer(minLength: 4)
                            NutInput(text: Binding(get: { draft.items[safe: i]?.grams ?? "" }, set: { if draft.items.indices.contains(i) { draft.items[i].grams = $0 } }), unit: "g", placeholder: "0", width: 70, label: String(localized: "Grammi di \(it.name)"))
                            Button { if draft.items.indices.contains(i) { draft.items.remove(at: i) } } label: { Image(systemName: "minus.circle").nutFont(20).foregroundStyle(t.sub).frame(width: 44, height: 44) }
                                .buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Togli \(L10n.s(it.name))")
                        }.frame(minHeight: 50).nutTopRule(i > 0)
                    }
                    Button { pickIngredient() } label: {
                        HStack(spacing: 11) { CraftIcon(name: "plus", size: 18); Text("Aggiungi ingrediente").nutFont(15, .medium); Spacer() }.frame(minHeight: 50).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).nutTopRule(!draft.items.isEmpty)
                }
            }
            if draft.dirty, draft.elsewhere(r) { NutWarn(text: L10n.s("Questa voce è cambiata altrove. Se salvi, vale la tua versione.")) }
            if let error = draft.unread(recipeId) ? CoreStore.unread : error { NutWarn(text: error) }
            if !isNew { NutButton(title: "Elimina la ricetta", style: .danger) { confirmDelete = true } }
        } dock: {
            NutDock(solid: true) { NutButton(title: "Salva la ricetta", enabled: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && !draft.items.isEmpty && !draft.unread(recipeId)) { save(isNew: isNew) } }
        }
        .confirmationDialog("Eliminare la ricetta?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina la ricetta", role: .destructive) { if let id = recipeId, core.perform("nutrition.recipes.delete", ["id": id]) != nil { router.nutPop(2) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("I pasti già registrati con questa ricetta restano nei pasti.") }
    }

    private func discard(_ r: J) {
        draft.loaded = false
        draft.name = ""; draft.servings = 1; draft.items = []
        if !r.isNull { draft.load(r) }
        error = nil
    }

    private func pickIngredient() {
        let d = draft
        NutPicker.shared.onPick = { food in
            d.items.append(.init(foodId: food["id"].int ?? 0, name: food["name"].str, grams: Fmt.typed(food["default_g"].double ?? 100, digits: 1), was: food["default_g"].double ?? 100))
        }
        router.nutOpen("aggiungi", ["mode": "pick"])
    }

    private func save(isNew: Bool) {
        var args: [String: Any] = ["name": draft.name, "servings": draft.servings, "items": draft.payload]
        if draft.payload.count != draft.items.count { error = "Controlla le quantità: ogni ingrediente ha bisogno dei grammi."; return }
        if let id = recipeId { args["id"] = id }
        do {
            let r = try core.run("nutrition.recipes.save", args)
            error = nil
            draft.loaded = false; draft.name = ""; draft.items = []; NutDrafts.recipes[recipeId ?? 0] = nil
            if isNew { router.nutPop(1); if let id = r["id"].int { router.nutOpen("ricetta", ["id": "\(id)", "meal": meal, "date": route["date"]]) } }
            else { draft.loaded = false; editing = false }
        } catch let e as CoreFailure { error = e.message } catch {}
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Salvati

struct NutSavedScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var info: String?
    private var other: Bool { route["date"].map { $0 != core.today } ?? false }

    private var meal: String { route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime) }

    var body: some View {
        let meals = core.nutGet("nutrition.meals.list").array
        let recipes = core.nutGet("nutrition.recipes.list").array
        NutScreen(title: "Ricette e pasti salvati") {
            NutLabel("Pasti salvati")
            NutCard {
                if meals.isEmpty { Text("Nessun pasto salvato. Dai pasti puoi salvare un pasto per rimetterlo con un tocco.").nutFont(15).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14) }
                VStack(spacing: 0) {
                    ForEach(Array(meals.enumerated()), id: \.element.id) { i, m in
                        HStack(spacing: 2) {
                            NutRow(glyph: "pot", title: m["name"].str, detail: m["names"].array.enumerated().map { $0.offset == 0 ? L10n.s($0.element.str) : L10n.s($0.element.str).lowercased() }.joined(separator: ", "), value: Fmt.kcal(m["kcal"].double)) {
                                router.nutOpen("salvato", ["id": m.id, "meal": meal, "date": route["date"], "time": route["time"]]) }
                            #if os(macOS)
                            trash(m["name"].str) { remove("nutrition.meals.delete", m) }
                            #endif
                        }.nutTopRule(i > 0).rowSwipe(delete: { remove("nutrition.meals.delete", m) })
                    }
                }
            }
            NutLabel("Ricette")
            NutCard {
                if recipes.isEmpty { Text("Nessuna ricetta. Creane una con gli ingredienti: i valori li calcola l'app.").nutFont(15).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14) }
                VStack(spacing: 0) {
                    ForEach(Array(recipes.enumerated()), id: \.element.id) { i, r in
                        HStack(spacing: 2) {
                            NutRow(glyph: "pot", title: r["name"].str, value: Fmt.kcal(r["per_serving"]["kcal"].double)) {
                                router.nutOpen("ricetta", ["id": r.id, "meal": meal, "date": route["date"]]) }
                            #if os(macOS)
                            trash(r["name"].str) { remove("nutrition.recipes.delete", r) }
                            #endif
                        }.nutTopRule(i > 0).rowSwipe(delete: { remove("nutrition.recipes.delete", r) })
                    }
                }
            }
            NutButton(title: other ? L10n.s("Salva ogni pasto del giorno come pasto") : L10n.s("Salva ogni pasto di oggi come pasto"), style: .ghost) { saveDay() }
            if let info { NutNote(info, center: true) }
        } dock: {
            NutDock(solid: true) { NutButton(title: "Nuova ricetta") { router.nutOpen("ricetta", ["new": "1", "meal": meal, "date": route["date"]]) } }
        }
    }

    private func remove(_ cmd: String, _ x: J) { UndoCenter.shared.remove(core, cmd, ["id": x["id"].int ?? 0], name: x["name"].str) }
    /// Un comando solo: il cestino, senza menu. Poi si può annullare.
    private func trash(_ name: String, delete: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: delete) { CraftIcon(name: "trash", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(CraftPressStyle(scale: 1)).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).accessibilityLabel("Elimina \(L10n.s(name))")
    }

    private func saveDay() {
        guard let r = core.perform("nutrition.meals.save_day", ["date": route["date"] ?? core.today]) else { return }
        let n = r["saved"].int ?? 0
        info = n == 0 ? (other ? L10n.s("In questo giorno non ci sono pasti registrati da salvare.") : L10n.s("Oggi non ci sono pasti registrati da salvare.")) : (n == 1 ? L10n.s("Salvato 1 pasto.") : String(localized: "Salvati \(n) pasti."))
    }
}

struct NutSavedMealScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var rename = false
    @State private var newName = ""
    private var meal: String { route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime) }
    private var date: String { route["date"] ?? core.today }

    var body: some View {
        let m = core.nutGet("nutrition.meals.get", ["id": route.int("id") ?? 0])
        NutScreen(title: m["name"].str.isEmpty ? L10n.s("Pasto salvato") : m["name"].str, trailing: NutTrail(icon: "pencil", label: "Rinomina") { newName = m["name"].str; rename = true }) {
            if m.isNull {
                NutCard(pad: true) { NutEmpty(icon: "pot", title: "Pasto non trovato", text: L10n.s("Potrebbe essere stato cancellato.")) }
            } else {
                NutCard {
                    VStack(spacing: 0) {
                        ForEach(Array(m["items"].array.enumerated()), id: \.offset) { i, it in
                            NutRow(title: it["name"].str, detail: NutFormat.g(it["grams"].double), value: Fmt.kcal(it["kcal"].double), minHeight: 50).nutTopRule(i > 0)
                        }
                        HStack { Text("Totale").nutFont(15); Spacer(); Text(L10n.s(Fmt.kcal(m["kcal"].double))).nutFont(15, .semibold) }.frame(minHeight: 40).nutTopRule()
                    }
                }
                NutButton(title: "Elimina il pasto salvato", style: .danger) { if UndoCenter.shared.remove(core, "nutrition.meals.delete", ["id": route.int("id") ?? 0], name: m["name"].str) { router.back() } }
            }
        } dock: {
            if !m.isNull { NutDock(solid: true) { NutButton(title: nutAddTitle(meal, date)) { add(m) } } }
        }
        .alert("Rinomina il pasto", isPresented: $rename) {
            TextField("Nome", text: $newName)
            Button("Salva") { if !newName.trimmingCharacters(in: .whitespaces).isEmpty { core.perform("nutrition.meals.rename", ["id": route.int("id") ?? 0, "name": newName]) } }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func add(_ m: J) {
        // Da «Registra» valgono l'ora scelta lì e il piatto in preparazione: si chiude solo questa schermata.
        let time = route["time"] ?? nutEntryTime(core: core, date: date, meal: meal)
        if core.perform("nutrition.meals.add_to_diary", ["id": m["id"].int ?? 0, "date": date, "meal": meal, "time": time]) != nil { router.nutPop(Int(route["pop"] ?? "2") ?? 2) }
    }
}

// La lista della spesa sta in NutritionShopping.swift.

// MARK: - Nuovo alimento (alimento proprio)

struct NutNewFoodScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var salt = ""
    @State private var sugar = ""
    @State private var saturated = ""
    @State private var fiber = ""
    @State private var barcode = ""
    @State private var portion = ""
    @State private var portionName = ""
    /// Marca letta online o già salvata (non c'è un campo: si salva com'è).
    @State private var brand = ""
    @State private var more = false
    @State private var loaded = false
    @State private var error: String?
    @State private var original: [String] = []
    @State private var restored = false
    @State private var done = false
    /// L'alimento da correggere non si è letto: salvarlo lo svuoterebbe.
    @State private var unread = false

    private var editId: Int? { route.int("edit") }
    /// I numeri con cui i campi sono stati riempiti, con le cifre mostrate: chi non li tocca li ritrova interi.
    @State private var was: [String: (value: Double, digits: Int)] = [:]
    private func fill(_ key: String, _ v: Double?, _ digits: Int) -> String {
        guard let v else { return "" }
        was[key] = (v, digits); return Fmt.typed(v, digits: digits)
    }
    private func number(_ key: String, _ text: String) -> Double? { Fmt.read(text, was: was[key]?.value, digits: was[key]?.digits ?? 2) }

    private var draftKey: String { editId.map { "edit-\($0)" } ?? "new-" + (route["barcode"] ?? route["name"] ?? "") }
    private var fields: [String] { [name, kcal, protein, carbs, fat, salt, sugar, saturated, fiber, barcode, portion, portionName] }
    private func apply(_ v: [String]) {
        guard v.count == 12 else { return }
        name = v[0]; kcal = v[1]; protein = v[2]; carbs = v[3]; fat = v[4]; salt = v[5]; sugar = v[6]; saturated = v[7]; fiber = v[8]; barcode = v[9]; portion = v[10]; portionName = v[11]
        more = !sugar.isEmpty || !saturated.isEmpty || !fiber.isEmpty || !portionName.isEmpty
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: editId == nil ? L10n.s("Nuovo alimento") : L10n.s("Correggi alimento")) {
            if restored {
                HStack {
                    NutNote("Bozza ripresa da prima.")
                    Button("Scarta") { apply(original); restored = false; NutDrafts.foods[draftKey] = nil }.nutFont(13, .semibold).buttonStyle(CraftPressStyle(scale: 1)).frame(minWidth: 60, minHeight: 44)
                }
            }
            if route["label"] != nil { NutNote("Valori letti dalla foto dell’etichetta: possono essere sbagliati. Controllali uno per uno prima di salvare.") }
            NutField(label: "Nome", placeholder: "Come lo chiami", text: $name)
            NutLabel("Valori per 100 g, dall’etichetta")
            NutCard {
                VStack(spacing: 0) {
                    inputRow("Energia", $kcal, "kcal", placeholder: "0")
                    inputRow("Proteine", $protein, "g", placeholder: "0").nutTopRule()
                    inputRow("Carboidrati", $carbs, "g", placeholder: "0").nutTopRule()
                    inputRow("Grassi", $fat, "g", placeholder: "0").nutTopRule()
                    inputRow("Sale", $salt, "g").nutTopRule()
                    if more {
                        inputRow("di cui zuccheri", $sugar, "g").nutTopRule()
                        inputRow("di cui saturi", $saturated, "g").nutTopRule()
                        inputRow("Fibre", $fiber, "g").nutTopRule()
                    }
                    Button { withAnimation(CraftMotion.standard) { more.toggle() } } label: {
                        HStack { Text(L10n.s(more ? L10n.s("Meno valori") : L10n.s("Altri valori"))).nutFont(15, .medium); Spacer(); Image(systemName: more ? "chevron.up" : "chevron.down").nutFont(12, .semibold).foregroundStyle(t.sub) }
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).nutTopRule()
                }
            }
            NutCard {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Codice a barre").nutFont(15, .medium)
                            TextField("Facoltativo", text: $barcode).textFieldStyle(.plain).nutFont(13).foregroundStyle(t.sub)
                                #if os(iOS)
                                .keyboardType(.numberPad)
                                #endif
                        }
                        Spacer()
                    }.frame(minHeight: 50)
                    HStack {
                        VStack(alignment: .leading, spacing: 0) { Text("Porzione abituale").nutFont(15, .medium); Text("Facoltativa").nutFont(13).foregroundStyle(t.sub) }
                        Spacer()
                        NutInput(text: $portion, unit: "g", placeholder: "0", width: 86, label: "Porzione abituale in grammi")
                    }.frame(minHeight: 50).nutTopRule()
                    if more {
                        HStack {
                            Text("Nome della porzione").nutFont(15, .medium); Spacer()
                            TextField("vasetto", text: $portionName).textFieldStyle(.plain).multilineTextAlignment(.trailing).nutFont(15).frame(maxWidth: 140)
                        }.frame(minHeight: 50).nutTopRule()
                    }
                }
            }
            if let error { NutWarn(text: error) }
        } dock: {
            NutDock(solid: true) { NutButton(title: editId == nil ? L10n.s("Salva l’alimento") : L10n.s("Salva le correzioni"), enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty && Fmt.read(kcal) != nil && !unread) { save() } }
        }
        .onAppear(perform: load)
        .onDisappear { if !unread { NutDrafts.foods[draftKey] = !done && loaded && fields != original ? fields : nil } }
    }

    private func inputRow(_ title: String, _ b: Binding<String>, _ unit: String, placeholder: String = "facoltativo") -> some View {
        HStack { Text(L10n.s(title)).nutFont(15, title.hasPrefix("di cui") ? .regular : .medium).padding(.leading, title.hasPrefix("di cui") ? 16 : 0); Spacer(); NutInput(text: b, unit: unit, placeholder: placeholder, label: title) }.frame(minHeight: 50)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let id = editId {
            guard let f = core.opened("nutrition.foods.get", ["id": id]) else { unread = true; error = CoreStore.unread; return }
            brand = f["brand"].str
            name = f["name"].str; kcal = fill("kcal", f["kcal"].double, 1); protein = fill("protein", f["protein"].double, 1); carbs = fill("carbs", f["carbs"].double, 1); fat = fill("fat", f["fat"].double, 1)
            salt = fill("salt", f["salt"].double, 2); sugar = fill("sugar", f["sugar"].double, 1); saturated = fill("saturated", f["saturated"].double, 1)
            fiber = fill("fiber", f["fiber"].double, 1); barcode = f["barcode"].str; portion = fill("portion", f["portion_g"].double, 1); portionName = f["portion_name"].str
            more = !sugar.isEmpty || !saturated.isEmpty || !fiber.isEmpty || !portionName.isEmpty
        } else {
            name = route["name"] ?? ""
            barcode = route["barcode"] ?? ""
            // Da un prodotto di Open Food Facts senza tutti i valori: quelli che c'erano sono già scritti, gli altri si completano.
            brand = route["brand"] ?? ""
            func fill(_ key: String) -> String { self.fill(key, route[key].flatMap(Double.init), 2) }
            kcal = fill("kcal"); protein = fill("protein"); carbs = fill("carbs"); fat = fill("fat"); fiber = fill("fiber"); sugar = fill("sugar"); saturated = fill("saturated"); salt = fill("salt")
            portion = fill("portion")
            more = !sugar.isEmpty || !saturated.isEmpty || !fiber.isEmpty
            // Valori di esempio del confronto con il design: solo se richiesti con l'id di prova.
            if route["demo"] != nil { kcal = "450"; protein = "7"; carbs = "68"; fat = "16"; portion = "30" }
        }
        original = fields
        if let d = NutDrafts.foods[draftKey] { apply(d); restored = true }
    }

    /// I campi scritti in un modo che non si legge, con il loro nome. Vuoto è ammesso.
    static func unreadable(_ fields: [(name: String, text: String)]) -> [String] {
        fields.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && (Fmt.plain($0.text) ?? -1) < 0 }.map { L10n.s($0.name) }
    }

    private func save() {
        let wrong = Self.unreadable([("Energia", kcal), ("Proteine", protein), ("Carboidrati", carbs), ("Grassi", fat), ("Sale", salt), ("di cui zuccheri", sugar), ("di cui saturi", saturated), ("Fibre", fiber), ("Porzione abituale", portion)])
        if !wrong.isEmpty {
            more = more || !Self.unreadable([("", sugar), ("", saturated), ("", fiber)]).isEmpty
            error = String(localized: "Scrivi solo numeri, senza unità: \(wrong.joined(separator: ", ")).")
            return
        }
        var args: [String: Any] = ["name": name, "kcal": number("kcal", kcal) ?? 0, "protein": number("protein", protein) ?? 0, "carbs": number("carbs", carbs) ?? 0, "fat": number("fat", fat) ?? 0, "barcode": barcode]
        if let v = number("salt", salt) { args["salt"] = v }
        if let v = number("sugar", sugar) { args["sugar"] = v }
        if let v = number("saturated", saturated) { args["saturated"] = v }
        if let v = number("fiber", fiber) { args["fiber"] = v }
        if let v = number("portion", portion) { args["portion_g"] = v }
        if !portionName.trimmingCharacters(in: .whitespaces).isEmpty { args["portion_name"] = portionName }
        if let id = editId { args["id"] = id }
        if !brand.isEmpty { args["brand"] = brand }
        do {
            let r = try core.run("nutrition.foods.save", args)
            error = nil
            done = true; NutDrafts.foods[draftKey] = nil
            if editId == nil, let id = r["id"].int, router.nutCreated(id, kept: route.int("scelti")) { return }
            if editId == nil, route["then"] == "scheda", let id = r["id"].int {
                router.nutPop(2)
                router.nutOpen("scheda", ["food": "\(id)", "meal": route["meal"], "date": route["date"]])
            } else { router.nutPop(1) }
        } catch let e as CoreFailure { error = e.message } catch {}
    }
}
