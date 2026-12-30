import Foundation
import simd

// Criteri tecnici: ogni esercizio dichiara misure e limiti. Fuori limite = figura bocciata.

/// Ciò che si misura in un istante.
struct O {
    let s: Skel, b: Build, p: Props, t: Float
    var gripC: V3 { (s.L.grip + s.R.grip) / 2 }
    /// Angolo interno del gomito: 180 = braccio teso.
    func elbow(_ side: Float = 1) -> Float { let a = s.arm(side); return 180 - angle(a.el - a.sh, a.wr - a.el) }
    /// Angolo interno del ginocchio: 180 = gamba tesa, 90 = coscia e stinco ad angolo retto.
    func knee(_ side: Float = 1) -> Float { let l = s.leg(side); return 180 - angle(l.kn - l.hip, l.an - l.kn) }
    /// Angolo interno dell'anca fra busto e coscia: 180 = in piedi dritto.
    func hip(_ side: Float = 1) -> Float { let l = s.leg(side); return angle(l.kn - l.hip, trunkDir) }
    var trunkDir: V3 { normalize(s.chest.pt(V3(0, 20, 0)) - s.pelvis.o) }
    /// Busto dalla verticale (0 = eretto, 90 = orizzontale).
    var trunk: Float { angle(trunkDir, V3(0, 1, 0)) }
    /// Curva della schiena: differenza di inclinazione fra bacino e torace, + = flessa in avanti (gobba), - = inarcata.
    var spine: Float { let x = s.pelvis.r.transpose * s.chest.r.columns.1; return atan2(x.z, x.y) * 180 / .pi }
    /// Stinco dalla verticale.
    func shin(_ side: Float = 1) -> Float { let l = s.leg(side); return angle(l.kn - l.an, V3(0, 1, 0)) }
    /// Coscia rispetto all'orizzontale: 0 = parallela, positivo = ginocchio più alto dell'anca.
    func thigh(_ side: Float = 1) -> Float { let l = s.leg(side), d = normalize(l.kn - l.hip); return asin(max(-1, min(1, d.y))) * 180 / .pi }
    /// Ginocchio rispetto alla punta del piede, visto di fronte (gradi): 0 = nella stessa direzione.
    func kneeTrack(_ side: Float = 1) -> Float {
        let l = s.leg(side); var k = l.kn - l.an, f = l.foot.r.columns.1; k.y = 0; f.y = 0
        return knee(side) > 154 || length(k) < 5 ? 0 : angle(k, f)
    }
    /// Braccio rispetto al fianco: 0 = lungo il corpo, 90 = perpendicolare al busto, 180 = in alto.
    func armLift(_ side: Float = 1) -> Float { let a = s.arm(side); return angle(a.el - a.sh, -s.chest.r.columns.1) }
    /// Direzione del braccio attorno al busto: 0 = di lato, 90 = davanti, -90 = dietro.
    func armFront(_ side: Float = 1) -> Float { let a = s.arm(side), d = s.chest.r.transpose * (a.el - a.sh); return atan2(d.z, d.x * side) * 180 / .pi }
    /// Avambraccio dalla verticale.
    func forearm(_ side: Float = 1) -> Float { let a = s.arm(side); return min(angle(a.wr - a.el, V3(0, 1, 0)), angle(a.wr - a.el, V3(0, -1, 0))) }
    func wrist(_ side: Float = 1) -> Float { let a = s.arm(side); return angle(a.grip - a.wr, a.wr - a.el) }
    /// Presa rispetto alla larghezza delle spalle (acromion).
    var gripWidth: Float { abs(s.L.grip.x - s.R.grip.x) / Dim.biacromial }
    /// Distanza fra una superficie sferica (raggio r, centro c) e le parti del corpo indicate: 0 = a contatto, negativo = dentro.
    func gap(_ c: V3, _ r: Float, _ g: Set<Int32>) -> Float { bodyDist(b, c, groups: g) - r }
    /// Punto del torace in coordinate del torace (x lato, y verso la testa, z davanti). Clavicole y≈21, capezzoli ≈7,5, fine sterno ≈4.
    func onChest(_ p: V3) -> V3 { s.chest.r.transpose * (p - s.chest.o) }
    var headTilt: Float { angle(s.head.r.columns.1, s.chest.r.columns.1) }
    /// Mento.
    var chin: V3 { s.head.pt(V3(0, 7, 8)) }
    /// Baricentro del corpo (percentuali di Winter) con l'eventuale carico.
    func com(_ load: Float, _ at: V3) -> V3 {
        let M: Float = 75; var c = V3(0, 0, 0), m: Float = 0
        func add(_ p: V3, _ k: Float) { c += p * k; m += k }
        add(s.head.pt(V3(0, 14, 1)), M * 0.081)
        add(s.pelvis.pt(V3(0, 4, 0)), M * 0.142); add(s.lumbar.pt(V3(0, 6, 0)), M * 0.139); add(s.chest.pt(V3(0, 11, 0)), M * 0.216)
        for i: Float in [1, -1] {
            let a = s.arm(i), l = s.leg(i)
            add(lerp(a.sh, a.el, 0.44), M * 0.028); add(lerp(a.el, a.grip, 0.55), M * 0.022)
            add(lerp(l.hip, l.kn, 0.43), M * 0.1); add(lerp(l.kn, l.an, 0.43), M * 0.0465); add(l.foot.pt(V3(0, 5, -4)), M * 0.0145)
        }
        add(at, load); return c / m
    }
}

