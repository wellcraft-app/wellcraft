import SwiftUI

// Alimenti. Ogni lettura e scrittura passa dai comandi `nutrition.*` del nucleo.

// MARK: - Alimenti

private struct FoodRow: Identifiable, Hashable {
    /// Testo: le voci del catalogo hanno id «usda:N», gli alimenti propri un numero. Come numero, le voci del catalogo
    /// avevano tutte id 0: si confondevano e il pannello chiedeva un alimento che non c'è.
    let id: String
    let name, brand, source: String
    let kcal, protein, carbs, fat: Double
    let favorite, custom: Bool
    init(_ f: J) {
        id = f["id"].str; name = f["custom"].bool ? f["name"].str : L10n.s(f["name"].str); brand = f["brand"].str; source = f["source"].str
        kcal = f["kcal"].double ?? 0; protein = f["protein"].double ?? 0; carbs = f["carbs"].double ?? 0; fat = f["fat"].double ?? 0
        favorite = f["favorite"].bool; custom = f["custom"].bool
    }
}

struct MacFoodsView: View {
    @EnvironmentObject private var core: CoreStore
    @State private var scope = "all"
    @State private var query = ""
    @State private var selection: String?
    @State private var order = [KeyPathComparator(\FoodRow.name)]
    @State private var creating = false

    var body: some View {
        let list = core.get("nutrition.foods.list", ["q": query, "scope": scope]).array
        let rows = Array(list.prefix(500).map(FoodRow.init).sorted(using: order))
        DeskSplit {
            VStack(spacing: 0) {
                HStack {
                    DeskSegment(selection: $scope, options: [("all", "Tutti"), ("recent", "Recenti"), ("favorite", "Preferiti"), ("mine", "Miei")])
                    Spacer()
                    Text(L10n.s(list.count > 500 ? String(localized: "Primi 500 di \(list.count) · per 100 g") : String(localized: "\(list.count) alimenti · per 100 g"))).deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                }.padding(.horizontal, 12).padding(.vertical, 8)
                DeskTable(rows, selection: $selection, sortOrder: $order) {
                    DeskColumn("Alimento", value: \.name) { r in Text(L10n.s((r.favorite ? "★ " : "") + r.name)) }.width(min: 180, ideal: 260)
                    DeskColumn("Marca", value: \.brand).width(min: 70, ideal: 110)
                    DeskColumn("kcal", value: \.kcal) { r in Text(L10n.s(MacFmt.number(r.kcal))).monospacedDigit() }.width(min: 50, ideal: 60)
                    DeskColumn("Prot.", value: \.protein) { r in Text(L10n.s(MacFmt.number(r.protein, 1))).monospacedDigit() }.width(min: 50, ideal: 60)
                    DeskColumn("Carb.", value: \.carbs) { r in Text(L10n.s(MacFmt.number(r.carbs, 1))).monospacedDigit() }.width(min: 50, ideal: 60)
                    DeskColumn("Grassi", value: \.fat) { r in Text(L10n.s(MacFmt.number(r.fat, 1))).monospacedDigit() }.width(min: 50, ideal: 60)
                }
                .overlay { if rows.isEmpty { ViewThatFits(in: .vertical) { MacEmptyState(icon: "carrot", title: "Nessun alimento", text: "Cambia la ricerca o l'elenco."); Color.clear } } }
                let typed = query.trimmingCharacters(in: .whitespaces)
                if scope == "all", !typed.isEmpty { MacFoodOnline(text: typed) { selection = $0["id"].str }.padding(12) }
            }.frame(minWidth: 520, idealWidth: 680)
            MacFoodPanel(id: selection, item: list.first { $0["id"].str == selection } ?? J(nil)) { selection = nil }
                .deskBelow(isPresented: $creating, title: "Nuovo alimento", instead: true) { MacFoodForm { id in creating = false; if let id { selection = String(id) } } }
                .deskSide(300, 340, 420)
        }
        .deskBar(search: $query, prompt: "Cerca un alimento") {
            Button { creating = true } label: { Label("Nuovo alimento", systemImage: "plus") }.help("Crea un alimento tuo")
            NutMore()
        }
    }
}

