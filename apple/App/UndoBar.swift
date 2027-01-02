import SwiftUI

// «Annulla» dopo un'eliminazione: la voce sparisce subito e per qualche secondo si può rimettere com'era, con tutto ciò che
// le era collegato (`trash.delete` con `client` vuoto). Passati i secondi, o al riavvio, `trash.forget` la toglie per sempre
// insieme al suo file. Ciò che elimina la tua IA segue un'altra strada: resta in «Eliminato dalla tua IA».

@MainActor
final class UndoCenter: ObservableObject {
    static let shared = UndoCenter()
    struct Item: Identifiable { let id = UUID(); let name: String; let said: String; let restore: () -> Void }
    static let seconds = 8.0
    @Published private(set) var item: Item?
    private var expiry: Task<Void, Never>?

    /// Elimina una voce e propone «Annulla». Falso se non è riuscita: il motivo è già a schermo.
    @discardableResult
    func remove(_ core: CoreStore, _ cmd: String, _ args: [String: Any], name: String) -> Bool {
        close(core)
        let id: Int
        do { id = try core.run("trash.delete", ["cmd": cmd, "args": args, "client": "", "preview": false])["trash_id"].int ?? 0 } catch {
            // Tocca anche dati che il recupero non copre, o non c'è niente da conservare: resta l'eliminazione semplice.
            // Con ogni altro errore (il disco pieno, per esempio) la voce resta: eliminarla sarebbe per sempre.
            let e = error as? CoreFailure
            if ["not_allowed", "not_found"].contains(e?.code) { return core.perform(cmd, args) != nil }
            core.failure = e; return false
        }
        offer(core, name: name) { core.perform("trash.restore", ["id": id]) }
        return true
    }
    /// Per ciò che non passa dal cestino: chi chiama sa come rimettere. `said`: la frase intera, quando non è un'eliminazione.
    func offer(_ core: CoreStore, name: String, said: String? = nil, restore: @escaping () -> Void) {
        item = Item(name: name, said: said ?? String(localized: "Eliminato: \(name)"), restore: restore)
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.seconds * 1e9))
            if !Task.isCancelled { self?.close(core) }
        }
    }
    /// Un promemoria non passa dal cestino: «Annulla» lo riscrive uguale.
    func removeReminder(_ core: CoreStore, _ r: J) {
        close(core)
        let old = core.get("settings.reminders.get", ["id": r["id"].int ?? 0])
        guard core.perform("settings.reminders.delete", ["id": r["id"].int ?? 0]) != nil else { return }
        MoreReminders.resync(core)
        offer(core, name: L10n.s(r["title"].str)) { var a = old.dict; a["id"] = nil; core.perform("settings.reminders.save", a); MoreReminders.resync(core) }
    }
    func undo(_ core: CoreStore) { let i = item; item = nil; expiry?.cancel(); i?.restore() }
    /// Da qui non si torna indietro: via il contenuto e i file. Anche all'avvio, per ciò che è rimasto da una chiusura a metà.
    func close(_ core: CoreStore) {
        expiry?.cancel(); item = nil
        if let r = try? core.run("trash.forget"), (r["deleted"].int ?? 0) > 0 { MoreTrashBody.removeFiles(r) }
    }
}

struct UndoBar: ViewModifier {
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var center = UndoCenter.shared
    @Environment(\.colorScheme) private var scheme
    let bottom: CGFloat
    /// Un foglio copre la barra della pagina e ne ha una sua: aprendosi non deve far scadere ciò che si può ancora annullare.
    var sheet = false
    func body(content: Content) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        content.overlay(alignment: .bottom) {
            if let i = center.item {
                HStack(spacing: 14) {
                    Text(verbatim: i.said).todayFont(15).lineLimit(2)
                    Button { center.undo(core) } label: { Text("undo.action").todayFont(15, .semibold).padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                }
                .foregroundStyle(t.background).padding(.leading, 18).padding(.trailing, 12)
                .background(t.ink, in: Capsule()).shadow(color: .black.opacity(0.18), radius: 14, y: 4)
                .frame(maxWidth: 520).padding(.horizontal, 16).padding(.bottom, bottom)
                .transition(CraftMotion.appear()).id(i.id)
                .accessibilityElement(children: .contain)
            }
        }
        .animation(CraftMotion.animation(.content), value: center.item?.id)
        .onAppear { if !sheet { center.close(core) } }
    }
}
extension View { func undoBar(bottom: CGFloat, sheet: Bool = false) -> some View { modifier(UndoBar(bottom: bottom, sheet: sheet)) } }
