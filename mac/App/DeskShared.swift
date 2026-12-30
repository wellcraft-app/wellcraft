import SwiftUI

// La stessa disposizione dei riquadri su tutti i dispositivi collegati. Viaggia dentro la sincronizzazione cifrata, una pagina
// per volta, come impostazione «layout.<pagina>»: ordine, nascosti, aggiunti e formato. Mai il contenuto di un riquadro.

/// Tiene insieme le disposizioni di questo dispositivo e quelle condivise. L'archivio e le preferenze arrivano da fuori: le prove ne usano di finti.
@MainActor final class DeskShared: ObservableObject {
    static let shared = DeskShared(boards: .shared)
    static let key = "desk.shared"

    /// Le pagine con due disposizioni diverse: la scelta è una sola, per tutte.
    @Published private(set) var asking: Set<String> = []
    @Published private(set) var on: Bool

    private let boards: DeskBoards
    var linked: () -> Bool = { SyncModel.shared.isLinked }
    var ready: () -> Bool = { SyncModel.shared.exchanged > 0 }
    var fetch: (String) -> String? = { CoreStore.shared.get("settings.get", ["key": "layout.\($0)"])["value"].string }
    var store: (String, String) -> Bool = { CoreStore.shared.perform("settings.set", ["key": "layout.\($0)", "value": $1]) != nil }
    private var pending: Task<Void, Never>?

    init(boards: DeskBoards) {
        self.boards = boards
        on = boards.text(Self.key) != "no"
    }

    private func base(_ page: String) -> DeskSharedLayout? { DeskSharedLayout.read(boards.text("desk.shared.\(page)")) }
    private func keep(_ page: String, _ s: DeskSharedLayout?) { boards.set("desk.shared.\(page)", s?.text) }
    private var rejoined: Bool { get { boards.text("desk.shared.again") != nil } set { boards.set("desk.shared.again", newValue ? "sì" : nil) } }

    /// Le pagine che questa app mostra. Quella di Salute, dove Salute non c'è, non si legge e non si nomina.
    static var pages: [String] {
        (["today", "training", "nutrition", "health", "mind", "impostazioni"] + TrainArea.allCases.map { MacTrainingPage.board($0.view) } + DeskBoards.shared.known.keys).reduce(into: []) { l, p in if !l.contains(p), p != "health" || !CraftStore.noHealth { l.append(p) } }
    }

    /// Dopo ogni scambio riuscito, all'avvio e quando qui cambia una disposizione.
    func check(_ pages: [String]? = nil) {
        guard on, linked() else { if !asking.isEmpty { asking = [] }; return }
        var ask = asking
        for page in pages ?? Self.pages {
            // Mentre la persona sta spostando i riquadri non le si cambia la pagina sotto le dita.
            if boards.editing == page { continue }
            let text = fetch(page) ?? "", s = DeskSharedLayout.read(text), local = boards.saved(page)
            // Scritta in un modo che questa versione non legge: non si tocca e non si riscrive.
            if s == nil, !text.isEmpty { continue }
            ask.remove(page)
            switch DeskSharedStep.of(local: local, shared: s, base: base(page), ready: ready(), rejoined: rejoined, same: { [boards] in boards.same(page, $0, $1) }) {
            case .nothing: break
            case .agree:
                // Qui si vede uguale, ma l'altro può aver toccato un riquadro che qui non c'è: si tiene il suo testo intero.
                if let s, s.layout != local { boards.receive(page, s.layout) }
                keep(page, s)
            case .forget: keep(page, nil)
            case .take: take(page, s)
            case .ask: ask.insert(page)
            case .send(let prev): send(page, prev)
            }
        }
        if ask != asking { asking = ask }
        if ask.isEmpty, ready(), rejoined { rejoined = false }
    }

