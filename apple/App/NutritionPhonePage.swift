#if os(iOS)
import SwiftUI
import Combine

/// Nutrizione sul telefono: gli stessi pezzi del Mac su una colonna, con una sola azione principale in basso.
/// Tutto il resto dell'area si apre dal comando in testata.
struct NutritionPhonePage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.craftSwipe) private var swipe
    @State private var more = false
    @State private var calendar = false
    @State private var water = false
    @State private var waterText = ""
    @State private var waterWrong = false
    @State private var weighing = false
    /// Con la tastiera aperta il pulsante in basso coprirebbe la nota che si sta scrivendo.
    @State private var typing = false

    /// Nell'ordine della giornata, come sul Mac.
    private static let meals = ["Colazione", "Pranzo", "Spuntino", "Cena"]

    var body: some View {
        let _ = CraftPerf.body("nutrizione")
        let t = CraftTheme(dark: scheme == .dark)
        let day = core.nutGet("nutrition.diary.day", ["date": core.today])
        let week = core.nutGet("nutrition.week", ["date": core.today])
        let drunk = core.nutGet("nutrition.water.day", ["date": core.today])
        let weights = NutritionWeighing.list(core.nutGet("training.body.list", ["kind": "weight"]).array)
        let showKcal = week["goal"].isNull || week["goal"]["visible"].string?.contains("kcal") ?? true
        let failure = NutReadLog.take() ?? core.openError
        let widgets = failure != nil ? [] : [PhoneWidget("oggi", "Calorie e macro"), PhoneWidget("pasti", "Pasti di oggi"), PhoneWidget("acqua", "Acqua"), PhoneWidget("peso", "Peso")]
            + (showKcal ? [PhoneWidget("sette", "Ultimi 7 giorni")] : []) + [PhoneWidget("costanza", "Costanza")]
        PhoneBoardPage(area: .nutrition, place: .nutrition, widgets: widgets) { _ in
            PhoneHeader(title: "Nutrizione", area: .nutrition, command: ("dots", "Ricette, spesa e altro", { more = true }))
        } lead: {
            if let failure { TodayErrorCard(message: failure.message) { core.refresh() } }
        } content: { id in
            switch id {
            case "oggi":
                card("target") {
                    TileTitle("Calorie e macro").padding(.bottom, 10)
                    NutritionSummary(day: day, isToday: true) { router.nutOpen("obiettivi") }
                    fasting
                }
            case "pasti":
                VStack(spacing: 14) { card("food") { mealList(day, t) }; NutPantryOffer(date: core.today, main: false) }
            case "acqua":
                card("drop") {
                    TileTitle("Acqua").padding(.bottom, 8)
                    NutritionWaterPanel(ml: drunk["ml"].double ?? 0, goal: drunk["goal_ml"].double, title: "",
                                        add: { core.perform("nutrition.water.add", ["date": core.today, "ml": $0]) },
                                        settings: { waterText = drunk["goal_ml"].double.map { Fmt.typed($0, digits: 0) } ?? ""; water = true })
                }
            case "costanza": card("tick") { TileTitle("Costanza").padding(.bottom, 8); ConstancyView(area: .nutrition, form: .month) }
            case "peso": card("scale") { NutritionWeightPanel(list: weights, today: core.today) { weighing = true } }
            default:
                card("calendar") {
                    NutritionWeekBars(days: week["days"].array, goal: week["goal"]["kcal"].double, today: core.today, selected: core.today) { open(day: $0) }
                }
            }
        } tail: { EmptyView() }
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink).monospacedDigit()
        .refreshable { core.refresh() }
        // Come nelle altre pagine: il pulsante ha il suo posto sotto l'elenco, non ci galleggia sopra.
        .safeAreaInset(edge: .bottom, spacing: 0) { if !typing { primary(t) } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onAppear(perform: takePending)
        // La sezione resta viva: la richiesta si prende anche quando ci si torna.
        .onReceive(swipe?.$moving.eraseToAnyPublisher() ?? Empty<Bool, Never>().eraseToAnyPublisher()) { if !$0 { takePending() } }
        .confirmationDialog("Nutrizione", isPresented: $more, titleVisibility: .hidden) { links }
        .sheet(isPresented: $calendar) { NutCalendarSheet(date: core.today) { calendar = false; open(day: $0) } }
        .sheet(isPresented: $weighing) { NutritionWeightSheet(last: weights.first) { weighing = false }.environmentObject(core) }
        .alert("Traguardo dell'acqua", isPresented: $water) {
            TextField("millilitri", text: $waterText).keyboardType(.numberPad)
            Button("Fatto") { saveWaterGoal() }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Millilitri al giorno. Lascia vuoto per toglierlo.") }
        .alert("Traguardo non salvato", isPresented: $waterWrong) { Button("OK") {} } message: { Text("Scrivi i millilitri solo con le cifre.") }
    }

    private func card<C: View>(_ icon: String, @ViewBuilder _ c: () -> C) -> some View { PhoneTile(icon: icon, area: .nutrition, spacing: 0, content: c) }
    private func primary(_ t: CraftTheme) -> some View {
        Button { router.nutOpen("registra") } label: {
            Text("Aggiungi alimento").todayFont(17, .semibold).foregroundStyle(t.onAction).multilineTextAlignment(.center).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50).background(t.action, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(CraftPressStyle())
        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }
    private func open(day: String) { router.nutOpen("giorno", ["date": day]) }

    private func saveWaterGoal() {
        let text = waterText.trimmingCharacters(in: .whitespaces)
        guard let ml = text.isEmpty ? 0 : Fmt.plain(text) else { waterWrong = true; return }
        core.perform("nutrition.water.set_goal", ["ml": ml])
    }

    /// Da Oggi, da «Registra» o da un rimando: un pasto preciso, oppure quello proposto dall'ora.
    private func takePending() {
        switch router.take({ switch $0 { case .meal, .food: return true; default: return false } }) {
        case .meal(let name)?: router.nutOpen("registra", ["meal": name])
        case .food?: router.nutOpen("registra")
        default: break
        }
    }

    /// La finestra del digiuno, solo se la persona l'ha accesa in Obiettivi.
    @ViewBuilder private var fasting: some View {
        let f = core.get("nutrition.fast.get", ["time": core.nowTime])
        if f["enabled"].bool {
            NutritionLink(title: String(localized: "Si mangia dalle \(f["from"].str) alle \(f["to"].str)"), quiet: true) { router.nutOpen("obiettivi") }
                .padding(.top, 8)
        }
    }

    @ViewBuilder private func mealList(_ day: J, _ t: CraftTheme) -> some View {
        TileTitle("Pasti di oggi").padding(.bottom, 10)
        let showKcal = day["goal"].isNull || day["goal"]["visible"].string?.contains("kcal") ?? true
        ForEach(Self.meals, id: \.self) { name in
            if let m = day["meals"].array.first(where: { $0["meal"].str == name }) {
                Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                meal(name, m, showKcal, t)
            }
        }
    }

    @ViewBuilder private func meal(_ name: String, _ m: J, _ showKcal: Bool, _ t: CraftTheme) -> some View {
        let items = m["items"].array
        if items.isEmpty {
            row {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(name)).todayFont(15, .semibold)
                    Text("Da registrare").todayFont(13).foregroundStyle(t.sub)
                }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                NutritionLink(title: "Aggiungi") { router.nutOpen("registra", ["meal": name]) }
                    .accessibilityLabel(String(localized: "Aggiungi a \(L10n.s(name))"))
            }.padding(.vertical, 6)
        } else {
            let eaten = m["eaten_kcal"].double ?? 0, planned = m["planned_kcal"].double ?? 0
            let kcal = !showKcal ? "" : eaten > 0 && planned > 0 ? String(localized: "\(NutritionWords.kcal(eaten)) kcal, \(NutritionWords.kcal(planned)) pianificate") : eaten > 0 || planned == 0 ? String(localized: "\(NutritionWords.kcal(eaten)) kcal") : String(localized: "\(NutritionWords.kcal(planned)) kcal pianificate")
            let summary = items.prefix(6).map { L10n.s($0["name"].str) }.joined(separator: ", ")
            let pending = items.filter { $0["planned"].bool }
            Button { router.nutOpen("pasto", ["meal": name]) } label: {
                row {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.s(name)).todayFont(15, .semibold)
                        Text(summary).todayFont(13).foregroundStyle(t.sub).lineLimit(2).multilineTextAlignment(.leading)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !kcal.isEmpty { Text(kcal).todayFont(15).monospacedDigit() }
                }.foregroundStyle(t.ink).padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(CraftPressStyle(scale: 1))
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(L10n.s(name)).accessibilityValue([summary, kcal].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint("Apre il pasto")
            if !pending.isEmpty {
                NutritionLink(title: "Mangiato") {
                    for it in pending { core.perform("nutrition.diary.update", ["id": it["id"].int ?? 0, "planned": false]) }
                }.accessibilityLabel(String(localized: "Mangiato, \(L10n.s(name))"))
            }
        }
    }

    /// Con i caratteri di accessibilità le colonne vanno una sotto l'altra, invece di stringersi.
    private func row<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout { c() }
    }

    @ViewBuilder private var links: some View {
        Button("Ricette e pasti salvati") { router.nutOpen("salvati") }
        Button("Lista della spesa") { router.nutOpen("spesa") }
        Button("Credenza") { router.nutOpen("credenza") }
        Button("Piano alimentare") { router.nutOpen(core.get("nutrition.plan.get", ["date": core.today])["enabled"].bool ? "piano" : "piano-guida") }
        Button("Settimana") { router.nutOpen("settimana") }
        Button("Vai a un giorno") { calendar = true }
        Button("Andamento e programma") { router.nutOpen("cruscotto") }
        Button("Annulla", role: .cancel) {}
    }
}

