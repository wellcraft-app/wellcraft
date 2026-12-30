import SwiftUI

// Le sezioni affiancate, come fogli già disegnati: ogni sezione ha il suo contenitore (UIHostingController) e passare
// da una all'altra sposta solo quei contenitori. Mentre si muovono SwiftUI non ricalcola niente; al rilascio la molla la
// esegue il sistema (Core Animation), che continua a 120 Hz anche se l'app ha altro da fare.
//
// La testata è una sola e si allunga o si accorcia fino all'altezza della sezione di arrivo, come aprendo «Nota +»: il colore sfuma,
// titolo, comandi, nota e schede si danno il cambio stando fermi. Sotto, le pagine scorrono di lato e il loro inizio resta attaccato alla testata.
// Se una pagina è scorsa e i suoi comandi non si vedono interi, quelli restano nella pagina.
//
// La posizione è un numero solo, `q`: 0 = prima sezione della fila, 1 = seconda, 1,4 = fra seconda e terza. Da lì si ricava tutto,
// col dito e nelle animazioni: tornando indietro si rifà lo stesso percorso.

#if os(iOS)
import UIKit

/// Il fondo colorato, le pagine e, sopra, titoli e comandi.
@MainActor
final class SectionDeckView: UIView {
    let model = SectionSwipe()
    /// Le sezioni nell'ordine della barra.
    private(set) var order: [CraftArea] = CraftArea.allCases
    /// Dove si è, o dove si sta arrivando.
    private(set) var area: CraftArea

    var content: (CraftArea) -> AnyView = { _ in AnyView(EmptyView()) }
    /// Si può trascinare adesso (nessuna schermata o foglio aperti sopra)?
    var canDrag: () -> Bool = { true }
    /// Si sta andando lì: solo cose leggere (la barra).
    var heading: (CraftArea) -> Void = { _ in }
    /// Arrivati e fermi: qui il lavoro pesante.
    var arrived: (CraftArea) -> Void = { _ in }
    /// Dà a un pezzo di testata il router e i dati della sua sezione.
    var dress: (CraftArea, AnyView) -> AnyView = { $1 }
    weak var owner: UIViewController?

    private typealias Hosted = (view: UIView, show: (AnyView) -> Void)
    private var pages: [CraftArea: UIView] = [:]
    /// Chi tiene ogni pagina: dalla vista non ci si arriva, SwiftUI ci mette in mezzo un altro oggetto.
    private var owners: [CraftArea: UIViewController] = [:]
    /// Le sfumature, una sull'altra dietro le pagine, e il bordo che le ritaglia.
    private var fills: [CraftArea: UIView] = [:]
    private let band = UIView(), rim = CAShapeLayer()
    /// Titoli e copie dei comandi: stanno sopra le pagine e non ricevono tocchi.
    private var heads: [CraftArea: Hosted] = [:]
    private var rows: [CraftArea: [BandPiece: Hosted]] = [:]
    /// Ciò che sta sotto i comandi: nota aperta, schede, avviso.
    private var mores: [CraftArea: Hosted] = [:]
    /// Taglia nota e schede dove cominciano i riquadri, mentre la testata si accorcia.
    private let cut = CAShapeLayer()
    private let headBox = UIView(), rowBox = UIView()
    private var keep: [AnyObject] = []   // i controller delle pagine
    /// Porta `q` durante le animazioni: lì si legge dove si è arrivati.
    private let trace = UIView()

    private var started = false
    /// Ogni partenza ne apre uno nuovo: la fine di un'animazione superata non tocca più nulla.
    private var turn = 0
    private var dragging = false
    private var grabbedAt: CGFloat = 0
    private var q: CGFloat = 0
    /// Le sezioni da percorrere. Da fermi e col dito è `order`; andando lontano con la barra, solo quella di partenza e quella di arrivo.
    private var strip: [CraftArea] = CraftArea.allCases
    private var fast: CADisplayLink?

    init(_ area: CraftArea) {
        self.area = area
        super.init(frame: .zero)
        clipsToBounds = true; backgroundColor = .clear
        for v in [band, headBox, rowBox, trace] { v.backgroundColor = .clear; v.isUserInteractionEnabled = false; addSubview(v) }
        band.accessibilityElementsHidden = true; rowBox.accessibilityElementsHidden = true; headBox.clipsToBounds = true
        band.layer.mask = rim; rowBox.layer.mask = cut
        model.setHead = { [weak self] in self?.setHead($0, $1) }
        model.setRow = { [weak self] in self?.setRow($0, $1, $2) }
        // Una sezione mai aperta può dire dove sta la sua fila quando il dito è già partito.
        model.rowFound = { [weak self] in
            guard let self, self.dragging, self.model.moving else { return }
            self.place(); self.show(self.q)
        }
        model.heightsChanged = { [weak self] in
            guard let self, self.started else { return }
            self.lay()
            if !self.model.moving { self.show(self.q) }
        }
    }
    required init?(coder: NSCoder) { nil }

