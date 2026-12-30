#if os(macOS)
import SwiftUI

// Ciò che la sincronizzazione chiede alla persona: si vede accanto a «Impostazioni» nella barra.

/// Preferenze di questo Mac. Con un archivio di prova restano in memoria: l'app vera usa le stesse preferenze.
@MainActor
final class DeskLocal: ObservableObject {
    static let shared = DeskLocal()
    @Published var collapsed: Bool { didSet { save(collapsed, "desk.sidebar.collapsed") } }
    /// Vero da quando si muove il fuoco nella barra con la tastiera fino al primo clic: solo allora si vede l'anello.
    @Published var keyed = false

    private init() {
        let d = CraftLaunch.remembers ? UserDefaults.standard : nil
        collapsed = d?.bool(forKey: "desk.sidebar.collapsed") ?? CraftLaunch.args.contains("--mac-collapsed")
    }
    private func save(_ v: Any, _ key: String) { if CraftLaunch.remembers { UserDefaults.standard.set(v, forKey: key) } }
}

struct DeskSignal: Identifiable {
    let id: String
    let icon: String, area: CraftArea, title: String, detail: String
    let view: MacView

    /// Solo quando la sincronizzazione ha bisogno della persona.
    @MainActor static func problems(_ sync: SyncModel) -> [DeskSignal] {
        var out: [DeskSignal] = []
        let open = sync.review.filter(\.restorable)
        if !open.isEmpty {
            out.append(.init(id: "sync:versioni", icon: "sync", area: .more, title: open.count == 1 ? L10n.s("Una versione diversa da rivedere") : String(localized: "\(open.count) versioni diverse da rivedere"), detail: "Sincronizzazione", view: .sync))
        }
        if sync.isPaused {
            out.append(.init(id: "sync:pausa", icon: "sync", area: .more, title: "Sincronizzazione in pausa", detail: "I dati restano su questo Mac", view: .sync))
        } else if let t = sync.trouble {
            out.append(.init(id: "sync:errore", icon: "sync", area: .more, title: t.title, detail: t.todo, view: .sync))
        } else if let e = sync.link["last_error"].string, sync.isLinked {
            out.append(.init(id: "sync:errore", icon: "sync", area: .more, title: "L'ultimo scambio non è riuscito", detail: e, view: .sync))
        }
        if let h = SyncHeldNote.list(sync, today: true).first {
            out.append(.init(id: "sync:permesso", icon: "sync", area: .more, title: SyncHeldNote.text(h), detail: SyncHeldNote.why([h]), view: .sync))
        }
        return out
    }
}
#endif
