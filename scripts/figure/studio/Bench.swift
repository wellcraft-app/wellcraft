import Foundation
import simd

// Panca piana con bilanciere: modello approvato il 23-12-2026.

enum Moves {
    /// Corpo sulla panca, uguale per tutto il movimento: scapole addotte, arco lombare naturale, piedi piatti.
    static let benchTop: Float = 43
    static func benchBase(_ y: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, y, 8); p.pitch = -90
        p.lum = V3(-7, 0, 0); p.tho = V3(4, 0, 0); p.neck = V3(6, 0, 0); p.protract = -1
        p.legs { s in .ik(V3(s * 21, Dim.ankleY, 48), pole: V3(s * 0.35, 1, 0.5), toe: V3(s * 0.3, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    /// Misure ricavate dal corpo, non scelte a occhio.
    struct BenchFit { var rootY: Float, low: V3, high: V3, half: Float, pole: V3 }
    static let benchFit: BenchFit = {
        // il dorso poggia sul cuscino, che cede di mezzo centimetro
        var y = benchTop + 11.5
        for _ in 0..<6 {
            let s = solve(benchBase(y)); var b = Build(); b.body(s)
            y += (benchTop - 0.5) - underside(b, x: 9, z: s.chest.pt(V3(0, 14, 0)).z)
        }
        let s = solve(benchBase(y)); var b = Build(); b.body(s)
        // in basso l'asta (raggio 1,35) tocca il petto fra i capezzoli e la fine dello sterno; il punto esatto è quello
        // che tiene l'avambraccio verticale con una presa di 1,85 volte la larghezza delle spalle
        let sh = s.L.sh
        var low = V3(0, 0, 0), half: Float = 1000
        for c in stride(from: Float(7), through: 12, by: 0.1) {
            let z = s.chest.pt(V3(0, c, 12)).z
            var h: Float = benchTop + 32
            while barGap(b, V3(0, h, z)) > 0.02 { h -= 0.02 }
            let dy = h - (Dim.fa + Dim.grip) - sh.y, dz = z - sh.z
            let g = sh.x + max(0, Dim.ua * Dim.ua - dy * dy - dz * dz).squareRoot()
            if abs(g - 1.85 * Dim.biacromial / 2) < abs(half - 1.85 * Dim.biacromial / 2) { half = g; low = V3(0, h, z) }
        }
        let dy = low.y - (Dim.fa + Dim.grip) - sh.y, dz = low.z - sh.z
        // in alto l'asta sta sopra l'articolazione della spalla, gomiti distesi
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.06, dx = half - sh.x
        let high = V3(0, sh.y + (reach * reach - dx * dx).squareRoot(), sh.z)
        return BenchFit(rootY: y, low: low, high: high, half: half, pole: normalize(V3(half - sh.x, dy, dz)))
    }()

    static func bench() -> Move {
        let f = benchFit
        return Move(id: "bench_barbell", title: "Panca piana con bilanciere", primary: [.petto], secondary: [.tricipiti, .spalle], cam: Cam(az: 58, el: 17), rest: 1, frames: 36,
            pose: { t in
                var p = benchBase(f.rootY)
                func at(_ t: Float) -> V3 { V3(0, lerp(f.low.y, f.high.y, t), lerp(f.low.z, f.high.z, smooth01(t))) }
                let bar = at(t)
                // a braccio quasi teso il verso del gomito non cambia più: il braccio non ruota su sé stesso
                let e = elbowUnder(solve(p).L.sh, at(min(t, 0.86)) + V3(f.half, 0, 0), f.pole, maxOpen: 73)
                p.arms { s in .grip(bar + V3(s * f.half, 0, 0), pole: V3(s * e.x, e.y, e.z)) }
                return p
            },
            props: { k, t in
                var q = Props()
                q.bench(z0: -78, z1: 26, top: benchTop)
                q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 16, collar: 65.5)
                return q
            },
            rules: [
                Rule("aria fra asta e petto (cm)", 0, -0.1...0.1) { barGap($0.b, $0.gripC) },
                Rule("punto di contatto sul torace (capezzoli ≈ 7,5)", 0, 6...10) { $0.onChest($0.gripC).y },
                Rule("avambraccio dalla verticale", 0, 0...2) { $0.forearm() },
                Rule("gomito dal fianco", 0, 45...75) { let a = $0.s.L, z = $0.s.chest.r.columns.2, u = a.el - a.sh; return angle(u - z * dot(u, z), -$0.s.chest.r.columns.1) },
                Rule("presa / larghezza spalle", nil, 1.4...2) { $0.gripWidth },
                Rule("gomito disteso", 1, 172...180) { $0.elbow() },
                Rule("asta sopra la spalla, scarto lungo il corpo (cm)", 1, -1...1) { $0.gripC.z - $0.s.L.sh.z },
                Rule("polso in linea", nil, 0...5) { $0.wrist() },
                Rule("scapole sul cuscino (cm)", nil, -1.6...0.1) { underside($0.b, x: 9, z: $0.s.chest.pt(V3(0, 14, 0)).z) - Moves.benchTop },
                Rule("glutei sul cuscino (cm)", nil, -1.6...0.1) { underside($0.b, x: 7, z: $0.s.pelvis.pt(V3(0, -2, 0)).z) - Moves.benchTop },
                Rule("nuca sul cuscino (cm)", nil, -1.6...0.1) { underside($0.b, x: 0, z: $0.s.head.pt(V3(0, 17, 0)).z) - Moves.benchTop },
                Rule("stinco dalla verticale", nil, 0...15) { $0.shin() },
                Rule("avambraccio visto di lato", nil, -10...10) { let a = $0.s.L; return atan2(a.wr.z - a.el.z, a.wr.y - a.el.y) * 180 / .pi }
            ],
            covers: ["bench_press"], note: "Sandler (Human Kinetics); NASM; Noteboom 2024")
    }
}