    // MARK: Pagine

    /// La prima volta che il contenitore è sullo schermo.
    func start() {
        guard !started else { return }
        started = true
        #if DEBUG
        PhoneDeckCheck.deck = self
        #endif
        for a in CraftArea.allCases { let f = host(AnyView(DeckFill(area: a)), bare: true).view; fills[a] = f; band.addSubview(f) }
        prepare(area)
        rest(notify: false)
    }
    func isReady(_ a: CraftArea) -> Bool { pages[a] != nil }
    /// Costruisce una sezione e la tiene pronta fuori dallo schermo.
    func prepare(_ a: CraftArea) {
        guard started, pages[a] == nil else { return }
        let v = host(content(a), bare: false).view
        pages[a] = v; owners[a] = keep.last as? UIViewController; insertSubview(v, belowSubview: headBox)
        size(v, bounds.size); v.transform = CGAffineTransform(translationX: a == area ? 0 : at(a) < at(area) ? -width : width, y: 0)
        hush(v, a != area)
        if a != area { v.layoutIfNeeded() }   // dove stanno i suoi comandi serve già alla partenza
    }
    /// Le aree della barra. `order` può averne una in più: quella spenta in cui si è entrati da un rimando (il timer in corso, il peso da Salute).
    private var barred: [CraftArea] = CraftArea.allCases
    private var guest: CraftArea?
    /// Un'area spenta ha un posto solo mentre la si guarda: uscendo lo perde.
    private func welcome(_ a: CraftArea) {
        guard started, !order.contains(a) else { return }
        if model.moving { rest(notify: false) }
        guest = a; order = CraftArea.allCases.filter { order.contains($0) || $0 == a }
        pages[a]?.isHidden = false
        strip = order; q = spot(area)
    }
    private func dismissGuest() {
        guard let g = guest, g != area else { return }
        guest = nil
        if !barred.contains(g) { order = barred; pages[g]?.isHidden = true }
    }
    func setOrder(_ bar: [CraftArea]) {
        guard bar != barred else { return }
        barred = bar
        if let g = guest, bar.contains(g) || g != area { guest = nil }
        let o = CraftArea.allCases.filter { bar.contains($0) || $0 == guest }
        order = o
        // Chi non è più nella barra non ha un posto: la sua pagina, trasparente, resterebbe sopra Oggi.
        for (k, v) in pages { v.isHidden = !o.contains(k) }
        let gone = !o.contains(area)
        if gone { area = .today; prepare(.today) }
        if started { rest(notify: false) }
        // Fuori dall'aggiornamento della vista: barra e router cambiano stato.
        if gone { DispatchQueue.main.async { [weak self] in guard let self, self.area == .today else { return }; self.heading(.today); self.arrived(.today) } }
    }
    var neighbors: [CraftArea] {
        guard let i = order.firstIndex(of: area) else { return [] }
        return [i - 1, i + 1].filter { order.indices.contains($0) }.map { order[$0] }
    }
    func neighbor(_ dir: Int) -> CraftArea? {
        guard canDrag(), let i = order.firstIndex(of: area), order.indices.contains(i + dir) else { return nil }
        return order[i + dir]
    }

    private var width: CGFloat { max(bounds.width, 1) }
    private func at(_ a: CraftArea) -> Int { CraftArea.allCases.firstIndex(of: a) ?? 0 }
    private func spot(_ a: CraftArea) -> CGFloat { CGFloat(strip.firstIndex(of: a) ?? 0) }
    private var end: CGFloat { CGFloat(strip.count - 1) }

    // MARK: Dito

