import SwiftUI

// Gesti della seduta: di lato si passa all'esercizio vicino (pagine affiancate, scorrimento di sistema),
// in basso si chiude il tastierino.

/// La seduta in corso, riletta dal nucleo solo quando cambiano i dati. `at` è il momento della lettura (per l'orologio).
@MainActor
final class TAWorkoutLoad {
    private var revision = -1
    private(set) var at = Date()
    private var workout = J(nil)
    func read(_ core: CoreStore) -> J {
        if core.revision != revision || workout.isNull {
            workout = core.get("training.workout.active"); revision = core.revision; at = Date()
        }
        return workout
    }
}

/// Quale esercizio è in vista. La osservano la striscia e le pagine, non la seduta: scorrere non la ricalcola.
@MainActor
final class TAPagerState: ObservableObject {
    @Published var shown: Int?
    func seed(_ id: Int?) { if shown == nil, let id { shown = id } }
}

/// Le pagine degli esercizi, una accanto all'altra. Le vicine ci sono da subito, le altre si preparano a riposo.
struct TAPager<Page: View>: View {
    @ObservedObject var state: TAPagerState
    let ids: [Int]
    @ViewBuilder let page: (Int) -> Page
    @State private var ready: Set<Int> = []

    var body: some View {
        let i = ids.firstIndex { $0 == state.shown } ?? 0
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(Array(ids.enumerated()), id: \.element) { k, id in
                        Group {
                            if ready.contains(id) || abs(k - i) <= (ready.isEmpty ? 0 : 1) { page(id) } else { Color.clear }
                        }
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(k != i)
                    }
                }.scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $state.shown)
            // Cambiato l'ordine, la pagina aperta resta ferma: senza, le pagine scivolerebbero una sull'altra.
            .transaction(value: ids) { $0.animation = nil }
            // All'inizio della fila il sistema resta fermo al bordo invece che sull'esercizio: lo si riporta su quello che era aperto.
            .onChange(of: ids) {
                guard let kept = state.shown, ids.contains(kept) else { return }
                scroll.scrollTo(kept, anchor: .leading)
                DispatchQueue.main.async { scroll.scrollTo(kept, anchor: .leading) }
            }
            // Aprendo una seduta già avviata, la pagina parte dall'esercizio in corso anche se non è il primo.
            .onAppear {
                guard let first = state.shown, first != ids.first else { return }
                DispatchQueue.main.async { scroll.scrollTo(first, anchor: .leading) }
            }
        }
        .task(id: ids) {
            for id in ids.sorted(by: { abs((ids.firstIndex(of: $0) ?? 0) - i) < abs((ids.firstIndex(of: $1) ?? 0) - i) }) {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                if !ready.contains(id) { ready.insert(id) }
            }
        }
    }
}

/// Tutto ciò che cambia l'aspetto di una pagina: se è uguale, la pagina non si ricalcola.
struct TAPageKey: Equatable {
    let id: Int
    let workout: Int
    let list: [TAExercise]
    let edit: TAEdit?
    let pending: TAEdit?
    let showPrev: Bool
    let named: Bool
    let rirUnknown: Set<Int>
    let settings: TASettings
    let typeSize: DynamicTypeSize
    let dark: Bool
}

struct TAPageView<Content: View>: View, Equatable {
    let key: TAPageKey
    @ViewBuilder let content: (TAPageKey) -> Content
    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content(key) }
}

// MARK: - Righe delle serie: verso destra per eliminare, pressione lunga per spostare

/// Dove sta adesso una riga. La osserva solo lei.
@MainActor
final class TARowMotion: ObservableObject {
    @Published var x: CGFloat = 0
    @Published var y: CGFloat = 0
    @Published var lifted = false
}

/// Le righe sullo schermo. Non pubblica nulla: serve ai gesti per trovare la riga sotto il dito.
@MainActor
final class TARowHub {
    /// Quanto si scopre il tasto «−».
    static let reveal: CGFloat = 60
    weak var open: TARowMotion?
    #if os(iOS)
    let rows = NSHashTable<TARowProbe>.weakObjects()
    #endif
    func close(animated: Bool = true) {
        guard let m = open else { return }
        open = nil
        if animated { withAnimation(.spring(duration: 0.25, bounce: 0)) { m.x = 0 } } else { m.x = 0 }
    }
}

