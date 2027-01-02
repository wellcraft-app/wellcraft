import SwiftUI

// Aggiungi alimento (ricerca, recenti, scelta multipla con anteprima del giorno) e Scheda alimento (quantità, valori, fonte).
// Comandi del nucleo: foods.list, foods.recent, foods.values, foods.get, diary.preview, diary.add, diary.update, diary.entry, diary.delete.

/// Fonte degli alimenti. Oggi solo la banca dati sul telefono (PRI-1); le banche dati online sono rimandate
/// e si potranno aggiungere implementando questa interfaccia, senza toccare le schermate.
protocol NutFoodSource {
    var name: String { get }
    var online: Bool { get }
    @MainActor func search(_ core: CoreStore, query: String, scope: String) -> [J]
    @MainActor func barcode(_ core: CoreStore, code: String) -> J
}

struct NutLocalFoodSource: NutFoodSource {
    let name = "Banca dati sul telefono"
    let online = false
    @MainActor func search(_ core: CoreStore, query: String, scope: String) -> [J] { core.nutGet("nutrition.foods.list", ["q": query, "scope": scope]).array }
    @MainActor func barcode(_ core: CoreStore, code: String) -> J { core.nutGet("nutrition.foods.barcode", ["code": code]) }
}

/// Ora da assegnare a una voce nuova: quella del pasto se c'è già, altrimenti adesso (oggi) o l'ora tipica del pasto.
@MainActor func nutEntryTime(core: CoreStore, date: String, meal: String) -> String {
    let day = core.nutGet("nutrition.diary.day", ["date": date])
    if let m = day["meals"].array.first(where: { $0["meal"].str == meal }), !m["items"].array.isEmpty, !m["planned"].bool, !m["time"].str.isEmpty { return m["time"].str }
    return date == core.today ? core.nowTime : (NutFormat.defaultTimes[meal] ?? "12:00")
}

// MARK: - Aggiungi alimento

struct NutPicked: Identifiable { let id: Int, grams: Double }

/// Un alimento, o una voce veloce, scelto e non ancora aggiunto.
struct NutChosen: Identifiable { let id: String, food: Int?, name: String, grams: Double, kcal: Double }

/// Ciò che è stato scelto, con le quantità da cambiare e un solo «Aggiungi»: lo stesso pannello in «Aggiungi a…» e in «Registra».
struct NutChosenDock: View {
    let items: [NutChosen]
    let kcal: Double
    let before: Double?, after: Double?, total: Double?, goal: Double?
    /// Mentre si scrive c'è la tastiera: l'elenco torna appena si chiude.
    let typing: Bool
    let edit: (NutChosen) -> Void, open: (NutChosen) -> Void, remove: (NutChosen) -> Void, add: () -> Void
    @Environment(\.colorScheme) private var scheme
    /// Ultima scelta. «Aggiungi» compare e si sposta sotto le dita: per un attimo non risponde, così il tocco per la riga dopo non salva.
    @State private var changed = Date()
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), n = items.count, foods = items.allSatisfy { $0.food != nil }
        NutDock {
            HStack(alignment: .firstTextBaseline) {
                Text("\(n) \(n == 1 ? L10n.s("scelto") : L10n.s("scelti")) · \(NutFormat.int(kcal)) kcal").nutFont(17, .semibold)
                Spacer(minLength: 6)
                if let goal { Text("Dopo: \(NutFormat.int(total)) di \(NutFormat.int(goal)) kcal").nutFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8) }
            }
            if !typing { list(t) }
            if goal != nil { NutBar(value: before ?? 0, add: after).padding(.top, 8) }
            NutButton(title: foods ? (n == 1 ? L10n.s("Aggiungi 1 alimento") : String(localized: "Aggiungi \(n) alimenti")) : n == 1 ? L10n.s("Aggiungi 1 voce") : String(localized: "Aggiungi \(n) voci")) {
                if Date().timeIntervalSince(changed) > 0.6 { add() }
            }.padding(.top, 11)
        }.onChange(of: n) { _, _ in changed = Date() }
    }
    private func list(_ t: CraftTheme) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { x in
                    let name = L10n.s(x.name)
                    HStack(spacing: 4) {
                        // Il nome apre la scheda con tutti i valori: la freccia lo dice.
                        if x.food == nil { Text(name).nutFont(15).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) } else {
                            Button { open(x) } label: {
                                HStack(spacing: 5) {
                                    Text(name).nutFont(15).lineLimit(1)
                                    Image(systemName: "chevron.right").nutFont(11, .semibold).foregroundStyle(t.sub)
                                    Spacer(minLength: 0)
                                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(name).accessibilityHint("Vedi i valori")
                        }
                        if x.food == nil { Text("\(NutFormat.int(x.kcal)) kcal").nutFont(15).foregroundStyle(t.sub).padding(.horizontal, 10) } else {
                            Button { edit(x) } label: {
                                Text(NutFormat.g(x.grams)).nutFont(15, .medium).foregroundStyle(t.nutFood).padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(String(localized: "Quantità, \(name)")).accessibilityValue(NutFormat.g(x.grams))
                        }
                        Button { remove(x) } label: {
                            CraftIcon(name: "close", size: 16).foregroundStyle(t.sub).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(String(localized: "Togli \(name)"))
                    }.nutTopRule(x.id != items.first?.id)
                }
            }
        }.frame(height: min(CGFloat(items.count), 3.5) * 45).scrollBounceBehavior(.basedOnSize)
    }
}