    private func take(_ page: String, _ s: DeskSharedLayout?) {
        guard let s else { return }
        withAnimation(DeskMotion.reflow) { boards.receive(page, s.layout) }
        keep(page, s)
    }
    private func send(_ page: String, _ prev: String?) {
        guard let l = boards.saved(page) ?? boards.initial(page) else { return }
        let s = DeskSharedLayout(id: UUID().uuidString, prev: prev, layout: l)
        if let t = s.text, store(page, t) { keep(page, s) }
    }

    /// Qui una disposizione è cambiata: parte poco dopo, così trascinando non si scrive a ogni passo.
    func changed(_ page: String) {
        guard on else { return }
        pending?.cancel()
        pending = Task { [weak self] in try? await Task.sleep(for: .seconds(0.6)); if !Task.isCancelled { self?.check() } }
    }

    /// La risposta alla domanda: `mine` tiene quella di questo dispositivo e la manda agli altri.
    func choose(mine: Bool) {
        let list = asking
        for page in list {
            let s = DeskSharedLayout.read(fetch(page))
            if !mine { take(page, s) }
            // Mai aperta da quando l'app è partita: i suoi riquadri si conoscono, e partono, quando si apre. Intanto la scelta resta.
            else if boards.saved(page) == nil, boards.initial(page) == nil { keep(page, s) }
            else { send(page, s?.id) }
        }
        rejoined = false; asking = []
        check()
    }

    func turn(_ value: Bool) {
        guard value != on else { return }
        on = value; boards.set(Self.key, value ? nil : "no")
        pending?.cancel()
        if value { Self.pages.forEach { keep($0, nil) }; rejoined = true; check() } else { asking = [] }
    }

    /// Il collegamento è stato tolto: al prossimo si riparte da capo, chiedendo.
    func unlinked() { Self.pages.forEach { keep($0, nil) }; asking = [] }
    /// «Cancella tutto»: anche le disposizioni, che altrimenti tornerebbero sugli altri dispositivi.
    func wiped() { pending?.cancel(); unlinked(); boards.forget(Self.pages) }
}

// MARK: - Interfaccia

/// Accanto alla sincronizzazione, acceso di partenza.
struct DeskSharedSwitch: View {
    @ObservedObject private var shared = DeskShared.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { shared.on }, set: { shared.turn($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stessi riquadri su tutti i dispositivi").deskType(.body, .semibold)
                    Text("Ordine, formato e riquadri nascosti cambiano insieme. Se lo spegni, questo dispositivo tiene i suoi.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }
            }.toggleStyle(.switch).tint(t.accent(.today))
            DeskSharedQuestion(card: false)
        }.foregroundStyle(t.ink)
    }
}

/// Si vede solo quando due dispositivi hanno riquadri diversi e nessuno dei due può decidere da solo.
struct DeskSharedQuestion: View {
    var card = true
    @ObservedObject private var shared = DeskShared.shared
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if !shared.asking.isEmpty {
            let t = CraftTheme(dark: scheme == .dark)
            VStack(alignment: .leading, spacing: 10) {
                Text("I tuoi dispositivi hanno riquadri diversi").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
                Text("Scegli quali tenere: poi saranno uguali ovunque. I dati non cambiano.").deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { buttons }
                    VStack(alignment: .leading, spacing: 10) { buttons }
                }
            }
            .foregroundStyle(t.ink).frame(maxWidth: .infinity, alignment: .leading).padding(card ? 18 : 0)
            .background { if card { RoundedRectangle(cornerRadius: DeskTileMetrics.radius).fill(t.surface) } }
            .accessibilityElement(children: .contain).transition(.opacity)
        }
    }
    @ViewBuilder private var buttons: some View {
        Button("Tieni questi") { withAnimation(DeskMotion.pop) { shared.choose(mine: true) } }.buttonStyle(.desk).fixedSize()
        Button("Usa quelli dell’altro dispositivo") { withAnimation(DeskMotion.pop) { shared.choose(mine: false) } }.buttonStyle(.desk).fixedSize()
    }
}
