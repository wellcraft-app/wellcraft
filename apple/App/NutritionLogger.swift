import SwiftUI
#if os(iOS)
import AVFoundation
import UIKit
#endif

// Registra: un posto solo per mettere cibo nei pasti. In alto ora, pasto e calorie del giorno; quattro schede
// (Scansiona · Cerca · Veloce · Raccolta); in basso ciò che si è scelto e non ancora aggiunto.

/// Una voce in attesa di essere registrata.
struct NutPlateItem: Identifiable {
    let id = UUID()
    let title: String
    /// Alimento e grammi, oppure i campi di una voce veloce.
    var food: Int?
    var grams: Double = 0
    var quick: [String: Any] = [:]
    /// Calorie per 100 g (alimento) o totali (voce veloce).
    var kcalBase: Double
    var kcal: Double { food == nil ? kcalBase : (kcalBase * grams / 100).rounded() }
}

/// Una voce veloce che si sta scrivendo: resta cambiando scheda, e uscendo si chiede.
struct NutQuickFields: Equatable {
    var energy = "", joule = false, protein = "", carbs = "", fat = "", alcohol = "", label = ""
    var blank: Bool { [energy, protein, carbs, fat, alcohol, label].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
}

@MainActor final class NutPlate: ObservableObject {
    @Published var quick = NutQuickFields()
    /// C'è qualcosa che uscendo si perderebbe.
    var unsaved: Bool { !items.isEmpty || !quick.blank }
    @Published var items: [NutPlateItem] = []
    /// La tastiera della ricerca è aperta.
    @Published var typing = false
    /// Voci del catalogo già copiate fra i propri alimenti: id catalogo → id alimento.
    private var adopted: [Int: Int] = [:]
    private func own(_ row: J) -> Int? { row["catalog_id"].int.map { adopted[$0] } ?? row["id"].int }
    func has(_ row: J) -> Bool { own(row).map { id in items.contains { $0.food == id } } ?? false }
    func toggle(_ row: J, core: CoreStore) { if has(row), let id = own(row) { items.removeAll { $0.food == id } } else { add(row, core: core) } }
    var kcal: Double { items.reduce(0) { $0 + $1.kcal } }

    /// Aggiunge un alimento dell'elenco; una voce del catalogo diventa prima un alimento proprio.
    @discardableResult func add(_ row: J, grams: Double? = nil, core: CoreStore) -> Bool {
        var id = row["id"].int
        if let c = row["catalog_id"].int {
            guard let own = core.perform("catalog.adopt", ["id": c])?["food_id"].int else { return false }
            id = own; adopted[c] = own
        }
        guard let id else { return false }
        let portion = row["portion_g"].double.flatMap { $0 > 0 ? $0 : nil }
        items.append(NutPlateItem(title: row["name"].str, food: id, grams: grams ?? row["default_g"].double ?? portion ?? 100, kcalBase: row["kcal"].double ?? 0))
        return true
    }
}

struct NutLoggerScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @StateObject private var plate = NutPlate()
    @State private var tab: Tab
    @State private var time: Date
    /// Il pasto segue l'ora finché non lo si sceglie.
    @State private var chosenMeal: String?
    @State private var editing: NutPlateItem?
    @State private var leaving = false
    @State private var message: String?

    enum Tab: String, CaseIterable {
        case scansiona, cerca, veloce, raccolta
        var title: String { switch self { case .scansiona: return "Scansiona"; case .cerca: return "Cerca"; case .veloce: return "Veloce"; case .raccolta: return "Raccolta" } }
        var icon: String { switch self { case .scansiona: return "barcode"; case .cerca: return "search"; case .veloce: return "timer"; case .raccolta: return "folder" } }
    }

