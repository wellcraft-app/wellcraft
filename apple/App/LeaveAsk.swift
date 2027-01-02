import SwiftUI

// Un modulo con qualcosa di scritto e non salvato: «Chiudi» lo chiede, come Esc nei riquadri della Desk.

private struct AskLeaveKey: EnvironmentKey { static let defaultValue: ((@escaping () -> Void) -> Void)? = nil }
extension EnvironmentValues {
    /// C'è qualcosa di non salvato: chi chiude passa di qui, con ciò che farebbe chiudendo.
    var askLeave: ((@escaping () -> Void) -> Void)? { get { self[AskLeaveKey.self] } set { self[AskLeaveKey.self] = newValue } }
}
extension View {
    /// Ciò che si sta scrivendo: se è cambiato da com'era all'apertura, chiudendo si chiede. Dentro un riquadro lo fa già `deskDraft`.
    func leaveAsks<V: Equatable>(_ value: V) -> some View { modifier(LeaveAsk(value: value)) }
}
private struct LeaveAsk<V: Equatable>: ViewModifier {
    let value: V
    @State private var first: V?
    @State private var leave: (() -> Void)?
    func body(content: Content) -> some View {
        let changed = first.map { $0 != value } ?? false
        content.environment(\.askLeave, changed ? { leave = $0 } : nil)
            // Un giro dopo: il modulo prima si riempie con ciò che era salvato.
            .task { try? await Task.sleep(nanoseconds: 60_000_000); if first == nil { first = value } }
            .interactiveDismissDisabled(changed)
            // Un avviso, non un foglio dal basso: sull'iPhone quello nasconde «Continua» e lascia solo il pulsante rosso.
            .alert("Hai modifiche non salvate.", isPresented: Binding(get: { leave != nil }, set: { if !$0 { leave = nil } })) {
                Button("Continua a scrivere", role: .cancel) {}
                Button("Scarta", role: .destructive) { [leave] in leave?() }
            }
    }
}
/// Il pulsante che chiude un modulo: se c'è qualcosa di non salvato lo chiede.
struct LeaveButton: View {
    var title: LocalizedStringKey = "Chiudi"
    let close: () -> Void
    @Environment(\.deskPanelToken) private var token
    @Environment(\.askLeave) private var ask
    var body: some View { Button(title) { if let token { DeskUnfold.shared.back(token) } else if let ask { ask(close) } else { close() } } }
}
