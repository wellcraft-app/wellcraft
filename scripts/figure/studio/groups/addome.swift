import Foundation
import simd

// Addome. Posizioni derivate dalle guide di esecuzione dell'app (data/exercise_guides_it.txt, exercises_it.txt).

private let UP = V3(0, 1, 0)
/// Direzione nel piano sagittale: 0 = verso +Z, 90 = in alto, 180 = verso -Z, -90 = giù.
private func d(_ a: Float, x: Float = 0) -> V3 { normalize(V3(x, sin(rad(a)), cos(rad(a)))) }
private let trunkGroups: Set<Int32> = [G.torso, G.head]

/// Distanza minima del corpo da un piano (normale n, punto c), sondata su una griglia di x e di ascisse lungo il piano.
private func clearance(_ b: Build, n: V3 = UP, c: V3 = V3(0, 0, 0), u0: Float, u1: Float, half: Float = 14, groups: Set<Int32> = [G.torso, G.head]) -> Float {
    let nn = normalize(n), e = normalize(cross(V3(1, 0, 0), nn))     // con n = UP, e = +Z
    var best: Float = 1e4
    for x in stride(from: -half, through: half, by: 3.5) {
        for u in stride(from: u0, through: u1, by: 3) {
            let base = c + V3(x, 0, 0) + e * u
            var h: Float = -30
            for _ in 0..<60 { let dd = bodyDist(b, base + nn * h, groups: groups); if dd < 0.08 { break }; h += max(0.08, dd * 0.9); if h > 90 { break } }
            best = min(best, h)
        }
    }
    return best
}
private func body(_ p: Pose) -> (Skel, Build) { let s = solve(p); var b = Build(); b.body(s); return (s, b) }
/// Posa il tronco (e la testa) sul piano, cedendo di mezzo centimetro.
private func settle(_ p: inout Pose, n: V3 = UP, c: V3 = V3(0, 0, 0), groups: Set<Int32> = [G.torso, G.head]) {
    let e = normalize(cross(V3(1, 0, 0), normalize(n)))
    for _ in 0..<2 {
        let (s, b) = body(p)
        let a = dot(s.head.pt(V3(0, 16, 0)) - c, e), z = dot(s.pelvis.pt(V3(0, -8, 0)) - c, e)
        let g = clearance(b, n: n, c: c, u0: min(a, z) - 6, u1: max(a, z) + 6, groups: groups)
        p.root -= normalize(n) * (g + 0.5)
    }
}
/// Altezza da terra della zona del tronco attorno a un punto.
private func air(_ o: O, _ q: V3, _ span: Float = 4) -> Float { clearance(o.b, u0: q.z - span, u1: q.z + span, half: 10, groups: [G.torso]) }
private func lumbarAir(_ o: O) -> Float { air(o, o.s.lumbar.pt(V3(0, 5, 0))) }
private func gluteAir(_ o: O) -> Float { air(o, o.s.pelvis.pt(V3(0, -2, 0))) }
private func scapAir(_ o: O) -> Float { air(o, o.s.chest.pt(V3(0, 14, -4)), 3) }
private func headAir(_ o: O) -> Float { let q = o.s.head.pt(V3(0, 17, 0)); return clearance(o.b, u0: q.z - 4, u1: q.z + 4, half: 7, groups: [G.head]) }
private func kneeMean(_ o: O) -> Float { (o.knee(1) + o.knee(-1)) / 2 }
private func mid(_ a: V3, _ b: V3) -> V3 { (a + b) / 2 }
private func shMid(_ s: Skel) -> V3 { mid(s.L.sh, s.R.sh) }
private func hipMid(_ s: Skel) -> V3 { mid(s.lL.hip, s.lR.hip) }
private func anMid(_ s: Skel) -> V3 { mid(s.lL.an, s.lR.an) }
/// Angolo spalla-anca-caviglia: 180 = corpo in linea.
private func line(_ o: O) -> Float { angle(shMid(o.s) - hipMid(o.s), anMid(o.s) - hipMid(o.s)) }
private func elev(_ v: V3) -> Float { asin(max(-1, min(1, normalize(v).y))) * 180 / .pi }
private func legElev(_ o: O, _ s: Float = 1) -> Float { let l = o.s.leg(s); return elev(l.an - l.hip) }
/// Rotazione del torace rispetto al bacino (+ = verso la sinistra della persona).
private func twist(_ o: O) -> Float { let v = o.s.pelvis.r.transpose * o.s.chest.r.columns.2; return atan2(v.x, v.z) * 180 / .pi }
private func wave(_ t: Float) -> Float { cos(2 * .pi * t) }

/// Piede: altezza della caviglia perché la suola (punta o tallone) tocchi terra.
private func ankleHeight(toe: V3, shank: V3) -> Float {
    let y = normalize(toe), z = perp(-normalize(shank), y, UP)
    return -[Float(17), -6].map { (y * $0 - z * Dim.ankleY).y }.min()!
}

// MARK: gambe e braccia da sdraiati
/// Ginocchia piegate e piedi a terra, a `dist` cm dall'anca.
private func feetFlat(_ p: inout Pose, dist: Float = 50, half: Float = 11) {
    let z = p.root.z + dist
    p.legs { s in .ik(V3(s * half, Dim.ankleY, z), pole: V3(s * 0.1, 1, 0), toe: V3(s * 0.12, 0, 1)) }
}
private func legsDir(_ p: inout Pose, _ thigh: Float, _ shin: Float, toe: Float? = nil, half: Float = 0.02) {
    p.legs { s in .fk(d(thigh, x: s * half), d(shin, x: -s * 0.02), d(toe ?? (shin + 25))) }
}
private enum HeadHands { case side, behind }
private func handsAtHead(_ p: inout Pose, _ kind: HeadHands = .side) {
    let k = solve(p)
    let x: Float = kind == .side ? 13.5 : 11.5, z: Float = kind == .side ? -1 : -8
    p.arms { s in .palm(k.head.pt(V3(s * x, 13, z)), pole: k.chest.dir(V3(s, 0.1, kind == .side ? 0.3 : 0.16)), hand: k.head.dir(V3(-s * 0.35, 1, -0.1))) }
}
/// L'avambraccio destro passa sopra il sinistro: 3 cm più avanti, a contatto senza compenetrarlo.
private func armsCrossed(_ p: inout Pose, out: Float = 0, tuck: Float = 0) {      // tuck: gomiti raccolti, per non finire nelle cosce
    let k = solve(p)
    p.armL = .palm(k.chest.pt(V3(-6, 12, 15 + out)), pole: k.chest.dir(V3(0.7, -1, 0.3 - tuck)), hand: k.chest.dir(V3(-1, 0.5, -0.15)))
    p.armR = .palm(k.chest.pt(V3(6, 10, 20.5 + out)), pole: k.chest.dir(V3(-0.7, -1, 0.3 - tuck)), hand: k.chest.dir(V3(1, 0.6, -0.15)))
}
/// Braccio disteso lungo `v`, gomito appena morbido verso l'esterno (piano di flessione sempre definito).
private func straight(_ v: V3, _ s: Float) -> Arm { let u = normalize(v); return .fk(u + V3(s * 0.065, 0, 0), u - V3(s * 0.065, 0, 0)) }
private func armsAlongFloor(_ p: inout Pose, x: Float = 24) {
    let k = solve(p)
    p.arms { s in let sh = k.arm(s).sh; let dz = max(0, 54.0 * 54 - (sh.y - 3) * (sh.y - 3) - (x - abs(sh.x)) * (x - abs(sh.x))).squareRoot()
        return .palm(V3(s * x, 3, sh.z + dz), pole: V3(s, 0.5, 0), hand: V3(0, 0, 1)) }
}
private func floorProps(_ z0: Float, _ z1: Float) -> (Skel, Float) -> Props { { _, _ in var q = Props(); q.mat(z0: z0, z1: z1); return q } }

// MARK: crunch e sit-up
/// Retroversione del bacino che porta la zona lombare verso terra lasciando il torace piatto.
private let flatTilt: Float = 9
private func supine(_ lum: Float, _ tho: Float, _ neck: Float, tilt: Float = 0, twistY: Float = 0) -> Pose {
    var p = Pose(); p.root = V3(0, 14, 10); p.pitch = -90 - flatTilt + tilt
    p.lum = V3(flatTilt + lum, twistY * 0.3, 0); p.tho = V3(tho, twistY * 0.7, 0); p.neck = V3(neck, 0, 0)
    return p
}

private enum CrunchArms { case sides, chestCross, plate, overhead }
private func crunch(id: String, title: String, arms: CrunchArms, covers: [String], cam: Cam = Cam(az: 80, el: 16)) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 8, t), lerp(0, 27, t), lerp(2, 8, t))
        settle(&p); feetFlat(&p)
        switch arms {
        case .sides: handsAtHead(&p)
        case .chestCross: armsCrossed(&p)
        case .plate: armsCrossed(&p, out: 4)      // braccia incrociate sopra il disco
        case .overhead:
            let k = solve(p)
            p.arms { s in let a = slerpDir(d(172), k.chest.dir(V3(0, 1, 0.45)), t); return .fkOpen(a + V3(s * 0.05, 0, 0), a, a) }
        }
        return p
    }
    var r: [Rule] = [
        Rule("zona lombare a terra (cm di aria)", nil, -1.6...2.5) { lumbarAir($0) },
        Rule("scapole staccate in cima (cm)", 1, 4...20) { scapAir($0) },
        Rule("scapole a terra in partenza (cm)", 0, -1.6...1.8) { scapAir($0) },
        Rule("flessione della colonna in cima (gradi, voluta)", 1, 28...48) { $0.spine },
        Rule("mento non schiacciato sul petto (gradi)", nil, 0...16) { $0.headTilt },
        Rule("ginocchia piegate", nil, 55...100) { kneeMean($0) },
        Rule("bacino a terra (cm)", nil, -1.8...2.5) { gluteAir($0) },
    ]
    if arms == .sides { r.append(Rule("mani ai lati della testa (cm dall'orecchio)", nil, 0...9) { length($0.s.L.grip - $0.s.head.pt(V3(8, 13, 0))) }) }
    return Move(id: id, title: title, primary: [.addome], cam: cam, rest: 1, frames: 26, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -85, z1: 75)
            if arms == .plate { q.disc(k.chest.pt(V3(0, 8, 14.5)), axis: k.chest.r.columns.2, r: 15, thick: 2.4) }
            return q },
        rules: r, covers: covers, note: "Guida dell'app: si staccano solo testa e scapole, lombare a terra")
}

private func crossCrunch() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 9, t), lerp(0, 27, t), lerp(2, 8, t), twistY: lerp(0, 36, t))
        settle(&p); feetFlat(&p); handsAtHead(&p, .behind); return p
    }
    return Move(id: "cross_body_crunch", title: "Crunch obliquo", primary: [.addome], cam: Cam(az: 30, el: 34), rest: 1, pose: pose, props: floorProps(-85, 75),
        rules: [
            Rule("zona lombare a terra (cm di aria)", nil, -1.6...2.5) { lumbarAir($0) },
            Rule("rotazione del torace verso il ginocchio opposto", 1, 25...45) { twist($0) },
            Rule("spalla destra più alta della sinistra in cima (cm)", 1, 7...30) { $0.s.R.sh.y - $0.s.L.sh.y },
            Rule("gomito destro verso il ginocchio sinistro (cm guadagnati)", 1, 12...60) { o in let a = observeElbow(pose(0)); return a - length(o.s.R.el - o.s.lL.kn) },
            Rule("bacino fermo a terra (cm)", nil, -1.8...2.5) { gluteAir($0) },
            Rule("ginocchia piegate", nil, 55...100) { kneeMean($0) },
            Rule("flessione della colonna (voluta)", 1, 25...48) { $0.spine },
        ], covers: ["fx_cross_body_crunch", "fx_elbow_to_knee"], note: "Guida dell'app")
}
private func observeElbow(_ p: Pose) -> Float { let k = solve(p); return length(k.R.el - k.lL.kn) }

private func sideCrunch() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 20, 0); p.roll = -90
        p.lum = V3(0, 0, lerp(0, 13, t)); p.tho = V3(0, 0, lerp(-2, 20, t)); p.neck = V3(3, 0, lerp(-6, 2, t))
        for _ in 0..<2 { let (_, b) = body(p); var g: Float = 1e4
            for x in stride(from: Float(-10), through: 80, by: 3.5) { for z in [Float(-8), -3, 2, 7] { var h: Float = -30
                for _ in 0..<60 { let dd = bodyDist(b, V3(x, h, z), groups: [G.torso]); if dd < 0.08 { break }; h += max(0.08, dd * 0.9); if h > 90 { break } }; g = min(g, h) } }
            p.root.y -= g + 0.5 }
        let r = p.root
        p.legL = .fk(V3(-0.55, -0.06, 0.83), V3(-0.9, 0, -0.43), V3(-0.8, 0.02, -0.55))
        p.legR = .fk(V3(-0.55, -0.2, 0.81), V3(-0.9, -0.02, -0.43), V3(-0.8, 0.02, -0.55))
        _ = r
        let k = solve(p)
        p.armR = .palm(k.head.pt(V3(-9, 9, -7)), pole: k.chest.dir(V3(-1, 0.2, -0.2)), hand: k.head.dir(V3(0.35, 1, 0)))
        p.armL = .palm(V3(k.L.sh.x - 14, 3, k.L.sh.z + 38), pole: V3(0.3, 1, 0), hand: V3(-0.3, 0, 1))
        return p
    }
    return Move(id: "side_lying_crunch", title: "Crunch laterale a terra", primary: [.addome], cam: Cam(az: 12, el: 14), rest: 1, pose: pose,
        props: { _, _ in var q = Props(); q.box(V3(0, 0, 8), V3(95, 0.6, 40), round: 0.5); return q },
        rules: [
            Rule("flessione laterale in cima (gradi)", 1, 20...45) { o in let v = o.s.pelvis.r.transpose * o.s.chest.r.columns.1; return abs(atan2(v.x, v.y)) * 180 / .pi },
            Rule("spalle salite (cm)", 1, 6...30) { $0.s.R.sh.y - solve(pose(0)).R.sh.y },
            Rule("nessuna rotazione: petto rivolto di lato", nil, 0...10) { angle($0.s.chest.r.columns.2, V3(0, 0, 1)) },
            Rule("anche impilate (cm in avanti/indietro)", nil, -2...2) { $0.s.lR.hip.z - $0.s.lL.hip.z },
            Rule("ginocchia piegate", nil, 80...140) { kneeMean($0) },
        ], covers: ["fx_oblique_crunches_on_the_floor", "fx_oblique_crunches"], feetMove: true, note: "Guida dell'app: su un fianco, si solleva la spalla verso l'anca")
}

private func sitUp(id: String, title: String, top: Float, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 13, smooth01(t * 1.6)), lerp(0, 18, smooth01(t * 1.6)), lerp(2, 5, t), tilt: top * smooth01((t - 0.12) / 0.88))
        settle(&p, groups: [G.torso, G.head]); feetFlat(&p, dist: 56)
        armsCrossed(&p, tuck: 0.45 * smooth01((t - 0.5) / 0.5)); return p
    }
    let full = top > 60
    return Move(id: id, title: title, primary: [.addome], cam: Cam(az: 70, el: 11), rest: 1, frames: 30, pose: pose, props: floorProps(-85, 75),
        rules: [
            Rule("busto dall'orizzontale in cima", 1, full ? 70...100 : 48...66) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("schiena a terra in partenza (cm)", 0, -1.6...1.8) { scapAir($0) },
            Rule("ginocchia piegate", nil, 55...100) { kneeMean($0) },
            Rule("mento non schiacciato sul petto (gradi)", nil, 0...16) { $0.headTilt },
            Rule("flessione della colonna (voluta)", 1, 22...45) { $0.spine },
            Rule("bacino sempre a terra (cm)", nil, -1.8...3) { clearance($0.b, u0: $0.s.pelvis.o.z - 12, u1: $0.s.pelvis.o.z + 8, groups: [G.torso]) },
            Rule("braccia incrociate al petto (cm dal torace)", nil, 8...24) { $0.onChest($0.gripC).z },
        ], covers: covers, note: "Guida dell'app: braccia incrociate, piedi a terra")
}

private func vUp() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 9, t), lerp(0, 14, t), lerp(2, 8, t), tilt: lerp(0, 50, t))
        settle(&p)
        legsDir(&p, lerp(5, 58, t), lerp(5, 58, t), toe: lerp(20, 80, t))
        let k = solve(p)
        p.arms { s in let a = slerpDir(d(174), normalize(k.leg(s).an + V3(0, 8, 0) - k.arm(s).sh), t)
            return straight(slerpDir(a, d(100), sin(.pi * t) * 0.35), s) }
        return p
    }
    return Move(id: "v_up", title: "V-up", primary: [.addome], cam: Cam(az: 80, el: 9), rest: 1, frames: 30, pose: pose, props: floorProps(-90, 70),
        rules: [
            Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
            Rule("gomiti tesi", nil, 170...180) { $0.elbow() },
            Rule("gambe alte in cima (gradi dal suolo)", 1, 45...70) { legElev($0) },
            Rule("busto alto in cima (gradi dal suolo)", 1, 45...70) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("mani verso i piedi (gradi di scarto)", 1, 0...8) { angle($0.s.L.grip - $0.s.L.sh, $0.s.lL.an + V3(0, 8, 0) - $0.s.L.sh) },
            Rule("braccia oltre la testa in partenza (gradi dal suolo)", 0, -6...20) { elev($0.s.L.grip - $0.s.L.sh) },
            Rule("talloni sollevati appena dal suolo in partenza (cm)", 0, 8...24) { anMid($0.s).y },
        ], covers: ["v_up", "fx_jackknife_sit_up"], note: "Guida dell'app: braccia e gambe distese salgono insieme")
}

// MARK: gambe da sdraiati
private func reverseCrunch() -> Move {
    let anchor: V3 = { var p = supine(0, 0, 3); settle(&p); return solve(p).chest.pt(V3(0, 16, 0)) }()
    func pose(_ t: Float) -> Pose {
        let curl = lerp(0, 34, t)
        var p = supine(curl * 0.7, curl * 0.3, 3); p.pitch = -90 - flatTilt - curl
        p.root += anchor - solve(p).chest.pt(V3(0, 16, 0))
        legsDir(&p, lerp(90, 135, t), lerp(0, 25, t), toe: lerp(20, 50, t))
        armsAlongFloor(&p)
        return p
    }
    return Move(id: "reverse_crunch", title: "Crunch inverso", primary: [.addome], cam: Cam(az: 76, el: 10), rest: 1, pose: pose, props: floorProps(-85, 70),
        rules: [
            Rule("anche sopra le ginocchia in partenza: coscia verticale", 0, 82...98) { $0.thigh() },
            Rule("bacino sollevato in cima (cm)", 1, 5...25) { gluteAir($0) },
            Rule("scapole a terra (cm)", nil, -1.8...2) { scapAir($0) },
            Rule("testa a terra (cm)", nil, -2...2.5) { headAir($0) },
            Rule("ginocchia piegate, non slanciate", nil, 60...110) { kneeMean($0) },
            Rule("colonna arrotolata in cima (voluta)", 1, 25...45) { $0.spine },
        ], covers: ["fx_reverse_crunch"], note: "Guida dell'app: si solleva il bacino, non si slanciano le gambe")
}

