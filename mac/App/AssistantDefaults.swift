#if os(macOS)
import SwiftUI

/// Impostazioni › La tua IA › Per le nuove chat: programma, modello e impegno. Restano su questo Mac.
struct AssistantDefaults: View {
    @ObservedObject private var ai = Assistant.shared
    @Environment(\.colorScheme) private var scheme
    @State private var sections = AssistantPage.allCases.contains { AssistantModels.own($0) != nil }
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }
    private var pages: [AssistantPage] { AssistantPage.allCases.filter { $0.area.isAvailable } }

    @ViewBuilder var body: some View {
        MacCard(title: "Per le nuove chat") {
            row(nil)
            DisclosureGroup(isExpanded: $sections) {
                VStack(alignment: .leading, spacing: 10) { ForEach(pages, id: \.self) { row($0) } }.padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text("Un modello diverso per sezione").todayFont(15, .semibold) }
            Text("Se cambi modello dentro una chat, vale solo per quella.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }.task { await ai.look(); await ai.reread() }
        if !ai.choices.isEmpty { opinions }
    }

    /// Chi dà un parere, se lo si chiede nella chat.
    private var opinions: some View {
        let on = Assistant.preferredAdvisers
        return MacCard(title: "Pareri di altri modelli") {
            HStack(spacing: 14) {
                Text("Di solito a").todayFont(15).frame(width: 130, alignment: .leading)
                Menu {
                    AssistantAdviserRows(options: ai.choices, on: on) { p, add in var l = on.filter { !$0.same(p) }; if add { l.append(p) }; Assistant.preferredAdvisers = l }
                } label: { label(on.isEmpty ? L10n.s("L’altro programma") : on.map(\.label).joined(separator: ", ")) }.accessibilityLabel("A chi chiedere un parere")
                Spacer(minLength: 0)
            }.menuStyle(.button).buttonStyle(.desk).menuIndicator(.hidden)
            Toggle("Scrivi sempre la risposta finale", isOn: Binding(get: { Assistant.finalAlways }, set: { Assistant.finalAlways = $0 })).toggleStyle(DeskCheck()).todayFont(15)
            Text("Nella chat scegli «Chiedi un parere anche a…». Ogni modello risponde per conto suo; poi chi risponde in quella chat li legge e scrive la risposta finale. Con un parere partono 3 richieste, con due 4, con tre 5.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ page: AssistantPage?) -> some View {
        let own = page.flatMap(AssistantModels.own), p = own ?? AssistantModels.remembered(ai.kind ?? .claude), m = AssistantModels.list(p.kind).first { $0.id == p.model }
        let name = page.map { L10n.s($0.area.title) } ?? L10n.s("Tutte le sezioni"), same = page != nil && own == nil
        func set(_ x: AssistantPick?) { if let page { ai.prefer(x, only: page) } else if let x { ai.prefer(x) } }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 14) {
                Text(verbatim: name).todayFont(15).frame(width: 130, alignment: .leading)
                Menu {
                    if page != nil { Toggle("Uguale per tutte", isOn: Binding(get: { own == nil }, set: { _ in set(nil) })); Divider() }
                    AssistantModelMenu(ai: ai, now: same ? nil : p) { set($0) }
                } label: { label(same ? L10n.s("Uguale per tutte") : p.label) }.accessibilityLabel(String(localized: "Modello, \(name)")).accessibilityValue(Text(verbatim: same ? L10n.s("Uguale per tutte") : p.label))
                if !same, let m, !m.efforts.isEmpty {
                    Menu { AssistantEffortRows(model: m, now: p.effort) { var x = p; x.effort = $0; set(x) } } label: { label(String(localized: "Impegno: \(p.effort.map(AssistantModels.effortName)?.lowercased() ?? L10n.s("predefinito"))")) }.accessibilityLabel(String(localized: "Impegno, \(name)"))
                }
                Spacer(minLength: 0)
            }.menuStyle(.button).buttonStyle(.desk).menuIndicator(.hidden)
            if !same, p.kind == .claude, let m, AssistantModels.isShort(m) { Text("Sempre l’ultima versione.").todayFont(14).foregroundStyle(t.sub).padding(.leading, page == nil ? 0 : 144) }
        }
    }
    private func label(_ s: String) -> some View { HStack(spacing: 5) { Text(verbatim: s).lineLimit(1); CraftIcon(name: "down", size: 11).accessibilityHidden(true) } }
}
#endif
