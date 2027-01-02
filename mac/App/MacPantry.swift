#if os(macOS)
import SwiftUI

// Credenza e Spesa sul Mac: le stesse funzioni e gli stessi comandi del telefono (NutritionPantry, NutritionShopping).

// MARK: - Credenza

struct MacPantryView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var place = ""
    @State private var query = ""
    @State private var selection: Int?
    @State private var adding = false

    var body: some View {
        let all = core.get("pantry.list", ["date": core.today]), every = all["items"].array
        let q = query.trimmingCharacters(in: .whitespaces)
        let rows = every.filter { (place.isEmpty || $0["place"].str == place) && (q.isEmpty || L10n.s($0["name"].str).localizedCaseInsensitiveContains(q)) }
        let picked = every.first { it in it["ids"].array.contains { $0.int == selection } }
        DeskSplit {
            VStack(alignment: .leading, spacing: 0) {
                DeskSegment(selection: $place, options: [("", "Tutto")] + pantryPlaces.map { ($0, $0) }).padding(12)
                List(selection: $selection) {
                    ForEach(rows, id: \.id) { it in row(it, on: picked?.id == it.id).tag(it["id"].int ?? 0) }
                }
                .deskList()
                .overlay { if rows.isEmpty { empty(all, every) } }
            }.deskSide(300, 360, 440)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    NutPantryOffer(date: core.today, main: false)
                    if let picked { MacPantryItem(it: picked) { selection = nil }.id(picked.id) }
                    else { MacEmptyState(icon: "refrigerator", title: "Scegli un alimento", text: "Quantità, luogo e scadenza compaiono qui.") }
                }.padding(16)
            }
            .deskBelow(isPresented: $adding, title: "Aggiungi alla credenza", instead: true) { MacPantryAdd { adding = false } }
            .frame(minWidth: 420)
        }
        .background(MacStyle.window)
        .deskBar(search: $query, prompt: "Cerca nella credenza") {
            Button { adding = true } label: { Label("Aggiungi alla credenza", systemImage: "plus") }.help(L10n.s("Scrivi cosa hai comprato o cosa c'è in casa"))
            NutMore()
        }
    }
    private func empty(_ all: J, _ every: [J]) -> some View {
        Group {
            if all.isNull { MacEmptyState(icon: "exclamationmark.triangle", title: "Non riesco a leggere i dati", text: "Riprova fra poco.") }
            else if every.isEmpty { MacEmptyState(icon: "refrigerator", title: "Qui tieni ciò che hai in casa", text: "Aggiungi cosa c'è nel frigo, nel freezer e in dispensa. Quando registri un pasto puoi scalare ciò che hai usato.") }
            else { MacEmptyState(icon: "refrigerator", title: "Niente qui", text: "Cambia la ricerca o il luogo.") }
        }
    }
    private func row(_ it: J, on: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.s(it["name"].str)).deskType(.body).lineLimit(1)
                Text([L10n.s(it["place"].str), pantryDaysLeft(it["days_left"].int)].compactMap { $0 }.joined(separator: " · ")).deskType(.note).foregroundStyle(DeskSub()).lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(pantryQuantity(it["qty"].double ?? 0, it["unit"].str)).deskType(.body).foregroundStyle(DeskSub()).monospacedDigit()
        }.padding(.vertical, 2).deskSelected(on)
    }
}

