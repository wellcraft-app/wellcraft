import SwiftUI

// Credenza: il cibo che c'è in casa (frigo, freezer, dispensa). Dentro Nutrizione.
// Comandi: pantry.list, add, add_text, parse, adjust, set, remove, pending, apply_pending. Tutti i calcoli stanno nel nucleo.
// WellCraft registra e mostra: i suggerimenti su cosa cucinare li fa l'IA della persona (Impostazioni → La tua IA).
// Rotte: credenza · credenza-aggiungi · credenza-voce~id=N

let pantryPlaces = ["Frigo", "Freezer", "Dispensa"]

func pantryQuantity(_ qty: Double, _ unit: String) -> String {
    switch unit {
    case "g": return qty >= 1000 ? "\(Fmt.n(qty / 1000, digits: 2)) kg" : "\(Fmt.n(qty, digits: 0)) g"
    case "ml": return qty >= 1000 ? "\(Fmt.n(qty / 1000, digits: 2)) l" : "\(Fmt.n(qty, digits: 0)) ml"
    default: return qty == 1 ? L10n.s("1 pezzo") : String(localized: "\(Fmt.n(qty, digits: qty.rounded() == qty ? 0 : 1)) pezzi")
    }
}

func pantryDaysLeft(_ days: Int?) -> String? {
    guard let days else { return nil }
    switch days {
    case ..<0: return days == -1 ? L10n.s("scaduto ieri") : String(localized: "scaduto da \(-days) giorni")
    case 0: return L10n.s("scade oggi")
    case 1: return L10n.s("scade domani")
    default: return String(localized: "scade fra \(days) giorni")
    }
}

/// Passo del + e del − per unità.
func pantryStep(_ unit: String, _ qty: Double) -> Double {
    switch unit {
    case "pz": return 1
    case "ml": return qty >= 1000 ? 250 : 100
    default: return qty >= 1000 ? 250 : 50
    }
}

/// «È finito» ed «Elimina», uguali su Mac e iPhone: subito, e si possono annullare. Falso se non è riuscito.
@MainActor enum PantryActions {
    static func finished(_ core: CoreStore, _ it: J) -> Bool {
        let id = it["id"].int ?? 0, had = it["qty"].double ?? 0
        guard core.perform("pantry.adjust", ["id": id, "set": 0, "reason": "finito"]) != nil else { return false }
        UndoCenter.shared.close(core)
        UndoCenter.shared.offer(core, name: L10n.s(it["name"].str), said: String(localized: "Finito: \(L10n.s(it["name"].str))")) { core.perform("pantry.adjust", ["id": id, "set": had]) }
        return true
    }
    static func remove(_ core: CoreStore, _ it: J) -> Bool { UndoCenter.shared.remove(core, "pantry.remove", ["id": it["id"].int ?? 0], name: L10n.s(it["name"].str)) }
}

// MARK: - Proposta: scalare i pasti già registrati

