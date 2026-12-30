import Foundation
import simd

// Gambe e glutei: famiglie parametriche (squat, affondi, pressa, macchine, ponti, polpacci, esercizi a terra).

let groupMoves: [Move] = gSquats() + gLunges() + gSingles() + gMachines() + gSeated() + gKneeling() + gCalves() + gHips() + gFloor() + gStanding() + gExtra()

// MARK: - aiuti comuni del gruppo

private let gQ: [Mu] = [.quadricipiti], gGF: [Mu] = [.glutei, .femorali]

private func gBody(_ p: Pose) -> Build { var b = Build(); b.body(solve(p)); return b }

/// Faccia di un cuscino piatto a contatto col corpo: `n` = dal cuscino verso il corpo, `c` = centro indicativo.
private func gFace(_ b: Build, _ c: V3, n: V3, up: V3, long: Float, wide: Float = 10, groups: Set<Int32> = [G.torso]) -> V3 {
    let nn = normalize(n), u = perp(up, nn, V3(0, 0, 1)), x = cross(u, nn)
    var off: Float = 60
    for i in 0...8 { for j: Float in [-1, 0, 1] {
        let q = c + u * (long * (Float(i) / 4 - 1)) + x * (wide * j)
        let h = touch(b, from: q - nn * 45, dir: nn, r: 0.2, groups: groups)
        if bodyDist(b, h, groups: groups) < 0.5 { off = min(off, dot(h - c, nn) + 0.2) }
    } }
    return c + nn * off
}
/// Scarto fra corpo e cuscino: negativo = il corpo affonda, positivo = galleggia.
private func gAir(_ o: O, _ face: V3, _ n: V3, up: V3, long: Float, wide: Float = 10, groups: Set<Int32> = [G.torso]) -> Float {
    dot(gFace(o.b, face, n: n, up: up, long: long, wide: wide, groups: groups) - face, normalize(n))
}
/// Punto più basso del corpo sulla verticale data.
private func gLow(_ b: Build, _ x: Float, _ z: Float, _ groups: Set<Int32> = [G.torso, G.head]) -> Float {
    touch(b, from: V3(x, -30, z), dir: V3(0, 1, 0), r: 0.05, groups: groups).y
}
/// Piede con la punta inclinata (`heelUp` gradi) attorno a un punto fisso della suola, a `at` cm dalla caviglia.
private func gFoot(_ pivot: V3, _ heelUp: Float, at: Float = 13, out: Float = 0, side: Float = 1) -> (V3, V3) {
    let a = rad(heelUp), o = rad(out)
    let t = V3(sin(o) * side * cos(a), -sin(a), cos(o) * cos(a))
    let u = perp(V3(0, 1, 0), t, V3(0, 0, 1))
    return (pivot - t * at + u * Dim.ankleY, t)
}
/// Elevazione del braccio rispetto all'orizzontale (gradi).
private func gArmEl(_ o: O, _ s: Float = 1) -> Float { let a = o.s.arm(s), d = normalize(a.el - a.sh); return asin(max(-1, min(1, d.y))) * 180 / .pi }
/// Scarto del ginocchio dal piano anca-caviglia (cm), visto lungo la gamba.
private func gKneeSide(_ o: O, _ s: Float) -> Float {
    let l = o.s.leg(s), a = l.an - l.hip, k = l.kn - l.hip, q = a * (dot(k, a) / dot(a, a))
    return abs((k - q).x)
}
/// Braccio teso verso l'alto con la mano in (x, z).
private func gUp(_ sh: V3, _ x: Float, _ z: Float) -> Arm {
    let r = Dim.ua + Dim.fa + Dim.grip - 0.15, dx = x - sh.x, dz = z - sh.z
    return .grip(V3(x, sh.y + max(0, r * r - dx * dx - dz * dz).squareRoot(), z), pole: V3(x > 0 ? 1 : -1, 0, -0.4))
}
private extension Props {
    /// Guide verticali del multipower, fra le mani e i dischi.
    mutating func gSmith(_ z: Float) {
        for s: Float in [-1, 1] {
            box(V3(s * 58, 102, z - 3.5), V3(1.8, 102, 1.8), round: 0.6)
            box(V3(s * 58, 2, z), V3(3, 2, 30), round: 0.8)
        }
    }
    /// Anello elastico attorno alle due gambe, `d` cm sotto l'anca lungo la coscia (oltre la coscia: stinco).
    mutating func gBand(_ k: Skel, _ b: Build, _ d: Float) {
        func c(_ l: LegS) -> V3 { d <= Dim.th ? lerp(l.hip, l.kn, d / Dim.th) : lerp(l.kn, l.an, (d - Dim.th) / Dim.sh) }
        let a = c(k.lL), e = c(k.lR), x = normalize(a - e)
        let ax = d <= Dim.th ? normalize(k.lL.kn - k.lL.hip) : normalize(k.lL.an - k.lL.kn)
        let z = normalize(cross(x, ax))
        let grp: Set<Int32> = d <= Dim.th ? [G.tL, G.tR] : [G.sL, G.sR]
        var pts: [V3] = []
        for (cc, s) in [(a, Float(1)), (e, Float(-1))] {
            for i in 0...6 {
                let an = rad(Float(i) * 30)
                let dir = s > 0 ? (z * cos(an) + x * sin(an)) : (-z * cos(an) - x * sin(an))
                pts.append(touch(b, from: cc + dir * 16, dir: -dir, r: 1.0, groups: grp) + dir * 0.1)
            }
        }
        let l = label()
        for i in 0..<pts.count { cap(pts[i], pts[(i + 1) % pts.count], 0.9, label: l) }
    }
}

// MARK: - squat

private enum GHold { case frank, ohKB, sandbag, back, front, goblet, sides, air, zercher, overhead, kbHang, chestKB, bandSh, cable, trx, rack2kb, plie, hackBar }

private func gSquat(_ id: String, _ title: String, _ hold: GHold, covers: [String], half: Float = 18, out: Float = 22,
                    bottom: Float = 43.5, pitch: Float = 40, trunk: ClosedRange<Float> = 25...45, shin: ClosedRange<Float> = 15...38,
                    thigh: ClosedRange<Float> = -6...6, smith: Bool = false, box: Bool = false, kg: Float = 60, smithZ: Float = -5, chair: Bool = false,
                    primary: [Mu] = gQ, secondary: [Mu] = gGF, note: String = "Tecnica comune, fonte non letta") -> Move {
    let backBar = V3(0, 22.5, -9.9)
    var stand = Pose(); stand.stand()
    let st = solve(stand), sb = gBody(stand)
    let fy = st.chest.r.transpose * (touchBar(sb, from: st.chest.pt(V3(0, 40, 7.6)), dir: V3(0, -1, 0), half: 12) - st.chest.o)
    let frontBar = V3(0, fy.y, 7.6), zBar = V3(0, 1.5, 16)
    let yTop = min(Dim.hipY - 2, (84.3 * 84.3 - (half - Dim.hipX) * (half - Dim.hipX)).squareRoot() + Dim.ankleY - 0.5)
    func arms(_ p: inout Pose, _ t: Float) {
        let k = solve(p)
        switch hold {
        case .back:
            let b = k.chest.pt(backBar)
            p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
            p.grips { _ in V3(1, 0, 0) }
        case .frank:
            p.arms { s in .fk(dirS(97, out: 2, side: s), dirS(96, out: -1, side: s)) }
            p.grips { _ in V3(1, 0, 0) }
        case .ohKB:
            p.armR = gUp(k.arm(-1).sh, -20, 3)
            let a = k.arm(1).sh
            let open = rad(lerp(8.4, 38, smooth01(t)))      // scendendo il braccio libero si apre di lato, fuori dalla coscia
            p.armL = .grip(a + V3(sin(open), -cos(open), 0.03) * 61.7, pole: V3(0.3, 0, -1))
            p.gripAxisR = V3(1, 0, 0); p.gripAxisL = V3(0, 0, 1)
        case .front:
            p.arms { s in .palm(k.chest.pt(V3(s * 23, frontBar.y + 7.2, 7.2)), pole: k.chest.dir(V3(s * 0.3, 0.1, 1)), hand: k.chest.dir(V3(0, -0.95, 0.33))) }
            p.grips { _ in V3(1, 0, 0) }
        case .zercher:
            p.arms { s in .fk(k.chest.dir(V3(s * -0.02, -0.83, 0.56)), k.chest.dir(V3(s * -0.2, 0.85, 0.45))) }
            p.grips { s in V3(0.3, 0, s * 1) }
        case .overhead:
            p.arms { s in gUp(k.arm(s).sh, s * 54, 4.5) }
            p.grips { _ in V3(1, 0, 0) }
        case .goblet:
            p.arms { s in .grip(k.chest.pt(V3(s * 5.5, 12, 19)), pole: V3(s * 0.25, -1, 0.1)) }
            p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        case .chestKB:
            p.arms { s in .grip(k.chest.pt(V3(s * 5.5, 12, 19)), pole: V3(s * 0.25, -1, 0.1)) }
            p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        case .sides:
            p.arms { s in let a = k.arm(s).sh
                return .grip(V3(s * max(27, half + 13), a.y - 61.7, a.z + 1), pole: V3(s * 0.3, 0, -1)) }
            p.grips { _ in V3(0, 0, 1) }
        case .kbHang:
            p.arms { s in let a = k.arm(s).sh
                return .grip(V3(s * 4.5, a.y - 57.3, a.z + 18), pole: V3(s * 0.6, 0, -1)) }
            p.grips { _ in V3(1, 0, 0) }
        case .bandSh:
            p.arms { s in .grip(k.chest.pt(V3(s * 30, 20.3, 12)), pole: V3(s * 0.3, -1, 0.3)) }
            p.grips { _ in V3(1, 0, 0) }
        case .cable:
            p.arms { s in .grip(k.chest.pt(V3(s * 5.5, 12, 19)), pole: V3(s * 0.25, -1, 0.1)) }
            p.grips { _ in V3(1, 0, 0) }
        case .trx:
            p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 17, a.y - 11, a.z + 57), pole: V3(s * 0.5, -1, 0)) }
            p.grips { _ in V3(0, 1, 0) }
        case .rack2kb:
            p.arms { s in .grip(k.chest.pt(V3(s * 9, 20.2, 19)), pole: k.chest.dir(V3(s * -0.45, -1, 0.85))) }
            p.grips { s in k.chest.dir(V3(0.35 * s, -0.2, 1)) }
        case .plie:
            p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 4.5, a.y - 57, a.z + 17), pole: V3(s * 0.6, 0, -1)) }
            p.grips { _ in V3(1, 0, 0) }
        case .hackBar:
            p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 24, a.y - 60.3, a.z - 12), pole: V3(s * 0.3, 0, -1)) }
            p.grips { _ in V3(1, 0, 0) }
        case .sandbag:
            p.arms { s in .grip(k.chest.pt(V3(s * 11, 3, 27)), pole: V3(s, -0.8, 0)) }
            p.grips { _ in V3(0, 0, 1) }
        case .air:
            p.arms { s in .fk(dirS(lerp(3, 88, t), out: lerp(8, 2, t), side: s), dirS(lerp(12, 90, t), out: lerp(3, 0, t), side: s)) }
        }
    }
    func barAt(_ s: Skel) -> V3? {
        switch hold {
        case .back: return s.chest.pt(backBar)
        case .front, .frank: return s.chest.pt(frontBar)
        case .zercher: return s.chest.pt(zBar)
        case .overhead: return (s.L.grip + s.R.grip) / 2
        default: return nil
        }
    }
    let loadFn: ((Skel) -> V3)? = hold == .back ? { $0.chest.pt(backBar) } : hold == .front || hold == .frank ? { $0.chest.pt(frontBar) } : hold == .zercher ? { $0.chest.pt(zBar) } : nil
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.plant(half: half, out: out)
        p.pitch = lerp(3, pitch, t); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-1, -pitch * 0.6, t), 0, 0)
        p.root = V3(0, lerp(yTop, bottom, t), -4 * t)
        for _ in 0..<16 {
            arms(&p, t)
            let s = solve(p)
            if hold == .trx { p.root.z = -22 * t }
            else if hold == .hackBar { p.root.z = 4 - 18.5 * t }
            else if smith { p.root.z += (smithZ - barAt(s)!.z) * 0.9 }
            else if hold == .overhead { p.root.z += (3.0 - (s.L.sh.z + s.R.sh.z) / 2) * 0.9 }
            else if hold == .back || hold == .front || hold == .frank { p.root.z += (4.5 - barAt(s)!.z) * 0.9 }
            else { let o = O(s: s, b: Build(), p: Props(), t: t); p.root.z += ((hold == .bandSh ? 6.5 : 4.5) - o.com(hold == .air ? 0 : kg, barAt(s) ?? o.gripC).z) * 0.9 }
        }
        arms(&p, t)
        return p
    }
    // box o panca: la superficie sta sotto i glutei nel punto più basso
    let endS = solve(pose(1)), endB = gBody(pose(1))
    let seatZ = endS.pelvis.pt(V3(0, -2, -5)).z
    let seatTop = box ? gFace(endB, V3(0, bottom - 11, seatZ), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 12, wide: 8, groups: [G.torso, G.tL, G.tR]).y + 0.4 : 0
    var rules: [Rule] = [
        Rule("coscia circa parallela (gradi; positivo = anca sotto il ginocchio)", 1, thigh) { $0.thigh() },
                Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("busto dalla verticale in basso", 1, trunk) { $0.trunk },
        Rule("stinco dalla verticale in basso", 1, shin) { $0.shin() },
        Rule("ginocchia quasi tese in piedi", 0, 155...180) { $0.knee() }
    ]
    if half > 24 { rules += [Rule("ginocchia in linea con le punte in basso", 1, 0...9) { $0.kneeTrack() }, Rule("ginocchia in linea con le punte a tre quarti", 0.8, 0...14) { $0.kneeTrack() }] }
    else { rules.append(Rule("ginocchia in linea con le punte", nil, 0...9) { $0.kneeTrack() }) }
    switch hold {
    case .back:
        rules += [Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) },
                  Rule("asta sopra il mesopiede (cm dalla caviglia)", nil, smith ? -6 ... -4 : 3...6) { $0.s.chest.pt(backBar).z },
                  Rule("presa / larghezza spalle", nil, 1.4...2) { $0.gripWidth }]
    case .front:
        rules += [Rule("asta sulle spalle davanti (cm)", nil, -0.7...0.6) { barGap($0.b, $0.s.chest.pt(frontBar)) },
                  Rule("mani sull'asta (cm)", nil, 0...3) { length(V3(0, $0.gripC.y - $0.s.chest.pt(frontBar).y, $0.gripC.z - $0.s.chest.pt(frontBar).z)) },
                  Rule("gomiti alti: braccio rispetto all'orizzontale (gradi)", nil, -32...30) { gArmEl($0) },
                  Rule(smith ? "asta guidata, ferma sulla verticale (cm)" : "asta sopra il mesopiede (cm dalla caviglia)", nil, smith ? (smithZ - 1)...(smithZ + 1) : 3...6) { $0.s.chest.pt(frontBar).z }]
    case .frank:
        rules += [Rule("asta sulle spalle davanti (cm)", nil, -0.7...0.6) { barGap($0.b, $0.s.chest.pt(frontBar)) },
                  Rule("braccia tese in avanti", nil, 165...180) { $0.elbow() },
                  Rule("braccia orizzontali (gradi)", nil, -10...15) { gArmEl($0) },
                  Rule("le mani non toccano la sbarra (cm)", nil, 20...60) { length(V3(0, $0.gripC.y - $0.s.chest.pt(frontBar).y, $0.gripC.z - $0.s.chest.pt(frontBar).z)) },
                  Rule("asta sopra il mesopiede (cm dalla caviglia)", nil, 3...6) { $0.s.chest.pt(frontBar).z }]
    case .ohKB:
        rules += [Rule("braccio del peso teso", nil, 165...180) { $0.elbow(-1) },
                  Rule("peso sopra la testa (cm)", nil, 4...45) { $0.s.R.grip.y - $0.s.head.pt(V3(0, 26, 0)).y },
                  Rule("braccio verticale (gradi)", nil, 0...14) { angle($0.s.R.grip - $0.s.R.sh, V3(0, 1, 0)) },
                  Rule("altro braccio lungo il fianco, teso", nil, 160...180) { $0.elbow(1) }]
    case .zercher:
        rules += [Rule("asta nell'incavo dei gomiti (cm)", nil, 0...7) { let e = ($0.s.L.el + $0.s.R.el) / 2, b = $0.s.chest.pt(zBar); return length(V3(0, b.y - e.y, b.z - e.z)) },
                  Rule("gomito flesso attorno all'asta", nil, 40...90) { $0.elbow() }]
    case .overhead:
        rules += [Rule("braccia tese", nil, 165...180) { $0.elbow() },
                  Rule("asta sopra il mesopiede (cm dalla caviglia)", nil, 2...7) { $0.gripC.z },
                  Rule("asta sopra la testa (cm)", nil, 8...60) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y },
                  Rule("presa larga / spalle", nil, 2.2...3) { $0.gripWidth }]
    case .goblet, .chestKB:
        rules += [Rule("mani davanti allo sterno (altezza sul torace, cm)", nil, 8...16) { $0.onChest($0.gripC).y },
                  Rule("mani vicine al petto (cm avanti)", nil, 14...22) { $0.onChest($0.gripC).z },
                  Rule("gomiti sotto le mani (cm)", nil, 3...40) { $0.gripC.y - ($0.s.L.el.y + $0.s.R.el.y) / 2 }]
    case .sides:
        rules += [Rule("braccia tese lungo i fianchi", nil, 165...180) { $0.elbow() },
                  Rule("braccia verticali (gradi)", nil, 0...14) { angle($0.s.L.grip - $0.s.L.sh, V3(0, -1, 0)) }]
    case .kbHang:
        rules += [Rule("braccia tese", nil, 155...180) { $0.elbow() },
                  Rule("mani al centro fra le gambe (cm dalla mezzeria)", nil, 3...7) { abs($0.s.L.grip.x) },
                  Rule("kettlebell da terra (cm)", 1, 0...45) { $0.gripC.y - 26 }]
    case .bandSh:
        rules += [Rule("mani all'altezza delle spalle (cm dalla spalla)", nil, -8...8) { $0.gripC.y - ($0.s.L.sh.y + $0.s.R.sh.y) / 2 },
                  Rule("mani fuori dalle spalle / larghezza spalle", nil, 1...1.6) { $0.gripWidth }]
    case .cable:
        rules += [Rule("maniglia al petto (altezza sul torace, cm)", nil, 8...16) { $0.onChest($0.gripC).y },
                  Rule("gomiti bassi, sotto le mani (cm)", nil, 3...40) { $0.gripC.y - ($0.s.L.el.y + $0.s.R.el.y) / 2 }]
    case .trx:
        rules += [Rule("braccia quasi tese, solo per equilibrio", nil, 130...180) { $0.elbow() },
                  Rule("mani davanti al petto (cm avanti alle spalle)", nil, 35...60) { $0.gripC.z - ($0.s.L.sh.z + $0.s.R.sh.z) / 2 }]
    case .rack2kb:
        rules += [Rule("pugni all'altezza delle clavicole (cm rispetto alle spalle)", nil, -8...0) { $0.gripC.y - ($0.s.L.sh.y + $0.s.R.sh.y) / 2 },
                  Rule("pugni vicini allo sterno (cm dalla mezzeria)", nil, 6...13) { abs($0.s.L.grip.x) },
                  Rule("polsi dritti (gradi fra avambraccio e mano)", nil, 0...25) { o in let a = normalize(o.s.L.wr - o.s.L.el), h = normalize(o.s.L.grip - o.s.L.wr); return acos(max(-1, min(1, dot(a, h)))) * 180 / .pi },
                  Rule("gomiti stretti (cm dalla mezzeria)", nil, 8...23) { abs($0.s.L.el.x) },
                  Rule("gomiti bassi, sotto i pugni (cm)", nil, 8...40) { $0.gripC.y - ($0.s.L.el.y + $0.s.R.el.y) / 2 },
                  Rule("gomiti in avanti rispetto al busto (cm davanti alle spalle)", nil, 0...22) { $0.onChest($0.s.L.el).z - $0.onChest($0.s.L.sh).z },
                  Rule("palla appoggiata sull'avambraccio (cm fra palla e asse dell'avambraccio)", nil, 8...13.5) { o in
                    let c = o.s.L.grip + o.s.chest.dir(V3(0.88, -0.45, -0.12)) * 16
                    return (0...10).map { length(lerp(o.s.L.el, o.s.L.wr, Float($0) / 10) - c) }.min()! }]
    case .plie:
        rules += [Rule("braccia tese", nil, 155...180) { $0.elbow() },
                  Rule("mani al centro fra le gambe (cm dalla mezzeria)", nil, 3...7) { abs($0.s.L.grip.x) },
                  Rule("manubrio sospeso, non tocca terra (cm)", 1, 2...45) { $0.gripC.y - 22 }]
    case .hackBar:
        rules += [Rule("braccia tese dietro le gambe", nil, 160...180) { $0.elbow() },
                  Rule("mani dietro le spalle (cm)", nil, 6...20) { ($0.s.L.sh.z + $0.s.R.sh.z) / 2 - $0.gripC.z },
                  Rule("asta dietro le gambe, dischi sopra il pavimento (cm dell'asta)", 1, 16...50) { $0.gripC.y }]
    case .sandbag:
        rules += [Rule("sacco stretto al petto: mani davanti al torace (cm avanti)", nil, 20...32) { $0.onChest($0.gripC).z },
                  Rule("mani sotto il sacco (altezza sul torace, cm)", nil, 0...8) { $0.onChest($0.gripC).y }]
    case .air:
        rules += [Rule("braccia avanti in basso (gradi)", 1, -8...12) { gArmEl($0) },
                  Rule("gomiti distesi", nil, 160...180) { $0.elbow() }]
    }
    if box { rules.append(Rule("glutei toccano l'appoggio in basso (cm)", 1, -1...0.8) { gAir($0, V3(0, seatTop, seatZ), V3(0, 1, 0), up: V3(0, 0, 1), long: 12, wide: 8, groups: [G.torso, G.tL, G.tR]) }) }
    let cam: Cam = hold == .overhead ? Cam(az: 38, el: 8) : box ? Cam(az: 62, el: 10) : Cam(az: 45, el: 10)
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: cam, rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            switch hold {
            case .back, .front, .zercher, .overhead, .frank: q.barbell(barAt(k)!, half: 80, collar: 65.5)
            case .ohKB: q.kettlebell(k.R.grip, down: V3(0, -0.55, -0.83), axis: V3(1, 0, 0), r: 8)
            case .goblet, .chestKB: q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(V3(0, -1, 0.05)), axis: V3(1, 0, 0))
            case .kbHang: q.kettlebell((k.L.grip + k.R.grip) / 2)
            case .sides: q.dumbbells(k)
            case .air: break
            case .sandbag: q.cyl(k.chest.pt(V3(-19, 12, 21)), k.chest.pt(V3(19, 12, 21)), 9, round: 5)
            case .bandSh:
                for s: Float in [-1, 1] { let h = k.arm(s).grip, f = k.leg(s).an; q.cap(h, V3(f.x + s * 11, 1, 5), 0.9); q.cap(V3(f.x + s * 11, 1, 5), V3(f.x, 0.8, 7), 0.9) }
            case .cable:
                let g = (k.L.grip + k.R.grip) / 2, pl = V3(0, 9, 78)
                q.pulley(pl, column: V3(0, 0, 84), height: 130); q.cable(pl, g); q.cap(k.L.grip + V3(3, 0, 0), k.R.grip - V3(3, 0, 0), 1.35)
            case .trx:
                for s: Float in [-1, 1] { let h = k.arm(s).grip; q.cap(h, V3(0, 222, 128), 0.8); q.cap(h - V3(0, 4, 0), h + V3(0, 4, 0), 1.6) }
                q.box(V3(0, 111, 132), V3(3, 111, 3), round: 1); q.box(V3(0, 2, 132), V3(22, 2, 16), round: 0.8)
            case .rack2kb:
                for s: Float in [-1, 1] { q.kettlebell(k.arm(s).grip, down: k.chest.dir(V3(s * 0.88, -0.45, -0.12)), axis: k.arm(s).hand.r.columns.0, r: 8.5) }
            case .plie: q.dumbbell((k.L.grip + k.R.grip) / 2 - V3(0, 10, 0), axis: V3(0, 1, 0), half: 13, r: 7)
            case .hackBar: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, collar: 65.5)
            }
            if smith { q.gSmith(smithZ) }
            if box && !chair { q.box(V3(0, seatTop / 2, seatZ - 8), V3(19, seatTop / 2, 15), round: 1.5) }
            if chair {
                q.box(V3(0, seatTop - 2.5, seatZ - 8), V3(21, 2.5, 17), round: 1.5)
                for x: Float in [-19, 19] {
                    q.cap(V3(x, 0, seatZ + 6), V3(x, seatTop - 3, seatZ + 6), 2.2)
                    q.cap(V3(x, 0, seatZ - 23), V3(x, seatTop + 46, seatZ - 27), 2.2)
                }
                q.box(V3(0, seatTop + 37, seatZ - 26), V3(19, 9, 2.2), round: 1.4)
            }
            return q
        },
        rules: rules, covers: covers, load: smith || hold == .trx || hold == .cable ? nil : hold == .air || hold == .bandSh ? 0 : kg, loadAt: loadFn, note: note + ". Limite della coscia corretto dopo la prima misura: il segno era invertito")
}

