#if os(iOS)
import SwiftUI

// Il Diario sul telefono: i riquadri sono quelli del Mac. In basso, sotto il pollice, «Scrivi».

struct PhoneJournal: View {
    @ObservedObject private var nav = MacNavigator.shared
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var boards = DeskBoards.shared
    @Environment(\.colorScheme) private var scheme
    /// Con la tastiera aperta il pulsante coprirebbe ciò che si sta scrivendo.
    @State private var typing = false

    var body: some View {
        let _ = CraftPerf.body("diario")
        let t = CraftTheme(dark: scheme == .dark)
        MacDetail(view: .mindHome).refreshable { core.refresh() }.modifier(SleepLook())
            .safeAreaInset(edge: .bottom, spacing: 0) { if !typing, core.openError == nil, boards.editing != CraftArea.mind.rawValue { primary(t) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
            // «Cancella tutto»: le bozze appena scritte non tornano.
            .onReceive(NotificationCenter.default.publisher(for: OpenDrafts.gone)) { _ in nav.mindDrafts = [:] }
    }
    private func primary(_ t: CraftTheme) -> some View {
        Button { nav.write("journal.free") } label: { Text("Scrivi").frame(maxWidth: .infinity) }
            .buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity).background(t.background)
    }
}

/// «Fine» sopra la tastiera: quella dei numeri non ha un tasto per chiudersi. Uno solo per tutta l'app: lo riceve il campo quando
/// comincia a scrivere, in ogni sezione e in ogni foglio. Messo nelle pagine si sommava, perché le sezioni restano tutte vive.
@MainActor enum PhoneKeyboard {
    private static var watching: [NSObjectProtocol] = []
    static func start() {
        guard watching.isEmpty else { return }
        for n in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            watching.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { note in
                let field = note.object as? UIView
                MainActor.assumeIsolated { if let field { dress(field) } }
            })
        }
    }
    /// Il campo in cui si scrive. SwiftUI rimette la sua barra vuota a ogni aggiornamento: appena succede torna «Fine».
    private static var kept: NSKeyValueObservation?
    private static func dress(_ v: UIView) {
        kept = nil
        // Un campo di ricerca si chiude da sé; uno che ha già la sua barra la tiene.
        guard !(v is UISearchTextField), empty(v) else { return }
        let mine = bar()
        if let f = v as? UITextField {
            f.inputAccessoryView = mine
            kept = f.observe(\.inputAccessoryView) { f, _ in MainActor.assumeIsolated { if f.isFirstResponder, empty(f) { f.inputAccessoryView = mine; again(f) } } }
        } else if let f = v as? UITextView {
            f.inputAccessoryView = mine
            kept = f.observe(\.inputAccessoryView) { f, _ in MainActor.assumeIsolated { if f.isFirstResponder, empty(f) { f.inputAccessoryView = mine; again(f) } } }
        } else { return }
        v.reloadInputViews()
    }
    /// Quella che SwiftUI mette da sé è alta zero: non conta.
    private static func empty(_ v: UIView) -> Bool { !(v.inputAccessoryView is UIToolbar) && (v.inputAccessoryView?.frame.height ?? 0) <= 1 }
    /// Fuori dall'aggiornamento in corso, o si ricomincerebbe da capo.
    private static func again(_ v: UIView) { DispatchQueue.main.async { if v.isFirstResponder { v.reloadInputViews() } } }
    private static func bar() -> UIToolbar {
        let b = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        let end = UIBarButtonItem(title: L10n.s("Fine"), primaryAction: UIAction(title: L10n.s("Fine")) { _ in UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) })
        end.accessibilityLabel = L10n.s("Chiudi la tastiera")
        b.items = [.flexibleSpace(), end]; b.sizeToFit()
        return b
    }
}
#endif