/// «Hai registrato riso a cena: scalarlo dalla credenza?» Mai in silenzio: si scala solo con un tocco, e si può scartare.
/// Si usa in cima alla credenza e può stare anche nel diario del giorno (`NutPantryOffer(date:)`).
struct NutPantryOffer: View {
    let date: String
    /// Falso dove la pagina ha già il suo pulsante pieno.
    var main = true
    /// Dentro un riquadro, senza la sua scheda.
    var bare = false
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let items = core.nutGet("pantry.pending", ["date": date])["items"].array
        if !items.isEmpty {
            if bare { DeskLine().padding(.top, 4); VStack(alignment: .leading, spacing: 0) { offer(items, t) }.padding(.top, 14) } else { NutCard(pad: true) { offer(items, t) } }
        }
    }
    @ViewBuilder private func offer(_ items: [J], _ t: CraftTheme) -> some View {
                Text("Scalare dalla credenza?").nutFont(17, .semibold).tracking(-0.3).fixedSize(horizontal: false, vertical: true)
                Text("Hai registrato questi alimenti e li hai anche in casa.").nutFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    let move = it["moves"][0]
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(L10n.s(it["name"].str)) · \(L10n.s(it["meal"].str).lowercased())").nutFont(15, .medium).fixedSize(horizontal: false, vertical: true)
                        Text("\(pantryQuantity(abs(move["delta"].double ?? 0), move["unit"].str)) da \(L10n.s(move["name"].str)) (\(L10n.s(move["place"].str).lowercased())): resterebbero \(pantryQuantity(move["after"].double ?? 0, move["unit"].str))")
                            .nutFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                        if it["status"].str == "short" { Text("In casa ne avevi meno: la credenza va a zero.").nutFont(13).foregroundStyle(t.sub) }
                    }.padding(.vertical, NutSpace.s).frame(maxWidth: .infinity, alignment: .leading).nutTopRule(i > 0).padding(.top, i == 0 ? 8 : 0)
                }
                #if os(macOS)
                HStack(spacing: 8) {
                    Button("Scala") { apply(skip: false) }.buttonStyle(.deskPrimary)
                    Button("Non scalare") { apply(skip: true) }.buttonStyle(.desk)
                }.padding(.top, 10)
                #else
                (type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))) {
                    NutButton(title: "Scala", style: main ? .primary : .ghost) { apply(skip: false) }
                    NutButton(title: "Non scalare", style: main ? .ghost : .text) { apply(skip: true) }
                }.padding(.top, 10)
                #endif
    }

    private func apply(skip: Bool) {
        core.perform("pantry.apply_pending", ["date": date, "skip": skip, "preview": false])
    }
}

// MARK: - La credenza

struct NutPantryScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var place = 0

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let filter: [String: Any] = place == 0 ? ["date": core.today] : ["date": core.today, "place": pantryPlaces[place - 1]]
        let data = core.nutGet("pantry.list", filter)
        let all = core.nutGet("pantry.list", ["date": core.today])
        let items = data["items"].array
        let soon = all["items"].array.filter { ($0["days_left"].int ?? 99) <= 3 }
        NutScreen(title: "Credenza", trailing: NutTrail(icon: "plus", label: "Aggiungi alla credenza") { router.nutOpen("credenza-aggiungi") }) {
            NutPantryOffer(date: core.today)
            if all["items"].array.isEmpty {
                NutCard(pad: true) {
                    NutEmpty(icon: "pot", title: "Qui tieni ciò che hai in casa",
                             text: "Scrivi cosa c'è nel frigo, nel freezer e in dispensa. Quando registri un pasto ti propone di scalare ciò che hai usato, e la tua IA può dirti cosa cucinare con quello che c'è.")
                    NutButton(title: "Aggiungi i primi alimenti") { router.nutOpen("credenza-aggiungi") }.padding(.top, 14)
                }
            } else {
                NutChips(items: ["Tutto"] + pantryPlaces, selection: $place)
                if place == 0, !soon.isEmpty {
                    NutCard(pad: true) {
                        Text("Da usare presto").nutFont(17, .semibold).tracking(-0.3)
                        Text(L10n.s(soon.prefix(4).map { L10n.s($0["name"].str) }.joined(separator: ", ") + (soon.count > 4 ? "…" : "")))
                            .nutFont(15).foregroundStyle(t.sub).padding(.top, 2)
                    }
                }
                if items.isEmpty {
                    NutCard(pad: true) { NutEmpty(icon: "pot", title: "Niente qui", text: "Non c'è nulla in questo luogo.") }
                } else {
                    NutCard {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                                row(it, t: t).nutTopRule(i > 0).rowSwipe(delete: { _ = PantryActions.remove(core, it) })
                            }
                        }
                    }
                }
                NutNote("Le quantità si correggono toccando un alimento. Per sapere cosa cucinare chiedilo alla tua IA.", center: true)
            }
        } dock: {
            NutDock(solid: true) { NutButton(title: "Aggiungi alla credenza") { router.nutOpen("credenza-aggiungi") } }
        }
    }

    private func row(_ it: J, t: CraftTheme) -> some View {
        let left = pantryDaysLeft(it["days_left"].int)
        return NutRow(title: it["name"].str,
                      detail: [L10n.s(it["place"].str), left].compactMap { $0 }.joined(separator: " · "),
                      value: pantryQuantity(it["qty"].double ?? 0, it["unit"].str), chevron: true) {
            router.nutOpen("credenza-voce", ["id": String(it["id"].int ?? 0)])
        }
        .accessibilityLabel("\(L10n.s(it["name"].str)), \(pantryQuantity(it["qty"].double ?? 0, it["unit"].str)), \(L10n.s(it["place"].str))\(left.map { ", " + $0 } ?? "")")
    }
}