private func legRaiseLying() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(0, 0, 2); settle(&p)
        let a = lerp(9, 88, t); legsDir(&p, a, a, toe: a + 35)
        let k = solve(p)
        p.arms { s in .palm(V3(s * 15, 2.5, k.pelvis.o.z - 8), pole: V3(s, 0.6, 0), hand: V3(-s * 0.3, 0, 1)) }
        return p
    }
    return Move(id: "leg_raise_lying", title: "Sollevamento gambe sdraiato", primary: [.addome], cam: Cam(az: 82, el: 9), rest: 0.5, pose: pose, props: floorProps(-85, 100),
        rules: [
            Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
            Rule("gambe quasi a terra senza toccare (cm delle caviglie)", 0, 10...30) { anMid($0.s).y },
            Rule("gambe verticali in cima", 1, 82...95) { legElev($0) },
            Rule("zona lombare a terra (cm di aria)", nil, -1.6...2.5) { lumbarAir($0) },
            Rule("scapole a terra (cm)", nil, -1.8...1.8) { scapAir($0) },
            Rule("testa a terra (cm)", nil, -2...2.5) { headAir($0) },
        ], covers: ["leg_raise_lying"], note: "Guida dell'app: mani sotto i glutei, lombare a terra")
}

private func legPullIn() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 4, t), 0, 2, tilt: lerp(0, -4, t)); settle(&p)
        legsDir(&p, lerp(16, 118, t), lerp(16, 12, t), toe: lerp(40, 40, t))
        let k = solve(p)
        p.arms { s in .palm(V3(s * 15, 2.5, k.pelvis.o.z - 8), pole: V3(s, 0.6, 0), hand: V3(-s * 0.3, 0, 1)) }
        return p
    }
    return Move(id: "leg_pull_in", title: "Ginocchia al petto da sdraiato", primary: [.addome], cam: Cam(az: 80, el: 10), rest: 1, pose: pose, props: floorProps(-85, 100),
        rules: [
            Rule("gambe tese in partenza", 0, 170...180) { kneeMean($0) },
            Rule("piedi sollevati da terra in partenza (cm)", 0, 18...40) { anMid($0.s).y },
            Rule("ginocchia verso il petto: angolo dell'anca", 1, 40...80) { $0.hip() },
            Rule("ginocchio piegato in chiusura", 1, 60...90) { kneeMean($0) },
            Rule("zona lombare a terra (cm di aria)", nil, -1.8...3) { lumbarAir($0) },
            Rule("scapole a terra (cm)", nil, -1.8...2) { scapAir($0) },
        ], covers: ["fx_leg_pull_in"], note: "Guida dell'app")
}

private func bottomsUp() -> Move {
    let anchor: V3 = { var p = supine(0, 0, 3); settle(&p); return solve(p).chest.pt(V3(0, 16, 0)) }()
    func pose(_ t: Float) -> Pose {
        let curl = lerp(0, 40, t)
        var p = supine(curl * 0.3, curl * 0.7, 3); p.pitch = -90 - flatTilt - curl
        p.root += anchor - solve(p).chest.pt(V3(0, 16, 0))
        legsDir(&p, 90, 90, toe: lerp(125, 135, t))
        armsAlongFloor(&p); return p
    }
    return Move(id: "bottoms_up", title: "Bottoms up", primary: [.addome], cam: Cam(az: 80, el: 8), rest: 1, pose: pose, props: floorProps(-85, 70),
        rules: [
            Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
            Rule("gambe verso il soffitto", nil, 82...100) { legElev($0) },
            Rule("bacino sollevato in cima (cm)", 1, 8...12) { gluteAir($0) },
            Rule("scapole a terra (cm)", nil, -1.8...2) { scapAir($0) },
            Rule("colonna arrotolata (voluta)", 1, 28...50) { $0.spine },
        ], covers: ["fx_bottoms_up"], note: "Guida dell'app: talloni al soffitto, il bacino si arrotola")
}

private func deadBug() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(0, 0, 3); settle(&p)
        let w = sin(2 * .pi * t), a = smooth01(max(0, w)), b = smooth01(max(0, -w))
        // prima metà: braccio sinistro e gamba destra; seconda metà: il contrario
        func leg(_ e: Float, _ s: Float) -> Leg { .fk(d(lerp(90, 5, e), x: s * 0.02), d(lerp(0, 5, e)), d(lerp(60, 65, e))) }
        p.legL = leg(b, 1); p.legR = leg(a, -1)
        func arm(_ e: Float, _ s: Float) -> Arm { return straight(d(lerp(90, 176, e)), s) }
        p.armL = arm(a, 1); p.armR = arm(b, -1)
        return p
    }
    return Move(id: "dead_bug", title: "Dead bug", primary: [.addome], cam: Cam(az: 58, el: 18), rest: 0.25, frames: 32, loop: true, pose: pose, props: floorProps(-90, 95),
        rules: [
            Rule("zona lombare a terra (cm di aria)", nil, -1.6...2.2) { lumbarAir($0) },
            Rule("braccia verticali in partenza", 0, 86...94) { elev($0.s.L.grip - $0.s.L.sh) },
            Rule("ginocchia a 90 gradi sopra le anche in partenza", 0, 85...95) { kneeMean($0) },
            Rule("braccio opposto disteso senza toccare terra (cm)", 0.25, 4...16) { $0.s.L.grip.y },
            Rule("gamba opposta distesa", 0.25, 170...180) { $0.knee(-1) },
            Rule("tallone opposto senza toccare terra (cm)", 0.25, 10...28) { $0.s.lR.an.y },
            Rule("l'altro braccio resta verticale", 0.25, 86...94) { elev($0.s.R.grip - $0.s.R.sh) },
            Rule("l'altra gamba resta a 90 gradi", 0.25, 85...95) { $0.knee(1) },
        ], covers: ["dead_bug"], note: "Guida dell'app: braccio e gamba opposti, lombare schiacciata")
}

private func bicycle() -> Move {
    func pose(_ t: Float) -> Pose {
        let w = wave(t), u = (1 + w) / 2
        var p = supine(2, 32, 8, twistY: 26 * w); settle(&p)
        func leg(_ e: Float, _ s: Float) -> Leg { .fk(d(lerp(30, 112, e), x: s * 0.02), d(lerp(27, 10, e)), d(lerp(40, 40, e))) }
        p.legL = leg(u, 1); p.legR = leg(1 - u, -1)
        handsAtHead(&p, .behind)
        return p
    }
    return Move(id: "bicycle_crunch", title: "Crunch a bicicletta", primary: [.addome], cam: Cam(az: 55, el: 20), rest: 0, frames: 32, loop: true, pose: pose, props: floorProps(-85, 100), rules: [
            Rule("zona lombare a terra (cm di aria)", nil, -1.8...2.8) { lumbarAir($0) },
            Rule("spalle sollevate (cm, spalla più bassa)", nil, 6...30) { min($0.s.L.sh.y, $0.s.R.sh.y) - 9 },
            Rule("torace ruotato verso il ginocchio vicino", 0, 24...45) { twist($0) },
            Rule("torace ruotato dall'altra parte", 0.5, -45 ... -24) { twist($0) },
            Rule("gamba opposta quasi tesa", 0, 165...180) { $0.knee(-1) },
            Rule("ginocchio vicino piegato", 0, 60...100) { $0.knee(1) },
            Rule("talloni mai a terra (cm)", nil, 12...80) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        ], covers: ["bicycle_crunch", "fx_air_bike"], feetMove: true, note: "Guida dell'app: gomito verso il ginocchio opposto, l'altra gamba si estende")
}

private func heelTouch() -> Move {
    func pose(_ t: Float) -> Pose {
        let w = wave(t)
        var p = supine(2, 18, 9); p.lum.z = -13 * w; p.tho.z = -15 * w; settle(&p)
        feetFlat(&p, dist: 27, half: 16)
        let k = solve(p)
        p.arms { s in
            let near = max(0, s * w), sh = k.arm(s).sh, heel = k.leg(s).an + V3(s * 6, -1, -3)
            let rest = V3(s * 29, 9, sh.z + 50)
            let tgt = lerp(rest, heel, smooth01(near))
            let v = normalize(tgt - sh); return .fkOpen(v, v, v) }
        return p
    }
    return Move(id: "heel_touch", title: "Tocca talloni", primary: [.addome], cam: Cam(az: 35, el: 32), rest: 0, frames: 30, loop: true, pose: pose, props: floorProps(-85, 60), rules: [
            Rule("mano al tallone sinistro (cm)", 0, 0...14) { length($0.s.L.grip - ($0.s.lL.an + V3(6, -1, -3))) },
            Rule("mano al tallone destro (cm)", 0.5, 0...14) { length($0.s.R.grip - ($0.s.lR.an + V3(-6, -1, -3))) },
            Rule("spalle leggermente sollevate (cm)", nil, 4...30) { min($0.s.L.sh.y, $0.s.R.sh.y) - 7 },
            Rule("zona lombare a terra (cm di aria)", nil, -1.8...2.8) { lumbarAir($0) },
            Rule("ginocchia piegate", nil, 30...75) { kneeMean($0) },
        ], covers: ["fx_alternate_heel_touchers"], note: "Guida dell'app: inclinazione laterale del busto verso il tallone")
}

private func scissors() -> Move {
    func pose(_ t: Float) -> Pose {
        let w = wave(t)
        var p = supine(1, 3, 7); settle(&p)
        p.legs { s in let a = 24 + 13 * w * s; return .fk(d(a, x: s * 0.02), d(a), d(a + 40)) }
        let k = solve(p)
        p.arms { s in .palm(V3(s * 15, 2.5, k.pelvis.o.z - 8), pole: V3(s, 0.6, 0), hand: V3(-s * 0.3, 0, 1)) }
        return p
    }
    return Move(id: "flutter_kicks", title: "Forbici", primary: [.addome], cam: Cam(az: 82, el: 10), rest: 0, frames: 28, loop: true, pose: pose, props: floorProps(-85, 100), rules: [
            Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
            Rule("talloni mai a terra (cm)", nil, 10...70) { min($0.s.lL.an.y, $0.s.lR.an.y) },
            Rule("zona lombare a terra (cm di aria)", nil, -1.8...2.8) { lumbarAir($0) },
            Rule("gamba sinistra alta", 0, 30...45) { legElev($0, 1) },
            Rule("gamba destra alta a metà ciclo", 0.5, 30...45) { legElev($0, -1) },
        ], covers: [], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func wipers() -> Move {
    func pose(_ t: Float) -> Pose {
        let a = 62 * sin(2 * .pi * t)
        var p = supine(0, 0, 2); p.roll = a * 0.5
        p.lum.y = a * 0.2; p.tho.y = a * 0.3
        settle(&p)
        let v = V3(-sin(rad(a)), cos(rad(a)), 0)
        p.legs { s in .fk(v, v, V3(0, 0, 1)) }
        let k = solve(p)
        p.arms { s in let w = normalize(V3(s, -(k.arm(s).sh.y - 4) / 58, 0)); return .fkOpen(w, w, w) }
        return p
    }
    return Move(id: "windshield_wipers", title: "Tergicristalli", primary: [.addome], cam: Cam(az: 8, el: 30), rest: 0.25, frames: 32, loop: true, pose: pose,
        props: { _, _ in var q = Props(); q.box(V3(0, 0, -10), V3(85, 0.6, 62), round: 0.5); return q },
        rules: [
            Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
            Rule("gambe verso il soffitto al centro", 0, 84...96) { legElev($0) },
            Rule("gambe di lato senza toccare terra (gradi dal suolo)", 0.25, 18...40) { legElev($0) },
            Rule("torace fermo a terra (gradi di rotazione)", nil, 0...14) { angle($0.s.chest.r.columns.2, UP) },
            Rule("braccia aperte (gradi dal busto)", nil, 75...105) { $0.armLift() },
        ], covers: ["windshield_wipers"], feetMove: true, note: "Guida dell'app: sdraiato, braccia aperte, spalle a terra")
}

// MARK: tenute
private func hollow(rock: Bool) -> Move {
    func pose(_ t: Float) -> Pose {
        let b = rock ? 12 * sin(2 * .pi * t) : 0
        var p = supine(3, 19, 10, tilt: b)
        settle(&p)
        let leg: Float = rock ? 17 : 20; legsDir(&p, leg - b, leg - b, toe: leg + 25 - b)
        let v = d(158 + -b)
        p.arms { s in straight(v, s) }
        return p
    }
    var rules: [Rule] = [
        Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
        Rule("braccia distese oltre la testa: gomito", nil, 170...180) { $0.elbow() },
        Rule("curva a barchetta (flessione voluta)", nil, 18...35) { $0.spine },
        Rule("talloni staccati da terra (cm)", nil, 8...60) { anMid($0.s).y },
        Rule("mani staccate da terra (cm)", nil, rock ? 3...90 : 8...80) { $0.gripC.y },
    ]
    if rock {
        func up(_ k: Skel) -> Float { elev(k.chest.pt(V3(0, 10, 0)) - k.pelvis.o) }
        func open(_ k: Skel) -> Float { angle(k.lL.an - k.lL.hip, k.chest.pt(V3(0, 10, 0)) - k.pelvis.o) }
        let still = solve(pose(0))
        rules += [
            Rule("dondolio verso le gambe: il busto si alza (gradi)", 0.25, 10...14) { up($0.s) - up(still) },
            Rule("dondolio verso la testa: il busto si abbassa (gradi)", 0.75, -14 ... -10) { up($0.s) - up(still) },
            Rule("forma rigida: scarto dell'angolo busto-gambe (gradi)", nil, -2...2) { open($0.s) - open(still) },
            Rule("rotola sulla schiena: punto più basso a terra (cm)", nil, -1...0) { clearance($0.b, u0: -75, u1: 30) },
        ]
    } else {
        rules += [Rule("zona lombare a contatto (cm di aria)", nil, -1.8...2.2) { lumbarAir($0) }, Rule("spalle staccate da terra (cm)", nil, 3...30) { scapAir($0) }]
    }
    return Move(id: rock ? "hollow_rock" : "hollow_hold", title: rock ? "Hollow rock" : "Hollow hold", primary: [.addome], cam: Cam(az: 88, el: 5), rest: 0, frames: rock ? 28 : 24, loop: rock, pose: pose, props: floorProps(-110, 100),
        rules: rules, covers: [rock ? "hollow_rock" : "hollow_hold"], feetMove: rock, note: "Guida dell'app: lombare a terra, corpo a barchetta; nel rock la forma resta rigida e rotola")
}

private func archHold() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 14, -8); p.pitch = 90
        p.lum = V3(-10, 0, 0); p.tho = V3(-12, 0, 0); p.neck = V3(-4, 0, 0)
        settle(&p, groups: [G.torso])
        p.legs { s in .fk(d(166, x: s * 0.05), d(166, x: s * 0.02), d(178)) }
        let v = d(16)
        p.arms { s in straight(v + V3(s * 0.1, 0, 0), s) }
        return p
    }
    return Move(id: "arch_hold", title: "Arch hold", primary: [.schiena], secondary: [.glutei], cam: Cam(az: 84, el: 9), frames: 24, pose: pose, props: floorProps(-115, 105),
        rules: [
            Rule("petto staccato da terra (cm)", nil, 4...25) { air($0, $0.s.chest.pt(V3(0, 16, 6)), 3) },
            Rule("piedi staccati da terra (cm)", nil, 12...40) { anMid($0.s).y },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("estensione della schiena (voluta)", nil, -30 ... -15) { $0.spine },
            Rule("collo in linea (gradi)", nil, 0...10) { $0.headTilt },
            Rule("braccia distese avanti e sollevate (cm delle mani)", nil, 18...60) { $0.gripC.y },
        ], covers: [], note: "Tecnica comune, fonte non letta")
}

/// Corpo in linea, prono: caviglie ferme, spalle all'altezza voluta.
private func proneLine(_ p: inout Pose, shoulderY: Float, ankleZ: Float = -70, half: Float = 8, toe: V3 = V3(0, -1, 0.35)) {
    let ay = ankleHeight(toe: toe, shank: V3(0, -0.15, -1))
    var lo: Float = -5, hi: Float = 45
    for _ in 0..<18 {
        let a = (lo + hi) / 2, u = V3(0, sin(rad(a)), cos(rad(a)))
        p.pitch = 90 - a; let w = half - Dim.hipX; p.root = V3(0, ay, ankleZ) + u * (85 * 85 - w * w).squareRoot()
        if solve(p).L.sh.y > shoulderY { hi = a } else { lo = a }
    }
    p.legs { s in .ik(V3(s * half, ay, ankleZ), pole: V3(0, -1, 0), toe: toe) }
}
private func forearmsDown(_ p: inout Pose) {
    p.arms { s in .fk(V3(0, -1, 0), V3(-s * 0.06, 0, 1)) }
}
private func handsDown(_ p: inout Pose, x: Float = 18.5, z: Float? = nil) {
    let k = solve(p)
    p.arms { s in .palm(V3(s * x, 3, z ?? k.arm(s).sh.z), pole: V3(s * 0.2, 0, -1), hand: V3(0, 0, 1)) }
}
private let elbowY: Float = 5
private let highSh: Float = 3 + Dim.ua + Dim.fa - 0.06

private func plank() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(1, 0, 0); p.neck = V3(-4, 0, 0)
        proneLine(&p, shoulderY: elbowY + Dim.ua); forearmsDown(&p); return p
    }
    return Move(id: "plank", title: "Plank", primary: [.addome], secondary: [.spalle, .glutei], cam: Cam(az: 78, el: 10), frames: 24, pose: pose, props: floorProps(-90, 80),
        rules: [
            Rule("gomiti sotto le spalle (cm avanti/indietro)", nil, -2...2) { $0.s.L.el.z - $0.s.L.sh.z },
            Rule("corpo in linea spalla-anca-caviglia", nil, 172...180) { line($0) },
            Rule("avambracci a terra (cm del gomito)", nil, 3...7) { $0.s.L.el.y },
            Rule("schiena neutra", nil, -6...6) { $0.spine },
            Rule("collo in linea (gradi)", nil, 0...10) { $0.headTilt },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("punte a terra (cm sotto la suola)", nil, -0.5...1) { $0.s.lL.foot.pt(V3(0, 17, -Dim.ankleY)).y },
        ], covers: ["plank"], note: "Guida dell'app: gomiti sotto le spalle, corpo in linea")
}