/// Quanto è stato scelto e non ancora aggiunto, detto a chi sta uscendo.
func foodsLeft(_ foods: Int, others: Int = 0) -> String {
    let n = foods + others
    if others > 0 { return n == 1 ? L10n.s("Non hai ancora aggiunto 1 voce") : String(localized: "Non hai ancora aggiunto \(n) voci") }
    return n == 1 ? L10n.s("Non hai ancora aggiunto 1 alimento") : String(localized: "Non hai ancora aggiunto \(n) alimenti")
}
extension View {
    /// Un avviso, non un foglio dal basso: sull'iPhone quello nasconde «Continua» e lascia solo il pulsante rosso.
    func nutLeaveAsk(_ on: Binding<Bool>, foods: Int, others: Int = 0, leave: @escaping () -> Void) -> some View {
        alert(foodsLeft(foods, others: others), isPresented: on) {
            Button("Continua", role: .cancel) {}
            Button("Scarta", role: .destructive, action: leave)
        }
    }
    /// Tenendo premuto un alimento si apre la sua scheda, con tutti i valori.
    @ViewBuilder func nutFoodMenu(_ open: (() -> Void)?) -> some View {
        if let open { contextMenu { Button("Vedi i valori", action: open) }.accessibilityAction(named: Text("Vedi i valori"), open) } else { self }
    }
}

struct NutAddScreen: View {
    let route: NutRoute
    @Environment(\.dynamicTypeSize) private var type
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var meal: String
    @State private var query: String
    @State private var scope = 0
    @State private var selected: [Int: Double] = [:]
    @State private var order: [Int] = []
    /// L'alimento scelto di cui si cambia la quantità.
    @State private var editing: NutPicked?
    @State private var leaving = false
    /// Voci del catalogo già copiate fra i propri alimenti in questa schermata: id catalogo → id alimento.
    @State private var adopted: [Int: Int] = [:]
    /// «Cerca online»: solo con un tocco, mai mentre si scrive. Vale per il testo che c'era quando si è toccato.
    @State private var online: OnlineState = .idle
    /// Il giro di ricerca in corso: una risposta arrivata dopo che il testo è cambiato si butta.
    @State private var round = 0
    @FocusState private var focused: Bool
    private let source: NutFoodSource = NutLocalFoodSource()

    private enum OnlineState: Equatable {
        case idle, asking, loading
        case failed(String)
        case hits(for: String, [J])
    }

