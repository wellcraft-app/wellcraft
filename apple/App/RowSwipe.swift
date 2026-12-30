import SwiftUI

// Le righe del telefono: verso destra si elimina, sempre; verso sinistra c'è un'altra azione, dove serve.
// Il dito lo segue un riconoscitore di UIKit, come per le sezioni (`DeckController`) e le serie (`TARowTouches`): quello delle sezioni e
// lo scorrimento aspettano di sapere se il gesto è di una riga. Sul Mac non fa nulla: lì le stesse azioni sono pulsanti.

extension View {
    /// Da mettere sulla riga intera. Chi elimina passa da `UndoCenter` o apre la sua conferma. Destra e sinistra sono quelle dello schermo.
    @ViewBuilder func rowSwipe(delete: (() -> Void)?, deleteLabel: LocalizedStringKey = "Elimina", other: (() -> Void)? = nil, otherLabel: LocalizedStringKey? = nil, otherIcon: String? = nil) -> some View {
        #if os(iOS)
        if delete == nil, other == nil { self } else { modifier(RowSwipe(right: delete.map { RowSwipe.Act(label: deleteLabel, icon: "trash", run: $0) }, left: other.map { RowSwipe.Act(label: otherLabel ?? "Altro", icon: otherIcon ?? "tick", run: $0) })) }
        #else
        self
        #endif
    }
}

extension J {
    /// Per ForEach: mai la posizione, se no la riga che prende il posto di quella eliminata ne eredita lo spostamento. Vale anche per le notti
    /// (solo la data) e per l'agenda (visite e scadenze possono avere lo stesso numero).
    var rowKey: String { self["type"].str + (self["id"].string ?? self["date"].str) }
}

#if os(iOS)
import UIKit

/// Di quanto è spostata una riga. La osserva solo lei.
@MainActor final class RowSwipeMotion: ObservableObject {
    @Published var x: CGFloat = 0
    /// Lasciando adesso, l'azione parte.
    @Published var armed = false
    /// L'azione è partita: fino alla fine la riga non si riprende.
    var going = false
}

private struct RowSwipe: ViewModifier {
    struct Act { let label: LocalizedStringKey, icon: String, run: () -> Void }
    let right: Act?, left: Act?
    @StateObject private var motion = RowSwipeMotion()
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let x = motion.x, still = CraftMotion.reduced
        content
            .offset(x: still ? 0 : x)
            .background { RowSwipeMark(motion: motion, right: right?.run, left: left?.run).accessibilityHidden(true) }
            .overlay { if x != 0, let act = x > 0 ? right : left { panel(act, x, still) } }
            // La riga che si sposta non esce dai suoi bordi; da ferma non si taglia niente.
            .clipShape(Rectangle().inset(by: x == 0 ? -60 : 0))
            .modifier(Spoken(act: right)).modifier(Spoken(act: left))
    }
    /// Con «Riduci movimento» la riga resta ferma e l'azione le compare sopra in dissolvenza.
    private func panel(_ act: Act, _ x: CGFloat, _ still: Bool) -> some View {
        let t = CraftTheme(dark: scheme == .dark), toRight = x > 0
        return GeometryReader { g in
            HStack(spacing: 7) { CraftIcon(name: act.icon, size: 18); Text(act.label).font(.system(size: 14, weight: .semibold)).lineLimit(1) }
                .fixedSize().padding(.horizontal, 16).opacity(motion.armed ? 1 : 0.7)
                .frame(width: still ? g.size.width : min(abs(x), g.size.width), height: g.size.height, alignment: toRight ? .leading : .trailing)
                .foregroundStyle(toRight ? .white : t.onAction).background(toRight ? Color(hex: 0xB3261E) : t.action)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(width: g.size.width, alignment: toRight ? .leading : .trailing)
                .opacity(still ? min(1, abs(x) / RowSwipeHub.reach(g.size.width)) : 1)
        }.environment(\.layoutDirection, .leftToRight).allowsHitTesting(false).accessibilityHidden(true)
    }
    private struct Spoken: ViewModifier {
        let act: Act?
        func body(content: Content) -> some View { if let act { content.accessibilityAction(named: Text(act.label), act.run) } else { content } }
    }
}

/// Segna il posto di una riga. Non riceve tocchi e non si sposta con lei.
final class RowSwipeProbe: UIView {
    var motion: RowSwipeMotion?
    var right: (() -> Void)?, left: (() -> Void)?
    private weak var hub: RowSwipeHub?
    override func didMoveToWindow() {
        super.didMoveToWindow()
        hub?.rows.remove(self); hub = nil
        guard window != nil else { return }
        var r: UIResponder? = self
        while let x = r, !(x is UIViewController) { r = x.next }
        guard let host = (r as? UIViewController)?.view else { return }
        hub = RowSwipeHub.on(host); hub?.rows.add(self)
    }
}

