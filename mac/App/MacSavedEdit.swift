import SwiftUI

// Ricette e pasti salvati in modifica. Elenco a sinistra, editor a destra. I valori per porzione li calcola il nucleo
// (`nutrition.recipes.preview`); salvataggi con `nutrition.recipes.save` e `nutrition.meals.save` (con id = modifica).

struct MacIngredient: Identifiable, Hashable {
    let id = UUID()
    var foodID: Int
    var name: String
    var grams: Double
}

/// Ciò che si scrive in una ricetta o in un pasto. Cambiando voce o pagina resta, e al ritorno si riprende.
struct MacSavedDraft: Equatable {
    var name = "", servings = 1.0, items: [MacIngredient] = []
    /// Le righe si riconoscono da ciò che c'è scritto: il loro id cambia a ogni lettura.
    func same(_ o: MacSavedDraft) -> Bool { name == o.name && servings == o.servings && items.map { [Double($0.foodID), $0.grams] } == o.items.map { [Double($0.foodID), $0.grams] } }
    static func items(_ r: J) -> [MacIngredient] { r["items"].array.map { MacIngredient(foodID: $0["food_id"].int ?? 0, name: $0["name"].str, grams: $0["grams"].double ?? 0) } }
    /// I grammi ancora nel campo entrano solo quando si esce dal campo: prima si esce, poi si va avanti.
    @MainActor static func settled(_ then: @escaping @MainActor () -> Void) {
        #if os(macOS)
        (NSApp.keyWindow ?? NSApp.windows.first { $0.firstResponder is NSText })?.makeFirstResponder(nil)
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
        DispatchQueue.main.async { then() }
    }
}
extension MacNavigator {
    /// Da dove si riparte e, se c'è una bozza, che cosa dire. Se intanto la voce è cambiata, salvando vale la bozza: si dice.
    func resume(_ key: String, _ there: MacSavedDraft) -> (MacSavedDraft, String?) {
        guard let d = savedDrafts[key] else { return (there, nil) }
        if d.was.same(there) { return (d.was, "Modifiche non ancora salvate, riprese da dove eri.") }
        savedDrafts[key] = (d.now, there)
        return (there, "Questa voce è cambiata altrove. Se salvi, vale la tua versione.")
    }
}

struct MacSavedView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var kind = "recipes"
    @State private var selection: Int?
    @State private var creating = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let recipes = core.get("nutrition.recipes.list").array
        let meals = core.get("nutrition.meals.list").array
        DeskSplit {
            VStack(spacing: 0) {
                DeskSegment(selection: Binding(get: { kind }, set: { k in MacSavedDraft.settled { kind = k } }), options: [("recipes", "Ricette"), ("meals", "Pasti salvati")]).padding(12)
                    .onChange(of: kind) { _, k in creating = false; selection = (k == "recipes" ? recipes : meals).first?["id"].int }
                List(selection: Binding(get: { creating ? nil : selection }, set: { selection = $0; creating = false })) {
                    if kind == "recipes" {
                        ForEach(recipes, id: \.id) { r in
                            row(r["name"].str, r["servings"].double == 1 ? String(localized: "\(MacFmt.number(r["per_serving"]["kcal"].double)) kcal a porzione · 1 porz.") : String(localized: "\(MacFmt.number(r["per_serving"]["kcal"].double)) kcal a porzione · \(MacFmt.number(r["servings"].double, 1)) porz."), t).deskSelected(!creating && selection == r["id"].int).tag(r["id"].int ?? 0)
                        }
                    } else {
                        ForEach(meals, id: \.id) { m in
                            row(m["name"].str, String(localized: "\(m["names"].array.count) alimenti · \(MacFmt.number(m["kcal"].double)) kcal"), t).deskSelected(!creating && selection == m["id"].int).tag(m["id"].int ?? 0)
                        }
                    }
                }
                .deskList()
                .overlay { if (kind == "recipes" ? recipes.isEmpty : meals.isEmpty) { MacEmptyState(icon: "bookmark", title: kind == "recipes" ? L10n.s("Nessuna ricetta") : L10n.s("Nessun pasto salvato"), text: "Con «Nuovo» ne crei uno.") } }
            }.deskSide(280, 320, 400)
            .onAppear { if selection == nil { selection = recipes.first?["id"].int } }
            Group {
                if creating || selection != nil {
                    if kind == "recipes" { MacRecipeEditor(id: creating ? nil : selection) { saved in creating = false; selection = saved }.id("r\(creating ? 0 : (selection ?? 0))") }
                    else { MacMealEditor(id: creating ? nil : selection) { saved in creating = false; selection = saved }.id("m\(creating ? 0 : (selection ?? 0))") }
                } else {
                    MacEmptyState(icon: "bookmark", title: "Scegli un elemento", text: "Ingredienti, grammi e valori per porzione compaiono qui, in modifica.")
                }
            }.frame(minWidth: 460)
        }
        .deskBar {
            Button { MacSavedDraft.settled { creating = true; selection = nil } } label: { Label(L10n.s(kind == "recipes" ? L10n.s("Nuova ricetta") : L10n.s("Nuovo pasto")), systemImage: "plus") }.help("Ne crea uno nuovo")
            NutMore()
        }
    }

    private func row(_ title: String, _ sub: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(L10n.s(title)).deskType(.body).lineLimit(1)
            Text(L10n.s(sub)).deskType(.note).foregroundStyle(DeskSub()).monospacedDigit().lineLimit(1)
        }.padding(.vertical, 2)
    }
}

