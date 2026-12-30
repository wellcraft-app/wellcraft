import SwiftUI

// Scegliere alimenti e quantità: più di uno, anche con ricerche diverse, poi un solo «Aggiungi». La stessa scelta serve ai pasti,
// alle ricette e ai pasti salvati; nel piano se ne sostituisce uno solo (`single`).

/// Un alimento scelto. La quantità è quella scritta, nella sua unità; in grammi vale `grams`.
struct FoodPick: Identifiable, Equatable {
    let id: Int, name: String
    /// Com'è scritta, anche a metà: con la virgola o col punto. I totali seguono ogni tasto.
    var text: String
    var amount: Double? {
        get { Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
        set { text = newValue.map(Self.written) ?? "" }
    }
    var unit = "g", per = 1.0
    var grams: Double { ((amount ?? 0) * per * 100).rounded() / 100 }
    static func written(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(L10n.locale)) }
    var ready: Bool { grams > 0 && grams <= 10_000 }
}

private extension J {
    /// Un alimento proprio e uno del catalogo possono avere lo stesso numero.
    var spot: String { "\(self["id"].int ?? 0)|\(self["catalog_id"].int ?? 0)" }
}

struct MacFoodPicker: View {
    /// Il pasto o l'elenco a cui si aggiunge, com'è scritto nel pulsante.
    var target = ""
    /// Il giorno per i totali; senza, solo la somma dei grammi.
    var date: String?
    var single = false
    /// Vero se è andata a buon fine: allora la scelta è finita.
    let onAdd: ([FoodPick]) -> Bool
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var picks: [FoodPick] = []
    /// La riga con la quantità aperta.
    @State private var active: Int?
    /// La riga su cui sono le frecce.
    @State private var at = 0
    @FocusState private var focus: Spot?
    private enum Spot: Hashable { case search, row, chosen(Int) }