private func gSquats() -> [Move] {
    var m: [Move] = []
    m.append(gSquat("squat_back", "Squat con bilanciere", .back, covers: ["fx_speed_squats"]))
    m.append(gSquat("squat_bodyweight", "Squat a corpo libero", .air, covers: ["air_squat"], pitch: 38, kg: 0))
    m.append(gSquat("squat_front", "Front squat", .front, covers: ["front_squat", "fx_front_squat_clean_grip"], half: 17, out: 20, pitch: 22, trunk: 10...30, shin: 22...42))
    m.append(gSquat("squat_goblet", "Goblet squat", .goblet, covers: ["goblet_squat"], half: 21, out: 28, pitch: 26, trunk: 10...32, shin: 18...40, kg: 20))
    m.append(gSquat("squat_dumbbell", "Squat con manubri", .sides, covers: ["fx_dumbbell_squat"], half: 14, out: 14, pitch: 41, trunk: 25...45, kg: 30))
    m.append(gSquat("squat_smith", "Squat al multipower", .back, covers: ["fx_smith_machine_squat"], pitch: 34, trunk: 15...36, shin: 5...32, smith: true))
    m.append(gSquat("squat_box", "Box squat", .back, covers: ["fx_box_squat", "fx_speed_box_squat"],
                    half: 30, out: 30, bottom: 48, pitch: 53, trunk: 35...55, shin: 0...14, box: true, primary: [.quadricipiti, .glutei], secondary: [.femorali]))
    m.append(gSquat("squat_narrow", "Squat a piedi stretti", .back, covers: ["fx_narrow_stance_squats"], half: 9, out: 8, pitch: 44, trunk: 30...50, shin: 20...42))
    m.append(gSquat("squat_wide", "Squat a piedi larghi", .back, covers: ["fx_wide_stance_barbell_squat"], half: 31, out: 32, bottom: 45.5, pitch: 40, trunk: 25...48, shin: 5...30, primary: [.quadricipiti, .glutei], secondary: [.femorali]))
    m.append(gSquat("squat_bench_barbell", "Squat alla panca con bilanciere", .back, covers: ["fx_barbell_squat_to_a_bench"], box: true))
    m.append(gSquat("squat_bench_front", "Front squat alla panca", .front, covers: ["fx_front_barbell_squat_to_a_bench"], half: 17, out: 20, pitch: 22, trunk: 10...30, shin: 22...42, box: true))
    m.append(gSquat("squat_bench_dumbbell", "Squat alla panca con manubri", .sides, covers: ["fx_dumbbell_squat_to_a_bench"], half: 14, out: 14, pitch: 41, trunk: 25...45, box: true, kg: 30))
    m.append(gSquat("squat_sumo_kettlebell", "Squat sumo con kettlebell", .kbHang, covers: ["kb_sumo_squat"], half: 32, out: 35, bottom: 47, pitch: 31, trunk: 8...33, shin: 0...28, kg: 24, primary: [.quadricipiti, .glutei], secondary: [.femorali]))
    m.append(gSquat("squat_zercher", "Zercher squat", .zercher, covers: ["fx_zercher_squats"], half: 22, out: 28, pitch: 30, trunk: 18...42, shin: 15...40))
    m.append(gSquat("squat_olympic", "Squat olimpico", .back, covers: ["fx_olympic_squat"], half: 19, out: 28, bottom: 29, pitch: 38, trunk: 25...45, shin: 28...48, thigh: 12...35))
    m.append(gSquat("squat_overhead", "Squat con bilanciere sopra la testa", .overhead, covers: ["fx_overhead_squat"], half: 22, out: 28, pitch: 28, trunk: 15...40, shin: 20...42, kg: 30, secondary: [.glutei, .spalle]))
    m.append(gSquat("squat_band", "Squat con elastico", .bandSh, covers: ["band_squat"], pitch: 38))
    m.append(gSquat("squat_cable", "Squat al cavo basso", .cable, covers: ["cable_squat"], half: 19, out: 24, pitch: 30, trunk: 15...38, shin: 15...40))
    m.append(gSquat("squat_trx", "Squat alle cinghie", .trx, covers: ["trx_squat"], half: 17, out: 20, pitch: 25, trunk: 10...35, shin: 5...35))
    m.append(gSquat("squat_front_kettlebells", "Front squat con due kettlebell", .rack2kb, covers: ["fx_front_squats_with_two_kettlebells"], half: 19, out: 24, pitch: 25, trunk: 10...32, shin: 18...40, kg: 32))
    m.append(gSquat("squat_plie_dumbbell", "Squat plié con manubrio", .plie, covers: ["fx_plie_dumbbell_squat"], half: 32, out: 35, bottom: 47, pitch: 31, trunk: 8...33, shin: 0...28, kg: 20, primary: [.quadricipiti, .glutei], secondary: [.femorali]))
    m.append(gSquat("squat_hack_barbell", "Hack squat con bilanciere", .hackBar, covers: ["fx_barbell_hack_squat"], half: 14, out: 14, bottom: 39, pitch: 32, trunk: 10...35, shin: 25...45, kg: 40))
    m.append(gSquat("squat_front_smith", "Front squat al multipower", .front, covers: ["smith_squat_front"], half: 17, out: 20, pitch: 22, trunk: 8...30, shin: 5...35, smith: true, smithZ: 1))
    m.append(gSqLoaded("squat_box_bands", "Box squat con elastici", how: 1, covers: ["fx_box_squat_with_bands"], box: true))
    m.append(gSqLoaded("squat_box_chains", "Box squat con catene", how: 0, covers: ["fx_box_squat_with_chains"], box: true))
    m.append(gSqLoaded("squat_box_bands_reverse", "Box squat con elastici dall'alto", how: 2, covers: ["fx_reverse_band_box_squat"], box: true))
    m.append(gSqLoaded("squat_bands", "Squat con elastici", how: 1, covers: ["fx_squat_with_bands"]))
    m.append(gSqLoaded("squat_chains", "Squat con catene", how: 0, covers: ["fx_squat_with_chains"]))
    m.append(gSqLoaded("squat_bands_reverse", "Squat con elastici dall'alto", how: 2, covers: ["fx_reverse_band_power_squat"]))
    m.append(gSquat("squat_frankenstein", "Frankenstein squat", .frank, covers: ["fx_frankenstein_squat"], half: 17, out: 20, pitch: 20, trunk: 8...28, shin: 22...44, kg: 40))
    m.append(gSquat("squat_chair", "Squat alla sedia", .air, covers: ["fx_chair_squat"], half: 16, out: 16, pitch: 46, trunk: 32...52, shin: 5...38, box: true, kg: 0, chair: true))
    m.append(gSquat("squat_overhead_kettlebell_one_arm", "Squat con kettlebell sopra la testa a un braccio", .ohKB, covers: ["fx_one_arm_overhead_kettlebell_squats"], half: 21, out: 30, bottom: 41, pitch: 33, trunk: 12...36, shin: 20...46, thigh: -8...6, kg: 16))
    return m
}

/// Squat con bilanciere piu' resistenza visibile: 0 catene appese, 1 elastici dal pavimento, 2 elastici dal rack.
private func gSqLoaded(_ id: String, _ title: String, how: Int, covers: [String], box: Bool = false) -> Move {
    var m = box ? gSquat(id, title, .back, covers: covers, half: 30, out: 30, bottom: 48, pitch: 53, trunk: 35...55, shin: 0...14, box: true, primary: [.quadricipiti, .glutei], secondary: [.femorali])
                : gSquat(id, title, .back, covers: covers)
    let inner = m.props
    let z0 = ((solve(m.pose(0)).L.grip + solve(m.pose(0)).R.grip) / 2).z
    m.props = { k, t in
        var q = inner(k, t)
        let g = (k.L.grip + k.R.grip) / 2
        for s: Float in [1, -1] {
            let end = V3(g.x + s * 56, g.y, g.z)
            switch how {
            case 0:
                var d: Float = 2.5, i = 0
                while d < 172 {
                    let drop = end.y - 1.2 - d
                    let at = drop >= 0 ? V3(end.x, end.y - d, end.z) : V3(end.x + s * min(-drop, 24), 1.4, end.z + (-drop > 24 ? min(-drop - 24, 60) : 0))
                    q.torus(at, axis: i % 2 == 0 ? V3(1, 0, 0) : V3(0, 0, 1), 2.6, 0.8)
                    d += 4.2; i += 1
                }
            case 1:
                q.cable(V3(end.x, 4, z0), end)
                q.box(V3(end.x, 2, z0), V3(4, 2, 10), round: 0.8)
            default:
                let post = z0 - 48, top = V3(end.x, 218, z0)
                q.cap(top, end, 1.5)
                let f = q.label()
                q.box(V3(s * 60, 111, post), V3(3, 111, 3), round: 0.8, label: f)
                q.cap(V3(s * 60, 221, post), top + V3(0, 3, 0), 2.4, label: f)
                q.box(V3(s * 60, 2.2, post), V3(10, 2.2, 22), round: 0.8, label: f)
            }
        }
        return q
    }
    return m
}

// MARK: - affondi e squat a una gamba in appoggio

private enum GStep { case split, reverse, forward, walk, bulgarian }
private enum GCarry { case body, dumbbells, bar, smith, overhead, goblet }

private func gLunge(_ id: String, _ title: String, _ step: GStep, _ carry: GCarry, covers: [String], strap: Bool = false) -> Move {
    let backBar = V3(0, 22.5, -9.9), x: Float = 10
    let L: Float = 84.5
    // stato della gamba: caviglia, punta, verso del ginocchio
    typealias F = (an: V3, toe: V3, pole: V3)
    func flat(_ s: Float, _ z: Float, _ lift: Float = 0) -> F { (V3(s * x, Dim.ankleY + lift, z), V3(s * 0.1, 0, 1), V3(s * 0.08, 0, 1)) }
    func rear(_ s: Float, _ pz: Float, _ heel: Float, _ lift: Float, _ h: Float) -> F {
        let (a, t) = gFoot(V3(s * x, min(1, heel / 20) + lift, pz), heel, at: 15.5)
        return (a, t, lerp(V3(s * 0.08, 0, 1), V3(s * 0.08, -1, 0.8), h))
    }
    struct S { var hip: V3, pitch: Float, left: F, right: F }
    func down(_ t: Float, _ front: Float, forward: Bool) -> S {   // da in piedi a in affondo
        let h = smooth01(t)
        let y = lerp(Dim.hipY - 1.1, 54, smooth01(t / 0.75)), pitch = lerp(3, 7, h)
        let f: F, r: F, z: Float
        if forward {
            let s = smooth01(t / 0.55)
            f = flat(front, lerp(0, L, s), 13 * sin(.pi * s))
            r = rear(-front, 15.5, 55 * smooth01((t - 0.2) / 0.8), 0, h)
            z = lerp(0, L - 43.5, smooth01(t / 0.9))
        } else {
            let s = smooth01(t / 0.55)
            f = flat(front, 0)
            r = rear(-front, lerp(15.5, -82.4, s), 55 * smooth01(t / 0.7), 12 * sin(.pi * s), h)
            z = lerp(0, -43.5, smooth01(t / 0.9))
        }
        return S(hip: V3(0, y, z), pitch: pitch, left: front > 0 ? f : r, right: front > 0 ? r : f)
    }
    func state(_ t: Float) -> S {
        switch step {
        case .split:
            let zf: Float = 43.5
            return S(hip: V3(0, lerp(80, 54, t), 0), pitch: lerp(3, 7, t), left: flat(1, zf), right: rear(-1, zf - 82.4, lerp(38, 55, t), 0, 1))
        case .bulgarian:
            let top: Float = 42, a = V3(-x, top + 4.4, -47)
            return S(hip: V3(0, lerp(81, 51.5, t), 0), pitch: lerp(4, 14, t), left: flat(1, 36),
                     right: (a, normalize(V3(0, -0.12, -1)), V3(-0.08, -1, 0.5)))
        case .reverse: return down(t, 1, forward: false)
        case .forward: return down(t, 1, forward: true)
        case .walk:
            let half = t < 0.5 ? Float(0) : 1, front: Float = half == 0 ? 1 : -1
            let v = (t - half * 0.5) * 2
            var s: S
            if v < 0.55 { s = down(v / 0.55, front, forward: true) }
            else {
                let w = (v - 0.55) / 0.45, u = smooth01((w - 0.25) / 0.75), h = 1 - smooth01(w)
                let f = flat(front, L)
                let r = rear(-front, lerp(15.5, L + 15.5, u), 55 * (1 - u), 14 * sin(.pi * u), h)
                s = S(hip: V3(0, lerp(54, Dim.hipY - 1.1, smooth01(w)), lerp(L - 43.5, L, smooth01(w))), pitch: lerp(7, 3, smooth01(w)), left: front > 0 ? f : r, right: front > 0 ? r : f)
            }
            // come sul nastro: il bacino resta al centro, il terreno scorre
            let dz = s.hip.z; s.hip.z = 0; s.left.an.z -= dz; s.right.an.z -= dz
            return s
        }
    }
    func pose(_ t: Float) -> Pose {
        let s = state(t)
        var p = Pose()
        p.root = s.hip; p.pitch = s.pitch; p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-s.pitch * 0.6, 0, 0)
        p.legL = .ik(s.left.an, pole: s.left.pole, toe: s.left.toe)
        p.legR = .ik(s.right.an, pole: s.right.pole, toe: s.right.toe)
        let k = solve(p)
        switch carry {
        case .body:
            p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 7, 5)), pole: V3(s, 0, -0.5)) }
            p.grips { s in V3(0.3, 1, 0) }
        case .dumbbells:
            p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 27, a.y - 61.7, a.z + 1), pole: V3(s * 0.3, 0, -1)) }
            p.grips { _ in V3(0, 0, 1) }
        case .bar, .smith:
            let b = k.chest.pt(backBar)
            p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
            p.grips { _ in V3(1, 0, 0) }
        case .overhead:
            for _ in 0..<3 { let up = solve(p); p.arms { s in gUp(up.arm(s).sh, s * 45, up.arm(s).sh.z) } }
            p.grips { _ in V3(1, 0, 0) }
        case .goblet:
            p.arms { s in .grip(k.chest.pt(V3(s * 5.5, 12, 19)), pole: V3(s * 0.25, -1, 0.1)) }
            p.grips { _ in k.chest.dir(V3(1, 0, 0)) }
        }
        return p
    }
    let bottomT: Float = step == .walk ? 0.275 : 1
    let lead: Float = 1
    var rules: [Rule] = [
        Rule("ginocchio anteriore circa 90 gradi in basso", bottomT, step == .bulgarian ? 75...100 : 85...102) { $0.knee(lead) },
        Rule("stinco anteriore vicino alla verticale", bottomT, step == .bulgarian ? 0...16 : 0...10) { $0.shin(lead) },
        Rule("coscia anteriore circa parallela (gradi)", bottomT, -10...10) { $0.thigh(lead) },
        Rule("ginocchio posteriore a pochi cm da terra (cm sotto la rotula)", bottomT, step == .bulgarian ? 2...14 : 2...9) { $0.s.leg(-lead).kn.y - 5.3 },
        Rule("busto quasi eretto", bottomT, step == .bulgarian ? 6...22 : 0...14) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("ginocchia nel piano della gamba (cm)", nil, 0...7) { max(gKneeSide($0, 1), gKneeSide($0, -1)) },
        Rule("piede anteriore a terra (cm sopra il piano)", bottomT, -0.3...0.3) { $0.s.leg(lead).an.y - Dim.ankleY }
    ]
    if step == .split { rules.append(Rule("gamba anteriore quasi tesa in alto", 0, 140...175) { $0.knee(1) }) }
    else if step == .bulgarian { rules += [Rule("in alto anca quasi distesa sopra la gamba davanti", 0, 135...170) { $0.knee(1) },
                                          Rule(strap ? "piede dietro fermo nella cinghia (cm)" : "piede dietro fermo sulla panca (cm)", nil, -0.3...0.3) { $0.s.lR.an.y - 46.4 }] }
    else if step != .walk { rules.append(Rule("si parte in piedi", 0, 160...180) { $0.knee(1) }) }
    switch carry {
    case .dumbbells: rules.append(Rule("braccia tese lungo i fianchi", nil, 165...180) { $0.elbow() })
    case .bar, .smith: rules.append(Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) })
    case .overhead: rules.append(Rule("braccia tese sopra la testa", nil, 165...180) { $0.elbow() })
    default: break
    }
    let cam = Cam(az: 68, el: 10)
    return Move(id: id, title: title, primary: gQ, secondary: gGF, cam: cam, rest: bottomT, frames: step == .walk ? 48 : 30, loop: step == .walk,
        pose: pose,
        props: { k, t in
            var q = Props()
            switch carry {
            case .dumbbells: q.dumbbells(k)
            case .bar: q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5)
            case .smith: q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); q.gSmith(solve(pose(0)).chest.pt(backBar).z)
            case .overhead: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, collar: 65.5)
            case .goblet: q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(V3(0, -1, 0.05)))
            case .body: break
            }
            if step == .bulgarian && !strap { q.bench(z0: -112, z1: -40, top: 42) }
            if strap {
                let an = k.lR.an, top = V3(an.x, 215, an.z)
                q.cap(an + V3(0, 9, 0), top, 0.8); q.torus(an, axis: k.lR.an - k.lR.kn, 7, 1.0)
                q.box(V3(an.x - 34, 108, an.z), V3(2.5, 108, 2.5), round: 1); q.cap(top, V3(an.x - 34, 215, an.z), 2)
            }
            return q
        },
        rules: rules, covers: covers, load: nil, feetMove: step == .reverse || step == .forward || step == .walk,
        note: step == .bulgarian ? "NASM, Bulgarian Split Squat (coscia parallela, dorso del piede sulla panca)" : "Tecnica comune, fonte non letta")
}

private func gLunges() -> [Move] {
    [gLunge("split_squat_suspended", "Squat bulgaro alle cinghie", .bulgarian, .body, covers: ["trx_lunge", "fx_suspended_split_squat"], strap: true),
     gLunge("lunge_forward_kettlebell", "Affondi con kettlebell", .forward, .goblet, covers: ["kb_lunge"]),
     gLunge("lunge_walking_dumbbell", "Affondi camminati con manubri", .walk, .dumbbells, covers: ["walking_lunge"]),
     gLunge("lunge_split_dumbbell", "Affondi sul posto con manubri", .split, .dumbbells, covers: ["fx_split_squat_with_dumbbells"]),
     gLunge("lunge_reverse", "Affondo indietro", .reverse, .body, covers: ["reverse_lunge"]),
     gLunge("lunge_reverse_dumbbell", "Affondo indietro con manubri", .reverse, .dumbbells, covers: ["fx_dumbbell_rear_lunge"]),
     gLunge("lunge_reverse_goblet", "Affondo indietro goblet", .reverse, .goblet, covers: ["kb_goblet_lunge"]),
     gLunge("lunge_forward_barbell", "Affondi con bilanciere", .forward, .bar, covers: ["fx_barbell_lunge"]),
     gLunge("lunge_walking_bodyweight", "Affondi camminati a corpo libero", .walk, .body, covers: ["fx_bodyweight_walking_lunge"]),
     gLunge("lunge_walking_barbell", "Affondi camminati con bilanciere", .walk, .bar, covers: ["fx_barbell_walking_lunge"]),
     gLunge("lunge_walking_overhead", "Affondi camminati con bilanciere sopra la testa", .walk, .overhead, covers: ["overhead_walking_lunge"]),
     gLunge("lunge_smith", "Affondi al multipower", .split, .smith, covers: ["smith_lunge"]),
     gLunge("split_squat_bulgarian", "Squat bulgaro", .bulgarian, .dumbbells, covers: ["bulgarian_split_squat"]),
     gLunge("split_squat_bulgarian_smith", "Squat bulgaro al multipower", .bulgarian, .smith, covers: ["fx_smith_single_leg_split_squat"])]
}

// MARK: - gradino, affondo laterale, cosacco, pistol, muro, sissy