    /// Il dito prende le pagine, anche al volo mentre si stanno assestando: si riparte da dove sono.
    func grab() {
        guard started else { return }
        if CraftMotion.reduced {   // la pagina non segue il dito: al rilascio si dissolve nell'altra
            dragging = true; grabbedAt = spot(area); q = grabbedAt; neighbors.forEach(prepare)
            return
        }
        let here = shown()
        halt()
        dragging = true; grabbedAt = here
        neighbors.forEach(prepare)
        depart()
        show(here)
    }
    /// `x`: di quanto si è spostato il dito da quando ha preso le pagine.
    func drag(_ x: CGFloat) {
        guard dragging else { return }
        let c = spot(area)
        let now = min(max(grabbedAt - x / width, max(0, min(grabbedAt, c - 1))), min(end, max(grabbedAt, c + 1)))
        if CraftMotion.reduced { q = now } else { show(now) }
    }
    /// Il dito si stacca: si passa alla vicina o si torna. `velocity` in punti al secondo, positiva verso destra.
    func release(velocity: CGFloat, finished: Bool = true) {
        guard dragging else { return }
        dragging = false
        let d = q - spot(area), dir: CGFloat = d < 0 ? -1 : 1, out = abs(d), speed = -velocity * dir
        let go = finished && out > 0 && speed > -200 && (out > 0.4 || speed > 450)
        if CraftMotion.reduced {
            guard go else { return }
            dissolve { self.area = self.strip[Int(self.spot(self.area) + dir)]; self.heading(self.area); self.rest() }
            return
        }
        if go { area = strip[Int(spot(area) + dir)]; heading(area); quiet() }
        let left = abs(spot(area) - q) * width
        run(speed: left > 1 ? min(12, max(0, go ? speed : -speed) / left) : 0)
    }

    // MARK: Barra e rimandi

    func go(_ a: CraftArea) {
        heading(a)
        guard started, a != area else { area = a; return }
        welcome(a)
        let here = shown(), right = at(a) > at(area)
        halt(); dragging = false
        area = a
        prepare(a)
        guard !CraftMotion.off else { rest(); return }
        if CraftMotion.reduced { dissolve { self.rest() }; return }
        pages[a]?.setNeedsLayout(); pages[a]?.layoutIfNeeded()
        q = here
        if !strip.contains(a) || abs(spot(a) - here) > 1 {
            // Una sezione lontana si mette subito accanto a quelle che si vedono adesso, senza far passare le altre.
            let low = here.rounded(.down), seen = strip[Int(low)...Int(here.rounded(.up))].filter { $0 != a }
            strip = right ? seen + [a] : [a] + seen
            q = right ? here - low : 1 + here - low
        }
        depart()
        show(q)
        CATransaction.flush()   // la partenza va sullo schermo prima di animare: se no la pagina che entra parte da com'era
        run()
    }

    // MARK: Stato

    private func depart() {
        turn += 1
        place()
        if !model.moving { model.moving = true }
        quiet()
        // Finché qualcosa si muove si chiede allo schermo il passo massimo.
        if fast == nil {
            let l = CADisplayLink(target: Tick(), selector: #selector(Tick.step))
            l.preferredFrameRateRange = Self.pace
            l.add(to: .main, forMode: .common); fast = l
        }
    }
    /// La voce e i tocchi vanno solo alla sezione in cui si è.
    private func quiet() {
        for (k, v) in pages { hush(v, k != area) }
        for (k, h) in heads { h.view.accessibilityElementsHidden = k != area }
    }
    /// Ferma dov'è quello che si sta muovendo.
    private func halt() {
        turn += 1
        for v in moved { v.layer.removeAllAnimations() }
        rim.removeAllAnimations(); cut.removeAllAnimations()
    }
    /// Tutto fermo e al suo posto.
    private func rest(notify: Bool = true) {
        halt(); dragging = false
        dismissGuest()
        strip = order
        if notify { for (k, v) in pages where k != area { toTop(v) } }   // chi torna su una sezione la ritrova dall'inizio
        fast?.invalidate(); fast = nil
        if model.moving { model.moving = false }
        show(spot(area))
        quiet()
        if notify { arrived(area) }
    }

    // MARK: Posizione

    private struct Scene { var looks: [(x: CGFloat, y: CGFloat, alpha: CGFloat)] = [], high: CGFloat = 0, cut: CGFloat = 0 }
    /// I riquadri cominciano poco sopra il bordo della testata.
    private static let lap: CGFloat = 18
    /// Tutto ciò che si sposta o sfuma, sempre nello stesso ordine: `scene` dice come sta ognuno.
    private var moved: [UIView] {
        CraftArea.allCases.flatMap { k in [pages[k], fills[k], heads[k]?.view, mores[k]?.view].compactMap { $0 } + BandPiece.allCases.compactMap { rows[k]?[$0]?.view } } + [trace, band]
    }
    /// Mette tutto com'è alla posizione `p`.
    private func show(_ p: CGFloat) {
        q = p
        let s = scene(p)
        // Una pagina che scende si allontana dal bordo dello schermo e perderebbe altrettanto margine in alto: il contenuto resterebbe fermo. Glielo si rende.
        for (a, v) in pages {
            guard let i = moved.firstIndex(where: { $0 === v }), let c = owners[a] else { continue }
            let lost = min(max(0, s.looks[i].y), top)
            if c.additionalSafeAreaInsets.top != lost { c.additionalSafeAreaInsets.top = lost }
        }
        for (v, l) in zip(moved, s.looks) { v.transform = CGAffineTransform(translationX: l.x, y: l.y); v.alpha = l.alpha }
        CATransaction.begin(); CATransaction.setDisableActions(true); rim.path = edge(s.high); cut.path = edge(s.cut); CATransaction.commit()
    }
    private func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.5 }