    init(route: NutRoute) {
        self.route = route
        _tab = State(initialValue: Tab(rawValue: route["tab"] ?? "") ?? .cerca)
        let hhmm = route["time"] ?? CoreStore.shared.nowTime
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        _time = State(initialValue: Calendar.current.date(bySettingHour: p.first ?? 12, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date())
        _chosenMeal = State(initialValue: route["meal"])
    }

    private var date: String { route["date"] ?? core.today }
    private var hhmm: String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return String(format: "%02d:%02d", c.hour ?? 12, c.minute ?? 0)
    }
    private var meal: String { chosenMeal ?? NutFormat.suggestedMeal(now: hhmm) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        NutScreen(title: date == core.today ? L10n.s("Registra") : String(localized: "Registra · \(Fmt.date(date, .weekday))"), lead: .close) {
            header(t)
            tabs(t)
            if let message { NutWarn(text: message) }
            switch tab {
            case .scansiona: NutScanTab(plate: plate, date: date, meal: meal)
            case .cerca: NutSearchTab(plate: plate, date: date, meal: meal)
            case .veloce: NutQuickTab(plate: plate) { register() }
            case .raccolta: NutCollectionTab(plate: plate, date: date, meal: meal, time: hhmm)
            }
        } dock: {
            if !plate.items.isEmpty { plateDock() }
        }
        // Con una scelta non ancora aggiunta, chiudere chiede prima.
        .environment(\.nutLeave, plate.unsaved ? { leaving = true } : nil)
        .craftHoldsBack(plate.unsaved) { leaving = true }
        .nutLeaveAsk($leaving, foods: plate.items.filter { $0.food != nil }.count, others: plate.items.filter { $0.food == nil }.count + (plate.quick.blank ? 0 : 1)) { router.nutPop(1) }
        .sheet(item: $editing) { p in
            NutKeypad(foodId: p.food ?? 0, grams: p.grams, unit: "g") { g, _ in if let i = plate.items.firstIndex(where: { $0.id == p.id }) { plate.items[i].grams = g } }.environmentObject(core).presentationDetents([.large])
        }
        .environmentObject(plate)
    }

    private func header(_ t: CraftTheme) -> some View {
        let day = core.nutGet("nutrition.diary.day", ["date": date])
        let eaten = day["totals"]["kcal"].double ?? 0
        return HStack(spacing: 8) {
            DatePicker("Ora", selection: $time, displayedComponents: .hourAndMinute).labelsHidden().accessibilityLabel("Ora del pasto")
                .environment(\.locale, L10n.locale)
            Menu { ForEach(NutFormat.meals, id: \.self) { m in Button(L10n.s(m)) { chosenMeal = m } } } label: {
                HStack(spacing: 5) { Text(L10n.s(meal)).nutFont(15, .medium); Image(systemName: "chevron.down").nutFont(11, .semibold) }
                    .foregroundStyle(t.ink).padding(.horizontal, 13).frame(minHeight: 36).background(Capsule().fill(t.surface)).frame(minHeight: 44)
            }.menuStyle(.button).buttonStyle(CraftPressStyle(scale: 1)).menuIndicator(.hidden).accessibilityLabel("Pasto: \(L10n.s(meal)). Cambia")
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                Text(L10n.s(NutFormat.int(eaten) + (day["goal"]["kcal"].double.map { String(localized: " di \(NutFormat.int($0))") } ?? ""))).nutFont(15, .semibold)
                Text("kcal").nutFont(13).foregroundStyle(t.sub)
            }.lineLimit(1).minimumScaleFactor(0.8).accessibilityElement(children: .combine)
        }.dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func tabs(_ t: CraftTheme) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Tab.allCases, id: \.self) { x in
                        let on = x == tab
                        Button { tab = x; message = nil } label: {
                            HStack(spacing: 6) {
                                CraftIcon(name: x.icon, size: 17)
                                Text(L10n.s(x.title)).nutFont(15, on ? .semibold : .regular)
                            }.foregroundStyle(on ? t.nutFood : t.ink).padding(.horizontal, 16).frame(minHeight: nutControl)
                                .background(Capsule().fill(t.surface)).overlay(Capsule().stroke(on ? t.nutFood : .clear, lineWidth: 1)).nutTap()
                        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(on ? [.isSelected] : []).id(x)
                    }
                }.padding(.horizontal, 16)
            }.padding(.horizontal, -16)
                .onAppear { proxy.scrollTo(tab, anchor: .center) }
                .onChange(of: tab) { _, x in withAnimation(CraftMotion.reduced ? nil : .default) { proxy.scrollTo(x, anchor: .center) } }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func plateDock() -> some View {
        let day = core.nutGet("nutrition.diary.day", ["date": date]), eaten = day["totals"]["kcal"].double ?? 0, goal = day["goal"]["kcal"].double.flatMap { $0 > 0 ? $0 : nil }
        return NutChosenDock(items: plate.items.map { NutChosen(id: $0.id.uuidString, food: $0.food, name: $0.title, grams: $0.grams, kcal: $0.kcal) },
                             kcal: plate.kcal, before: goal.map { min(1, eaten / $0) }, after: goal.map { min(1, (eaten + plate.kcal) / $0) }, total: eaten + plate.kcal, goal: goal, typing: plate.typing,
                             edit: { x in editing = plate.items.first { $0.id.uuidString == x.id } }, open: { x in
                                 NutPicker.shared.onGrams = { [plate] g in if let i = plate.items.firstIndex(where: { $0.id.uuidString == x.id }) { plate.items[i].grams = g } }
                                 router.nutOpen("scheda", ["food": "\(x.food ?? 0)", "grams": "\(x.grams)", "meal": meal, "date": date == core.today ? nil : date, "scelto": "1"])
                             }, remove: { x in plate.items.removeAll { $0.id.uuidString == x.id } }) { register() }
    }

    /// Scrive il piatto nel diario. Ciò che è già scritto esce dal piatto: se qualcosa fallisce, riprovare non raddoppia.
    private func register() {
        do {
            let foods = plate.items.filter { $0.food != nil }
            if !foods.isEmpty {
                try core.run("nutrition.diary.add", ["date": date, "meal": meal, "time": hhmm, "items": foods.map { ["food_id": $0.food!, "grams": $0.grams] as [String: Any] }])
                plate.items.removeAll { $0.food != nil }
            }
            for q in plate.items {
                var a = q.quick
                a["date"] = date; a["meal"] = meal; a["time"] = hhmm
                try core.run("nutrition.diary.quick_save", a)
                plate.items.removeAll { $0.id == q.id }
            }
            // Una voce veloce ancora a metà resta lì da finire.
            if plate.quick.blank { router.nutPop(1) } else { tab = .veloce }
        } catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a registrare." }
    }
}

