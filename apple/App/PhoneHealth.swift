#if os(iOS) && !WC_STORE
import SwiftUI

// Salute sul telefono: i riquadri sono quelli del Mac. In basso, sotto il pollice, «Aggiungi».
// Come tutta Salute non fa parte della versione pubblica per iPhone.

struct PhoneHealth: View {
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var boards = DeskBoards.shared
    @Environment(\.colorScheme) private var scheme
    /// Con la tastiera aperta il pulsante coprirebbe ciò che si sta scrivendo.
    @State private var typing = false

    var body: some View {
        let _ = CraftPerf.body("salute")
        let t = CraftTheme(dark: scheme == .dark)
        MacDetail(view: .healthOverview).refreshable { core.refresh() }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !typing, core.openError == nil, boards.editing != CraftArea.health.rawValue { primary(t) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
    }
    private func primary(_ t: CraftTheme) -> some View {
        Menu {
            Button("Una misura") { add(.measure("", 0, night: nil)) }
            Button("Valori di un esame") { add(.lab(0, nil)) }
            Button("Una visita") { add(.visit(0)) }
            Button("Una scadenza") { add(.deadline(0)) }
            Button("Una nota") { add(.note(0)) }
            Button("Un documento") { add(.document(0, nil, visit: nil)) }
            Button("Un farmaco o un integratore") { add(.medicine(0)) }
            Button("Una voce su di te") { add(.about(0)) }
            Button("Una composizione corporea") { add(.reading(0)) }
        } label: { Text("Aggiungi").frame(maxWidth: .infinity) }
            .menuOrder(.priority)   // la prima voce resta vicino al dito
            .menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }
    private func add(_ s: HealthSheet) { HealthSpot.shared.adding = s }
}
#endif