    init(route: NutRoute) {
        self.route = route
        _meal = State(initialValue: route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime))
        _query = State(initialValue: route["q"] ?? "")
        let ids = (route["sel"] ?? "").split(separator: ",").compactMap { Int($0) }
        _order = State(initialValue: ids)
    }

    private var date: String { route["date"] ?? core.today }
    /// L'elenco degli alimenti, aperto da «Alimenti»: un tocco apre la scheda.
    private var browsing: Bool { route["mode"] == "elenco" }
    private var picking: Bool { route["mode"] == "pick" || browsing }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let scopes = ["all", "recent", "favorite", "mine"]
        let foods = source.search(core, query: query, scope: scopes[scope])
        let hasQuery = !query.trimmingCharacters(in: .whitespaces).isEmpty
        // Recenti: usati di recente ma non ancora registrati in questo giorno; durante una ricerca solo i primi due (design s2).
        let recents = scope == 0 && !hasQuery ? Array(core.nutGet("nutrition.foods.recent", ["limit": 5, "exclude_date": date]).array) : []
        let sel = order.filter { selected[$0] != nil || route["sel"] != nil }
        let selGrams = selectedGrams(foods + recents, sel: sel)
        let items: [[String: Any]] = sel.compactMap { id in selGrams[id].map { ["food_id": id, "grams": $0] } }
        let preview = items.isEmpty ? J(nil) : core.nutGet("nutrition.diary.preview", ["date": date, "items": items])
        NutScreen(title: browsing ? L10n.s("Alimenti") : picking ? L10n.s("Scegli un alimento") : String(localized: "Aggiungi a \(L10n.s(meal))"), lead: browsing ? .back : .close,
                  trailing: browsing ? NutTrail(icon: "plus", label: "Crea alimento") { create(hasQuery) } : nil,
                  titleMenu: picking ? nil : (NutFormat.meals, { meal = $0 })) {
            NutField(icon: "search", placeholder: "Cerca un alimento", text: $query, trailing: {
                if hasQuery { Button { query = "" } label: { CraftIcon(name: "close", size: 18).frame(width: 44, height: 44) }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Cancella la ricerca").padding(.trailing, picking ? -12 : -8) }
                // Una ricerca sola: il nome si scrive, il codice si inquadra.
                if !picking { Button { router.nutOpen("codice", ["meal": meal, "date": route["date"], "scelti": kept()]) } label: { CraftIcon(name: "barcode", size: 22).foregroundStyle(t.nutFood).frame(width: 44, height: 44) }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Codice a barre").padding(.trailing, -12) }
            }).focused($focused)
            // Le altre vie per registrare, a un tocco: solo calorie, alimento nuovo, ciò che è già salvato.
            if !picking {
                HStack(spacing: 6) {
                    way("timer", "Traccia veloce", t) { router.nutOpen("veloce", ["meal": meal, "date": route["date"]]) }
                    way("plus", "Crea alimento", t) { create(hasQuery) }
                    way("folder", "Ricette e pasti", t) { router.nutOpen("registra", ["tab": "raccolta", "meal": meal, "date": route["date"]]) }
                }
            }
            NutChips(items: ["Tutti", "Recenti", "Preferiti", "Miei"], selection: $scope).padding(.top, -2)
            // Senza ricerca i recenti stanno in cima: un tocco sceglie.
            if scope == 0 && !hasQuery && !recents.isEmpty { section("Recenti", Array(recents)) }
            if foods.isEmpty { emptyResults(hasQuery: hasQuery, t: t) }
            else {
                // La provenienza è il titolo della sezione: già usati, propri, banca dati, di marca.
                ForEach(groups(foods, skip: hasQuery ? [] : Array(recents)), id: \.title) { section($0.title, $0.foods) }
            }
            if hasQuery && scope == 0 { onlineSection(t: t) }
        } dock: {
            if !picking && !items.isEmpty {
                NutChosenDock(items: sel.map { id in
                    NutChosen(id: "\(id)", food: id, name: core.get("nutrition.foods.get", ["id": id])["name"].str, grams: selGrams[id] ?? 100, kcal: 0)
                }, kcal: preview["added"]["kcal"].double ?? 0, before: preview["before_fraction"].double, after: preview["after_fraction"].double, total: preview["after"].double, goal: preview["goal_kcal"].double, typing: focused,
                    edit: { editing = NutPicked(id: $0.food ?? 0, grams: $0.grams) }, open: { sheetOf($0.food ?? 0, $0.grams) }, remove: { x in order.removeAll { $0 == x.food }; if let f = x.food { selected[f] = nil } }) { add(items) }
            }
        }
        .onChange(of: query) { _, _ in round += 1; online = .idle }
        // Con una scelta non ancora aggiunta, chiudere chiede prima.
        .environment(\.nutLeave, order.isEmpty ? nil : { focused = false; leaving = true })
        .craftHoldsBack(!order.isEmpty) { focused = false; leaving = true }
        .nutLeaveAsk($leaving, foods: order.count) { router.nutPop(1) }
        .sheet(item: $editing) { p in
            NutKeypad(foodId: p.id, grams: p.grams, unit: "g") { g, _ in selected[p.id] = g }.environmentObject(core).presentationDetents([.large])
        }
        #if os(iOS)
        .onAppear { if route["q"] == nil, order.isEmpty, !browsing { focused = true } }
        #endif
    }

    // MARK: Cerca online (Open Food Facts)

    @ViewBuilder private func onlineSection(t: CraftTheme) -> some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        switch online {
        case .idle:
            NutButton(title: String(localized: "Cerca «\(L10n.s(text))» online"), style: .ghost) { startOnline(text) }
        case .asking:
            NutOnlineAsk(t: t, action: "Accendi e cerca") { runOnline(text) }
            NutButton(title: "Non ora", style: .text) { online = .idle }
        case .loading:
            NutCard(pad: true) { HStack(spacing: 10) { ProgressView(); Text("Cerco su Open Food Facts…").nutFont(15).foregroundStyle(t.sub) }.frame(maxWidth: .infinity).accessibilityElement(children: .combine) }
        case .failed(let message):
            NutWarn(text: message)
            NutButton(title: "Riprova", style: .ghost) { runOnline(text) }
        case .hits(let q, let list):
            NutLabel("Da Open Food Facts")
            if list.isEmpty {
                NutCard(pad: true) { NutEmpty(icon: "search", title: "Nessun prodotto trovato", text: "Prova con meno parole, o crea l’alimento con i valori dell’etichetta.") }
            } else {
                NutCard { VStack(spacing: 0) { ForEach(Array(list.enumerated()), id: \.offset) { i, p in onlineRow(p, t: t).nutTopRule(i > 0) } } }
                NutNote(NutOnline.attribution)
            }
            if q != text { NutButton(title: String(localized: "Cerca «\(L10n.s(text))» online"), style: .ghost) { startOnline(text) } }
        }
    }

    private func onlineRow(_ p: J, t: CraftTheme) -> some View {
        let kcal = p["nutriments"]["energy-kcal_100g"].double
        let brand = NutOnline.brand(p)
        return Button { chooseOnline(p) } label: {
            HStack(spacing: 10) {
                NutFoodIcon(name: NutOnline.title(p))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(NutOnline.title(p))).nutFont(15, .medium).foregroundStyle(t.ink).lineLimit(2)
                    Text(L10n.s([brand, kcal.map { String(localized: "\(NutFormat.int($0)) kcal per 100 g") } ?? L10n.s("valori da completare")].filter { !$0.isEmpty }.joined(separator: " · "))).nutFont(13).foregroundStyle(t.sub).lineLimit(type.isAccessibilitySize ? 4 : 1)
                }
                Spacer(minLength: 4)
                CraftIcon(name: "chev", size: 16).foregroundStyle(t.sub)
            }.frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("\(NutOnline.title(p)), \(brand). Apre la scheda")
    }

    private func startOnline(_ text: String) {
        if let f = NutOnline.known(text, core: core) { openOnline(f) } else if NutOnline.isOn(core) { runOnline(text) } else { online = .asking }
    }

    private func runOnline(_ text: String) {
        // «Riprova» dopo aver spento la ricerca online: si chiede di nuovo.
        guard NutOnline.isOn(core) else { online = .asking; return }
        focused = false
        online = .loading; round += 1; let now = round
        Task {
            let end: OnlineState
            do { end = .hits(for: text, try await NutOnline.search(text)) }
            catch let e as NutOnline.Failure { end = .failed(e.message) }
            catch { end = .failed(NutOnline.Failure.offline.message) }
            if now == round { online = end }
        }
    }

    /// Il prodotto scelto passa dal nucleo, che lo controlla e lo salva; poi si apre la scheda, o il modulo se mancano valori.
    private func chooseOnline(_ p: J) {
        guard let r = NutOnline.store(p, code: p["code"].str, core: core) else { return }
        switch r["status"].str {
        case "saved", "known": openOnline(r["food"])
        case "incomplete":
            let d = r["draft"]
            var args: [String: String?] = ["barcode": d["barcode"].string, "name": d["name"].string, "brand": d["brand"].string, "meal": meal, "date": route["date"], "then": "scheda", "scelti": kept()]
            for k in ["kcal", "protein", "carbs", "fat", "fiber", "sugar", "saturated", "salt"] { args[k] = d[k].double.map { String($0) } }
            router.nutOpen("nuovo", args)
        default: break
        }
    }

    private func openOnline(_ f: J) {
        if browsing { router.nutOpen("scheda", ["food": f.id]); return }
        if picking { NutPicker.shared.onPick?(f); router.back(); return }
        router.nutOpen("scheda", ["food": f.id, "meal": meal, "date": route["date"], "pop": order.isEmpty ? "2" : "1"])
    }

    private func create(_ named: Bool) { router.nutOpen("nuovo", ["name": named ? query.trimmingCharacters(in: .whitespaces) : nil, "meal": meal, "date": route["date"], "then": "scheda", "scelti": kept()]) }
    /// Con una scelta a metà l'alimento nuovo si aggiunge alla scelta, che altrimenti si chiuderebbe con la pagina.
    private func kept() -> String? {
        router.nutKeep(!order.isEmpty) { id in
            guard !order.contains(id) else { return }
            order.append(id); selected[id] = start(core.get("nutrition.foods.get", ["id": id]))
        }
    }
    /// Da dove si parte: l'ultima quantità usata, se c'è; altrimenti la porzione.
    private func start(_ f: J) -> Double { f["last_g"].double.flatMap { $0 > 0 ? $0 : nil } ?? f["default_g"].double ?? f["portion_g"].double.flatMap { $0 > 0 ? $0 : nil } ?? 100 }

    private func way(_ icon: String, _ title: String, _ t: CraftTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                CraftIcon(name: icon, size: 19).foregroundStyle(t.nutFood)
                Text(L10n.s(title)).nutFont(13, .medium).foregroundStyle(t.ink).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 56).background(RoundedRectangle(cornerRadius: 16).fill(t.surface).shadow(color: t.nutShadow, radius: 3, y: 1))
        }.buttonStyle(CraftPressStyle()).dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func groups(_ foods: [J], skip: [J]) -> [(title: String, foods: [J])] {
        var used: [J] = [], mine: [J] = [], common: [J] = [], branded: [J] = []
        for f in foods where !skip.contains(where: { $0.id == f.id }) {
            if !f["brand"].str.isEmpty && (f["uses"].int ?? 0) == 0 { branded.append(f) }
            else if (f["uses"].int ?? 0) > 0 { used.append(f) }
            else if f["custom"].bool { mine.append(f) }
            else { common.append(f) }
        }
        return [("Già usati", used), ("I tuoi", mine), ("Comuni", common), ("Di marca", branded)].filter { !$0.1.isEmpty }.map { (title: $0.0, foods: $0.1) }
    }

    @ViewBuilder private func section(_ title: String, _ foods: [J]) -> some View {
        NutLabel(title)
        NutCard { VStack(spacing: 0) { ForEach(Array(foods.enumerated()), id: \.element.id) { i, f in foodRow(f).nutTopRule(i > 0) } } }
    }

    private func selectedGrams(_ all: [J], sel: [Int]) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for id in sel { out[id] = selected[id] ?? all.first { $0["id"].int == id }.map(start) ?? core.get("nutrition.foods.get", ["id": id])["portion_g"].double ?? 100 }
        return out
    }

    /// Un alimento del catalogo, quando lo si sceglie, diventa un alimento proprio (`catalog.adopt`).
    private func own(_ f: J) -> J? {
        guard let catalogId = f["catalog_id"].int else { return f }
        guard let id = core.perform("catalog.adopt", ["id": catalogId])?["food_id"].int else { return nil }
        adopted[catalogId] = id
        var d = f.dict
        d["id"] = id
        d["catalog_id"] = nil
        return J(d)
    }

    private func toggle(_ row: J) {
        guard let f = own(row), let id = f["id"].int else { return }
        // Con la tastiera aperta la barra delle scelte coprirebbe le righe: scegliere la chiude.
        focused = false
        if order.contains(id) { order.removeAll { $0 == id }; selected[id] = nil } else { order.append(id); selected[id] = start(f) }
    }

    @ViewBuilder private func foodRow(_ f: J) -> some View {
        let id = f["id"].int ?? f["catalog_id"].int.flatMap { adopted[$0] } ?? 0
        let on = order.contains(id)
        let t = CraftTheme(dark: scheme == .dark)
        let g = selected[id] ?? start(f)
        // I valori del nucleo sono per la quantità di partenza: se la persona l'ha cambiata, si portano a quella scritta.
        let ratio = (f["default_g"].double).flatMap { $0 > 0 ? g / $0 : nil } ?? 1, kcal = f["default_kcal"].double.map { $0 * ratio }
        // Carboidrati, proteine e grassi della quantità proposta. Le fibre stanno nella scheda: qui la riga si tagliava.
        let shares = [("Carb", "default_carbs"), ("Prot", "default_protein"), ("Grassi", "default_fat")]
            .compactMap { label, key in f[key].double.map { "\(L10n.s(label)) \(Fmt.n($0 * ratio, digits: 0))" } }.joined(separator: " · ")
        let origin = !f["brand"].str.isEmpty ? f["brand"].str : (f["source"].str.hasPrefix("WellCraft") ? L10n.s("stima") : (!f["catalog_id"].isNull || f["source"].str.hasPrefix("USDA") ? "USDA" : ""))
        // Un comando solo: il tocco sceglie (o toglie), il pulsante in basso aggiunge tutto. La scheda si apre tenendo premuto.
        Button { if picking { openFood(f) } else { toggle(f) } } label: {
                HStack(spacing: 10) {
                    NutFoodIcon(name: f["name"].str, category: f["category"].str)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.s(f["name"].str)).nutFont(15, .medium).foregroundStyle(t.ink).lineLimit(2)
                        Text("\(NutFormat.g(g)) · \(NutFormat.int(kcal)) kcal" + (origin.isEmpty ? "" : " · \(origin)")).nutFont(13).foregroundStyle(t.sub).lineLimit(type.isAccessibilitySize ? 4 : 1)
                        if !shares.isEmpty { Text(L10n.s(shares + " g")).nutFont(13).foregroundStyle(t.sub).lineLimit(type.isAccessibilitySize ? 4 : 1).minimumScaleFactor(0.8) }
                    }
                    Spacer(minLength: 4)
                    if !picking { NutCheck(on: on).frame(width: 32) }
                }.padding(.vertical, 6).frame(minHeight: 50).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("\(L10n.s(f["name"].str)), \(NutFormat.g(g)), \(NutFormat.int(kcal)) kcal").accessibilityAddTraits(on ? [.isSelected] : [])
            .nutFoodMenu(picking ? nil : { openFood(f) })
    }

    private func openFood(_ row: J) {
        guard let f = own(row) else { return }
        if browsing { router.nutOpen("scheda", ["food": f.id, "grams": "\(start(f))"]); return }
        if picking { NutPicker.shared.onPick?(f); router.back(); return }
        if let id = f["id"].int, let g = selected[id] { sheetOf(id, g); return }
        router.nutOpen("scheda", ["food": f.id, "meal": meal, "date": route["date"], "pop": order.isEmpty ? "2" : "1"])
    }

    /// La scheda di un alimento già scelto: da lì si cambia la quantità scelta, non si aggiunge una seconda volta.
    private func sheetOf(_ id: Int, _ grams: Double) {
        focused = false
        NutPicker.shared.onGrams = { selected[id] = $0 }
        router.nutOpen("scheda", ["food": "\(id)", "grams": "\(grams)", "meal": meal, "date": route["date"], "scelto": "1"])
    }

    @ViewBuilder private func emptyResults(hasQuery: Bool, t: CraftTheme) -> some View {
        NutCard(pad: true) {
            if hasQuery { NutEmpty(icon: "search", title: "Nessun alimento trovato", text: "Non è nella banca dati sul telefono. Puoi cercarlo online, oppure crearlo con i valori dell'etichetta.") }
            else if scope == 0 { NutEmpty(icon: "food", title: "Cerca un alimento", text: "Scrivi il nome: la banca alimenti funziona senza connessione. Oppure crea un alimento tuo.") }
            else { NutEmpty(icon: "food", title: scope == 1 ? L10n.s("Nessun alimento recente") : (scope == 2 ? L10n.s("Nessun preferito") : L10n.s("Nessun alimento tuo")), text: scope == 2 ? L10n.s("Tocca il cuore nella scheda di un alimento per ritrovarlo qui.") : nil) }
        }
    }

    private func add(_ items: [[String: Any]]) {
        let time = nutEntryTime(core: core, date: date, meal: meal)
        if core.perform("nutrition.diary.add", ["date": date, "meal": meal, "time": time, "items": items]) != nil { router.nutPop(1) }
    }
}