/// Riga di un alimento: il tocco lo sceglie o lo toglie, come in «Aggiungi a…». Con `open` (un pasto salvato, che è più di un alimento) il tocco apre e «+» sceglie tutto.
struct NutPlateFoodRow: View {
    let food: J
    var detail: String?
    var on = false
    let add: () -> Void
    var open: (() -> Void)?
    @State private var done = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), name = L10n.s(food["name"].str)
        HStack(spacing: 4) {
            Button { if let open { open() } else { add() } } label: {
                HStack(spacing: 10) {
                    NutFoodIcon(name: food["name"].str, category: food["category"].str)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).nutFont(15, .medium).foregroundStyle(t.ink).lineLimit(2)
                        Text(L10n.s(detail ?? "\(NutFormat.g(food["default_g"].double ?? 100)) · \(NutFormat.int(food["default_kcal"].double)) kcal" + (food["brand"].str.isEmpty ? "" : " · \(food["brand"].str)"))).nutFont(13).foregroundStyle(t.sub).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if open == nil { NutCheck(on: on).frame(width: 32) }
                }.frame(minHeight: 50).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(on ? [.isSelected] : [])
            if open != nil {
                Button { add(); done = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { done = false } } label: {
                    CraftIcon(name: done ? "tick" : "plus", size: 18).foregroundStyle(t.onAction).frame(width: 30, height: 30).background(Circle().fill(t.action)).frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityLabel(String(localized: "Scegli gli alimenti di \(name)"))
            }
        }.frame(minHeight: 50).padding(.vertical, 2)
    }
}

// MARK: - Cerca