private func gStepUp(_ id: String, _ title: String, _ carry: GCarry, covers: [String], knee: Bool = false) -> Move {
    let H: Float = 35, zf: Float = 40, backBar = V3(0, 22.5, -9.9)
    let top = H + Dim.hipY - 0.5
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let h = smooth01(knee ? t / 0.8 : t)
        let s = smooth01((t - 0.1) / (knee ? 0.9 : 0.9))
        p.root = V3(0, lerp(89, top, h), lerp(12, zf, h)); p.pitch = lerp(20, 2, h)
        p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-12, -1, h), 0, 0)
        p.legL = .ik(V3(10, H + Dim.ankleY, zf), pole: V3(0.08, 0, 1), toe: V3(0.08, 0, 1))
        let end = knee ? V3(-10, top - 40, zf + 42) : V3(-10, H + Dim.ankleY, zf)
        let lift: Float = (knee ? 8 : 16) * sin(.pi * s)
        p.legR = .ik(V3(-10, lerp(Dim.ankleY, end.y, s) + lift, lerp(0, end.z, s * s)), pole: V3(-0.08, 0, 1), toe: V3(-0.08, 0, 1))
        let k = solve(p)
        switch carry {
        case .dumbbells:
            p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 27, a.y - 61.7, a.z + 1), pole: V3(s * 0.3, 0, -1)) }
            p.grips { _ in V3(0, 0, 1) }
        case .bar:
            let b = k.chest.pt(backBar)
            p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
            p.grips { _ in V3(1, 0, 0) }
        default:
            p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 7, 5)), pole: V3(s, 0, -0.5)) }
            p.grips { s in V3(0.3, 1, 0) }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("ginocchio davanti in partenza (gradi)", 0, 65...95) { $0.knee(1) },
        Rule("piede davanti tutto sul piano (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - H - Dim.ankleY },
        Rule("gamba di spinta distesa in cima", 1, 165...180) { $0.knee(1) },
        Rule("anca distesa in cima", 1, 170...180) { $0.hip(1) },
        Rule("busto quasi eretto in cima", 1, 0...8) { $0.trunk },
        Rule("busto leggermente in avanti in partenza", 0, 10...30) { $0.trunk },
        Rule("schiena neutra", nil, -12...6) { $0.spine },
        Rule("ginocchio nel piano della gamba (cm)", nil, 0...7) { gKneeSide($0, 1) }
    ]
    if knee { rules.append(Rule("ginocchio libero alto: coscia circa orizzontale (gradi)", 1, -12...12) { $0.thigh(-1) }) }
    else { rules.append(Rule("entrambi i piedi sul rialzo in cima (cm)", 1, -0.3...0.3) { $0.s.lR.an.y - H - Dim.ankleY }) }
    return Move(id: id, title: title, primary: gQ, secondary: gGF, cam: Cam(az: 68, el: 10), rest: knee ? 1 : 0.35, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); q.step(0, 49, w: 50, d: 42, h: H)
            if carry == .dumbbells { q.dumbbells(k) }
            if carry == .bar { q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5) }
            return q
        },
        rules: rules, covers: covers, load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gLateralLunge() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let h = smooth01(t), s = smooth01(t / 0.55)
        p.root = V3(lerp(0, 66, smooth01(t / 0.8)), lerp(Dim.hipY - 1.2, 52, smooth01(t / 0.75)), lerp(0, -27, h))
        p.pitch = lerp(3, 40, h); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-1, -22, h), 0, 0)
        p.legL = .ik(V3(lerp(9.5, 94, s), Dim.ankleY + 12 * sin(.pi * s), 0), pole: V3(0.15, 0, 1), toe: V3(0.12, 0, 1))
        p.legR = .ik(V3(-9.5, Dim.ankleY, 0), pole: V3(-0.05, 0, 1), toe: V3(-0.05, 0, 1))
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 3, 9, 30)), pole: V3(s * 0.8, -1, 0)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "lunge_lateral", title: "Affondo laterale", primary: [.quadricipiti, .glutei], secondary: [.femorali], cam: Cam(az: 22, el: 10), rest: 1, frames: 30,
        pose: pose,
        rules: [
            Rule("ginocchio della gamba che affonda (gradi)", 1, 80...105) { $0.knee(1) },
            Rule("gamba opposta quasi tesa", 1, 155...180) { $0.knee(-1) },
            Rule("busto inclinato dall'anca", 1, 20...48) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("piede fermo a terra, lato teso (cm)", nil, -0.2...0.2) { $0.s.lR.an.y - Dim.ankleY },
            Rule("piede che affonda appoggiato in basso (cm)", 1, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
            Rule("ginocchio sopra il piede, scarto laterale (cm)", 1, 0...12) { abs($0.s.lL.kn.x - $0.s.lL.an.x) }
        ],
        covers: ["lateral_lunge"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gCossack(_ id: String, _ title: String, kb: Bool, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let h = smooth01(t)
        p.root = V3(lerp(0, 35.3, h), lerp(73, 34, h), lerp(-6, -10, h))
        p.pitch = lerp(10, 30, h); p.lum = V3(-1, 0, 0); p.neck = V3(lerp(-6, -18, h), 0, 0)
        p.legL = .ik(V3(55, Dim.ankleY, 0), pole: V3(0.45, 0, 1), toe: V3(0.5, 0, 1))
        // la gamba tesa ruota sul tallone: punta verso l'alto
        var (a, toe) = gFoot(V3(-55, 0, -5), -65 * h, at: -5, out: 10, side: -1)
        for _ in 0..<5 { p.legR = .ik(a, pole: V3(-0.1, h, 1 - h * 0.6), toe: toe); a.y -= solve(p).lR.foot.pt(V3(0, -6, -Dim.ankleY)).y }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * (kb ? 5.5 : 3), kb ? 12 : 9, kb ? 19 : 28)), pole: V3(s * (kb ? 0.3 : 0.8), -1, 0.1)) }
        p.grips { _ in kb ? V3(1, 0, 0) : V3(0, 0, 1) }
        return p
    }
    return Move(id: id, title: title, primary: [.quadricipiti, .glutei], secondary: [.femorali], cam: Cam(az: 20, el: 12), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); if kb { q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(V3(0, -1, 0.05))) }; return q },
        rules: [
            Rule("accosciata profonda sul lato che lavora (gradi al ginocchio)", 1, 30...65) { $0.knee(1) },
            Rule("gamba opposta tesa", 1, 158...180) { $0.knee(-1) },
            Rule("punta della gamba tesa in alto (verticale della punta)", 1, 0.75...1) { $0.s.lR.foot.r.columns.1.y },
            Rule("tallone del lato che lavora a terra (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
            Rule("tallone della gamba tesa a terra (cm)", nil, -0.6...0.6) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
            Rule("busto abbastanza eretto", 1, 15...45) { $0.trunk },
            Rule("schiena neutra", nil, -12...8) { $0.spine }
        ],
        covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gPistol(_ id: String, _ title: String, kb: Bool, covers: [String], trx: Bool = false) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, lerp(Dim.hipY - 1.1, 36, t), 0)
        p.pitch = lerp(3, kb ? 38 : 41, t); p.lum = V3(lerp(0, 4, t), 0, 0); p.neck = V3(lerp(-1, -30, t), 0, 0)
        p.legL = .ik(V3(9, Dim.ankleY, 0), pole: V3(0.12, 0, 1), toe: V3(0.12, 0, 1))
        let q = 1 - (1 - t) * (1 - t), th = lerp(25, 93, q), sh = lerp(19, 90, q)
        p.legR = .fk(dirS(th, out: 2, side: -1), dirS(sh, side: -1), dirS(sh + 85, side: -1))
        for _ in 0..<14 {
            let k = solve(p)
            if trx { p.arms { s in let a = k.arm(s).sh; return .grip(V3(s * 17, a.y - 11, a.z + 57), pole: V3(s * 0.5, -1, 0)) } }
            else if kb { p.arms { s in .grip(k.chest.pt(V3(s * 5.5, 13, 23)), pole: V3(s * 0.6, -1, 0)) } }
            else { p.arms { s in .fk(dirS(lerp(20, 86, t), out: 4, side: s), dirS(lerp(36, 98, t), side: s)) } }
            p.grips { _ in V3(trx ? 0 : 1, trx ? 1 : 0, 0) }
            if trx { p.root.z = -22 * t; continue }
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            p.root.z += (4.5 - o.com(kb ? 12 : 0, o.gripC).z) * 0.9
        }
        return p
    }
    return Move(id: id, title: title, primary: gQ, secondary: gGF, cam: Cam(az: 58, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); if kb { q.kettlebell((k.L.grip + k.R.grip) / 2, down: k.chest.dir(V3(0, 1, 0.2))) }
            if trx {
                for s: Float in [-1, 1] { let h = k.arm(s).grip; q.cap(h, V3(0, 222, 128), 0.8); q.cap(h - V3(0, 4, 0), h + V3(0, 4, 0), 1.6) }
                q.box(V3(0, 111, 132), V3(3, 111, 3), round: 1); q.box(V3(0, 2, 132), V3(22, 2, 16), round: 0.8)
            }
            return q },
        rules: [
            Rule("si scende sotto il parallelo sulla gamba d'appoggio (gradi)", 1, 0...25) { $0.thigh(1) },
            Rule("gamba libera tesa e avanti", 1, 165...180) { $0.knee(-1) },
            Rule("piede libero sollevato da terra (cm)", nil, 3...80) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
            Rule("tallone d'appoggio a terra (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
            Rule("ginocchio nel piano della gamba (cm)", nil, 0...7) { gKneeSide($0, 1) },
            Rule("schiena quasi neutra", nil, -12...14) { $0.spine },
            Rule("si parte in piedi", 0, 160...180) { $0.knee(1) },
            trx ? Rule("mani sulle cinghie davanti al petto (cm avanti alle spalle)", nil, 35...60) { $0.gripC.z - ($0.s.L.sh.z + $0.s.R.sh.z) / 2 }
                : Rule("baricentro sopra il piede d'appoggio (cm dalla caviglia)", nil, 0...9) { $0.com(kb ? 12 : 0, $0.gripC).z }
        ],
        covers: covers, load: nil, note: "Tecnica comune, fonte non letta")
}

private func gWallSit() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, lerp(79, Dim.ankleY + Dim.sh + 0.3, smooth01(t)), 0); p.lum = V3(-1, 0, 0)
        p.legs { s in .ik(V3(s * 13, Dim.ankleY, 44), pole: V3(s * 0.08, 0.4, 1), toe: V3(s * 0.08, 0, 1)) }
        p.arms { s in .fk(dirS(0, out: 14, side: s), dirS(2, out: 6, side: s)) }
        return p
    }
    let b = gBody(pose(1))
    let wall = gFace(b, V3(0, 75, -12), n: V3(0, 0, 1), up: V3(0, 1, 0), long: 30, groups: [G.torso]).z + 0.5
    return Move(id: "wall_sit", title: "Sedia al muro", primary: gQ, secondary: [.glutei], cam: Cam(az: 66, el: 10), rest: 1, frames: 24,
        pose: pose,
        props: { _, _ in var q = Props(); q.box(V3(0, 75, wall - 4), V3(34, 75, 4), round: 0.8); return q },
        rules: [
            Rule("ginocchio a 90 gradi in tenuta", 1, 85...96) { $0.knee() },
            Rule("cosce parallele al pavimento (gradi)", 1, -5...5) { $0.thigh() },
            Rule("stinchi verticali", 1, 0...8) { $0.shin() },
            Rule("schiena contro il muro (cm)", nil, -1.4...0.8) { gAir($0, V3(0, $0.s.pelvis.o.y + 26, wall), V3(0, 0, 1), up: V3(0, 1, 0), long: 24) },
            Rule("busto verticale", nil, 0...6) { $0.trunk },
            Rule("piedi fermi a terra (cm)", nil, -0.2...0.2) { $0.s.lL.an.y - Dim.ankleY }
        ],
        covers: ["wall_sit"], note: "Tecnica comune, fonte non letta")
}