/// Un alimento: quanto ne resta, dove sta, quando scade.
private struct MacPantryItem: View {
    let it: J
    let gone: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var message: String?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), unit = it["unit"].str, qty = it["qty"].double ?? 0, step = pantryStep(unit, qty), id = it["id"].int ?? 0
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.s(it["name"].str)).deskType(.big, .semibold)
            MacCard(title: "Quanto ne hai", icon: "scalemass", area: .nutrition) {
                HStack(spacing: 10) {
                    Button { change(["delta": -min(step, qty)]) } label: { Image(systemName: "minus") }.buttonStyle(.deskIcon).disabled(qty <= 0).help(L10n.s("Ne ho meno")).accessibilityLabel("Ne ho meno")
                    TextField("Quantità", text: $text).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).frame(width: 90).onSubmit(write).accessibilityLabel("Quantità")
                    Text(verbatim: unit).foregroundStyle(t.sub)
                    Button { change(["delta": step]) } label: { Image(systemName: "plus") }.buttonStyle(.deskIcon).help(L10n.s("Ne ho di più")).accessibilityLabel("Ne ho di più")
                    if text != Fmt.typed(qty, digits: 1) { Button("Salva", action: write) }
                    Spacer(minLength: 0)
                }
                if let message { Text(L10n.s(message)).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            }
            MacCard(title: "Luogo e scadenza", icon: "refrigerator", area: .nutrition) {
                HStack {
                    Text("Dove sta"); Spacer()
                    DeskPick { Picker("Dove sta", selection: Binding(get: { it["place"].str }, set: { p in core.perform("pantry.set", ["id": id, "place": p]) })) { ForEach(pantryPlaces, id: \.self) { Text(L10n.s($0)) } } }
                }
                HStack(spacing: 10) {
                    Toggle(isOn: Binding(get: { !it["expires"].str.isEmpty }, set: { core.perform("pantry.set", ["id": id, "expires": $0 ? MacFmt.shift(core.today, days: 7) : ""]) })) { Text("Data di scadenza") }.toggleStyle(DeskCheck())
                    Spacer()
                    if !it["expires"].str.isEmpty {
                        if let left = pantryDaysLeft(it["days_left"].int) { Text(left).deskType(.note).foregroundStyle(t.sub) }
                        DatePicker("Data di scadenza", selection: Binding(
                            get: { CoreStore.dayFormatter.date(from: it["expires"].str) ?? Date() },
                            set: { core.perform("pantry.set", ["id": id, "expires": CoreStore.dayFormatter.string(from: $0)]) }), displayedComponents: .date).labelsHidden().environment(\.locale, L10n.locale)
                    }
                }
            }
            HStack {
                Button("È finito") { if PantryActions.finished(core, it) { gone() } }.help(L10n.s("Resta nell'elenco dei finiti, non in credenza"))
                Button("Elimina", role: .destructive) { if PantryActions.remove(core, it) { gone() } }.help(L10n.s("Toglie anche lo storico di questo alimento"))
            }
        }
        .onAppear { text = Fmt.typed(qty, digits: 1) }
        .onChange(of: qty) { _, v in text = Fmt.typed(v, digits: 1) }
    }
    private func change(_ a: [String: Any]) {
        do { try core.run("pantry.adjust", a.merging(["id": it["id"].int ?? 0]) { x, _ in x }); message = nil }
        catch let e as CoreFailure { message = e.message } catch {}
    }
    private func write() {
        guard let v = Fmt.read(text, was: it["qty"].double, digits: 1), v >= 0 else { message = "Scrivi un numero, anche zero."; return }
        change(["set": v])
    }
}

/// Una riga per alimento, anche incollate: sotto si vede che cosa si è capito, prima di scriverlo.
private struct MacPantryAdd: View {
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var text = ""
    @State private var place = ""
    @State private var message: String?
    @FocusState private var typing: Bool

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), typed = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let parsed = typed ? core.get("pantry.parse", args(nil))["items"].array : []
        let whole = !parsed.isEmpty && parsed.allSatisfy { p in p["issues"].array.allSatisfy { !($0.str.contains("manca") || $0.str.contains("non valida")) } }
        VStack(alignment: .leading, spacing: 12) {
            Text("Aggiungi alla credenza").deskType(.big, .semibold)
            Text("Una riga per alimento. Puoi incollare più righe insieme.").deskType(.note).foregroundStyle(t.sub)
            TextEditor(text: $text).focused($typing).deskType(.body).scrollContentBackground(.hidden).frame(height: 120).padding(8)
                .background(t.ink.opacity(t.dark ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 12)).accessibilityLabel("Alimenti da aggiungere")
            HStack {
                Text("Dove va")
                DeskSegment(selection: $place, options: [("", "Come capisco")] + pantryPlaces.map { ($0, $0) })
            }
            if !typed { Text("«500 g riso», «6 uova», «latte 1,5 l», «yogurt 4 scade 18/12». Una riga «Frigo:», «Freezer:» o «Dispensa:» cambia il luogo delle righe che seguono.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            else if parsed.isEmpty { Text("Non trovo nessun alimento nel testo.").deskType(.note).foregroundStyle(t.sub) }
            else {
                Text("Ho capito").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                ForEach(Array(parsed.enumerated()), id: \.offset) { _, p in understood(p, t) }
            }
            if let message { Text(L10n.s(message)).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                DeskLeaveButton(close: close)
                Button(parsed.count == 1 ? L10n.s("Aggiungi 1 alimento") : String(localized: "Aggiungi \(parsed.count) alimenti"), action: save).buttonStyle(.deskPrimary).disabled(!whole)
            }
        }.deskDraft(text).deskSheet(width: 520, pad: 24)
        .onAppear { typing = true }
    }
    private func understood(_ p: J, _ t: CraftTheme) -> some View {
        let name = p["name"].str.isEmpty ? p["raw"].str : p["name"].str
        let place = L10n.s(p["place"].str) + (p["place_guessed"].bool ? L10n.s(" (scelto da me)") : "")
        let expires = p["expires"].str.isEmpty ? nil : String(localized: "scade \(Fmt.date(p["expires"].str, .short))")
        let detail = ([place, expires].compactMap { $0 } + p["issues"].array.map { L10n.s($0.str) }).joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(name)).deskType(.body)
                    Text(detail).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Text(pantryQuantity(p["qty"].double ?? 0, p["unit"].str)).deskType(.body).foregroundStyle(t.sub).monospacedDigit()
            }
            DeskLine()
        }
    }
    private func args(_ preview: Bool?) -> [String: Any] {
        var a: [String: Any] = ["text": text, "date": core.today]
        if !place.isEmpty { a["place"] = place }
        if let preview { a["preview"] = preview }
        return a
    }
    private func save() {
        do { try core.run("pantry.add_text", args(false)); close() }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco ad aggiungere." }
    }
}