private func sidePlank(dip: Bool) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let sag: Float = dip ? sin(.pi * t) : 0
        func place(_ a: Float) {
            p.roll = -(90 - a)
            p.root = V3(cos(rad(a)) * 20, 5.5 + 85 * sin(rad(a)) + 4.5 * cos(rad(a)), 0)
        }
        var lo: Float = 0, hi: Float = 45
        for _ in 0..<18 { let a = (lo + hi) / 2; place(a); if solve(p).L.sh.y > elbowY + Dim.ua { hi = a } else { lo = a } }
        let a = lo; place(a)
        let u = V3(cos(rad(a)), sin(rad(a)), 0), n = V3(sin(rad(a)), -cos(rad(a)), 0), anc = p.root - u * 85
        let an: [Float: V3] = [1: anc + n * 4.5, -1: anc - n * 4.5]
        var elbow: V3? = nil
        if dip {   // l'anca ruota attorno ai piedi e il busto si piega di lato: gambe tese, gomito fermo
            let sh = solve(p).L.sh; elbow = sh - V3(0, Dim.ua, 0)
            let a2 = a - 8 * sag
            p.root = anc + V3(cos(rad(a2)), sin(rad(a2)), 0) * 84.6; p.roll = -(90 - a2)
            var l: Float = -30, h: Float = 30
            for _ in 0..<18 { let m = (l + h) / 2; p.lum.z = m; p.tho.z = m; if solve(p).L.sh.y > sh.y { h = m } else { l = m } }
        }
        p.legs { s in .ik(an[s]!, pole: V3(0, 0, 1), toe: V3(0.12, 0.05, 1)) }
        let k = solve(p)
        p.armL = .fk(elbow.map { normalize($0 - k.L.sh) } ?? V3(0, -1, 0), V3(0, 0, 1))
        p.armR = .grip(k.pelvis.pt(V3(-17, 7, 0)), pole: k.chest.dir(V3(-1, 0.3, -0.5)))
        p.neck = V3(0, 0, 0)
        return p
    }
    var r: [Rule] = [
        // nella discesa, coi piedi e il gomito fermi, la spalla arretra di qualche centimetro: limite allargato solo lì
        Rule("gomito sotto la spalla (cm lungo il corpo)", nil, dip ? -6...3 : -3...3) { $0.s.L.el.x - $0.s.L.sh.x },
        Rule("avambraccio a terra (cm del gomito)", nil, 3...7.5) { $0.s.L.el.y },
        Rule("petto rivolto in avanti, senza ruotare (gradi)", nil, 0...8) { angle($0.s.chest.r.columns.2, V3(0, 0, 1)) },
        Rule("ginocchia tese", nil, 170...180) { kneeMean($0) },
        Rule("piedi uniti, sovrapposti (cm)", nil, 6...12) { length($0.s.lL.an - $0.s.lR.an) },
    ]
    if dip {
        r += [Rule("corpo in linea in alto", 0, 170...180) { line($0) }, Rule("anca scesa senza toccare terra (cm)", 0.5, 8...30) { $0.s.lL.hip.y }]
    } else {
        r += [Rule("corpo in linea spalla-anca-caviglia", nil, 170...180) { line($0) }, Rule("anca sollevata da terra (cm)", nil, 15...45) { $0.s.lL.hip.y }]
    }
    return Move(id: dip ? "side_plank_hip_dip" : "side_plank", title: dip ? "Plank laterale con discesa dell'anca" : "Plank laterale", primary: [.addome], secondary: [.spalle, .glutei], cam: Cam(az: 14, el: 12), rest: dip ? 0.5 : 0, frames: 24, pose: pose,
        props: { _, _ in var q = Props(); q.box(V3(-10, 0, 8), V3(90, 0.6, 30), round: 0.5); return q },
        rules: r, covers: [dip ? "side_plank_hip_dip" : "side_plank"], note: "Guida dell'app: gomito sotto la spalla, corpo in linea")
}

private func reversePlank() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.neck = V3(4, 0, 0); p.protract = -1
        let toe = V3(0, 0.45, 0.9), ay = ankleHeight(toe: toe, shank: V3(0, -0.3, 1))
        var lo: Float = 0, hi: Float = 55
        for _ in 0..<18 {
            let a = (lo + hi) / 2, u = V3(0, sin(rad(a)), -cos(rad(a)))
            p.pitch = -(90 - a); p.root = V3(0, ay, 60) + u * 85
            if solve(p).L.sh.y > highSh { hi = a } else { lo = a }
        }
        p.legs { s in .ik(V3(s * 8, ay, 60), pole: V3(0, 1, 0), toe: toe) }
        let k = solve(p)
        p.arms { s in .palm(V3(s * 18.5, 3, k.arm(s).sh.z), pole: V3(s * 0.2, 0, -1), hand: V3(s * 0.15, 0, 1)) }
        return p
    }
    return Move(id: "reverse_plank", title: "Plank inverso", primary: [.glutei], secondary: [.femorali, .addome, .tricipiti], cam: Cam(az: 80, el: 10), frames: 24, pose: pose, props: floorProps(-90, 80),
        rules: [
            Rule("mani sotto le spalle (cm)", nil, -4...4) { $0.s.L.grip.z - $0.s.L.sh.z - 7 },
            Rule("corpo in linea spalla-anca-caviglia", nil, 170...180) { line($0) },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("collo in linea (gradi)", nil, 0...10) { $0.headTilt },
            Rule("bacino sollevato (cm)", nil, 20...60) { $0.s.pelvis.o.y },
        ], covers: ["reverse_plank"], note: "Guida dell'app: mani dietro, bacino su, corpo in linea")
}

private func bearPlank() -> Move {
    let kneeY: Float = 13
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(1, 0, 0); p.neck = V3(-12, 0, 0)
        p.root = V3(0, kneeY + Dim.th, 0)
        var lo: Float = 60, hi: Float = 130
        for _ in 0..<18 { p.pitch = (lo + hi) / 2; if solve(p).L.sh.y > highSh { lo = p.pitch } else { hi = p.pitch } }
        let toe = V3(0, -0.65, 0.76), ay = ankleHeight(toe: toe, shank: V3(0, 0.2, -1))
        let back = max(0, Dim.sh * Dim.sh - (ay - kneeY) * (ay - kneeY)).squareRoot()
        p.legs { s in .fk(V3(0, -1, 0), V3(0, ay - kneeY, -back), toe) }
        handsDown(&p)
        return p
    }
    return Move(id: "bear_plank", title: "Bear plank", primary: [.addome], secondary: [.spalle, .quadricipiti], cam: Cam(az: 80, el: 6), frames: 24, pose: pose, props: floorProps(-75, 70),
        rules: [
            Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("ginocchia sotto le anche (cm)", nil, -3...3) { $0.s.lL.kn.z - $0.s.lL.hip.z },
            Rule("ginocchia sollevate di pochi centimetri (cm d'aria)", nil, 2...9) { $0.s.lL.kn.y - 5.3 },
            Rule("schiena piatta", nil, -6...6) { $0.spine },
            Rule("busto orizzontale: dalla verticale", nil, 80...98) { $0.trunk },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("ginocchio ad angolo retto", nil, 80...105) { $0.knee() },
        ], covers: ["bear_plank"], note: "Guida dell'app")
}

private func mountain() -> Move {
    // bacino fermo, pochi centimetri sopra la linea del plank; le due gambe si danno il cambio sfalsate
    var start = Pose(); start.lum = V3(2, 0, 0); start.neck = V3(-10, 0, 0)
    proneLine(&start, shoulderY: highSh)
    let k0 = solve(start), ay = k0.lL.an.y, plankAnkle = k0.lL.an
    start.pitch += 6; start.root += k0.L.sh - solve(start).L.sh
    handsDown(&start)
    let base = start, k1 = solve(base)
    let backAngle = -acos(max(-1, min(1, (k1.lL.hip.y - ay) / (Dim.th + Dim.sh)))) * 180 / .pi
    func pose(_ t: Float) -> Pose {
        var p = base
        let u = (1 - wave(t)) / 2
        func leg(_ e: Float, _ s: Float) -> Leg {
            let th = lerp(backAngle, 50, e), out = 0.62 * sin(.pi * e)
            let thigh = normalize(V3(s * out, -cos(rad(th)), sin(rad(th))))
            let straight = V3(0, -cos(rad(th)), sin(rad(th)))
            var shin = slerpDir(straight, V3(0, -0.07, -1), smooth01(e * 2.2))
            let kneeY = k1.leg(s).hip.y + thigh.y * Dim.th, minY = (ay + 1 - kneeY) / Dim.sh
            if shin.y < minY { let y = min(0.6, minY); shin = V3(shin.x, y, -(1 - y * y).squareRoot()) }
            let ankleY = kneeY + shin.y * Dim.sh, q = smooth01(e * 3)
            let toeY = max(lerp(-1, -0.35, q), -(ankleY - 5) / 18)
            let toe = e < 0.02 ? V3(0, -1, 0.35) : V3(0, toeY, -max(0, 1 - toeY * toeY).squareRoot())
            return .fk(thigh, shin, toe)
        }
        p.legL = leg(smooth01((u - 0.3) / 0.7), 1); p.legR = leg(1 - smooth01(u / 0.7), -1)
        return p
    }
    /// scarto del bacino dalla linea spalla - caviglia del plank (+ = più alto)
    func off(_ o: O) -> Float { let a = shMid(o.s), h = hipMid(o.s); return h.y - (a.y + (plankAnkle.y - a.y) * (h.z - a.z) / (plankAnkle.z - a.z)) }
    return Move(id: "mountain_climber", title: "Mountain climber", primary: [.addome], secondary: [.quadricipiti, .spalle], cam: Cam(az: 78, el: 6), rest: 0, frames: 26, loop: true, pose: pose, props: floorProps(-90, 75),
        rules: [
            Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("bacino sulla linea del plank (cm)", nil, -6...6) { off($0) },
            Rule("gamba dietro tesa", 0, 170...180) { $0.knee(1) },
            Rule("coscia avanti dalla verticale (gradi)", 0, 45...55) { o in let v = o.s.lR.kn - o.s.lR.hip; return atan2(v.z, -v.y) * 180 / .pi },
            Rule("ginocchio avanti piegato", 0, 38...95) { $0.knee(-1) },
            Rule("mai entrambe le ginocchia sotto il bacino: la più lontana (cm)", nil, 25...80) { o in max(abs(o.s.lL.kn.z - o.s.lL.hip.z), abs(o.s.lR.kn.z - o.s.lR.hip.z)) },
            Rule("ginocchia mai a terra (cm)", nil, 9...60) { min($0.s.lL.kn.y, $0.s.lR.kn.y) },
            Rule("piede avanti sollevato (cm della caviglia)", 0, 8...30) { $0.s.lR.an.y },
        ], covers: ["fx_mountain_climbers"], feetMove: true, note: "Guida dell'app: spalle sopra le mani, bacino basso. Col bacino basso il ginocchio avanti si chiude oltre i 90 gradi: a 90 il piede finirebbe sotto il suolo")
}

private func plankJack() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(1, 0, 0); p.neck = V3(-8, 0, 0)
        let u = (1 - wave(t)) / 2
        proneLine(&p, shoulderY: highSh, half: lerp(6, 34, u))
        handsDown(&p)
        return p
    }
    return Move(id: "plank_jack", title: "Plank jack", primary: [.addome], secondary: [.glutei, .spalle], cam: Cam(az: 128, el: 28), rest: 0.5, frames: 24, loop: true, pose: pose, props: floorProps(-90, 75),
        rules: [
            Rule("piedi uniti (cm fra le caviglie)", 0, 8...16) { abs($0.s.lL.an.x - $0.s.lR.an.x) },
            Rule("piedi più larghi delle spalle (volte)", 0.5, 1.4...2) { abs($0.s.lL.an.x - $0.s.lR.an.x) / Dim.biacromial },
            Rule("bacino fermo e basso: corpo in linea", nil, 164...180) { line($0) },
            Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
        ], covers: ["plank_jack"], feetMove: true, note: "Guida dell'app")
}

private func lSit() -> Move {
    let barY: Float = 17, x: Float = 25
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(3, 0, 0); p.tho = V3(3, 0, 0); p.shrug = -2.5; p.neck = V3(-4, 0, 0)
        p.root = V3(0, 36, 0)
        for _ in 0..<10 {
            let k = solve(p), sh = k.L.sh, reach = Dim.ua + Dim.fa + Dim.grip - 0.08
            let dx = x - sh.x
            p.root.y += barY + (reach * reach - dx * dx - sh.z * sh.z).squareRoot() - sh.y
        }
        legsDir(&p, 1, 1, toe: 20)
        p.arms { s in .grip(V3(s * x, barY, 0), pole: V3(s * 0.3, 0, -1)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "l_sit", title: "L-sit", primary: [.addome], secondary: [.tricipiti, .quadricipiti, .spalle], cam: Cam(az: 76, el: 14), frames: 24, pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -40, z1: 95)
            for s: Float in [-1, 1] { q.cap(V3(s * x, barY, -18), V3(s * x, barY, 18), 1.8)
                for z: Float in [-15, 15] { q.cap(V3(s * x, barY, z), V3(s * x, 1.5, z), 1.5) } }
            return q },
        rules: [
            Rule("gambe parallele al pavimento", nil, -5...6) { legElev($0) },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("busto eretto: dalla verticale", nil, 0...12) { $0.trunk },
            Rule("spalle basse (cm sotto il neutro)", nil, -4 ... -1) { o in o.onChest(o.s.L.sh).y - 20.5 - 1.2 },
            Rule("bacino sollevato da terra (cm d'aria)", nil, 8...50) { clearance($0.b, u0: -14, u1: 8, groups: [G.torso]) },
        ], covers: ["l_sit"], note: "Guida dell'app: parallelette, gambe tese parallele al pavimento")
}

// MARK: appesi e parallele
private enum Hang { case knees, legs, toes }
private func hanging(_ kind: Hang) -> Move {
    let barY: Float = 225, x: Float = 24, reach: Float = Dim.ua + Dim.fa + Dim.grip - 0.08
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let tilt: Float = kind == .toes ? 64 : kind == .legs ? 20 : 16
        p.pitch = -tilt * t; p.lum = V3((kind == .toes ? 22 : 16) * t, 0, 0); p.tho = V3((kind == .toes ? 10 : 8) * t, 0, 0); p.neck = V3((kind == .toes ? 0 : 6) * t, 0, 0)
        switch kind {
        case .knees: legsDir(&p, lerp(-90, 40, t), lerp(-90, -78, t), toe: lerp(-55, -45, t))
        case .legs: let a = lerp(-90, 8, t); legsDir(&p, a, a, toe: a + 30)
        case .toes: let a = lerp(-90, 95, smooth01(t)); legsDir(&p, a, a, toe: a - lerp(-35, 10, t))
        }
        p.root = V3(0, 100, 0)
        for _ in 0..<40 {
            p.arms { s in .grip(V3(s * x, barY, 0), pole: V3(s, 0, 0.4)) }; p.grips { _ in V3(1, 0, 0) }
            let k = solve(p), sh = k.L.sh
            let u = normalize(sh - V3(x, barY, 0))
            let want = V3(x, barY, 0) + u * (kind == .toes ? reach - 0.12 : reach)
            p.root += (want - sh) * 0.8
            let o = O(s: solve(p), b: Build(), p: Props(), t: 0)
            p.root.z += (0 - o.com(0, o.gripC).z) * 0.55        // il baricentro resta sotto la sbarra: nessuno slancio
        }
        return p
    }
    let spec: (String, String, [String]) = kind == .knees ? ("hanging_knee_raise", "Ginocchia al petto alla sbarra", ["hanging_knee_raise"])
        : kind == .legs ? ("hanging_leg_raise", "Sollevamento gambe alla sbarra", ["fx_hanging_leg_raise"]) : ("toes_to_bar", "Toes to bar", ["toes_to_bar"])
    var r: [Rule] = [
        Rule("braccia tese", nil, 168...180) { $0.elbow() },
        Rule("in partenza corpo verticale e gambe pendenti", 0, -92 ... -84) { legElev($0) },
        Rule("baricentro sotto la sbarra, senza slancio (cm)", nil, -3...3) { $0.com(0, $0.gripC).z },
        Rule("presa / larghezza spalle", nil, 1.1...1.5) { $0.gripWidth },
        Rule("bacino in retroversione in cima (colonna arrotondata)", 1, kind == .toes ? 22...45 : 14...35) { $0.spine },
    ]
    switch kind {
    case .knees: r += [Rule("ginocchia sopra le anche in cima (gradi della coscia)", 1, 25...60) { $0.thigh() }, Rule("ginocchia piegate in cima", 1, 55...100) { kneeMean($0) }]
    case .legs: r += [Rule("gambe almeno all'altezza del bacino (gradi)", 1, 0...25) { legElev($0) }, Rule("ginocchia tese", nil, 170...180) { kneeMean($0) }]
    case .toes: r += [Rule("piedi alla sbarra (cm)", 1, 0...9) { let q = $0.s.lL.foot.pt(V3(0, 10, -2)); return length(V3(0, q.y - barY, q.z)) }, Rule("ginocchia tese", nil, 170...180) { kneeMean($0) }]
    }
    return Move(id: spec.0, title: spec.1, primary: [.addome], secondary: [.schiena], cam: Cam(az: 55, el: 7), rest: 1, frames: 30, pose: pose,
        props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 72); return q },
        rules: r, covers: spec.2, feetMove: true, note: "Guida dell'app: braccia tese, senza dondolare")
}

private func parallelKnees() -> Move {
    let barY: Float = 108, x: Float = 27, reach: Float = Dim.ua + Dim.fa + Dim.grip - 0.08
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.shrug = -2.5
        p.pitch = lerp(3, -12, t); p.lum = V3(17 * t, 0, 0); p.tho = V3(8 * t, 0, 0); p.neck = V3(4 * t, 0, 0)
        legsDir(&p, lerp(-90, 38, t), lerp(-94, -80, t), toe: lerp(-55, -45, t))
        p.root = V3(0, 90, 0)
        for _ in 0..<16 {
            let sh = solve(p).L.sh, dx = x - sh.x
            p.root.y += barY + (reach * reach - dx * dx).squareRoot() - sh.y
            p.root.z += (0 - solve(p).L.sh.z) * 0.9
        }
        p.arms { s in .grip(V3(s * x, barY, 0), pole: V3(s * 0.3, 0, -1)) }; p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "parallel_bar_knee_raise", title: "Ginocchia al petto alle parallele", primary: [.addome], secondary: [.tricipiti], cam: Cam(az: 60, el: 10), rest: 1, pose: pose,
        props: { _, _ in var q = Props()
            for s: Float in [-1, 1] { q.cap(V3(s * x, barY, -24), V3(s * x, barY, 28), 2)
                q.box(V3(s * x, barY / 2, -22), V3(2.4, barY / 2 - 1, 2.4), round: 0.6); q.box(V3(s * x, 2, 0), V3(3, 2, 34), round: 0.8) }
            return q },
        rules: [
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("spalle sopra le mani (cm)", nil, -2...2) { $0.s.L.sh.z - $0.s.L.grip.z },
            Rule("gambe pendenti in partenza (gradi)", 0, -96 ... -84) { legElev($0) },
            Rule("ginocchia verso il petto (gradi della coscia)", 1, 25...60) { $0.thigh() },
            Rule("colonna arrotondata in cima (voluta)", 1, 14...35) { $0.spine },
            Rule("piedi mai a terra (cm)", nil, 10...120) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        ], covers: ["fx_knee_hip_raise_on_parallel_bars"], feetMove: true, note: "Guida dell'app")
}