// MARK: - Un alimento della credenza

struct NutPantryItemScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var exact = false
    @State private var exactText = ""
    @State private var expiry = Date()
    @State private var message: String?

    private var id: Int { route.int("id") ?? 0 }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let it = core.nutGet("pantry.list", ["date": core.today, "empty": true])["items"].array.first { ($0["ids"].array.contains { $0.int == id }) } ?? J(nil)
        NutScreen(title: it["name"].str.isEmpty ? L10n.s("Alimento") : it["name"].str, lead: .back) {
            if it.isNull {
                NutCard(pad: true) { NutEmpty(icon: "pot", title: "Non c'è più", text: "Questo alimento non è più in credenza.") }
            } else {
                let unit = it["unit"].str
                let qty = it["qty"].double ?? 0
                NutCard(pad: true) {
                    NutStepper(title: pantryQuantity(qty, unit), sub: "Quanto ne hai", minus: { change(-pantryStep(unit, qty)) }, plus: { change(pantryStep(unit, qty)) },
                               onTitleTap: { exactText = Fmt.typed(qty, digits: 1); exact = true }, minusLabel: "Ne ho meno", plusLabel: "Ne ho di più")
                    Text("Tocca la quantità per scrivere quanto ne hai davvero.").nutFont(13).foregroundStyle(t.sub).padding(.top, 8)
                }
                NutCard {
                    VStack(spacing: 0) {
                        Menu {
                            ForEach(pantryPlaces, id: \.self) { p in Button(L10n.s(p)) { core.perform("pantry.set", ["id": id, "place": p]) } }
                        } label: {
                            NutRow(title: "Dove sta", value: it["place"].str, chevron: true)
                        }.accessibilityLabel("Dove sta: \(L10n.s(it["place"].str)). Cambia")
                        expiryRow(it, t: t).nutTopRule()
                    }
                }
                if let message { NutWarn(text: message) }
                NutCard {
                    VStack(spacing: 0) {
                        NutRow(title: "È finito", detail: "Resta nell'elenco dei finiti, non in credenza", chevron: false) { if PantryActions.finished(core, it) { router.nutBack() } }
                        NutRow(title: "Elimina dalla credenza", detail: "Toglie anche lo storico di questo alimento", chevron: false) { if PantryActions.remove(core, it) { router.nutBack() } }.nutTopRule()
                    }
                }
            }
        }
        .alert("Quanto ne hai?", isPresented: $exact) {
            TextField("quantità", text: $exactText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Fatto") {
                let v = Fmt.read(exactText, was: it["qty"].double, digits: 1)
                if let v, v >= 0 { core.perform("pantry.adjust", ["id": id, "set": v]); message = nil } else { message = "Scrivi un numero, anche zero." }
            }
            Button("Annulla", role: .cancel) {}
        }
    }

    private func change(_ delta: Double) {
        do { try core.run("pantry.adjust", ["id": id, "delta": delta]); message = nil }
        catch let e as CoreFailure { message = e.message } catch {}
    }

    @ViewBuilder private func expiryRow(_ it: J, t: CraftTheme) -> some View {
        let has = !it["expires"].str.isEmpty
        VStack(spacing: 0) {
            Toggle(isOn: Binding(get: { has }, set: { on in
                if on { core.perform("pantry.set", ["id": id, "expires": CoreStore.dayFormatter.string(from: Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date())]) }
                else { core.perform("pantry.set", ["id": id, "expires": ""]) }
            })) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(L10n.isItalian ? "Scadenza" : "Data di scadenza")).nutFont(15, .medium)
                    if has, let left = pantryDaysLeft(it["days_left"].int) { Text(L10n.s(left)).nutFont(13).foregroundStyle(t.sub) }
                }
            }.toggleStyle(NutToggleStyle()).frame(minHeight: 50)
            if has {
                DatePicker("Data di scadenza", selection: Binding(
                    get: { CoreStore.dayFormatter.date(from: it["expires"].str) ?? Date() },
                    set: { core.perform("pantry.set", ["id": id, "expires": CoreStore.dayFormatter.string(from: $0)]) }),
                           displayedComponents: .date).environment(\.locale, L10n.locale).nutFont(15).frame(minHeight: 44)
            }
        }
    }
}