/// Elenco di ingredienti in modifica: grammi, rimuovi, aggiungi con la ricerca degli alimenti.
struct MacIngredientList: View {
    @Binding var items: [MacIngredient]
    @State private var adding = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 6) {
            ForEach($items) { $it in
                HStack(spacing: 10) {
                    Text(L10n.s(it.name)).deskType(.body).lineLimit(1)
                    Spacer()
                    TextField("", value: $it.grams, format: .number).accessibilityLabel(String(localized: "Grammi, \(L10n.s(it.name))")).textFieldStyle(DeskFieldStyle()).frame(width: 70).multilineTextAlignment(.trailing)
                    Text("g").deskType(.note).foregroundStyle(t.sub)
                    Button { items.removeAll { $0.id == it.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.deskIcon).help("Toglie l'ingrediente")
                }
                Divider()
            }
            if items.isEmpty { Text("Nessun alimento.").deskType(.body).foregroundStyle(t.sub) }
            Button { adding = true } label: { Label("Aggiungi alimento", systemImage: "plus") }
                .deskOpener(adding)
                .deskBelow(isPresented: $adding, title: "Aggiungi alimento", instead: false) {
                    VStack(alignment: .trailing, spacing: 10) {
                        MacFoodPicker { picks in
                            items += picks.map { MacIngredient(foodID: $0.id, name: $0.name, grams: $0.grams) }; adding = false; return true
                        }
                        DeskLeaveButton { adding = false }
                    }.frame(maxWidth: 640, alignment: .leading)
                }
        }
    }
}

struct MacRecipeEditor: View {
    let id: Int?
    let done: (Int?) -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var servings = 1.0
    @State private var items: [MacIngredient] = []
    @State private var was = MacSavedDraft()
    @State private var resumed: String?
    @State private var loaded = false
    /// La voce c'è ma non si è letta: salvare i campi vuoti la coprirebbe.
    @State private var unread = false

    private var key: String { "r\(id ?? 0)" }
    private var now: MacSavedDraft { MacSavedDraft(name: name, servings: servings, items: items) }
    private func show(_ d: MacSavedDraft) { name = d.name; servings = d.servings; items = d.items }
    private func keep() { if loaded, !unread { nav.savedDrafts[key] = now.same(was) ? nil : (now, was) } }
    /// Salvata, eliminata o lasciata perdere: la bozza va via.
    private func settle(_ d: MacSavedDraft) { was = d; resumed = nil; nav.savedDrafts[key] = nil }
    private var payload: [[String: Any]] { items.map { ["food_id": $0.foodID, "grams": $0.grams] } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let preview = items.isEmpty || servings <= 0 ? J(nil) : core.get("nutrition.recipes.preview", ["servings": servings, "items": payload])
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacCard(title: id == nil ? L10n.s("Nuova ricetta") : String(localized: "Ricetta (cucina)"), icon: "book.pages", area: .nutrition) {
                    HStack {
                        TextField("Nome della ricetta", text: $name).accessibilityLabel("Nome della ricetta").textFieldStyle(DeskFieldStyle())
                        Text("Porzioni").deskType(.note).foregroundStyle(t.sub)
                        TextField("", value: $servings, format: .number).accessibilityLabel("Porzioni").textFieldStyle(DeskFieldStyle()).frame(width: 60).multilineTextAlignment(.trailing)
                    }
                    MacIngredientList(items: $items)
                }
                MacCard(title: "Per porzione", icon: "chart.pie", area: .nutrition) {
                    if preview.isNull { Text("Aggiungi un ingrediente per vedere i valori.").deskType(.body).foregroundStyle(t.sub) }
                    else {
                        let p = preview["per_serving"]
                        Text("\(MacFmt.number(p["kcal"].double)) kcal").deskType(.big, .semibold).monospacedDigit()
                        Text("Proteine \(MacFmt.number(p["protein"].double, 1)) g · Carboidrati \(MacFmt.number(p["carbs"].double, 1)) g · Grassi \(MacFmt.number(p["fat"].double, 1)) g · \(MacFmt.number(p["grams"].double)) g a porzione")
                            .deskType(.note).foregroundStyle(t.sub).monospacedDigit()
                    }
                }
                if unread { Text(verbatim: CoreStore.unread).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
                if let resumed, !now.same(was) { Text(L10n.s(resumed)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    if let id { MacSavedTrash { if UndoCenter.shared.remove(core, "nutrition.recipes.delete", ["id": id], name: name) { settle(now); done(nil) } } }
                    Spacer()
                    if !unread, !now.same(was) { Button("Annulla") { show(was); settle(was) }.help("Torna a ciò che è salvato") }
                    Button("Salva") {
                        var a: [String: Any] = ["name": name, "servings": servings, "items": payload]
                        if let id { a["id"] = id }
                        if let r = core.perform("nutrition.recipes.save", a) { settle(now); done(r["id"].int ?? id) }
                    }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || items.isEmpty || unread)
                }
            }.padding(20)
        }
        .background(MacStyle.window)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            var there = MacSavedDraft()
            if let id {
                guard let r = core.opened("nutrition.recipes.get", ["id": id]) else { unread = true; return }
                there = MacSavedDraft(name: r["name"].str, servings: r["servings"].double ?? 1, items: MacSavedDraft.items(r))
            }
            (was, resumed) = nav.resume(key, there); show(nav.savedDrafts[key]?.now ?? was)
        }
        .onChange(of: now) { keep() }.onDisappear { keep() }
    }
}

