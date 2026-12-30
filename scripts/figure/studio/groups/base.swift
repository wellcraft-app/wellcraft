import Foundation
import simd

// Esempi di riferimento: panca (approvata), squat, stacco, trazioni.

let groupMoves: [Move] = [Moves.bench(), squat(), deadlift(), pullup()]

func squat() -> Move {
    let bar = V3(0, 22.5, -9.9)        // asta sui trapezi, sotto la settima cervicale, in coordinate del torace
    func at(_ s: Skel) -> V3 { s.chest.pt(bar) }
    return Move(id: "squat_barbell", title: "Squat con bilanciere", primary: [.quadricipiti], secondary: [.glutei, .femorali], cam: Cam(az: 42, el: 10), rest: 1, frames: 30,
        pose: { t in
            var p = Pose()
            p.plant(half: 18, out: 22)
            p.pitch = lerp(4, 40, t); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-1, -24, t), 0, 0)
            p.root = V3(0, lerp(Dim.hipY - 2, 46.5, t), 0)
            for _ in 0..<14 { p.root.z += (4.5 - at(solve(p)).z) * 0.9 }      // asta sempre sopra il mesopiede
            let k = solve(p), b = at(k)
            p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in var q = Props(); q.barbell(at(k), half: 80, collar: 65.5); return q },
        rules: [
            Rule("coscia parallela o appena sotto", 1, -12...3) { $0.thigh() },
            Rule("asta sopra il mesopiede (cm dalla caviglia)", nil, 3...6) { at($0.s).z },
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.4) { barGap($0.b, at($0.s)) },
            Rule("ginocchia in linea con le punte", nil, 0...8) { $0.kneeTrack() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("busto dalla verticale", 1, 25...45) { $0.trunk },
            Rule("stinco dalla verticale", 1, 15...38) { $0.shin() },
            Rule("ginocchia quasi tese in piedi", 0, 160...180) { $0.knee() }
        ],
        covers: ["back_squat"], load: 60, loadAt: at, note: "Tecnica comune; Myer 2014 (non letto per intero)")
}

func deadlift() -> Move {
    let gx: Float = 24
    func body(_ pitch: Float, _ knee: Float, _ z: Float, _ a: Float) -> Pose {
        var p = Pose(); p.plant(half: 10, out: 10)
        p.pitch = pitch; p.lum = V3(-2, 0, 0); p.neck = V3(lerp(-24, 1, a), 0, 0)
        p.root = V3(0, 60, z); p.kneeAngle(knee); return p
    }
    // partenza: asta a 22,5 cm (dischi da gara), ginocchio a 108°, spalle 3 cm davanti all'asta
    var pitch0: Float = 66, z0: Float = -34
    for _ in 0..<40 {
        let p = body(pitch0, 108, z0, 0), c = hangBar(p, gx: gx), sh = solve(p).L.sh
        pitch0 += (c.y - 22.5) * 0.35; z0 += (c.z + 3 - sh.z) * 0.5
    }
    return Move(id: "deadlift", title: "Stacco da terra", primary: [.femorali], secondary: [.glutei, .schiena], cam: Cam(az: 138, el: 9), frames: 30,
        pose: { t in
            // prima si distendono le ginocchia, poi l'anca: il busto si alza quando l'asta supera il ginocchio
            let a = smooth01((t - 0.12) / 0.88)
            var p = body(lerp(pitch0, -1, a), lerp(108, 174, 1 - pow(1 - t, 1.7)), lerp(z0, -0.5, a), a)
            let bar = hangBar(p, gx: gx)
            p.arms { s in .grip(bar + V3(s * gx, 0, 0), pole: V3(s * 0.5, 0, -1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        },
        props: { k, _ in var q = Props(); q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 22.5, collar: 65.5); return q },
        rules: [
            Rule("asta che sfiora le gambe (cm)", nil, -0.3...3.5) { o in (-8...8).map { o.gap(o.gripC + V3(Float($0) * 2.2, 0, 0), 1.35, [G.torso, G.tL, G.tR, G.sL, G.sR]) }.min()! },
            Rule("asta vicina al mesopiede (cm dalla caviglia)", 0, 3...9) { $0.gripC.z },
            Rule("spalle appena davanti all'asta (cm)", 0, 1...6) { $0.s.L.sh.z - $0.gripC.z },
            Rule("braccia tese", nil, 172...180) { $0.elbow() },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchio in partenza", 0, 95...130) { $0.knee() },
            Rule("anche più basse delle spalle, più alte delle ginocchia (cm sopra il ginocchio)", 0, 4...30) { $0.s.lL.hip.y - $0.s.lL.kn.y },
            Rule("anca distesa alla fine", 1, 170...180) { $0.hip() },
            Rule("ginocchio disteso alla fine", 1, 168...180) { $0.knee() },
            Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() }
        ],
        covers: [], load: 80, note: "Ginocchio in partenza ≈ 110° ± 11,5 (PubMed 27893476)")
}

func pullup() -> Move {
    let barY: Float = 225, half: Float = 27
    return Move(id: "pullup", title: "Trazioni alla sbarra", primary: [.schiena], secondary: [.bicipiti], cam: Cam(az: 205, el: 6), rest: 1, frames: 30,
        pose: { t in
            var p = Pose(); let a = t
            p.pitch = lerp(0, -10, a); p.lum = V3(-3, 0, 0); p.tho = V3(-2, 0, 0); p.neck = V3(lerp(0, -3, a), 0, 0)
            p.shrug = lerp(1.5, -1.5, a)
            p.legs { s in .fk(dirS(lerp(-4, 4, a), out: 3, side: s), dirS(lerp(-26, -22, a), out: 1, side: s), V3(0, -0.8, -0.35)) }
            let reach = Dim.ua + Dim.fa + Dim.grip - 0.15
            p.arms { s in .grip(V3(s * half, barY, 0), pole: V3(s, -0.25, lerp(0.35, 0.1, a))) }
            p.grips { _ in V3(1, 0, 0) }
            p.root = V3(0, 90, 0)
            for _ in 0..<12 {
                let k = solve(p)
                // in basso braccia tese; in alto mento sopra la sbarra
                let dx = k.L.sh.x - half, low = barY - (reach * reach - dx * dx - k.L.sh.z * k.L.sh.z).squareRoot() - k.L.sh.y
                let hi = barY + 2.5 - k.head.pt(V3(0, 7, 8)).y
                p.root.y += lerp(low, hi, a) * 0.9
                p.root.z += (lerp(0, -9.5, smooth01(a)) - k.L.sh.z) * 0.9
            }
            return p
        },
        props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 58); return q },
        rules: [
            Rule("braccia distese in basso", 0, 168...180) { $0.elbow() },
            Rule("mento sopra la sbarra (cm)", 1, 1...6) { $0.chin.y - barY },
            Rule("presa / larghezza spalle", nil, 1.2...1.7) { $0.gripWidth },
            Rule("gomiti scesi verso i fianchi alla fine", 1, 0...75) { $0.armLift() },
            Rule("corpo verticale, senza slancio", nil, 0...16) { $0.trunk },
            Rule("sbarra davanti al collo, non dentro (cm)", nil, 0.2...60) { $0.gap(V3(0, barY, 0), 1.5, [G.torso, G.head]) }
        ],
        covers: ["pull_up"], note: "ACE, Pull-ups: braccia distese, gomiti verso il basso ai lati, mento all'altezza della sbarra")
}