/// Il peso di oggi: se c'è già si corregge quella misura, senza aggiungerne una seconda.
private struct NutritionWeightSheet: View {
    let last: NutritionWeighing?
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var typing: Bool
    @Environment(\.colorScheme) private var scheme
    private var today: NutritionWeighing? { last?.date == core.today ? last : nil }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(today == nil ? L10n.s("Peso di oggi") : L10n.s("Correggi il peso di oggi")).todayFont(22, .semibold).tracking(-0.4)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer()
                LeaveButton(close: close).buttonStyle(.plain).todayFont(15, .semibold).frame(minHeight: 44)
            }
            HStack(spacing: 10) {
                TextField("Peso in chilogrammi", text: $text, prompt: Text(verbatim: "")).textFieldStyle(.plain).todayFont(17).keyboardType(.decimalPad).focused($typing)
                    .padding(.horizontal, 14).frame(minHeight: 44).background(t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityLabel("Peso in chilogrammi")
                Text("kg").todayFont(17)
            }
            if wrong { Text("Scrivi un peso fra 25 e 350 kg.").todayFont(14) }
            Button(action: save) {
                Text("Salva").todayFont(16, .semibold).foregroundStyle(t.onAction).frame(maxWidth: .infinity, minHeight: 46).background(t.action, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(CraftPressStyle()).disabled(empty).opacity(empty ? 0.45 : 1)
            Spacer(minLength: 0)
        }
        .padding(24).foregroundStyle(t.ink).background(t.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large]).leaveAsks(text)
        .onAppear { if let today { text = Fmt.typed(today.kg, digits: 1) }; typing = true }
    }
    private var empty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save() {
        guard let v = Fmt.read(text, was: today?.kg, digits: 1), (25...350).contains(v) else { wrong = true; return }
        var a: [String: Any] = ["date": core.today, "kind": "weight", "value": v, "unit": "kg", "source": "manual"]
        if let today { a["id"] = today.id }
        if core.perform("training.body.save", a) != nil { close() }
    }
}
#endif