struct TARowMoves: ViewModifier {
    let hub: TARowHub
    let id: Int
    /// Ci si sposta solo dentro lo stesso gruppo: stesso esercizio, riscaldamento o lavoro.
    let group: String
    let delete: () -> Void
    let move: (Int) -> Void
    /// Le serie vicine dello stesso gruppo: con VoiceOver ci si sposta al loro posto, senza trascinare.
    var before: Int?, after: Int?
    @StateObject private var motion = TARowMotion()

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .background { TARowMark(hub: hub, id: id, group: group, motion: motion, move: move).accessibilityHidden(true) }
            #endif
            .offset(x: motion.x, y: motion.y)
            .background(alignment: .leading) {
                if motion.x > 0 {
                    Button { hub.close(animated: false); delete() } label: {
                        Image(systemName: "minus").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44).background(Circle().fill(Color(hex: 0xB3261E)))
                    }.buttonStyle(TAPressStyle()).accessibilityLabel("Elimina la serie")
                        // Cresce con lo spazio che la riga gli lascia.
                        .scaleEffect(min(1, motion.x / TARowHub.reveal)).opacity(min(1, motion.x / TARowHub.reveal))
                }
            }
            .scaleEffect(motion.lifted ? 1.02 : 1)
            .zIndex(motion.lifted ? 1 : 0)
            .accessibilityActions {
                Button("Elimina la serie") { delete() }
                if let before { Button("Sposta prima") { move(before) } }
                if let after { Button("Sposta dopo") { move(after) } }
            }
    }
}

#if os(iOS)
import UIKit

/// Segna il posto di una riga (non riceve tocchi).
final class TARowProbe: UIView {
    var id = 0
    var group = ""
    var motion: TARowMotion?
    var move: (Int) -> Void = { _ in }
}

private struct TARowMark: UIViewRepresentable {
    let hub: TARowHub
    let id: Int
    let group: String
    let motion: TARowMotion
    let move: (Int) -> Void
    func makeUIView(context: Context) -> TARowProbe {
        let v = TARowProbe(); v.isUserInteractionEnabled = false; hub.rows.add(v)
        return v
    }
    func updateUIView(_ v: TARowProbe, context: Context) { v.id = id; v.group = group; v.motion = motion; v.move = move }
}

/// I due gesti sulle righe, sul controller della seduta come quello del tastierino.
struct TARowTouches: UIViewRepresentable {
    let hub: TARowHub
    let enabled: Bool
    /// Con il tastierino aperto, ciò che gli sta sotto non si tocca.
    let keypadTop: TADrag?

