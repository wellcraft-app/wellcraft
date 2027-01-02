import SwiftUI

/// «Cerca online» nella ricerca degli alimenti, come sull'iPhone (`NutritionAdd.swift`): solo con un clic, mai mentre si scrive. Spenta
/// all'inizio: la prima volta si dice che cosa esce e si chiede. Il prodotto scelto lo controlla e lo salva il nucleo; se mancano valori
/// si completano dall'etichetta.
struct MacFoodOnline: View {
    /// Ciò che è scritto nella ricerca.
    let text: String
    let chosen: (J) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var state: Look = .idle
    @State private var draft: Draft?
    /// Cambia con il testo: la risposta a una ricerca di prima non conta più.
    @State private var round = 0

    private enum Look: Equatable { case idle, asking, loading, failed(String), hits(for: String, [J]) }
    private struct Draft: Identifiable { let id: String, values: J }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            switch state {
            case .idle: command
            case .asking:
                Text("Cercare online?").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                Text(L10n.s(NutOnline.warning)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Accendi e cerca") { NutOnline.turnOn(core); run() }.buttonStyle(.deskPrimary)
                    Button("Non ora") { state = .idle }.buttonStyle(.desk)
                }
            case .loading: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Cerco su Open Food Facts…").deskType(.note).foregroundStyle(t.sub) }.accessibilityElement(children: .combine)
            case .failed(let why):
                Text(L10n.s(why)).deskType(.note, .medium).fixedSize(horizontal: false, vertical: true)
                Button("Riprova") { run() }.buttonStyle(.desk)
            case .hits(let q, let list):
                Text("Da Open Food Facts").deskType(.note, .semibold).accessibilityAddTraits(.isHeader)
                if list.isEmpty { Text("Nessun prodotto trovato").deskType(.body); Text("Prova con meno parole, o crea l’alimento con i valori dell’etichetta.").deskType(.note).foregroundStyle(t.sub) } else {
                    ScrollView { LazyVStack(spacing: 2) { ForEach(Array(list.enumerated()), id: \.offset) { _, p in row(p, t) } }.padding(4) }
                        .frame(height: min(CGFloat(list.count), 4) * 46 + 8).background(t.surface, in: RoundedRectangle(cornerRadius: 14))
                    Text(L10n.s(NutOnline.attribution)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
                if q != text { command }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: text) { _, _ in round += 1; state = .idle }
        .deskBelow(item: $draft, title: "Nuovo alimento", instead: false) { d in
            MacFoodForm(draft: d.values) { id in
                draft = nil
                if let id { chosen(core.get("nutrition.foods.get", ["id": id])) }
            }
        }
    }

    @ViewBuilder private var command: some View {
        if !text.isEmpty { Button(String(localized: "Cerca «\(text)» online")) { if let f = NutOnline.known(text, core: core) { chosen(f) } else if NutOnline.isOn(core) { run() } else { state = .asking } }.buttonStyle(.desk) }
    }
    private func row(_ p: J, _ t: CraftTheme) -> some View {
        let name = NutOnline.title(p), more = [NutOnline.brand(p), p["nutriments"]["energy-kcal_100g"].double.map { String(localized: "\(MacFmt.number($0)) kcal per 100 g") } ?? L10n.s("valori da completare")].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { choose(p) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: name).deskType(.body).lineLimit(1)
                Text(verbatim: more).deskType(.note).foregroundStyle(t.sub).lineLimit(1)
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name).accessibilityLabel(name).accessibilityValue(more)
    }

    private func run() {
        // «Riprova» dopo aver spento la ricerca online: si chiede di nuovo.
        guard NutOnline.isOn(core) else { state = .asking; return }
        let q = text, now = round
        state = .loading
        Task {
            let end: Look
            do { end = .hits(for: q, try await NutOnline.search(q)) }
            catch let e as NutOnline.Failure { end = .failed(e.message) }
            catch { end = .failed(NutOnline.Failure.offline.message) }
            if now == round { state = end }
        }
    }
    private func choose(_ p: J) {
        guard let r = NutOnline.store(p, code: p["code"].str, core: core) else { return }
        switch r["status"].str {
        case "saved", "known": chosen(r["food"])
        case "incomplete": draft = Draft(id: p["code"].str, values: r["draft"])
        default: break
        }
    }
}
