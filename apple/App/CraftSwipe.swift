import SwiftUI

// Gesti di navigazione. Dal bordo sinistro si torna indietro; nelle sezioni si passa da una all'altra
// trascinando in orizzontale (le pagine e la testata le muove `SectionDeckView`, fuori da SwiftUI).

/// Quello che pagine e contenitore delle sezioni si dicono. SwiftUI ne osserva solo `moving` e `lifted`, che cambiano alla partenza e all'arrivo:
/// la posizione del dito non passa di qui.
@MainActor
final class SectionSwipe: ObservableObject {
    /// Vero mentre una sezione lascia il posto a un'altra, col dito o dalla barra.
    @Published var moving = false
    /// Le sezioni con la fila dei comandi tutta in vista: durante un passaggio la mostra la testata ferma. Dove la pagina è scorsa resta nella pagina.
    @Published var lifted: Set<CraftArea> = []
    /// Dove stanno i pezzi della testata, da sotto la barra di stato. Cambiano scorrendo; si leggono solo durante un passaggio.
    struct Spot { var title: CGFloat = 0, row: CGFloat?, band: CGFloat?, pieces: [BandPiece: CGRect] = [:], noted = false, climbs = true }
    var spots: [CraftArea: Spot] = [:]
    var rowFound: () -> Void = {}
    func report(_ area: CraftArea, row y: CGFloat) {
        let new = spots[area]?.row == nil
        spots[area, default: .init()].row = y
        if new { DispatchQueue.main.async { [weak self] in self?.rowFound() } }
    }
    /// Altezza della testata di ogni sezione, sotto la barra di stato (la comunicano le pagine).
    private(set) var heights: [CraftArea: CGFloat] = [:]
    var heightsChanged: () -> Void = {}
    /// Le pagine consegnano al contenitore il titolo, che lui tiene fermo sopra tutto, e una copia dei comandi e di ciò che sta sotto, per i passaggi.
    var setHead: (CraftArea, _ title: AnyView) -> Void = { _, _ in }
    var setRow: (CraftArea, _ row: AnyView, _ more: AnyView) -> Void = { _, _, _ in }

    func report(_ area: CraftArea, height: CGFloat) {
        if abs((heights[area] ?? 0) - height) > 0.5 { heights[area] = height; heightsChanged() }
    }
}

/// Durante un passaggio questo pezzo della pagina non si vede: al suo posto c'è quello del contenitore. Con `row` solo se la fila è in vista.
struct SwipeYield: ViewModifier {
    let swipe: SectionSwipe?
    var row: CraftArea?
    func body(content: Content) -> some View { if let swipe { content.modifier(Hide(swipe: swipe, row: row)) } else { content } }
    private struct Hide: ViewModifier {
        @ObservedObject var swipe: SectionSwipe
        let row: CraftArea?
        func body(content: Content) -> some View {
            let away = swipe.moving && (row.map { swipe.lifted.contains($0) } ?? true)
            content.transaction { $0.animation = nil } body: { $0.opacity(away ? 0 : 1) }
        }
    }
}

#if os(iOS)
import UIKit

/// iOS spegne il ritorno dal bordo quando la barra di navigazione è nascosta, come qui: questo lo riaccende.
struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ c: Probe, context: Context) {}

    final class Probe: UIViewController {
        override func loadView() { view = UIView(); view.isUserInteractionEnabled = false; view.backgroundColor = .clear }
        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); attach() }
        override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); attach() }
        private func attach() {
            guard let nav = navigationController, let g = nav.interactivePopGestureRecognizer else { return }
            if !(g.delegate is Gate) {
                let gate = Gate(nav)
                objc_setAssociatedObject(nav, &Gate.key, gate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                g.delegate = gate
            }
            g.isEnabled = true
        }
    }
    /// Una schermata con qualcosa da non perdere: il gesto non torna indietro, chiede.
    @MainActor static var ask: (() -> Void)?

    final class Gate: NSObject, UIGestureRecognizerDelegate {
        static var key: UInt8 = 0
        private weak var nav: UINavigationController?
        init(_ nav: UINavigationController) { self.nav = nav }
        // Mai sulla radice né a metà di un passaggio: bloccherebbe la navigazione.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let nav else { return false }
            guard nav.viewControllers.count > 1, nav.transitionCoordinator == nil else { return false }
            if let ask = SwipeBack.ask { ask(); return false }
            return true
        }
        /// Dal bordo il ritorno viene prima di elenchi, caroselli e mappa.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
    }
}
#endif

extension View {
    /// Finché `on` è vero, dal bordo non si torna indietro: si chiama `ask`. Vale solo mentre la schermata è davanti.
    @ViewBuilder func craftHoldsBack(_ on: Bool, ask: @escaping () -> Void) -> some View {
        #if os(iOS)
        onAppear { SwipeBack.ask = on ? ask : nil }.onDisappear { SwipeBack.ask = nil }.onChange(of: on) { _, now in SwipeBack.ask = now ? ask : nil }
        #else
        self
        #endif
    }
    /// Da mettere su ogni schermata interna.
    @ViewBuilder func craftSwipeBack() -> some View {
        #if os(iOS)
        background(SwipeBack().accessibilityHidden(true))
        #else
        self
        #endif
    }
}
