import SwiftUI

// Le miniature della seduta si tengono premute e si trascinano per cambiare l'ordine degli esercizi. Il dito lo segue un riconoscitore
// di UIKit, come per le righe delle serie (`TARowTouches`): lo scorrimento e il tocco breve restano com'erano. Una superserie si sposta intera.
// L'ordine si scrive una volta, al rilascio; se il gesto si interrompe tutto torna al suo posto.

/// Di quanto è spostata una miniatura. La osserva solo lei.
@MainActor final class TAThumbMotion: ObservableObject {
    @Published var x: CGFloat = 0
    @Published var lifted = false
}

/// Le miniature sullo schermo. Non pubblica nulla: serve al gesto per trovare quella sotto il dito.
@MainActor final class TAThumbHub {
    #if os(iOS)
    let tiles = NSHashTable<TAThumbProbe>.weakObjects()
    #endif
}

enum TAThumbOrder {
    /// L'ordine se si lasciasse adesso. `frames`: un riquadro per esercizio, nell'ordine di `list`; `dx`: di quanto si è spostato il blocco.
    /// Un blocco vicino si scavalca quando il bordo di quello sollevato ne supera la metà: vale anche se sono larghi diversi.
    static func order(_ list: [TAOrder.Item], _ id: Int, frames: [CGRect], by dx: CGFloat) -> [Int] {
        let b = TAOrder.blocks(list), now = list.map { $0.id }
        guard frames.count == list.count, let i = b.firstIndex(where: { $0.contains(id) }) else { return now }
        let s = spans(b, frames), left = s[i].left + dx, right = s[i].right + dx
        var to = i
        for k in b.indices where k != i {
            let mid = (s[k].left + s[k].right) / 2
            if k < i, left < mid { to -= 1 }
            if k > i, right > mid { to += 1 }
        }
        var next = b
        let moved = next.remove(at: i)
        next.insert(moved, at: to)
        return next.flatMap { $0 }
    }
    /// Quanto può spostarsi un blocco senza uscire dalla fila.
    static func room(_ list: [TAOrder.Item], _ id: Int, frames: [CGRect]) -> ClosedRange<CGFloat> {
        let b = TAOrder.blocks(list)
        guard frames.count == list.count, let i = b.firstIndex(where: { $0.contains(id) }), let first = frames.first, let last = frames.last else { return 0...0 }
        let s = spans(b, frames)[i]
        return min(0, first.minX - s.left)...max(0, last.maxX - s.right)
    }
    private static func spans(_ blocks: [[Int]], _ frames: [CGRect]) -> [(left: CGFloat, right: CGFloat)] {
        var out: [(left: CGFloat, right: CGFloat)] = [], at = 0
        for b in blocks { out.append((frames[at].minX, frames[at + b.count - 1].maxX)); at += b.count }
        return out
    }
}

struct TAThumbMoves: ViewModifier {
    let hub: TAThumbHub
    let id: Int
    /// Attenuata quando non è l'esercizio aperto; sollevata torna piena.
    let dim: Bool
    /// Con VoiceOver ci si sposta di un posto senza trascinare. Nulli in fondo alla fila.
    let before: (() -> Void)?, after: (() -> Void)?
    @StateObject private var motion = TAThumbMotion()

    func body(content: Content) -> some View {
        content
            .opacity(dim && !motion.lifted ? 0.5 : 1)
            #if os(iOS)
            .background { TAThumbMark(hub: hub, id: id, motion: motion).accessibilityHidden(true) }
            #endif
            .scaleEffect(motion.lifted && !CraftMotion.reduced ? 1.06 : 1)
            .shadow(color: .black.opacity(motion.lifted ? 0.22 : 0), radius: motion.lifted ? 5 : 0, y: 2)
            .offset(x: motion.x)
            .zIndex(motion.lifted ? 1 : 0)
            .accessibilityActions {
                if let before { Button("Sposta prima", action: before) }
                if let after { Button("Sposta dopo", action: after) }
            }
    }
}

#if os(iOS)
import UIKit