    func makeUIView(context: Context) -> Probe { Probe(self) }
    func updateUIView(_ v: Probe, context: Context) { v.owner = self }
    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var owner: TARowTouches
        private weak var row: TARowProbe?
        private var startX: CGFloat = 0
        /// Il gruppo della riga sollevata, dall'alto in basso, con le posizioni di partenza.
        private var line: [(probe: TARowProbe, frame: CGRect)] = []
        private var from = 0, to = 0, grab: CGFloat = 0
        private let tick = UIImpactFeedbackGenerator(style: .medium)
        private lazy var pan: UIPanGestureRecognizer = {
            let g = UIPanGestureRecognizer(target: self, action: #selector(swiped))
            g.maximumNumberOfTouches = 1; g.delegate = self
            return g
        }()
        private lazy var hold: UILongPressGestureRecognizer = {
            let g = UILongPressGestureRecognizer(target: self, action: #selector(held))
            g.minimumPressDuration = 0.35; g.delegate = self
            return g
        }()
        init(_ owner: TARowTouches) { self.owner = owner; super.init(frame: .zero); isUserInteractionEnabled = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { nil }

        func detach() { pan.view?.removeGestureRecognizer(pan); hold.view?.removeGestureRecognizer(hold) }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var r: UIResponder? = self
            while let x = r, !(x is UIViewController) { r = x.next }
            (r as? UIViewController)?.view.addGestureRecognizer(pan)
            (r as? UIViewController)?.view.addGestureRecognizer(hold)
        }

        private func row(at p: CGPoint) -> TARowProbe? {
            if let top = owner.keypadTop?.keypadTop, p.y >= top { return nil }
            return owner.hub.rows.allObjects.first { $0.window != nil && $0.motion != nil && $0.bounds.contains($0.convert(p, from: nil)) }
        }
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard owner.enabled, let host = g.view else { return false }
            if g === hold {
                row = row(at: host.convert(g.location(in: host), to: nil))
                return row != nil
            }
            let v = pan.velocity(in: host), move = pan.translation(in: host), now = pan.location(in: host)
            guard abs(v.x) > abs(v.y) * 1.4 else { return false }
            guard let r = row(at: host.convert(CGPoint(x: now.x - move.x, y: now.y - move.y), to: nil)) else { return false }
            // Verso destra, partendo dalla riga, scopre il tasto; verso sinistra lo richiude soltanto, altrimenti si cambia esercizio.
            let opened = r.motion != nil && r.motion === owner.hub.open
            guard v.x > 0 || opened else { return false }
            row = r
            return true
        }
        /// Lo scorrimento (di lato e in verticale) aspetta di sapere se il dito sta spostando una riga.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard g === pan, let s = other.view as? UIScrollView else { return false }
            return other === s.panGestureRecognizer
        }

        @objc private func swiped() {
            guard let host = pan.view, let m = row?.motion else { return }
            let reveal = TARowHub.reveal, t = pan.translation(in: host).x
            switch pan.state {
            case .began:
                if owner.hub.open !== m { owner.hub.close() }
                startX = m.x
            case .changed: m.x = min(reveal + 16, max(0, startX + t))
            case .ended, .cancelled, .failed:
                let v = pan.velocity(in: host).x
                let open = pan.state == .ended && (v > 300 || m.x > reveal / 2 && v > -300)
                if open { owner.hub.open = m } else if owner.hub.open === m { owner.hub.open = nil }
                withAnimation(.spring(duration: 0.25, bounce: 0)) { m.x = open ? reveal : 0 }
            default: break
            }
        }

        @objc private func held() {
            guard let row, let m = row.motion else { return }
            let y = hold.location(in: nil).y
            switch hold.state {
            case .began:
                owner.hub.close()
                line = owner.hub.rows.allObjects.filter { $0.window != nil && $0.group == row.group }
                    .map { ($0, $0.convert($0.bounds, to: nil)) }.sorted { $0.1.minY < $1.1.minY }
                from = line.firstIndex { $0.probe === row } ?? 0; to = from; grab = y
                tick.impactOccurred()
                withAnimation(.spring(duration: 0.2, bounce: 0)) { m.lifted = true }
            case .changed:
                guard line.indices.contains(from) else { return }
                let own = line[from].frame
                let dy = max(line[0].frame.minY - own.minY, min(line[line.count - 1].frame.maxY - own.maxY, y - grab))
                m.y = dy
                let mid = own.midY + dy
                let next = line.indices.filter { $0 != from && line[$0].frame.midY < mid }.count
                guard next != to else { return }
                to = next
                // Le altre si fanno da parte di un posto.
                let step = line.count > 1 ? (line[line.count - 1].frame.minY - line[0].frame.minY) / CGFloat(line.count - 1) : own.height
                withAnimation(.spring(duration: 0.2, bounce: 0)) {
                    for (i, r) in line.enumerated() where i != from {
                        r.probe.motion?.y = i > from && i <= to ? -step : i < from && i >= to ? step : 0
                    }
                }
                tick.impactOccurred(intensity: 0.5)
            case .ended where to != from && line.indices.contains(to):
                // Il nucleo riscrive l'ordine e la tabella si rifà subito: gli spostamenti si azzerano senza animazione.
                let onto = line[to].probe.id, move = row.move
                settle(); move(onto)
            case .ended, .cancelled, .failed:
                withAnimation(.spring(duration: 0.25, bounce: 0)) { settle() }
            default: break
            }
        }
        private func settle() {
            for r in line { r.probe.motion?.y = 0; r.probe.motion?.lifted = false }
            line = []
        }
    }
}
#endif