private struct NutSearchTab: View {
    @ObservedObject var plate: NutPlate
    let date: String
    let meal: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var query = ""
    @FocusState private var focused: Bool
    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? core.nutGet("nutrition.foods.recent", ["limit": 20]).array : Array(core.nutGet("nutrition.foods.search", ["q": q]).array.prefix(40))
        NutField(icon: "search", placeholder: "Cerca un alimento", text: $query, trailing: {
            if !q.isEmpty { Button { query = "" } label: { CraftIcon(name: "close", size: 18).frame(width: 44, height: 44) }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Cancella la ricerca").padding(.trailing, -12) }
        }).focused($focused).onChange(of: focused) { _, on in plate.typing = on }.onDisappear { plate.typing = false }
        NutLabel(q.isEmpty ? L10n.s("Recenti") : L10n.s("Risultati"))
        if list.isEmpty {
            NutCard(pad: true) { NutEmpty(icon: "search", title: q.isEmpty ? L10n.s("Ancora nessun alimento") : L10n.s("Nessun alimento trovato"), text: q.isEmpty ? L10n.s("Scrivi un nome per cominciare.") : L10n.s("Cercalo online o crealo con i valori dell'etichetta.")) }
        } else {
            NutCard { VStack(spacing: 0) { ForEach(Array(list.enumerated()), id: \.offset) { i, f in
                // Con la tastiera aperta il pannello coprirebbe le righe: scegliere la chiude.
                NutPlateFoodRow(food: f, on: plate.has(f), add: { focused = false; plate.toggle(f, core: core) }).nutTopRule(i > 0)
            } } }
        }
        if !q.isEmpty {
            NutButton(title: String(localized: "Cerca «\(q)» online"), style: .ghost) { router.nutOpen("aggiungi", ["q": q, "meal": meal, "date": date == core.today ? nil : date]) }
            NutButton(title: "Crea un alimento", style: .text) { router.nutOpen("nuovo", ["name": q, "meal": meal, "date": date == core.today ? nil : date, "then": "scheda", "scelti": plate.kept(router, core)]) }
        }
    }
}

// MARK: - Scansiona

extension NutPlate {
    /// Dove torna chi crea un alimento con qualcosa già nel vassoio, o una voce veloce a metà: qui, con l'alimento nuovo aggiunto.
    func kept(_ router: CraftRouter, _ core: CoreStore) -> String? {
        router.nutKeep(unsaved) { [weak self] id in
            let f = core.get("nutrition.foods.get", ["id": id])
            if let self, !f.isNull, !self.has(f) { self.add(f, core: core) }
        }
    }
}

private struct NutScanTab: View {
    @ObservedObject var plate: NutPlate
    let date: String
    let meal: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var typed = ""
    @State private var found: J?
    @State private var lost: String?
    @State private var torch = false
    #if os(iOS)
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video) == .authorized && AVCaptureDevice.default(for: .video) != nil
    #endif
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let day = date == core.today ? nil : date
        #if os(iOS)
        if camera && found == nil && lost == nil {
            ZStack(alignment: .bottomTrailing) {
                NutCameraView { code in lookup(code) }.frame(height: 250).clipShape(RoundedRectangle(cornerRadius: 22)).accessibilityLabel("Fotocamera: inquadra le barre del prodotto")
                NutTorchButton(on: $torch).padding(12)
            }
        } else if !camera && found == nil {
            NutCard(pad: true) {
                Text("Leggi il codice con la fotocamera").nutFont(17, .semibold).tracking(-0.3)
                Text("Nessuna foto viene salvata o inviata.").nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                NutButton(title: "Apri la fotocamera") {
                    AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async {
                        if ok, AVCaptureDevice.default(for: .video) != nil { camera = true } else { router.nutOpen("codice", ["meal": meal, "date": day, "scelti": plate.kept(router, core)]) }
                    } }
                }.padding(.top, 12)
            }
        }
        #endif
        if let f = found {
            NutCard { NutPlateFoodRow(food: f, detail: String(localized: "\(NutFormat.g(f["default_g"].double ?? f["portion_g"].double ?? 100)) · \(NutFormat.int(f["kcal"].double)) kcal per 100 g"), on: plate.has(f), add: { plate.toggle(f, core: core) }) }
            NutButton(title: "Leggi un altro codice", style: .ghost) { found = nil; typed = "" }
        }
        if let code = lost {
            NutCard(pad: true) {
                Text("Prodotto non trovato").nutFont(17, .semibold).tracking(-0.3)
                Text("Il codice \(code) non è tra i tuoi alimenti.").nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                NutButton(title: "Cerca online o aggiungilo") { router.nutOpen("codice", ["code": code, "meal": meal, "date": day, "scelti": plate.kept(router, core)]) }.padding(.top, 12)
                NutButton(title: "Riprova", style: .text) { lost = nil; typed = "" }
            }
        }
        NutCard(pad: true) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scrivi il codice").nutFont(15, .medium)
                NutField(placeholder: "Le cifre sotto le barre", text: $typed, onSubmit: { lookup(typed) })
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                NutButton(title: "Cerca il codice", style: .ghost, enabled: typed.filter(\.isNumber).count >= 8) { lookup(typed) }
            }
        }
        NutCard { NutRow(glyph: "camera", title: "Fotografa l'etichetta", detail: "Legge la tabella nutrizionale sul telefono", chevron: true) { router.nutOpen("etichetta", ["meal": meal, "date": day, "scelti": plate.kept(router, core)]) } }
    }
    private func lookup(_ raw: String) {
        let code = raw.filter(\.isNumber)
        guard code.count >= 8 else { return }
        let f = core.nutGet("nutrition.foods.barcode", ["code": code])
        if f.isNull { lost = code; found = nil } else { found = f; lost = nil }
    }
}

