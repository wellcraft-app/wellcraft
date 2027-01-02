import SwiftUI

// Lista della spesa: da dove arriva ogni voce, cosa c'è già in credenza e il passaggio di ciò che si è comprato.
// Comandi: pantry.shopping (come nutrition.shopping.list, con `sources` e `in_pantry`), shopping.check/add/remove/set_recipe,
// pantry.from_shopping.

struct NutShoppingScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var span = 1
    @State private var newName = ""
    @State private var newQuantity = ""
    @State private var transfer: J?
    @State private var message: String?
    @AppStorage("nut.guide.spesa") private var hideHint = false

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let days = [3, 7, 14][span]
        let data = core.nutGet("pantry.shopping", ["from": core.today, "to": NutFormat.shift(core.today, days: days - 1)])
        let list = data["items"].array
        let chosen = Dictionary(data["recipes"].array.map { ($0["id"].int ?? 0, $0["servings"].double ?? 0) }, uniquingKeysWith: { a, _ in a })
        let recipes = core.nutGet("nutrition.recipes.list").array
        let departments = list.map { $0["department"].str }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let bought = list.filter { $0["checked"].bool }
        NutScreen(title: "Spesa") {
            if !hideHint { hint(t) }
            NutChips(items: ["3 giorni", "7 giorni", "14 giorni"], selection: $span)
            NutCard {
                HStack(spacing: 8) {
                    TextField("Aggiungi a mano", text: $newName).textFieldStyle(.plain).nutFont(15).onSubmit(add).frame(minHeight: 44)
                    TextField("quanto", text: $newQuantity).textFieldStyle(.plain).nutFont(15).onSubmit(add).frame(width: 84).frame(minHeight: 44)
                    stepButton("+", "Aggiungi alla lista", t, action: add)
                }.frame(minHeight: 50)
            }
            if let transfer { transferCard(transfer, t) }
            if let message { NutWarn(text: message) }
            if list.isEmpty {
                NutCard(pad: true) { NutEmpty(icon: "list", title: "Niente da comprare", text: "La lista si riempie con i pasti previsti, il piano alimentare, le ricette scelte e ciò che scrivi.") }
            }
            ForEach(departments, id: \.self) { department in
                let group = list.filter { $0["department"].str == department }
                NutLabel(L10n.kind(department))
                NutCard {
                    VStack(spacing: 0) {
                        // Dentro il reparto le cose già prese vanno in fondo.
                        ForEach(Array((group.filter { !$0["checked"].bool } + group.filter { $0["checked"].bool }).enumerated()), id: \.element) { i, it in
                            row(it, t: t).nutTopRule(i > 0)
                        }
                    }
                }
            }
            if !recipes.isEmpty {
                NutLabel("Ricette da cucinare")
                NutCard {
                    VStack(spacing: 0) {
                        ForEach(Array(recipes.enumerated()), id: \.element.id) { i, r in
                            let id = r["id"].int ?? 0
                            let n = chosen[id] ?? 0
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(L10n.s(r["name"].str)).nutFont(15, .medium)
                                    Text(L10n.s(n == 0 ? L10n.s("Non in lista") : (n == 1 ? L10n.s("1 porzione") : String(localized: "\(Fmt.n(n, digits: 0)) porzioni")))).nutFont(13).foregroundStyle(t.sub)
                                }
                                Spacer(minLength: 4)
                                stepButton("−", String(localized: "Meno porzioni di \(L10n.s(r["name"].str))"), t) { core.perform("nutrition.shopping.set_recipe", ["id": id, "servings": max(0, n - 1)]) }
                                stepButton("+", String(localized: "Più porzioni di \(L10n.s(r["name"].str))"), t) { core.perform("nutrition.shopping.set_recipe", ["id": id, "servings": min(100, n + 1)]) }
                            }.frame(minHeight: 50).nutTopRule(i > 0)
                        }
                    }
                }
            }
            NutCard { NutRow(glyph: "pot", title: "Credenza", detail: "Ciò che hai in casa", chevron: true) { router.nutOpen("credenza") } }
        } dock: {
            if !bought.isEmpty && transfer == nil {
                NutDock(solid: true) {
                    NutButton(title: bought.count == 1 ? L10n.s("Metti in credenza ciò che hai preso (1)") : String(localized: "Metti in credenza ciò che hai preso (\(bought.count))")) { propose(days: days) }
                }
            }
        }
    }

    private func hint(_ t: CraftTheme) -> some View {
        NutCard(pad: true) {
            Text("Da dove arrivano le voci").nutFont(17, .semibold).tracking(-0.3)
            Text("Sotto ogni voce c'è scritto perché è in lista: un pasto previsto, il piano alimentare, una ricetta o qualcosa che hai scritto tu. Spunta ciò che compri, poi mettilo in credenza.")
                .nutFont(15).foregroundStyle(t.sub).padding(.top, 4)
            NutButton(title: "Ho capito", style: .text) { hideHint = true }
        }
    }

    /// Il nucleo scrive «Ricetta: nome»: in inglese si traducono la parola e, se è del catalogo, il nome.
    static func sourceLabel(_ it: String) -> String {
        let head = "Ricetta" + ": "
        return it.hasPrefix(head) ? String(localized: "Ricetta: \(L10n.s(String(it.dropFirst(head.count))))") : L10n.s(it)
    }

    private func row(_ it: J, t: CraftTheme) -> some View {
        let done = it["checked"].bool
        let sources = it["sources"].array.map(\.str)
        let have = it["in_pantry"].array
        return HStack(spacing: 4) {
            Button { core.perform("nutrition.shopping.check", ["name": it["name"].str, "checked": !done]) } label: {
                HStack(spacing: 11) {
                    NutCheck(on: done)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L10n.s(it["name"].str)).nutFont(15, .medium).strikethrough(done).foregroundStyle(done ? t.sub : t.ink)
                        if !sources.isEmpty { Text(sources.map(Self.sourceLabel).joined(separator: " · ")).nutFont(13).foregroundStyle(t.sub).multilineTextAlignment(.leading) }
                        if !have.isEmpty {
                            Text(L10n.s("In credenza: ") + have.map { "\(Fmt.n($0["qty"].double, digits: 0)) \($0["unit"].str == "pz" ? "pz" : $0["unit"].str) (\(L10n.s($0["place"].str).lowercased()))" }.joined(separator: ", "))
                                .nutFont(13).foregroundStyle(t.nutFood)
                        }
                    }
                    Spacer(minLength: 6)
                    Text(L10n.s(it["manual"].bool ? it["quantity"].str : NutFormat.g(it["grams"].double, digits: 0))).nutFont(13).foregroundStyle(t.sub)
                }.padding(.vertical, 4).frame(minHeight: 50).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityValue(L10n.s(done ? "preso" : L10n.s("da prendere")))
        }.rowSwipe(delete: it["manual"].bool ? { UndoCenter.shared.remove(core, "nutrition.shopping.remove", ["name": it["name"].str], name: L10n.s(it["name"].str)) } : nil)
    }

    /// Anteprima: cosa andrebbe in credenza e dove. Si scrive solo dopo il tocco su «Metti in credenza».
    private func propose(days: Int) {
        let args: [String: Any] = ["date": core.today, "to": NutFormat.shift(core.today, days: days - 1), "preview": true]
        do { transfer = try core.run("pantry.from_shopping", args); message = nil }
        catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a preparare l'elenco." }
    }

    private func transferCard(_ p: J, _ t: CraftTheme) -> some View {
        let items = p["items"].array.filter { $0["included"].bool }
        let skipped = p["items"].array.filter { !$0["included"].bool }
        return NutCard(pad: true) {
            Text(L10n.s(items.isEmpty ? L10n.s("Niente di nuovo da mettere") : L10n.s("Mettere in credenza?"))).nutFont(20, .semibold).tracking(-0.6)
            ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                HStack {
                    Text(L10n.s(it["name"].str)).nutFont(15)
                    Spacer(minLength: 6)
                    Text("\(Fmt.n(it["qty"].double, digits: 0)) \(it["unit"].str) · \(L10n.s(it["place"].str))").nutFont(13).foregroundStyle(t.sub)
                }.frame(minHeight: 40).nutTopRule(i > 0).padding(.top, i == 0 ? 6 : 0)
            }
            if !skipped.isEmpty { Text(L10n.s("Già passate di recente: ") + skipped.map { L10n.s($0["name"].str) }.joined(separator: ", ") + ".").nutFont(13).foregroundStyle(t.sub).padding(.top, 8) }
            if !items.isEmpty { Text("Il luogo lo scelgo io; lo cambi poi dalla credenza.").nutFont(13).foregroundStyle(t.sub).padding(.top, 4) }
            HStack(spacing: 8) {
                if !items.isEmpty { NutButton(title: "Metti in credenza") { confirm() } }
                NutButton(title: "Annulla", style: .ghost) { transfer = nil }
            }.padding(.top, 12)
        }
    }

    private func confirm() {
        guard let p = transfer else { return }
        let names = p["items"].array.filter { $0["included"].bool }.map { $0["name"].str }
        do {
            try core.run("pantry.from_shopping", ["date": core.today, "to": p["to"].str, "names": names, "preview": false])
            transfer = nil
            router.nutOpen("credenza")
        } catch let e as CoreFailure { message = e.message } catch { message = "Non riesco a mettere in credenza." }
    }

    private func add() {
        guard !newName.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if core.perform("nutrition.shopping.add", ["name": newName, "quantity": newQuantity]) != nil { newName = ""; newQuantity = "" }
    }

    private func stepButton(_ title: String, _ label: String, _ t: CraftTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.s(title)).nutFont(20).foregroundStyle(t.ink).frame(width: nutControl, height: nutControl).background(Circle().fill(t.background)).nutTap()
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label))
    }
}