private func gSissy(plate: Bool = false) -> Move {
    let ball: Float = 15.5
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let shinA = rad(lerp(1, 55, t)), thA = rad(lerp(0, -36, t)), heel = lerp(0, 40, t)
        let (a, toe) = gFoot(V3(0, lerp(0, 1, min(1, t * 4)), ball), heel, at: ball)
        let kn = a + V3(0, cos(shinA), sin(shinA)) * Dim.sh
        let thighDir = V3(0, -cos(thA), -sin(thA))
        p.root = kn - thighDir * Dim.th
        p.pitch = lerp(1, -36, t); p.lum = V3(0, 0, 0); p.neck = V3(lerp(0, 14, t), 0, 0)
        p.legs { s in .fk(thighDir, normalize(a - kn), V3(s * 0.06, toe.y, toe.z)) }
        p.root.x = 0
        let k = solve(p)
        if plate {
            p.arms { s in .grip(k.chest.pt(V3(s * 14, 10, 16)), pole: V3(s * 0.7, -1, 0)) }
            p.grips { s in V3(0, 1, 0) }
        } else {
            p.armR = .grip(V3(-34, 96, k.R.sh.z * 0.3 + 9), pole: V3(-0.4, -0.2, -1))
            p.armL = .grip(k.chest.pt(V3(3, 9, 14)), pole: V3(1, -0.6, 0))
            p.gripAxisR = V3(0, 1, 0)
        }
        return p
    }
    return Move(id: plate ? "squat_sissy_plate" : "squat_sissy", title: plate ? "Sissy squat con disco" : "Sissy squat", primary: gQ, secondary: [.addome], cam: Cam(az: 72, el: 8), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props()
            if plate { let c = (k.L.grip + k.R.grip) / 2; q.cyl(c - k.chest.dir(V3(0, 0, 1)) * 2.2, c + k.chest.dir(V3(0, 0, 1)) * 2.2, 13.5, round: 1); return q }
            q.box(V3(-34, 70, k.R.grip.z), V3(1.6, 70, 1.6), round: 0.5); q.box(V3(-34, 2, k.R.grip.z), V3(12, 2, 12), round: 0.8); return q },
        rules: [
            Rule("anca distesa: coscia e busto in linea", nil, 166...182) { $0.hip() },
            Rule("ginocchia avanti e piegate in basso", 1, 75...100) { $0.knee() },
            Rule("talloni sollevati in basso (cm)", 1, 7...20) { $0.s.lL.foot.pt(V3(0, -5, -Dim.ankleY)).y },
            Rule("avampiede fermo (cm)", nil, 0...1.6) { length($0.s.lL.foot.pt(V3(0, ball, -Dim.ankleY)) - V3($0.s.lL.an.x, 0, ball) - V3($0.s.lL.foot.pt(V3(0, ball, -Dim.ankleY)).x - $0.s.lL.an.x, 0, 0)) },
            Rule("busto inclinato indietro", 1, 25...45) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine }
        ],
        covers: plate ? ["fx_weighted_sissy_squat"] : ["sissy_squat"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gSingles() -> [Move] {
    [gStepUp("step_up_bodyweight", "Salita sul gradino", .body, covers: ["step_up"]),
     gStepUp("step_up_dumbbell", "Salita sul gradino con manubri", .dumbbells, covers: ["box_step_up"]),
     gStepUp("step_up_barbell", "Salita sul gradino con bilanciere", .bar, covers: ["fx_barbell_step_ups"]),
     gStepUp("step_up_knee_raise", "Salita sul gradino con ginocchio alto", .body, covers: ["fx_step_up_with_knee_raise"], knee: true),
     gStepUp("step_up_dumbbell_knee", "Salita sul gradino con manubri e ginocchio alto", .dumbbells, covers: ["fx_dumbbell_step_ups"], knee: true),
     gLateralLunge(),
     gCossack("squat_cossack", "Squat cosacco", kb: false, covers: ["cossack_squat"]),
     gCossack("squat_cossack_kettlebell", "Squat cosacco con kettlebell", kb: true, covers: ["kb_cossack"]),
     gPistol("squat_pistol", "Pistol squat", kb: false, covers: ["pistol_squat"]),
     gPistol("squat_pistol_kettlebell", "Pistol squat con kettlebell", kb: true, covers: ["fx_kettlebell_pistol_squat"]),
     gWallSit(), gSissy()]
}

// MARK: - pressa e hack squat

private enum GPress { case press, calf }

private func gLegPress(_ id: String, _ title: String, covers: [String], x: Float = 15, high: Float = 10, single: Bool = false, mode: GPress = .press,
                       primary: [Mu] = gQ, secondary: [Mu] = gGF) -> Move {
    let root = V3(0, 45, 0), u = V3(0, 0.7071, 0.7071), n = V3(0, 0.7071, -0.7071)
    func ankle(_ s: Float, _ t: Float) -> V3 {
        let reach = (84.0 * 84.0 - high * high - (x > 18 ? (x - 9) * (x - 9) : 0)).squareRoot()
        let a: Float = mode == .calf ? (84.0 * 84.0 - high * high).squareRoot() : lerp(reach, high > 15 ? 60 : 59, t)
        return root + V3(s * x, 0, 0) + u * a + n * high
    }
    func foot(_ t: Float) -> (V3, V3) {   // direzione della punta e dorso
        let th = mode == .calf ? rad(lerp(-18, 32, t)) : 0
        return (n * cos(th) + u * sin(th), -u * cos(th) + n * sin(th))
    }
    func ball(_ t: Float) -> V3 { let (tv, uv) = foot(t); return ankle(1, t) + tv * 13 - uv * Dim.ankleY }
    /// faccia della pedana: un punto e basta, la normale è u
    func plate(_ t: Float) -> V3 { mode == .calf ? ball(t) : ankle(1, t) + u * Dim.ankleY }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = root; p.pitch = -56; p.lum = V3(-3, 0, 0); p.tho = V3(3, 0, 0); p.neck = V3(12, 0, 0)
        let (tv, _) = foot(t)
        p.legL = .ik(ankle(1, t), pole: n + V3(x > 18 ? 0.3 : 0.12, 0, 0), toe: tv + V3(x > 18 ? 0.22 : 0.08, 0, 0))
        if single { p.legR = .ik(V3(-25, Dim.ankleY, 38), pole: V3(-0.3, 0.4, 1), toe: V3(-0.2, 0, 1)) }
        else { p.legR = .ik(ankle(-1, t), pole: n + V3(x > 18 ? -0.3 : -0.12, 0, 0), toe: tv + V3(x > 18 ? -0.22 : -0.08, 0, 0)) }
        p.arms { s in .grip(root + V3(s * 24, -3, 6), pole: V3(s * 0.5, 0.2, -1)) }
        p.grips { _ in V3(0, 0.5, 1) }
        return p
    }
    let b0 = gBody(pose(0)), k0 = solve(pose(0))
    let backN = k0.chest.r.columns.2, backUp = k0.chest.r.columns.1
    let back = gFace(b0, k0.pelvis.pt(V3(0, 34, -14)), n: backN, up: backUp, long: 30) + backN * 0.5
    let seat = gFace(b0, V3(0, 34, 2), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 9) + V3(0, 0.5, 0)
    var rules: [Rule] = [
        Rule("parte lombare e dorso sullo schienale (cm)", nil, -1.4...0.6) { gAir($0, back, backN, up: backUp, long: 30) },
        Rule("bacino sul sedile, non si stacca (cm)", nil, -1.4...0.6) { gAir($0, seat, V3(0, 1, 0), up: V3(0, 0, 1), long: 9) },
        Rule("schiena neutra", nil, -10...12) { $0.spine },
        Rule("ginocchio nel piano della gamba (cm)", nil, 0...9) { gKneeSide($0, 1) }
    ]
    if x > 18 { rules.append(Rule("piedi piu' larghi delle spalle (larghezza / spalle)", nil, 1.15...1.5) { ($0.s.lL.an.x - $0.s.lR.an.x) / Dim.biacromial }) }
    if mode == .calf {
        rules += [Rule("ginocchia quasi tese, non bloccate", nil, 155...174) { $0.knee() },
                  Rule("avampiede sulla pedana (cm)", nil, -0.6...0.6) { dot($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)) - plate($0.t), u) },
                  Rule("caviglia: allungamento in partenza (gradi di punta)", 0, -25 ... -12) { o in asin(max(-1, min(1, dot(o.s.lL.foot.r.columns.1, u)))) * 180 / .pi },
                  Rule("caviglia: spinta completa sulle punte", 1, 25...40) { o in asin(max(-1, min(1, dot(o.s.lL.foot.r.columns.1, u)))) * 180 / .pi }]
    } else {
        rules += [Rule("in alto ginocchia tese ma non bloccate", 0, 150...172) { $0.knee() },
                  Rule("in basso ginocchia circa a 90 gradi", 1, 75...102) { $0.knee() },
                  Rule("talloni sulla pedana (cm)", nil, -0.5...0.5) { dot($0.s.lL.foot.pt(V3(0, -4, -Dim.ankleY)) - plate($0.t), u) },
                  Rule("anca in basso (gradi), senza arrotolare il bacino", 1, 45...100) { $0.hip() }]
    }
    return Move(id: id, title: title, primary: primary, secondary: secondary, cam: Cam(az: mode == .calf ? 93 : 108, el: 8), rest: 1, frames: 30,
        pose: pose,
        props: { _, t in
            var q = Props()
            q.pad(back, normal: backN, up: backUp, halfLong: 34, halfWide: 17, thick: 4)
            q.pad(seat, normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: 12, halfWide: 17, thick: 4)
            let pf = plate(t), c = V3(0, pf.y, pf.z) + n * (mode == .calf ? 13 : 4 - high * 0.3) + u * 2.6
            q.box(c, V3(28, mode == .calf ? 16 : 22, 2.5), M3(columns: (V3(1, 0, 0), n, u)), round: 1.2)
            for s: Float in [-1, 1] {
                let a = root + V3(s * 33, 0, 0) + u * 42 - n * 6, e = root + V3(s * 33, 0, 0) + u * 126 - n * 6
                q.cap(a, e, 1.8); q.cap(e, V3(s * 33, 2, e.z), 1.8); q.cap(V3(s * 33, 2, -20), V3(s * 33, 2, e.z), 1.8)
            }
            q.cap(V3(0, 2, -14), seat - V3(0, 7, 0), 2.2)
            for s: Float in [-1, 1] { q.cap(root + V3(s * 24, -3, 1), root + V3(s * 24, -3, 11), 1.3) }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta")
}

private func gHack(_ id: String, _ title: String, x: Float, covers: [String]) -> Move {
    let r = V3(0, cos(rad(35)), -sin(rad(35))), f = V3(0, sin(rad(35)), cos(rad(35)))
    let A = V3(0, 20, 40), b: Float = 14
    func hip(_ t: Float) -> V3 { A + r * lerp((84.0 * 84.0 - b * b).squareRoot(), 55, t) - f * b }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = hip(t); p.pitch = -35; p.lum = V3(-2, 0, 0); p.tho = V3(1, 0, 0); p.neck = V3(8, 0, 0)
        p.legs { s in .ik(A + V3(s * x, 0, 0), pole: f + V3(s * 0.12, 0, 0), toe: f + V3(s * 0.12, 0, 0)) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 29, 22, 14)), pole: V3(s * 0.4, -1, 0.3)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    func back(_ b: Build, _ k: Skel) -> (V3, V3, V3) {
        let n = k.chest.r.columns.2, up = k.chest.r.columns.1
        return (gFace(b, k.pelvis.pt(V3(0, 22, -14)), n: n, up: up, long: 24) + n * 0.5, n, up)
    }
    return Move(id: id, title: title, primary: gQ, secondary: gGF, cam: Cam(az: 70, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props(); var bb = Build(); bb.body(k)
            let (face, n, up) = back(bb, k)
            q.pad(face, normal: n, up: up, halfLong: 34, halfWide: 17, thick: 4)
            for s: Float in [-1, 1] {
                let c = touch(bb, from: k.chest.pt(V3(s * 12, 46, -2)), dir: -up, r: 4.2)
                q.cyl(c - n * 6, c + n * 5, 4.2, round: 1.4)
                q.cap(k.arm(s).grip - V3(4, 0, 0), k.arm(s).grip + V3(4, 0, 0), 1.3)
                q.cap(V3(s * 31, hip(1).y, hip(1).z) - f * 24 - r * 18, V3(s * 31, hip(0).y, hip(0).z) - f * 24 + r * 58, 2.0)
            }
            let sole = A - r * Dim.ankleY
            q.box(sole + f * 5 - r * 2.6, V3(27, 2.5, 19), M3(columns: (V3(1, 0, 0), r, f)), round: 1.2)
            q.cap(sole - r * 5, V3(0, 2, sole.z), 2.2)
            q.cap(V3(-31, 2, -35), V3(-31, 2, 55), 2); q.cap(V3(31, 2, -35), V3(31, 2, 55), 2)
            return q
        },
        rules: [
            Rule("in alto ginocchia tese ma non bloccate", 0, 150...172) { $0.knee() },
            Rule("in basso ginocchia circa a 90 gradi", 1, 75...100) { $0.knee() },
            Rule("talloni sulla pedana (cm)", nil, -0.3...0.3) { dot($0.s.lL.an - A, r) },
            Rule("il bacino scorre lungo le guide, senza staccarsi dallo schienale (cm)", nil, -0.5...0.5) { dot($0.s.pelvis.o - hip(0), f) },
            Rule("schiena neutra", nil, -8...8) { $0.spine },
            Rule("ginocchio nel piano della gamba (cm)", nil, 0...9) { gKneeSide($0, 1) }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta")
}

private func gMachines() -> [Move] {
    [gLegPress("leg_press_45", "Leg press 45°", covers: ["leg_press", "leg_press_45"]),
     gLegPress("leg_press_high_feet", "Leg press piedi alti e larghi", covers: ["leg_press_high_feet"], x: 26, high: 19, primary: [.glutei], secondary: [.quadricipiti, .femorali]),
     gLegPress("leg_press_narrow", "Pressa a piedi stretti", covers: ["fx_narrow_stance_leg_press"], x: 6.5),
     gLegPress("leg_press_single", "Leg press a una gamba", covers: ["leg_press_single"], single: true),
     gLegPress("calf_leg_press", "Calf alla pressa", covers: ["fx_calf_press_on_the_leg_press_machine", "calf_press_machine"], x: 12, mode: .calf, primary: [.polpacci], secondary: []),
     gHack("hack_squat", "Hack squat", x: 14, covers: ["hack_squat"]),
     gHack("hack_squat_narrow", "Hack squat a piedi stretti", x: 6.5, covers: ["fx_narrow_stance_hack_squats"])]
}

// MARK: - macchine da seduto, leg curl, abduttori

private let gSeatTop: Float = 52

/// Busto e bacino da seduto, schienale appena reclinato.
private func gSit() -> Pose {
    var p = Pose()
    p.root = V3(0, gSeatTop + 11.5, 0); p.pitch = -12; p.lum = V3(-2, 0, 0); p.tho = V3(2, 0, 0); p.neck = V3(9, 0, 0)
    p.arms { s in .grip(V3(s * 24, gSeatTop + 3, 3), pole: V3(s * 0.6, 0, -1)) }
    p.grips { _ in V3(0, 0, 1) }
    return p
}
private struct GSeat {
    let back: V3, seat: V3, n: V3, up: V3
    init(_ p: Pose, seatZ: Float = 10, seatLong: Float = 17) {
        let b = gBody(p), k = solve(p)
        n = k.chest.r.columns.2; up = k.chest.r.columns.1
        back = gFace(b, k.pelvis.pt(V3(0, 28, -13)), n: n, up: up, long: 24) + n * 0.5
        var s = gFace(b, V3(0, gSeatTop, seatZ), n: V3(0, 1, 0), up: V3(0, 0, 1), long: seatLong, groups: [G.torso, G.tL, G.tR])
        s.y += 0.6
        seat = s
    }
    func draw(_ q: inout Props, long: Float = 19) {
        q.pad(back, normal: n, up: up, halfLong: 28, halfWide: 16, thick: 4)
        q.pad(seat, normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: long, halfWide: 17, thick: 5)
        q.cap(V3(0, 2, seat.z), V3(0, seat.y - 5, seat.z), 2.6); q.cap(V3(-20, 2, seat.z), V3(20, 2, seat.z), 2.2)
        q.cap(V3(0, seat.y - 8, seat.z), V3(0, seat.y - 8, seat.z - 30), 2.2); q.cap(V3(0, seat.y - 8, seat.z - 30), back - n * 9 - up * 6, 2.2)
        for s: Float in [-1, 1] { q.cap(V3(s * 24, gSeatTop + 3, -2), V3(s * 24, gSeatTop + 3, 8), 1.3) }
    }
    func rules(long: Float = 17) -> [Rule] {
        let (face, n, up, seat) = (back, n, up, seat)
        return [Rule("schiena sullo schienale (cm)", nil, -1.4...0.6) { gAir($0, face, n, up: up, long: 24) },
                Rule("bacino e cosce sul sedile (cm)", nil, -1.5...0.8) { gAir($0, seat, V3(0, 1, 0), up: V3(0, 0, 1), long: long, groups: [G.torso, G.tL, G.tR]) },
                Rule("schiena neutra", nil, -10...8) { $0.spine }]
    }
}
/// Centro di un rullo che appoggia sullo stinco, a `d` cm dal ginocchio, dal davanti (+1) o dal polpaccio (-1).
private func gRoller(_ b: Build, _ l: LegS, _ d: Float, _ front: Float, r: Float = 4.6) -> V3 {
    let g: Set<Int32> = [G.sL, G.sR]
    return touch(b, from: l.sh.pt(V3(0, d, front * 24)), dir: l.sh.dir(V3(0, 0, -front)), r: r, groups: g)
}

private func gKneeMachine(_ id: String, _ title: String, covers: [String], curl: Bool, single: Bool) -> Move {
    let start: Float = curl ? 79 : -4, end: Float = curl ? -25 : 82
    func pose(_ t: Float) -> Pose {
        var p = gSit()
        let a = lerp(start, end, t)
        p.legL = .fk(dirS(91, out: 3, side: 1), dirS(a, side: 1), dirS(a + 92, side: 1))
        let other = single ? start : a
        p.legR = .fk(dirS(91, out: 3, side: -1), dirS(other, side: -1), dirS(other + 92, side: -1))
        return p
    }
    let st = GSeat(pose(0))
    let k0 = solve(pose(0)), knee0 = k0.lL.kn
    let d: Float = curl ? 35 : 34
    // cuscino sopra le cosce, solo per il curl
    let b0 = gBody(pose(0))
    let lap = curl ? gFace(b0, V3(0, k0.lL.kn.y + 14, k0.lL.kn.z - 12), n: V3(0, -1, 0), up: V3(0, 0, 1), long: 5, wide: 11, groups: [G.tL, G.tR]) - V3(0, 0.4, 0) : V3()
    func roll(_ o: O, _ s: Float) -> Float { let l = o.s.leg(s), c = gRoller(o.b, l, d, curl ? -1 : 1); return o.gap(c, 4.6, [G.sL, G.sR]) }
    var rules = st.rules()
    rules += curl ? [Rule("partenza con ginocchio quasi teso", 0, 158...176) { $0.knee() },
                     Rule("flessione completa in fondo (angolo al ginocchio)", 1, 55...75) { $0.knee() },
                     Rule("rullo sopra la caviglia, sul polpaccio (cm dalla caviglia)", nil, 4...9) { _ in Dim.sh - d }]
                  : [Rule("partenza a circa 90 gradi", 0, 80...100) { $0.knee() },
                     Rule("estensione completa senza iperestendere", 1, 160...178) { $0.knee() },
                     Rule("rullo davanti, sopra la caviglia (cm dalla caviglia)", nil, 4...9) { _ in Dim.sh - d }]
    rules += [Rule("rullo a contatto con la gamba che lavora (cm)", nil, -0.5...0.5) { roll($0, 1) },
              Rule("ginocchio fermo sull'asse della macchina (cm)", nil, 0...0.5) { length($0.s.lL.kn - knee0) },
              Rule("coscia orizzontale", nil, -5...5) { $0.thigh() }]
    if single { rules.append(Rule("l'altra gamba resta ferma", 1, 0...0.5) { o in length(o.s.lR.an - k0.lR.an) }) }
    return Move(id: id, title: title, primary: curl ? [.femorali] : gQ, secondary: curl ? [.polpacci] : [], cam: Cam(az: 66, el: 10), rest: curl ? 1 : 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); st.draw(&q, long: curl ? 17 : 19)
            var b = Build(); b.body(k)
            let legs: [Float] = single ? [1] : [1, -1]
            let cs = legs.map { gRoller(b, k.leg($0), d, curl ? -1 : 1) }
            let c = cs.reduce(V3(), +) / Float(cs.count)
            q.cyl(V3(single ? 2 : -18, c.y, c.z), V3(18, c.y, c.z), 4.6, round: 1.6)
            let pivot = V3(23, knee0.y, knee0.z)
            q.cyl(pivot, pivot + V3(3.5, 0, 0), 4, round: 0.8)
            q.cap(pivot, V3(23, c.y, c.z), 1.8); q.cap(V3(18, c.y, c.z), V3(23, c.y, c.z), 1.4)
            q.cap(V3(26, knee0.y, knee0.z), V3(26, 2, knee0.z - 8), 2.0)
            if curl { q.pad(lap, normal: V3(0, -1, 0), up: V3(0, 0, 1), halfLong: 6, halfWide: 17, thick: 4); q.cap(lap + V3(20, 4, 0), pivot, 1.6); q.cap(lap + V3(-17, 4, 0), lap + V3(20, 4, 0), 1.6) }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta")
}

private func gHipMachine(_ id: String, _ title: String, covers: [String], adduct: Bool) -> Move {
    let a0: Float = adduct ? 32 : 5, a1: Float = adduct ? 5 : 34
    func pose(_ t: Float) -> Pose {
        var p = gSit()
        let a = rad(lerp(a0, a1, t))
        p.legs { s in
            let th = V3(s * sin(a), 0.02, cos(a))
            return .fk(th, V3(0, -1, 0.06), V3(s * sin(a * 0.6), 0, cos(a * 0.6)))
        }
        return p
    }
    let st = GSeat(pose(0), seatZ: 0, seatLong: 9)
    // cuscinetto sul lato della coscia, vicino al ginocchio: fuori per l'abductor, dentro per l'adductor
    func side(_ b: Build, _ l: LegS, _ s: Float) -> (V3, V3) {
        let d = normalize(l.kn - l.hip), out = normalize(cross(V3(0, 1, 0), d)) * (s > 0 ? 1 : -1)
        let lat = out.x * s > 0 ? out : -out
        let n = adduct ? -lat : lat
        let c = lerp(l.hip, l.kn, 0.86)
        return (touch(b, from: c + n * 20, dir: -n, r: 0.3, groups: s > 0 ? [G.tL, G.sL] : [G.tR, G.sR]) - n * 0.3, n)
    }
    return Move(id: id, title: title, primary: adduct ? [] : [.glutei], cam: Cam(az: 32, el: 20), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props(); st.draw(&q, long: 10)
            var b = Build(); b.body(k)
            for s: Float in [1, -1] {
                let l = k.leg(s), (face, n) = side(b, l, s)
                q.pad(face, normal: -n, up: normalize(l.kn - l.hip), halfLong: 8, halfWide: 6, thick: 3.5)
                let low = face + n * 3.5, foot = V3(l.hip.x, 40, l.hip.z + 2), under = V3(low.x, 40, low.z)
                q.cap(low, under, 1.5); q.cap(under, foot, 1.5); q.cap(foot, V3(s * 4, 20, st.seat.z), 1.5)
                q.box(l.foot.pt(V3(0, 6, -Dim.ankleY - 2)), V3(6, 2, 9), l.foot.r, round: 1)
            }
            return q
        },
        rules: st.rules(long: 9) + [
            Rule("apertura delle cosce in partenza (gradi per lato)", 0, adduct ? 26...38 : 2...9) { o in atan2(o.s.lL.kn.x - o.s.lL.hip.x, o.s.lL.kn.z - o.s.lL.hip.z) * 180 / .pi },
            Rule("apertura delle cosce a fine corsa (gradi per lato)", 1, adduct ? 2...9 : 28...40) { o in atan2(o.s.lL.kn.x - o.s.lL.hip.x, o.s.lL.kn.z - o.s.lL.hip.z) * 180 / .pi },
            Rule("movimento simmetrico (cm)", nil, 0...0.5) { abs($0.s.lL.kn.x + $0.s.lR.kn.x) },
            Rule("ginocchia a circa 90 gradi", nil, 80...102) { $0.knee() }
        ],
        covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gLyingCurl() -> Move {
    let top: Float = 55
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, top + 10.8, 0); p.pitch = 90; p.lum = V3(-2, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-14, 0, 0)
        let a = lerp(-93, -202, t)
        p.legs { s in .fk(dirS(-90, out: 3, side: s), dirS(a, side: s), dirS(a + 92, side: s)) }
        p.arms { s in .grip(V3(s * 19, top - 17, 52), pole: V3(s, -0.2, -0.3)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let b0 = gBody(pose(0)), k0 = solve(pose(0))
    let chest = gFace(b0, V3(0, top, 25), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 18) + V3(0, 0.5, 0)
    let thighs = gFace(b0, V3(0, top, -20), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 15, wide: 11, groups: [G.torso, G.tL, G.tR]) + V3(0, 0.5, 0)
    let knee0 = k0.lL.kn, d: Float = 35
    return Move(id: "leg_curl_lying", title: "Leg curl sdraiato", primary: [.femorali], secondary: [.polpacci], cam: Cam(az: 78, el: 12), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.pad(chest, normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: 20, halfWide: 15, thick: 4)
            q.pad(thighs, normal: V3(0, 1, 0), up: V3(0, 0, 1), halfLong: 19, halfWide: 15, thick: 4)
            var b = Build(); b.body(k)
            let cs = [Float(1), -1].map { gRoller(b, k.leg($0), d, -1) }, c = (cs[0] + cs[1]) / 2
            q.cyl(V3(-18, c.y, c.z), V3(18, c.y, c.z), 4.6, round: 1.6)
            let pivot = V3(23, knee0.y, knee0.z)
            q.cyl(pivot, pivot + V3(3.5, 0, 0), 4, round: 0.8)
            q.cap(pivot, V3(23, c.y, c.z), 1.8); q.cap(V3(18, c.y, c.z), V3(23, c.y, c.z), 1.4)
            q.cap(V3(26, knee0.y, knee0.z), V3(26, 2, knee0.z), 2.0)
            for z: Float in [-22, 30] { q.cap(V3(0, 2, z), V3(0, top - 7, z), 2.6); q.cap(V3(-20, 2, z), V3(20, 2, z), 2.2) }
            for s: Float in [-1, 1] { q.cap(V3(s * 15, top - 17, 52), V3(s * 23, top - 17, 52), 1.3); q.cap(V3(s * 15, top - 17, 52), V3(0, top - 10, 40), 1.4) }
            return q
        },
        rules: [
            Rule("partenza a gambe quasi tese", 0, 165...180) { $0.knee() },
            Rule("flessione completa (angolo al ginocchio)", 1, 60...80) { $0.knee() },
            Rule("bacino fermo sull'appoggio (cm)", nil, -1.5...0.8) { gAir($0, thighs, V3(0, 1, 0), up: V3(0, 0, 1), long: 15, wide: 11, groups: [G.torso, G.tL, G.tR]) },
            Rule("torace sull'appoggio (cm)", nil, -1.5...0.8) { gAir($0, chest, V3(0, 1, 0), up: V3(0, 0, 1), long: 18) },
            Rule("anca ferma", nil, 168...185) { $0.hip() },
            Rule("schiena neutra", nil, -10...8) { $0.spine },
            Rule("rullo a contatto col polpaccio (cm)", nil, -0.5...0.5) { o in o.gap(gRoller(o.b, o.s.lL, d, -1), 4.6, [G.sL, G.sR]) },
            Rule("ginocchio fermo sull'asse, oltre il bordo dell'appoggio (cm)", nil, 0...0.5) { length($0.s.lL.kn - knee0) }
        ],
        covers: ["lying_leg_curl"], note: "Tecnica comune, fonte non letta")
}

private func gStandingCurl() -> Move {
    let d: Float = 35
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, Dim.hipY - 0.5 + 4, 0); p.pitch = 10; p.lum = V3(-2, 0, 0); p.neck = V3(-8, 0, 0)
        p.legR = .ik(V3(-10, Dim.ankleY + 4, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        let a = lerp(-4, -98, t)
        p.legL = .fk(dirS(9, side: 1), dirS(a, side: 1), dirS(a + 96, side: 1))
        p.arms { s in .grip(V3(s * 20, 116, 30), pole: V3(s * 0.7, -1, -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let k0 = solve(pose(0)), b0 = gBody(pose(0)), knee0 = k0.lL.kn
    let front = gFace(b0, V3(9, knee0.y + 17, 12), n: V3(0, 0, -1), up: V3(0, 1, 0), long: 8, wide: 4, groups: [G.tL]) - V3(0, 0, 0.4)
    return Move(id: "leg_curl_standing", title: "Leg curl in piedi alla macchina", primary: [.femorali], secondary: [.polpacci], cam: Cam(az: 78, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.pad(front, normal: V3(0, 0, -1), up: V3(0, 1, 0), halfLong: 9, halfWide: 8, thick: 4)
            var b = Build(); b.body(k)
            let c = gRoller(b, k.lL, d, -1)
            q.cyl(V3(3, c.y, c.z), V3(19, c.y, c.z), 4.4, round: 1.5)
            let pivot = V3(23, knee0.y, knee0.z)
            q.cyl(pivot, pivot + V3(3.5, 0, 0), 4, round: 0.8)
            q.cap(pivot, V3(23, c.y, c.z), 1.8); q.cap(V3(19, c.y, c.z), V3(23, c.y, c.z), 1.4)
            for s: Float in [-1, 1] { q.cap(V3(s * 16, 116, 30), V3(s * 25, 116, 30), 1.35) }
            q.cap(V3(-25, 116, 30), V3(25, 116, 30), 1.6); q.cap(V3(26, 2, 30), V3(26, 116, 30), 2.4)
            q.cap(front + V3(0, 0, 5), V3(26, front.y, front.z + 5), 1.8); q.cap(pivot + V3(3, 0, 0), V3(26, knee0.y, 30), 1.8)
            q.cap(V3(-26, 2, 30), V3(26, 2, 30), 2.2)
            q.step(-11, 4, w: 16, d: 30, h: 4)
            return q
        },
        rules: [
            Rule("partenza a gamba quasi tesa", 0, 165...180) { $0.knee(1) },
            Rule("flessione (angolo al ginocchio)", 1, 65...85) { $0.knee(1) },
            Rule("coscia ferma contro il cuscino (cm)", nil, -1.4...0.6) { gAir($0, front, V3(0, 0, -1), up: V3(0, 1, 0), long: 8, wide: 4, groups: [G.tL]) },
            Rule("gamba d'appoggio tesa", nil, 165...180) { $0.knee(-1) },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("busto fermo", nil, 6...16) { $0.trunk },
            Rule("rullo a contatto col polpaccio (cm)", nil, -0.5...0.5) { o in o.gap(gRoller(o.b, o.s.lL, d, -1), 4.4, [G.sL]) }
        ],
        covers: ["fx_standing_leg_curl", "standing_leg_curl_machine"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gSeated() -> [Move] {
    [gKneeMachine("leg_extension", "Leg extension", covers: ["leg_extension"], curl: false, single: false),
     gKneeMachine("leg_extension_single", "Leg extension a una gamba", covers: ["fx_single_leg_leg_extension"], curl: false, single: true),
     gKneeMachine("leg_curl_seated", "Leg curl da seduto", covers: ["seated_leg_curl"], curl: true, single: false),
     gLyingCurl(), gStandingCurl(),
     gHipMachine("abductor_machine", "Abductor machine", covers: ["abductor_machine"], adduct: false),
     gHipMachine("adductor_machine", "Adductor machine", covers: ["fx_thigh_adductor"], adduct: true)]
}

// MARK: - in ginocchio: nordic e reverse nordic

private func gNordic(_ id: String, _ title: String, reverse: Bool, covers: [String], crossed: Bool = false) -> Move {
    let pad: Float = 4, knee = V3(0, pad + 5.6, 0)
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let f = rad(reverse ? lerp(0, -40, t) : lerp(2, 68, t))
        let trunkDir = V3(0, cos(f), sin(f))
        p.root = knee + trunkDir * Dim.th
        p.pitch = reverse ? lerp(0, -40, t) : lerp(2, 68, t); p.lum = V3(-1, 0, 0); p.neck = V3(reverse ? lerp(0, 14, t) : lerp(0, -24, t), 0, 0)
        p.legs { s in .fk(V3(s * 0.02, -cos(f), -sin(f)), normalize(V3(0, -0.02, -1)), normalize(V3(0, -0.14, -1))) }
        p.root.x = 0
        let k = solve(p)
        if reverse { p.arms { s in .grip(k.chest.pt(V3(s * -6, 9, s > 0 ? 15 : 19)), pole: V3(s, -0.7, 0)) } }
        else if crossed { p.arms { s in .grip(k.chest.pt(V3(s * -8, s > 0 ? 13 : 10, s > 0 ? 15 : 21)), pole: k.chest.dir(V3(s, -0.6, 0.3))) } }
        else { p.arms { s in
            let sh = k.arm(s).sh
            let ready = sh + V3(s * 4, -20, 17), catchP = V3(s * 24, 6.5, sh.z + 6)
            return .palm(lerp(ready, catchP, smooth01((t - 0.55) / 0.45)), pole: V3(s, 0.2, -0.5), hand: normalize(lerp(V3(0, 1, 0.4), V3(0, -0.1, 1), smooth01((t - 0.55) / 0.45))))
        } }
        return p
    }
    let k0 = solve(pose(0)), an = k0.lL.an
    var rules: [Rule] = [
        Rule("corpo in linea dalle ginocchia alle spalle (anca)", nil, 168...182) { $0.hip() },
        Rule("schiena neutra", nil, -10...6) { $0.spine },
        Rule("ginocchia ferme sul tappetino (cm)", nil, 0...0.5) { length($0.s.lL.kn - k0.lL.kn) },
        Rule("caviglie ferme (cm)", nil, 0...0.5) { length($0.s.lL.an - an) },
        Rule("si parte in ginocchio a busto eretto", 0, 0...6) { $0.trunk }
    ]
    if crossed { rules.append(Rule("braccia incrociate al petto (cm davanti al torace)", nil, 10...19) { $0.onChest($0.s.L.grip).z }) }
    rules.append(reverse ? Rule("in fondo il busto va indietro con anca distesa (gradi)", 1, 30...48) { $0.trunk }
                         : Rule("si scende controllando fin quasi a terra (gradi)", 1, 60...80) { $0.trunk })
    return Move(id: id, title: title, primary: reverse ? gQ : [.femorali], secondary: reverse ? [.addome] : [.glutei, .polpacci], cam: Cam(az: 80, el: 10), rest: reverse ? 1 : 0.6, frames: 30,
        pose: pose,
        props: { _, _ in
            var q = Props()
            q.box(V3(0, pad / 2, -12), V3(22, pad / 2, 20), round: 1.5)
            if !reverse {
                q.cyl(V3(-20, an.y + 8.4, an.z + 3), V3(20, an.y + 8.4, an.z + 3), 4.4, round: 1.5)
                for s: Float in [-1, 1] { q.cap(V3(s * 21, 1.6, an.z + 3), V3(s * 21, an.y + 8.4, an.z + 3), 1.6) }
                q.cap(V3(-21, 1.6, an.z + 3), V3(21, 1.6, an.z + 3), 1.6)
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta")
}

private func gKneeling() -> [Move] {
    [gNordic("nordic_curl", "Nordic curl", reverse: false, covers: ["nordic_curl"]),
     gNordic("glute_ham_raise_natural", "Glute-ham raise naturale", reverse: false, covers: ["fx_natural_glute_ham_raise", "fx_floor_glute_ham_raise"], crossed: true),
     gNordic("nordic_reverse", "Reverse nordic", reverse: true, covers: ["reverse_nordic"])]
}

// MARK: - polpacci

private enum GCalf { case body, barbell, dumbbells, machine, smith, single }

private func gStandingCalf(_ id: String, _ title: String, _ kind: GCalf, covers: [String]) -> Move {
    let H: Float = 10, bz: Float = 13, backBar = V3(0, 22.5, -9.9)
    let kg: Float = kind == .body || kind == .machine ? 0 : kind == .single ? 12 : 30
    func loadPoint(_ o: O) -> V3 { (kind == .barbell || kind == .smith) ? o.s.chest.pt(backBar) : kind == .single ? o.s.L.grip : o.gripC }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let phi = lerp(-18, 36, t)
        let (a, toe) = gFoot(V3(10, H, bz), phi)
        p.pitch = 2; p.lum = V3(-2, 0, 0); p.neck = V3(-2, 0, 0)
        p.root = V3(0, a.y + 84, a.z + 4)
        func set(_ p: inout Pose) {
            let dz = p.root.z - a.z
            p.root.y = a.y + (84.6 * 84.6 - dz * dz - 1).squareRoot()
            p.legL = .ik(a, pole: V3(0.08, 0, 1), toe: toe + V3(0.05, 0, 0))
            if kind == .single { p.legR = .fk(dirS(2, out: 0, side: -1), dirS(-92, side: -1), dirS(-10, side: -1)) }
            else { p.legR = .ik(V3(-a.x, a.y, a.z), pole: V3(-0.08, 0, 1), toe: V3(-toe.x, toe.y, toe.z) + V3(-0.05, 0, 0)) }
            let k = solve(p)
            switch kind {
            case .body:
                p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 7, 5)), pole: V3(s, 0, -0.5)) }
                p.grips { s in V3(0.3, 1, 0) }
            case .barbell, .smith:
                let b = k.chest.pt(backBar)
                p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
                p.grips { _ in V3(1, 0, 0) }
            case .dumbbells:
                p.arms { s in let h = k.arm(s).sh; return .grip(V3(s * 27, h.y - 61.7, h.z + 1), pole: V3(s * 0.3, 0, -1)) }
                p.grips { _ in V3(0, 0, 1) }
            case .machine:
                p.arms { s in .grip(k.chest.pt(V3(s * 24, 17, 15)), pole: V3(s * 0.3, -1, 0.1)) }
                p.grips { _ in V3(1, 0, 0) }
            case .single:
                let h = k.L.sh
                p.armL = .grip(V3(27, h.y - 61.7, h.z + 1), pole: V3(0.3, 0, -1))
                p.armR = .grip(V3(-33, 118, 24), pole: V3(-0.5, -1, -0.3))
                p.gripAxisL = V3(0, 0, 1); p.gripAxisR = V3(0, 1, 0)
            }
        }
        // il baricentro resta appena dietro l'avampiede, per tutta la corsa
        for _ in 0..<14 {
            set(&p)
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            let c = o.com(kg, loadPoint(o))
            p.root.z = max(a.z - 11, min(a.z + 16, p.root.z + (bz - 3 - c.z) * 0.9))
        }
        set(&p)
        return p
    }
    let mid = solve(pose(0.5))
    let heel = { (o: O) -> Float in o.s.lL.foot.pt(V3(0, -5, -Dim.ankleY)).y - H }
    var rules: [Rule] = [
        Rule("in basso il tallone scende sotto il gradino (cm)", 0, -8 ... -3) { heel($0) },
        Rule("in alto il tallone sale ben sopra il gradino (cm)", 1, 7...14) { heel($0) },
        Rule("avampiede fermo sul gradino, non scivola (cm)", nil, 0...0.3) { length($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)) - V3($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)).x, H, bz)) },
        Rule("ginocchio disteso ma non bloccato", nil, 162...180) { $0.knee() },
        Rule("baricentro, carico compreso, sopra l'avampiede (cm dal punto d'appoggio)", nil, -9...3) { o in o.com(kg, loadPoint(o)).z - bz },
        Rule("schiena neutra", nil, -10...6) { $0.spine },
        Rule("busto eretto", nil, 0...8) { $0.trunk }
    ]
    switch kind {
    case .barbell, .smith: rules.append(Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) })
    case .dumbbells: rules.append(Rule("braccia tese lungo i fianchi", nil, 165...180) { $0.elbow() })
    case .single: rules.append(Rule("l'altro piede non tocca il gradino (cm sopra)", nil, 5...80) { $0.s.lR.an.y - H - Dim.ankleY })
    default: break
    }
    return Move(id: id, title: title, primary: [.polpacci], cam: Cam(az: 112, el: 9), rest: 1, frames: 26,
        pose: pose,
        props: { k, t in
            var q = Props()
            q.step(0, bz + 13, w: 44, d: 30, h: H)
            switch kind {
            case .barbell: q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5)
            case .smith: q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); q.gSmith(solve(pose(0.5)).chest.pt(backBar).z)
            case .dumbbells: q.dumbbells(k)
            case .single:
                q.dumbbell(k.L.grip, axis: k.L.hand.r.columns.0)
                q.box(V3(-36, 62, 24), V3(1.6, 62, 1.6), round: 0.5)
            case .machine:
                var b = Build(); b.body(k)
                for s: Float in [-1, 1] {
                    let c = touch(b, from: k.chest.pt(V3(s * 11, 45, -1)), dir: -k.chest.r.columns.1, r: 4.4)
                    q.cyl(c - V3(0, 0, 6), c + V3(0, 0, 6), 4.4, round: 1.4)
                    q.cap(c + V3(s * 3, 2, -4), V3(s * 11, c.y, c.z - 26), 2)
                    q.cap(k.arm(s).grip - V3(4, 0, 0), k.arm(s).grip + V3(4, 0, 0), 1.3)
                    q.cap(k.arm(s).grip + V3(s * 3, 0, 0), V3(s * 14, c.y, c.z - 8), 1.4)
                }
                let y = touch(b, from: k.chest.pt(V3(11, 45, -1)), dir: -k.chest.r.columns.1, r: 4.4).y
                let z = mid.chest.pt(V3(0, 22, -28)).z
                q.cap(V3(-12, y, z), V3(12, y, z), 2.4); q.box(V3(0, 100, z - 14), V3(4, 100, 4), round: 1); q.cap(V3(0, y, z), V3(0, y, z - 12), 2.4)
            case .body:
                q.box(V3(-36, 55, bz + 12), V3(1.6, 55, 1.6), round: 0.5)
            }
            return q
        },
        rules: rules, covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum GSeatCalf { case machine, barbell, dumbbell }

private func gSeatedCalf(_ id: String, _ title: String, _ kind: GSeatCalf, covers: [String]) -> Move {
    let H: Float = 10, x: Float = 10
    let zf: Float = 43, bz = zf + 13
    let hipY = H + Dim.ankleY + Dim.sh + 0.5
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, hipY, 0); p.pitch = 2; p.lum = V3(2, 0, 0); p.tho = V3(2, 0, 0); p.neck = V3(-4, 0, 0)
        let phi = lerp(-18, 32, t)
        func ankle(_ s: Float) -> (V3, V3) { gFoot(V3(s * x, H, bz), phi) }
        let (al, tl) = ankle(1)
        p.legL = .ik(al, pole: V3(0.05, 1, 0.3), toe: tl + V3(0.04, 0, 0))
        if kind == .dumbbell { p.legR = .ik(V3(-22, Dim.ankleY, 42), pole: V3(-0.2, 1, 0.3), toe: V3(-0.15, 0, 1)) }
        else { let (ar, tr) = ankle(-1); p.legR = .ik(ar, pole: V3(-0.05, 1, 0.3), toe: tr + V3(-0.04, 0, 0)) }
        let k = solve(p), b = gBody(p)
        let lapY = touch(b, from: V3(x, 110, 33), dir: V3(0, -1, 0), r: 1.35, groups: [G.tL]).y
        switch kind {
        case .machine:
            p.arms { s in .grip(V3(s * 13, lapY + 9, 24), pole: V3(s, -0.4, -0.3)) }
            p.grips { _ in V3(1, 0, 0) }
        case .barbell:
            p.arms { s in .grip(V3(s * 27, lapY, 33), pole: V3(s, 0, -0.6)) }
            p.grips { _ in V3(1, 0, 0) }
        case .dumbbell:
            p.armL = .grip(V3(x, lapY + 4.6, 31), pole: V3(1, 0, -0.5))
            p.armR = .grip(k.pelvis.pt(V3(-22, 2, 4)), pole: V3(-1, 0, -0.5))
            p.gripAxisL = V3(0, 0, 1); p.gripAxisR = V3(0, 0, 1)
        }
        return p
    }
    func padY(_ t: Float) -> Float { touch(gBody(pose(t)), from: V3(x, 110, 33), dir: V3(0, -1, 0), r: 4.6, groups: [G.tL]).y }
    let hingeY = (padY(0) + padY(1)) / 2
    let heel = { (o: O) -> Float in o.s.lL.foot.pt(V3(0, -5, -Dim.ankleY)).y - H }
    return Move(id: id, title: title, primary: [.polpacci], cam: Cam(az: 74, el: 11), rest: 1, frames: 26,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.step(0, bz + 13, w: 44, d: 30, h: H)
            q.box(V3(0, hipY - 14.5, -1), V3(17, 3.5, 14), round: 2.4)
            q.cap(V3(0, 2, -1), V3(0, hipY - 17, -1), 2.6); q.cap(V3(-18, 2, -1), V3(18, 2, -1), 2.2)
            var b = Build(); b.body(k)
            let top = touch(b, from: V3(x, 110, 33), dir: V3(0, -1, 0), r: 1.35, groups: [G.tL]).y
            switch kind {
            case .machine:
                let c = touch(b, from: V3(x, 110, 33), dir: V3(0, -1, 0), r: 4.6, groups: [G.tL]).y
                q.cyl(V3(-19, c, 33), V3(19, c, 33), 4.6, round: 1.6)
                q.cap(V3(0, c + 4, 33), V3(0, c + 9, 24), 1.6); q.cap(V3(-18, c + 9, 24), V3(18, c + 9, 24), 1.35)
                q.cap(V3(24, c, 33), V3(24, hingeY, 80), 2); q.cap(V3(19, c, 33), V3(24, c, 33), 1.6); q.cap(V3(24, 2, 80), V3(24, hingeY, 80), 2.2)
            case .barbell: q.barbell(V3(0, top, 33), half: 80, plate: 16, collar: 65.5)
            case .dumbbell: q.dumbbell(k.L.grip, axis: V3(0, 0, 1))
            }
            return q
        },
        rules: [
            Rule("in basso il tallone scende sotto il gradino (cm)", 0, -8 ... -3) { heel($0) },
            Rule("in alto il tallone sale ben sopra il gradino (cm)", 1, 6...14) { heel($0) },
            Rule("avampiede fermo sul gradino, non scivola (cm)", nil, 0...0.3) { length($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)) - V3($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)).x, H, bz)) },
            Rule("ginocchio a circa 90 gradi", nil, 75...105) { $0.knee() },
            Rule("bacino fermo sul sedile (cm)", nil, 0...0.3) { length($0.s.pelvis.o - V3(0, hipY, 0)) },
            Rule("schiena neutra", nil, -8...8) { $0.spine }
        ],
        covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gCalves() -> [Move] {
    [gStandingCalf("calf_raise_bodyweight", "Sollevamenti sulle punte", .body, covers: ["bodyweight_calf_raise"]),
     gStandingCalf("calf_raise_machine", "Calf in piedi alla macchina", .machine, covers: ["standing_calf_machine"]),
     gStandingCalf("calf_raise_barbell", "Calf in piedi con bilanciere", .barbell, covers: ["barbell_calf_raise", "fx_standing_barbell_calf_raise"]),
     gStandingCalf("calf_raise_dumbbell", "Calf in piedi con manubri", .dumbbells, covers: ["fx_standing_dumbbell_calf_raise"]),
     gStandingCalf("calf_raise_single", "Calf con manubrio su una gamba", .single, covers: ["db_calf_raise"]),
     gStandingCalf("calf_raise_smith", "Calf al multipower", .smith, covers: ["fx_smith_machine_calf_raise"]),
     gSeatedCalf("calf_seated_machine", "Calf da seduto", .machine, covers: ["seated_calf_machine"]),
     gSeatedCalf("calf_seated_barbell", "Calf seduto con bilanciere", .barbell, covers: ["fx_barbell_seated_calf_raise"]),
     gSeatedCalf("calf_seated_dumbbell", "Calf seduto a una gamba con manubrio", .dumbbell, covers: ["fx_dumbbell_seated_one_leg_calf_raise"])]
}