// MARK: - Traccia veloce

/// Solo calorie o macro, senza un alimento: per quando si mangia fuori o si va di fretta.
struct NutQuickScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var meal: String
    @State private var label = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmDelete = false
    /// La voce da modificare non si è letta: salvarla la svuoterebbe.
    @State private var unread = false
    /// I numeri con cui i campi sono stati riempiti, con tutte le cifre.
    @State private var was: [String: Double] = [:]
    /// L'alcol già salvato, che qui non ha un campo.
    @State private var alcohol: [String: Any] = [:]

    init(route: NutRoute) {
        self.route = route
        _meal = State(initialValue: route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime))
    }

    private var entryId: Int? { route.int("id") }
    private var date: String { route["date"] ?? core.today }

    /// Va ridetto al nucleo: se no, tolte le calorie, quelle calcolate dai macro lo saltano.
    static func alcohol(_ q: J) -> [String: Any] { q["alcohol"].double.map { ["alcohol": $0] } ?? [:] }

    private var args: [String: Any] {
        var a: [String: Any] = ["date": date, "meal": meal, "label": label]
        a.merge(alcohol) { $1 }
        for (key, text) in [("kcal", kcal), ("protein", protein), ("carbs", carbs), ("fat", fat)] {
            if !text.trimmingCharacters(in: .whitespaces).isEmpty { a[key] = Fmt.read(text, was: was[key], digits: 1) ?? -1 }
        }
        if let entryId { a["id"] = entryId } else { a["time"] = nutEntryTime(core: core, date: date, meal: meal) }
        return a
    }

    var body: some View {
        let typed = !(kcal + protein + carbs + fat).isEmpty
        let preview = typed ? dryRun() : J(nil)
        NutScreen(title: "Traccia veloce", lead: .close, titleMenu: (NutFormat.meals, { meal = $0 })) {
            NutNote(String(localized: "\(L10n.s(meal)) · basta un numero: le calorie, oppure i macro."))
            NutCard {
                VStack(spacing: 0) {
                    row("Energia", $kcal, "kcal")
                    row("Proteine", $protein, "g").nutTopRule()
                    row("Carboidrati", $carbs, "g").nutTopRule()
                    row("Grassi", $fat, "g").nutTopRule()
                }
            }
            NutField(label: "Nome", placeholder: "Facoltativo", text: $label)
            if let error { NutWarn(text: error) }
            if entryId != nil { NutButton(title: "Elimina dai pasti", style: .danger) { confirmDelete = true } }
        } dock: {
            NutDock(solid: true) {
                if !preview.isNull, let after = preview["after"].double {
                    Text(String(localized: "Dopo: \(NutFormat.int(after))") + (preview["goal_kcal"].double.map { String(localized: " di \(NutFormat.int($0))") } ?? "") + " kcal").nutFont(17, .semibold).padding(.bottom, 8)
                }
                NutButton(title: entryId == nil ? String(localized: "Aggiungi a \(L10n.s(meal))") : L10n.s("Salva le modifiche"), enabled: typed && !unread) { save() }
            }
        }
        .onAppear(perform: load).leaveAsks([meal, label, kcal, protein, carbs, fat])
        .confirmationDialog("Eliminare questa voce?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina dai pasti", role: .destructive) { if let id = entryId, core.perform("nutrition.diary.quick_delete", ["id": id]) != nil { router.nutPop(1) } }
            Button("Annulla", role: .cancel) {}
        }
    }

    /// Anteprima «Dopo»: stessi controlli del salvataggio, nulla di scritto.
    private func dryRun() -> J {
        var probe = args
        probe["preview"] = true
        return (try? core.call("nutrition.diary.quick_save", probe)) ?? J(nil)
    }

    private func row(_ title: String, _ b: Binding<String>, _ unit: String) -> some View {
        HStack { Text(L10n.s(title)).nutFont(15, .medium); Spacer(); NutInput(text: b, unit: unit, placeholder: "0", label: title) }.frame(minHeight: 50)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let id = entryId else { return }
        guard let q = core.opened("nutrition.diary.quick_get", ["id": id]) else { unread = true; error = CoreStore.unread; return }
        meal = q["meal"].string ?? meal
        label = q["label"].str; alcohol = Self.alcohol(q)
        func typed(_ k: String) -> String { q[k].double.map { was[k] = $0; return Fmt.typed($0, digits: 1) } ?? "" }
        kcal = typed("kcal"); protein = typed("protein"); carbs = typed("carbs"); fat = typed("fat")
    }

    private func save() {
        do { try core.run("nutrition.diary.quick_save", args); router.nutPop(1) }
        catch let e as CoreFailure { error = e.message } catch { self.error = "Non riesco a salvare." }
    }
}