// MARK: - Aggiungere: una riga per alimento, anche da incollare

struct NutPantryAddScreen: View {
    let route: NutRoute
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var place = 0
    @State private var message: String?
    @FocusState private var focused: Bool

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let parsed = typed ? core.nutGet("pantry.parse", args(preview: nil))["items"].array : []
        let valid = parsed.filter { $0["issues"].array.allSatisfy { !($0.str.contains("manca") || $0.str.contains("non valida")) } }
        NutScreen(title: "Aggiungi alla credenza", lead: .back) {
            NutCard(pad: true) {
                Text("Scrivi cosa hai comprato o cosa c'è in casa").nutFont(17, .semibold).tracking(-0.3)
                Text("Una riga per alimento. Puoi incollare più righe insieme.").nutFont(13).foregroundStyle(t.sub).padding(.top, 2)
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text).focused($focused).scrollContentBackground(.hidden).nutFont(16).frame(minHeight: 120)
                        .padding(8).background(t.background, in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityLabel("Alimenti da aggiungere")
                    if text.isEmpty {
                        Text("500 g riso\n6 uova\n2 zucchine\nlatte 1 l scade 20/12").nutFont(16).foregroundStyle(t.sub.opacity(0.7)).padding(.horizontal, 13).padding(.vertical, 16).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }.padding(.top, 10)
            }
            NutLabel("Dove va")
            NutChips(items: ["Come capisco"] + pantryPlaces, selection: $place)
            if typed {
                if parsed.isEmpty { NutNote("Non trovo nessun alimento nel testo.") }
                else {
                    NutLabel("Ho capito")
                    NutCard {
                        VStack(spacing: 0) {
                            ForEach(Array(parsed.enumerated()), id: \.offset) { i, p in
                                let issues = p["issues"].array.map(\.str)
                                NutRow(title: p["name"].str.isEmpty ? p["raw"].str : p["name"].str,
                                       detail: ([L10n.s(p["place"].str) + (p["place_guessed"].bool ? L10n.s(" (scelto da me)") : ""), p["expires"].str.isEmpty ? nil : String(localized: "scade \(Fmt.date(p["expires"].str, .short))")] + issues).compactMap { $0 }.joined(separator: " · "),
                                       value: pantryQuantity(p["qty"].double ?? 0, p["unit"].str)).nutTopRule(i > 0)
                            }
                        }
                    }
                    NutNote("Se un luogo non è giusto, scegli sopra dove va; o scrivi una riga «Freezer:» prima degli alimenti che ci vanno.")
                }
            } else {
                NutCard(pad: true) {
                    Text("Come scrivere").nutFont(15, .semibold)
                    Text("«500 g riso», «6 uova», «latte 1,5 l», «yogurt 4 scade 18/12». Una riga «Frigo:», «Freezer:» o «Dispensa:» cambia il luogo delle righe che seguono.")
                        .nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
                }
            }
            if let message { NutWarn(text: message) }
        } dock: {
            NutDock(solid: true) {
                NutButton(title: valid.count == 1 ? L10n.s("Aggiungi 1 alimento") : String(localized: "Aggiungi \(valid.count) alimenti"), enabled: !valid.isEmpty && valid.count == parsed.count) { save() }
            }
        }
        .onAppear { focused = true }
    }

    private func args(preview: Bool?) -> [String: Any] {
        var a: [String: Any] = ["text": text, "date": core.today]
        if place > 0 { a["place"] = pantryPlaces[place - 1] }
        if let preview { a["preview"] = preview }
        return a
    }

    private func save() {
        do { try core.run("pantry.add_text", args(preview: false)); router.nutBack() }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco ad aggiungere." }
    }
}