    private var typed: String { query.trimmingCharacters(in: .whitespaces) }
    private var ready: Bool { !picks.isEmpty && picks.allSatisfy(\.ready) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("nutrition.foods.list", ["q": typed, "scope": typed.isEmpty ? "recent" : "all"]).array, shown = Array(all.prefix(60))
        VStack(alignment: .leading, spacing: 10) {
            TextField("Cerca un alimento", text: $query, prompt: Text("Cerca un alimento").foregroundStyle(DeskSub())).accessibilityLabel("Cerca un alimento").textFieldStyle(DeskFieldStyle())
                .focused($focus, equals: .search)
                .onKeyPress(.downArrow) { at = min(at + 1, max(0, shown.count - 1)); return .handled }
                .onKeyPress(.upArrow) { at = max(at - 1, 0); return .handled }
                .onSubmit { if shown.indices.contains(at), !typed.isEmpty || at > 0 || picks.isEmpty { choose(shown[at], keep: true) } }
                .onChange(of: query) { _, _ in at = 0; active = nil }
            Text(typed.isEmpty ? L10n.s("Alimenti usati di recente: scrivi per cercare.") : all.count == 1 ? L10n.s("1 risultato") : String(localized: "\(all.count) risultati")).deskType(.note).foregroundStyle(t.sub)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) { // L'identità è l'alimento, non la posizione: altrimenti cambiando ricerca le righe restano quelle di prima.
                        ForEach(Array(shown.enumerated()), id: \.element.spot) { i, f in row(f, i, t).id(f.spot) } }.padding(4)
                }.frame(height: picks.isEmpty || single ? 280 : 210).background(t.surface, in: RoundedRectangle(cornerRadius: 14))
                    .onChange(of: at) { _, n in if shown.indices.contains(n) { proxy.scrollTo(shown[n].spot) } }
            }
            if !single, !picks.isEmpty { chosen(t).transition(.opacity) }
            foot(t).deskUnsavedHere(!picks.isEmpty, single ? L10n.s("Non hai ancora sostituito l'alimento") : foodsLeft(picks.count))
        }
        .animation(CraftMotion.animation(.content), value: picks.count)
        .onAppear { focus = .search }
    }

    // MARK: una riga

    private func row(_ f: J, _ i: Int, _ t: CraftTheme) -> some View {
        let mine = f["id"].int, pick = picks.first { $0.id == mine }, open = mine != nil && active == mine && pick != nil, name = L10n.s(f["name"].str)
        return HStack(spacing: 10) {
            Button { choose(f, keep: false) } label: {
                HStack(spacing: 10) {
                    CraftIcon(name: "tick", size: 15).foregroundStyle(t.accent(.nutrition)).opacity(pick == nil ? 0 : 1)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).deskType(.body, pick == nil ? .regular : .semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if !f["brand"].str.isEmpty { Text(f["brand"].str).deskType(.note).foregroundStyle(t.sub).lineLimit(1) }
                    }
                    Spacer(minLength: 6)
                    if !open { Text(pick.map(said) ?? String(localized: "\(MacFmt.number(f["kcal"].double)) kcal per 100 g")).deskType(.note).foregroundStyle(t.sub).monospacedDigit().lineLimit(1).fixedSize() }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help(name)
                .accessibilityLabel(name).accessibilityValue(pick.map(said) ?? String(localized: "\(MacFmt.number(f["kcal"].double)) kcal per 100 g")).accessibilityAddTraits(pick == nil ? [] : .isSelected)
            if open, let mine { quantity(mine, name, .row, t) }
        }
        .padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 40)
        .background(pick != nil ? t.accent(.nutrition).opacity(t.dark ? 0.22 : 0.12) : i == at && focus == .search ? t.ink.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }
    /// Quantità e unità. I grammi si vedono sempre.
    private func quantity(_ id: Int, _ name: String, _ spot: Spot, _ t: CraftTheme) -> some View {
        let units = core.get("nutrition.foods.units", ["id": id]).array, p = picks.first { $0.id == id }
        return HStack(spacing: 6) {
            TextField("", text: Binding(get: { p?.text ?? "" }, set: { v in set(id) { $0.text = String(v.filter { $0.isNumber || $0 == "," || $0 == "." }.prefix(8)) } })).textFieldStyle(DeskFieldStyle()).frame(width: 70).multilineTextAlignment(.trailing)
                .focused($focus, equals: spot).onSubmit(next).accessibilityLabel(String(localized: "Quantità, \(name)"))
            if units.count > 1 {
                DeskPick { Picker("Unità", selection: Binding(get: { p?.unit ?? "g" }, set: { u in
                    guard let x = units.first(where: { $0["unit"].str == u }) else { return }
                    // Cambiando unità resta la stessa quantità di cibo.
                    set(id) { let g = $0.grams; $0.unit = u; $0.per = x["grams"].double ?? 1; $0.amount = (g / $0.per * 100).rounded() / 100 }
                })) { ForEach(units, id: \.self) { Text(L10n.s($0["label"].str)).tag($0["unit"].str) } } }.accessibilityLabel(String(localized: "Unità, \(name)"))
                if p?.unit != "g" { Text("\(MacFmt.number(p?.grams)) g").deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize() }
            } else { Text("g").deskType(.note).foregroundStyle(t.sub) }
        }
    }
    private func said(_ p: FoodPick) -> String { p.unit == "g" ? "\(MacFmt.number(p.grams)) g" : "\(FoodPick.written(p.amount ?? 0)) \(L10n.s(p.unit)) · \(MacFmt.number(p.grams)) g" }

    // MARK: i scelti e il totale

    private func chosen(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(picks.count == 1 ? L10n.s("1 alimento scelto") : String(localized: "\(picks.count) alimenti scelti")).deskType(.note, .semibold).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(picks) { p in
                        HStack(spacing: 8) {
                            Text(L10n.s(p.name)).deskType(.body).lineLimit(1).help(L10n.s(p.name))
                            Spacer(minLength: 6)
                            if active == p.id { Text(said(p)).deskType(.body).foregroundStyle(t.sub).monospacedDigit() } else { quantity(p.id, L10n.s(p.name), .chosen(p.id), t) }
                            Button { drop(p.id) } label: { Image(systemName: "xmark") }.buttonStyle(.deskIcon).help(L10n.s("Togli")).accessibilityLabel("Togli \(L10n.s(p.name))")
                        }.frame(minHeight: 38)
                    }
                }
            }.frame(height: min(CGFloat(picks.count), 4) * 40)
        }
    }
    @ViewBuilder private func foot(_ t: CraftTheme) -> some View {
        let sum = date.flatMap { d in ready ? core.get("nutrition.diary.preview", ["date": d, "items": picks.map { ["food_id": $0.id, "grams": $0.grams] as [String: Any] }])["added"] : nil } ?? J(nil)
        DeskStack(minimum: 250, gap: 10) {
            VStack(alignment: .leading, spacing: 1) {
                if !sum.isNull {
                    Text("\(MacFmt.number(sum["kcal"].double)) kcal").deskType(.head, .semibold).monospacedDigit()
                    Text("Proteine \(MacFmt.number(sum["protein"].double)) g · Carboidrati \(MacFmt.number(sum["carbs"].double)) g · Grassi \(MacFmt.number(sum["fat"].double)) g").deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                } else if !picks.isEmpty, !ready { Text("Scrivi una quantità maggiore di zero.").deskType(.note, .medium).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
            Button(action: add) { Text(button).lineLimit(1) }.buttonStyle(.deskPrimary).keyboardShortcut(.return, modifiers: .command).disabled(!ready).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private var button: String {
        if single { return L10n.s("Sostituisci") }
        if target.isEmpty { return picks.count < 2 ? L10n.s("Aggiungi 1 alimento") : String(localized: "Aggiungi \(picks.count) alimenti") }
        return picks.isEmpty ? L10n.s("Aggiungi") : picks.count == 1 ? String(localized: "Aggiungi 1 alimento a \(target)") : String(localized: "Aggiungi \(picks.count) alimenti a \(target)")
    }

    // MARK: azioni

    private func set(_ id: Int, _ edit: (inout FoodPick) -> Void) { if let i = picks.firstIndex(where: { $0.id == id }) { edit(&picks[i]) } }
    private func drop(_ id: Int) { picks.removeAll { $0.id == id }; if active == id { active = nil }; back() }
    /// Un clic sceglie, un altro toglie. Con Invio dalla ricerca (`keep`) un alimento già scelto riapre la sua quantità.
    private func choose(_ row: J, keep: Bool) {
        if let id = row["id"].int, picks.contains(where: { $0.id == id }) {
            if keep { active = id; focus = .row } else { drop(id) }
            return
        }
        // Un alimento del catalogo, quando lo si sceglie, diventa un alimento proprio: come sull'iPhone.
        guard let f = core.ownFood(row), let id = f["id"].int else { return }
        let start = row["last_g"].double.flatMap { $0 > 0 ? $0 : nil } ?? row["default_g"].double ?? row["portion_g"].double.flatMap { $0 > 0 ? $0 : nil } ?? 100
        if single { picks = [] }
        picks.append(FoodPick(id: id, name: f["name"].str, text: FoodPick.written(start))); active = id
        // La riga con il campo nasce adesso: il fuoco le arriva un giro dopo.
        Task { try? await Task.sleep(nanoseconds: 60_000_000); focus = .row; selectAll() }
    }
    /// Invio nella quantità: si torna a cercare, con il testo di prima già selezionato.
    private func next() { guard let id = active ?? picks.last?.id, picks.first(where: { $0.id == id })?.ready == true || active == nil else { return }; if single { add() } else { back() } }
    private func back() { active = nil; focus = .search; Task { try? await Task.sleep(nanoseconds: 60_000_000); selectAll() } }
#if os(macOS)
    private func selectAll() { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
#else
    private func selectAll() { UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) }
#endif
    private func add() { guard ready else { return }; if onAdd(picks) { picks = []; active = nil } }
}

/// «Annulla» in cima a un riquadro aperto: se c'è qualcosa di non salvato lo chiede, come Esc.
struct DeskLeaveButton: View {
    let close: () -> Void
    @Environment(\.deskPanelToken) private var token
    var body: some View { Button("Annulla") { if let token { DeskUnfold.shared.back(token) } else { close() } }.deskCancel() }
}
