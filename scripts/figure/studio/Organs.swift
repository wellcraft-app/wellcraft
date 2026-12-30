import Foundation
import simd

// Organi per il corpo di Salute: stesso scheletro, stesso motore, stessa linea delle figure. Disegno illustrativo, non un atlante clinico.
// Codici per l'app: 40 + organo per l'area, 50 per le linee.

enum Organ: Int32, CaseIterable { case cervello = 0, trachea, polmoni, cuore, fegato, stomaco, reni, intestino, colon, vescica }

struct Organs {
    var prims: [Prim] = []
    private mutating func ell(_ g: Organ, _ f: Frame3, _ c: V3, _ r: V3, _ tilt: M3 = matrix_identity_float3x3) {
        let m = f.r * tilt
        prims.append(Prim(a: v4(f.pt(c)), b: v4(r), c0: v4(m.columns.0), c1: v4(m.columns.1), c2: v4(m.columns.2), kind: 1, group: 12, label: g.rawValue))
    }
    private mutating func tube(_ g: Organ, _ f: Frame3, _ pts: [V3], _ r: Float) {
        for i in 1..<pts.count { prims.append(Prim(a: v4(f.pt(pts[i - 1]), r), b: v4(f.pt(pts[i]), r), kind: 0, group: 12, label: g.rawValue)) }
    }
    /// Catena di bolle: le gobbe del colon.
    private mutating func beads(_ g: Organ, _ f: Frame3, _ pts: [V3], _ r: Float, step: Float = 2.5) {
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i], n = max(1, Int((length(b - a) / step).rounded()))
            for j in 0..<n { ell(g, f, lerp(a, b, Float(j) / Float(n)), V3(r, r, r)) }
        }
        ell(g, f, pts[pts.count - 1], V3(r, r, r))
    }
    init(_ s: Skel) {
        let H = s.head, C = s.chest, U = s.lumbar, P = s.pelvis
        for x: Float in [-1, 1] {      // circonvoluzioni: fasce che seguono la curva dell'emisfero
            for (y, z, w, h, a) in [(22.6, 0.0, 2.7, 1.5, 22), (20.6, 2.6, 3.1, 1.35, 14), (18.7, 3.6, 3.3, 1.3, 6), (16.9, 3.4, 2.9, 1.25, -6)] as [(Float, Float, Float, Float, Float)] {
                ell(.cervello, H, V3(x * 2.75, y, z), V3(w, h, 3.4), rotZ(-x * a))
            }
            ell(.cervello, H, V3(x * 5.2, 19.6, 1), V3(1.35, 2.7, 3.6), rotZ(-x * 14))
            ell(.cervello, H, V3(x * 4.7, 16.2, 1.6), V3(1.6, 1.9, 3.4), rotZ(x * 20))
        }
        tube(.trachea, C, [V3(0, 26.5, 1.6), V3(0, 14.6, 0.6), V3(-3.4, 11.4, 0)], 1.05)
        tube(.trachea, C, [V3(0, 14.6, 0.6), V3(3.4, 11.8, 0)], 0.95)
        for i in 0..<5 { ell(.trachea, C, V3(0, 25.6 - Float(i) * 2.2, 1.5 - Float(i) * 0.18), V3(1.3, 0.75, 1.3)) }
        // il polmone destro ha tre lobi, il sinistro due e lascia posto al cuore
        ell(.polmoni, C, V3(-5.9, 14.2, 0), V3(3.9, 6.2, 4.6), rotZ(-12))
        ell(.polmoni, C, V3(-6.9, 8.2, 0.8), V3(4.7, 5.0, 5.0), rotZ(-6))
        ell(.polmoni, C, V3(-7.2, 2.2, -0.4), V3(5.0, 5.0, 5.2), rotZ(8))
        ell(.polmoni, C, V3(6.0, 13.6, 0), V3(3.9, 6.8, 4.6), rotZ(12))
        ell(.polmoni, C, V3(7.6, 4.2, -0.4), V3(4.5, 7.0, 5.0), rotZ(-4))
        ell(.cuore, C, V3(2.2, 5.4, 4.6), V3(3.5, 4.6, 3.2), rotZ(38))
        ell(.cuore, C, V3(-0.5, 7.4, 4.2), V3(2.5, 3.0, 2.7), rotZ(12))
        tube(.cuore, C, [V3(0.4, 8.6, 4.6), V3(0.2, 12.4, 4.3), V3(1.6, 13.8, 3.6), V3(3.2, 12.8, 2.6)], 1.05)
        tube(.cuore, C, [V3(-1.9, 8.6, 4.0), V3(-1.9, 13.6, 3.2)], 0.8)
        tube(.cuore, C, [V3(1.9, 8.8, 5.2), V3(3.4, 11.0, 4.4)], 0.9)
        ell(.fegato, C, V3(-5.6, -4.0, 2.6), V3(6.6, 4.4, 5.0), rotZ(16))
        ell(.fegato, C, V3(1.2, -2.6, 3.6), V3(4.8, 2.4, 3.6), rotZ(6))
        tube(.stomaco, C, [V3(1.6, 1.4, 0.6), V3(3.2, -1.2, 1.2)], 0.9)
        ell(.stomaco, C, V3(6.1, -3.4, 2.0), V3(3.4, 4.2, 3.2), rotZ(-18))
        ell(.stomaco, C, V3(3.7, -7.4, 2.6), V3(3.6, 2.1, 2.6), rotZ(24))
        for x: Float in [-1, 1] { ell(.reni, U, V3(x * 8.6, 6.4 + x * 0.5, -1.0), V3(1.9, 3.4, 2.0), rotZ(x * 14)) }
        // cornice del colon e anse dell'intestino tenue
        beads(.colon, U, [V3(-7.2, -7.6, 3.2), V3(-7.6, 3.6, 3.0), V3(-3.6, 4.6, 4.8), V3(3.2, 4.4, 4.8), V3(7.6, 5.4, 3.0), V3(7.4, -6.6, 3.0), V3(4.4, -10.4, 3.6), V3(0.8, -11.0, 3.2)], 1.95, step: 2.5)
        var coil: [V3] = []
        for i in 0..<4 { let y = 1.0 - Float(i) * 2.75, w: Float = [4.0, 4.3, 4.2, 3.0][i], d: Float = i % 2 == 0 ? 1 : -1
            for j in 0...4 { let u = Float(j) / 4; coil.append(V3(d * lerp(-w, w, u), y + 0.55 * sin(u * 2 * .pi) , 4.0)) } }
        tube(.intestino, U, coil, 1.52)
        ell(.vescica, P, V3(0, -2.4, 4.2), V3(2.9, 2.1, 2.4))
    }
}

extension Liner {
    /// Ogni forma visibile ha il suo contorno: fra organi pieno, fra le parti dello stesso organo come solco.
    func organs(_ o: [Hit]) -> [Trac] {
        let W = w + 1; var eh = [UInt8](repeating: 0, count: W * (h + 1)), ev = eh
        func e(_ a: Hit, _ b: Hit) -> UInt8 { a.group != b.group || abs(a.face / 8 - b.face / 8) > (a.group == 12 + Organ.intestino.rawValue || a.group == 12 + Organ.cuore.rawValue ? 2 : 0) ? 1 : 0 }
        for y in 0..<h { for x in 0..<w { let i = y * w + x
            if x + 1 < w { ev[y * W + x + 1] = e(o[i], o[i + 1]) }; if y + 1 < h { eh[(y + 1) * W + x] = e(o[i], o[i + w]) } } }
        return chain(&eh, &ev).filter { Float($0.2.count) * cm >= 0.8 }.map { Trac(kind: 50, closed: $0.1, pts: Liner.rdp(Liner.smooth($0.2, closed: $0.1), 0.35)) }
    }
}
