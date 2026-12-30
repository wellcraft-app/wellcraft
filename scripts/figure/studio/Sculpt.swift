import Foundation
import simd

// Corpo scolpito, solo per il disegno. I criteri tecnici, i contatti e le pose continuano a usare i volumi di `Body.swift`:
// qui cambia ciò che si vede (ventri muscolari, mani, testa, scarpe), entro circa un centimetro dalla stessa sagoma.
//
// Ogni ventre è un ellissoide appena sporgente dal nucleo dell'arto. Dove due ventri si toccano nasce un solco: da lì vengono
// sia la linea sottile sia il bordo della tinta, che così coincidono sempre.

enum Tone { static let skin: Int32 = 0, short: Int32 = 1, band: Int32 = 2, hair: Int32 = 3, sole: Int32 = 8, shoe: Int32 = 9 }

extension Build {
    /// `part`: ventri con lo stesso numero non hanno linee fra loro; 0 = nucleo.
    private mutating func seal(_ from: Int, _ part: Int32, _ mu: Mu) { for i in from..<prims.count { prims[i].label = part * 32 + mu.rawValue } }
    private mutating func belly(_ part: Int32, _ mu: Mu, _ g: Int32, _ f: Frame3, _ c: V3, _ r: V3, k: Float = 1.1, tilt: M3 = matrix_identity_float3x3) {
        let n = prims.count; ell(g, f, c, r, k: k, tilt: tilt); seal(n, part, mu)
    }
    private mutating func rope(_ part: Int32, _ mu: Mu, _ g: Int32, _ a: V3, _ ra: Float, _ b: V3, _ rb: Float, k: Float = 1.1) {
        let n = prims.count; prims.append(Prim(a: v4(a, ra), b: v4(b, rb), kind: 0, group: g, k: k)); seal(n, part, mu)
    }