// MARK: rotazioni da seduto
private enum Weight { case hands, disc, kettlebell }
private func russian(_ w: Weight) -> Move {
    func pose(_ t: Float) -> Pose {
        let u = lerp(1, -1, t)
        var p = Pose(); p.root = V3(0, 14, -10); p.pitch = -36
        p.lum = V3(6, 14 * u, 0); p.tho = V3(4, 30 * u, 0); p.neck = V3(10, 0, 0)
        for _ in 0..<2 { let (_, b) = body(p); p.root.y -= clearance(b, u0: p.root.z - 18, u1: p.root.z + 6, groups: [G.torso]) + 0.5 }
        feetFlat(&p, dist: 50, half: 11)
        let k = solve(p)
        let c: V3 = w == .kettlebell ? V3(u * 6, 14, 38.8) : V3(u * 13, w == .disc ? 0 : -3, w == .disc ? 33 : 32)
        let half: Float = w == .disc ? 13 : w == .kettlebell ? 4 : 3.5
        p.arms { s in .grip(k.chest.pt(c + V3(s * half, 0, 0)), pole: k.chest.dir(V3(s * 0.8, -0.7, 0.1))) }
        p.grips { _ in w == .kettlebell ? k.chest.dir(V3(1, 0, 0)) : k.chest.dir(V3(0, 1, 0)) }
        return p
    }
    let spec: (String, String, [String]) = w == .hands ? ("russian_twist", "Russian twist", ["fx_russian_twist"])
        : w == .disc ? ("russian_twist_plate", "Russian twist con disco", ["fx_plate_twist"]) : ("russian_twist_kb", "Russian twist con kettlebell", ["russian_twist_kb"])
    return Move(id: spec.0, title: spec.1, primary: [.addome], cam: Cam(az: 34, el: 32), rest: 0, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -55, z1: 60); let c = mid(k.L.grip, k.R.grip)
            if w == .disc { q.disc(c, axis: k.chest.r.columns.2, r: 13, thick: 2.2) }
            if w == .kettlebell { q.kettlebell(c, down: V3(0, -1, 0.15), axis: k.chest.r.columns.0, r: 7) }
            return q },
        rules: [
            Rule("busto inclinato indietro (gradi dalla verticale)", nil, 24...42) { angle($0.s.lumbar.r.columns.1, UP) },
            Rule("rotazione del torace da un lato", 0, 35...52) { twist($0) },
            Rule("rotazione del torace dall'altro", 1, -52 ... -35) { twist($0) },
            Rule("bacino fermo (gradi di rotazione)", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
            Rule("schiena non ingobbita", nil, -4...14) { $0.spine },
            Rule("ginocchia piegate", nil, 55...100) { kneeMean($0) },
            Rule("mani accanto al fianco, di lato (cm)", 0, 18...45) { $0.gripC.x },
        ], covers: spec.2, note: "Guida dell'app: piedi a terra, busto indietro, ruota il torace")
}

// MARK: in piedi
private func sideBend() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 10, out: 9)
        p.lum = V3(0, 0, -15 * t); p.tho = V3(0, 0, -14 * t)
        for _ in 0..<10 {
            let k = solve(p)
            p.armL = .fk(V3(0.14, -1, 0.02), V3(0.04, -1, 0.04))
            p.armR = .palm(k.pelvis.pt(V3(-19, 12, -2)), pole: V3(-1, 0, -0.3), hand: V3(0.6, -0.5, 0.3))
            let o = O(s: solve(p), b: Build(), p: Props(), t: 0)
            p.root.x += (0 - o.com(12, o.s.L.grip).x) * 0.8
        }
        p.balance(12, over: 4.5, at: { $0.L.grip })
        p.gripAxisL = V3(0, 0, 1)
        return p
    }
    return Move(id: "side_bend_dumbbell", title: "Flessioni laterali con manubrio", primary: [.addome], cam: Cam(az: 6, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0, half: 12); return q },
        rules: [
            Rule("busto inclinato di lato in fondo (gradi)", 1, 22...35) { angle($0.s.chest.r.columns.1, UP) },
            Rule("busto eretto in partenza", 0, 0...3) { angle($0.s.chest.r.columns.1, UP) },
            Rule("nessuna flessione in avanti", nil, -4...4) { elev($0.s.chest.r.columns.1) - elev(V3($0.s.chest.r.columns.1.x, $0.s.chest.r.columns.1.y, 0)) },
            Rule("nessuna rotazione", nil, 0...4) { abs(twist($0)) },
            Rule("braccio teso col manubrio", nil, 165...180) { $0.elbow() },
            Rule("ginocchia quasi tese", nil, 165...180) { kneeMean($0) },
        ], covers: ["fx_dumbbell_side_bend"], load: 12, loadAt: { $0.L.grip }, note: "Guida dell'app: verso il manubrio, senza ruotare né piegarsi avanti")
}

private enum Resist { case cable, band }
private func anchor(_ q: inout Props, _ r: Resist, at a: V3, to h: V3) {
    if r == .cable { q.pulley(a, column: V3(a.x + 6, 0, a.z), height: max(a.y + 14, 60)); q.cable(a, h) }
    else { q.box(V3(a.x + 4, max(a.y + 8, 40) / 2, a.z), V3(2.6, max(a.y + 8, 40) / 2, 2.6), round: 0.8); q.box(V3(a.x + 4, 2, a.z), V3(14, 2, 14), round: 0.8); q.cap(a, h, 0.75) }
}

private func pallof(_ r: Resist) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 20, out: 9, soft: 3.5)
        p.neck = V3(0, 0, 0)
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 3.5, 8, lerp(18, 57.6, t))), pole: k.chest.dir(V3(s, -0.9, -0.2))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    let h = solve(pose(0.5))
    let hy = mid(h.L.grip, h.R.grip).y, hz = mid(h.L.grip, h.R.grip).z
    return Move(id: r == .cable ? "pallof_press" : "pallof_press_band", title: r == .cable ? "Pallof press" : "Pallof press con elastico", primary: [.addome], cam: Cam(az: 56, el: 24), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); let c = mid(k.L.grip, k.R.grip)
            q.mat(z0: -26, z1: 40)
            q.cap(c - V3(0, 6, 0), c + V3(0, 6, 0), 1.5); anchor(&q, r, at: V3(135, hy, hz), to: c); return q },
        rules: [
            Rule("busto fermo: nessuna rotazione (gradi)", nil, 0...2) { abs(twist($0)) },
            Rule("maniglia al centro del petto (cm di lato)", nil, -2...2) { $0.gripC.x },
            Rule("mani al petto in partenza (cm davanti)", 0, 14...22) { $0.onChest($0.gripC).z },
            Rule("braccia distese in avanti", 1, 165...180) { $0.elbow() },
            Rule("cavo perpendicolare alla spinta (gradi)", nil, 76...104) { let v = V3(135, hy, hz) - $0.gripC; return angle(v, V3(0, 0, 1)) },
            Rule("ginocchia morbide", nil, 150...175) { kneeMean($0) },
            Rule("piedi larghi quanto le spalle (volte)", nil, 0.9...1.2) { abs($0.s.lL.an.x - $0.s.lR.an.x) / Dim.biacromial },
        ], covers: [r == .cable ? "pallof_press" : "band_pallof"], load: nil, note: "Guida dell'app: di lato al cavo, spinta in avanti, busto fermo")
}

private func chop(down: Bool, _ r: Resist) -> Move {
    // ancoraggio a sinistra della persona (+X); alto->basso o basso->alto
    let a = V3(100, down ? 205 : 16, 34)
    func pose(_ t: Float) -> Pose {
        let u = down ? t : 1 - t          // u = 0 mani in alto, 1 = mani in basso
        var p = Pose(); p.stand(half: 24, out: 14, soft: 5)
        let low = down ? u : u
        let side: Float = down ? lerp(1, -1, t) : lerp(1, -1, t)      // si parte sempre verso il cavo (+X)
        p.lum = V3(12 * low, 13 * side, 0); p.tho = V3(8 * low, 24 * side, 0); p.neck = V3(6 * low, 0, 0); p.pitch = 10 * low
        p.root.y -= 4 * low
        let k = solve(p)
        let hi = down ? V3(6, 50, 48) : V3(-6, 50, 48), lo = down ? V3(-5, -10, 46) : V3(3, -9, 46)
        let sm = V3(0, 20.5, -1)          // arco attorno alle spalle: le braccia restano semi tese
        let c = sm + slerpDir(hi - sm, lo - sm, u) * (down ? 58.1 : 58.65)
        p.arms { s in .grip(k.chest.pt(c + V3(s * 3.2, s * 1.5, 0)), pole: k.chest.dir(V3(s, -0.6, -0.1))) }
        p.grips { _ in k.chest.dir(V3(0, 1, 0.3)) }
        return p
    }
    let id = down ? (r == .cable ? "wood_chop_high_low" : "wood_chop_band") : "wood_chop_low_high"
    let title = down ? (r == .cable ? "Wood chop alto-basso ai cavi" : "Wood chop con elastico") : "Wood chop basso-alto ai cavi"
    let covers = down ? [r == .cable ? "fx_standing_cable_wood_chop" : "band_woodchop"] : ["cable_woodchop_low", "fx_standing_cable_lift"]
    return Move(id: id, title: title, primary: [.addome], secondary: [.spalle], cam: Cam(az: -6, el: 12), rest: 0.5, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); let c = mid(k.L.grip, k.R.grip)
            q.cap(c - V3(0, 5, 0), c + V3(0, 5, 0), 1.5); anchor(&q, r, at: a, to: c); return q },
        rules: [
            Rule("si parte col torace verso il cavo (gradi)", 0, 30...50) { twist($0) },
            Rule("si finisce ruotati dall'altra parte", 1, -50 ... -30) { twist($0) },
            Rule("anche stabili (gradi di rotazione del bacino)", nil, 0...4) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
            Rule("braccia semi tese", nil, 135...180) { min($0.elbow(1), $0.elbow(-1)) },
            Rule("mani sopra la spalla (cm sopra la spalla)", down ? 0 : 1, 5...35) { $0.gripC.y - shMid($0.s).y },
            Rule("mani all'altezza del fianco o più giù (cm sopra le anche)", down ? 1 : 0, -20...18) { $0.gripC.y - hipMid($0.s).y },
            Rule("schiena non ingobbita", nil, -6...24) { $0.spine },
        ], covers: covers, note: "Guida dell'app: diagonale a due mani, braccia semi tese")
}

private func windmill() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.legL = .track(V3(32, Dim.ankleY, 0), toe: V3(0.9, 0, 0.45)); p.legR = .track(V3(-28, Dim.ankleY, 0), toe: V3(-0.1, 0, 1))
        p.root = V3(lerp(0, -10, t), lerp(89.4, 88.1, t), lerp(0, -5, t))
        p.pitch = 14 * t; p.roll = -28 * t
        p.lum = V3(8 * t, -8 * t, -26 * t); p.tho = V3(0, -14 * t, -23 * t)
        p.neck = V3(-6 * t, -55, 0)
        let k = solve(p)
        p.armR = .fk(V3(0, 1, 0), V3(0, 1, 0))
        let free = V3(32, lerp(62, 20, t), lerp(10, 9, t))
        let v = normalize(free - k.L.sh)
        p.armL = .fkOpen(v, v, v)
        p.gripAxisR = V3(0, 0, 1)
        return p
    }
    func bell(_ k: Skel) -> V3 { k.R.grip + V3(-8.5, -8, 0) }
    return Move(id: "kettlebell_windmill", title: "Windmill con kettlebell", primary: [.addome], secondary: [.spalle, .glutei], cam: Cam(az: 8, el: 8), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); let l = q.label(); q.plateLabels.insert(l); q.ball(bell(k), 8.5, label: l); q.cap(k.R.grip + V3(0, 0, -4.5), k.R.grip + V3(0, 0, 4.5), 1.5); q.cap(k.R.grip, bell(k), 1.4); return q },
        rules: [
            Rule("braccio col peso verticale (gradi)", nil, 0...4) { angle($0.s.R.grip - $0.s.R.sh, UP) },
            Rule("braccio col peso teso", nil, 172...180) { $0.elbow(-1) },
            Rule("sguardo verso il peso (gradi fra naso e kettlebell)", 1, 0...55) { angle($0.s.head.r.columns.2, $0.s.R.grip - $0.s.head.pt(V3(0, 13, 0))) },
            Rule("anca spinta verso il lato del peso (cm)", 1, -20 ... -8) { $0.s.pelvis.o.x },
            Rule("busto piegato di lato in fondo (gradi dalla verticale)", 1, 60...90) { $0.trunk },
            Rule("mano libera lungo la gamba, sotto il ginocchio (cm)", 1, 4...40) { $0.s.lL.kn.y - $0.s.L.grip.y },
            Rule("gambe quasi tese", nil, 158...180) { kneeMean($0) },
            Rule("piede opposto aperto (gradi)", 0, 45...95) { let y = $0.s.lL.foot.r.columns.1; return atan2(y.x, y.z) * 180 / .pi },
        ], covers: ["fx_kettlebell_windmill"], load: 16, loadAt: bell, note: "Guida dell'app: peso verticale, anca verso il peso, mano libera lungo la gamba")
}

// MARK: cavi e macchine
private enum CableCrunch { case kneeling, standing }
private func ropeCrunch(_ kind: CableCrunch) -> Move {
    let kneel = kind == .kneeling
    let pulley = V3(0, 212, kneel ? 74 : 86)
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.pitch = lerp(kneel ? 12 : 8, kneel ? 46 : 42, t); p.lum = V3(lerp(2, 30, t), 0, 0); p.tho = V3(lerp(0, 24, t), 0, 0); p.neck = V3(lerp(2, 8, t), 0, 0)
        if kneel {
            let kn = V3(0, 6, 8), th = d(-80)
            p.root = kn - th * Dim.th
            p.legs { s in .fk(th + V3(s * 0.02, 0, 0), d(176), V3(0, -0.3, -1)) }
        } else {
            p.stand(half: 16, out: 10, soft: 4); p.root.z = -8
            p.pitch = lerp(8, 42, t)
        }
        let k = solve(p)
        p.arms { s in .grip(k.head.pt(V3(s * 11.5, 10, 4)), pole: k.chest.dir(V3(s * 0.45, -1, 0.5))) }
        p.grips { _ in k.head.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: kneel ? "cable_crunch" : "standing_cable_crunch", title: kneel ? "Crunch ai cavi in ginocchio" : "Crunch in piedi ai cavi", primary: [.addome], cam: Cam(az: 80, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            let knot = k.head.pt(V3(0, 18, 19))
            q.pulley(pulley, column: V3(0, 0, pulley.z + 14), height: 222)
            q.cable(pulley, knot)
            for s: Float in [-1, 1] { q.cap(knot, k.arm(s).grip + k.head.dir(V3(0, 4, 0)), 1.0) ; q.cap(k.arm(s).grip + k.head.dir(V3(0, 4, 0)), k.arm(s).grip - k.head.dir(V3(0, 7, 0)), 1.3) }
            if kneel { q.mat(z0: -55, z1: 30) }
            return q },
        rules: [
            Rule("bacino fermo (cm di spostamento)", nil, 0...1.5) { length($0.s.pelvis.o - solve(pose(0)).pelvis.o) },
            Rule("flessione della colonna in fondo (voluta)", 1, 40...62) { $0.spine },
            Rule("colonna quasi neutra in partenza", 0, -6...8) { $0.spine },
            Rule("mani ferme ai lati della testa (cm)", nil, 0...8) { length($0.s.L.grip - $0.s.head.pt(V3(8, 12, 3))) },
            Rule("gomiti verso le cosce in fondo (cm guadagnati)", 1, 18...80) { let a = solve(pose(0)); return length(a.L.el - a.lL.kn) - length($0.s.L.el - $0.s.lL.kn) },
            kneel ? Rule("coscia quasi verticale", nil, -90 ... -70) { $0.thigh() } : Rule("ginocchia appena flesse, ferme", nil, 145...175) { kneeMean($0) },
        ], covers: kneel ? ["cable_crunch", "cable_crunch_kneeling", "fx_rope_crunch"] : ["fx_standing_rope_crunch"], note: "Guida dell'app: corda ai lati della testa, bacino fermo, gomiti verso le cosce")
}

private func machineCrunch() -> Move {
    let seat: Float = 46
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, seat + 13, 0); p.pitch = -8
        p.lum = V3(lerp(0, 24, t), 0, 0); p.tho = V3(lerp(0, 20, t), 0, 0); p.neck = V3(lerp(2, 6, t), 0, 0)
        p.legs { s in .ik(V3(s * 16, Dim.ankleY, 44), pole: V3(s * 0.1, 0.3, 1), toe: V3(s * 0.15, 0, 1)) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 19, 13, 19)), pole: k.chest.dir(V3(s, -0.7, 0))) }
        p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        return p
    }
    let k0 = solve(pose(0)), pivot = k0.lumbar.o
    let rollLocal: V3 = { var b = Build(); b.body(k0)
        let c = touch(b, from: k0.chest.pt(V3(8, 14, 34)), dir: k0.chest.dir(V3(0, 0, -1)), r: 4.8)
        return k0.chest.r.transpose * (c - k0.chest.o) }()
    return Move(id: "machine_crunch", title: "Crunch alla macchina", primary: [.addome], cam: Cam(az: 86, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            q.box(V3(0, seat - 3.5, -1), V3(17, 3.5, 17), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -6), V3(3, (seat - 7) / 2, 3), round: 0.8); q.box(V3(0, 2, 4), V3(26, 2, 40), round: 0.8)
            q.pad(k0.pelvis.pt(V3(0, 6, -11)), normal: k0.pelvis.r.columns.2, up: k0.pelvis.r.columns.1, halfLong: 9, halfWide: 13)
            let c = k.chest.pt(V3(0, rollLocal.y, rollLocal.z))
            q.roller(c, half: 17, r: 4.6)
            for s: Float in [-1, 1] {
                q.cap(V3(s * 27, pivot.y, pivot.z), V3(s * 27, c.y, c.z), 2); q.cap(V3(s * 27, c.y, c.z), V3(s * 17, c.y, c.z), 1.6)
                q.cap(k.arm(s).grip, V3(s * 17, c.y, c.z), 1.4)
                q.cyl(V3(s * 25.5, pivot.y, pivot.z), V3(s * 29, pivot.y, pivot.z), 4)
                q.box(V3(s * 31, pivot.y / 2, pivot.z - 4), V3(2, pivot.y / 2, 2.6), round: 0.6)
            }
            return q },
        rules: [
            Rule("bacino fermo sul sedile (cm)", nil, 0...0.5) { length($0.s.pelvis.o - k0.pelvis.o) },
            Rule("flessione della colonna in fondo (voluta)", 1, 36...55) { $0.spine },
            Rule("busto eretto in partenza (gradi)", 0, 0...14) { $0.trunk },
            Rule("rullo contro il petto (cm d'aria)", nil, -1.5...1.5) { o in o.gap(o.s.chest.pt(V3(8, rollLocal.y, rollLocal.z)), 4.6, [G.torso]) },
            Rule("piedi a terra, ginocchia piegate", nil, 80...120) { kneeMean($0) },
            Rule("mento non schiacciato (gradi)", nil, 0...14) { $0.headTilt },
        ], covers: ["machine_crunch"], note: "Guida dell'app: rullo contro il petto, impugnature in mano")
}

