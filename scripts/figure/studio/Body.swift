import Foundation
import simd

// Volumi: corpo e attrezzi come solidi elementari. Il corpo si fonde solo alle articolazioni.

struct Prim {
    var a = SIMD4<Float>(), b = SIMD4<Float>()
    var c0 = SIMD4<Float>(), c1 = SIMD4<Float>(), c2 = SIMD4<Float>()
    var kind: Int32 = 0, group: Int32 = 0, k: Float = 0, label: Int32 = 0
}
struct Paint { var c0 = SIMD4<Float>(), c1 = SIMD4<Float>(), c2 = SIMD4<Float>(), o = SIMD4<Float>(); var mask: UInt32 = 0, muscle: Int32 = 0, p0: Int32 = 0, p1: Int32 = 0 }
struct Cloth { var plane = SIMD4<Float>(), plane2 = SIMD4<Float>(); var mask: UInt32 = 0, id: Int32 = 0, p0: Int32 = 0, p1: Int32 = 0 }
struct Joint { var p = SIMD4<Float>(); var k: Float = 0, r0: Float = 0, r1: Float = 0, pad: Float = 0 }

enum G { static let torso: Int32 = 0, head: Int32 = 1, uL: Int32 = 2, uR: Int32 = 3, fL: Int32 = 4, fR: Int32 = 5, tL: Int32 = 6, tR: Int32 = 7, sL: Int32 = 8, sR: Int32 = 9, shoeL: Int32 = 10, shoeR: Int32 = 11, prop: Int32 = 12 }
enum Mu: Int32, CaseIterable { case none = 0, petto, addome, schiena, spalle, bicipiti, tricipiti, quadricipiti, femorali, glutei, polpacci }

func v4(_ v: V3, _ w: Float = 0) -> SIMD4<Float> { SIMD4(v.x, v.y, v.z, w) }

struct Build {
    var prims: [Prim] = [], paints: [Paint] = [], cloths: [Cloth] = [], joints: [Joint] = []
    var soles: [SIMD4<Float>] = []

    mutating func cone(_ g: Int32, _ f: Frame3, _ a: V3, _ ra: Float, _ b: V3, _ rb: Float, k: Float = 3) {
        prims.append(Prim(a: v4(f.pt(a), ra), b: v4(f.pt(b), rb), kind: 0, group: g, k: k))
    }
    mutating func ell(_ g: Int32, _ f: Frame3, _ c: V3, _ r: V3, k: Float = 3, tilt: M3 = matrix_identity_float3x3) {
        let m = f.r * tilt
        prims.append(Prim(a: v4(f.pt(c)), b: v4(r), c0: v4(m.columns.0), c1: v4(m.columns.1), c2: v4(m.columns.2), kind: 1, group: g, k: k))
    }
    mutating func paint(_ mu: Mu, _ groups: [Int32], _ f: Frame3, _ c: V3, _ r: V3, tilt: M3 = matrix_identity_float3x3) {
        let m = f.r * tilt
        paints.append(Paint(c0: v4(m.columns.0 / r.x), c1: v4(m.columns.1 / r.y), c2: v4(m.columns.2 / r.z), o: v4(f.pt(c)),
                            mask: groups.reduce(0) { $0 | (1 << UInt32($1)) }, muscle: mu.rawValue))
    }
    mutating func cloth(_ id: Int32, _ groups: [Int32], _ p: V3, _ n: V3, _ p2: V3? = nil, _ n2: V3? = nil) {
        let a = SIMD4<Float>(n.x, n.y, n.z, -dot(n, p))
        var b = SIMD4<Float>(0, 0, 0, -1)
        if let p2, let n2 { b = SIMD4(n2.x, n2.y, n2.z, -dot(n2, p2)) }
        cloths.append(Cloth(plane: a, plane2: b, mask: groups.reduce(0) { $0 | (1 << UInt32($1)) }, id: id))
    }