// MARK: - hip thrust e ponti

private enum GThrust { case barbell, machine, smith, floor, floorBar, floorBand, floorSingle }

/// La schiena alta resta ferma sul suo appoggio (panca o pavimento) e il busto ruota attorno a quel punto.
private func gThrust(_ id: String, _ title: String, _ kind: GThrust, covers: [String]) -> Move {
    let onBench = kind == .barbell || kind == .machine || kind == .smith
    let top: Float = 42
    let pivot = V3(0, onBench ? top : 0.2, 0), v = V3(0, onBench ? 41 : 50.5, -11)
    let beta0: Float = onBench ? -35 : 0, beta1: Float = onBench ? -4 : 24.5
    let ankleZ: Float = onBench ? 85 : 77.5
    func rootAt(_ beta: Float) -> V3 { pivot - rotX(-90 - beta) * v }
    func body(_ t: Float) -> Pose {
        var p = Pose()
        let beta = lerp(beta0, beta1, t)
        p.root = rootAt(beta); p.pitch = -90 - beta; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0)
        p.neck = V3(onBench ? lerp(12, 34, t) : lerp(2, 40, t), 0, 0)
        p.legL = .ik(V3(12, Dim.ankleY, ankleZ), pole: V3(0.1, 1, 0.3), toe: V3(0.12, 0, 1))
        if kind == .floorSingle {
            var q = p; q.legR = q.legL
            let th = solve(q).lL, d = normalize(th.kn - th.hip)
            p.legR = .fk(d, d, V3(0, 0.8, 0.6))
        } else { p.legR = .ik(V3(-12, Dim.ankleY, ankleZ), pole: V3(-0.1, 1, 0.3), toe: V3(-0.12, 0, 1)) }
        return p
    }
    func barAt(_ p: Pose) -> V3 {
        let k = solve(p), b = gBody(p), from = k.pelvis.pt(V3(0, 3, 45))
        return touchBar(b, from: from, dir: k.pelvis.dir(V3(0, 0, -1)), r: kind == .machine ? 2.2 : 1.35, half: 18, groups: [G.torso, G.tL, G.tR])
    }
    func pose(_ t: Float) -> Pose {
        var p = body(t)
        let k = solve(p)
        switch kind {
        case .barbell, .smith, .floorBar, .machine:
            let c = barAt(p)
            p.arms { s in .grip(c + V3(s * (kind == .machine ? 25 : 22), 0, 0), pole: V3(s, 0.2, -0.5)) }
            p.grips { _ in V3(1, 0, 0) }
        default:
            p.arms { s in let h = k.arm(s).sh; return .palm(V3(s * 26, 3.2, h.z + 52), pole: V3(s * 0.4, 1, 0), hand: V3(0, 0, 1)) }
        }
        return p
    }
    let smithZ = barAt(body(1)).z
    var rules: [Rule] = [
        Rule("in alto anca distesa: busto e coscia in linea", 1, 170...184) { $0.hip() },
        Rule("in alto ginocchio piegato (circa 90 gradi su panca; meno da terra, con la coscia in salita)", 1, onBench ? 80...105 : 60...90) { $0.knee() },
        Rule("in alto stinco circa verticale", 1, 0...12) { $0.shin() },
        Rule("schiena neutra, senza inarcare", nil, -5...6) { $0.spine },
        Rule("mento verso il petto in alto (gradi)", 1, 25...45) { $0.headTilt },
        Rule("piede fermo a terra (cm)", nil, -0.2...0.2) { $0.s.lL.an.y - Dim.ankleY },
        Rule("appoggio della schiena alta che non si sposta (cm)", nil, 0...0.5) { length($0.s.pelvis.pt(v) - pivot) }
    ]
    rules.append(onBench ? Rule("in basso il bacino scende sotto la panca (cm sotto)", 0, 8...22) { top - $0.s.pelvis.o.y }
                         : Rule("in basso il bacino a terra (altezza del centro anca, cm)", 0, 10...15) { $0.s.pelvis.o.y })
    if kind == .floorSingle { rules.append(Rule("gamba libera tesa, in linea con la coscia d'appoggio", 1, 172...180) { $0.knee(-1) }) }
    if kind == .machine {
        rules.append(Rule("cintura appoggiata sulla piega dell'anca (cm)", nil, -0.8...0.8) { o in (-6...6).map { o.gap(o.gripC + V3(Float($0) / 6 * 14, 0, 0), 2.2, [G.torso, G.tL, G.tR]) }.min()! })
        rules.append(Rule("mani sui capi della cintura, ai lati del bacino (cm dalla mezzeria)", nil, 22...28) { abs($0.s.L.grip.x) })
    }
    rules.append(onBench ? Rule("schiena alta appoggiata sulla panca (cm d'aria)", nil, -1.5...1) { o in (0...9).map { gLow(o.b, 0, -18 + Float($0) * 2) }.min()! - (top - 0.4) }
                         : Rule("schiena alta appoggiata a terra (cm d'aria)", nil, -1.5...1) { o in (0...10).map { gLow(o.b, 0, -40 + Float($0) * 4) }.min()! - 0.6 })
    if kind == .barbell || kind == .smith || kind == .floorBar {
        rules.append(Rule("asta appoggiata sulla piega dell'anca (cm)", nil, -0.6...0.6) { o in (-8...8).map { o.gap(o.gripC + V3(Float($0) / 8 * 18, 0, 0), 1.35, [G.torso, G.tL, G.tR]) }.min()! })
    }
    return Move(id: id, title: title, primary: [.glutei], secondary: [.femorali], cam: Cam(az: 68, el: 13), rest: 1, frames: 30,
        pose: pose,
        props: { k, t in
            var q = Props()
            if onBench {
                q.box(V3(0, top - 5, -9), V3(48, 4.6, 11), round: 2.4)
                for s: Float in [-1, 1] { q.box(V3(s * 40, (top - 9) / 2, -9), V3(2.6, (top - 9) / 2, 2.6), round: 0.6); q.box(V3(s * 40, 2, -9), V3(3, 2, 14), round: 0.8) }
            } else { q.mat(z0: -45, z1: 105, half: 34) }
            switch kind {
            case .barbell, .floorBar: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 22.5, collar: 65.5)
            case .smith: q.barbell((k.L.grip + k.R.grip) / 2, half: 80, plate: 22.5, collar: 65.5); q.gSmith(smithZ)
            case .machine:
                var bb = Build(); bb.body(k)
                let pts = (-6...6).map { i -> V3 in touch(bb, from: k.pelvis.pt(V3(Float(i) * 3.2, 3, 45)), dir: k.pelvis.dir(V3(0, 0, -1)), r: 2.6, groups: [G.torso, G.tL, G.tR]) }
                let c = (k.L.grip + k.R.grip) / 2
                let lb = q.label(); q.plateLabels.insert(lb)
                for i in 0..<12 { q.cap(pts[i], pts[i + 1], 2.4, label: lb) }
                for (side, e) in [(Float(-1), pts[0]), (Float(1), pts[12])] {
                    let h = V3(side * 30, c.y, c.z)
                    q.cap(e, h, 1.6, label: lb)
                    let a = V3(side * 30, 5, 34)
                    q.cable(h, a); q.box(V3(a.x, 2.5, a.z), V3(3.5, 2.5, 8), round: 0.8)
                }
                q.box(V3(0, 1, 34), V3(34, 1, 5), round: 0.6)
            case .floorBand:
                var b = Build(); b.body(k); q.gBand(k, b, 20)
            default: break
            }
            return q
        },
        rules: rules, covers: covers, note: "Tecnica comune, fonte non letta" + (onBench ? "" : ". Da terra il ginocchio in alto sta sotto i 90 gradi: con spalle a terra e stinco verticale non può essere 90 (limite 60-90 scelto dopo la prima misura)"))
}

private func gHips() -> [Move] {
    [gThrust("hip_thrust_barbell", "Hip thrust con bilanciere", .barbell, covers: ["hip_thrust"]),
     gThrust("hip_thrust_machine", "Hip thrust alla macchina", .machine, covers: ["hip_thrust_machine"]),
     gThrust("hip_thrust_smith", "Hip thrust al multipower", .smith, covers: ["smith_hip_thrust"]),
     gThrust("glute_bridge", "Ponte glutei", .floor, covers: ["glute_bridge", "fx_butt_lift_bridge"]),
     gThrust("glute_bridge_single", "Ponte su una gamba", .floorSingle, covers: ["single_leg_bridge"]),
     gThrust("glute_bridge_barbell", "Ponte glutei con bilanciere", .floorBar, covers: ["fx_barbell_glute_bridge"]),
     gThrust("glute_bridge_band", "Ponte glutei con elastico", .floorBand, covers: ["band_glute_bridge", "fx_hip_lift_with_band"])]
}

// MARK: - leg curl da supino (palla, cinghie, dischetto), al cavo, camminata e altro

private enum GCurlOn { case ball, trx, slider, ballBridge }
/// Supino con il dorso alto fermo a terra: il bacino sale e i talloni, sul loro appoggio, vanno verso i glutei.
private func gHeelCurl(_ id: String, _ title: String, _ on: GCurlOn, covers: [String]) -> Move {
    let pivot = V3(0, 0.2, 0), v = V3(0, 50.5, -11)
    func rootAt(_ beta: Float) -> V3 { pivot - rotX(-90 - beta) * v }
    let ankleY: Float = on == .slider ? Dim.ankleY + 1.6 : on == .trx ? 48 : on == .ballBridge ? 52 : 51
    let R: Float = (ankleY - 6) / 2
    let beta0: Float = on == .slider ? 10 : on == .trx ? 18 : on == .ball ? 22 : 0
    let beta1: Float = on == .slider ? 24 : on == .trx ? 45 : on == .ball ? 45 : 40
    func farZ(_ beta: Float) -> Float { let h = rootAt(beta), dy = ankleY - h.y; return h.z + max(0, 84 * 84 - dy * dy).squareRoot() }
    let z0 = farZ(beta0)
    let z1: Float = {
        let h = rootAt(beta1), ky = h.y + Dim.th * sin(rad(beta1)), kz = h.z + Dim.th * cos(rad(beta1))
        return kz + max(0, Dim.sh * Dim.sh - (ky - ankleY) * (ky - ankleY)).squareRoot()
    }()
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let beta = lerp(beta0, beta1, t)
        p.root = rootAt(beta); p.pitch = -90 - beta; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(lerp(4, 30, beta / 36), 0, 0)
        let z = on == .ballBridge ? z1 : lerp(z0, z1, t)
        p.legs { s in .ik(V3(s * 10, ankleY, z), pole: V3(s * 0.05, 1, 0.1), toe: V3(s * 0.05, 1, 0.35)) }
        // il dorso alto resta appoggiato: la quota del bacino si corregge sul punto più basso della schiena
        for _ in 0..<4 {
            let b = gBody(p)
            p.root.y += 0.25 - (0...10).map { gLow(b, 0, -40 + Float($0) * 4) }.min()!
        }
        let k = solve(p)
        p.arms { s in let h = k.arm(s).sh; return .palm(V3(s * 26, 3.2, h.z + 52), pole: V3(s * 0.4, 1, 0), hand: V3(0, 0, 1)) }
        return p
    }
    var rules: [Rule] = [
        Rule("schiena alta appoggiata a terra (cm d'aria)", nil, -1.5...1) { o in (0...10).map { gLow(o.b, 0, -40 + Float($0) * 4) }.min()! - 0.6 },
        Rule("dorso alto che non scorre sul pavimento (cm)", nil, 0...0.8) { abs($0.s.pelvis.pt(v).z - pivot.z) },
        Rule("talloni sempre alla stessa altezza sull'appoggio (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - ankleY },
        Rule("schiena neutra, senza inarcare", nil, -5...6) { $0.spine },
        Rule("anche sempre alte: busto e coscia quasi in linea", on == .ballBridge ? 1 : nil, 155...184) { $0.hip() }
    ]
    if on == .ballBridge {
        rules += [Rule("ginocchia flesse sulla palla", nil, 75...125) { $0.knee() },
                  Rule("si parte col bacino a terra (altezza del centro anca, cm)", 0, 10...15) { $0.s.pelvis.o.y },
                  Rule("in alto spalle, anche e ginocchia in linea", 1, 170...184) { $0.hip() }]
    } else {
        rules += [Rule("partenza a gambe quasi distese", 0, 145...178) { $0.knee() },
                  Rule("talloni portati verso i glutei (angolo al ginocchio)", 1, 55...100) { $0.knee() },
                  Rule("bacino sempre sollevato da terra (altezza del centro anca, cm)", nil, 16...60) { $0.s.pelvis.o.y }]
    }
    return Move(id: id, title: title, primary: on == .ballBridge ? [.glutei] : [.femorali], secondary: on == .ballBridge ? [.femorali] : [.glutei], cam: Cam(az: 70, el: 12), rest: on == .ballBridge ? 1 : 0.5, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.mat(z0: -45, z1: 45, half: 34)
            let an = k.lL.an
            switch on {
            case .ball, .ballBridge:
                let z = an.z + 2, y = R
                q.cyl(V3(-R * 0.55, R, z), V3(R * 0.55, R, z), R, round: R * 0.55)
            case .trx:
                for s: Float in [-1, 1] {
                    let a = k.leg(s).an
                    q.torus(a, axis: k.leg(s).an - k.leg(s).kn, 7.9, 1.0); q.cap(a + V3(s * 8.4, 0, 0), V3(s * 19, 205, 105), 0.8)
                }
                q.box(V3(-40, 103, 105), V3(2.5, 103, 2.5), round: 1); q.box(V3(40, 103, 105), V3(2.5, 103, 2.5), round: 1); q.cap(V3(-40, 205, 105), V3(40, 205, 105), 2)
            case .slider:
                for s: Float in [-1, 1] { let a = k.leg(s).an; q.cyl(V3(a.x, 0.2, a.z + 1), V3(a.x, 1.5, a.z + 1), 9, round: 0.5) }
            }
            return q
        },
        rules: rules, covers: covers, feetMove: on != .ballBridge, note: "Tecnica comune, fonte non letta")
}

