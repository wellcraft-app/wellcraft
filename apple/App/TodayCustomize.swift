import SwiftUI

// Personalizzazione dei moduli di Oggi: mostra/nascondi e ordine, salvati dal nucleo (`today.modules.*`).

struct TodayCustomize: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    static let names: [String: (title: String, detail: String)] = [
        "summaries": ("Riepiloghi delle aree", "Quanto hai fatto di ciò che era previsto"),
        "day": ("La giornata", CraftStore.noHealth ? L10n.s("Pasti e sedute di oggi") : L10n.s("Pasti, sedute, visite e scadenze di oggi")),
        "next_session": ("Prossima seduta", "Seduta successiva della sequenza della scheda"),
        "measurements": ("Peso", "Ultima misura e variazione"),
        "deadlines": ("Scadenze", "Quelle passate e quelle in arrivo"),
        "mind": ("Diario", TodayMindCard.about),
        "checklist": ("Checklist di oggi", "Poche voci da spuntare a mano"),
    ]

    private var modules: [J] { core.get("today.modules.get").array.filter { !(CraftStore.noHealth && $0["module"].str == "deadlines") } }

    @State private var confirmReset = false

    var body: some View {
        CraftPage(title: "Personalizza Oggi") {
            Text("Scegli cosa mostrare e in che ordine. Si salva da solo.").todayFont(15).foregroundStyle(t.sub)
            CraftCard(inset: 6) {
                VStack(spacing: 0) {
                    let list = modules
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        row(m, index: i, count: list.count, list: list)
                    }
                }
            }
            Button { confirmReset = true } label: {
                Text("Ripristina l'ordine di partenza").todayFont(15, .medium).foregroundStyle(t.sub)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle())
        }
        .confirmationDialog("Ripristinare l'ordine di partenza?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Ripristina", role: .destructive) { core.perform("today.modules.reset") }
            Button("Annulla", role: .cancel) {}
        } message: { Text("Ordine e moduli visibili tornano quelli iniziali.") }
    }

    private func row(_ m: J, index: Int, count: Int, list: [J]) -> some View {
        let key = m["module"].str
        let info = Self.names[key] ?? (key, "")
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s(info.title)).todayFont(15, .medium)
                Text(L10n.s(info.detail)).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            mover("chevron.up", String(localized: "Sposta su \(info.title)"), enabled: index > 0) { move(list, index, -1) }
            mover("chevron.down", String(localized: "Sposta giù \(info.title)"), enabled: index < count - 1) { move(list, index, 1) }
            Toggle(L10n.s(info.title), isOn: Binding(get: { m["visible"].bool }, set: { save(list, key, visible: $0) }))
                .labelsHidden().tint(t.action).frame(minWidth: 44, minHeight: 44)
        }.padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 44).overlay(alignment: .top) { if index > 0 { t.rule.frame(height: 1) } }
    }

    private func mover(_ icon: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).todayFont(13, .semibold).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).disabled(!enabled).opacity(enabled ? 1 : 0.3).accessibilityLabel(L10n.s(label))
    }

    private func move(_ list: [J], _ index: Int, _ delta: Int) {
        var order = list.map { (module: $0["module"].str, visible: $0["visible"].bool) }
        order.swapAt(index, index + delta)
        write(order)
    }
    private func save(_ list: [J], _ key: String, visible: Bool) {
        write(list.map { ($0["module"].str, $0["module"].str == key ? visible : $0["visible"].bool) })
    }
    private func write(_ order: [(module: String, visible: Bool)]) {
        core.perform("today.modules.set", ["modules": order.map { ["module": $0.module, "visible": $0.visible] }])
    }
}