    mutating func body(_ s: Skel) {
        let P = s.pelvis, U = s.lumbar, C = s.chest, H = s.head
        // tronco
        ell(G.torso, P, V3(0, 4, -0.5), V3(15.2, 11.5, 10), k: 5)
        for x: Float in [-1, 1] { ell(G.torso, P, V3(x * 7.2, -2.5, -5.4), V3(8.2, 9.2, 7.6), k: 4) }
        ell(G.torso, U, V3(0, 5, 0.3), V3(13, 14, 9), k: 6)
        ell(G.torso, C, V3(0, 7, 0.3), V3(14.8, 17, 10.4), k: 6)
        cone(G.torso, C, V3(-12.5, 19.3, -1.5), 5.6, V3(12.5, 19.3, -1.5), 5.6, k: 6)
        for x: Float in [-1, 1] {
            ell(G.torso, C, V3(x * 7.4, 12.8, 5.6), V3(8.8, 7.2, 4.9), k: 5)
            ell(G.torso, C, V3(x * 11.6, 7, -3.6), V3(5.6, 13, 7), k: 5)
            cone(G.torso, C, V3(x * 11, 21, -2.4), 3.6, V3(x * 2, 29, -2), 4.4, k: 4)
        }
        cone(G.torso, C, V3(0, 23, -1.6), 6.0, V3(0, 30, -0.8), 5.5, k: 3)
        // testa
        cone(G.head, H, V3(0, 0, 0), 5.5, V3(0, 9, 0.8), 5.4, k: 2)
        ell(G.head, H, V3(0, 17.6, 0.8), V3(7.5, 8.6, 9.4), k: 2)
        ell(G.head, H, V3(0, 11.2, 3.6), V3(5.7, 6.6, 6.3), k: 3)
        cone(G.head, H, V3(0, 14.4, 9.3), 0.9, V3(0, 12.2, 10.6), 1.25, k: 1.2)
        for x: Float in [-1, 1] { ell(G.head, H, V3(x * 7.4, 13.6, 0.2), V3(1.1, 2.9, 1.9), k: 0.4) }
        joints.append(Joint(p: v4(C.pt(V3(0, 26, -1))), k: 3, r0: 8, r1: 13))
        // braccia
        for (side, a, gu, gf) in [(Float(1), s.L, G.uL, G.fL), (-1, s.R, G.uR, G.fR)] {
            cone(gu, a.up, V3(0, 0, 0), 5.3, V3(0, Dim.ua, 0), 3.9)
            ell(gu, a.up, V3(0, 3.5, 0), V3(6.2, 8.6, 6.4))
            ell(gu, a.up, V3(0, 16, 1.9), V3(3.9, 8.6, 3.5))
            ell(gu, a.up, V3(0, 14, -2.1), V3(4.1, 10, 3.6))
            cone(gf, a.fo, V3(0, 0, 0), 3.9, V3(0, Dim.fa, 0), 2.6)
            ell(gf, a.fo, V3(0, 6.8, 0.2), V3(4.5, 9.5, 4.3))
            if a.open {
                ell(gf, a.hand, V3(0, 4.6, 0), V3(4.3, 5.2, 1.7), k: 2)
                ell(gf, a.hand, V3(0, 11.2, 0), V3(3.9, 6.6, 1.3), k: 1.4)
                cone(gf, a.hand, V3(-side * 2.6, 3, 0.6), 1.5, V3(-side * 5.4, 8.4, 0.8), 1.1, k: 1)
            } else {
                ell(gf, a.hand, V3(0, 3.6, 0), V3(3.7, 4.2, 2.6), k: 2)
                ell(gf, a.hand, V3(0, Dim.grip, 0), V3(4.6, 4.0, 3.9), k: 1.4)
            }
            joints.append(Joint(p: v4(a.sh), k: 6, r0: 9, r1: 17))
            joints.append(Joint(p: v4(a.el), k: 3, r0: 5, r1: 10))
            // esterno = dalla parte opposta al busto
            let out = perp(C.r.columns.0 * side, a.up.r.columns.1, C.r.columns.1)
            let lo = V3(dot(out, a.up.r.columns.0), 0, dot(out, a.up.r.columns.2))
            paint(.spalle, [gu, G.torso], a.up, V3(0, 4.6, 0) + lo * 3.4, V3(7.2, 9.8, 7.2))
            paint(.bicipiti, [gu], a.up, V3(0, 17.4, 4.4), V3(4.9, 9.2, 4.6))
            paint(.tricipiti, [gu], a.up, V3(0, 15.6, -4.6), V3(5.2, 11.6, 4.9))
        }
        // gambe
        for (l, gt, gs, gh) in [(s.lL, G.tL, G.sL, G.shoeL), (s.lR, G.tR, G.sR, G.shoeR)] {
            cone(gt, l.th, V3(0, 1, 0), 8.9, V3(0, Dim.th, 0), 5.3)
            ell(gt, l.th, V3(0, 19, 2.3), V3(7.4, 17.5, 6.2))
            ell(gt, l.th, V3(0, 19, -2.6), V3(6.8, 16.5, 5.6))
            cone(gs, l.sh, V3(0, 0, 0.3), 5.3, V3(0, Dim.sh, 0), 3.4)
            ell(gs, l.sh, V3(0, 11.5, -2.5), V3(5.2, 11, 4.7))
            let F = l.foot
            cone(gh, F, V3(0, -3.4, -4.2), 4.3, V3(0, 11.5, -5.2), 3.9, k: 2)
            ell(gh, F, V3(0, 13.4, -5.4), V3(4.7, 6.6, 3.6), k: 2)
            cone(gh, F, V3(0, -0.8, -0.4), 4.2, V3(0, 8.5, -4), 3.4, k: 3)
            soles.append(SIMD4(F.r.columns.2.x, F.r.columns.2.y, F.r.columns.2.z, -dot(F.r.columns.2, F.pt(V3(0, 0, -Dim.ankleY)))))
            joints.append(Joint(p: v4(l.hip), k: 6, r0: 12, r1: 21))
            joints.append(Joint(p: v4(l.kn), k: 4, r0: 7, r1: 13))
            joints.append(Joint(p: v4(l.an), k: 1, r0: 6, r1: 9))
            // retto e vasti: massa centrale e i due rigonfiamenti sopra il ginocchio
            paint(.quadricipiti, [gt], l.th, V3(0, 20, 6.4), V3(6.9, 17.5, 7.4))
            for x: Float in [-1, 1] {
                paint(.quadricipiti, [gt], l.th, V3(x * 4.1, 27, 5.2), V3(3.9, 12.5, 6.4))
                paint(.femorali, [gt], l.th, V3(x * 4.1, 24, -6.2), V3(3.95, 16.5, 6.6))
                paint(.polpacci, [gs], l.sh, V3(x * 2.95, 11.6, -4.6), V3(2.8, 10.6, 5.2))
            }
            cloth(1, [gt], l.th.pt(V3(0, 21, 0)), l.th.r.columns.1)
        }
        for x: Float in [-1, 1] {
            // gran pettorale a ventaglio verso la spalla
            paint(.petto, [G.torso], C, V3(x * 7.6, 11.4, 8.5), V3(7.3, 6.4, 9.5))
            paint(.petto, [G.torso], C, V3(x * 9.6, 14.6, 8), V3(8.6, 5.0, 9.5), tilt: rotZ(x * 22))
            // gran dorsale: largo sotto l'ascella, stretto in vita
            paint(.schiena, [G.torso], C, V3(x * 9.4, 4.5, -8.5), V3(6.4, 14.5, 9), tilt: rotZ(-x * 17))
            paint(.schiena, [G.torso], C, V3(x * 5.6, 12, -8.5), V3(6.6, 10, 9))
            paint(.schiena, [G.torso], U, V3(x * 3.2, 3, -9.5), V3(3.0, 12.5, 7))
            paint(.schiena, [G.torso], C, V3(x * 6.6, 20.2, -8), V3(9.5, 3.9, 8), tilt: rotZ(-x * 14))
            // retto dell'addome: due fasce continue; obliquo accanto, dal costato al bacino
            for (y, h, w) in [(0, 6.2, 4.3), (-6.5, 7, 4.5), (-13.5, 7, 4.3)] as [(Float, Float, Float)] {
                paint(.addome, [G.torso], C, V3(x * (w + 0.3), y, 10), V3(w, h, 9.5))
            }
            paint(.addome, [G.torso], C, V3(x * 13.6, -8, 5.5), V3(3.7, 11.5, 7.5), tilt: rotZ(-x * 10))
            paint(.glutei, [G.torso, G.tL, G.tR], P, V3(x * 7.6, -3, -9.8), V3(8, 9.2, 8.2))
        }
        // trapezio: rombo dal collo a metà schiena
        paint(.schiena, [G.torso], C, V3(0, 17, -8), V3(5.2, 15, 8))
        // pantaloncini fino alla vita, maglietta
        cloth(1, [G.torso], P.pt(V3(0, 8.5, 0)), P.r.columns.1)
    }
}