private struct RowSwipeMark: UIViewRepresentable {
    let motion: RowSwipeMotion
    let right: (() -> Void)?, left: (() -> Void)?
    func makeUIView(context: Context) -> RowSwipeProbe { let v = RowSwipeProbe(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear; return v }
    func updateUIView(_ v: RowSwipeProbe, context: Context) { v.motion = motion; v.right = right; v.left = left }
}

/// Un riconoscitore solo per pagina o foglio, qualunque sia il numero delle righe.
@MainActor final class RowSwipeHub: NSObject, UIGestureRecognizerDelegate {
    private static var key: UInt8 = 0
    static func on(_ host: UIView) -> RowSwipeHub {
        if let h = objc_getAssociatedObject(host, &key) as? RowSwipeHub { return h }
        let h = RowSwipeHub(host)
        #if DEBUG
        all.add(h)
        #endif
        objc_setAssociatedObject(host, &key, h, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return h
    }
    /// Quanto bisogna trascinare perché l'azione parta.
    static func reach(_ width: CGFloat) -> CGFloat { min(110, width * 0.35) }

    let rows = NSHashTable<RowSwipeProbe>.weakObjects()
    let pan = UIPanGestureRecognizer()
    private weak var row: RowSwipeProbe?
    #if DEBUG
    /// Solo per `--prova-righe`.
    static let all = NSHashTable<RowSwipeHub>.weakObjects()
    #endif
    private let tick = UIImpactFeedbackGenerator(style: .light)

    private init(_ host: UIView) {
        super.init()
        pan.maximumNumberOfTouches = 1; pan.delegate = self; pan.addTarget(self, action: #selector(moved)); host.addGestureRecognizer(pan)
    }

    /// La riga in quel punto della finestra, se lì si vede davvero: non sotto una barra fissa in fondo, né fuori dalla parte che scorre.
    func row(at p: CGPoint) -> RowSwipeProbe? {
        rows.allObjects.first { v in
            guard v.window != nil, v.motion?.going == false, v.right != nil || v.left != nil, v.bounds.contains(v.convert(p, from: nil)) else { return false }
            var up = v.superview
            while let s = up {
                if let s = s as? UIScrollView, !s.bounds.inset(by: s.adjustedContentInset).contains(s.convert(p, from: nil)) { return false }
                up = s.superview
            }
            return true
        }
    }
    /// Dentro la riga può esserci qualcosa che si trascina di lato da sé: lì il gesto è suo.
    private static func slides(_ v: UIView?, to host: UIView?) -> Bool {
        var v = v
        while let x = v, x !== host {
            if x is UISlider || x is UISwitch { return true }
            if let s = x as? UIScrollView, s.isScrollEnabled, s.contentSize.width > s.bounds.width + 1 { return true }
            v = x.superview
        }
        return false
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        row = row(at: touch.location(in: nil))
        return row != nil && !Self.slides(touch.view, to: pan.view)
    }
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let v = pan.velocity(in: pan.view)
        return row?.motion?.going == false && abs(v.x) > abs(v.y) * 1.4
    }
    /// Aspettano gli scorrimenti e chi sta sopra la pagina: le sezioni e, da iOS 26, il ritorno da un punto qualsiasi. Si decide nei primi punti di
    /// movimento, e fuori da una riga questo riconoscitore non parte nemmeno. Il ritorno dal bordo viene comunque prima (`SwipeBack.Gate`).
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard other is UIPanGestureRecognizer, !(other is UIScreenEdgePanGestureRecognizer) else { return false }
        if (other.view as? UIScrollView)?.panGestureRecognizer === other { return true }
        guard let page = pan.view, let above = other.view, above !== page else { return false }
        return page.isDescendant(of: above)
    }

    @objc private func moved() {
        guard let row else { return }
        switch pan.state {
        case .began: pan.setTranslation(.zero, in: pan.view); tick.prepare()
        case .changed: drag(row, pan.translation(in: pan.view).x)
        case .ended: release(row, velocity: pan.velocity(in: pan.view).x)
        case .cancelled, .failed: back(row)
        default: break
        }
    }
    func drag(_ row: RowSwipeProbe, _ x: CGFloat) {
        guard let m = row.motion, !m.going else { return }
        // Da una parte senza azione la riga cede appena e torna: né un'altra sezione né un tocco per sbaglio.
        let has = (x > 0 ? row.right : row.left) != nil
        m.x = has ? x : max(-14, min(14, x * 0.15))
        let armed = has && abs(x) >= Self.reach(row.bounds.width)
        if armed != m.armed { m.armed = armed; tick.impactOccurred() }
    }
    /// `velocity` in punti al secondo, positiva verso destra.
    func release(_ row: RowSwipeProbe, velocity: CGFloat) {
        guard let m = row.motion, !m.going else { return }
        let side: CGFloat = m.x < 0 ? -1 : 1, run = m.x == 0 ? nil : m.x > 0 ? row.right : row.left
        guard let run, abs(m.x) > 24, velocity * side > -200, m.armed || velocity * side > 700 else { return back(row) }
        m.going = true; m.armed = true
        guard !CraftMotion.reduced, !CraftMotion.off else { m.going = false; run(); back(row); return }
        withAnimation(.easeOut(duration: 0.18)) { m.x = side * max(row.bounds.width, 1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            run()
            // Se la riga c'è ancora (una conferma, un'azione che non la toglie) torna al suo posto.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { m.going = false; m.armed = false; withAnimation(.spring(duration: 0.28, bounce: 0)) { m.x = 0 } }
        }
    }
    private func back(_ row: RowSwipeProbe) {
        guard let m = row.motion else { return }
        m.armed = false
        if CraftMotion.off { m.x = 0 } else { withAnimation(CraftMotion.reduced ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0)) { m.x = 0 } }
    }
}
#endif