    /// Com'è tutto alla posizione `p`: `a` è la sezione di sinistra, `b` quella di destra, `f` quanto si vede di `b`.
    private func scene(_ p: CGFloat) -> Scene {
        let low = min(max(0, Int(p.rounded(.down))), strip.count - 1), f = p - CGFloat(low)
        let a = strip[low], b = f > 0 ? strip[min(low + 1, strip.count - 1)] : a, moving = model.moving
        let sa = model.spots[a] ?? .init(), sb = model.spots[b] ?? .init()
        // Chi non si vede aspetta sempre dallo stesso lato: se saltasse da uno all'altro, durante l'animazione attraverserebbe lo schermo.
        func x(_ k: CraftArea) -> CGFloat { strip.firstIndex(of: k).map { min(1, max(-1, CGFloat($0) - p)) * width } ?? width }
        // Prima metà: il vecchio svanisce. Seconda metà: compare il nuovo.
        let out = max(0, 1 - 2 * f), into = max(0, 2 * f - 1)

        // Fin dove arriva il colore. Oggi scorsa oltre la fascia non ne ha.
        func bottom(_ k: CraftArea, _ s: SectionSwipe.Spot) -> CGFloat {
            if k == .today { return (s.band ?? 0) > 0 ? top + s.band! : 0 }
            return top + (moving ? max(height(k), s.band ?? 0) : height(k))
        }
        let ea = bottom(a, sa), eb = bottom(b, sb)
        let mix: CGFloat = ea <= 0 ? 1 : eb <= 0 ? 0 : f, high = ea + (eb - ea) * f

        let level = same(sa.title, sb.title)
        let lifted = model.lifted, joined = lifted.contains(a) && lifted.contains(b) && same(sa.row ?? -1, sb.row ?? -2)
        let noted = joined && sa.noted && sb.noted
        func still(_ piece: BandPiece) -> Bool {
            guard let u = sa.pieces[piece], let v = sb.pieces[piece] else { return false }
            return same(u.minX, v.minX) && same(u.width, v.width)
        }
        var s = Scene()
        for k in CraftArea.allCases {
            if pages[k] != nil { s.looks.append((x(k), a == b ? 0 : k == a ? high - ea : k == b ? high - eb : 0, 1)) }
            if fills[k] != nil {
                // Quella sotto resta piena e quella sopra sfuma: così il fondo non traspare mai.
                let v: CGFloat = a == b ? (k == a ? 1 : 0) : k == a ? (at(a) < at(b) ? 1 : 1 - mix) : k == b ? (at(b) < at(a) ? 1 : mix) : 0
                s.looks.append((0, 0, v))
            }
            if heads[k] != nil {
                if k != a && k != b || k == .today && !moving { s.looks.append((0, 0, 0)) }
                else if a == b { s.looks.append((0, 0, 1)) }
                else if level { s.looks.append(k == a ? (-24 * min(1, 2 * f), 0, out) : (24 * min(1, 2 - 2 * f), 0, into)) }
                else { s.looks.append((0, 0, k == a ? out : into)) }
            }
            if mores[k] != nil {
                // Con la nota aperta di qua e di là il campo è lo stesso: si passa dall'uno all'altro senza che sparisca.
                let v: CGFloat = !moving || k != a && k != b || !lifted.contains(k) ? 0 : a == b ? 1 : noted ? (k == a ? 1 - f : f) : k == a ? out : into
                s.looks.append((0, 0, v))
            }
            for piece in BandPiece.allCases where rows[k]?[piece] != nil {
                if !moving || k != a && k != b || !lifted.contains(k) { s.looks.append((0, 0, 0)) }
                else if a == b { s.looks.append((0, 0, 1)) }
                else if joined, piece != .rest, still(piece) { s.looks.append((0, 0, k == a ? 1 : 0)) }
                else { s.looks.append((0, 0, k == a ? out : into)) }
            }
        }
        s.looks.append((p, 0, 1)); s.looks.append((0, 0, a == b && a == .today && !moving ? 0 : 1))
        // Dove niente sale sulla testata, nota e schede si vedono fino al suo bordo.
        let la = sa.climbs ? Self.lap : 0, lb = sb.climbs ? Self.lap : 0
        s.high = high; s.cut = high - (la + (lb - la) * f)
        return s
    }