private func rotaryTorso() -> Move {
    let seat: Float = 46
    func pose(_ t: Float) -> Pose {
        let u = lerp(1, -1, t)
        var p = Pose(); p.root = V3(0, seat + 13, 0); p.pitch = -2
        p.lum = V3(0, 14 * u, 0); p.tho = V3(2, 28 * u, 0)
        p.legs { s in .ik(V3(s * 13, Dim.ankleY, 42), pole: V3(s * 0.05, 0.3, 1), toe: V3(s * 0.05, 0, 1)) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 13, 8, 33)), pole: k.chest.dir(V3(s * 0.7, -1, 0))) }
        p.grips { _ in k.chest.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: "rotary_torso_machine", title: "Rotary torso alla macchina", primary: [.addome], cam: Cam(az: 26, el: 22), rest: 0, pose: pose,
        props: { k, _ in var q = Props()
            q.box(V3(0, seat - 3.5, -1), V3(17, 3.5, 18), round: 2.4)
            q.box(V3(0, (seat - 7) / 2, -6), V3(3, (seat - 7) / 2, 3), round: 0.8); q.box(V3(0, 2, 6), V3(24, 2, 44), round: 0.8)
            q.pad(V3(0, seat + 16, -13), normal: V3(0, 0, 1), up: UP, halfLong: 9, halfWide: 12)
            for s: Float in [-1, 1] { q.cyl(V3(s * 3.5, k.lL.kn.y - 2, 36), V3(s * 3.5, k.lL.kn.y + 8, 36), 4) }
            for s: Float in [-1, 1] {
                let g = k.arm(s).grip, h = k.chest.pt(V3(s * 24, 8, 25))
                q.cap(g - k.chest.dir(V3(0, 7, 0)), g + k.chest.dir(V3(0, 7, 0)), 1.6)
                q.cap(g - k.chest.dir(V3(0, 7, 0)), h - k.chest.dir(V3(0, 9, 0)), 1.6)
                q.pad(k.chest.pt(V3(s * 25, 7, 14)), normal: k.chest.dir(V3(-s, 0, 0)), up: k.chest.r.columns.1, halfLong: 8, halfWide: 6, thick: 2.5)
            }
            return q },
        rules: [
            Rule("bacino fermo (cm)", nil, 0...0.5) { length($0.s.pelvis.o - V3(0, seat + 13, 0)) },
            Rule("rotazione del torace da un lato", 0, 35...50) { twist($0) },
            Rule("rotazione del torace dall'altro", 1, -50 ... -35) { twist($0) },
            Rule("schiena eretta", nil, -6...8) { $0.spine },
            Rule("busto dalla verticale", nil, 0...8) { $0.trunk },
            Rule("gambe ferme, ginocchia piegate", nil, 80...125) { kneeMean($0) },
        ], covers: ["rotary_torso_machine"], note: "Guida dell'app: seduto, gambe bloccate, schiena appoggiata")
}

private func declineCrunch() -> Move {
    let ang: Float = 18, e = V3(0, sin(rad(18)), cos(rad(18))), n = V3(0, cos(rad(18)), -sin(rad(18))), c0 = V3(0, 50, 0)
    let anchorP: V3 = { var p = supine(0, 0, 3, tilt: -ang); p.root = c0 + n * 14; settle(&p, n: n, c: c0, groups: [G.torso]); return p.root }()
    let ankle = c0 + e * 62 + n * 2
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 9, t), lerp(0, 31, t), lerp(2, 9, t), tilt: -ang); p.root = anchorP
        p.legs { s in .ik(V3(s * 12, ankle.y, ankle.z), pole: V3(0, 1, -0.1), toe: V3(s * 0.1, -0.5, 0.85)) }
        handsAtHead(&p)
        return p
    }
    return Move(id: "decline_crunch", title: "Crunch declinato", primary: [.addome], cam: Cam(az: 76, el: 10), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            q.pad(c0 - e * 30, normal: n, up: e, halfLong: 45, halfWide: 14, thick: 3.5)
            let kn = k.lL.kn
            q.roller(k.lL.an + normalize(k.lL.kn - k.lL.an) * 7 + V3(-12, 0, 0) + perp(e + n * 0.6, normalize(k.lL.kn - k.lL.an), n) * 9, half: 22, r: 4.4)
            q.roller(kn - normalize(e * 0.2 + n) * 10.5, half: 17, r: 4.4)
            let head = c0 - e * 68 - n * 6, foot = c0 + e * 14 - n * 6
            for q0 in [head, foot] { q.box(V3(0, q0.y / 2, q0.z), V3(2.8, q0.y / 2, 2.8), round: 0.8); q.box(V3(0, 2, q0.z), V3(22, 2, 3), round: 0.8) }
            q.cap(c0 + e * 14 - n * 6, ankle - n * 8, 2.2)
            return q },
        rules: [
            Rule("testa più in basso del bacino in partenza (cm)", 0, 8...30) { $0.s.pelvis.o.y - $0.s.head.pt(V3(0, 14, 0)).y },
            Rule("bacino sulla panca (cm d'aria)", nil, -1.8...2) { clearance($0.b, n: n, c: c0, u0: -8, u1: 8, groups: [G.torso]) },
            Rule("zona lombare sulla panca (cm d'aria)", nil, -1.8...3) { let u = dot($0.s.lumbar.pt(V3(0, 5, 0)) - c0, e); return clearance($0.b, n: n, c: c0, u0: u - 4, u1: u + 4, half: 10, groups: [G.torso]) },
            Rule("flessione della colonna in cima (voluta)", 1, 30...50) { $0.spine },
            Rule("mento non schiacciato (gradi)", nil, 0...16) { $0.headTilt },
            Rule("ginocchia piegate sopra la panca", nil, 55...110) { kneeMean($0) },
        ], covers: ["fx_decline_crunch"], note: "Guida dell'app: panca declinata, piedi bloccati")
}

private func ballCrunch() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 63, 0); p.pitch = -82
        p.lum = V3(lerp(-10, 12, t), 0, 0); p.tho = V3(lerp(-5, 24, t), 0, 0); p.neck = V3(lerp(6, 9, t), 0, 0)
        p.legs { s in .ik(V3(s * 24, Dim.ankleY, 42), pole: V3(s * 0.4, 1, 0.4), toe: V3(s * 0.3, 0, 1)) }
        armsCrossed(&p)
        return p
    }
    let ball: (V3, Float) = {
        let k = solve(pose(0.3))
        let z = k.lumbar.pt(V3(0, 5, 0)).z
        var bs: [Build] = []
        for i in 0...4 { let (_, b) = body(pose(Float(i) / 4)); bs.append(b) }
        var lo: Float = 15, hi: Float = 45
        for _ in 0..<16 { let r = (lo + hi) / 2, c = V3(0, r - 0.3, z)
            let g = bs.map { bodyDist($0, c, groups: [G.torso]) - r }.min()!
            if g < -0.5 { hi = r } else { lo = r } }
        return (V3(0, lo - 0.3, z), lo)
    }()
    return Move(id: "ball_crunch", title: "Crunch su palla", primary: [.addome], cam: Cam(az: 74, el: 10), rest: 1, pose: pose,
        props: { _, _ in var q = Props(); q.ball(ball.0, ball.1); return q },
        rules: [
            Rule("zona lombare appoggiata sulla palla (cm d'aria)", nil, -1.2...2.5) { o in o.gap(ball.0, ball.1, [G.torso]) },
            Rule("palla di taglia plausibile (diametro cm)", nil, 52...75) { _ in ball.1 * 2 },
            Rule("flessione della colonna in cima (voluta)", 1, 28...45) { $0.spine },
            Rule("la schiena si adagia sulla palla in partenza", 0, -22 ... -8) { $0.spine },
            Rule("spalle salite (cm)", 1, 8...40) { $0.s.L.sh.y - solve(pose(0)).L.sh.y },
            Rule("piedi a terra larghi (volte le spalle)", nil, 1...1.5) { abs($0.s.lL.an.x - $0.s.lR.an.x) / Dim.biacromial },
            Rule("mento non schiacciato (gradi)", nil, 0...16) { $0.headTilt },
        ], covers: ["fx_exercise_ball_crunch"], note: "Guida dell'app: lombare sulla palla, piedi larghi")
}

// MARK: rollout
private func rollout(barbell: Bool) -> Move {
    let kn = V3(0, 6.3, 0), wy: Float = barbell ? 22.5 : 10
    let reach = Dim.ua + Dim.fa + Dim.grip - 0.08
    func shape(_ thigh: Float, _ pitch: Float) -> Pose {
        var p = Pose(); p.pitch = pitch; p.lum = V3(5, 0, 0); p.tho = V3(3, 0, 0); p.neck = V3(-10, 0, 0)
        let u = V3(0, cos(rad(thigh)), sin(rad(thigh)))
        p.root = kn + u * Dim.th
        p.legs { s in .fk(-u + V3(s * 0.01, 0, 0), d(175), V3(0, -0.35, -1)) }
        return p
    }
    // partenza: braccia verticali sotto le spalle
    var lo: Float = 20, hi: Float = 120
    for _ in 0..<20 { let m = (lo + hi) / 2; if solve(shape(-8, m)).L.sh.y > wy + reach - 0.5 { lo = m } else { hi = m } }
    let pitch0 = lo
    func pose(_ t: Float) -> Pose {
        var p = shape(lerp(-8, 58, t), lerp(pitch0, 86, t))
        let x: Float = 20
        p.grips { _ in V3(1, 0, 0) }
        for _ in 0..<5 {
            let sh = solve(p).L.sh, dy = sh.y - wy, dx = x - sh.x
            let z = sh.z + max(0, reach * reach - dy * dy - dx * dx).squareRoot()
            p.arms { s in .grip(V3(s * x, wy, z), pole: V3(s * 0.4, 0, -1)) }
        }
        return p
    }
    return Move(id: barbell ? "barbell_rollout_knees" : "ab_wheel", title: barbell ? "Rollout con bilanciere in ginocchio" : "Ruota per addominali", primary: [.addome], secondary: [.schiena, .spalle], cam: Cam(az: 78, el: 9), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); let c = mid(k.L.grip, k.R.grip)
            if barbell { q.barbell(c, half: 80, plate: 22.5, collar: 65.5) }
            else { let l = q.label(); q.plateLabels.insert(l); q.cyl(c - V3(3, 0, 0), c + V3(3, 0, 0), wy, round: 1.5, label: l); q.cap(c - V3(26, 0, 0), c + V3(26, 0, 0), 1.5) }
            q.mat(z0: -55, z1: 25)
            return q },
        rules: [
            Rule("mani sotto le spalle in partenza (cm)", 0, -3...8) { $0.gripC.z - $0.s.L.sh.z },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("schiena neutra, senza inarcare", nil, 0...12) { $0.spine },
            Rule("ginocchia ferme a terra (cm)", nil, -0.3...0.3) { $0.s.lL.kn.y - kn.y + $0.s.lL.kn.z - kn.z },
            Rule("allungato in avanti: angolo spalla-anca-ginocchio", 1, 140...175) { angle(shMid($0.s) - hipMid($0.s), mid($0.s.lL.kn, $0.s.lR.kn) - hipMid($0.s)) },
            Rule("busto quasi parallelo al suolo in fondo (gradi dalla verticale)", 1, 76...95) { $0.trunk },
            Rule("corpo mai a terra (cm d'aria del busto)", nil, 8...80) { clearance($0.b, u0: -40, u1: 100) },
        ], covers: [barbell ? "fx_barbell_ab_rollout_on_knees" : "ab_wheel"], note: "Guida dell'app: in ginocchio, schiena neutra, senza inarcare")
}

// MARK: - secondo giro

/// Corpo in linea con le caviglie nel punto dato e le spalle all'altezza voluta (prono).
private func lineFrom(_ p: inout Pose, ankle: V3, shoulderY: Float) {
    var lo: Float = -30, hi: Float = 50
    for _ in 0..<22 { let a = (lo + hi) / 2; p.pitch = 90 - a; p.root = ankle + V3(0, sin(rad(a)), cos(rad(a))) * 85
        if solve(p).L.sh.y > shoulderY { hi = a } else { lo = a } }
}
/// Ruota il bacino di `pitch` tenendo ferme le spalle.
private func hinge(_ p: inout Pose, pitch: Float, shoulder: V3) { p.pitch = pitch; p.root += shoulder - solve(p).L.sh }
/// Cinghie di sospensione dall'alto alle caviglie, con la traversa.
private func straps(_ q: inout Props, _ k: Skel, top: V3) {
    q.highBar(top, half: 45)
    for s: Float in [1, -1] { let a = k.leg(s).an; q.cap(V3(a.x, top.y, top.z), a + V3(0, 4.5, 0), 0.8) }
}

private func ballPullIn() -> Move {
    let r: Float = 18, ay: Float = 2 * 18 + 4.6
    var start = Pose(); start.neck = V3(-10, 0, 0); start.lum = V3(2, 0, 0)
    lineFrom(&start, ankle: V3(0, ay, -75), shoulderY: highSh)
    let sh = solve(start).L.sh, a0 = start.pitch
    func pose(_ t: Float) -> Pose {
        var p = start
        hinge(&p, pitch: a0 + 14 * t, shoulder: sh)
        p.lum = V3(2 + 14 * t, 0, 0)
        hinge(&p, pitch: p.pitch, shoulder: sh)
        let k = solve(p), hip = k.lL.hip
        // distanza anca-caviglia che lascia il ginocchio a 72 gradi in chiusura
        let dist = (Dim.th * Dim.th + Dim.sh * Dim.sh - 2 * Dim.th * Dim.sh * cos(rad(72))).squareRoot()
        let toZ = hip.z - max(0, dist * dist - (hip.y - ay) * (hip.y - ay)).squareRoot()
        let an = V3(0, ay, lerp(-75, toZ, t))
        p.legs { s in .ik(V3(s * 8, an.y, an.z), pole: V3(0, -1, 0.2), toe: V3(0, -0.35, -1)) }
        handsDown(&p, z: sh.z)
        return p
    }
    func ballC(_ k: Skel) -> V3 { V3(0, r, k.lL.an.z + 3) }
    return Move(id: "ball_pull_in", title: "Ginocchia al petto con i piedi sulla palla", primary: [.addome], secondary: [.spalle], cam: Cam(az: 82, el: 9), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -100, z1: 75); q.ball(ballC(k), r); return q },
        rules: [
            Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("corpo in linea in partenza", 0, 170...180) { line($0) },
            Rule("ginocchia flesse in chiusura", 1, 50...95) { kneeMean($0) },
            Rule("ginocchia verso il petto: angolo dell'anca", 1, 50...95) { $0.hip() },
            Rule("piedi sempre sulla palla (cm d'aria)", nil, -1.5...2.5) { o in o.gap(ballC(o.s), r, [G.sL, G.sR, G.shoeL, G.shoeR]) },
        ], covers: ["fx_exercise_ball_pull_in"], feetMove: true, note: "Guida dell'app")
}

private let benchY: Float = 43
private func benchLegRaise() -> Move {
    let c = V3(0, benchY, 0)
    let anchorP: V3 = { var p = supine(0, 0, 2); p.root = V3(0, benchY + 14, 0); settle(&p, c: c, groups: [G.torso]); return p.root }()
    func pose(_ t: Float) -> Pose {
        var p = supine(0, 0, 2); p.root = anchorP
        let a = lerp(-10, 86, t); legsDir(&p, a, a, toe: a + 35)
        let k = solve(p)
        p.arms { s in .grip(V3(s * 15, benchY - 3, k.head.pt(V3(0, 13, 0)).z - 4), pole: V3(s * 0.6, 0.8, 0.5)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "bench_leg_raise", title: "Sollevamento gambe sulla panca", primary: [.addome], cam: Cam(az: 80, el: 10), rest: 0.5, pose: pose,
        props: { _, _ in var q = Props(); q.bench(z0: -82, z1: anchorP.z + 5, top: benchY); return q },
        rules: [
            Rule("gambe tese", nil, 170...180) { kneeMean($0) },
            Rule("in basso poco sotto la panca (gradi)", 0, -15 ... -5) { legElev($0) },
            Rule("in cima quasi verticali", 1, 80...92) { legElev($0) },
            Rule("zona lombare sulla panca (cm d'aria)", nil, -1.8...3) { o in let z = o.s.lumbar.pt(V3(0, 5, 0)).z; return clearance(o.b, c: V3(0, benchY, 0), u0: z - 4, u1: z + 4, half: 10, groups: [G.torso]) },
            Rule("mani al bordo dietro la testa (cm sotto il piano)", nil, -6...0) { $0.gripC.y - benchY },
        ], covers: ["fx_flat_bench_lying_leg_raise"], note: "Guida dell'app: mani al bordo dietro la testa, gambe fuori dalla panca")
}

private enum SitHands { case behind, sides, floor }
/// Seduti (panca o terra): ginocchia al petto e ritorno.
private func seatedTuck(_ hands: SitHands) -> Move {
    let top: Float = hands == .floor ? 0 : benchY
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, top + 13, 0); p.pitch = lerp(-36, -24, t)
        if hands == .behind { p.pitch = lerp(-34, -30, t) }
        p.lum = V3(lerp(3, 12, t), 0, 0); p.tho = V3(lerp(2, 8, t), 0, 0); p.neck = V3(8, 0, 0)
        for _ in 0..<2 { let (_, b) = body(p); p.root.y -= clearance(b, c: V3(0, top, 0), u0: -18, u1: 8, groups: [G.torso]) + 0.5 }
        legsDir(&p, lerp(9, 58, t), lerp(9, -32, t), toe: lerp(40, 0, t))
        let k = solve(p)
        switch hands {
        case .behind: p.arms { s in .palm(V3(s * 13, top + 6, k.pelvis.o.z - 27), pole: V3(s * 0.3, 0, -1), hand: V3(s * 0.2, 0, 1)) }
        case .sides: p.arms { s in .grip(V3(s * 17, top - 2, k.pelvis.o.z - 12), pole: V3(s * 0.3, 0, -1)) }; p.grips { _ in V3(0, 0, 1) }
        case .floor: p.arms { s in .palm(V3(s * 19, 5.1, k.pelvis.o.z - 7), pole: V3(s * 0.3, 0, -1), hand: V3(s * 0.1, 0, 1)) }
        }
        return p
    }
    let spec: (String, String, [String]) = hands == .behind ? ("bench_leg_pull_in", "Ginocchia al petto sulla panca", ["fx_flat_bench_leg_pull_in"])
        : hands == .sides ? ("seated_bench_leg_pull_in", "Ginocchia al petto da seduto sulla panca", ["fx_seated_flat_bench_leg_pull_in", "fx_seated_leg_tucks"])
        : ("tuck_crunch", "Crunch raccolto", ["fx_tuck_crunch"])
    return Move(id: spec.0, title: spec.1, primary: [.addome], cam: Cam(az: 74, el: 10), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            if hands == .floor { q.mat(z0: -55, z1: 95) } else { q.bench(z0: -62, z1: k.pelvis.o.z + 7, top: top) }
            return q },
        rules: [
            Rule("gambe tese in partenza", 0, 170...180) { kneeMean($0) },
            Rule("ginocchia al petto: angolo dell'anca", 1, 40...80) { $0.hip() },
            Rule("ginocchio piegato in chiusura", 1, 75...100) { kneeMean($0) },
            Rule("busto inclinato indietro (gradi)", 0, 28...45) { angle($0.s.lumbar.r.columns.1, UP) },
            Rule("piedi mai appoggiati (cm sopra il piano)", nil, 8...90) { min($0.s.lL.an.y, $0.s.lR.an.y) - top },
            Rule("glutei in appoggio (cm d'aria)", nil, -1.8...2) { clearance($0.b, c: V3(0, top, 0), u0: -18, u1: 8, groups: [G.torso]) },
        ], covers: spec.2, feetMove: true, note: "Guida dell'app: busto indietro, gambe tese che si raccolgono")
}

