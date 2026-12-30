import Foundation
import simd

// Aiuti per comporre i movimenti e attrezzi già pronti.

extension Pose {
    /// Piedi piatti a terra: `half` = semidistanza fra le caviglie, `out` = punte in fuori (gradi). Le ginocchia seguono le punte.
    mutating func plant(half: Float = 11, out: Float = 12, z: Float = 0) {
        let k = sin(rad(out)), c = cos(rad(out))
        legs { s in .track(V3(s * half, Dim.ankleY, z), toe: V3(s * k, 0, c)) }
    }
    /// Gambe quasi tese in piedi (ginocchia morbide), bacino sopra i piedi.
    mutating func stand(half: Float = 11, out: Float = 12, z: Float = 0, soft: Float = 0.8) {
        plant(half: half, out: out, z: z); root = V3(0, Dim.hipY - soft, z)
    }
    /// Sposta il bacino avanti o indietro finché il baricentro (corpo + carico) cade a `over` cm dalla caviglia (mesopiede ≈ 4,5).
    mutating func balance(_ kg: Float = 0, over: Float = 4.5, at: ((Skel) -> V3)? = nil) {
        for _ in 0..<14 {
            let s = solve(self); let o = O(s: s, b: Build(), p: Props(), t: 0)
            root.z += (over - o.com(kg, at?(s) ?? o.gripC).z) * 0.9
        }
    }
    /// Alza o abbassa il bacino finché l'angolo interno del ginocchio vale `deg` (piedi già piantati).
    mutating func kneeAngle(_ deg: Float) {
        let d = (Dim.th * Dim.th + Dim.sh * Dim.sh - 2 * Dim.th * Dim.sh * cos(rad(deg))).squareRoot()
        for _ in 0..<10 { let l = solve(self).lL, v = l.hip - l.an, h = (v.x * v.x + v.z * v.z); root.y += (l.an.y + max(0, d * d - h).squareRoot()) - l.hip.y }
    }
}

/// Bilanciere appeso alle braccia tese (stacchi, inizio dei rematori, scrollate): dalle spalle cade in verticale e
/// si accosta alle gambe finché le sfiora, senza passare dietro il mesopiede. `gx` = semipresa. Restituisce il centro dell'asta.
func hangBar(_ p: Pose, gx: Float, reach: Float = Dim.ua + Dim.fa + Dim.grip - 0.05) -> V3 {
    let k = solve(p); var b = Build(); b.body(k)
    let g: Set<Int32> = [G.torso, G.tL, G.tR, G.sL, G.sR], R = (reach * reach - pow(gx - k.L.sh.x, 2)).squareRoot()
    var last = V3(0, 0, 0)
    for i in stride(from: Float(50), through: -50, by: -0.1) {
        let c = V3(0, k.L.sh.y - R * cos(rad(i)), k.L.sh.z + R * sin(rad(i)))
        let d = (-8...8).map { bodyDist(b, c + V3(Float($0) / 8 * (gx - 5), 0, 0), groups: g) }.min()! - 1.35
        if i < 50, d < 0.05 { return last }
        last = c; if c.z <= 4.5 { return c }
    }
    return last
}

/// Avanza da `from` lungo `dir` finché una sfera di raggio `r` tocca il corpo; restituisce il centro della sfera a contatto.
func touch(_ b: Build, from: V3, dir: V3, r: Float, groups: Set<Int32> = [G.torso]) -> V3 {
    let u = normalize(dir); var p = from
    for _ in 0..<200 { let d = bodyDist(b, p, groups: groups) - r; if d < 0.02 { break }; p += u * max(0.02, d * 0.8) }
    return p
}
/// Come `touch`, ma per un'asta lunga l'asse X (da -half a +half).
func touchBar(_ b: Build, from: V3, dir: V3, r: Float = 1.35, half: Float = 20, groups: Set<Int32> = [G.torso]) -> V3 {
    let u = normalize(dir); var p = from
    for _ in 0..<200 { let d = (-8...8).map { bodyDist(b, p + V3(Float($0) / 8 * half, 0, 0), groups: groups) }.min()! - r; if d < 0.02 { break }; p += u * max(0.02, d * 0.8) }
    return p
}
/// Verso del gomito che lo tiene sulla verticale della mano visto di lato (asse Z), ruotando il meno possibile da `pole`.
/// `maxOpen` = apertura massima dal fianco, per i movimenti da sdraiati con i piedi verso +Z (nil = nessun limite).
func elbowUnder(_ sh: V3, _ hand: V3, _ pole: V3, maxOpen: Float? = nil) -> V3 {
    let u = normalize(hand - sh), p = perp(pole, u, V3(0, 0, 1)), q = cross(u, p)
    var best = p, cost = Float.infinity
    for i in -120...120 {
        let a = rad(Float(i) * 0.5), d = p * cos(a) + q * sin(a)
        let (el, w, _) = ik2(sh, hand, Dim.ua, Dim.fa + Dim.grip, d)
        let over = maxOpen.map { max(0, atan2(abs(el.x - sh.x), el.z - sh.z) * 180 / .pi - $0) } ?? 0
        let c = (el.z - w.z) * (el.z - w.z) + over * over + a * a
        if c < cost { cost = c; best = d }
    }
    return best
}