#if os(iOS)
/// Torcia, per leggere i codici al buio.
struct NutTorchButton: View {
    @Binding var on: Bool
    var body: some View {
        if let dev = AVCaptureDevice.default(for: .video), dev.hasTorch {
            NutRound(icon: on ? "flashlight.on.fill" : "flashlight.off.fill", label: on ? L10n.s("Spegni la torcia") : L10n.s("Accendi la torcia"), system: true) {
                guard (try? dev.lockForConfiguration()) != nil else { return }
                dev.torchMode = on ? .off : .on
                dev.unlockForConfiguration()
                on.toggle()
            }
        }
    }
}
#endif

// MARK: - Veloce

private struct NutQuickTab: View {
    @ObservedObject var plate: NutPlate
    let register: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var energy: String { plate.quick.energy }
    private var joule: Bool { plate.quick.joule }
    private var protein: String { plate.quick.protein }
    private var carbs: String { plate.quick.carbs }
    private var fat: String { plate.quick.fat }
    private var alcohol: String { plate.quick.alcohol }
    private var label: String { plate.quick.label }
    private func n(_ s: String) -> Double { max(0, Fmt.plain(s) ?? 0) }
    private var fromMacros: Double { (4 * n(protein) + 4 * n(carbs) + 9 * n(fat) + 7 * n(alcohol)).rounded() }
    private var wrong: [String] { NutNewFoodScreen.unreadable([("Energia", energy), ("Proteine", protein), ("Carboidrati", carbs), ("Grassi", fat), ("Alcol", alcohol)]) }
    private var kcal: Double { n(energy) > 0 ? (joule ? n(energy) / 4.184 : n(energy)).rounded() : fromMacros }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let wrong = self.wrong, valid = wrong.isEmpty && kcal >= 1 && kcal <= 10000 && [protein, carbs, fat].allSatisfy { n($0) <= 1000 } && n(alcohol) <= 500
        NutCard {
            VStack(spacing: 0) {
                HStack {
                    Text("Energia").nutFont(15, .medium)
                    Spacer()
                    Menu { Button("kcal") { plate.quick.joule = false }; Button("kJ") { plate.quick.joule = true } } label: {
                        HStack(spacing: 4) { Text(L10n.s(joule ? "kJ" : "kcal")).nutFont(15); Image(systemName: "chevron.up.chevron.down").nutFont(11) }.foregroundStyle(t.ink).frame(minHeight: 44)
                    }.menuStyle(.button).buttonStyle(CraftPressStyle(scale: 1)).menuIndicator(.hidden).accessibilityLabel("Unità dell'energia")
                    NutInput(text: $plate.quick.energy, unit: "", placeholder: fromMacros > 0 && n(energy) == 0 ? NutFormat.int(joule ? fromMacros * 4.184 : fromMacros) : "0", label: "Energia")
                }.frame(minHeight: 50)
                row("Proteine", $plate.quick.protein).nutTopRule()
                row("Carboidrati", $plate.quick.carbs).nutTopRule()
                row("Grassi", $plate.quick.fat).nutTopRule()
                row("Alcol", $plate.quick.alcohol).nutTopRule()
            }
        }
        // Un valore che non si legge varrebbe zero: si dice quale, e finché c'è non si aggiunge niente.
        if !wrong.isEmpty { NutWarn(text: String(localized: "Scrivi solo numeri, senza unità: \(wrong.joined(separator: ", ")).")) }
        if fromMacros > 0 { NutNote(String(localized: "La somma dei macro è \(NutFormat.int(fromMacros)) kcal.")) }
        NutField(label: "Nome", placeholder: "Facoltativo", text: $plate.quick.label)
        HStack(spacing: 8) {
            NutButton(title: "Scegli", style: .ghost, enabled: valid) { put() }
            if plate.items.isEmpty { NutButton(title: "Aggiungi", enabled: valid) { put(); register() } }
        }
    }
    private func row(_ title: String, _ b: Binding<String>) -> some View {
        HStack { Text(L10n.s(title)).nutFont(15, .medium); Spacer(); NutInput(text: b, unit: "g", placeholder: "0", label: title) }.frame(minHeight: 50)
    }
    private func put() {
        let name = label.trimmingCharacters(in: .whitespaces)
        plate.items.append(NutPlateItem(title: name.isEmpty ? L10n.s("Voce veloce") : name, quick: ["label": name, "kcal": kcal, "protein": n(protein), "carbs": n(carbs), "fat": n(fat), "alcohol": n(alcohol)], kcalBase: kcal))
        plate.quick = NutQuickFields(joule: joule)
    }
}