// MARK: - Spesa

struct MacShoppingView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var days = 7
    @State private var name = ""
    @State private var quantity = ""
    /// Che cosa andrebbe in credenza e dove: si scrive solo dopo la conferma.
    @State private var transfer: Transfer?
    @State private var message: String?
    private struct Transfer: Identifiable { let id = UUID(); let r: J }
    private var to: String { MacFmt.shift(core.today, days: days - 1) }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let data = core.get("pantry.shopping", ["from": core.today, "to": to]), items = data["items"].array
        let groups = Dictionary(grouping: items, by: { $0["department"].str })
        let chosen = Dictionary(data["recipes"].array.map { ($0["id"].int ?? 0, $0["servings"].double ?? 0) }, uniquingKeysWith: { a, _ in a })
        let recipes = core.get("nutrition.recipes.list").array, bought = items.filter { $0["checked"].bool }.count
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                DeskSegment(selection: $days, options: [(3, "3 giorni"), (7, "7 giorni"), (14, "14 giorni")])
                Text("dal \(MacFmt.date(core.today)) al \(MacFmt.date(to))").deskType(.note).foregroundStyle(t.sub)
                Spacer()
                TextField("Aggiungi a mano", text: $name).accessibilityLabel("Aggiungi a mano").textFieldStyle(DeskFieldStyle()).frame(width: 190).onSubmit(add)
                TextField("Quantità", text: $quantity).accessibilityLabel("Quantità").textFieldStyle(DeskFieldStyle()).frame(width: 90).onSubmit(add)
                Button("Aggiungi", action: add).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(12)
            .deskBelow(item: $transfer, title: "Metti in credenza") { p in moving(p.r, t) }
            if let message { Text(L10n.s(message)).deskType(.note).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8) }
            if items.isEmpty && recipes.isEmpty {
                MacEmptyState(icon: "cart", title: "Niente da comprare", text: "La lista nasce dai pasti previsti e dalle ricette scelte nel periodo.")
            } else {
                MacGrid(minimum: 320) {
                    ForEach(groups.keys.sorted(), id: \.self) { dep in
                        MacCard(title: L10n.kind(dep), icon: "cart", area: .nutrition) { ForEach(groups[dep] ?? [], id: \.id) { row($0, t) } }
                    }
                    if !recipes.isEmpty {
                        MacCard(title: "Ricette da cucinare", icon: "book.pages", area: .nutrition) { ForEach(recipes, id: \.id) { r in recipe(r, chosen[r["id"].int ?? 0] ?? 0, t) } }
                    }
                }
            }
        }.background(MacStyle.window)
        .deskBar {
            if bought > 0 { Button { propose() } label: { Label(String(localized: "Metti in credenza (\(bought))"), systemImage: "refrigerator") }.help(L10n.s("Metti in credenza ciò che hai preso")) }
            NutMore()
        }
    }
    private func row(_ it: J, _ t: CraftTheme) -> some View {
        let sources = it["sources"].array.map { NutShoppingScreen.sourceLabel($0.str) }.joined(separator: " · ")
        let have = it["in_pantry"].array.map { "\(Fmt.n($0["qty"].double, digits: 0)) \($0["unit"].str) (\(L10n.s($0["place"].str).lowercased()))" }.joined(separator: ", ")
        return HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: Binding(get: { it["checked"].bool }, set: { core.perform("nutrition.shopping.check", ["name": it["name"].str, "checked": $0]) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(it["name"].str)).deskType(.body).strikethrough(it["checked"].bool)
                    if !sources.isEmpty { Text(verbatim: sources).deskType(.note).foregroundStyle(t.sub) }
                    if !have.isEmpty { Text(verbatim: L10n.s("In credenza: ") + have).deskType(.note).foregroundStyle(t.sub) }
                }
            }.toggleStyle(DeskCheck())
            Spacer()
            Text(L10n.s(it["manual"].bool ? it["quantity"].str : "\(MacFmt.number(it["grams"].double)) g")).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
            if it["manual"].bool { Button { UndoCenter.shared.remove(core, "nutrition.shopping.remove", ["name": it["name"].str], name: L10n.s(it["name"].str)) } label: { Image(systemName: "minus.circle") }.buttonStyle(.deskIcon).accessibilityLabel("Togli \(L10n.s(it["name"].str))") }
        }
    }
    private func recipe(_ r: J, _ n: Double, _ t: CraftTheme) -> some View {
        let id = r["id"].int ?? 0, name = L10n.s(r["name"].str)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).deskType(.body)
                Text(n == 0 ? L10n.s("Non in lista") : n == 1 ? L10n.s("1 porzione") : String(localized: "\(Fmt.n(n, digits: 0)) porzioni")).deskType(.note).foregroundStyle(t.sub).monospacedDigit()
            }
            Spacer(minLength: 4)
            Button { core.perform("nutrition.shopping.set_recipe", ["id": id, "servings": max(0, n - 1)]) } label: { Image(systemName: "minus") }.buttonStyle(.deskIcon).disabled(n <= 0).accessibilityLabel(String(localized: "Meno porzioni di \(name)"))
            Button { core.perform("nutrition.shopping.set_recipe", ["id": id, "servings": min(100, n + 1)]) } label: { Image(systemName: "plus") }.buttonStyle(.deskIcon).accessibilityLabel(String(localized: "Più porzioni di \(name)"))
        }
    }
    private func moving(_ p: J, _ t: CraftTheme) -> some View {
        let items = p["items"].array.filter { $0["included"].bool }, skipped = p["items"].array.filter { !$0["included"].bool }.map { L10n.s($0["name"].str) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(L10n.s(items.isEmpty ? "Niente di nuovo da mettere" : "Mettere in credenza?")).deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack { Text(L10n.s(it["name"].str)); Spacer(); Text(verbatim: "\(pantryQuantity(it["qty"].double ?? 0, it["unit"].str)) · \(L10n.s(it["place"].str))").deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
            }
            if !skipped.isEmpty { Text(verbatim: L10n.s("Già passate di recente: ") + skipped.joined(separator: ", ") + ".").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
            if !items.isEmpty { Text("Il luogo lo scelgo io; lo cambi poi dalla credenza.").deskType(.note).foregroundStyle(t.sub) }
            HStack {
                Spacer()
                DeskLeaveButton { transfer = nil }
                if !items.isEmpty { Button("Metti in credenza") { confirm(p, items) }.buttonStyle(.deskPrimary) }
            }
        }.deskSheet(width: 420, pad: 16, inside: 640)
    }
    private func add() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if core.perform("nutrition.shopping.add", ["name": name, "quantity": quantity]) != nil { name = ""; quantity = "" }
    }
    private func propose() {
        do { transfer = Transfer(r: try core.run("pantry.from_shopping", ["date": core.today, "to": to, "preview": true])); message = nil }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a preparare l'elenco." }
    }
    private func confirm(_ p: J, _ items: [J]) {
        do {
            try core.run("pantry.from_shopping", ["date": core.today, "to": p["to"].string ?? to, "names": items.map { $0["name"].str }, "preview": false])
            transfer = nil; message = nil
            DispatchQueue.main.async { nav.show(.nutPantry) }
        } catch let e as CoreFailure { transfer = nil; message = e.message } catch { transfer = nil; message = "Non riesco a mettere in credenza." }
    }
}
#endif