    mutating func sculpt(_ s: Skel) {
        prims = []; paints = []; cloths = []
        let P = s.pelvis, U = s.lumbar, C = s.chest, H = s.head

        // MARK: tronco
        ell(G.torso, P, V3(0, 4, -0.3), V3(14.3, 12.5, 9.4), k: 6)
        ell(G.torso, U, V3(0, 5, 0.1), V3(12.9, 14, 8.1), k: 6)
        ell(G.torso, C, V3(0, 7, 0.1), V3(14.4, 17, 9.3), k: 6)
        cone(G.torso, C, V3(-12.5, 19.3, -1.5), 5.4, V3(12.5, 19.3, -1.5), 5.4, k: 6)
        cone(G.torso, C, V3(0, 23, -1.6), 5.8, V3(0, 30, -0.8), 5.3, k: 3)
        for x: Float in [-1, 1] {
            let q: Int32 = x > 0 ? 0 : 40
            // trapezio: dal collo alla spalla e il rombo fino a metà schiena
            rope(1 + q, .schiena, G.torso, C.pt(V3(x * 12, 21, -3.4)), 3.0, C.pt(V3(x * 2.2, 29.5, -2.6)), 4.0, k: 2.2)
            belly(1 + q, .schiena, G.torso, C, V3(x * 3.6, 13.5, -7.4), V3(4.4, 12.5, 3.4), k: 1.4, tilt: rotZ(-x * 14))
            // sottospinato e rotondi, sopra la scapola
            belly(2 + q, .schiena, G.torso, C, V3(x * 10.2, 13.6, -6.6), V3(5.4, 5.6, 4.0), k: 1.2, tilt: rotZ(x * 28))
            // gran dorsale: largo sotto l'ascella, stretto in vita
            belly(3 + q, .schiena, G.torso, C, V3(x * 9.6, 3.6, -3.6), V3(6.7, 14.6, 6.6), k: 3.0, tilt: rotZ(-x * 15))
            // erettori della colonna
            rope(4 + q, .schiena, G.torso, U.pt(V3(x * 3.1, -4, -6.3)), 2.3, C.pt(V3(x * 3.0, 1, -7.4)), 2.5, k: 1.4)
            // gran pettorale: fascio sternale e clavicolare
            belly(5 + q, .petto, G.torso, C, V3(x * 7.2, 11.2, 6.4), V3(7.3, 5.6, 4.9), k: 0.9, tilt: rotZ(x * 12))
            belly(5 + q, .petto, G.torso, C, V3(x * 8.6, 15.6, 4.6), V3(7.6, 4.6, 4.4), k: 1.8, tilt: rotZ(x * 20))
            // retto dell'addome, a coppie
            belly(6 + q, .addome, G.torso, C, V3(x * 3.3, 2.4, 7.6), V3(3.3, 3.2, 2.9), k: 0.9)
            belly(7 + q, .addome, G.torso, C, V3(x * 3.3, -3.9, 7.2), V3(3.3, 3.2, 2.6), k: 0.9)
            belly(8 + q, .addome, G.torso, U, V3(x * 3.2, 6.6, 6.9), V3(3.2, 3.2, 2.5), k: 0.9)
            belly(9 + q, .addome, G.torso, U, V3(x * 3.0, -2.2, 6.7), V3(3.1, 6.4, 2.6), k: 0.9)
            // obliquo esterno
            belly(10 + q, .addome, G.torso, U, V3(x * 9.0, 6.0, 1.8), V3(4.4, 11.5, 6.8), k: 2.6, tilt: rotZ(-x * 8))
            // grande e medio gluteo
            belly(11 + q, .glutei, G.torso, P, V3(x * 7.3, -2.6, -5.3), V3(8.0, 9.0, 7.5), k: 1.6, tilt: rotZ(x * 8))
            belly(12 + q, .glutei, G.torso, P, V3(x * 10.2, 5.2, -2.6), V3(5.0, 6.0, 6.0), k: 2.2)
        }
        cloth(Tone.band, [G.torso], P.pt(V3(0, 9, 0)), P.r.columns.1, P.pt(V3(0, 6.4, 0)), -P.r.columns.1)
        cloth(Tone.short, [G.torso], P.pt(V3(0, 9, 0)), P.r.columns.1)

        // MARK: testa
        cone(G.head, H, V3(0, 0, 0), 5.0, V3(0, 9, 0.6), 4.8, k: 2)
        belly(91, .none, G.head, H, V3(0, 17.7, 0.2), V3(7.3, 8.4, 9.1), k: 2)
        belly(91, .none, G.head, H, V3(0, 12.4, 3.6), V3(5.9, 6.4, 5.9), k: 1.6)
        belly(91, .none, G.head, H, V3(0, 7.6, 6.8), V3(3.5, 2.5, 3.0), k: 1.6)                                   // mento
        cone(G.head, H, V3(0, 17.0, 8.7), 0.75, V3(0, 13.1, 10.3), 1.15, k: 1.4)                     // naso
        ell(G.head, H, V3(0, 18.4, 7.4), V3(5.0, 1.3, 1.9), k: 1.6)                                  // arcata
        belly(86, .none, G.head, H, V3(0, 11.3, 8.3), V3(2.0, 0.75, 1.3), k: 0.5)                    // labbra
        belly(87, .none, G.head, H, V3(0, 10.0, 8.1), V3(1.8, 0.8, 1.3), k: 0.5)
        for x: Float in [-1, 1] {
            let q: Int32 = x > 0 ? 0 : 40
            rope(x > 0 ? 88 : 89, .none, G.torso, C.pt(V3(x * 1.6, 21.4, 5.2)), 1.0, C.pt(V3(x * 13.0, 22.6, 1.2)), 1.1, k: 1.0)  // clavicola
            belly(13 + q, .none, G.head, H, V3(x * 7.2, 14.0, -0.4), V3(1.0, 3.0, 1.9), k: 0.3, tilt: rotX(-10))
            rope(14 + q, .none, G.head, H.pt(V3(x * 5.0, 9.6, -1.8)), 1.7, C.pt(V3(x * 2.0, 23.4, 4.6)), 1.3, k: 1.3)   // sternocleidomastoideo
        }
        ell(G.head, H, V3(0, 18.9, -0.6), V3(7.7, 8.9, 9.2), k: 0.8)                                // capelli corti
        let hl = normalize(V3(0, 14, -11.5))
        cloth(Tone.hair, [G.head], H.pt(V3(0, 21.8, 8)), -H.dir(hl))

        // MARK: braccia
        for (side, a, gu, gf) in [(Float(1), s.L, G.uL, G.fL), (-1, s.R, G.uR, G.fR)] {
            let q: Int32 = side > 0 ? 0 : 40, Y = a.up.r.columns.1
            let out = perp(C.r.columns.0 * side, Y, C.r.columns.1), fwd = perp(C.r.columns.2, Y, C.r.columns.1)
            func loc(_ d: V3) -> V3 { V3(dot(d, a.up.r.columns.0), 0, dot(d, a.up.r.columns.2)) }
            let lo = loc(out), fr = loc(fwd)
            cone(gu, a.up, V3(0, 0, 0), 4.6, V3(0, Dim.ua, 0), 3.6)
            belly(20 + q, .spalle, gu, a.up, V3(0, 4.6, 0) + fr * 2.3 + lo * 0.4, V3(4.3, 8.6, 4.3), k: 1.6)
            belly(21 + q, .spalle, gu, a.up, V3(0, 4.6, 0) - fr * 2.3 + lo * 0.4, V3(4.3, 8.4, 4.3), k: 1.6)
            belly(22 + q, .spalle, gu, a.up, V3(0, 5.4, 0) + lo * 2.2, V3(4.4, 9.4, 4.4), k: 1.3)
            belly(23 + q, .bicipiti, gu, a.up, V3(0, 17.2, 2.5), V3(3.4, 8.8, 3.2), k: 1.0)
            for x: Float in [-1, 1] { belly((x > 0 ? 24 : 25) + q, .tricipiti, gu, a.up, V3(x * 1.75, 14.8, -2.3), V3(2.9, 9.6, 3.2), k: 1.0) }
            ell(gu, a.up, V3(0, 26.6, -2.0), V3(2.4, 3.2, 2.0), k: 2)
            cone(gf, a.fo, V3(0, 0, 0), 3.5, V3(0, Dim.fa, 0), 2.35)
            for x: Float in [-1, 1] { belly((x > 0 ? 26 : 27) + q, .none, gf, a.fo, V3(x * 1.7, 6.6, 0.7), V3(2.9, 8.8, 3.1), k: 1.0) }
            belly(28 + q, .none, gf, a.fo, V3(0, 7.6, -1.6), V3(3.0, 9.6, 2.5), k: 1.0)
            let h = a.hand
            if a.open {
                ell(gf, h, V3(0, 4.6, 0), V3(4.0, 5.0, 1.55), k: 2)
                for (i, len) in [(Float(-1.5), Float(15.2)), (-0.5, 16.9), (0.5, 17.4), (1.5, 16.2)] {
                    rope(30 + q + Int32(i + 1.5), .none, gf, h.pt(V3(i * 2.0, 7.0, 0)), 0.93, h.pt(V3(i * 2.85, len, 0)), 0.72, k: 0.1)
                }
                rope(34 + q, .none, gf, h.pt(V3(-side * 2.6, 2.6, 0.5)), 1.4, h.pt(V3(-side * 6.0, 9.0, 0.7)), 0.9, k: 0.8)
            } else {
                // il pugno avvolge l'impugnatura: dorso verso il polso, quattro dita attorno all'asse
                ell(gf, h, V3(0, 3.4, 0), V3(3.7, 4.4, 2.35), k: 2)
                for i in 0..<4 {
                    let x = (Float(i) - 1.5) * 1.95, n = prims.count, r = h.r
                    prims.append(Prim(a: v4(h.pt(V3(x, Dim.grip, 0)), 2.35), b: SIMD4(1.15, 0, 0, 0), c0: v4(r.columns.1), c1: v4(r.columns.0), c2: v4(r.columns.2), kind: 4, group: gf, k: 0.35))
                    seal(n, 30 + q + Int32(i), .none)
                }
                ell(gf, h, V3(0, Dim.grip, 0), V3(3.7, 2.5, 2.5), k: 0.3)
            }
        }

        // MARK: gambe
        for (side, l, gt, gs, gh) in [(Float(1), s.lL, G.tL, G.sL, G.shoeL), (-1, s.lR, G.tR, G.sR, G.shoeR)] {
            let q: Int32 = side > 0 ? 0 : 40, o = -side      // esterno, nel sistema dell'osso
            cone(gt, l.th, V3(0, 1, 0), 8.5, V3(0, Dim.th, 0), 4.9)
            belly(15 + q, .none, gt, l.th, V3(-o * 3.6, 9, -0.6), V3(5.2, 15, 6.6), k: 3.0)                         // adduttori
            belly(16 + q, .quadricipiti, gt, l.th, V3(o * 3.7, 21, 2.7), V3(4.3, 19.5, 5.0), k: 1.5)                // vasto laterale
            belly(17 + q, .quadricipiti, gt, l.th, V3(-o * 3.1, 31, 3.4), V3(3.5, 11, 3.9), k: 1.5)                // vasto mediale
            belly(18 + q, .quadricipiti, gt, l.th, V3(0.2 * o, 19, 4.9), V3(3.7, 18.0, 3.7), k: 1.2)                // retto femorale
            belly(19 + q, .femorali, gt, l.th, V3(o * 2.9, 23, -3.9), V3(3.6, 17.5, 4.1), k: 1.8)                   // bicipite femorale
            belly(29 + q, .femorali, gt, l.th, V3(-o * 2.8, 23.5, -3.9), V3(3.4, 17.5, 4.0), k: 1.8)                // semitendinoso
            cone(gs, l.sh, V3(0, 0, 0.2), 4.9, V3(0, Dim.sh, 0), 3.0)
            belly(35 + q, .none, gs, l.sh, V3(0, 0.4, 3.5), V3(2.6, 3.3, 2.0), k: 1.4)                              // rotula
            belly(36 + q, .polpacci, gs, l.sh, V3(0, 19, -1.5), V3(4.0, 12.5, 3.2), k: 2.6)                         // soleo
            belly(37 + q, .polpacci, gs, l.sh, V3(-o * 2.3, 11.4, -3.1), V3(3.2, 9.8, 3.7), k: 1.7)                 // gastrocnemio mediale
            belly(38 + q, .polpacci, gs, l.sh, V3(o * 2.4, 10.4, -2.9), V3(3.0, 8.8, 3.5), k: 1.7)                  // e laterale
            belly(39 + q, .none, gs, l.sh, V3(o * 1.7, 14, 2.1), V3(2.6, 13, 2.5), k: 2.2)                          // tibiale anteriore
            for x: Float in [-1, 1] { ell(gs, l.sh, V3(x * 2.4, Dim.sh - 1.5, -0.2), V3(1.3, 1.7, 1.6), k: 1) }
            let F = l.foot, up = F.r.columns.2
            // scarpa: tallone, pianta, punta, collo
            cone(gh, F, V3(0, -3.4, -4.4), 4.1, V3(0, 11.0, -5.3), 3.8, k: 2)
            ell(gh, F, V3(-o * 0.1, 13.0, -5.5), V3(4.8, 7.2, 3.4), k: 2)
            cone(gh, F, V3(0, -0.9, -0.6), 4.0, V3(0, 8.5, -4.1), 3.2, k: 3)
            cloth(Tone.sole, [gh], F.pt(V3(0, 0, -Dim.ankleY + 2.1)), up)
            cloth(Tone.shoe, [gh], F.pt(V3(0, 0, 60)), up)
            cloth(Tone.short, [gt], l.th.pt(V3(0, 20, 0)), l.th.r.columns.1)
        }
    }
}