private func declineReverse() -> Move {
    let ang: Float = 18, e = V3(0, -sin(rad(18)), cos(rad(18))), n = V3(0, cos(rad(18)), sin(rad(18))), c0 = V3(0, 55, 0)
    let anchorP: V3 = { var p = supine(0, 0, 3, tilt: ang); p.root = c0 + n * 14; settle(&p, n: n, c: c0, groups: [G.torso]); return solve(p).chest.pt(V3(0, 16, 0)) }()
    func pose(_ t: Float) -> Pose {
        let curl = lerp(0, 34, t)
        var p = supine(curl * 0.4, curl * 0.6, 3, tilt: ang); p.pitch = -90 - flatTilt + ang - curl
        p.root += anchorP - solve(p).chest.pt(V3(0, 16, 0))
        legsDir(&p, lerp(92, 135, t), lerp(92, 30, t), toe: lerp(120, 55, t))
        let k = solve(p)
        let g = c0 - e * (dot(c0 - k.head.pt(V3(0, 16, 0)), e) + 4) - n * 2
        p.arms { s in .grip(g + V3(s * 15, 0, 0), pole: V3(s * 0.6, 0.8, 0.4)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "decline_reverse_crunch", title: "Crunch inverso declinato", primary: [.addome], cam: Cam(az: 78, el: 9), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            q.pad(c0 - e * 26, normal: n, up: e, halfLong: 62, halfWide: 12, thick: 3.5)
            for u: Float in [-74, 24] { let a = c0 + e * u - n * 7; q.box(V3(0, a.y / 2, a.z), V3(2.8, a.y / 2, 2.8), round: 0.8); q.box(V3(0, 2, a.z), V3(22, 2, 3), round: 0.8) }
            return q },
        rules: [
            Rule("testa più in alto del bacino in partenza (cm)", 0, 8...35) { $0.s.head.pt(V3(0, 14, 0)).y - $0.s.pelvis.o.y },
            Rule("gambe verso il soffitto in partenza", 0, 84...96) { legElev($0) },
            Rule("ginocchia tese in partenza", 0, 170...180) { kneeMean($0) },
            Rule("ginocchia al petto in chiusura", 1, 60...100) { kneeMean($0) },
            Rule("colonna arrotolata in cima (voluta)", 1, 26...45) { $0.spine },
            Rule("bacino sollevato dalla panca (cm)", 1, 4...20) { o in let u = dot(o.s.pelvis.o - c0, e); return clearance(o.b, n: n, c: c0, u0: u - 4, u1: u + 4, half: 10, groups: [G.torso]) },
            Rule("scapole sulla panca (cm d'aria)", nil, -1.8...2.5) { o in let u = dot(o.s.chest.pt(V3(0, 14, -4)) - c0, e); return clearance(o.b, n: n, c: c0, u0: u - 3, u1: u + 3, half: 10, groups: [G.torso]) },
        ], covers: ["fx_decline_reverse_crunch"], note: "Guida dell'app: mani alla parte alta dietro la testa")
}

private func dragonFlag() -> Move {
    let contact = V3(0, benchY + 9.5, -40)
    func pose(_ t: Float) -> Pose {
        let a = lerp(66, 13, t), bend = lerp(22, 6, t)
        var p = Pose(); p.pitch = -90 - a; p.tho = V3(bend, 0, 0); p.lum = V3(2, 0, 0); p.neck = V3(lerp(32, 10, t), 0, 0)
        p.root = V3(0, 80, 0)
        p.root += contact - solve(p).chest.pt(V3(0, 17, -1))
        legsDir(&p, a, a, toe: a + 30)
        for _ in 0..<2 { let (_, b) = body(p); p.root.y -= clearance(b, c: V3(0, benchY, 0), u0: -52, u1: -28, half: 14, groups: [G.torso]) + 0.5 }
        let k = solve(p)
        p.arms { s in .grip(V3(s * 15, benchY - 3, k.head.pt(V3(0, 13, 0)).z - 3), pole: V3(s * 0.6, 0.8, 0.5)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "dragon_flag", title: "Dragon flag", primary: [.addome], secondary: [.schiena, .glutei], cam: Cam(az: 82, el: 8), rest: 0.5, frames: 30, pose: pose,
        props: { _, _ in var q = Props(); q.bench(z0: -95, z1: 30, top: benchY); return q },
        rules: [
            Rule("corpo rigido: tronco e gambe in linea (gradi)", nil, 168...180) { angle($0.s.lumbar.o - $0.s.pelvis.o, anMid($0.s) - hipMid($0.s)) },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("in cima il corpo sale alto (gradi dall'orizzontale)", 0, 60...75) { legElev($0) },
            Rule("in fondo appena sopra la panca (gradi)", 1, 8...18) { legElev($0) },
            Rule("bacino mai appoggiato (cm sopra la panca)", nil, 4...80) { o in let z = o.s.pelvis.o.z; return clearance(o.b, c: V3(0, benchY, 0), u0: z - 3, u1: z + 3, half: 10, groups: [G.torso]) },
            Rule("appoggio sulle spalle (cm d'aria)", nil, -2...2) { o in clearance(o.b, c: V3(0, benchY, 0), u0: -52, u1: -28, half: 14, groups: [G.torso]) },
        ], covers: ["dragon_flag"], feetMove: true, note: "Guida dell'app: appoggio sulle spalle, tronco in linea con le gambe")
}

private func ghdSitUp() -> Move {
    let hip = V3(0, 104, 0)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = hip; p.pitch = lerp(-4, -98, t)
        p.lum = V3(lerp(5, -7, t), 0, 0); p.tho = V3(lerp(4, -3, t), 0, 0); p.neck = V3(lerp(6, 10, t), 0, 0)
        p.legs { s in .fk(d(2, x: s * 0.05), d(-22), d(62)) }
        armsCrossed(&p); return p
    }
    return Move(id: "ghd_sit_up", title: "Sit-up alla GHD", primary: [.addome], secondary: [.quadricipiti], cam: Cam(az: 82, el: 8), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props()
            q.box(V3(0, hip.y - 17, 2), V3(17, 6, 11), round: 5)
            q.box(V3(0, (hip.y - 23) / 2, 2), V3(3, (hip.y - 23) / 2, 3), round: 0.8)
            let a = k.lL.an
            for dy: Float in [10.5, -9.5] { q.roller(V3(0, a.y + dy, a.z - (dy > 0 ? 1 : 3)), half: 17, r: 4.4) }
            q.box(V3(0, a.y / 2, a.z + 9), V3(3, a.y / 2 + 10, 3), round: 0.8)
            q.box(V3(0, 2, a.z / 2), V3(26, 2, a.z / 2 + 20), round: 0.8)
            return q },
        rules: [
            Rule("seduto in alto: busto dalla verticale", 0, 0...16) { $0.trunk },
            Rule("scende fino all'orizzontale o poco oltre (gradi)", 1, -22...0) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("fianchi fermi sul cuscino (cm)", nil, 0...0.5) { length($0.s.pelvis.o - hip) },
            Rule("cuscino sotto i glutei (cm d'aria)", 0, -2.5...2.5) { o in clearance(o.b, c: V3(0, hip.y - 11, 0), u0: -4, u1: 8, half: 10, groups: [G.torso]) },
            Rule("ginocchia poco flesse", nil, 140...170) { kneeMean($0) },
            Rule("piedi bloccati (cm)", nil, 0...0.5) { length($0.s.lL.an - solve(pose(0)).lL.an) },
        ], covers: ["ghd_sit_up"], note: "Guida dell'app: fianchi sul cuscino, piedi bloccati, braccia incrociate")
}

private enum Strap { case pike, climber, reverse }
private func suspension(_ kind: Strap) -> Move {
    let ay: Float = 30, anchorY: Float = 225
    var start = Pose(); start.neck = V3(-10, 0, 0); start.lum = V3(2, 0, 0)
    lineFrom(&start, ankle: V3(0, ay, -75), shoulderY: highSh)
    let sh = solve(start).L.sh, a0 = start.pitch, len = anchorY - ay
    let top = V3(0, anchorY, -68)
    /// caviglia sull'arco della cinghia alla distanza z
    func arcY(_ z: Float) -> Float { anchorY - (len * len - (z - top.z) * (z - top.z)).squareRoot() }
    func pose(_ t: Float) -> Pose {
        var p = start
        switch kind {
        case .pike:
            hinge(&p, pitch: a0 + 40 * t, shoulder: sh)
            let hp = solve(p).lL.hip
            var lo = hp.z - 84, hi = hp.z + 20
            for _ in 0..<24 { let z = (lo + hi) / 2, dy = hp.y - arcY(z)
                if (hp.z - z) * (hp.z - z) + dy * dy > 84.8 * 84.8 { lo = z } else { hi = z } }
            let z = hi
            p.legs { s in .ik(V3(s * 9, arcY(z), z), pole: V3(0, -1, 0.3), toe: V3(0, -1, -0.15)) }
        case .climber:
            hinge(&p, pitch: a0 + 9, shoulder: sh)
            let u = (1 - wave(t)) / 2, z0: Float = -75, z1: Float = hipMid(solve(p)).z - 11
            p.legs { s in let e = smooth01(s > 0 ? u : 1 - u), z = lerp(z0, z1, e)
                return .ik(V3(s * 9, arcY(z), z), pole: V3(0, -1, 0.9), toe: V3(0, -1, -0.15)) }
        case .reverse:
            hinge(&p, pitch: a0 + 10 * t, shoulder: sh); p.lum = V3(2 + 12 * t, 0, 0); hinge(&p, pitch: p.pitch, shoulder: sh)
            let z = lerp(-75, hipMid(solve(p)).z - 17, t)
            p.legs { s in .ik(V3(s * 9, arcY(z), z), pole: V3(0, -1, 0.3), toe: V3(0, -1, -0.15)) }
        }
        handsDown(&p, z: sh.z)
        return p
    }
    let spec: (String, String, [String]) = kind == .pike ? ("trx_pike", "Pike alle cinghie", ["trx_pike"])
        : kind == .climber ? ("trx_mountain_climber", "Mountain climber alle cinghie", ["trx_mountain_climber"]) : ("suspended_reverse_crunch", "Ginocchia al petto alle cinghie", ["fx_suspended_reverse_crunch"])
    var r: [Rule] = [
        Rule("mani sotto le spalle (cm)", nil, -3...3) { $0.s.L.wr.z - $0.s.L.sh.z },
        Rule("braccia tese", nil, 170...180) { $0.elbow() },
        Rule("piedi sollevati nelle cinghie (cm)", nil, 20...70) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        Rule("cinghie di lunghezza costante (cm)", nil, -1...1) { o in length(V3(0, o.s.lL.an.y - anchorY, o.s.lL.an.z - top.z)) - len },
    ]
    switch kind {
    case .pike: r += [Rule("corpo in linea in partenza", 0, 170...180) { line($0) }, Rule("gambe tese", nil, 170...180) { kneeMean($0) }, Rule("bacino alto in cima (cm sopra le spalle)", 1, 18...50) { hipMid($0.s).y - shMid($0.s).y }]
    case .climber: r += [Rule("bacino sulla linea di partenza (cm)", nil, -3...3) { o in hipMid(o.s).y - hipMid(solve(pose(0))).y }, Rule("ginocchio al petto: angolo dell'anca", 0, 45...95) { $0.hip(-1) }, Rule("l'altra gamba tesa", 0, 170...180) { $0.knee(1) }]
    case .reverse: r += [Rule("corpo in linea in partenza", 0, 170...180) { line($0) }, Rule("ginocchia al petto: angolo dell'anca", 1, 45...95) { $0.hip() }, Rule("ginocchia piegate in chiusura", 1, 40...95) { kneeMean($0) }]
    }
    return Move(id: spec.0, title: spec.1, primary: [.addome], secondary: [.spalle], cam: Cam(az: 80, el: 8), rest: kind == .climber ? 0 : 1, frames: 28, loop: kind == .climber, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -100, z1: 75); straps(&q, k, top: top); return q },
        rules: r, covers: spec.2, feetMove: true, note: "Guida dell'app: mani sotto le spalle, piedi nelle cinghie")
}

private func cableReverse() -> Move {
    let pulley = V3(0, 12, 125)
    let anchor: V3 = { var p = supine(0, 0, 3); settle(&p); return solve(p).chest.pt(V3(0, 16, 0)) }()
    func pose(_ t: Float) -> Pose {
        let curl = lerp(0, 36, t)
        var p = supine(curl * 0.4, curl * 0.6, 3); p.pitch = -90 - flatTilt - curl
        p.root += anchor - solve(p).chest.pt(V3(0, 16, 0))
        legsDir(&p, lerp(88, 132, t), lerp(88, 24, t), toe: lerp(120, 50, t))
        armsAlongFloor(&p); return p
    }
    return Move(id: "cable_reverse_crunch", title: "Crunch inverso ai cavi", primary: [.addome], cam: Cam(az: 82, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -85, z1: 70); q.pulley(pulley, column: V3(0, 0, 135), height: 40); q.cable(pulley, anMid(k)); return q },
        rules: [
            Rule("gambe distese in alto in partenza", 0, 170...180) { kneeMean($0) },
            Rule("gambe verso il soffitto in partenza", 0, 80...94) { legElev($0) },
            Rule("ginocchia verso il petto in chiusura", 1, 60...100) { kneeMean($0) },
            Rule("bacino sollevato (cm)", 1, 5...22) { gluteAir($0) },
            Rule("scapole a terra (cm)", nil, -1.8...2) { scapAir($0) },
            Rule("colonna arrotolata (voluta)", 1, 28...45) { $0.spine },
        ], covers: ["fx_cable_reverse_crunch"], note: "Guida dell'app: caviglie al cavo basso")
}

private func cableSeatedCrunch() -> Move {
    let pulley = V3(0, 205, 80)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, benchY + 13, -10); p.pitch = lerp(0, 16, t)
        p.lum = V3(lerp(0, 26, t), 0, 0); p.tho = V3(lerp(0, 22, t), 0, 0); p.neck = V3(lerp(2, 8, t), 0, 0)
        p.legs { s in .ik(V3(s * 15, Dim.ankleY, 33), pole: V3(s * 0.1, 0.3, 1), toe: V3(s * 0.15, 0, 1)) }
        let k = solve(p)
        p.arms { s in .grip(k.head.pt(V3(s * 14, 15, -5)), pole: k.chest.dir(V3(s * 0.8, -0.8, 0.5))) }
        p.grips { _ in k.head.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: "cable_seated_crunch", title: "Crunch seduto ai cavi", primary: [.addome], cam: Cam(az: 80, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props()
            q.bench(z0: -55, z1: 6, top: benchY)
            let knot = k.head.pt(V3(0, 29, -10))
            q.pulley(pulley, column: V3(0, 0, pulley.z + 14), height: 215); q.cable(pulley, knot)
            for s: Float in [-1, 1] { let g = k.arm(s).grip, a = g + k.head.dir(V3(s * 2, 4, -1)); q.cap(knot, a, 1.0); q.cap(a, g - k.head.dir(V3(0, 5, 0)), 1.3) }
            return q },
        rules: [
            Rule("bacino fermo sulla panca (cm)", nil, 0...1.5) { length($0.s.pelvis.o - solve(pose(0)).pelvis.o) },
            Rule("flessione della colonna in fondo (voluta)", 1, 40...58) { $0.spine },
            Rule("busto eretto in partenza (gradi)", 0, 0...10) { $0.trunk },
            Rule("gomiti verso le cosce (cm guadagnati)", 1, 15...80) { o in let a = solve(pose(0)); return length(a.L.el - a.lL.kn) - length(o.s.L.el - o.s.lL.kn) },
            Rule("piedi a terra, ginocchia piegate", nil, 80...120) { kneeMean($0) },
            Rule("mani alla nuca, ferme (cm)", nil, 0...4) { length($0.s.head.r.transpose * ($0.s.L.grip - $0.s.head.o) - V3(14, 15, -5)) },
        ], covers: ["fx_cable_seated_crunch"], note: "Guida dell'app: corda dietro la testa, piedi a terra")
}

private func pallofRotate() -> Move {
    func pose(_ t: Float) -> Pose {
        let press = smooth01(t / 0.45), turn = smooth01((t - 0.5) / 0.5)
        var p = Pose(); p.stand(half: 20, out: 9, soft: 3.5)
        p.lum = V3(0, -14 * turn, 0); p.tho = V3(0, -30 * turn, 0)
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 3.5, 8, lerp(18, 57.6, press))), pole: k.chest.dir(V3(s, -0.9, -0.2))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    let h = solve(pose(0.45)), a = V3(135, mid(h.L.grip, h.R.grip).y, 38)
    return Move(id: "pallof_press_rotation", title: "Pallof press con rotazione", primary: [.addome], cam: Cam(az: 40, el: 30), rest: 1, frames: 34, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -26, z1: 40); let c = mid(k.L.grip, k.R.grip)
            q.cap(c - V3(0, 6, 0), c + V3(0, 6, 0), 1.5); anchor(&q, .cable, at: a, to: c); return q },
        rules: [
            Rule("mani al petto in partenza (cm davanti)", 0, 14...22) { $0.onChest($0.gripC).z },
            Rule("braccia distese dopo la spinta", 0.47, 165...180) { $0.elbow() },
            Rule("la spinta avviene senza rotazione (gradi)", 0.45, -2...2) { twist($0) },
            Rule("poi il busto ruota lontano dal cavo", 1, -50 ... -35) { twist($0) },
            Rule("braccia ancora tese in rotazione", 1, 165...180) { $0.elbow() },
            Rule("anche ferme (gradi)", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
            Rule("ginocchia morbide", nil, 150...175) { kneeMean($0) },
        ], covers: ["fx_pallof_press_with_rotation"], note: "Guida dell'app: spinta, rotazione lontano dal cavo, ritorno")
}

private func barbellSideBend() -> Move {
    let bar = V3(0, 22.5, -10.1)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 11, out: 10)
        p.lum = V3(0, 0, -13 * t); p.tho = V3(0, 0, -13 * t)
        p.balance(20, over: 4.5, at: { $0.chest.pt(bar) })
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(bar + V3(s * 40, 0, 0)), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        return p
    }
    return Move(id: "side_bend_barbell", title: "Flessioni laterali con bilanciere", primary: [.addome], cam: Cam(az: 8, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.barbell(k.chest.pt(bar), axis: k.chest.r.columns.0, half: 80, plate: 16, collar: 65.5); return q },
        rules: [
            Rule("busto inclinato di lato (gradi)", 1, 20...32) { angle($0.s.chest.r.columns.1, UP) },
            Rule("busto eretto in partenza", 0, 0...3) { angle($0.s.chest.r.columns.1, UP) },
            Rule("nessuna rotazione (gradi)", nil, 0...4) { abs(twist($0)) },
            Rule("asta sui trapezi (cm)", nil, -0.6...0.6) { barGap($0.b, $0.s.chest.pt(bar)) },
            Rule("presa larga (volte le spalle)", 0, 1.7...2.4) { $0.gripWidth },
            Rule("ginocchia quasi tese", nil, 165...180) { kneeMean($0) },
        ], covers: ["fx_barbell_side_bend"], load: 20, loadAt: { $0.chest.pt(bar) }, note: "Guida dell'app: bilanciere sulle spalle, senza ruotare")
}