    /// Il bordo del colore: uno solo, dritto, con gli angoli tondi, all'altezza `high`.
    private func edge(_ high: CGFloat) -> CGPath {
        let path = CGMutablePath(), w = width
        path.move(to: .zero)
        for (x, lift) in Self.rim(w) {
            path.addLine(to: CGPoint(x: x, y: max(0, high - lift)))
        }
        path.addLine(to: CGPoint(x: w, y: 0)); path.closeSubpath()
        return path
    }
    /// I punti del bordo e di quanto lo alzano gli angoli: la curva continua di raggio 23, la stessa delle fasce nelle pagine.
    private static var rims: [CGFloat: [(CGFloat, CGFloat)]] = [:]
    private static func rim(_ w: CGFloat) -> [(CGFloat, CGFloat)] {
        if let r = rims[w] { return r }
        let r: CGFloat = 23, c: [[(CGFloat, CGFloat)]] = [
            [(0, 1.52866483), (0, 1.08849299), (0, 0.86840701), (0.07491100, 0.63149399)],
            [(0.07491100, 0.63149399), (0.16905899, 0.37282392), (0.37282392, 0.16905899), (0.63149399, 0.07491100)],
            [(0.63149399, 0.07491100), (0.86840694, 0), (1.08849296, 0), (1.52866471, 0)]]
        var corner: [(CGFloat, CGFloat)] = []
        for k in c { for i in 0..<16 {
            let t = CGFloat(i) / 16, u = 1 - t, m = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
            corner.append((r * (m.0 * k[0].0 + m.1 * k[1].0 + m.2 * k[2].0 + m.3 * k[3].0), r * (m.0 * k[0].1 + m.1 * k[1].1 + m.2 * k[2].1 + m.3 * k[3].1)))
        } }
        let flat = stride(from: r * 1.53, to: w - r * 1.53, by: 2).map { ($0, CGFloat(0)) }
        let all = corner + flat + corner.reversed().map { (w - $0.0, $0.1) }
        rims[w] = all
        return all
    }

    // MARK: Movimento

    private static let pace = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    /// Da dove si è fino alla sezione scelta, con la molla di «Nota +» (`DeskMotion.reflow`: risposta 0,40, smorzamento 0,88). Ogni pezzo riceve il suo percorso già scritto e lo esegue il sistema.
    private func run(speed: CGFloat = 0) {
        let to = spot(area), from = q, mine = turn
        guard !CraftMotion.off, from != to else { rest(); return }
        let slow = DeskMotion.slow, time = 0.52 * slow, w = 2 * Double.pi / (0.40 * slow), v = Double(speed) / slow
        let steps = Int((0.52 * 120).rounded()), damp = 0.88 * w, wave = w * (1 - 0.88 * 0.88).squareRoot()
        let scenes: [Scene] = (0...steps).map { i in
            let t = time * Double(i) / Double(steps)
            // Il rimbalzo di quella molla sarebbe di un punto: oltre l'arrivo non c'è una pagina, quindi si ferma lì.
            return scene(i == steps ? to : from + (to - from) * CGFloat(min(1, 1 - exp(-damp * t) * (cos(wave * t) + (damp - v) / wave * sin(wave * t)))))
        }
        func film(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
            let k = CAKeyframeAnimation(keyPath: key)
            k.values = values; k.duration = time; k.preferredFrameRateRange = Self.pace
            return k
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.turn == mine else { return }
            self.rest()
        }
        show(to)
        for (i, m) in moved.enumerated() {
            let first = scenes[0].looks[i]
            if scenes.contains(where: { $0.looks[i].x != first.x }) { m.layer.add(film("transform.translation.x", scenes.map { $0.looks[i].x }), forKey: "x") }
            if scenes.contains(where: { $0.looks[i].y != first.y }) { m.layer.add(film("transform.translation.y", scenes.map { $0.looks[i].y }), forKey: "y") }
            if scenes.contains(where: { $0.looks[i].alpha != first.alpha }) { m.layer.add(film("opacity", scenes.map { $0.looks[i].alpha }), forKey: "alpha") }
        }
        if scenes.contains(where: { $0.high != scenes[0].high }) {
            rim.add(film("path", scenes.map { edge($0.high) }), forKey: "path"); cut.add(film("path", scenes.map { edge($0.cut) }), forKey: "path")
        }
        CATransaction.commit()
    }
    /// Dove si vedono davvero le pagine, anche a metà di un'animazione.
    private func shown() -> CGFloat {
        guard model.moving, trace.layer.animation(forKey: "x") != nil, let l = trace.layer.presentation() else { return model.moving ? q : spot(area) }
        return min(max(l.affineTransform().tx, 0), end)
    }