/// Un criterio. `t` = istante (0 inizio, 1 fine); nil = tutta la corsa (vale il caso peggiore).
struct Rule {
    var name: String, t: Float?, lo: Float, hi: Float, f: (O) -> Float
    init(_ name: String, _ t: Float?, _ r: ClosedRange<Float>, _ f: @escaping (O) -> Float) { self.name = name; self.t = t; lo = r.lowerBound; hi = r.upperBound; self.f = f }
}
func observe(_ m: Move, _ t: Float) -> O { let s = solve(m.pose(t)); var b = Build(); b.body(s); return O(s: s, b: b, p: m.props(s, t), t: t) }

struct Verdict { var rows: [String] = [], bad: [String] = [] }
func judge(_ m: Move) -> Verdict {
    var v = Verdict(); let N = m.loop ? 24 : m.oneWay ? max(20, m.frames) : 20
    let all = (0...N).map { observe(m, Float($0) / Float(N)) }
    func row(_ n: String, _ w: String, _ lo: Float, _ hi: Float, _ x: [Float]) {
        let worst = x.max { max(lo - $0, $0 - hi) < max(lo - $1, $1 - hi) }!, ok = worst >= lo && worst <= hi && worst.isFinite
        let span = x.count > 1 ? String(format: "%.1f … %.1f", x.min()!, x.max()!) : String(format: "%.1f", worst)
        v.rows.append("| \(ok ? "ok" : "**NO**") | \(n) | \(w) | \(span) | " + String(format: "%.1f … %.1f |", lo, hi))
        if !ok { v.bad.append("\(m.id) · \(n) (\(w)): \(span), ammesso \(lo) … \(hi)") }
    }
    for r in m.rules {
        if let t = r.t { row(r.name, t == 0 ? "inizio" : t == 1 ? "fine" : String(format: "t %.2f", t), r.lo, r.hi, [r.f(observe(m, t))]) }
        else { row(r.name, "tutta la corsa", r.lo, r.hi, all.map(r.f)) }
    }
    if m.rules.count < 4 { v.bad.append("\(m.id) · meno di 4 criteri tecnici dichiarati") }
    // --- controlli validi per tutti
    if let kg = m.load {      // equilibrio: baricentro sopra i piedi
        let x = all.map { o -> Float in
            let c = o.com(kg, m.loadAt?(o.s) ?? o.gripC)
            var z0: Float = 1e4, z1: Float = -1e4
            for i: Float in [1, -1] { for y: Float in [-6, 17] { let q = o.s.leg(i).foot.pt(V3(0, y, -Dim.ankleY)); z0 = min(z0, q.z); z1 = max(z1, q.z) } }
            return (c.z - z0) / (z1 - z0) * 100
        }
        row("equilibrio: baricentro fra tallone (0) e punta (100)", "tutta la corsa", 15, 80, x)
    }
    for (o, i) in zip(all, 0...) {
        func bad(_ x: String) { v.bad.append(String(format: "%@ t=%.2f %@", m.id, o.t, x)) }
        for (n, k) in [("mano sin", o.s.L.miss), ("mano des", o.s.R.miss), ("piede sin", o.s.lL.miss), ("piede des", o.s.lR.miss)] where k > 0.4 { bad("\(n) non arriva: \(k) cm") }
        for (n, l) in [("sin", o.s.lL), ("des", o.s.lR)] { let y = [V3(0, 17, -Dim.ankleY), V3(0, -6, -Dim.ankleY)].map { l.foot.pt($0).y }.min()!; if y < -0.5 { bad("piede \(n) sotto il pavimento: \(y)") } }
        let inside = intrusion(o.b, o.p); if inside > 0.6 { bad("attrezzo dentro il corpo di \(inside) cm") }
        for i: Float in [1, -1] {
            let a = o.s.arm(i)
            for f: Float in [0.35, 0.7, 1] { let d = bodyDist(o.b, lerp(a.el, a.wr, f), groups: [G.torso, G.head]); if d < 0.5 { bad("avambraccio dentro busto o testa: \(d)"); break } }
            let h = o.hip(i); if h < 24 { bad("anca piegata oltre il possibile: \(h)") }
            let k = o.knee(i); if k < 20 { bad("ginocchio piegato oltre il possibile: \(k)") }
            let e = o.elbow(i); if e < 28 { bad("gomito piegato oltre il possibile: \(e)") }
        }
        for q in o.p.prims where q.kind == 0 || q.kind == 2 { let y = min(q.a.y, q.b.y); if y < -0.5 { bad("attrezzo sotto il pavimento: \(y)") } }
        guard i > 0 else { continue }
        let l = all[i - 1]
        for (n, a, c) in [("gomito sin", l.s.L.el, o.s.L.el), ("gomito des", l.s.R.el, o.s.R.el), ("ginocchio sin", l.s.lL.kn, o.s.lL.kn), ("ginocchio des", l.s.lR.kn, o.s.lR.kn), ("mano sin", l.s.L.grip, o.s.L.grip), ("testa", l.s.head.o, o.s.head.o)] where length(a - c) > (m.loop ? 34 : 18) { bad("scatto di \(n): \(length(a - c)) cm") }
        for (n, a, c) in [("sin", l.s.L, o.s.L), ("des", l.s.R, o.s.R)] { let w = angle(a.up.r.columns.2, c.up.r.columns.2); if w > 22 { bad("il braccio \(n) ruota di \(w) gradi in un passo") } }
        if !m.feetMove { for (a, c) in [(l.s.lL, o.s.lL), (l.s.lR, o.s.lR)] where length(a.an - c.an) > 0.4 && a.an.y < 12 { bad("il piede scivola di \(length(a.an - c.an)) cm") } }
    }
    return v
}