private func ballSideBend() -> Move {
    func ballC(_ k: Skel) -> V3 { k.L.grip + V3(7.5, -6, 0) }
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 10, out: 9)
        p.lum = V3(0, 0, -15 * t); p.tho = V3(0, 0, -14 * t)
        for _ in 0..<10 {
            let k = solve(p)
            p.armL = .fkOpen(V3(0.2, -1, 0.02), V3(0.1, -1, 0.04), V3(0, -1, 0.04))
            p.armR = .palm(k.pelvis.pt(V3(-19, 12, -2)), pole: V3(-1, 0, -0.3), hand: V3(0.6, -0.5, 0.3))
            let o = O(s: solve(p), b: Build(), p: Props(), t: 0)
            p.root.x += (0 - o.com(6, ballC(o.s)).x) * 0.8
        }
        p.balance(6, over: 4.5, at: { ballC($0) })
        return p
    }
    return Move(id: "side_bend_ball", title: "Flessioni laterali con palla", primary: [.addome], cam: Cam(az: 6, el: 8), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.ball(ballC(k), 10); return q },
        rules: [
            Rule("busto inclinato di lato in fondo (gradi)", 1, 22...35) { angle($0.s.chest.r.columns.1, UP) },
            Rule("busto eretto in partenza", 0, 0...3) { angle($0.s.chest.r.columns.1, UP) },
            Rule("nessuna rotazione", nil, 0...4) { abs(twist($0)) },
            Rule("braccio teso lungo il fianco", nil, 165...180) { $0.elbow() },
            Rule("palla in mano (cm dal palmo)", nil, 0...11) { length(ballC($0.s) - $0.s.L.grip) },
            Rule("ginocchia quasi tese", nil, 165...180) { kneeMean($0) },
        ], covers: ["fx_weighted_ball_side_bend"], load: 6, loadAt: { ballC($0) }, note: "Guida dell'app: verso la mano con la palla")
}

private func buttUps() -> Move {
    var start = Pose(); start.neck = V3(-10, 0, 0); start.lum = V3(1, 0, 0)
    proneLine(&start, shoulderY: highSh)
    let k0 = solve(start), ankle = k0.lL.an, hand = V3(0, 3, k0.L.sh.z), reach = length(V3(0, k0.L.sh.y - 3, 0))
    let dx = 18.5 - k0.L.sh.x
    func pose(_ t: Float) -> Pose {
        var p = start
        let beta = asin((hipMid(k0).y - ankle.y) / 85) * 180 / .pi
        let b = lerp(beta, 44, t)
        let hip = V3(0, ankle.y, ankle.z) + V3(0, sin(rad(b)), cos(rad(b))) * 84.95
        var lo: Float = 40, hi: Float = 175
        for _ in 0..<24 { let m = (lo + hi) / 2; p.pitch = m; p.root = .zero; p.root = hip - hipMid(solve(p)); let sh = solve(p).L.sh
            if length(V3(dx, sh.y - hand.y, sh.z - hand.z)) > (reach * reach + dx * dx).squareRoot() + 0.35 { lo = m } else { hi = m } }
        p.pitch = lo; p.root = .zero; p.root = hip - hipMid(solve(p)); p.neck = V3(lerp(-10, 0, t), 0, 0)
        p.legs { s in .ik(V3(s * 8, ankle.y, ankle.z), pole: V3(0, -1, 0), toe: V3(0, -1, 0.35)) }
        handsDown(&p, z: hand.z)
        return p
    }
    return Move(id: "butt_ups", title: "Butt-up", primary: [.addome], secondary: [.spalle], cam: Cam(az: 82, el: 9), rest: 1, pose: pose, props: floorProps(-90, 75),
        rules: [
            Rule("corpo in linea in partenza", 0, 170...180) { line($0) },
            Rule("bacino alto in cima (cm sopra le spalle)", 1, 12...45) { hipMid($0.s).y - shMid($0.s).y },
            Rule("braccia tese", nil, 168...180) { $0.elbow() },
            Rule("gambe tese", nil, 170...180) { kneeMean($0) },
            Rule("mani ferme (cm)", nil, 0...1) { length($0.s.L.wr - solve(pose(0)).L.wr) },
            Rule("schiena neutra", nil, -6...8) { $0.spine },
        ], covers: ["fx_butt_ups"], note: "Guida dell'app: da plank alto, bacino verso l'alto")
}

private func frogSitUp() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 13, smooth01(t * 1.6)), lerp(0, 20, smooth01(t * 1.6)), lerp(2, 5, t), tilt: 58 * smooth01((t - 0.12) / 0.88))
        settle(&p)
        let z = p.root.z + 34
        p.legs { s in .ik(V3(s * 4.6, 7, z), pole: V3(s * 0.75, 0.5, 0.25), toe: V3(0, 0.08, 1)) }
        let k = solve(p)
        p.arms { s in
            let chest = k.chest.pt(V3(s * 9, 6, 14)), feet = V3(s * 7, 18, z - 2)
            let tgt = lerp(chest, feet, smooth01(t))
            return .grip(tgt, pole: k.chest.dir(V3(s, -0.5, 0))) }
        return p
    }
    return Move(id: "frog_sit_up", title: "Sit-up della rana", primary: [.addome], cam: Cam(az: 38, el: 24), rest: 1, frames: 30, pose: pose, props: floorProps(-85, 75),
        rules: [
            Rule("piante dei piedi unite (cm fra le caviglie)", nil, 8...11) { abs($0.s.lL.an.x - $0.s.lR.an.x) },
            Rule("ginocchia aperte (cm fra le ginocchia)", nil, 40...80) { abs($0.s.lL.kn.x - $0.s.lR.kn.x) },
            Rule("busto sale (gradi dall'orizzontale)", 1, 45...80) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("mani verso i piedi (cm)", 1, 0...28) { length($0.gripC - anMid($0.s)) },
            Rule("schiena a terra in partenza (cm)", 0, -1.6...1.8) { scapAir($0) },
            Rule("flessione della colonna (voluta)", 1, 24...45) { $0.spine },
        ], covers: ["fx_frog_sit_ups"], note: "Guida dell'app: piante unite, ginocchia aperte")
}

private func cocoons() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 16, t), lerp(2, 24, t), lerp(3, 9, t), tilt: lerp(0, -8, t))
        settle(&p)
        legsDir(&p, lerp(38, 112, t), lerp(14, 6, t), toe: lerp(45, 30, t))
        let k = solve(p)
        p.arms { s in straight(slerpDir(d(168), normalize(k.leg(s).kn + V3(s * 7, 4, 0) - k.arm(s).sh), t), s) }
        return p
    }
    return Move(id: "cocoons", title: "Cocoons", primary: [.addome], cam: Cam(az: 78, el: 12), rest: 1, pose: pose, props: floorProps(-100, 90),
        rules: [
            Rule("gambe sollevate in partenza (cm delle caviglie)", 0, 25...70) { anMid($0.s).y },
            Rule("ginocchia al petto: angolo dell'anca", 1, 40...75) { $0.hip() },
            Rule("spalle salite verso le ginocchia (cm di scapole)", 1, 4...22) { scapAir($0) },
            Rule("braccia tese", nil, 165...180) { $0.elbow() },
            Rule("zona lombare a terra (cm di aria)", nil, -1.8...3) { lumbarAir($0) },
            Rule("mani mai a terra (cm)", nil, 4...90) { $0.gripC.y },
        ], covers: ["fx_cocoons"], note: "Guida dell'app: ginocchia e spalle si incontrano, poi si riapre senza appoggiare")
}

private func highKnees() -> Move {
    func pose(_ t: Float) -> Pose {
        let w = wave(t)
        var p = Pose(); p.root = V3(0, Dim.hipY, 0); p.pitch = 3
        let u = (1 + w) / 2
        func leg(_ e: Float, _ s: Float) -> Leg {
            .ik(V3(s * 9.5, lerp(Dim.ankleY + 1.2, 51, e), lerp(2, 25, e)), pole: V3(s * 0.05, 0, 1), toe: V3(s * 0.08, -lerp(0.02, 0.55, e), 1))
        }
        p.legL = leg(u, 1); p.legR = leg(1 - u, -1)
        func arm(_ e: Float, _ s: Float) -> Arm { let a = lerp(-32, 42, e); return .fk(dirS(a, out: 5, side: s), dirS(a + 90, out: 1, side: s)) }
        p.armL = arm(1 - u, 1); p.armR = arm(u, -1)
        return p
    }
    return Move(id: "high_knees", title: "Ginocchia alte", primary: [.quadricipiti], secondary: [.addome, .polpacci], cam: Cam(az: 68, el: 8), rest: 0, frames: 24, loop: true, pose: pose, props: floorProps(-30, 45),
        rules: [
            Rule("ginocchio all'altezza dell'anca (gradi della coscia)", 0, -8...10) { $0.thigh(1) },
            Rule("e poi l'altro", 0.5, -8...10) { $0.thigh(-1) },
            Rule("gomiti a 90 gradi", nil, 85...95) { $0.elbow() },
            Rule("braccio opposto avanti", 0, 8...60) { $0.s.R.grip.z - $0.s.L.grip.z },
            Rule("busto eretto", nil, 0...8) { $0.trunk },
            Rule("gamba d'appoggio quasi tesa", 0, 160...180) { $0.knee(-1) },
        ], covers: ["high_knees"], feetMove: true, note: "Guida dell'app: ginocchio all'altezza dell'anca, braccia a 90 gradi")
}

private func vSit() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 13, 0); p.pitch = lerp(-20, -40, t); p.lum = V3(3, 0, 0); p.tho = V3(3, 0, 0); p.neck = V3(10, 0, 0)
        for _ in 0..<2 { let (_, b) = body(p); p.root.y -= clearance(b, u0: -18, u1: 8, groups: [G.torso]) + 0.5 }
        let a = lerp(3, 46, t); legsDir(&p, a, a, toe: a + 20)
        let k = solve(p)
        p.arms { s in .palm(V3(s * 21, 4.5, k.pelvis.o.z - 10), pole: V3(s * 0.3, 0, -1), hand: V3(s * 0.1, 0, 1)) }
        return p
    }
    return Move(id: "v_sit", title: "V-sit", primary: [.addome], cam: Cam(az: 78, el: 9), rest: 1, pose: pose, props: floorProps(-55, 95),
        rules: [
            Rule("gambe tese", nil, 172...180) { kneeMean($0) },
            Rule("gambe alte in tenuta (gradi dal suolo)", 1, 40...55) { legElev($0) },
            Rule("busto inclinato indietro (gradi)", 1, 32...48) { angle($0.s.lumbar.r.columns.1, UP) },
            Rule("V fra busto e gambe: angolo dell'anca", 1, 70...100) { $0.hip() },
            Rule("spalle non arrotondate (flessione della colonna)", nil, -4...14) { $0.spine },
            Rule("glutei a terra (cm d'aria)", nil, -1.8...2) { clearance($0.b, u0: -18, u1: 8, groups: [G.torso]) },
        ], covers: ["v_sit"], feetMove: true, note: "Guida dell'app: mani a terra ai lati delle anche, gambe tese sollevate a V")
}

// MARK: - terzo giro

private func rolloutStanding() -> Move {
    let wy: Float = 22.5, reach = Dim.ua + Dim.fa + Dim.grip - 0.1
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.pitch = lerp(103, 84, t); p.lum = V3(5, 0, 0); p.tho = V3(3, 0, 0); p.neck = V3(-14, 0, 0)
        let ay = lerp(Dim.ankleY + 0.4, 15.4, t) + 2.2 * sin(.pi * t), phi = lerp(1, 60, t)
        let hip = V3(0, ay + 83.8 * cos(rad(phi)), 83.8 * sin(rad(phi)))
        p.root = .zero; p.root = hip - hipMid(solve(p))
        p.legs { s in .ik(V3(s * 9, ay, 0), pole: V3(0, 0.4, 1), toe: V3(s * 0.06, -lerp(0, 0.58, t), 1)) }
        p.grips { _ in V3(1, 0, 0) }
        let x: Float = 19
        for _ in 0..<6 {
            let sh = solve(p).L.sh, dy = sh.y - wy, dx = x - sh.x
            let z = sh.z + max(0, reach * reach - dy * dy - dx * dx).squareRoot()
            p.arms { s in .grip(V3(s * x, wy, z), pole: V3(s * 0.4, 0, -1)) }
        }
        return p
    }
    return Move(id: "barbell_rollout_standing", title: "Rollout con bilanciere in piedi", primary: [.addome], secondary: [.schiena, .spalle], cam: Cam(az: 78, el: 9), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); q.barbell(mid(k.L.grip, k.R.grip), half: 80, plate: 22.5, collar: 65.5); q.mat(z0: -15, z1: 20); return q },
        rules: [
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("schiena neutra, senza inarcare", nil, 0...12) { $0.spine },
            Rule("ginocchia quasi tese", nil, 155...180) { kneeMean($0) },
            Rule("busto quasi parallelo al suolo in fondo (gradi dalla verticale)", 1, 76...95) { $0.trunk },
            Rule("corpo allungato in fondo: angolo spalla-anca-caviglia", 1, 150...180) { line($0) },
            Rule("in partenza busto flesso: angolo spalla-anca-caviglia", 0, 60...115) { line($0) },
            Rule("corpo mai a terra (cm d'aria del busto)", nil, 8...90) { clearance($0.b, u0: -40, u1: 160) },
        ], covers: ["fx_barbell_ab_rollout"], feetMove: true, note: "Guida dell'app: in piedi, bilanciere a terra, fino a busto quasi parallelo")
}

private func fallout() -> Move {
    let kn = V3(0, 6.3, 0), x: Float = 17
    func body0(_ a: Float) -> Pose {
        var p = Pose(); p.pitch = a; p.lum = V3(2, 0, 0); p.neck = V3(-4, 0, 0)
        let u = V3(0, cos(rad(a)), sin(rad(a)))
        p.root = kn + u * Dim.th
        p.legs { s in .fk(-u + V3(s * 0.01, 0, 0), d(175), V3(0, -0.35, -1)) }
        return p
    }
    let g0: V3 = { let sh = solve(body0(6)).L.sh; return V3(x, sh.y - 16, sh.z + 24) }()
    let g1: V3 = { let sh = solve(body0(44)).L.sh; let r = Dim.ua + Dim.fa + Dim.grip - 1.5; return V3(x, sh.y + (r + 2.9) * cos(rad(66)), sh.z + (r + 2.9) * sin(rad(66))) }()
    let ay: Float = 232
    let az: Float = ((g1.z * g1.z - g0.z * g0.z) + (g1.y - ay) * (g1.y - ay) - (g0.y - ay) * (g0.y - ay)) / (2 * (g1.z - g0.z))
    let len = (pow(g0.z - az, 2) + pow(g0.y - ay, 2)).squareRoot()
    func pose(_ t: Float) -> Pose {
        var p = body0(lerp(6, 44, t))
        let m = g0 + (g1 - g0) * t, dir = normalize(V3(0, m.y - ay, m.z - az)), g = V3(x, ay + dir.y * len, az + dir.z * len)
        p.arms { s in .grip(V3(s * g.x, g.y, g.z), pole: V3(s * 0.45, -1, -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "suspended_fallout", title: "Fallout alle cinghie", primary: [.addome], secondary: [.spalle], cam: Cam(az: 78, el: 9), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -55, z1: 40); q.highBar(V3(0, ay, az), half: 22, posts: false)
            for s: Float in [1, -1] { let g = k.arm(s).grip; q.cap(V3(g.x, ay, az), g, 0.8); q.cap(g - V3(5, 0, 0), g + V3(5, 0, 0), 1.6) }
            return q },
        rules: [
            Rule("corpo rigido dalle ginocchia alle spalle", nil, 168...180) { angle(shMid($0.s) - hipMid($0.s), mid($0.s.lL.kn, $0.s.lR.kn) - hipMid($0.s)) },
            Rule("braccia flesse davanti al petto in partenza", 0, 45...110) { $0.elbow() },
            Rule("braccia distese in avanti in fondo", 1, 150...180) { $0.elbow() },
            Rule("corpo in diagonale in fondo (gradi dalla verticale)", 1, 38...55) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -4...8) { $0.spine },
            Rule("ginocchia ferme a terra (cm)", nil, -0.3...0.3) { $0.s.lL.kn.y - kn.y + $0.s.lL.kn.z - kn.z },
            Rule("cinghie di lunghezza costante (cm)", nil, -1...1) { length(V3(0, $0.s.L.grip.y - ay, $0.s.L.grip.z - az)) - len },
        ], covers: ["fx_suspended_fallout"], note: "Guida dell'app: in ginocchio, corpo rigido dalle ginocchia alla testa")
}

private func ballLegsCrunch() -> Move {
    let start: Pose = { var p = supine(0, 0, 2); settle(&p); legsDir(&p, 88, 0, toe: 80); return p }()
    let k0 = solve(start)
    let r = (k0.lL.kn.y - 6) / 2, c = V3(0, r, k0.lL.kn.z + r + 7)
    func pose(_ t: Float) -> Pose {
        var p = supine(lerp(0, 8, t), lerp(0, 27, t), lerp(2, 8, t))
        settle(&p); legsDir(&p, 88, 0, toe: 80); handsAtHead(&p)
        return p
    }
    return Move(id: "crunch_legs_on_ball", title: "Crunch con le gambe sulla palla", primary: [.addome], cam: Cam(az: 80, el: 14), rest: 1, frames: 26, pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -85, z1: 95); q.ball(c, r); return q },
        rules: [
            Rule("zona lombare a terra (cm di aria)", nil, -1.6...2.5) { lumbarAir($0) },
            Rule("scapole staccate in cima (cm)", 1, 4...20) { scapAir($0) },
            Rule("flessione della colonna in cima (voluta)", 1, 28...48) { $0.spine },
            Rule("polpacci sulla palla (cm d'aria)", nil, -2...2.5) { o in o.gap(c, r, [G.sL, G.sR]) },
            Rule("ginocchia a circa 90 gradi", nil, 80...105) { kneeMean($0) },
            Rule("mani ai lati della testa (cm dall'orecchio)", nil, 0...9) { length($0.s.L.grip - $0.s.head.pt(V3(8, 13, 0))) },
        ], covers: ["fx_crunch_legs_on_exercise_ball"], note: "Guida dell'app: gambe sulla palla, si sollevano solo le spalle")
}