    // MARK: Titolo e comandi

    private func setHead(_ a: CraftArea, _ title: AnyView) {
        if let h = heads[a] { h.show(dress(a, title)); return }
        let h = host(dress(a, title), bare: true)
        heads[a] = h; headBox.addSubview(h.view)
        added()
    }
    private func setRow(_ a: CraftArea, _ row: AnyView, _ more: AnyView) {
        let old = rows[a], m = dress(a, AnyView(more.environment(\.deskBandCopy, .rest)))
        if let h = mores[a] { h.show(m) } else { let h = host(m, bare: true); mores[a] = h; rowBox.addSubview(h.view) }
        for p in BandPiece.allCases {
            let v = dress(a, AnyView(row.environment(\.deskBandCopy, p)))
            if let h = old?[p] { h.show(v); continue }
            let h = host(v, bare: true)
            rows[a, default: [:]][p] = h; rowBox.addSubview(h.view)
        }
        if old == nil { added() }
    }
    private func added() {
        lay()
        if model.moving { place() }
        if !model.moving || dragging { show(q) }
        quiet()
        warm?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.warmUp() }
        warm = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    private var warm: DispatchWorkItem?
    /// A pagine ferme si prepara tutto per la prima partenza, che altrimenti costa tre fotogrammi: posizioni, disposizione e disegno delle copie.
    private func warmUp() {
        guard !model.moving, !dragging else { return }
        place()
        for v in heads.values.map(\.view) + mores.values.map(\.view) + rows.values.flatMap({ $0.values.map(\.view) }) { v.layoutIfNeeded(); v.layer.displayIfNeeded() }
    }
    private func height(_ a: CraftArea) -> CGFloat { model.heights[a] ?? 68 }
    /// Altezza della barra di stato. Sotto un'altra schermata il contenitore è fuori dalla finestra e direbbe zero: vale l'ultima buona.
    private var top: CGFloat = 0

    /// Alla partenza: titoli e comandi del contenitore vanno dove li ha la pagina.
    private func place() {
        var up: Set<CraftArea> = []
        for (a, s) in model.spots {
            guard let y = s.row, rows[a] != nil else { continue }
            // Sotto il titolo fermo la fila si taglia: allora resta nella pagina. Lo stesso se scorre di lato e non è all'inizio.
            if a == .today || y >= height(a) - 26.5, (s.pieces[.note]?.minX ?? 0) > -0.5 { up.insert(a) }
            for h in rows[a]!.values { put(h.view, CGRect(x: 0, y: top + y, width: width, height: DeskTouch.least)) }
            if let h = mores[a] { let from = y + DeskTouch.least + 12; put(h.view, CGRect(x: 0, y: top + from, width: width, height: max(1, (s.band ?? from) - from))) }
        }
        if up != model.lifted { model.lifted = up }
        for (a, h) in heads { put(h.view, CGRect(x: 0, y: top + (a == .today ? model.spots[a]?.title ?? 0 : 0), width: width, height: height(a))) }
    }
    private func lay() {
        let h = max(bounds.height, 1), all = CGRect(x: 0, y: 0, width: width, height: h)
        band.frame = all; rim.frame = all; cut.frame = all; rowBox.frame = all
        for f in fills.values { put(f, all) }
        headBox.frame = CGRect(x: 0, y: 0, width: width, height: top + (CraftArea.allCases.map(height).max() ?? 68))
        for (a, v) in heads where a != .today || !model.moving { put(v.view, CGRect(x: 0, y: top, width: width, height: height(a))) }
    }
    private func relayout() {
        guard started, bounds.width > 1 else { return }
        if window != nil { top = safeAreaInsets.top }
        for v in pages.values { size(v, bounds.size) }
        lay()
        if !model.moving { rest(notify: false) }
    }

    private final class Tick: NSObject { @objc func step() {} }