private func gCableCurl() -> Move {
    let front: Float = 62
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, Dim.hipY - 0.6 + 4, 0); p.pitch = 12; p.lum = V3(-2, 0, 0); p.neck = V3(-8, 0, 0)
        p.legR = .ik(V3(-10, Dim.ankleY + 4, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        let a = lerp(-6, -105, t)
        p.legL = .fk(dirS(4, side: 1), dirS(a, side: 1), dirS(a + 92, side: 1))
        p.arms { s in .grip(V3(s * 16, 112, 36), pole: V3(s * 0.7, -1, -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let knee0 = solve(pose(0)).lL.kn
    return Move(id: "leg_curl_cable", title: "Leg curl in piedi al cavo", primary: [.femorali], secondary: [.polpacci], cam: Cam(az: 72, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let l = k.lL, d = normalize(l.an - l.kn), c = l.an - d * 5, pl = V3(14, 8, front + 6)
            q.torus(c, axis: d, 6.2, 1.3)
            q.pulley(pl, column: V3(14, 0, front + 14), height: 130); q.cable(pl, c + normalize(pl - c) * 6)
            q.cap(V3(-22, 112, 36), V3(22, 112, 36), 1.7)
            for s: Float in [-1, 1] { q.cap(V3(s * 22, 0, 36), V3(s * 22, 112, 36), 2.2) }
            q.step(-11, 2, w: 16, d: 30, h: 4)
            return q
        },
        rules: [
            Rule("partenza a gamba quasi tesa", 0, 165...180) { $0.knee(1) },
            Rule("flessione (angolo al ginocchio)", 1, 60...85) { $0.knee(1) },
            Rule("coscia ferma (ginocchio spostato dalla partenza, cm)", nil, 0...0.5) { length($0.s.lL.kn - knee0) },
            Rule("gamba d'appoggio tesa", nil, 165...180) { $0.knee(-1) },
            Rule("piede d'appoggio fermo sul rialzo di 4 cm (cm)", nil, -0.3...0.3) { $0.s.lR.an.y - Dim.ankleY - 4 },
            Rule("piede che lavora sollevato da terra (cm)", nil, 1...70) { $0.s.lL.an.y - Dim.ankleY },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("busto fermo", nil, 8...18) { $0.trunk }
        ],
        covers: ["cable_leg_curl"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum GSwing { case rearRaise, rearBand, frontRaise, kneeBand, adductCable, adductBand }
/// In piedi su una gamba (destra), mano a un sostegno: la sinistra si muove dall'anca.
private func gSwing(_ id: String, _ title: String, _ kind: GSwing, covers: [String]) -> Move {
    let adduct = kind == .adductCable || kind == .adductBand, knee = kind == .kneeBand, front = kind == .frontRaise
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(-1.5, Dim.hipY - 0.6, 0); p.pitch = 2; p.lum = V3(-1, 0, 0); p.neck = V3(-2, 0, 0)
        p.legR = .ik(V3(-8, Dim.ankleY, 0), pole: V3(-0.05, 0, 1), toe: V3(-0.05, 0, 1))
        switch kind {
        case .rearRaise, .rearBand:
            let a = lerp(-13, -32, t)
            p.legL = .fk(dirS(a, side: 1), dirS(a - 2, side: 1), dirS(92, side: 1))
        case .frontRaise:
            let a = lerp(13, 80, t)
            p.legL = .fk(dirS(a, side: 1), dirS(a, side: 1), dirS(lerp(94, 175, t), side: 1))
        case .kneeBand:
            let a = lerp(-13, 92, t), sh = lerp(-15, -8, t)
            p.legL = .fk(dirS(a, side: 1), dirS(sh, side: 1), dirS(lerp(92, 74, t), side: 1))
        case .adductCable, .adductBand:
            let out = lerp(26, -17, t), fwd = lerp(11, 16, t)
            p.legL = .fk(dirS(fwd, out: out, side: 1), dirS(fwd - 3, out: out, side: 1), dirS(fwd + 80, out: out, side: 1))
        }
        p.armR = .grip(V3(-38, 106, 10), pole: V3(-0.5, -0.6, -1))
        p.armL = .fk(dirS(4, out: 9, side: 1), dirS(14, out: 4, side: 1))
        p.gripAxisR = V3(0, 1, 0)
        return p
    }
    var rules: [Rule] = [
        Rule("gamba d'appoggio tesa", nil, 165...180) { $0.knee(-1) },
        Rule("piede d'appoggio a terra (cm)", nil, -0.3...0.3) { $0.s.lR.an.y - Dim.ankleY },
        Rule("busto eretto e fermo (gradi)", nil, 0...5) { $0.trunk },
        Rule("schiena neutra", nil, -8...6) { $0.spine },
        Rule("mano ferma sul sostegno (cm)", nil, 0...0.5) { length($0.s.R.grip - V3(-38, 106, 10)) },
        Rule("il piede che si muove non tocca terra (cm)", nil, -0.3...90) { $0.s.lL.an.y - Dim.ankleY }
    ]
    switch kind {
    case .rearRaise, .rearBand: rules += [Rule("gamba che si muove tesa", nil, 170...180) { $0.knee(1) },
        Rule("in alto il piede va dietro, senza esagerare (cm dietro)", 1, 35...55) { -$0.s.lL.an.z }]
    case .frontRaise: rules += [Rule("gamba che si muove tesa", nil, 170...180) { $0.knee(1) },
        Rule("in alto la gamba sale avanti (cm avanti)", 1, 70...90) { $0.s.lL.an.z }]
    case .kneeBand: rules += [Rule("in alto ginocchio al petto: coscia almeno orizzontale (gradi)", 1, 0...10) { $0.thigh(1) },
        Rule("in alto il ginocchio e' flesso", 1, 70...100) { $0.knee(1) }]
    case .adductCable, .adductBand: rules += [Rule("gamba che si muove tesa", nil, 170...180) { $0.knee(1) },
        Rule("si parte con la gamba aperta verso l'ancoraggio (cm dalla mezzeria)", 0, 35...55) { $0.s.lL.an.x },
        Rule("finisce davanti, oltre la gamba d'appoggio (cm oltre la mezzeria)", 1, 10...30) { -$0.s.lL.an.x },
        Rule("passa davanti: cm fra le caviglie in avanti", 1, 15...35) { $0.s.lL.an.z - $0.s.lR.an.z }]
    }
    let prim: [Mu] = front || knee ? [.quadricipiti] : adduct ? [] : [.glutei]
    return Move(id: id, title: title, primary: prim, secondary: kind == .rearRaise || kind == .rearBand ? [.femorali] : [], cam: Cam(az: adduct ? 20 : 68, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.cap(V3(-38, 0, 10), V3(-38, 128, 10), 2.4); q.box(V3(-38, 1.5, 10), V3(10, 1.5, 10), round: 0.8)
            let l = k.lL, d = normalize(l.an - l.kn), c = l.an - d * 5
            var anchor: V3? = nil
            switch kind {
            case .rearBand: anchor = V3(9, 9, 52)
            case .kneeBand: anchor = V3(9, 9, -62)
            case .adductCable: anchor = V3(66, 8, 8)
            case .adductBand: anchor = V3(66, 9, 8)
            default: break
            }
            guard let a = anchor else { return q }
            q.torus(c, axis: d, 6.2, 1.3)
            if kind == .adductCable { q.pulley(a, column: a + V3(8, -8, 0), height: 130) }
            else { q.cap(V3(a.x, 0, a.z), V3(a.x, 34, a.z), 2.4); q.box(V3(a.x, 1.5, a.z), V3(9, 1.5, 9), round: 0.8) }
            q.cable(a, c + normalize(a - c) * 6)
            return q
        },
        rules: rules, covers: covers, load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gDonkey(_ id: String, _ title: String, machine: Bool, covers: [String]) -> Move {
    let H: Float = 10, bz: Float = 13
    let (am, _) = gFoot(V3(10, H, bz), 9)
    var mid = Pose(); mid.pitch = 86; mid.lum = V3(-2, 0, 0); mid.root = V3(0, am.y + 84.5, am.z - 3)
    let gy = solve(mid).L.sh.y - 36
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let (a, toe) = gFoot(V3(10, H, bz), lerp(-18, 36, t))
        p.pitch = 86; p.lum = V3(-2, 0, 0); p.neck = V3(-30, 0, 0)
        let dz: Float = -3
        p.root = V3(0, a.y + (84.6 * 84.6 - dz * dz - 1).squareRoot(), a.z + dz)
        p.legs { s in .ik(V3(s * a.x, a.y, a.z), pole: V3(s * 0.08, 0, 1), toe: V3(s * toe.x, toe.y, toe.z) + V3(s * 0.05, 0, 0)) }
        let k = solve(p)
        p.arms { s in .grip(V3(s * 20, gy, bz + 58), pole: V3(s * 0.6, -0.4, -1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let grip0 = solve(pose(0)).L.grip
    let heel = { (o: O) -> Float in o.s.lL.foot.pt(V3(0, -5, -Dim.ankleY)).y - H }
    let b = gBody(pose(0)), ref = solve(pose(0)).pelvis
    let padLocal: V3 = ref.r.transpose * (gFace(b, ref.pt(V3(0, 2, -14)), n: ref.dir(V3(0, 0, 1)), up: ref.dir(V3(0, 1, 0)), long: 8, wide: 9) - ref.o)
    return Move(id: id, title: title, primary: [.polpacci], cam: Cam(az: 74, el: 9), rest: 1, frames: 26,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.step(0, bz + 13, w: 44, d: 30, h: H)
            let g = (k.L.grip + k.R.grip) / 2
            q.cap(V3(-28, g.y, g.z), V3(28, g.y, g.z), 1.8)
            for s: Float in [-1, 1] { q.cap(V3(s * 28, 0, g.z), V3(s * 28, g.y, g.z), 2.2) }
            if machine {
                let c = k.pelvis.pt(padLocal), n = k.pelvis.dir(V3(0, 0, 1))
                q.pad(c, normal: n, up: k.pelvis.dir(V3(0, 1, 0)), halfLong: 9, halfWide: 14, thick: 6)
                let top = c - n * 6, hinge = V3(-30, top.y, top.z - 40)
                let post = solve(pose(1)).pelvis.pt(padLocal).y + 14
                q.cap(top, V3(-30, top.y, top.z), 2); q.cap(V3(-30, top.y, top.z), hinge, 2.2); q.cap(V3(-30, post, hinge.z), V3(-30, 0, hinge.z), 2.6); q.cyl(hinge - V3(0, 4, 0), hinge + V3(0, 4, 0), 4, round: 0.8)
            }
            return q
        },
        rules: [
            Rule("in basso il tallone scende sotto il rialzo (cm)", 0, -8 ... -3) { heel($0) },
            Rule("in alto il tallone sale ben sopra il rialzo (cm)", 1, 7...14) { heel($0) },
            Rule("avampiede fermo sul rialzo, non scivola (cm)", nil, 0...0.3) { length($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)) - V3($0.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)).x, H, bz)) },
            Rule("gambe quasi tese", nil, 162...180) { $0.knee() },
            Rule("busto piegato a circa 90 gradi", nil, 80...95) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("mani sull'appoggio (cm di spostamento)", nil, 0...3) { length($0.s.L.grip - grip0) }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta")
}

private func gShrimp() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let hy = lerp(Dim.hipY - 1.1, 50, t)
        p.root = V3(0, hy, 0); p.pitch = lerp(1.5, 42, t); p.lum = V3(lerp(-1, 4, t), 0, 0); p.neck = V3(lerp(-4, -28, t), 0, 0)
        p.legL = .ik(V3(9, Dim.ankleY, 0), pole: V3(0.12, 0, 1), toe: V3(0.12, 0, 1))
        let kneeY = lerp(49.5, 7, t)
        let th = -acos(max(-1, min(1, (hy - kneeY) / Dim.th))) * 180 / .pi
        let sh = lerp(-171, -170, t)
        p.legR = .fk(dirS(th, side: -1), dirS(sh, side: -1), dirS(sh - 20, side: -1))
        for _ in 0..<14 {
            let k = solve(p)
            // la mano va sulla caviglia; se il braccio non basta si ferma al limite della sua lunghezza
            let sh0 = k.arm(-1).sh, want = lerp(k.lR.an, k.lR.kn, 0.08) + V3(-5.5, 0, 0)
            let reach = Dim.ua + Dim.fa + Dim.grip - 0.3, far = length(want - sh0)
            p.armR = .grip(far > reach ? sh0 + (want - sh0) * (reach / far) : want, pole: V3(-1, 0, -0.5))
            p.armL = .fk(dirS(lerp(8, 80, t), out: 6, side: 1), dirS(lerp(20, 92, t), side: 1))
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            p.root.z += (5 - o.com(0, .zero).z) * 0.9
        }
        return p
    }
    return Move(id: "squat_shrimp", title: "Shrimp squat", primary: gQ, secondary: gGF, cam: Cam(az: 72, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { _, _ in Props() },
        rules: [
            Rule("in basso il ginocchio posteriore sfiora terra (cm del centro ginocchio)", 1, 5...9) { $0.s.lR.kn.y },
            Rule("tallone d'appoggio a terra (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
            Rule("piede posteriore tenuto dalla mano dello stesso lato (cm)", nil, 0...9) { length($0.s.R.grip - $0.s.lR.an) },
            Rule("piede posteriore mai a terra (cm)", nil, 8...95) { $0.s.lR.an.y },
            Rule("busto avanti in basso, per equilibrio", 1, 30...55) { $0.trunk },
            Rule("si parte in piedi", 0, 160...180) { $0.knee(1) },
            Rule("ginocchio d'appoggio nel piano della gamba (cm)", nil, 0...7) { gKneeSide($0, 1) },
            Rule("baricentro sopra il piede d'appoggio (cm dalla caviglia)", nil, 0...10) { $0.com(0, .zero).z }
        ],
        covers: ["shrimp_squat"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gCurtsy() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let step = smooth01(min(1, t * 2)), down = smooth01(max(0, t * 2 - 1))
        p.root = V3(lerp(0, 3, step), lerp(lerp(Dim.hipY - 1.1, 84, step), 56.8, down), lerp(0, -18, step))
        p.pitch = lerp(3, 14, t); p.lum = V3(-1, 0, 0); p.neck = V3(-6, 0, 0)
        p.legL = .ik(V3(10, Dim.ankleY, 0), pole: V3(0.12, 0, 1), toe: V3(0.1, 0, 1))
        let (a, toe) = gFoot(V3(lerp(-10, 24, step), 0.8 + 7 * sin(.pi * step), lerp(13, -43, step)), lerp(0, 55, step), at: 16, side: -1)
        p.legR = .ik(a, pole: V3(lerp(-0.1, 0.1, step), lerp(0, -0.3, down), 1), toe: toe)
        let k = solve(p)
        p.arms { s in let h = k.arm(s).sh; return .grip(V3(s * 7, h.y - 24, h.z + 24), pole: V3(s, -0.5, -0.2)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "lunge_curtsy", title: "Curtsy lunge (affondo incrociato dietro)", primary: gQ, secondary: [.glutei, .femorali], cam: Cam(az: 28, el: 12), rest: 1, frames: 30,
        pose: pose,
        props: { _, _ in Props() },
        rules: [
            Rule("piede anteriore fermo a terra (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
            Rule("il piede dietro incrocia oltre quello anteriore (cm di lato)", 1, 5...30) { $0.s.lR.an.x - $0.s.lL.an.x },
            Rule("piede posteriore dietro (cm)", 1, 25...55) { $0.s.lL.an.z - $0.s.lR.an.z },
            Rule("in basso ginocchio anteriore circa 90 gradi", 1, 75...105) { $0.knee(1) },
            Rule("in basso ginocchio posteriore vicino a terra senza toccare (cm del centro)", 1, 7...22) { $0.s.lR.kn.y },
            Rule("busto quasi eretto", nil, 0...20) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("si parte in piedi", 0, 160...180) { $0.knee(1) }
        ],
        covers: ["curtsy_lunge"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gVerticalPress() -> Move {
    let root = V3(0, 12, 0)
    func ankle(_ s: Float, _ t: Float) -> V3 { V3(s * 13, root.y + lerp(83.3, 57, t), root.z - 6) }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = root; p.pitch = -90; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(10, 0, 0)
        p.legs { s in .ik(ankle(s, t), pole: V3(s * 0.2, 0.1, -1), toe: V3(s * 0.12, 0, -1)) }
        p.arms { s in .grip(V3(s * 27, 8, root.z - 2), pole: V3(s, 0.5, -0.4)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "leg_press_vertical", title: "Pressa verticale", primary: gQ, secondary: gGF, cam: Cam(az: 80, el: 3), rest: 1, frames: 30,
        pose: pose,
        props: { _, t in
            var q = Props()
            q.mat(z0: -88, z1: 20, half: 32)
            let y = ankle(1, t).y + Dim.ankleY + 2.6, z = ankle(1, t).z - 6
            q.box(V3(0, y, z), V3(27, 2.5, 16), round: 1.2)
            let pz = root.z + 30
            for s: Float in [-1, 1] {
                q.cap(V3(s * 34, 0, pz), V3(s * 34, 132, pz), 2.2); q.cap(V3(s * 27, y, z), V3(s * 34, y, pz), 1.8)
                q.box(V3(s * 34, 1.5, pz), V3(4, 1.5, 12), round: 0.8)
                q.cap(V3(s * 27, 0, root.z - 2), V3(s * 27, 8, root.z - 2), 1.6); q.cap(V3(s * 27, 8, root.z - 8), V3(s * 27, 8, root.z + 4), 1.4)
            }
            return q
        },
        rules: [
            Rule("in alto ginocchia tese ma non bloccate", 0, 150...172) { $0.knee() },
            Rule("in basso ginocchia circa a 90 gradi", 1, 70...102) { $0.knee() },
            Rule("talloni e piedi sulla pedana (cm dalla faccia)", nil, -0.6...0.6) { o in o.s.lL.foot.pt(V3(0, -4, -Dim.ankleY)).y - (ankle(1, o.t).y + Dim.ankleY) },
            Rule("bacino a terra, non si stacca (cm d'aria)", nil, -1.5...1) { o in gLow(o.b, 0, o.s.pelvis.o.z, [G.torso]) - 0.6 },
            Rule("schiena alta appoggiata (cm d'aria)", nil, -2...1.5) { o in (0...8).map { gLow(o.b, 0, o.s.pelvis.o.z - 20 - Float($0) * 4) }.min()! - 0.6 },
            Rule("schiena neutra", nil, -10...10) { $0.spine },
            Rule("ginocchio nel piano della gamba (cm)", nil, 0...9) { gKneeSide($0, 1) }
        ],
        covers: ["vertical_leg_press"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gReverseHyper() -> Move {
    let H: Float = 108
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, H, 0); p.pitch = 90; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-14, 0, 0)
        let a = lerp(-8, -86, t)
        p.legs { s in .fk(dirS(a, out: 2, side: s), dirS(a + 2, out: 2, side: s), dirS(a + 60, side: s)) }
        p.arms { s in .grip(V3(s * 25, H - 20, 56), pole: V3(s, 0, -0.3)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    let pivot = V3(0, H, 0)
    /// rullo dietro le caviglie, solidale alla gamba
    func rollerAt(_ k: Skel) -> V3 {
        let d = normalize(k.lL.an - k.lL.kn), back = normalize(cross(V3(1, 0, 0), d))
        let p = k.lL.an - d * 8 + (back.z < 0 ? back : -back) * 8.6
        return V3(0, p.y, p.z)
    }
    let arm = length(rollerAt(solve(pose(0))) - pivot)
    let b = gBody(pose(0))
    let top = gFace(b, V3(0, H - 11, 26), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 20).y + 0.3
    return Move(id: "hyper_reverse", title: "Reverse hyper", primary: [.glutei, .femorali], cam: Cam(az: 70, el: 10), rest: 0.6, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, top - 5, 30), V3(17, 5, 28), round: 2.6)
            for s: Float in [-1, 1] {
                q.cap(V3(s * 15, 0, 48), V3(s * 15, top - 8, 48), 2.6); q.cap(V3(s * 15, 1.5, -10), V3(s * 15, 1.5, 60), 2)
                q.cap(V3(s * 25, H - 27, 56), V3(s * 25, H - 13, 56), 1.4); q.cap(V3(s * 25, H - 26, 56), V3(s * 15, top - 14, 48), 1.6)
            }
            let rc = rollerAt(k)
            q.cyl(V3(-17, rc.y, rc.z), V3(17, rc.y, rc.z), 4.2, round: 1.5)
            q.cap(V3(-24, rc.y, rc.z), V3(24, rc.y, rc.z), 1.3)
            for s: Float in [-1, 1] {
                q.cap(V3(s * 24, pivot.y, pivot.z), V3(s * 24, rc.y, rc.z), 1.6)
                q.cyl(V3(s * 22, pivot.y, pivot.z), V3(s * 27, pivot.y, pivot.z), 3.2, round: 0.8)
                q.cap(V3(s * 24, pivot.y, pivot.z), V3(s * 15, top - 8, 20), 1.8)
            }
            return q
        },
        rules: [
            Rule("partenza con le gambe in basso (gradi dall'orizzontale, sotto)", 0, -88 ... -70) { o in let d = o.s.lL.an - o.s.lL.hip; return asin(d.y / length(d)) * 180 / .pi },
            Rule("in alto gambe in linea col busto, non oltre (gradi dall'orizzontale)", 1, -10...2) { o in let d = o.s.lL.an - o.s.lL.hip; return asin(d.y / length(d)) * 180 / .pi },
            Rule("gambe quasi tese", nil, 165...180) { $0.knee() },
            Rule("busto fermo, orizzontale sulla panca", nil, 85...95) { $0.trunk },
            Rule("schiena neutra, senza inarcare", nil, -6...6) { $0.spine },
            Rule("piedi mai a terra (cm)", nil, 6...130) { $0.s.lL.an.y },
            Rule("mani sulle maniglie, ferme (cm)", nil, 0...0.5) { length($0.s.L.grip - V3(25, H - 20, 56)) },
            Rule("rullo su un braccio di lunghezza fissa (cm di variazione)", nil, 0...0.5) { abs(length(rollerAt($0.s) - pivot) - arm) }
        ],
        covers: ["fx_reverse_hyperextension"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum GJump { case rocket, buttDouble, buttSingle }
private func gJump(_ id: String, _ title: String, _ kind: GJump, covers: [String]) -> Move {
    let single = kind == .buttSingle, rocket = kind == .rocket
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let low: Float = rocket ? 62 : 84, up: Float = rocket ? Dim.hipY + 16 : Dim.hipY + 12
        // metà corsa: spinta da terra fino all'estensione; seconda metà: volo
        let push = smooth01(min(1, t * 2)), air = smooth01(max(0, t * 2 - 1))
        let y = lerp(lerp(low, Dim.hipY - 0.4, push), up, air)
        p.root = V3(0, y, 0); p.pitch = lerp(rocket ? 38 : 14, 2, push); p.lum = V3(-1, 0, 0); p.neck = V3(lerp(rocket ? -24 : -8, -2, push), 0, 0)
        func foot(_ s: Float) -> Leg {
            let lift = y - (Dim.hipY - 0.4)
            if rocket { return .ik(V3(s * 12, Dim.ankleY + max(0, lift), 0), pole: V3(s * 0.15, 0, 1), toe: V3(s * 0.12, -0.55 * air, 1)) }
            let ground = V3(s * 10, Dim.ankleY + max(0, lift), 0)
            if lift <= 2 { return .ik(ground, pole: V3(s * 0.1, 0, 1), toe: V3(s * 0.08, 0, 1)) }
            let sh = lerp(0, -128, air)
            return .fk(dirS(lerp(0, -6, air), side: s), dirS(sh, side: s), dirS(sh + 99, side: s))
        }
        p.legL = foot(1)
        p.legR = single ? .fk(dirS(12, side: -1), dirS(-100, side: -1), dirS(-20, side: -1)) : foot(-1)
        if rocket { p.arms { s in .fk(dirS(lerp(-45, 164, t), out: 10, side: s), dirS(lerp(-40, 168, t), out: 7, side: s)) } }
        else { p.arms { s in .fk(dirS(lerp(-6, 8, t), out: 9, side: s), dirS(lerp(4, 40, t), out: 4, side: s)) } }
        return p
    }
    var rules: [Rule] = [
        Rule("in volo i piedi sono staccati da terra (cm)", 1, 6...80) { $0.s.lL.an.y - Dim.ankleY },
        Rule("si parte con i piedi a terra (cm)", 0, -0.3...0.3) { $0.s.lL.an.y - Dim.ankleY },
        Rule("schiena neutra", nil, -10...8) { $0.spine },
        Rule("busto mai troppo piegato (gradi)", nil, 0...42) { $0.trunk },
        Rule("in volo busto eretto", 1, 0...8) { $0.trunk }
    ]
    if rocket { rules += [Rule("partenza in squat basso (angolo al ginocchio)", 0, 70...105) { $0.knee() },
                          Rule("in volo gambe tese", 1, 165...180) { $0.knee() },
                          Rule("in volo braccia in alto (cm sopra le spalle)", 1, 45...70) { $0.gripC.y - ($0.s.L.sh.y + $0.s.R.sh.y) / 2 }] }
    else { rules += [Rule("partenza a ginocchia morbide", 0, 120...165) { $0.knee() },
                     Rule("in volo il tallone va verso il gluteo (angolo al ginocchio)", 1, 40...65) { $0.knee() }] }
    if single { rules.append(Rule("l'altra gamba resta sollevata (cm)", nil, 10...90) { $0.s.lR.an.y - Dim.ankleY }) }
    return Move(id: id, title: title, primary: rocket ? gQ : [.femorali], secondary: rocket ? gGF : [.glutei, .polpacci], cam: Cam(az: 66, el: 9), rest: 0.4, frames: 24,
        pose: pose,
        props: { _, _ in Props() },
        rules: rules, covers: covers, load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gKneelingSquat() -> Move {
    let backBar = V3(0, 22.5, -9.9), knee = V3(10, 6.4, 0)
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let a = lerp(4, 65, t)
        p.root = V3(0, knee.y + Dim.th * cos(rad(a)), -Dim.th * sin(rad(a))); p.pitch = lerp(2, 10, t); p.lum = V3(-1, 0, 0); p.neck = V3(lerp(-3, -8, t), 0, 0)
        p.legs { s in .fk(dirS(a, side: s), dirS(-94, side: s), dirS(-90, side: s)) }
        let k = solve(p), b = k.chest.pt(backBar)
        p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "squat_kneeling", title: "Squat in ginocchio con bilanciere", primary: [.glutei], secondary: [.quadricipiti], cam: Cam(az: 80, el: 8), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -55, z1: 18, half: 30); q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); return q },
        rules: [
            Rule("ginocchia a terra e ferme (altezza del centro, cm)", nil, 5.5...7) { $0.s.lL.kn.y },
            Rule("si parte con le anche sopra le ginocchia (cm)", 0, 0...6) { $0.s.lL.kn.z - $0.s.lL.hip.z },
            Rule("in basso seduti indietro verso i talloni (cm del bacino sopra la caviglia)", 1, 8...24) { $0.s.lL.hip.y - $0.s.lL.an.y },
            Rule("busto alto: inclinazione (gradi)", nil, 0...14) { $0.trunk },
            Rule("baricentro, asta compresa, fra caviglie e ginocchia (cm davanti alla caviglia)", nil, 0...40) { $0.com(60, $0.s.chest.pt(backBar)).z - $0.s.lL.an.z },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) }
        ],
        covers: ["fx_kneeling_squat"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum GOneLeg { case bar, highBox, smith }
/// Accosciata sulla sola gamba sinistra, la destra tesa avanti.
private func gOneLeg(_ id: String, _ title: String, _ kind: GOneLeg, covers: [String]) -> Move {
    let H: Float = kind == .highBox ? 45 : 0, fz: Float = 0, backBar = V3(0, 22.5, -9.9)
    let depth: Float = kind == .bar ? 56 : 45; _ = fz
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, H + lerp(Dim.hipY - 1.1, depth, t), 0)
        p.pitch = lerp(3, kind == .smith ? 28 : 40, t); p.lum = V3(lerp(-1, 2, t), 0, 0); p.neck = V3(lerp(-1, -26, t), 0, 0)
        p.legL = .ik(V3(9, H + Dim.ankleY, 0), pole: V3(0.12, 0, 1), toe: V3(0.12, 0, 1))
        let q = 1 - (1 - t) * (1 - t)
        let th = lerp(22, kind == .highBox ? 46 : 84, q), sh = lerp(18, kind == .highBox ? 42 : 80, q)
        p.legR = .fk(dirS(th, out: kind == .highBox ? 7 : 2, side: -1), dirS(sh, out: kind == .highBox ? 5 : 0, side: -1), dirS(sh + 85, side: -1))
        for _ in 0..<14 {
            let k = solve(p)
            switch kind {
            case .bar:
                let b = k.chest.pt(backBar)
                p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
                p.grips { _ in V3(1, 0, 0) }
            case .highBox: p.arms { s in .fk(dirS(lerp(8, 82, t), out: 5, side: s), dirS(lerp(18, 92, t), side: s)) }
            case .smith:
                let y = k.arm(1).sh.y - 6
                p.arms { s in .grip(V3(s * 24, y, 46), pole: V3(s * 0.4, -1, -0.1)) }
                p.grips { _ in V3(1, 0, 0) }
            }
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            if kind == .smith { p.root.z = lerp(1, -15, t) }
            else { p.root.z += (4.5 - (kind == .bar ? s.chest.pt(backBar).z * 0.5 + o.com(40, s.chest.pt(backBar)).z * 0.5 : o.com(0, .zero).z)) * 0.9 }
        }
        return p
    }
    var rules: [Rule] = [
        Rule("tallone d'appoggio fermo (cm)", nil, -0.3...0.3) { $0.s.lL.an.y - H - Dim.ankleY },
        Rule("si parte in piedi", 0, 160...180) { $0.knee(1) },
        Rule("gamba libera tesa avanti", nil, 165...180) { $0.knee(-1) },
        Rule("piede libero mai a terra (cm)", nil, 2...140) { $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y },
        Rule("in basso coscia d'appoggio verso il parallelo (gradi; positivo = anca sotto)", 1, kind == .bar ? -30 ... -8 : -10...15) { $0.thigh(1) },
        Rule("schiena quasi neutra", nil, -12...12) { $0.spine },
        Rule("ginocchio nel piano della gamba (cm)", nil, 0...7) { gKneeSide($0, 1) }
    ]
    if kind == .bar { rules.append(Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) })
        rules.append(Rule("asta sopra il piede d'appoggio (cm dalla caviglia)", nil, 0...12) { $0.s.chest.pt(backBar).z }) }
    if kind == .highBox { rules.append(Rule("la gamba libera scende oltre il piano del box (cm sotto, in alto)", 0, -12...12) { H - $0.s.lR.foot.pt(V3(0, -6, -Dim.ankleY)).y })
        rules.append(Rule("baricentro sopra il piede d'appoggio (cm dalla caviglia)", nil, 0...10) { $0.com(0, .zero).z }) }
    if kind == .smith { rules.append(Rule("sbarra guidata: ferma sulla verticale (cm)", nil, 45...47) { $0.gripC.z })
        rules.append(Rule("sbarra davanti, all'altezza del petto (cm sotto le spalle)", nil, 3...10) { $0.s.L.sh.y - $0.gripC.y }) }
    return Move(id: id, title: title, primary: gQ, secondary: gGF, cam: Cam(az: 60, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            switch kind {
            case .bar: q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5)
            case .highBox: q.box(V3(12, H / 2, -2), V3(15, H / 2, 17), round: 1.5)
            case .smith:
                let g = (k.L.grip + k.R.grip) / 2
                q.barbell(g, half: 80, plate: 10, collar: 65.5); q.gSmith(46)
            }
            return q
        },
        rules: rules, covers: covers, load: nil, note: "Tecnica comune, fonte non letta")
}

private func gSideSplit() -> Move {
    let backBar = V3(0, 22.5, -9.9)
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(lerp(0, 24, t), lerp(77, 56.5, t), lerp(-1, -18, t))
        p.pitch = lerp(6, 40, t); p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(lerp(-2, -22, t), 0, 0)
        p.legs { s in .ik(V3(s * 52, Dim.ankleY, 0), pole: V3(s * 0.3, 0, 1), toe: V3(s * 0.22, 0, 1)) }
        let k = solve(p), b = k.chest.pt(backBar)
        p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "squat_side_split_barbell", title: "Squat laterale con bilanciere", primary: [.quadricipiti, .glutei], secondary: [.femorali], cam: Cam(az: 22, el: 10), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in var q = Props(); q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); return q },
        rules: [
            Rule("piedi fermi a terra, molto larghi (cm fra le caviglie)", nil, 90...105) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("ginocchio della gamba che si piega (gradi)", 1, 80...110) { $0.knee(1) },
            Rule("l'altra gamba resta distesa", 1, 160...180) { $0.knee(-1) },
            Rule("si parte al centro (cm del bacino dalla mezzeria)", 0, -2...2) { $0.s.pelvis.o.x },
            Rule("busto inclinato dall'anca", 1, 25...48) { $0.trunk },
            Rule("schiena neutra", nil, -12...6) { $0.spine },
            Rule("ginocchio sopra il piede, scarto laterale (cm)", 1, 0...14) { abs($0.s.lL.kn.x - $0.s.lL.an.x) },
            Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) }
        ],
        covers: ["fx_barbell_side_split_squat"], load: 40, note: "Tecnica comune, fonte non letta")
}

private func gChair() -> Move {
    let shY: Float = 146
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.pitch = lerp(0, -3, t); p.lum = V3(lerp(0, 7, t), 0, 0); p.tho = V3(lerp(0, 3, t), 0, 0); p.neck = V3(lerp(-2, 4, t), 0, 0)
        let th = lerp(4, 112, t), sh = lerp(-4, 8, t)
        p.legs { s in .fk(dirS(th, out: 3, side: s), dirS(sh, out: 2, side: s), dirS(sh + 82, side: s)) }
        p.root = V3(0, 96, 0)
        for _ in 0..<16 { let k = solve(p); p.root.y += shY - k.L.sh.y; p.root.z += (0 - k.L.sh.z) * 0.9 }
        p.arms { s in .fk(dirS(2, out: 8, side: s), dirS(90, out: 4, side: s)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let st = solve(pose(0)), elY = st.L.el.y, elX = st.L.el.x
    let padZ = [Float(0), 0.5, 1].map { gFace(gBody(pose($0)), V3(0, st.chest.o.y + 6, -14), n: V3(0, 0, 1), up: V3(0, 1, 0), long: 14).z }.min()! + 0.3
    return Move(id: "captain_chair_knee_raise", title: "Ginocchia al petto alla sedia romana", primary: [.addome], cam: Cam(az: 66, el: 9), rest: 1, frames: 30, pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, st.chest.o.y + 4, padZ - 3.5), V3(13, 22, 3.5), round: 2.4)
            q.box(V3(0, (st.chest.o.y - 18) / 2, padZ - 8), V3(3, (st.chest.o.y - 18) / 2, 3), round: 0.8)
            for s: Float in [-1, 1] {
                q.box(V3(s * elX, elY - 7.5, 8), V3(5, 2.8, 16), round: 1.6)
                q.cap(k.arm(s).grip - V3(0, 7, 0), k.arm(s).grip + V3(0, 5, 0), 1.4)
                q.cap(V3(s * elX, elY - 7.5, padZ - 8), V3(s * elX, elY - 7.5, k.arm(s).grip.z), 1.8)
                q.cap(V3(s * elX, elY - 7.5, padZ - 8), V3(0, elY - 14, padZ - 8), 1.8)
                q.box(V3(s * elX, 2, -4), V3(3, 2, 30), round: 0.8)
            }
            q.cap(V3(-elX, 2, padZ - 8), V3(elX, 2, padZ - 8), 2)
            return q
        },
        rules: [
            Rule("avambracci orizzontali sugli appoggi (gradi)", nil, -8...8) { o in let d = o.s.L.wr - o.s.L.el; return asin(d.y / length(d)) * 180 / .pi },
            Rule("gomiti sotto le spalle (cm)", nil, -5...5) { $0.s.L.el.z - $0.s.L.sh.z },
            Rule("schiena contro il cuscino (cm d'aria)", nil, -0.8...2.5) { o in gAir(o, V3(0, st.chest.o.y + 6, padZ), V3(0, 0, 1), up: V3(0, 1, 0), long: 14) },
            Rule("si parte con le gambe pendenti (gradi della coscia)", 0, -88 ... -78) { $0.thigh() - 0 },
            Rule("in cima ginocchia sopra le anche (gradi della coscia)", 1, 12...40) { $0.thigh() },
            Rule("ginocchia piegate in cima", 1, 55...100) { $0.knee() },
            Rule("piedi mai a terra (cm)", nil, 10...120) { $0.s.lL.an.y }
        ],
        covers: ["captain_chair_raise"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gGhdExtension() -> Move {
    let hip = V3(0, 104, 0)
    func pose(_ t: Float) -> Pose {
        var p = Pose(); p.root = hip; p.pitch = lerp(158, 91, t)
        p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-10, 0, 0)
        p.legs { s in .fk(dirS(-88, out: 2, side: s), dirS(-90, out: 2, side: s), V3(0, -1, 0)) }
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * -8, s > 0 ? 13 : 10, s > 0 ? 15 : 21)), pole: k.chest.dir(V3(s, -0.6, 0.3))) }
        p.grips { _ in k.chest.dir(V3(0, 1, 0)) }
        return p
    }
    let b = gBody(pose(1))
    let padTop = gFace(b, V3(0, hip.y - 11, -17), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 9, wide: 12, groups: [G.tL, G.tR]).y + 0.3
    return Move(id: "ghd_hip_extension", title: "Hip extension alla GHD", primary: [.glutei, .femorali], secondary: [.schiena], cam: Cam(az: 80, el: 8), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(0, padTop - 6, -17), V3(17, 6, 9), round: 5)
            q.box(V3(0, (padTop - 12) / 2, -17), V3(3, (padTop - 12) / 2, 3), round: 0.8)
            let a = k.lL.an
            for dy: Float in [9.5, -9.5] { q.roller(V3(0, a.y + dy, a.z + (dy > 0 ? 3 : 1)), half: 17, r: 4.4) }
            let zs = a.z - Dim.ankleY - 3
            q.box(V3(0, a.y - 4, zs), V3(16, 15, 2), round: 1)
            q.box(V3(0, a.y / 2, zs - 4), V3(3, a.y / 2, 3), round: 0.8)
            q.box(V3(0, 2, (zs - 4 - 17) / 2), V3(3, 2, abs(zs - 4 + 17) / 2 + 4), round: 0.8)
            for z: Float in [zs - 4, -17] { q.box(V3(0, 2, z), V3(26, 2, 4), round: 0.8) }
            return q
        },
        rules: [
            Rule("in alto corpo in linea, non oltre (busto dalla verticale)", 1, 88...96) { $0.trunk },
            Rule("scende con il busto (gradi sotto l'orizzontale)", 0, 140...165) { $0.trunk },
            Rule("schiena piatta", nil, -6...6) { $0.spine },
            Rule("ginocchia quasi tese", nil, 165...180) { $0.knee() },
            Rule("fianchi fermi (cm)", nil, 0...0.5) { length($0.s.pelvis.o - hip) },
            Rule("cosce sul cuscino (cm d'aria)", nil, -0.8...1) { o in gAir(o, V3(0, padTop, -17), V3(0, 1, 0), up: V3(0, 0, 1), long: 9, wide: 12, groups: [G.tL, G.tR]) },
            Rule("caviglie ferme fra i rulli (cm)", nil, 0...0.5) { length($0.s.lL.an - solve(pose(0)).lL.an) }
        ],
        covers: ["ghd_hip_extension"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gKickMachine() -> Move {
    func legDir(_ t: Float) -> (V3, V3, V3) {
        let th = lerp(22, -48, t), sh = lerp(-62, -62, t)
        return (dirS(th, side: -1), dirS(sh, side: -1), dirS(sh + 90, side: -1))
    }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 90.6, 0); p.pitch = 58; p.lum = V3(-2, 0, 0); p.tho = V3(-1, 0, 0); p.neck = V3(-30, 0, 0)
        p.legL = .ik(V3(10, Dim.ankleY, 6), pole: V3(0.1, 0, 1), toe: V3(0.1, 0, 1))
        let d = legDir(t)
        p.legR = .fk(d.0, d.1, d.2)
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 21, 14, 34)), pole: V3(s * 0.6, -1, -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let st = solve(pose(0))
    let n = st.chest.dir(V3(0, 0, -1))
    let face = gFace(gBody(pose(0)), st.chest.pt(V3(0, 10, 12)), n: n, up: st.chest.dir(V3(0, 1, 0)), long: 11)
    return Move(id: "glute_kickback_machine", title: "Kickback glutei alla macchina", primary: [.glutei], secondary: [.femorali], cam: Cam(az: 108, el: 9), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.pad(face, normal: n, up: st.chest.dir(V3(0, 1, 0)), halfLong: 13, halfWide: 13)
            let back = face - n * 8
            q.cap(back, V3(0, 0, back.z), 2.6); q.box(V3(0, 2, 0), V3(24, 2, 5), round: 0.8)
            q.box(V3(0, 2, back.z / 2), V3(3, 2, back.z / 2 + 10), round: 0.8)
            for s: Float in [-1, 1] {
                let h = k.arm(s).grip
                q.cap(h - V3(4.5, 0, 0), h + V3(4.5, 0, 0), 1.4); q.cap(h, back + V3(s * 6, 0, 0), 1.6)
            }
            let a = k.lR.an, toe = normalize(k.lR.foot.dir(V3(0, 0, 1)))
            let up = k.lR.foot.dir(V3(0, 1, 0))
            let sole = a - up * (Dim.ankleY + 0.2) + toe * 4
            q.pad(sole, normal: up, up: toe, halfLong: 12, halfWide: 8, thick: 2.5)
            let hipP = V3(-28, k.lR.hip.y, k.lR.hip.z)
            q.cap(hipP, V3(-28, (sole - up * 4).y, (sole - up * 4).z), 1.8)
            q.cap(V3(-28, (sole - up * 4).y, (sole - up * 4).z), sole - up * 4, 1.8)
            q.cyl(hipP - V3(3, 0, 0), hipP + V3(3, 0, 0), 3.4, round: 0.8)
            q.cap(hipP, V3(-28, 0, hipP.z), 2.2); q.box(V3(-28, 2, hipP.z), V3(4, 2, 18), round: 0.8)
            return q
        },
        rules: [
            Rule("petto appoggiato al cuscino (cm d'aria)", nil, -0.8...1) { o in gAir(o, face, n, up: st.chest.dir(V3(0, 1, 0)), long: 11) },
            Rule("si parte con l'anca flessa (coscia avanti, gradi)", 0, 12...35) { o in let d = o.s.lR.kn - o.s.lR.hip; return atan2(d.z, -d.y) * 180 / .pi },
            Rule("in fondo anca estesa: coscia in linea col busto (gradi fra le due)", 1, 155...180) { angle($0.s.lR.kn - $0.s.lR.hip, $0.s.pelvis.o - $0.s.chest.o) * -1 + 180 },
            Rule("schiena neutra, senza inarcare", nil, -8...6) { $0.spine },
            Rule("gamba d'appoggio quasi tesa", nil, 150...180) { $0.knee(1) },
            Rule("piede di spinta mai a terra (cm)", nil, 5...90) { $0.s.lR.an.y }
        ],
        covers: ["glute_kickback_machine"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gSmithPress() -> Move {
    let H: Float = 46, root = V3(0, H + 11.5, 0)
    func ankle(_ s: Float, _ t: Float) -> V3 { V3(s * 12, root.y + lerp(81.8, 56, t), -12) }
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = root; p.pitch = -90; p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(8, 0, 0)
        p.legs { s in .ik(ankle(s, t), pole: V3(s * 0.2, 0.1, -1), toe: V3(s * 0.1, 0, -1)) }
        p.arms { s in .grip(V3(s * 20, H - 5, -12), pole: V3(s, 0.4, -0.3)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    func bar(_ k: Skel) -> V3 { V3(0, k.lL.an.y + Dim.ankleY + 1.5, k.lL.an.z - 5) }
    let top = gFace(gBody(pose(0)), V3(0, root.y - 10, -30), n: V3(0, 1, 0), up: V3(0, 0, 1), long: 34).y + 0.3
    return Move(id: "leg_press_smith", title: "Pressa al multipower da sdraiato", primary: gQ, secondary: gGF, cam: Cam(az: 58, el: 12), rest: 1, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.bench(z0: -92, z1: 12, top: top)
            let b = bar(k)
            q.barbell(b, half: 72, plate: 9, collar: 65.5); q.gSmith(b.z)
            return q
        },
        rules: [
            Rule("in alto ginocchia tese ma non bloccate", 0, 145...172) { $0.knee() },
            Rule("in basso ginocchia circa a 90 gradi", 1, 72...102) { $0.knee() },
            Rule("sbarra sotto i piedi (cm fra suola e asse)", nil, 0.5...2.5) { o in bar(o.s).y - o.s.lL.an.y - Dim.ankleY },
            Rule("sbarra guidata: verticale (cm)", nil, -18 ... -16) { bar($0.s).z },
            Rule("schiena appoggiata alla panca (cm d'aria)", nil, -0.8...1) { o in gAir(o, V3(0, top, -30), V3(0, 1, 0), up: V3(0, 0, 1), long: 34) },
            Rule("ginocchio nel piano della gamba (cm)", nil, 0...9) { gKneeSide($0, 1) }
        ],
        covers: ["fx_smith_machine_leg_press"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

/// Sollevamento del bacino da supini: il dorso alto resta a terra, l'altezza si corregge sul corpo.
private func gSupine(_ p: inout Pose, z: Float) {
    for _ in 0..<5 {
        let b = gBody(p), k = solve(p)
        let low = gLow(b, 0, k.chest.pt(V3(0, 16, 0)).z, [G.torso])
        p.root.y += 0.6 - low
        p.root.z += z - solve(p).chest.pt(V3(0, 16, 0)).z
    }
}

private func gSmithHipRaise() -> Move {
    let zc: Float = -36
    func build(_ t: Float, _ zA: Float?) -> Pose {
        var p = Pose()
        p.root = V3(0, lerp(11, 23, t), 0); p.pitch = lerp(-90, -106, t); p.lum = V3(0, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(lerp(8, 18, t), 0, 0)
        func set(_ p: inout Pose) {
            let r = p.root
            p.legs { s in .ik(V3(s * 10, r.y + 83.8, zA ?? r.z - 1), pole: V3(s * 0.05, 0, 1), toe: V3(0, 0, -1)) }
            p.arms { s in .grip(V3(s * 29, 4, r.z + 4), pole: V3(s, 0.3, -0.5)) }
            p.grips { _ in V3(1, 0, 0) }
        }
        for _ in 0..<3 { set(&p); gSupine(&p, z: zc) }
        set(&p)
        return p
    }
    let zFix = solve(build(0, nil)).lL.an.z
    func pose(_ t: Float) -> Pose { build(t, zFix) }
    func bar(_ k: Skel) -> V3 { V3(0, k.lL.an.y + Dim.ankleY + 1.5, k.lL.an.z - 5) }
    let lo = solve(pose(0)).pelvis.o.y, z0 = bar(solve(pose(0))).z
    return Move(id: "hip_raise_smith", title: "Sollevamento del bacino al multipower", primary: [.addome], cam: Cam(az: 78, el: 7), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.mat(z0: -100, z1: 30, half: 36)
            let b = V3(0, bar(k).y, z0)
            q.barbell(b, half: 72, plate: 9, collar: 65.5); q.gSmith(z0)
            return q
        },
        rules: [
            Rule("in cima il bacino si stacca dal pavimento (cm saliti)", 1, 6...14) { $0.s.pelvis.o.y - lo },
            Rule("gambe tese contro la sbarra", nil, 160...180) { $0.knee() },
            Rule("gambe quasi verticali (gradi)", nil, 0...10) { angle($0.s.lL.an - $0.s.lL.hip, V3(0, 1, 0)) },
            Rule("dorso alto a terra (cm d'aria)", nil, -0.5...0.8) { o in gLow(o.b, 0, o.s.chest.pt(V3(0, 16, 0)).z, [G.torso]) - 0.6 },
            Rule("piedi sotto la sbarra (cm fra suola e asse)", nil, 0.5...2.5) { o in bar(o.s).y - o.s.lL.an.y - Dim.ankleY },
            Rule("sbarra sulla sua guida (cm di scarto)", nil, 0...1.5) { abs(bar($0.s).z - z0) },
            Rule("mani a terra ai lati (altezza cm)", nil, 2...7) { $0.s.L.grip.y }
        ],
        covers: ["fx_smith_machine_hip_raise"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gBentKneeRaise() -> Move {
    let zc: Float = -36
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, lerp(11, 22, t), 0); p.pitch = lerp(-90, -124, t); p.lum = V3(lerp(0, 22, t), 0, 0); p.tho = V3(lerp(0, 4, t), 0, 0); p.neck = V3(lerp(8, 14, t), 0, 0)
        func set(_ p: inout Pose) {
            let r = p.root
            let a = rad(lerp(0, 42, t))
            p.legs { s in .fk(V3(s * 0.05, cos(a), -sin(a)), V3(0, sin(a) * 0.6, cos(a)), V3(0, 1, 0.45)) }
            p.arms { s in .grip(V3(s * 28, 4, r.z + 8), pole: V3(s, 0.3, -0.5)) }
            p.grips { _ in V3(1, 0, 0) }
        }
        for _ in 0..<3 { set(&p); gSupine(&p, z: zc) }
        set(&p)
        return p
    }
    let lo = solve(pose(0)).pelvis.o.y
    return Move(id: "hip_raise_bent_knee", title: "Sollevamento del bacino a ginocchia piegate", primary: [.addome], cam: Cam(az: 88, el: 6), rest: 1, frames: 28,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -100, z1: 40, half: 36); return q },
        rules: [
            Rule("si parte con le cosce verticali (gradi)", 0, 0...8) { angle($0.s.lL.kn - $0.s.lL.hip, V3(0, 1, 0)) },
            Rule("ginocchia piegate, circa 90 gradi", nil, 68...105) { $0.knee() },
            Rule("in cima ginocchia verso il petto (gradi dalla verticale)", 1, 30...55) { angle($0.s.lL.kn - $0.s.lL.hip, V3(0, 1, 0)) },
            Rule("in cima il bacino si stacca (cm saliti)", 1, 7...18) { $0.s.pelvis.o.y - lo },
            Rule("spalle a terra (cm d'aria)", nil, -0.5...0.8) { o in gLow(o.b, 0, o.s.chest.pt(V3(0, 16, 0)).z, [G.torso]) - 0.6 },
            Rule("mani a terra ai lati (altezza cm)", nil, 2...7) { $0.s.L.grip.y }
        ],
        covers: ["fx_bent_knee_hip_raise"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gWallDrill() -> Move {
    let wall: Float = 115, lean: Float = 24
    let (stance, stoe) = gFoot(V3(10, 1.7, 8), 24, at: 13)
    let hipP = V3(0, stance.y + 84.3 * cos(rad(lean)), stance.z + 84.3 * sin(rad(lean)))
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = hipP; p.pitch = lean; p.lum = V3(-1, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(-14, 0, 0)
        let w = sin(2 * .pi * t)
        p.legs { s in
            let h = smooth01(min(1, max(0, w * s) * 1.25))
            let up = V3(s * 10, hipP.y - 36, hipP.z - 2)
            var a = lerp(V3(s * 10, stance.y, stance.z), up, h)
            a.z -= 6 * sin(.pi * h)
            return .ik(a, pole: V3(s * 0.05, 0, 1), toe: normalize(lerp(stoe, V3(0, -0.55, 0.85), h)))
        }
        let k = solve(p), sh = k.L.sh
        p.arms { s in .grip(V3(s * 20, sh.y - 6, wall - 3), pole: V3(s * 0.5, -1, -0.1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return Move(id: "wall_drill_march", title: "Corsa al muro", primary: [.quadricipiti, .glutei], secondary: [.polpacci], cam: Cam(az: 78, el: 8), rest: 0.25, frames: 24, loop: true,
        pose: pose,
        props: { _, _ in var q = Props(); q.box(V3(0, 90, wall + 4), V3(34, 90, 4), round: 1); return q },
        rules: [
            Rule("corpo inclinato in avanti (busto dalla verticale)", nil, 18...30) { $0.trunk },
            Rule("schiena neutra", nil, -8...6) { $0.spine },
            Rule("braccia quasi tese al muro", nil, 150...180) { $0.elbow() },
            Rule("gamba d'appoggio tesa (la piu' distesa)", nil, 160...180) { max($0.knee(1), $0.knee(-1)) },
            Rule("ginocchio alto (gradi della coscia, il piu' alto)", 0.25, -35...5) { max($0.thigh(1), $0.thigh(-1)) },
            Rule("un piede sempre a terra (cm)", nil, -0.3...0.6) { min($0.s.lL.an.y, $0.s.lR.an.y) - stance.y }
        ],
        covers: ["fx_linear_acceleration_wall_drill"], load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private enum GCalfAlt { case band, dumbbell, rocking, reverse }
private func gCalfAlt(_ id: String, _ title: String, _ kind: GCalfAlt, covers: [String]) -> Move {
    let H: Float = kind == .band ? 2.4 : kind == .dumbbell ? 14 : 10, bz: Float = 13, backBar = V3(0, 22.5, -9.9)
    let heelZ: Float = -2
    func foot(_ t: Float) -> (V3, V3) {
        switch kind {
        case .band: return gFoot(V3(10, H, bz), lerp(0, 36, t))
        case .dumbbell: return gFoot(V3(10, H, bz), lerp(-24, 34, t))
        case .rocking: return gFoot(V3(10, H, bz), lerp(-18, 36, t))
        case .reverse: return gFoot(V3(10, H, heelZ), -lerp(-22, 24, t), at: -3)
        }
    }
    let hz: Float = 34
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        let (a, toe) = foot(t)
        p.pitch = 2; p.lum = V3(-2, 0, 0); p.neck = V3(-2, 0, 0)
        p.root = V3(0, a.y + 84, a.z + 4)
        func set(_ p: inout Pose) {
            let dz = p.root.z - a.z
            p.root.y = a.y + (84.6 * 84.6 - dz * dz - 1).squareRoot()
            p.legL = .ik(a, pole: V3(0.08, 0, 1), toe: toe + V3(0.05, 0, 0))
            p.legR = .ik(V3(-a.x, a.y, a.z), pole: V3(-0.08, 0, 1), toe: V3(-toe.x, toe.y, toe.z) + V3(-0.05, 0, 0))
            let k = solve(p)
            switch kind {
            case .band:
                p.arms { s in let h = k.arm(s).sh; return .grip(V3(s * 25, h.y - 61, h.z + 3), pole: V3(s * 0.3, 0, -1)) }
                p.grips { _ in V3(0, 0, 1) }
            case .dumbbell:
                let h = k.L.sh
                p.arms { s in .grip(V3(s * 20, h.y - 33, hz), pole: V3(s * 0.4, -1, -0.4)) }
                p.grips { _ in V3(1, 0, 0) }
            case .rocking, .reverse:
                let b = k.chest.pt(backBar)
                p.arms { s in .grip(b + V3(s * 33, 0, 0), pole: k.chest.dir(V3(s * 0.55, -1, -0.45))) }
                p.grips { _ in V3(1, 0, 0) }
            }
        }
        // il baricentro segue l'appoggio; nel dondolo avanza in cima, verso l'alluce
        let target: Float = kind == .reverse ? heelZ + 3 : kind == .rocking ? bz - 6 + 8 * smooth01((t - 0.5) * 2) : bz - 4
        for _ in 0..<14 {
            set(&p)
            let s = solve(p), o = O(s: s, b: Build(), p: Props(), t: t)
            let kg: Float = kind == .rocking || kind == .reverse ? 30 : 0
            let c = o.com(kg, kg > 0 ? s.chest.pt(backBar) : o.gripC)
            p.root.z = max(a.z - 12, min(a.z + 18, p.root.z + (target - c.z) * 0.9))
        }
        set(&p)
        return p
    }
    var rules: [Rule] = [
        Rule("ginocchio disteso ma non bloccato", nil, 160...180) { $0.knee() },
        Rule("schiena neutra", nil, -10...6) { $0.spine },
        Rule("busto eretto", nil, 0...9) { $0.trunk }
    ]
    let heelY = { (o: O) -> Float in o.s.lL.foot.pt(V3(0, -5, -Dim.ankleY)).y - H }
    let toeY = { (o: O) -> Float in o.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)).y - H }
    if kind == .reverse {
        rules += [Rule("talloni fermi sul rialzo (cm)", nil, -0.3...0.3) { o in o.s.lL.foot.pt(V3(0, -3, -Dim.ankleY)).y - H },
                  Rule("in basso le punte scendono sotto il rialzo (cm)", 0, -9 ... -3) { toeY($0) },
                  Rule("in alto le punte salgono verso gli stinchi (cm)", 1, 4...11) { toeY($0) },
                  Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) }]
    } else {
        rules += [Rule("avampiede fermo, non scivola (cm)", nil, 0...0.3) { o in let q = o.s.lL.foot.pt(V3(0, 13, -Dim.ankleY)); return length(q - V3(q.x, H, bz)) },
                  Rule("in alto il tallone sale (cm sopra l'appoggio)", 1, 7...14) { heelY($0) }]
        switch kind {
        case .band: rules += [Rule("in basso i talloni toccano terra (cm)", 0, -0.5...0.5) { heelY($0) },
                              Rule("braccia tese ai lati, ferme", nil, 160...180) { $0.elbow() }]
        case .dumbbell: rules += [Rule("in basso il tallone scende, senza toccare terra (cm da terra)", 0, 4...11) { heelY($0) + H },
                                  Rule("mani ferme sull'appoggio (cm)", nil, 0...0.6) { o in length(V3(0, 0, o.s.L.grip.z - hz)) }]
        default: rules += [Rule("in basso il tallone scende sotto il rialzo (cm)", 0, -8 ... -3) { heelY($0) },
                           Rule("in cima il peso si sposta verso l'alluce (cm oltre la partenza)", 1, 3...14) { $0.s.chest.pt(backBar).z - solve(pose(0.5)).chest.pt(backBar).z },
                           Rule("asta appoggiata ai trapezi (cm)", nil, -0.6...0.5) { barGap($0.b, $0.s.chest.pt(backBar)) }]
        }
    }
    let hy: Float = solve(pose(0.5)).L.grip.y
    return Move(id: id, title: title, primary: kind == .reverse ? [.polpacci] : [.polpacci], cam: Cam(az: kind == .reverse ? 92 : 104, el: 9), rest: 1, frames: 26,
        pose: pose,
        props: { k, _ in
            var q = Props()
            switch kind {
            case .band:
                for s: Float in [-1, 1] { q.cable(k.arm(s).grip, V3(s * 14, 1, bz)); q.cap(k.arm(s).grip - V3(0, 0, 4), k.arm(s).grip + V3(0, 0, 4), 1.3) }
                q.cap(V3(-14, 0.8, bz), V3(14, 0.8, bz), 0.9)
            case .dumbbell:
                let l = q.label(); q.plateLabels.insert(l)
                q.cap(V3(-6, 7, bz), V3(6, 7, bz), 1.6)
                for s: Float in [-1, 1] { q.cyl(V3(s * 5, 7, bz), V3(s * 16, 7, bz), 7, round: 1.2, label: l) }
                q.cap(V3(-30, hy, hz), V3(30, hy, hz), 1.5)
                for s: Float in [-1, 1] { q.cap(V3(s * 30, 0, hz), V3(s * 30, hy, hz), 1.8); q.box(V3(s * 30, 1.5, hz), V3(3, 1.5, 12), round: 0.6) }
            case .rocking:
                q.step(0, bz + 13, w: 44, d: 30, h: H)
                q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5)
            case .reverse:
                q.step(0, heelZ - 4, w: 44, d: 14, h: H)
                q.barbell(k.chest.pt(backBar), half: 80, collar: 65.5); q.gSmith(solve(pose(0.5)).chest.pt(backBar).z)
            }
            return q
        },
        rules: rules, covers: covers, load: nil, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gExtra() -> [Move] {
    [gPistol("squat_pistol_trx", "Pistol squat alle cinghie", kb: false, covers: ["trx_pistol"], trx: true),
     gHeelCurl("leg_curl_ball", "Leg curl con la palla", .ball, covers: ["ball_leg_curl"]),
     gHeelCurl("leg_curl_trx", "Leg curl alle cinghie", .trx, covers: ["trx_hamstring_curl"]),
     gHeelCurl("leg_curl_slider", "Leg curl con dischetti scorrevoli", .slider, covers: ["fx_platform_hamstring_slides"]),
     gHeelCurl("glute_bridge_ball", "Ponte glutei sulla palla", .ballBridge, covers: ["fx_physioball_hip_bridge"]),
     gCableCurl(),
     gSwing("leg_raise_rear", "Slancio della gamba dietro", .rearRaise, covers: ["fx_rear_leg_raises"]),
     gSwing("hip_extension_band", "Estensione dell'anca con elastico", .rearBand, covers: ["fx_hip_extension_with_bands"]),
     gSwing("leg_raise_front", "Slancio della gamba avanti", .frontRaise, covers: ["fx_front_leg_raises"]),
     gSwing("hip_flexion_band", "Flessione dell'anca con elastico", .kneeBand, covers: ["fx_hip_flexion_with_band"]),
     gSwing("adduction_cable", "Adduzione dell'anca al cavo", .adductCable, covers: ["fx_cable_hip_adduction"]),
     gSwing("adduction_band", "Adduzione dell'anca con elastico", .adductBand, covers: ["fx_band_hip_adductions"]),
     gDonkey("calf_donkey", "Donkey calf raise", machine: false, covers: ["fx_donkey_calf_raises"]),
     gDonkey("calf_donkey_machine", "Donkey calf alla macchina", machine: true, covers: ["donkey_calf_machine"]),
     gShrimp(), gCurtsy(),
     gSissy(plate: true),
     gSquat("squat_sandbag", "Squat con sacco di sabbia", .sandbag, covers: ["sandbag_squat"], half: 19, out: 24, pitch: 30, trunk: 12...38, shin: 15...40, kg: 30),
     gOneLeg("squat_one_leg_barbell", "Squat a una gamba con bilanciere", .bar, covers: ["fx_one_leg_barbell_squat"]),
     gOneLeg("squat_one_leg_box", "Squat a una gamba sul box alto", .highBox, covers: ["fx_single_leg_high_box_squat"]),
     gOneLeg("squat_pistol_smith", "Pistol squat al multipower", .smith, covers: ["fx_smith_machine_pistol_squat"]),
     gSideSplit(),
     gChair(), gGhdExtension(), gKickMachine(), gSmithPress(), gSmithHipRaise(), gBentKneeRaise(), gWallDrill(),
     gCalfAlt("calf_raise_band", "Calf raise con elastico", .band, covers: ["fx_calf_raises_with_bands"]),
     gCalfAlt("calf_raise_on_dumbbell", "Calf raise sul manubrio", .dumbbell, covers: ["fx_calf_raise_on_a_dumbbell"]),
     gCalfAlt("calf_raise_rocking", "Calf raise con dondolo in avanti", .rocking, covers: ["fx_rocking_standing_calf_raise"]),
     gCalfAlt("calf_raise_reverse_smith", "Sollevamento punte al multipower", .reverse, covers: ["fx_smith_machine_reverse_calf_raises"]),
     gVerticalPress(), gReverseHyper(), gKneelingSquat(),
     gJump("jump_rocket", "Salto in estensione da squat", .rocket, covers: ["fx_rocket_jump"]),
     gJump("jump_butt_kick", "Salto con talloni ai glutei", .buttDouble, covers: ["fx_double_leg_butt_kick"]),
     gJump("jump_butt_kick_single", "Salto su un piede con tallone al gluteo", .buttSingle, covers: ["fx_single_leg_butt_kick"])]
}

// MARK: - a terra: quattro zampe e sul fianco

private func gQuad(_ id: String, _ title: String, hydrant: Bool, covers: [String]) -> Move {
    let kneeY: Float = 5.8
    func body(_ t: Float, _ pitch: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, kneeY + Dim.th, 0); p.pitch = pitch; p.lum = V3(0, 0, 0); p.neck = V3(-22, 0, 0)
        let down = V3(0, -1, 0), back = V3(0, -0.01, -1), toe = V3(0, -0.25, -1)
        p.legR = .fk(down, back, toe)
        if hydrant {
            let a = rad(lerp(0, 58, t))
            p.legL = .fk(V3(sin(a), -cos(a), 0), back, toe)
        } else {
            let d = lerp(0, -93, t)
            p.legL = .fk(dirS(d), dirS(d - 90), dirS(lerp(-76, -93, t)))
        }
        return p
    }
    var pitch: Float = 82
    for _ in 0..<30 { let y = solve(body(0, pitch)).L.sh.y; pitch += (y - 57.0) * 0.9 }
    func pose(_ t: Float) -> Pose {
        var p = body(t, pitch)
        let k = solve(p)
        p.arms { s in .palm(V3(s * 20, 3.0, k.arm(s).sh.z), pole: V3(0, 0, -1), hand: V3(0, 0, 1)) }
        return p
    }
    let k0 = solve(pose(0))
    var rules: [Rule] = [
        Rule("schiena neutra, ferma", nil, -8...6) { $0.spine },
        Rule("ginocchio che lavora resta a circa 90 gradi", nil, 80...102) { $0.knee(1) },
        Rule("braccia tese sotto le spalle", nil, 162...180) { $0.elbow() },
        Rule("mani sotto le spalle (cm)", nil, -2...9) { $0.gripC.z - $0.s.L.sh.z },
        Rule("ginocchio d'appoggio fermo (cm)", nil, 0...0.3) { length($0.s.lR.kn - k0.lR.kn) }
    ]
    rules += hydrant ? [Rule("coscia aperta di lato in alto (gradi dalla verticale)", 1, 45...65) { o in angle(o.s.lL.kn - o.s.lL.hip, V3(0, -1, 0)) },
                        Rule("bacino fermo, non ruota (cm)", nil, 0...0.3) { length($0.s.pelvis.o - k0.pelvis.o) }]
                     : [Rule("coscia in linea col busto in alto (cm del ginocchio sopra l'anca)", 1, -3...6) { $0.s.lL.kn.y - $0.s.lL.hip.y },
                        Rule("pianta del piede verso il soffitto (stinco dalla verticale)", 1, 0...10) { o in angle(o.s.lL.an - o.s.lL.kn, V3(0, 1, 0)) }]
    return Move(id: id, title: title, primary: [.glutei], cam: Cam(az: hydrant ? 38 : 72, el: hydrant ? 16 : 10), rest: 1, frames: 28,
        pose: pose,
        props: { _, _ in var q = Props(); q.mat(z0: -65, z1: 75); return q },
        rules: rules, covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gClamshell(_ id: String, _ title: String, band: Bool, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 17.5, 0); p.roll = 90; p.neck = V3(0, 0, -6)
        let c: Float = 0.7071
        p.legR = .fk(V3(c, 0, c), V3(c, 0, -c), V3(0.7, 0, 0.7))
        // gamba di sopra: talloni uniti, il ginocchio si apre ruotando attorno alla linea anca-caviglia
        let down = simd_quatf(angle: rad(-8.5), axis: V3(0, 0, 1))
        let th = down.act(V3(c, 0, c)), sh = down.act(V3(c, 0, -c))
        let axis = normalize(th * Dim.th + sh * Dim.sh)
        let open = simd_quatf(angle: rad(-lerp(0, 48, t)), axis: axis)
        p.legL = .fk(open.act(th), open.act(sh), open.act(down.act(V3(0.7, 0, 0.7))))
        let k = solve(p)
        p.armR = .fk(V3(-1, 0.03, 0.08), V3(-1, 0.02, 0.1))
        p.armL = .grip(k.pelvis.pt(V3(18, 9, 5)), pole: V3(-0.5, 1, -0.3))
        return p
    }
    let k0 = solve(pose(0))
    return Move(id: id, title: title, primary: [.glutei], cam: Cam(az: 150, el: 20), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in var q = Props(); q.mat(z0: -35, z1: 55, half: 100); if band { var b = Build(); b.body(k); q.gBand(k, b, 35) }; return q },
        rules: [
            Rule("talloni uniti, fermi (cm)", nil, 0...0.5) { length($0.s.lL.an - k0.lL.an) },
            Rule("il ginocchio di sopra si apre (cm sollevati)", 1, 18...36) { $0.s.lL.kn.y - k0.lL.kn.y },
            Rule("ginocchia piegate a circa 90 gradi", nil, 80...100) { $0.knee(1) },
            Rule("anche piegate circa 45 gradi (angolo interno)", 0, 125...145) { $0.hip(-1) },
            Rule("bacino fermo, non ruota indietro (cm)", nil, 0...0.3) { length($0.s.pelvis.o - k0.pelvis.o) },
            Rule("schiena neutra", nil, -8...6) { $0.spine }
        ],
        covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gFloor() -> [Move] {
    [gQuad("glute_kickback_floor", "Donkey kick", hydrant: false, covers: ["donkey_kick"]),
     gQuad("fire_hydrant", "Fire hydrant", hydrant: true, covers: ["fire_hydrant"]),
     gClamshell("clamshell", "Clamshell", band: false, covers: ["clamshell"]),
     gClamshell("clamshell_band", "Clamshell con elastico", band: true, covers: ["band_clamshell"])]
}

// MARK: - in piedi: abduzione, kickback al cavo, pull through, camminata laterale

private func gAbduction(_ id: String, _ title: String, band: Bool, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, Dim.hipY - 0.2, 0)
        p.legR = .ik(V3(-9.4, Dim.ankleY + 0.3, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.08, 0, 1))
        let a = rad(lerp(4, 36, t)), d = V3(sin(a), -cos(a), 0)
        p.legL = .fk(d, d, V3(0.05, 0, 1))
        let k = solve(p)
        p.armR = .grip(V3(-38, 108, 6), pole: V3(-0.3, -0.3, -1))
        p.armL = .grip(k.pelvis.pt(V3(15, 7, 5)), pole: V3(1, 0, -0.5))
        p.gripAxisR = V3(0, 1, 0); p.gripAxisL = V3(0.3, 1, 0)
        return p
    }
    return Move(id: id, title: title, primary: [.glutei], cam: Cam(az: 148, el: 11), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            q.box(V3(-38, 68, 6), V3(1.8, 68, 1.8), round: 0.6); q.box(V3(-38, 2, 6), V3(10, 2, 14), round: 0.8)
            var b = Build(); b.body(k)
            if band { q.gBand(k, b, Dim.th + 33) }
            else {
                let pl = V3(-52, 10, -24)
                q.pulley(pl, column: V3(-52, 0, -24), height: 40)
                let a = lerp(k.lL.kn, k.lL.an, 0.86)
                q.torus(a, axis: k.lL.an - k.lL.kn, 4.6, 1.1)
                q.cable(pl, a - V3(0, 0, 4.6))
            }
            return q
        },
        rules: [
            Rule("gamba che si apre di lato in alto (gradi)", 1, 28...45) { o in angle(o.s.lL.an - o.s.lL.hip, V3(0, -1, 0)) },
            Rule("ginocchio teso", nil, 168...180) { $0.knee(1) },
            Rule("punta rivolta in avanti (quota della componente in avanti)", nil, 0.9...1) { $0.s.lL.foot.r.columns.1.z },
            Rule("busto verticale, senza inclinarsi", nil, 0...5) { $0.trunk },
            Rule("bacino fermo e livellato (cm)", nil, 0...0.3) { abs($0.s.lL.hip.y - $0.s.lR.hip.y) },
            Rule("gamba d'appoggio tesa", nil, 165...180) { $0.knee(-1) }
        ],
        covers: covers, feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gCableKickback() -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, Dim.hipY - 2.5, 0); p.pitch = 30; p.lum = V3(-1, 0, 0); p.neck = V3(-18, 0, 0)
        p.legR = .ik(V3(-10, Dim.ankleY, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        let a = lerp(13, -32, t), sh = lerp(-22, -40, t)
        p.legL = .fk(dirS(a), dirS(sh), dirS(sh + lerp(120, 95, t)))
        p.arms { s in .grip(V3(s * 20, 108, 52), pole: V3(s * 0.7, -1, -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    let k0 = solve(pose(0))
    return Move(id: "glute_kickback_cable", title: "Kickback glutei alla cavigliera", primary: [.glutei], secondary: [.femorali], cam: Cam(az: 80, el: 8), rest: 1, frames: 28,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let pl = V3(10, 12, 68)
            q.pulley(pl, column: V3(10, 0, 68), height: 120)
            for s: Float in [-1, 1] { q.cap(V3(s * 15, 108, 52), V3(s * 25, 108, 52), 1.35) }
            q.cap(V3(-25, 108, 56), V3(25, 108, 56), 1.6); q.cap(V3(10, 108, 56), V3(10, 108, 68), 1.8)
            let a = lerp(k.lL.kn, k.lL.an, 0.88)
            q.torus(a, axis: k.lL.an - k.lL.kn, 4.6, 1.1)
            q.cable(pl, a + V3(0, 0, 4.6))
            return q
        },
        rules: [
            Rule("in partenza la gamba è poco avanti (gradi)", 0, 3...18) { o in let d = o.s.lL.kn - o.s.lL.hip; return atan2(d.z, -d.y) * 180 / .pi },
            Rule("in fondo la coscia va oltre la linea del busto (gradi dietro la verticale)", 1, 25...40) { o in let d = o.s.lL.kn - o.s.lL.hip; return -atan2(d.z, -d.y) * 180 / .pi },
            Rule("ginocchio quasi teso", nil, 145...180) { $0.knee(1) },
            Rule("schiena neutra, senza inarcare", nil, -8...6) { $0.spine },
            Rule("busto fermo, inclinato in avanti", nil, 24...36) { $0.trunk },
            Rule("gamba d'appoggio ferma (cm)", nil, 0...0.3) { length($0.s.lR.kn - k0.lR.kn) }
        ],
        covers: ["cable_glute_kickback_ankle"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gPullThrough(_ id: String, _ title: String, band: Bool, covers: [String]) -> Move {
    func pose(_ t: Float) -> Pose {
        var p = Pose()
        p.plant(half: 22, out: 18)
        let h = 1 - t      // si parte piegati, si finisce in piedi
        p.root = V3(0, lerp(Dim.hipY - 1.4, 85.5, h), lerp(0.8, -20, h))
        p.pitch = lerp(-1, 68, h); p.lum = V3(-2, 0, 0); p.tho = V3(0, 0, 0); p.neck = V3(lerp(-1, -38, h), 0, 0)
        let grip = lerp(V3(0, 85, 17), V3(0, 57, -5), h)
        p.arms { s in .grip(grip + V3(s * 4, 0, 0), pole: V3(s, 0, -0.3)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
    return Move(id: id, title: title, primary: [.glutei], secondary: [.femorali], cam: Cam(az: 74, el: 9), rest: 0, frames: 30,
        pose: pose,
        props: { k, _ in
            var q = Props()
            let pl = V3(0, 14, -90), g = (k.L.grip + k.R.grip) / 2
            if band {
                q.box(V3(0, 20, -92), V3(3, 20, 3), round: 0.8); q.box(V3(0, 2, -92), V3(14, 2, 14), round: 0.8)
                q.cap(pl, g - V3(0, 2, 0), 1.0)
            } else {
                q.pulley(pl, column: V3(0, 0, -96), height: 120)
                q.cable(pl, g - V3(0, 4, 0))
            }
            for s: Float in [-1, 1] { q.cap(g - V3(0, 4, 0), g + V3(s * 4, 4, 0), 1.0) }
            return q
        },
        rules: [
            Rule("in partenza busto piegato dall'anca (gradi)", 0, 55...80) { $0.trunk },
            Rule("in alto flessione d'anca residua di profilo (gradi; negativo = bacino spinto oltre)", 1, -6...10) { o in
                let a = o.s.lL.kn - o.s.lL.hip, u = o.s.chest.o - o.s.pelvis.o
                return (atan2(u.z, u.y) + atan2(a.z, -a.y)) * 180 / .pi },
            Rule("ginocchia solo leggermente piegate, non è uno squat", nil, 140...175) { $0.knee() },
            Rule("stinco quasi verticale", nil, 0...14) { $0.shin() },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("braccia tese, non tirano", nil, 140...180) { $0.elbow() },
            Rule("ginocchia in linea con le punte", nil, 0...12) { $0.kneeTrack() }
        ],
        covers: covers, note: "Tecnica comune, fonte non letta. L'anca in alto si misura di profilo: a piedi larghi l'angolo 3D include l'abduzione")
}

private func gLateralWalk() -> Move {
    let w: Float = 16, step: Float = 14
    func pose(_ u: Float) -> Pose {
        var p = Pose()
        let a = smooth01(u * 2), b = smooth01(u * 2 - 1)
        let xl = w + step * a - step * u, xr = -w + step * b - step * u
        p.root = V3(0, 81, -10); p.pitch = 30; p.lum = V3(-1, 0, 0); p.neck = V3(-20, 0, 0)
        p.legL = .ik(V3(xl, Dim.ankleY + 4 * (u < 0.5 ? sin(.pi * u * 2) : 0), 0), pole: V3(0.2, 0, 1), toe: V3(0.08, 0, 1))
        p.legR = .ik(V3(xr, Dim.ankleY + 4 * (u >= 0.5 ? sin(.pi * (u - 0.5) * 2) : 0), 0), pole: V3(-0.2, 0, 1), toe: V3(-0.08, 0, 1))
        let k = solve(p)
        p.arms { s in .grip(k.chest.pt(V3(s * 3, 7, 28)), pole: V3(s * 0.8, -1, 0)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return Move(id: "lateral_walk_band", title: "Camminata laterale con elastico", primary: [.glutei], secondary: [.quadricipiti], cam: Cam(az: 148, el: 12), rest: 0.25, frames: 36, loop: true,
        pose: pose,
        props: { k, _ in var q = Props(); var b = Build(); b.body(k); q.gBand(k, b, 36); return q },
        rules: [
            Rule("mezzo squat mantenuto (angolo al ginocchio)", nil, 100...140) { $0.knee() },
            Rule("busto leggermente in avanti", nil, 20...40) { $0.trunk },
            Rule("schiena neutra", nil, -10...6) { $0.spine },
            Rule("elastico sempre in tensione: piedi mai uniti (cm fra le caviglie)", nil, 28...50) { $0.s.lL.an.x - $0.s.lR.an.x },
            Rule("punte in avanti", nil, 0.9...1) { $0.s.lL.foot.r.columns.1.z }
        ],
        covers: ["band_lateral_walk", "band_squat_walk"], feetMove: true, note: "Tecnica comune, fonte non letta")
}

private func gStanding() -> [Move] {
    [gAbduction("abduction_cable", "Abduzione dell'anca al cavo", band: false, covers: ["cable_hip_abduction"]),
     gAbduction("abduction_band", "Abduzione dell'anca con elastico", band: true, covers: ["band_hip_abduction"]),
     gCableKickback(),
     gPullThrough("pull_through_cable", "Pull through al cavo", band: false, covers: ["fx_pull_through"]),
     gPullThrough("pull_through_band", "Pull through con elastico", band: true, covers: ["band_pull_through"]),
     gLateralWalk()]
}