/// Segna il posto di una miniatura (non riceve tocchi).
final class TAThumbProbe: UIView {
    var id = 0
    var motion: TAThumbMotion?
}

private struct TAThumbMark: UIViewRepresentable {
    let hub: TAThumbHub
    let id: Int
    let motion: TAThumbMotion
    func makeUIView(context: Context) -> TAThumbProbe {
        let v = TAThumbProbe(); v.isUserInteractionEnabled = false; hub.tiles.add(v)
        return v
    }
    func updateUIView(_ v: TAThumbProbe, context: Context) { v.id = id; v.motion = motion }
}

struct TAThumbTouches: UIViewRepresentable {
    let hub: TAThumbHub
    let enabled: Bool
    let list: [TAOrder.Item]
    /// Scrive l'ordine. Falso se non è riuscito.
    let commit: ([Int]) -> Bool

    func makeUIView(context: Context) -> Probe { Probe(self) }
    func updateUIView(_ v: Probe, context: Context) {
        let was = v.owner.list
        v.owner = self
        let same = was.count == list.count && zip(was, list).allSatisfy { $0.id == $1.id && $0.superset == $1.superset }
        // La seduta è cambiata sotto il dito (la tua IA, l'altro dispositivo): i posti presi all'inizio non valgono più.
        if v.lifted, !same || !enabled { DispatchQueue.main.async { v.interrupt() } }
    }
    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.detach() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        private struct Lift {
            let block: Set<Int>
            let id: Int
            let list: [TAOrder.Item]
            let frames: [CGRect]          // nel contenuto della striscia: scorrendo restano validi
            let motions: [TAThumbMotion]
            let grab: CGFloat
            let room: ClosedRange<CGFloat>
            let scroll: UIScrollView
            var order: [Int]
        }
        var owner: TAThumbTouches
        private var lift: Lift?
        private var under: Int?
        /// Il dito, dal bordo sinistro della striscia.
        private var finger: CGFloat = 0
        private var link: CADisplayLink?
        private let tick = UIImpactFeedbackGenerator(style: .medium)
        private lazy var hold: UILongPressGestureRecognizer = {
            let g = UILongPressGestureRecognizer(target: self, action: #selector(held))
            g.minimumPressDuration = 0.35; g.delegate = self
            return g
        }()
        init(_ owner: TAThumbTouches) { self.owner = owner; super.init(frame: .zero); isUserInteractionEnabled = false; backgroundColor = .clear }
        required init?(coder: NSCoder) { nil }

        var lifted: Bool { lift != nil }
        func detach() { release(false); hold.view?.removeGestureRecognizer(hold) }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var r: UIResponder? = self
            while let x = r, !(x is UIViewController) { r = x.next }
            (r as? UIViewController)?.view.addGestureRecognizer(hold)
        }

