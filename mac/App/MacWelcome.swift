#if os(macOS)
import SwiftUI

/// Primo avvio sul Mac: dopo il benvenuto e le condizioni, la guida. Chi ha già dei dati non la vede da sola; si riapre da Impostazioni. Con un archivio di prova la scelta non resta fra un avvio e l'altro.
struct MacWelcomeGate: ViewModifier {
    @EnvironmentObject private var core: CoreStore
    @State private var shown = false
    private static let key = "desk.welcome.done"
    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $shown, onDismiss: done) { GuideFlow(first: true) { shown = false }.environmentObject(core) }
            .onAppear {
                #if DEBUG
                if CraftLaunch.args.contains("--desk-check") || MacRenderState.view != nil { return }
                #endif
                let s = GuideState.here, was = UserDefaults.standard.bool(forKey: Self.key)
                s.migrate(done: was)
                shown = GuideState.due(new: core.get("today.page", ["date": core.today, "now": core.nowTime])["first_run"].bool, done: was, open: s.open)
            }
    }
    private func done() { if CraftLaunch.remembers { UserDefaults.standard.set(true, forKey: Self.key) } }
}
#endif