// MARK: - Raccolta

private struct NutCollectionTab: View {
    @ObservedObject var plate: NutPlate
    let date: String
    let meal: String
    let time: String
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @State private var kind = 0
    @State private var filter = ""
    var body: some View {
        NutChips(items: ["Ricette", "Pasti", "Alimenti", "Preferiti"], selection: $kind)
        NutField(icon: "search", placeholder: "Filtra", text: $filter)
        if kind == 1 {
            let meals = core.nutGet("nutrition.meals.list").array.filter { match($0["name"].str) }
            list(meals.isEmpty) {
                ForEach(Array(meals.enumerated()), id: \.offset) { i, m in
                    NutPlateFoodRow(food: m, detail: String(localized: "\(m["items"].array.count) alimenti · \(NutFormat.int(m["kcal"].double)) kcal"), add: {
                        for it in core.nutGet("nutrition.meals.get", ["id": m["id"].int ?? 0])["items"].array {
                            plate.add(core.nutGet("nutrition.foods.get", ["id": it["food_id"].int ?? 0]), grams: it["grams"].double, core: core)
                        }
                    }, open: { router.nutOpen("salvato", ["id": m.id, "meal": meal, "date": date == core.today ? nil : date, "time": time, "pop": "1"]) }).nutTopRule(i > 0)
                }
            }
        } else {
            // Le ricette sono alimenti «per porzione»: si registrano come gli altri.
            let foods = core.nutGet("nutrition.foods.list", ["scope": ["all", "all", "mine", "favorite"][kind], "q": ""]).array
                .filter { match($0["name"].str) && (kind == 0) == (!$0["recipe_id"].isNull) || kind == 3 && match($0["name"].str) }
            list(foods.isEmpty) {
                ForEach(Array(foods.prefix(60).enumerated()), id: \.offset) { i, f in NutPlateFoodRow(food: f, on: plate.has(f), add: { plate.toggle(f, core: core) }).nutTopRule(i > 0) }
            }
        }
        NutButton(title: kind == 0 ? L10n.s("Nuova ricetta") : (kind == 1 ? L10n.s("Gestisci i pasti salvati") : L10n.s("Nuovo alimento")), style: .ghost) {
            switch kind { case 0: router.nutOpen("ricetta", ["new": "1", "meal": meal, "date": date == core.today ? nil : date]); case 1: router.nutOpen("salvati", ["meal": meal, "date": date == core.today ? nil : date, "time": time]); default: router.nutOpen("nuovo", ["meal": meal, "date": date == core.today ? nil : date]) }
        }
    }
    private func match(_ s: String) -> Bool { filter.isEmpty || s.localizedCaseInsensitiveContains(filter.trimmingCharacters(in: .whitespaces)) }
    @ViewBuilder private func list<C: View>(_ empty: Bool, @ViewBuilder _ rows: () -> C) -> some View {
        if empty {
            NutCard(pad: true) { NutEmpty(icon: "folder", title: ["Nessuna ricetta", "Nessun pasto salvato", "Nessun alimento tuo", "Nessun preferito"][kind], text: kind == 3 ? L10n.s("Tocca il cuore nella scheda di un alimento.") : nil) }
        } else { NutCard { VStack(spacing: 0) { rows() } } }
    }
}
