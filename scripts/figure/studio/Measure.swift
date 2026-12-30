import Foundation
import simd

// Misure sul corpo: distanza vera fra attrezzi e superficie, angoli delle articolazioni. Stesse formule del disegno.

func primDist(_ q: Prim, _ p: V3) -> Float {
    let a = V3(q.a.x, q.a.y, q.a.z), b = V3(q.b.x, q.b.y, q.b.z)
    switch q.kind {
    case 0:
        let ba = b - a, l2 = dot(ba, ba), rr = q.a.w - q.b.w
        if l2 < 0.01 { return length(p - a) - q.a.w }
        let a2 = l2 - rr * rr, il2 = 1 / l2, pa = p - a, y = dot(pa, ba), z = y - l2
        let qq = pa * l2 - ba * y, x2 = dot(qq, qq), y2 = y * y * l2, z2 = z * z * l2
        func sg(_ v: Float) -> Float { v > 0 ? 1 : v < 0 ? -1 : 0 }
        let k = sg(rr) * rr * rr * x2
        if sg(z) * a2 * z2 > k { return (x2 + z2).squareRoot() * il2 - q.b.w }
        if sg(y) * a2 * y2 < k { return (x2 + y2).squareRoot() * il2 - q.a.w }
        return ((x2 * a2 * il2).squareRoot() + y * rr) * il2 - q.a.w
    case 1:
        let v = p - a, l = V3(dot(v, V3(q.c0.x, q.c0.y, q.c0.z)), dot(v, V3(q.c1.x, q.c1.y, q.c1.z)), dot(v, V3(q.c2.x, q.c2.y, q.c2.z)))
        let k0 = length(l / b), k1 = length(l / (b * b)); return k0 * (k0 - 1) / max(k1, 1e-5)
    default: return 1e4
    }
}
/// Distanza dalla superficie di un gruppo del corpo (negativa = dentro).
func bodyDist(_ b: Build, _ p: V3, groups: Set<Int32>) -> Float {
    var g = [Int32: Float]()
    for q in b.prims where groups.contains(q.group) {
        let d = primDist(q, p)
        if let o = g[q.group] { let h = max(q.k - abs(o - d), 0) / q.k; g[q.group] = min(o, d) - h * h * q.k * 0.25 } else { g[q.group] = d }
    }
    return g.values.min() ?? 1e4
}
func angle(_ a: V3, _ b: V3) -> Float { acos(max(-1, min(1, dot(normalize(a), normalize(b))))) * 180 / .pi }

/// Aria fra l'asta (raggio 1,35) e il tronco, nel punto più vicino.
func barGap(_ b: Build, _ c: V3) -> Float { (-25...25).map { bodyDist(b, c + V3(Float($0) * 0.8, 0, 0), groups: [G.torso]) }.min()! - 1.35 }
/// Altezza del punto più basso di tronco e testa sulla verticale data.
func underside(_ b: Build, x: Float, z: Float) -> Float {
    var y: Float = 20; while y < 90, bodyDist(b, V3(x, y, z), groups: [G.torso, G.head]) > 0 { y += 0.02 }; return y
}
/// Attrezzi tondi dentro il corpo: profondità massima (mani e avambracci esclusi, perché impugnano).
func intrusion(_ b: Build, _ p: Props) -> Float {
    var worst: Float = 0
    let groups: Set<Int32> = [G.torso, G.head, G.tL, G.tR, G.sL, G.sR]
    for q in p.prims where q.kind == 0 || q.kind == 2 {
        let a = V3(q.a.x, q.a.y, q.a.z), e = V3(q.b.x, q.b.y, q.b.z)
        for i in 0...40 { let d = bodyDist(b, lerp(a, e, Float(i) / 40), groups: groups) - (q.kind == 0 ? q.a.w : 0); worst = max(worst, -d) }
    }
    return worst
}