    #if DEBUG
    /// Per le prove: dove sta e quanto si vede ogni pezzo della testata, e a che altezza sono le pagine.
    /// Quanto è alta la testata, e di quanto è spostata in verticale la pagina di una sezione.
    var high: CGFloat { rim.path?.boundingBox.maxY ?? 0 }
    /// Nulla se la pagina è fuori dallo schermo.
    func lift(_ a: CraftArea) -> CGFloat? { pages[a].flatMap { abs($0.transform.tx) < width - 0.5 ? $0.transform.ty : nil } }
    /// Il margine in alto che il contenuto di quella pagina vede davvero: se cambia, il contenuto non segue la testata.
    func margin(_ a: CraftArea) -> CGFloat? { pages[a].flatMap { v in v.layoutIfNeeded(); return abs(v.transform.tx) < width - 0.5 ? v.safeAreaInsets.top : nil } }
    /// Quanti titoli si vedono: mai due insieme.
    var titles: Int { heads.values.filter { $0.view.alpha > 0.004 }.count }
    var marks: [String] {
        func m(_ n: String, _ v: UIView) -> String? { v.alpha < 0.004 ? nil : String(format: "%@ x %.2f y %.2f alfa %.3f", n, v.frame.minX, v.frame.minY, v.alpha) }
        return CraftArea.allCases.flatMap { k in
            [heads[k].flatMap { m("titolo \(k.rawValue)", $0.view) }, mores[k].flatMap { m("~\(k.rawValue)", $0.view) }, pages[k].flatMap { abs($0.frame.minX) < width ? m("pagina \(k.rawValue)", $0) : nil }].compactMap { $0 }
                + BandPiece.allCases.compactMap { p in rows[k]?[p].flatMap { m("comandi \(k.rawValue) \(p)", $0.view) } }
        }
    }
    #endif

    override func layoutSubviews() { super.layoutSubviews(); relayout() }
    override func didMoveToWindow() { super.didMoveToWindow(); setNeedsLayout() }
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); relayout() }

    /// Le sezioni lette da VoiceOver: prima la testata, poi la pagina.
    override var accessibilityElements: [Any]? {
        get { area == .today ? pages[area].map { [$0] } : pages[area].map { [headBox, $0] } }
        set {}
    }
    private func host(_ view: AnyView, bare: Bool) -> Hosted {
        let c = UIHostingController(rootView: view)
        if bare { c.safeAreaRegions = []; c.view.isUserInteractionEnabled = false }
        c.view.backgroundColor = .clear
        if let owner {
            owner.addChild(c)
            DispatchQueue.main.async { c.didMove(toParent: owner) }   // quando la vista è al suo posto
        }
        keep.append(c)
        return (c.view, { c.rootView = $0 })
    }
    /// Misura e posto senza toccare lo spostamento.
    private func size(_ v: UIView, _ s: CGSize) { put(v, CGRect(origin: .zero, size: s)) }
    private func put(_ v: UIView, _ r: CGRect) {
        if v.bounds.size != r.size { v.bounds.size = r.size }
        let c = CGPoint(x: r.midX, y: r.midY)
        if v.center != c { v.center = c }
    }
    private func hush(_ v: UIView, _ on: Bool) { v.accessibilityElementsHidden = on; v.isUserInteractionEnabled = !on }
    /// «Riduci movimento»: niente si sposta, la sezione di prima svanisce sopra quella nuova.
    private func dissolve(_ change: () -> Void) {
        let old = snapshotView(afterScreenUpdates: false)
        change()
        guard let old else { return }
        old.isUserInteractionEnabled = false; addSubview(old)
        UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
    }
    /// La pagina fuori schermo torna in cima. La prima vista che scorre in verticale, per livelli, è quella della sezione.
    private func toTop(_ page: UIView) {
        var queue = [page]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            if let s = v as? UIScrollView, s.contentSize.width <= s.bounds.width + 1 {
                s.setContentOffset(CGPoint(x: s.contentOffset.x, y: -s.adjustedContentInset.top), animated: false)
                return
            }
            queue += v.subviews
        }
    }
}

/// Una sfumatura già pronta: di lei cambia solo l'opacità.
private struct DeckFill: View {
    let area: CraftArea
    var body: some View { GeometryReader { g in CraftBannerFill(width: g.size.width) { $0 == area ? 1 : 0 } } }
}

struct SectionDeck: UIViewControllerRepresentable {
    let deck: SectionDeckView
    let order: [CraftArea]
    func makeUIViewController(context: Context) -> DeckController { DeckController(deck) }
    func updateUIViewController(_ c: DeckController, context: Context) { deck.setOrder(order) }
}