struct MacFoodPanel: View {
    let id: String?
    /// La riga dell'elenco: per le voci del catalogo, che diventano un alimento proprio solo quando si usano.
    var item = J(nil)
    /// Dopo «Elimina»: la selezione si azzera, così il pannello non rilegge un alimento che non c'è più.
    var deleted: () -> Void = {}
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var meal = "Pranzo"
    @State private var grams = 100.0
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id {
            let f = Int(id).map { core.get("nutrition.foods.get", ["id": $0]) } ?? item
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.s(f["name"].str)).deskType(.big, .semibold)
                        Text(L10n.s([f["brand"].str, f["source"].str].filter { !$0.isEmpty }.joined(separator: " · "))).deskType(.note).foregroundStyle(t.sub)
                    }
                    MacCard(title: "Per 100 g", icon: "scalemass", area: .nutrition) {
                        row("Energia", "\(MacFmt.number(f["kcal"].double)) kcal", t); row("Proteine", g(f["protein"]), t); row("Carboidrati", g(f["carbs"]), t); row("Grassi", g(f["fat"]), t)
                        row("Fibre", g(f["fiber"]), t); row("Zuccheri", g(f["sugar"]), t); row("Grassi saturi", g(f["saturated"]), t); row("Sale", g(f["salt"], 2), t)
                        if let p = f["portion_g"].double { Divider(); row("Porzione", "\(MacFmt.number(p)) g" + (f["portion_name"].str.isEmpty ? "" : " (\(L10n.s(f["portion_name"].str)))"), t) }
                    }
                    MacCard(title: NutDay.meals(core.today, nav.dayOffset), icon: "plus.circle", area: .nutrition) {
                        Picker("Pasto", selection: $meal) { ForEach(["Colazione", "Pranzo", "Cena", "Spuntino"], id: \.self) { Text(L10n.s($0)) } }
                        HStack {
                            TextField("Quantità", value: $grams, format: .number).accessibilityLabel("Quantità").textFieldStyle(DeskFieldStyle()).frame(width: 80).multilineTextAlignment(.trailing)
                            Text("g").foregroundStyle(t.sub)
                            Spacer()
                            Button(NutDay.add(core.today, nav.dayOffset)) { if let own = own() { core.perform("nutrition.diary.add", ["date": MacFmt.shift(core.today, days: nav.dayOffset), "meal": meal, "items": [["food_id": own, "grams": grams]]]) } }.disabled(grams <= 0)
                        }
                    }
                    HStack {
                        Button(L10n.s(f["favorite"].bool ? L10n.s("Togli dai preferiti") : L10n.s("Aggiungi ai preferiti"))) { if let own = own() { core.perform("nutrition.foods.favorite", ["id": own, "favorite": !f["favorite"].bool]) } }
                        if f["custom"].bool { Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, "nutrition.foods.delete", ["id": Int(id) ?? 0], name: f["name"].str) { deleted() } } }
                    }
                }.padding(16)
            }
            .background(MacStyle.window)
            .onChange(of: id) { _, _ in grams = f["portion_g"].double ?? 100 }
        } else {
            MacEmptyState(icon: "carrot", title: "Scegli un alimento", text: "Valori per 100 g, porzione e aggiunta ai pasti compaiono qui.")
        }
    }
    /// L'alimento proprio: per una voce del catalogo lo crea (`catalog.adopt`), come fa l'iPhone quando la si sceglie.
    private func own() -> Int? { id.flatMap(Int.init) ?? core.ownFood(item)?["id"].int }
    private func g(_ v: J, _ digits: Int = 1) -> String { v.double.map { "\(MacFmt.number($0, digits)) g" } ?? "—" }
    private func row(_ name: String, _ value: String, _ t: CraftTheme) -> some View {
        HStack { Text(L10n.s(name)).deskType(.note).foregroundStyle(t.sub); Spacer(); Text(L10n.s(value)).deskType(.note).monospacedDigit() }
    }
}

struct MacFoodForm: View {
    /// Un prodotto di Open Food Facts senza tutti i valori: quelli che c'erano sono già scritti, gli altri si completano dall'etichetta.
    var draft: J?
    let done: (Int?) -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var name = ""
    @State private var brand = ""
    @State private var kcal: Double? = 0
    @State private var protein: Double? = 0
    @State private var carbs: Double? = 0
    @State private var fat: Double? = 0
    @State private var portion = 0.0
    init(draft: J? = nil, done: @escaping (Int?) -> Void) {
        self.draft = draft; self.done = done
        guard let d = draft else { return }
        _name = State(initialValue: d["name"].str); _brand = State(initialValue: d["brand"].str)
        _kcal = State(initialValue: d["kcal"].double); _protein = State(initialValue: d["protein"].double); _carbs = State(initialValue: d["carbs"].double); _fat = State(initialValue: d["fat"].double)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nuovo alimento").deskType(.big, .semibold)
            if draft != nil {
                Text("Trovato su Open Food Facts, ma mancano dei valori. Completali dall’etichetta prima di salvare.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                Text(L10n.s(NutOnline.attribution)).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
            }
            DeskForm {
                TextField("Nome", text: $name, prompt: Text("")).deskRow("Nome")
                TextField("Marca", text: $brand, prompt: Text("")).deskRow("Marca")
                TextField("kcal per 100 g", value: $kcal, format: .number, prompt: Text("")).deskRow("kcal per 100 g")
                TextField("Proteine (g)", value: $protein, format: .number, prompt: Text("")).deskRow("Proteine (g)")
                TextField("Carboidrati (g)", value: $carbs, format: .number, prompt: Text("")).deskRow("Carboidrati (g)")
                TextField("Grassi (g)", value: $fat, format: .number, prompt: Text("")).deskRow("Grassi (g)")
                TextField("Porzione (g)", value: $portion, format: .number, prompt: Text("")).deskRow("Porzione (g)")
            }
            HStack {
                Spacer()
                Button("Annulla") { done(nil) }.deskCancel()
                Button("Salva") {
                    var a: [String: Any] = ["name": name, "kcal": kcal ?? 0, "protein": protein ?? 0, "carbs": carbs ?? 0, "fat": fat ?? 0]
                    if let d = draft { a["barcode"] = d["barcode"].str; for k in ["fiber", "sugar", "saturated", "salt"] { if let v = d[k].double { a[k] = v } } }
                    if !brand.isEmpty { a["brand"] = brand }
                    if portion > 0 { a["portion_g"] = portion }
                    if let r = core.perform("nutrition.foods.save", a) { done(r["id"].int) }
                }.buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (kcal ?? 0) < 0 || draft != nil && [kcal, protein, carbs, fat].contains(nil))
            }
        }.deskDraft([name, brand, "\(kcal ?? 0)", "\(protein ?? 0)", "\(carbs ?? 0)", "\(fat ?? 0)", "\(portion)"]).deskSheet(width: 420, pad: 24)
    }
}