/// Di quanto il dito ha abbassato il tastierino. La osserva solo lui.
@MainActor
final class TADrag: ObservableObject {
    @Published var y: CGFloat = 0
    /// Bordo alto del tastierino sullo schermo: lì sopra il gesto deve essere più deciso, per non mangiare le cifre.
    var keypadTop: CGFloat = .infinity
}

struct TADragKeypad: ViewModifier {
    @ObservedObject var drag: TADrag
    func body(content: Content) -> some View {
        content.offset(y: drag.y)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { drag.keypadTop = $0 }
    }
}

#if os(iOS)
import UIKit

/// Il dito sulla seduta. È un riconoscitore di UIKit (come quello delle sezioni): quando parte annulla il tocco,
/// così trascinando non si preme ciò che sta sotto.
struct TASwipe: UIViewRepresentable {
    let drag: TADrag
    let enabled: Bool
    let keypad: Bool
    let previous: Int?
    let next: Int?
    let reduceMotion: Bool
    let go: (Int) -> Void
    let hide: () -> Void

    func makeUIView(context: Context) -> Probe { Probe(self) }
    func updateUIView(_ v: Probe, context: Context) { v.owner = self }
    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var owner: TASwipe
        private var sideways = false
        private lazy var pan: UIPanGestureRecognizer = {
            let g = UIPanGestureRecognizer(target: self, action: #selector(moved))
            g.maximumNumberOfTouches = 1; g.delegate = self
            return g
        }()
        init(_ owner: TASwipe) { self.owner = owner; super.init(frame: .zero); isUserInteractionEnabled = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { nil }

        func detach() { pan.view?.removeGestureRecognizer(pan) }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var r: UIResponder? = self
            while let x = r, !(x is UIViewController) { r = x.next }
            (r as? UIViewController)?.view.addGestureRecognizer(pan)
        }

        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pan, let host = pan.view, owner.enabled, owner.keypad else { return false }
            let v = pan.velocity(in: host), move = pan.translation(in: host), now = pan.location(in: host)
            let start = CGPoint(x: now.x - move.x, y: now.y - move.y)
            let onKeypad = host.convert(start, to: nil).y >= owner.drag.keypadTop
            if onKeypad && max(abs(v.x), abs(v.y)) < 120 { return false }
            if abs(v.x) > abs(v.y) * 1.4 {
                sideways = true   // sulle pagine ci pensa lo scorrimento di sistema
                return onKeypad
            }
            sideways = false
            return v.y > abs(v.x) * 1.4
        }
        /// Lo scorrimento verticale aspetta di sapere se il gesto è uno dei due.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if let s = other.view as? UIScrollView, other === s.panGestureRecognizer { return s.contentSize.width <= s.bounds.width + 1 }
            return false
        }

        @objc private func moved() {
            guard let host = pan.view else { return }
            let d = owner.drag, t = pan.translation(in: host), v = pan.velocity(in: host)
            switch pan.state {
            case .changed:
                if !sideways && !owner.reduceMotion { d.y = max(0, t.y) }
            case .ended:
                if sideways {
                    let target = t.x < 0 ? owner.next : owner.previous
                    if let target, abs(t.x) > 60, v.x * t.x > 0 { owner.go(target) }
                } else if t.y > 60 && v.y > -200 || v.y > 450 { owner.hide() } else { back() }
            case .cancelled, .failed: back()
            default: break
            }
        }
        private func back() {
            let d = owner.drag
            if owner.reduceMotion { d.y = 0 } else { withAnimation(.spring(duration: 0.28, bounce: 0.1)) { d.y = 0 } }
        }
    }
}
#endif