/// Il dito che passa da una sezione all'altra. È un riconoscitore di UIKit: quando parte annulla il tocco,
/// così trascinando non si preme per sbaglio il pulsante che sta sotto.
final class DeckController: UIViewController, UIGestureRecognizerDelegate {
    private let deck: SectionDeckView
    private lazy var pan: UIPanGestureRecognizer = {
        let g = UIPanGestureRecognizer(target: self, action: #selector(moved))
        g.maximumNumberOfTouches = 1; g.delegate = self
        return g
    }()
    init(_ deck: SectionDeckView) { self.deck = deck; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { nil }
    override func loadView() { deck.owner = self; view = deck }
    override func viewDidLoad() { super.viewDidLoad(); deck.start(); deck.addGestureRecognizer(pan) }

    /// Solo se il movimento è chiaramente orizzontale, c'è una vicina e sotto non c'è qualcosa che scorre da sé.
    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let v = pan.velocity(in: deck), dir = v.x < 0 ? 1 : -1
        guard abs(v.x) > abs(v.y) * 1.4, deck.canDrag() else { return false }
        if deck.model.moving { return true }   // al volo, mentre si assesta
        guard deck.neighbor(dir) != nil else { return false }
        let move = pan.translation(in: deck), now = pan.location(in: deck)
        return !Self.scrollsSideways(deck, CGPoint(x: now.x - move.x, y: now.y - move.y))
    }
    /// C'è qualcosa che si trascina di lato in quel punto (carosello, cursore, interruttore, mappa)? Si guarda l'albero
    /// delle viste e non `hitTest`, che su una pagina SwiftUI può rispondere con la pagina intera.
    private static func scrollsSideways(_ v: UIView, _ p: CGPoint) -> Bool {
        if v.isHidden || v.alpha < 0.01 || v.layer.opacity < 0.01 { return false }
        if v.bounds.contains(p) {
            if v is UISlider || v is UISwitch || v is UISegmentedControl || String(describing: type(of: v)).hasPrefix("MKMap") { return true }
            if let s = v as? UIScrollView, s.isScrollEnabled, s.contentSize.width > s.bounds.width + 1 { return true }
        } else if v.clipsToBounds { return false }
        return v.subviews.contains { scrollsSideways($0, $0.convert(p, from: v)) }
    }
    /// Lo scorrimento verticale aspetta di sapere se il dito va di lato (si decide nei primi punti di movimento).
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let s = other.view as? UIScrollView, other === s.panGestureRecognizer else { return false }
        return s.contentSize.width <= s.bounds.width + 1
    }
    @objc private func moved() {
        switch pan.state {
        case .began: pan.setTranslation(.zero, in: deck); deck.grab()
        case .changed: deck.drag(pan.translation(in: deck).x)
        case .ended, .cancelled, .failed: deck.release(velocity: pan.velocity(in: deck).x, finished: pan.state == .ended)
        default: break
        }
    }
}

#else

/// Sul Mac serve solo a compilare la radice del telefono: una sezione alla volta, senza movimento.
@MainActor
final class SectionDeckView: NSView {
    let model = SectionSwipe()
    private(set) var order: [CraftArea] = CraftArea.allCases
    private(set) var area: CraftArea
    var content: (CraftArea) -> AnyView = { _ in AnyView(EmptyView()) }
    var dress: (CraftArea, AnyView) -> AnyView = { $1 }
    var canDrag: () -> Bool = { true }
    var heading: (CraftArea) -> Void = { _ in }
    var arrived: (CraftArea) -> Void = { _ in }
    var neighbors: [CraftArea] { [] }
    private var page: NSView?
    init(_ area: CraftArea) { self.area = area; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    func start() { if page == nil { open() } }
    func isReady(_ a: CraftArea) -> Bool { true }
    func prepare(_ a: CraftArea) {}
    func setOrder(_ o: [CraftArea]) { order = o }
    func grab() {}
    func drag(_ x: CGFloat) {}
    func release(velocity: CGFloat, finished: Bool = true) {}
    func go(_ a: CraftArea) { heading(a); guard a != area else { return }; area = a; open(); arrived(a) }
    private func open() {
        page?.removeFromSuperview()
        let v = NSHostingView(rootView: content(area)); v.frame = bounds; v.autoresizingMask = [.width, .height]
        addSubview(v); page = v
    }
}
struct SectionDeck: NSViewRepresentable {
    let deck: SectionDeckView
    let order: [CraftArea]
    func makeNSView(context: Context) -> SectionDeckView { deck.start(); return deck }
    func updateNSView(_ v: SectionDeckView, context: Context) { v.setOrder(order) }
}

#endif