// MARK: - Scheda alimento

struct NutFoodScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var grams: Double
    @State private var meal: String
    @State private var ready = false
    @State private var askGrams = false
    @State private var confirmDelete = false
    @State private var confirmDeleteFood = false
    @State private var gone = false
    @State private var keptFood = 0
    @State private var unit = "g"

    init(route: NutRoute) {
        self.route = route
        _grams = State(initialValue: route.double("grams") ?? 0)
        _meal = State(initialValue: route["meal"] ?? NutFormat.suggestedMeal(now: CoreStore.shared.nowTime))
    }

    private var entryId: Int? { route.int("entry") }
    private var chosen: Bool { route["scelto"] != nil }
    private var date: String { route["date"] ?? core.today }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Dopo la cancellazione la voce non esiste più: si smette di leggerla (niente errore «Non trovato»).
        let entry = gone ? nil : entryId.map { core.nutGet("nutrition.diary.entry", ["id": $0]) }
        let foodId = entry?["food_id"].int ?? route.int("food") ?? keptFood
        let food = core.nutGet("nutrition.foods.get", ["id": foodId])
        let g = effectiveGrams(food: food, entry: entry)
        let vals = core.nutGet("nutrition.foods.values", ["id": foodId, "grams": g])
        let preview = core.nutGet("nutrition.diary.preview", ["date": entry?["date"].str ?? date, "items": [["food_id": foodId, "grams": g]], "exclude_id": entryId ?? -1])
        let units = core.nutGet("nutrition.foods.units", ["id": foodId]).array
        let unitInfo = units.first { $0["unit"].str == unit && unit != "g" }
        let portion = food["portion_g"].double
        let pname = food["portion_name"].str
        let editing = entryId != nil
        NutScreen(title: food["name"].str.isEmpty ? L10n.s("Alimento") : food["name"].str,
                  trailing: NutTrail(icon: food["favorite"].bool ? "heart.fill" : "heart", label: food["favorite"].bool ? L10n.s("Togli dai preferiti") : L10n.s("Aggiungi ai preferiti"), system: true) {
                      core.perform("nutrition.foods.favorite", ["id": foodId, "favorite": !food["favorite"].bool]) }) {
            if food.isNull {
                NutCard(pad: true) { NutEmpty(icon: "food", title: "Alimento non trovato", text: L10n.s("Potrebbe essere stato cancellato.")) }
            } else {
                NutCard(pad: true) {
                    Text(L10n.s(Fmt.kcal(vals["kcal"].double))).nutFont(34, .semibold).tracking(-1.3).lineLimit(1).minimumScaleFactor(0.7)
                    NutStepper(title: unitInfo.map { "\(Fmt.n(g / ($0["grams"].double ?? 1), digits: 2)) \($0["label"].str)" } ?? NutFormat.g(g), sub: unitInfo == nil ? nil : NutFormat.g(g),
                               minus: { step(-1, g, unitInfo) }, plus: { step(1, g, unitInfo) }, onTitleTap: { askGrams = true }, minusLabel: "Meno quantità", plusLabel: "Più quantità").padding(.top, 12)
                    HStack(spacing: 6) {
                        chip("100 g", on: g == 100) { grams = 100 }
                        if g != 100 && g != portion { chip(NutFormat.g(g), on: true) { askGrams = true } }
                        if let portion, !pname.isEmpty { chip("1 \(L10n.s(pname))", on: g == portion) { grams = portion } }
                    }.padding(.top, 10).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                if !preview["goal"].isNull, NutVisibility(preview["goal"]).macros { shareCard(vals, goal: preview["goal"], t: t) }
                NutCard {
                    VStack(spacing: 0) {
                        fact("Proteine", vals["protein"].double, bold: true)
                        fact("Carboidrati", vals["carbs"].double, bold: true).nutTopRule()
                        if let s = vals["sugar"].double { fact("di cui zuccheri", s, indent: true).nutTopRule() }
                        fact("Grassi", vals["fat"].double, bold: true).nutTopRule()
                        if let s = vals["saturated"].double { fact("di cui saturi", s, indent: true).nutTopRule() }
                        if let f = vals["fiber"].double, f > 0 { fact("Fibre", f, bold: true).nutTopRule() }
                        if let s = vals["salt"].double { fact("Sale", s, bold: true, digits: 2).nutTopRule() }
                    }
                }
                NutCard {
                    if food["recipe_id"].isNull {
                        NutRow(title: food["custom"].bool ? L10n.s("Inserito da te") : (food["source"].str.hasPrefix("USDA") || food["source"].str.hasPrefix("Open Food Facts") ? food["source"].str : "Banca dati sul telefono"), detail: "Fonte · valori indicativi, non per uso medico", value: "Correggi", chevron: true, minHeight: 50) { router.nutOpen("nuovo", ["edit": food.id]) }
                    } else {
                        NutRow(title: "Ricetta (cucina)", detail: "Valori calcolati dagli ingredienti", value: "Apri", chevron: true, minHeight: 50) { router.nutOpen("ricetta", ["id": food["recipe_id"].string, "meal": meal, "date": route["date"]]) }
                    }
                }
                if editing {
                    NutCard {
                        HStack { Text("Pasto").nutFont(15, .medium); Spacer()
                            Menu { ForEach(NutFormat.meals, id: \.self) { m in Button(L10n.s(m)) { meal = m } } } label: {
                                HStack(spacing: 6) { Text(L10n.s(meal)).nutFont(15); Image(systemName: "chevron.up.chevron.down").nutFont(11) }.foregroundStyle(t.ink).frame(minHeight: 44)
                            }.accessibilityLabel("Pasto: \(L10n.s(meal)). Cambia")
                        }.frame(minHeight: 50)
                    }
                    NutButton(title: "Elimina dai pasti", style: .danger) { confirmDelete = true }
                } else if food["custom"].bool && food["recipe_id"].isNull && !chosen {
                    NutButton(title: "Elimina questo alimento", style: .text) { confirmDeleteFood = true }
                }
            }
        } dock: {
            if !food.isNull {
                NutDock {
                    // Di un alimento già scelto conterebbe solo lui: il totale di tutti sta nel pannello degli scelti.
                    if !chosen { NutAfterBar(preview: preview) }
                    NutButton(title: chosen ? L10n.s("Usa questa quantità") : editing ? L10n.s("Salva le modifiche") : nutAddTitle(meal, date)) { save(foodId: foodId, grams: g, entry: entry) }.padding(.top, preview["goal_kcal"].double != nil ? 11 : 0)
                }
            }
        }
        .onAppear { if entry != nil, !ready, let m = entry?["meal"].string { meal = m; ready = true } }
        .sheet(isPresented: $askGrams) {
            NutKeypad(foodId: foodId, grams: effectiveGrams(food: food, entry: entry), unit: unit) { newGrams, newUnit in grams = newGrams; unit = newUnit }
                .environmentObject(core)
                .presentationDetents([.large])
        }
        .onAppear { if route["tastiera"] != nil { askGrams = true } }
        .confirmationDialog("Eliminare questa voce?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Elimina dai pasti", role: .destructive) {
                guard let id = entryId else { return }
                keptFood = foodId; gone = true
                if core.perform("nutrition.diary.delete", ["id": id]) != nil { router.nutPop(1) } else { gone = false }
            }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Eliminare l'alimento?", isPresented: $confirmDeleteFood, titleVisibility: .visible) {
            Button("Elimina l'alimento", role: .destructive) { if core.perform("nutrition.foods.delete", ["id": foodId]) != nil { router.nutPop(Int(route["pop"] ?? "1") ?? 1) } }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Si può cancellare solo se non è nei pasti né in una ricetta.") }
    }

    private func effectiveGrams(food: J, entry: J?) -> Double {
        if grams > 0 { return grams }
        if let e = entry?["grams"].double { return e }
        return food["portion_g"].double ?? 100
    }

    private func step(_ dir: Double, _ g: Double, _ unit: J?) {
        // Con un'unità scelta si va di mezza unità; in grammi di passi che crescono con la quantità.
        if let per = unit?["grams"].double { grams = max(per / 2, min(5000, g + dir * per / 2)); return }
        let s: Double = g < 50 ? 5 : (g < 300 ? 10 : 25)
        grams = max(5, min(5000, g + dir * s))
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return Button(action: action) {
            Text(L10n.s(title)).nutFont(14, on ? .semibold : .regular).foregroundStyle(on ? t.nutFood : t.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Capsule().fill(on ? t.nutFood.opacity(0.1) : Color.clear).background(Capsule().fill(t.surface)))
                .overlay(Capsule().stroke(on ? t.nutFood : Color.clear, lineWidth: 1)).shadow(color: t.nutShadow, radius: 3, y: 1)
        }.buttonStyle(CraftPressStyle(scale: 1))
    }

    /// Quanto questa quantità consuma degli obiettivi del giorno, macro per macro.
    private func shareCard(_ vals: J, goal: J, t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text("Dagli obiettivi di oggi").nutFont(17, .semibold).tracking(-0.3).padding(.bottom, 6)
            ForEach([("Proteine", "protein"), ("Carboidrati", "carbs"), ("Grassi", "fat")], id: \.1) { name, key in
                let v = vals[key].double ?? 0
                let g = goal[key].double ?? 0
                if g > 0 {
                    NutStack(spacing: 10) {
                        Text(L10n.s(name)).nutFont(15).nutWidth(104, .leading)
                        NutBar(value: v / g, height: 8)
                        Text("\(NutFormat.int(v / g * 100))%").nutFont(13).foregroundStyle(t.sub).nutWidth(44, .trailing)
                    }.frame(minHeight: 30).accessibilityElement(children: .ignore).accessibilityLabel("\(L10n.s(name)): \(NutFormat.int(v / g * 100)) per cento dell'obiettivo")
                }
            }
        }
    }

    private func fact(_ name: String, _ v: Double?, bold: Bool = false, indent: Bool = false, digits: Int = 1) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return HStack {
            Text(L10n.s(name)).nutFont(15, bold ? .semibold : .regular).foregroundStyle(indent ? t.sub : t.ink).padding(.leading, indent ? 16 : 0)
            Spacer()
            Text(L10n.s(NutFormat.g(v, digits: digits))).nutFont(13).foregroundStyle(t.sub)
        }.frame(minHeight: 36).accessibilityElement(children: .combine)
    }

    private func save(foodId: Int, grams g: Double, entry: J?) {
        if chosen { NutPicker.shared.onGrams?(g); router.nutPop(1); return }
        if let id = entryId {
            if core.perform("nutrition.diary.update", ["id": id, "grams": g, "meal": meal]) != nil { router.nutPop(1) }
        } else {
            let time = nutEntryTime(core: core, date: date, meal: meal)
            if core.perform("nutrition.diary.add", ["date": date, "meal": meal, "time": time, "items": [["food_id": foodId, "grams": g]]]) != nil {
                router.nutPop(Int(route["pop"] ?? "1") ?? 1)
            }
        }
    }
}