/// Un comando solo: il cestino, senza menu. Poi si può annullare.
private struct MacSavedTrash: View {
    let run: () -> Void
    var body: some View { Button(role: .destructive, action: run) { Image(systemName: "trash") }.buttonStyle(.deskIcon).help(L10n.s("Elimina")).accessibilityLabel("Elimina") }
}

struct MacMealEditor: View {
    let id: Int?
    let done: (Int?) -> Void
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var items: [MacIngredient] = []
    /// Gli alimenti come sono nell'archivio: nel diario vanno quelli.
    @State private var stored: [MacIngredient] = []
    @State private var was = MacSavedDraft()
    @State private var resumed: String?
    @State private var meal = "Pranzo"
    @State private var message: String?
    @State private var loaded = false
    /// La voce c'è ma non si è letta: salvare i campi vuoti la coprirebbe.
    @State private var unread = false

    private var key: String { "m\(id ?? 0)" }
    private var now: MacSavedDraft { MacSavedDraft(name: name, items: items) }
    private func show(_ d: MacSavedDraft) { name = d.name; items = d.items }
    private func keep() { if loaded, !unread { nav.savedDrafts[key] = now.same(was) ? nil : (now, was) } }
    /// Salvata, eliminata o lasciata perdere: la bozza va via.
    private func settle(_ d: MacSavedDraft) { was = d; resumed = nil; nav.savedDrafts[key] = nil }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacCard(title: id == nil ? L10n.s("Nuovo pasto") : L10n.s("Pasto salvato"), icon: "bookmark", area: .nutrition) {
                    TextField("Nome del pasto", text: $name).accessibilityLabel("Nome del pasto").textFieldStyle(DeskFieldStyle())
                    MacIngredientList(items: $items)
                }
                if let id {
                    MacCard(title: NutDay.meals(core.today, nav.dayOffset), icon: "plus.circle", area: .nutrition) {
                        HStack {
                            DeskPick { Picker("Pasto", selection: $meal) { ForEach(["Colazione", "Pranzo", "Cena", "Spuntino"], id: \.self) { Text(L10n.s($0)) } } }
                            Button(NutDay.add(core.today, nav.dayOffset)) {
                                MacSavedDraft.settled {
                                    guard items == stored else { return }
                                    if let r = core.perform("nutrition.meals.add_to_diary", ["id": id, "date": MacFmt.shift(core.today, days: nav.dayOffset), "meal": meal]) { message = String(localized: "Aggiunti \(r["count"].int ?? 0) alimenti a \(meal).") }
                                }
                            }.disabled(items != stored)
                        }
                        if items != stored { Text("Salva le modifiche, poi aggiungi il pasto.").deskType(.note).foregroundStyle(t.sub) }
                        if items == stored, let message { Text(L10n.s(message)).deskType(.note).foregroundStyle(t.sub) }
                    }
                }
                if unread { Text(verbatim: CoreStore.unread).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
                if let resumed, !now.same(was) { Text(L10n.s(resumed)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    if let id { MacSavedTrash { if UndoCenter.shared.remove(core, "nutrition.meals.delete", ["id": id], name: name) { settle(now); done(nil) } } }
                    Spacer()
                    if !unread, !now.same(was) { Button("Annulla") { show(was); settle(was) }.help("Torna a ciò che è salvato") }
                    Button("Salva") {
                        var a: [String: Any] = ["name": name, "items": items.map { ["food_id": $0.foodID, "grams": $0.grams] }]
                        if let id { a["id"] = id }
                        if let r = core.perform("nutrition.meals.save", a) { stored = items; settle(now); done(r["id"].int ?? id) }
                    }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || items.isEmpty || unread)
                }
            }.padding(20)
        }
        .background(MacStyle.window)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            var there = MacSavedDraft()
            if let id {
                guard let m = core.opened("nutrition.meals.get", ["id": id]) else { unread = true; return }
                there = MacSavedDraft(name: m["name"].str, items: MacSavedDraft.items(m))
            }
            (was, resumed) = nav.resume(key, there); stored = was.items; show(nav.savedDrafts[key]?.now ?? was)
        }
        .onChange(of: now) { keep() }.onDisappear { keep() }
    }
}