/// Un attrezzo: una o più forme con la stessa etichetta (fra loro niente linee, salvo i salti di profondità).
struct Props {
    var prims: [Prim] = []
    var cables: [(V3, V3)] = []
    var next: Int32 = 1
    var plateLabels: Set<Int32> = []
    mutating func label() -> Int32 { next += 1; return next }
    mutating func cyl(_ a: V3, _ b: V3, _ r: Float, round: Float = 0.4, label l: Int32? = nil) {
        prims.append(Prim(a: v4(a, r), b: v4(b, round), kind: 2, group: G.prop, label: l ?? label()))
    }
    mutating func cap(_ a: V3, _ b: V3, _ r: Float, label l: Int32? = nil) {
        prims.append(Prim(a: v4(a, r), b: v4(b, r), kind: 0, group: G.prop, label: l ?? label()))
    }
    mutating func box(_ c: V3, _ h: V3, _ r: M3 = matrix_identity_float3x3, round: Float = 0.8, label l: Int32? = nil) {
        prims.append(Prim(a: v4(c, round), b: v4(h), c0: v4(r.columns.0), c1: v4(r.columns.1), c2: v4(r.columns.2), kind: 3, group: G.prop, label: l ?? label()))
    }
    mutating func ball(_ c: V3, _ r: Float, label l: Int32? = nil) { cap(c, c + V3(0, 0.01, 0), r, label: l) }
    mutating func torus(_ c: V3, axis: V3, _ R: Float, _ r: Float, label l: Int32? = nil) {
        let y = normalize(axis), x = perp(V3(1, 0, 0), y, V3(0, 0, 1))
        prims.append(Prim(a: v4(c, R), b: SIMD4(r, 0, 0, 0), c0: v4(x), c1: v4(y), c2: v4(cross(x, y)), kind: 4, group: G.prop, label: l ?? label()))
    }
    mutating func cable(_ a: V3, _ b: V3) { cables.append((a, b)) }
}