        private func tile(_ id: Int) -> TAThumbProbe? { owner.hub.tiles.allObjects.first { $0.window != nil && $0.id == id && $0.motion != nil } }
        private func strip(_ v: UIView) -> UIScrollView? {
            var x = v.superview
            while let y = x { if let s = y as? UIScrollView { return s }; x = y.superview }
            return nil
        }
        /// La striscia e il centro di una miniatura, dal suo bordo sinistro.
        func place(_ id: Int) -> (strip: UIScrollView, x: CGFloat)? {
            guard let v = tile(id), let s = strip(v) else { return nil }
            return (s, v.convert(CGPoint(x: v.bounds.midX, y: 0), to: s).x - s.contentOffset.x)
        }

        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === hold, owner.enabled, lift == nil, TAOrder.blocks(owner.list).count > 1 else { return false }
            let p = hold.location(in: nil)
            under = owner.hub.tiles.allObjects.first { $0.window != nil && $0.motion != nil && $0.bounds.contains($0.convert(p, from: nil)) }?.id
            return under != nil
        }

        @objc private func held() {
            switch hold.state {
            case .began:
                guard let under, let s = place(under)?.strip, grab(under, at: hold.location(in: s).x - s.contentOffset.x) else {
                    hold.isEnabled = false; hold.isEnabled = true   // niente da spostare: il gesto finisce qui
                    return
                }
            case .changed: if let s = lift?.scroll { move(to: hold.location(in: s).x - s.contentOffset.x) }
            case .ended: release(true)
            case .cancelled, .failed: release(false)
            default: break
            }
        }

        // MARK: Il gesto, a passi (li chiama anche la prova)

        @discardableResult func grab(_ id: Int, at x: CGFloat) -> Bool {
            let list = owner.list, tiles = list.compactMap { tile($0.id) }
            guard lift == nil, tiles.count == list.count, let own = tile(id), let s = strip(own),
                  let block = TAOrder.blocks(list).first(where: { $0.contains(id) }) else { return false }
            let motions = tiles.compactMap { $0.motion }
            let frames = zip(tiles, motions).map { v, m in v.convert(v.bounds, to: s).offsetBy(dx: -m.x, dy: 0) }
            finger = x
            lift = Lift(block: Set(block), id: id, list: list, frames: frames, motions: motions, grab: x + s.contentOffset.x,
                        room: TAThumbOrder.room(list, id, frames: frames), scroll: s, order: list.map { $0.id })
            tick.impactOccurred()
            withAnimation(CraftMotion.quick) { for (e, m) in zip(list, motions) where block.contains(e.id) { m.lifted = true } }
            let l = CADisplayLink(target: self, selector: #selector(edge)); l.add(to: .main, forMode: .common); link = l
            return true
        }

        func move(to x: CGFloat) {
            guard var l = lift else { return }
            finger = x
            let dx = max(l.room.lowerBound, min(l.room.upperBound, x + l.scroll.contentOffset.x - l.grab))
            for (e, m) in zip(l.list, l.motions) where l.block.contains(e.id) { m.x = dx }
            let next = TAThumbOrder.order(l.list, l.id, frames: l.frames, by: dx)
            guard next != l.order else { return }
            l.order = next; lift = l
            tick.impactOccurred(intensity: 0.5)
            // Le altre vanno al posto che avrebbero lasciando adesso.
            withAnimation(CraftMotion.reduced ? nil : CraftMotion.quick) {
                for (i, e) in l.list.enumerated() where !l.block.contains(e.id) {
                    if let to = next.firstIndex(of: e.id) { l.motions[i].x = l.frames[to].minX - l.frames[i].minX }
                }
            }
        }

        /// Vicino ai bordi la striscia scorre, tanto più in fretta quanto più il dito è in fuori.
        @objc private func edge(_ link: CADisplayLink) {
            guard let s = lift?.scroll else { return }
            let zone: CGFloat = 48, w = s.bounds.width
            let pull = finger < zone ? -min(1, (zone - finger) / zone) : finger > w - zone ? min(1, (finger - w + zone) / zone) : 0
            guard pull != 0 else { return }
            let least = -s.adjustedContentInset.left, most = max(least, s.contentSize.width + s.adjustedContentInset.right - w)
            let to = min(most, max(least, s.contentOffset.x + pull * 520 * CGFloat(link.targetTimestamp - link.timestamp)))
            guard abs(to - s.contentOffset.x) > 0.01 else { return }
            s.setContentOffset(CGPoint(x: to, y: s.contentOffset.y), animated: false)
            move(to: finger)
        }

        /// `write` falso: il gesto è stato interrotto, non si scrive niente.
        func release(_ write: Bool) {
            guard let l = lift else { return }
            lift = nil; link?.invalidate(); link = nil
            if write, l.order != l.list.map({ $0.id }) { _ = owner.commit(l.order) }
            // La scrittura anima la fila con la stessa curva (`CoreStore.run`): lo spostamento che si azzera e il posto nuovo si compensano,
            // e le miniature già arrivate restano ferme. Se la scrittura non riesce, tornano da sole dov'erano.
            withAnimation(CraftMotion.standard) { for m in l.motions { m.x = 0; m.lifted = false } }
        }

        func interrupt() {
            guard lift != nil else { return }
            hold.isEnabled = false; hold.isEnabled = true
            release(false)
        }
    }
}
#endif