// MARK: - Voce rapida (solo kcal e macro)

/// Foglio della voce rapida: `nutrition.diary.quick_save` (con `id` modifica), `quick_delete` la toglie.
struct MacQuickEntrySheet: View {
    let date: String
    var existing: J?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var meal = "Pranzo"
    @State private var label = ""
    @State private var kcal = 0.0
    @State private var protein = 0.0
    @State private var carbs = 0.0
    @State private var fat = 0.0
    @State private var time = ""
    /// L'alcol già salvato, che qui non ha un campo: vedi `NutQuickScreen.alcohol`.
    @State private var alcohol: [String: Any] = [:]
    /// La voce da modificare non si è letta: salvarla la svuoterebbe.
    @State private var unread = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.s(existing == nil ? L10n.s("Voce rapida") : L10n.s("Modifica la voce rapida"))).deskType(.big, .semibold)
            if unread { Text(verbatim: CoreStore.unread).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
            Text("Per quando non hai un alimento da cercare: scrivi le calorie, oppure solo i macro e le calorie le calcola il nucleo.").deskType(.note).foregroundStyle(DeskSub())
            DeskForm {
                Picker("Pasto", selection: $meal) { ForEach(["Colazione", "Pranzo", "Cena", "Spuntino"], id: \.self) { Text(L10n.s($0)) } }.deskRow("Pasto", menu: true)
                TextField("Nome (facoltativo)", text: $label, prompt: Text("")).deskRow("Nome (facoltativo)")
                TextField("Orario (HH:MM, facoltativo)", text: $time, prompt: Text("")).deskRow("Orario (HH:MM, facoltativo)")
                TextField("kcal", value: $kcal, format: .number, prompt: Text("")).deskRow("kcal")
                TextField("Proteine (g)", value: $protein, format: .number, prompt: Text("")).deskRow("Proteine (g)")
                TextField("Carboidrati (g)", value: $carbs, format: .number, prompt: Text("")).deskRow("Carboidrati (g)")
                TextField("Grassi (g)", value: $fat, format: .number, prompt: Text("")).deskRow("Grassi (g)")
            }
            HStack {
                if let existing { Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, "nutrition.diary.quick_delete", ["id": existing["quick_id"].int ?? existing["id"].int ?? 0], name: label.isEmpty ? L10n.s("Voce rapida") : label) { close() } } }
                Spacer()
                Button("Annulla") { close() }.deskCancel()
                Button("Salva") {
                    var a: [String: Any] = ["date": date, "meal": meal, "protein": protein, "carbs": carbs, "fat": fat]
                    a.merge(alcohol) { $1 }
                    if kcal > 0 { a["kcal"] = kcal }
                    if existing != nil || !label.isEmpty { a["label"] = label }
                    if existing != nil || !time.isEmpty { a["time"] = time }
                    if let existing { a["id"] = existing["quick_id"].int ?? existing["id"].int ?? 0 }
                    if core.perform("nutrition.diary.quick_save", a) != nil { close() }
                }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(unread || kcal <= 0 && protein + carbs + fat <= 0)
            }
        }.deskDraft([meal, label, time, "\(kcal)", "\(protein)", "\(carbs)", "\(fat)"]).deskSheet(width: 440, pad: 24)
        .onAppear {
            guard let e = existing, let id = e["quick_id"].int else { return }
            guard let q = core.opened("nutrition.diary.quick_get", ["id": id]) else { unread = true; return }
            meal = q["meal"].str.isEmpty ? meal : q["meal"].str; label = q["label"].str; time = q["time"].str
            kcal = q["kcal"].double ?? 0; protein = q["protein"].double ?? 0; carbs = q["carbs"].double ?? 0; fat = q["fat"].double ?? 0; alcohol = NutQuickScreen.alcohol(q)
        }
    }
}