/// Tastierino della quantità: cifre grandi, unità a scelta (solo quelle di cui si conosce il peso) e, se manca, il peso da scrivere.
struct NutKeypad: View {
    let foodId: Int
    let done: (Double, String) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var unit: String
    @State private var text: String
    @State private var fresh = true
    /// Unità di cui si sta scrivendo il peso.
    @State private var defining: String?
    @State private var error: String?
    private let startGrams: Double

    init(foodId: Int, grams: Double, unit: String, done: @escaping (Double, String) -> Void) {
        self.foodId = foodId; self.done = done; startGrams = grams
        _unit = State(initialValue: unit)
        _text = State(initialValue: "")
    }

    /// La quantità esatta dietro a ciò che è scritto dopo un cambio di unità.
    @State private var exact: Double?
    private var value: Double? { Self.number(text, was: exact) }
    /// Il tastierino scrive sempre la virgola, e solo per i decimali: «1,250» è uno e un quarto anche in inglese.
    static func number(_ text: String, was: Double? = nil) -> Double? { Fmt.read(text, was: was, digits: 2, thousands: false) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let units = core.get("nutrition.foods.units", ["id": foodId]).array
        let current = units.first { $0["unit"].str == unit } ?? units.first
        let per = current?["grams"].double ?? 1
        let shown = text.isEmpty ? Fmt.n(startGrams / per, digits: 2) : text
        let grams = (value ?? startGrams / per) * per
        let missing = ["ml", "pezzo", "cucchiaio", "cucchiaino"].filter { u in !units.contains { $0["unit"].str == u } }
        VStack(spacing: 12) {
            HStack {
                Text(L10n.s(defining.map { String(localized: "Quanti grammi pesa 1 \($0)?") } ?? L10n.s("Quantità"))).nutFont(17, .semibold)
                Spacer()
                Button("Annulla") { if defining == nil { dismiss() } else { defining = nil; reset() } }.buttonStyle(CraftPressStyle(scale: 1)).frame(minWidth: 44, minHeight: 44)
            }
            VStack(spacing: 0) {
                Text(L10n.s(defining == nil ? shown : (text.isEmpty ? "0" : text))).nutFont(48, .semibold).tracking(-1.5)
                Text(L10n.s(defining != nil ? "grammi" : (current?["unit"].str == "g" ? "grammi" : "\(current?["label"].str ?? "") · \(NutFormat.g(grams))"))).nutFont(15).foregroundStyle(t.sub)
            }.accessibilityElement(children: .combine)
            if defining == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(units, id: \.self) { u in
                            let on = u["unit"].str == current?["unit"].str
                            pill(u["label"].str, on: on, t: t) {
                                // Cambiando unità resta la stessa quantità di cibo.
                                let keep = grams
                                unit = u["unit"].str; exact = keep / (u["grams"].double ?? 1); text = Fmt.typed(exact ?? 0, digits: 2); fresh = true
                            }.accessibilityAddTraits(on ? [.isSelected] : [])
                        }
                        if !missing.isEmpty {
                            Menu { ForEach(missing, id: \.self) { u in Button(L10n.s(u)) { defining = u; text = "" } } } label: {
                                Text("Altra unità").nutFont(14).foregroundStyle(t.sub).padding(.horizontal, 14).frame(minHeight: 44)
                            }.menuStyle(.button).buttonStyle(CraftPressStyle(scale: 1))
                        }
                    }
                }
            }
            if let error { NutWarn(text: error) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", ",", "0", "⌫"], id: \.self) { k in
                    Button { press(k) } label: {
                        Text(L10n.s(k)).nutFont(24, .medium).frame(maxWidth: .infinity, minHeight: 56)
                            .background(t.surface, in: RoundedRectangle(cornerRadius: 16)).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(k == "⌫" ? L10n.s("Cancella") : (k == "," ? L10n.s("Virgola") : k)))
                    // Dalla tastiera del Mac si scrive come nel campo di prima.
                    .keyboardShortcut(k == "⌫" ? .delete : KeyEquivalent(Character(k)), modifiers: [])
                }
            }
            NutButton(title: defining == nil ? L10n.s("Usa questa quantità") : L10n.s("Salva il peso")) { confirm(grams) }.keyboardShortcut(.defaultAction)
        }
        .padding(16).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(t.background).foregroundStyle(t.ink).monospacedDigit()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func pill(_ title: String, on: Bool, t: CraftTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.s(title)).nutFont(14, on ? .semibold : .regular).foregroundStyle(on ? t.nutFood : t.ink)
                .padding(.horizontal, 16).frame(minHeight: nutControl).background(t.surface, in: Capsule()).overlay(Capsule().stroke(on ? t.nutFood : Color.clear)).nutTap()
        }.buttonStyle(CraftPressStyle(scale: 1))
    }

    private func reset() { text = ""; fresh = true; error = nil }

    private func press(_ k: String) {
        error = nil
        if k == "⌫" { fresh = false; exact = nil; if !text.isEmpty { text.removeLast() }; return }
        exact = nil
        // La prima cifra sostituisce il valore di partenza.
        if fresh { text = ""; fresh = false }
        if k == "," { if !text.contains(",") { text += text.isEmpty ? "0," : "," }; return }
        if text.count < 6 { text = text == "0" ? k : text + k }
    }

    private func confirm(_ grams: Double) {
        if let u = defining {
            guard let v = value else { error = "Scrivi un numero."; return }
            do { _ = try core.run("nutrition.foods.set_unit", ["id": foodId, "unit": u, "grams": v]); unit = u; defining = nil; reset() }
            catch { self.error = (error as? CoreFailure)?.message ?? L10n.s("Non salvato.") }
            return
        }
        guard grams > 0, grams <= 5000 else { error = "Scrivi una quantità fra 1 e 5000 grammi."; return }
        done(grams, unit); dismiss()
    }
}