extension Props {
    /// Manubrio: `axis` = asse dell'impugnatura (uguale a grips).
    mutating func dumbbell(_ c: V3, axis: V3 = V3(1, 0, 0), half: Float = 14, r: Float = 6.2) {
        let u = normalize(axis); cap(c - u * (half - 5), c + u * (half - 5), 1.4)
        for s: Float in [-1, 1] { let l = label(); plateLabels.insert(l); cyl(c + u * (s * (half - 6)), c + u * (s * half), r, round: 1, label: l) }
    }
    /// Due manubri nelle mani, con l'asse dell'impugnatura di ciascuna mano.
    mutating func dumbbells(_ k: Skel, half: Float = 14, r: Float = 6.2) { for s: Float in [1, -1] { dumbbell(k.arm(s).grip, axis: k.arm(s).hand.r.columns.0, half: half, r: r) } }
    /// Kettlebell appesa alla presa: `down` = verso della palla rispetto alla mano.
    mutating func kettlebell(_ grip: V3, down: V3 = V3(0, -1, 0), axis: V3 = V3(1, 0, 0), r: Float = 9.5) {
        let d = normalize(down), x = perp(axis, d, V3(0, 0, 1)), l = label(); plateLabels.insert(l)
        ball(grip + d * (r + 7.5), r, label: l)
        let h = label(); cap(grip - x * 4.5, grip + x * 4.5, 1.5, label: h)
        for s: Float in [-1, 1] { cap(grip + x * (s * 4.5), grip + d * 8.5 + x * (s * 6), 1.4, label: h) }
    }
    /// Disco tenuto in mano.
    mutating func disc(_ c: V3, axis: V3, r: Float = 16, thick: Float = 2) { let u = normalize(axis), l = label(); plateLabels.insert(l); cyl(c - u * thick, c + u * thick, r, round: 0.8, label: l) }
    /// Barra corta dei cavi con attacco al centro.
    mutating func handle(_ a: V3, _ b: V3, r: Float = 1.35) { cap(a, b, r) }
    /// Colonna dei cavi con carrucola nel punto `p` (il cavo va aggiunto con `cable(p, mano)`).
    mutating func pulley(_ p: V3, column: V3, height: Float = 205) {
        box(V3(column.x, height / 2, column.z), V3(3.2, height / 2, 3.2), round: 0.8)
        box(V3(column.x, 2, column.z), V3(16, 2, 16), round: 0.8)
        if length(V3(p.x - column.x, 0, p.z - column.z)) > 4 { cap(V3(column.x, p.y, column.z), p, 1.6) }
        let l = label(); plateLabels.insert(l); ball(p, 3.4, label: l)
    }
    /// Sbarra fissa per trazioni, con montanti facoltativi.
    mutating func highBar(_ c: V3, half: Float = 60, posts: Bool = true) {
        cap(c - V3(half, 0, 0), c + V3(half, 0, 0), 1.5)
        if posts { for s: Float in [-1, 1] { box(V3(c.x + s * half, (c.y + 6) / 2, c.z), V3(2.6, (c.y + 6) / 2, 2.6), round: 0.6); box(V3(c.x + s * half, 2, c.z), V3(2.8, 2, 26), round: 0.8) } }
    }
    /// Cubo o gradino: centro della base, larghezze intere.
    mutating func step(_ x: Float, _ z: Float, w: Float, d: Float, h: Float) { box(V3(x, h / 2, z), V3(w / 2, h / 2, d / 2), round: 1.2) }
    /// Cuscino sottile (schienale, sedile, rullo piatto): centro della faccia che tocca il corpo, normale verso il corpo, asse lungo.
    mutating func pad(_ face: V3, normal: V3, up: V3, halfLong: Float, halfWide: Float = 14, thick: Float = 3.5) {
        let n = normalize(normal), u = perp(up, n, V3(0, 1, 0)), x = cross(u, n)
        box(face - n * thick, V3(halfWide, halfLong, thick), M3(columns: (x, u, n)), round: 2.4)
    }
    /// Rullo imbottito (pressa, leg extension, leg curl).
    mutating func roller(_ c: V3, half: Float = 16, r: Float = 4.6) { cyl(c - V3(half, 0, 0), c + V3(half, 0, 0), r, round: 1.6) }
    mutating func mat(z0: Float, z1: Float, half: Float = 32) { box(V3(0, 0.0, (z0 + z1) / 2), V3(half, 0.6, (z1 - z0) / 2), round: 0.5) }
}
