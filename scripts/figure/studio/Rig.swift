import Foundation
import simd

// Scheletro delle figure (cm). Y in alto, la persona guarda verso +Z, la sua sinistra è +X.
// Mani e piedi sono vincoli: si danno i punti, le articolazioni si calcolano.

typealias V3 = SIMD3<Float>
typealias M3 = simd_float3x3
func rad(_ d: Float) -> Float { d * .pi / 180 }
func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
func lerp(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
/// Direzioni: passa per la sfera, non per la corda.
func slerpDir(_ a: V3, _ b: V3, _ t: Float) -> V3 {
    let u = normalize(a), v = normalize(b), c = max(-1, min(1, dot(u, v))), w = acos(c)
    if w < 0.001 { return u }
    return normalize(u * (sin((1 - t) * w) / sin(w)) + v * (sin(t * w) / sin(w)))
}
func rotX(_ d: Float) -> M3 { M3(simd_quatf(angle: rad(d), axis: V3(1, 0, 0))) }
func rotY(_ d: Float) -> M3 { M3(simd_quatf(angle: rad(d), axis: V3(0, 1, 0))) }
func rotZ(_ d: Float) -> M3 { M3(simd_quatf(angle: rad(d), axis: V3(0, 0, 1))) }
/// Direzione nel piano sagittale: 0 = giù, 90 = avanti, 180 = su, -90 = indietro; `out` apre verso l'esterno del lato.
func dirS(_ deg: Float, out: Float = 0, side: Float = 1) -> V3 {
    let r = rad(deg), o = rad(out)
    return normalize(V3(sin(o) * side, -cos(r) * cos(o), sin(r) * cos(o)))
}

enum Dim {
    static let ua: Float = 29, fa: Float = 25.5, grip: Float = 7.5
    static let th: Float = 44, sh: Float = 41, ankleY: Float = 8.2
    static let hipX: Float = 9.2, shX: Float = 18.2
    static let biacromial: Float = 40        // fra gli acromion: circa 2 cm per lato oltre il centro della spalla
    static let hipY: Float = Dim.ankleY + Dim.sh + Dim.th
}

enum Arm {
    case grip(V3, pole: V3)              // il centro del pugno sta sul punto
    case palm(V3, pole: V3, hand: V3)    // il polso sta sul punto, la mano aperta punta verso `hand`
    case fist(V3, pole: V3, hand: V3)    // il polso sta sul punto, il pugno chiuso punta verso `hand` (flessione del polso)
    case fk(V3, V3)                      // direzioni di braccio e avambraccio, pugno
    case fkOpen(V3, V3, V3)              // idem, mano aperta con la sua direzione
}
enum Leg {
    case ik(V3, pole: V3, toe: V3)       // caviglia, verso del ginocchio, verso della punta
    case track(V3, toe: V3)              // piede piatto; il ginocchio si apre nella direzione della punta
    case fk(V3, V3, V3)                  // coscia, stinco, punta
}

struct Pose {
    var root = V3(0, Dim.hipY - 0.6, 0)
    var pitch: Float = 0, roll: Float = 0, yaw: Float = 0
    var lum = V3(0, 0, 0), tho = V3(0, 0, 0)          // x = flessione avanti, y = torsione, z = inclinazione
    var neck = V3(0, 0, 0)
    var shrug: Float = 0, protract: Float = 0
    var shrugR: Float? = nil
    var armL: Arm = .fk(dirS(2, out: 8, side: 1), dirS(10, out: 3, side: 1))
    var armR: Arm = .fk(dirS(2, out: 8, side: -1), dirS(10, out: 3, side: -1))
    var legL: Leg = .ik(V3(Dim.hipX, Dim.ankleY, 0), pole: V3(0.12, 0, 1), toe: V3(0.14, 0, 1))
    var legR: Leg = .ik(V3(-Dim.hipX, Dim.ankleY, 0), pole: V3(-0.12, 0, 1), toe: V3(-0.14, 0, 1))
    var gripAxisL: V3? = nil, gripAxisR: V3? = nil    // asse dell'impugnatura
    mutating func arms(_ f: (Float) -> Arm) { armL = f(1); armR = f(-1) }
    mutating func legs(_ f: (Float) -> Leg) { legL = f(1); legR = f(-1) }
    mutating func grips(_ f: (Float) -> V3) { gripAxisL = f(1); gripAxisR = f(-1) }
}

struct Frame3 {
    var o = V3(0, 0, 0); var r = matrix_identity_float3x3
    func pt(_ p: V3) -> V3 { o + r * p }
    func dir(_ d: V3) -> V3 { r * d }
}

struct ArmS { var sh = V3(), el = V3(), wr = V3(), grip = V3(); var up = Frame3(), fo = Frame3(), hand = Frame3(); var open = false; var miss: Float = 0 }
struct LegS { var hip = V3(), kn = V3(), an = V3(); var th = Frame3(), sh = Frame3(), foot = Frame3(); var miss: Float = 0 }

struct Skel {
    var pelvis = Frame3(), lumbar = Frame3(), chest = Frame3(), head = Frame3()
    var L = ArmS(), R = ArmS(), lL = LegS(), lR = LegS()
    func arm(_ s: Float) -> ArmS { s > 0 ? L : R }
    func leg(_ s: Float) -> LegS { s > 0 ? lL : lR }
}

func perp(_ v: V3, _ axis: V3, _ alt: V3) -> V3 {
    var p = v - axis * dot(v, axis)
    if length(p) < 0.05 { p = alt - axis * dot(alt, axis) }
    if length(p) < 0.05 { p = V3(0.3, 0.5, 0.8) - axis * dot(V3(0.3, 0.5, 0.8), axis) }
    return normalize(p)
}
/// Sistema di un osso: y verso la fine, z verso `front`.
func boneFrame(_ a: V3, _ b: V3, front: V3, alt: V3 = V3(0, 0, 1)) -> Frame3 {
    let y = normalize(b - a), z = perp(front, y, alt), x = cross(y, z)
    return Frame3(o: a, r: M3(columns: (x, y, z)))
}
func ik2(_ a: V3, _ t: V3, _ l1: Float, _ l2: Float, _ pole: V3) -> (V3, V3, Float) {
    let v = t - a; let d0 = length(v)
    let d = min(max(d0, abs(l1 - l2) + 0.5), l1 + l2 - 0.02)
    let u = d0 > 0.001 ? v / d0 : V3(0, -1, 0)
    let c = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
    let h = max(0, l1 * l1 - (c * l1) * (c * l1)).squareRoot()
    let p = perp(pole, u, V3(0, 0, 1))
    return (a + u * (c * l1) + p * h, a + u * d, abs(d0 - d))
}

func solve(_ p: Pose) -> Skel {
    var s = Skel()
    func e(_ v: V3) -> M3 { rotY(v.y) * rotZ(v.z) * rotX(v.x) }
    s.pelvis = Frame3(o: p.root, r: rotY(p.yaw) * rotZ(p.roll) * rotX(p.pitch))
    s.lumbar = Frame3(o: s.pelvis.pt(V3(0, 11, -1)), r: s.pelvis.r * e(p.lum))
    s.chest = Frame3(o: s.lumbar.pt(V3(0, 17, 0)), r: s.lumbar.r * e(p.tho))
    s.head = Frame3(o: s.chest.pt(V3(0, 26, -1.5)), r: s.chest.r * e(p.neck))
    func arm(_ spec: Arm, _ side: Float, _ grip: V3?) -> ArmS {
        var a = ArmS()
        let sg = side < 0 ? (p.shrugR ?? p.shrug) : p.shrug
        var lift: Float = 0
        for _ in 0..<3 {
            a.sh = s.chest.pt(V3(side * (Dim.shX - lift * 1.8), 20.5 + sg + lift * 4.2, -1 + p.protract))
            var pole = V3(0, 0, -1)
            var hand = V3(0, -1, 0)
            switch spec {
            case .grip(let t, let pl):
                let (j, w, m) = ik2(a.sh, t, Dim.ua, Dim.fa + Dim.grip, pl)
                a.el = j; let f = normalize(w - j); a.wr = j + f * Dim.fa; a.grip = w; pole = pl; hand = f; a.miss = m
            case .palm(let t, let pl, let h):
                let (j, w, m) = ik2(a.sh, t, Dim.ua, Dim.fa, pl)
                a.el = j; a.wr = w; hand = normalize(h); a.grip = w + hand * Dim.grip; pole = pl; a.open = true; a.miss = m
            case .fist(let t, let pl, let h):
                let (j, w, m) = ik2(a.sh, t, Dim.ua, Dim.fa, pl)
                a.el = j; a.wr = w; hand = normalize(h); a.grip = w + hand * Dim.grip; pole = pl; a.miss = m
            case .fk(let u, let f):
                a.el = a.sh + normalize(u) * Dim.ua; hand = normalize(f); a.wr = a.el + hand * Dim.fa; a.grip = a.wr + hand * Dim.grip
                pole = normalize(u) - normalize(f); if length(pole) < 0.12 { pole = s.chest.dir(V3(side * 0.3, 0, -1)) }
            case .fkOpen(let u, let f, let h):
                a.el = a.sh + normalize(u) * Dim.ua; a.wr = a.el + normalize(f) * Dim.fa; hand = normalize(h); a.grip = a.wr + hand * Dim.grip
                pole = normalize(u) - normalize(f); if length(pole) < 0.12 { pole = s.chest.dir(V3(side * 0.3, 0, -1)) }
                a.open = true
            }
            let ud = normalize(a.el - a.sh)
            lift = max(0, dot(ud, s.chest.r.columns.1) + 0.15) / 1.15
            // il bicipite guarda dove si piega il gomito: il piano di flessione è sempre definito, anche a braccio teso
            let ax = normalize(a.wr - a.sh), nn = cross(ax, perp(pole, ax, V3(0, 0, 1)))
            a.up = boneFrame(a.sh, a.el, front: cross(ud, nn), alt: s.chest.r.columns.2)
            a.fo = boneFrame(a.el, a.wr, front: cross(normalize(a.wr - a.el), nn), alt: s.chest.r.columns.2)
            let g = grip ?? s.chest.dir(V3(1, 0, 0))
            let y = hand, x = perp(g, y, V3(1, 0, 0))
            a.hand = Frame3(o: a.wr, r: M3(columns: (x, y, cross(x, y))))
        }
        return a
    }
    func leg(_ spec: Leg, _ side: Float) -> LegS {
        var l = LegS()
        l.hip = s.pelvis.pt(V3(side * Dim.hipX, 0, 0))
        var pole = V3(0, 0, 1), toe = V3(0, 0, 1)
        switch spec {
        case .ik(let t, let pl, let tt):
            let (j, w, m) = ik2(l.hip, t, Dim.th, Dim.sh, pl)
            l.kn = j; l.an = w; pole = pl; toe = tt; l.miss = m
        case .track(let t, let tt):
            func off(_ d: Float) -> Float {      // scarto con segno fra ginocchio e punta, visto dall'alto
                let q = rotY(d) * tt, (j, w, _) = ik2(l.hip, t, Dim.th, Dim.sh, q), k = j - w
                return atan2(k.x, k.z) - atan2(tt.x, tt.z)
            }
            var a: Float = -75, b: Float = 75, d: Float = 0
            if off(a) < 0, off(b) > 0 { for _ in 0..<16 { d = (a + b) / 2; if off(d) < 0 { a = d } else { b = d } } }
            let bent = max(0, min(1, (Dim.th + Dim.sh - length(t - l.hip)) / 1.2)); d *= bent      // a gamba tesa il verso è quello della punta
            let pl = rotY(d) * tt, (j, w, m) = ik2(l.hip, t, Dim.th, Dim.sh, pl)
            l.kn = j; l.an = w; pole = pl; toe = tt; l.miss = m
        case .fk(let t, let sh, let tt):
            l.kn = l.hip + normalize(t) * Dim.th; l.an = l.kn + normalize(sh) * Dim.sh; toe = tt
            pole = normalize(t) - normalize(sh); if length(pole) < 0.12 { pole = s.pelvis.r.columns.2 }
        }
        let ax = normalize(l.an - l.hip), nn = cross(ax, perp(pole, ax, s.pelvis.r.columns.2))
        l.th = boneFrame(l.hip, l.kn, front: cross(nn, normalize(l.kn - l.hip)), alt: s.pelvis.r.columns.2)
        l.sh = boneFrame(l.kn, l.an, front: cross(nn, normalize(l.an - l.kn)), alt: s.pelvis.r.columns.2)
        // piede: y = verso la punta, z = verso l'alto del piede
        let y = normalize(toe), up = perp(-normalize(l.an - l.kn), y, V3(0, 1, 0))
        // se la punta è orizzontale il piede è piatto: l'alto è la verticale
        let z = abs(y.y) < 0.02 && l.an.y < 14 ? perp(V3(0, 1, 0), y, up) : up
        l.foot = Frame3(o: l.an, r: M3(columns: (cross(y, z), y, z)))
        return l
    }
    s.L = arm(p.armL, 1, p.gripAxisL); s.R = arm(p.armR, -1, p.gripAxisR)
    s.lL = leg(p.legL, 1); s.lR = leg(p.legR, -1)
    return s
}