private func cableTwistCrunch() -> Move {
    let pulley = V3(0, 212, 74)
    func pose(_ t: Float) -> Pose {
        let f = (1 - cos(4 * .pi * t)) / 2, side: Float = t < 0.5 ? 1 : -1
        let tw = side * 30 * f * f
        var p = Pose()
        p.pitch = lerp(12, 42, f); p.lum = V3(lerp(2, 26, f), tw * 0.3, 0); p.tho = V3(lerp(0, 20, f), tw * 0.7, 0); p.neck = V3(lerp(2, 8, f), 0, 0)
        let kn = V3(0, 6, 8), th = d(-80)
        p.root = kn - th * Dim.th
        p.legs { s in .fk(th + V3(s * 0.02, 0, 0), d(176), V3(0, -0.3, -1)) }
        let k = solve(p)
        p.arms { s in .grip(k.head.pt(V3(s * 11.5, 10, 4)), pole: k.chest.dir(V3(s * 0.45, -1, 0.5))) }
        p.grips { _ in k.head.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: "cable_crunch_twist", title: "Crunch ai cavi in ginocchio con torsioni", primary: [.addome], cam: Cam(az: 30, el: 18), rest: 0, frames: 80, loop: true, pose: pose,
        props: { k, _ in var q = Props()
            let knot = k.head.pt(V3(0, 18, 19))
            q.highBar(pulley + V3(0, 4, 0), half: 18, posts: false); q.cable(pulley, knot)
            for s: Float in [-1, 1] { let g = k.arm(s).grip; q.cap(knot, g + k.head.dir(V3(0, 4, 0)), 1.0); q.cap(g + k.head.dir(V3(0, 4, 0)), g - k.head.dir(V3(0, 7, 0)), 1.3) }
            q.mat(z0: -55, z1: 30); return q },
        rules: [
            Rule("bacino fermo (cm di spostamento)", nil, 0...1.5) { length($0.s.pelvis.o - solve(pose(0)).pelvis.o) },
            Rule("flessione della colonna in fondo (voluta)", 0.25, 38...62) { $0.spine },
            Rule("rotazione da un lato in fondo (gradi)", 0.25, 24...45) { abs(twist($0)) },
            Rule("poi dall'altro lato", 0.75, 24...45) { abs(twist($0)) },
            Rule("risalendo in alto nessuna rotazione", 0.5, 0...3) { abs(twist($0)) },
            Rule("mani ferme ai lati della testa (cm)", nil, 0...8) { length($0.s.L.grip - $0.s.head.pt(V3(8, 12, 3))) },
        ], covers: ["fx_kneeling_cable_crunch_with_alternating_oblique_twists"], note: "Guida dell'app: prima flessione, poi rotazione, a lati alterni")
}

private func chestYaw(_ o: O) -> Float { let v = o.s.chest.r.columns.2; return atan2(v.x, v.z) * 180 / .pi }
private func medicineTwist() -> Move {
    func pose(_ t: Float) -> Pose {
        let s0 = sin(2 * .pi * t)
        var p = Pose(); p.stand(half: 23, out: 12, soft: 2.8)
        p.yaw = 28 * s0; p.lum = V3(0, 14 * s0, 0); p.tho = V3(0, 28 * s0, 0); p.neck = V3(0, 0, 0)
        p.legs { s in
            let lift = max(0, -s * s0), a = rad(12 * s + 45 * -s * lift * (s0 > 0 ? -1 : 1) * 0)
            let yaw = a + rad(28 * s0) * lift
            return .ik(V3(s * 23, Dim.ankleY + 0.8 + 7 * lift, -2 * lift), pole: V3(sin(yaw), 0, cos(yaw)), toe: V3(sin(yaw), -0.55 * lift, cos(yaw))) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 11, 14, 59)), pole: k.chest.dir(V3(s, -0.7, 0))) }
        p.grips { _ in k.chest.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: "medicine_ball_twist", title: "Rotazione completa con palla medica", primary: [.addome], secondary: [.spalle], cam: Cam(az: 8, el: 28), rest: 0, frames: 40, loop: true, pose: pose,
        props: { k, _ in var q = Props(); q.ball(mid(k.L.grip, k.R.grip), 11); q.mat(z0: -30, z1: 35); return q },
        rules: [
            Rule("braccia tese in avanti", nil, 145...180) { $0.elbow() },
            Rule("rotazione ampia verso un lato (gradi del torace)", 0.25, 60...80) { abs(chestYaw($0)) },
            Rule("e verso l'altro", 0.75, 60...80) { abs(chestYaw($0)) },
            Rule("l'anca gira insieme (gradi)", 0.25, 20...35) { o in abs(atan2(o.s.pelvis.r.columns.0.z, o.s.pelvis.r.columns.0.x) * 180 / .pi) },
            Rule("si passa dal centro", 0.5, 0...3) { abs(chestYaw($0)) },
            Rule("palla all'altezza delle spalle (cm sotto)", nil, -12...6) { $0.gripC.y - shMid($0.s).y },
            Rule("ginocchia morbide", nil, 140...178) { kneeMean($0) },
        ], covers: ["fx_medicine_ball_full_twist"], feetMove: true, note: "Guida dell'app: anche e piede girano insieme al busto")
}

private func barbellTwist() -> Move {
    let bar = V3(0, 22.5, -10.1)
    func pose(_ t: Float) -> Pose {
        let s0 = sin(2 * .pi * t)
        var p = Pose(); p.root = V3(0, benchY + 13, 0)
        p.lum = V3(0, 4 * s0, 0); p.tho = V3(0, 36 * s0, 0)
        p.legs { s in .ik(V3(s * 20, Dim.ankleY, 34), pole: V3(s * 0.25, 0.3, 1), toe: V3(s * 0.25, 0, 1)) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(bar + V3(s * 40, 0, 0)), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        return p
    }
    return Move(id: "seated_barbell_twist", title: "Torsioni da seduto con bilanciere", primary: [.addome], cam: Cam(az: 18, el: 34), rest: 0, frames: 36, loop: true, pose: pose,
        props: { k, _ in var q = Props(); q.bench(z0: -40, z1: 16, top: benchY); q.barbell(k.chest.pt(bar), axis: k.chest.r.columns.0, half: 80, plate: 16, collar: 65.5); return q },
        rules: [
            Rule("bacino fermo (gradi)", nil, 0...2) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
            Rule("rotazione del busto da un lato", 0.25, 30...48) { abs(twist($0)) },
            Rule("e dall'altro", 0.75, 30...48) { abs(twist($0)) },
            Rule("schiena eretta (gradi dalla verticale)", nil, 0...8) { $0.trunk },
            Rule("asta sui trapezi (cm)", nil, -0.8...0.6) { o in let c = o.s.chest.pt(bar), ax = o.s.chest.r.columns.0; return (-25...25).map { bodyDist(o.b, c + ax * (Float($0) * 0.8), groups: [G.torso]) }.min()! - 1.35 },
            Rule("piedi a terra, ginocchia piegate", nil, 70...110) { kneeMean($0) },
        ], covers: ["fx_seated_barbell_twist"], note: "Guida dell'app: bilanciere dietro le spalle, bacino fermo")
}

private func sitUpBase(_ t: Float, tilt: Float) -> Pose {
    var p = supine(lerp(0, 13, smooth01(t * 1.6)), lerp(0, 18, smooth01(t * 1.6)), lerp(2, 5, t), tilt: tilt * smooth01((t - 0.12) / 0.88))
    settle(&p); feetFlat(&p, dist: 56)
    return p
}

private func pressSitUp() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = sitUpBase(t, tilt: 78)
        let r = Dim.ua + Dim.fa + Dim.grip - 0.2, x: Float = 24
        p.grips { _ in V3(1, 0, 0) }
        for _ in 0..<6 {
            let sh = solve(p).L.sh, dx = x - sh.x, h = (r * r - dx * dx).squareRoot()
            p.arms { s in .grip(V3(s * x, sh.y + h, sh.z), pole: V3(s, -0.3, 0)) }
        }
        return p
    }
    return Move(id: "press_sit_up", title: "Press sit-up", primary: [.addome], secondary: [.spalle], cam: Cam(az: 74, el: 11), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -85, z1: 75); q.barbell(mid(k.L.grip, k.R.grip), half: 62, plate: 12, collar: 45); return q },
        rules: [
            Rule("bilanciere sopra le spalle (cm di scarto avanti/indietro)", nil, -3...3) { $0.gripC.z - shMid($0.s).z },
            Rule("braccia tese", nil, 168...180) { $0.elbow() },
            Rule("seduto in cima (gradi del busto dall'orizzontale)", 1, 70...100) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("schiena a terra in partenza (cm)", 0, -1.6...1.8) { scapAir($0) },
            Rule("ginocchia piegate, piedi a terra", nil, 55...100) { kneeMean($0) },
            Rule("bacino a terra (cm)", nil, -1.8...3) { clearance($0.b, u0: $0.s.pelvis.o.z - 12, u1: $0.s.pelvis.o.z + 8, groups: [G.torso]) },
        ], covers: ["fx_press_sit_up"], note: "Guida dell'app: bilanciere a braccia tese sopra le spalle per tutta la salita")
}

private func otisUp() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = sitUpBase(t, tilt: 78)
        let k = solve(p), e = smooth01((t - 0.45) / 0.55)
        p.arms { s in .grip(k.chest.pt(V3(s * lerp(13, 11, e), lerp(11, 20, e), lerp(19, 50, e))), pole: k.chest.dir(V3(s, -0.8, -0.1))) }
        p.grips { _ in k.chest.dir(V3(0, 1, 0)) }
        return p
    }
    return Move(id: "otis_up", title: "Otis up", primary: [.addome], cam: Cam(az: 70, el: 13), rest: 1, frames: 30, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -85, z1: 75); q.disc(mid(k.L.grip, k.R.grip), axis: k.chest.r.columns.2, r: 12, thick: 2.4); return q },
        rules: [
            Rule("peso contro il petto in partenza (cm dal torace)", 0, 14...24) { $0.onChest($0.gripC).z },
            Rule("peso portato avanti verso le ginocchia in cima (cm)", 1, 40...55) { $0.onChest($0.gripC).z },
            Rule("seduto in cima (gradi del busto)", 1, 70...100) { elev($0.s.chest.pt(V3(0, 20, 0)) - $0.s.pelvis.o) },
            Rule("piedi a terra (cm della caviglia)", nil, 7...9) { anMid($0.s).y },
            Rule("flessione della colonna (voluta)", 1, 22...45) { $0.spine },
            Rule("schiena a terra in partenza (cm)", 0, -1.6...1.8) { scapAir($0) },
        ], covers: ["fx_otis_up"], note: "Guida dell'app: arrotolando fino a sedersi, peso in avanti")
}

private func landmine180() -> Move {
    let pivot = V3(0, 5, 170)
    let len: Float = 180
    func pose(_ t: Float) -> Pose {
        let s0 = sin(2 * .pi * t)
        var p = Pose(); p.stand(half: 20, out: 11, soft: 2.6)
        p.yaw = 20 * s0; p.lum = V3(0, 9 * s0, 0); p.tho = V3(0, 24 * s0, 0)
        p.legs { s in
            let lift = max(0, -s * s0), yaw = rad(12 * s + 30 * s0 * lift)
            return .ik(V3(s * 20, Dim.ankleY + 0.8 + 6 * lift, -2 * lift), pole: V3(sin(yaw), 0, cos(yaw)), toe: V3(sin(yaw), -0.5 * lift, cos(yaw))) }
        // le mani stanno davanti al torace, alla distanza che tiene la barra della sua lunghezza
        let k0 = solve(p)
        var lo: Float = 24, hi: Float = 51 + 3 * (1 - s0 * s0)
        for _ in 0..<22 { let d = (lo + hi) / 2
            if length(k0.chest.pt(V3(0, 11 - 5 * s0 * s0, d)) - pivot) > len { lo = d } else { hi = d } }
        let tip = k0.chest.pt(V3(0, 11 - 5 * s0 * s0, lo)), u = normalize(tip - pivot), ax = k0.chest.r.columns.0
        p.arms { s in .grip(tip - u * 4 + ax * (s * 4), pole: k0.chest.dir(V3(s, -1, 0.15))) }
        p.grips { _ in u }
        return p
    }
    func end(_ o: O) -> V3 { mid(o.s.L.grip, o.s.R.grip) }
    return Move(id: "landmine_180", title: "Rotazioni con landmine", primary: [.addome], secondary: [.spalle], cam: Cam(az: 12, el: 22), rest: 0, frames: 40, loop: true, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -30, z1: 30); let h = mid(k.L.grip, k.R.grip), u = normalize(h - pivot)
            q.cap(pivot, h + u * 20, 1.4); q.disc(h + u * 14, axis: u, r: 12, thick: 2.4); q.box(V3(pivot.x, 2.5, pivot.z), V3(9, 2.5, 9), round: 1); return q },
        rules: [
            Rule("braccia semi tese", nil, 90...165) { $0.elbow() },
            Rule("barra accanto a un fianco (cm di lato)", 0.25, 32...55) { end($0).x },
            Rule("poi accanto all'altro", 0.75, -55 ... -32) { end($0).x },
            Rule("davanti al petto al centro (cm sotto le spalle)", 0, -35...0) { end($0).y - shMid($0.s).y },
            Rule("il busto guida l'arco (gradi del torace)", 0.25, 35...55) { abs(chestYaw($0)) },
            Rule("barra di lunghezza costante (cm)", nil, -5...5) { length(end($0) - pivot) - len },
            Rule("ginocchia morbide", nil, 140...178) { kneeMean($0) },
        ], covers: ["fx_landmine_180s"], feetMove: true, note: "Guida dell'app: il busto guida l'arco e i piedi ruotano")
}

private func ringLSit() -> Move {
    let barY: Float = 75, x: Float = 25, top: Float = 235
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.lum = V3(3, 0, 0); p.tho = V3(3, 0, 0); p.shrug = -2.5; p.neck = V3(-4, 0, 0)
        p.root = V3(0, 90, 0)
        for _ in 0..<10 {
            let k = solve(p), sh = k.L.sh, reach = Dim.ua + Dim.fa + Dim.grip - 0.08, dx = x - sh.x
            p.root.y += barY + (reach * reach - dx * dx - sh.z * sh.z).squareRoot() - sh.y
        }
        legsDir(&p, 2, 2, toe: 22)
        p.arms { s in .grip(V3(s * x, barY, 0), pole: V3(s * 0.3, 0, -1)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "ring_l_sit", title: "L-sit agli anelli", primary: [.addome], secondary: [.tricipiti, .quadricipiti, .spalle], cam: Cam(az: 74, el: 12), frames: 24, pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -40, z1: 95); q.highBar(V3(0, top, 0), half: 30, posts: false)
            for s: Float in [-1, 1] { let c = V3(s * x, barY, 0)
                var prev = c + V3(0, -2, 0) * 0 + V3(0, 0, 9)
                for i in 1...20 { let a = Float(i) / 20 * 2 * .pi, pt = c + V3(0, 9 - 9 * cos(a) , 9 * sin(a))
                    if i > 1 { q.cap(prev, pt, 1.5) } else { q.cap(c, pt, 1.5) }; prev = pt }
                q.cap(prev, c, 1.5)
                q.cap(c + V3(0, 18, 0), V3(s * x, top, 0), 0.8) }
            return q },
        rules: [
            Rule("gambe parallele al pavimento o poco più alte", nil, -5...8) { legElev($0) },
            Rule("ginocchia tese", nil, 172...180) { kneeMean($0) },
            Rule("braccia tese", nil, 170...180) { $0.elbow() },
            Rule("busto eretto: dalla verticale", nil, 0...12) { $0.trunk },
            Rule("spalle basse (cm sotto il neutro)", nil, -4 ... -1) { o in o.onChest(o.s.L.sh).y - 20.5 - 1.2 },
            Rule("anelli vicino ai fianchi (cm di lato dal bacino)", nil, 18...32) { $0.s.L.grip.x - $0.s.pelvis.o.x },
        ], covers: ["ring_l_sit"], note: "Guida dell'app: anelli, gambe tese in avanti")
}

private func internalRotation(_ r: Resist) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.stand(half: 13, out: 8, soft: 2)
        let a = rad(lerp(45, -55, t))
        p.armL = .fk(V3(0.07, -1, 0.2), V3(sin(a), 0.17, cos(a)))
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    let el = solve(pose(0)).L.el, anchorP = V3(110, el.y, 24)
    return Move(id: r == .cable ? "internal_rotation_cable" : "internal_rotation_band", title: r == .cable ? "Rotazione interna ai cavi" : "Intrarotazione con elastico", primary: [.spalle], cam: Cam(az: 12, el: 38), rest: 1, pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -22, z1: 34); let g = k.L.grip
            q.cap(g - V3(0, 6, 0), g + V3(0, 6, 0), 1.5); anchor(&q, r, at: anchorP, to: g); return q },
        rules: [
            Rule("gomito a 90 gradi", nil, 80...100) { $0.elbow(1) },
            Rule("gomito fermo al fianco (cm di spostamento)", nil, 0...1) { length($0.s.L.el - el) },
            Rule("braccio lungo il fianco (gradi dalla verticale)", nil, 0...18) { angle($0.s.L.el - $0.s.L.sh, -UP) },
            Rule("si parte con la mano in fuori (gradi)", 0, 35...55) { o in atan2(o.s.L.wr.x - o.s.L.el.x, o.s.L.wr.z - o.s.L.el.z) * 180 / .pi },
            Rule("si chiude verso la pancia (gradi)", 1, -65 ... -45) { o in atan2(o.s.L.wr.x - o.s.L.el.x, o.s.L.wr.z - o.s.L.el.z) * 180 / .pi },
            Rule("busto fermo (gradi)", nil, 0...2) { angle($0.s.chest.r.columns.0, V3(1, 0, 0)) },
        ], covers: [r == .cable ? "fx_cable_internal_rotation" : "fx_internal_rotation_with_band"], note: "Guida dell'app: gomito al fianco a 90 gradi")
}

let groupMoves: [Move] = [
    crunch(id: "crunch", title: "Crunch a terra", arms: .sides, covers: ["crunch"]),
    reverseCrunch(), bicycle(), crossCrunch(), deadBug(), ballCrunch(), ropeCrunch(.kneeling), machineCrunch(), declineCrunch(),
    sitUp(id: "sit_up", title: "Sit-up", top: 78, covers: ["fx_sit_up"]),
    vUp(),
    plank(), sidePlank(dip: false), reversePlank(), bearPlank(), hollow(rock: false), archHold(), lSit(),
    legRaiseLying(), hanging(.legs), hanging(.knees), parallelKnees(), hanging(.toes),
    russian(.hands), russian(.disc), russian(.kettlebell), chop(down: true, .cable), chop(down: false, .cable), pallof(.cable), pallof(.band), sideBend(), rotaryTorso(),
    rollout(barbell: false), rollout(barbell: true), mountain(), windmill(), wipers(), heelTouch(), scissors(),
    // altre
    chop(down: true, .band), hollow(rock: true), sidePlank(dip: true), plankJack(),
    crunch(id: "crunch_arms_overhead", title: "Crunch con le mani sopra la testa", arms: .overhead, covers: ["fx_crunch_hands_overhead"]),
    crunch(id: "crunch_weighted", title: "Crunch con disco sul petto", arms: .plate, covers: ["fx_weighted_crunches"], cam: Cam(az: 56, el: 30)),
    sitUp(id: "sit_up_three_quarter", title: "Sit-up a tre quarti", top: 45, covers: ["fx_3_4_sit_up"]),
    sideCrunch(), legPullIn(), bottomsUp(), ropeCrunch(.standing),
    // secondo giro
    ballPullIn(), benchLegRaise(), seatedTuck(.behind), seatedTuck(.sides), seatedTuck(.floor), declineReverse(), dragonFlag(), ghdSitUp(),
    suspension(.pike), suspension(.reverse), cableReverse(), cableSeatedCrunch(), pallofRotate(),
    barbellSideBend(), ballSideBend(), buttUps(), frogSitUp(), cocoons(), highKnees(),
    vSit(),
    // terzo giro
    rolloutStanding(), fallout(), ballLegsCrunch(), cableTwistCrunch(), medicineTwist(), barbellTwist(), pressSitUp(), otisUp(),
    landmine180(), ringLSit(), internalRotation(.cable), internalRotation(.band),
]
