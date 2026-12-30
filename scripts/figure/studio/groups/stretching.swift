import Foundation
import simd

// Allungamenti e mobilità. t = 0 posizione di partenza, t = 1 allungamento.
// Guide di riferimento: data/exercise_guides_it.txt (testi WellCraft). Fonti esterne non lette.

let groupMoves: [Move] = stFloorA() + stStanding() + stSeated() + stSupine() + stOther() + stMore() + stThird() + stFourth()

private let stNote = "Tecnica comune, fonte non letta; guida WellCraft (data/exercise_guides_it.txt)"

// MARK: - aiuti

/// Punto più basso delle parti indicate (cm sopra il pavimento).
private func stLow(_ b: Build, _ g: Set<Int32>) -> Float {
    var y: Float = 1e4
    for q in b.prims where g.contains(q.group) {
        if q.kind == 0 { y = min(y, q.a.y - q.a.w, q.b.y - q.b.w) }
        else if q.kind == 1 {
            let v = SIMD3<Float>(q.c0.y * q.b.x, q.c1.y * q.b.y, q.c2.y * q.b.z); y = min(y, q.a.y - length(v))
        }
    }
    return y
}
private func stBuild(_ p: Pose) -> Build { var b = Build(); b.body(solve(p)); return b }
/// Alza o abbassa il bacino finché le parti indicate toccano il pavimento.
private func stGround(_ p: inout Pose, _ g: Set<Int32>, at y: Float = -0.3) {
    for _ in 0..<4 { p.root.y += y - stLow(stBuild(p), g) }
}
private let stTrunk: Set<Int32> = [G.torso, G.head]

/// Riporta specchiato sull'altro lato il braccio spostato da `stClear`, perché le mani restino pari.
private func stMirror(_ p: inout Pose, from s: Float) {
    guard case .palm(let w, let pole, let h) = s > 0 ? p.armL : p.armR else { return }
    let m = Arm.palm(V3(-w.x, w.y, w.z), pole: V3(-pole.x, pole.y, pole.z), hand: V3(-h.x, h.y, h.z))
    if s > 0 { p.armR = m } else { p.armL = m }
}

/// Sposta gli arti indicati di quanto serve perché tocchino il resto del corpo senza entrarci.
/// Stessi punti di prova di `--attraversa`; `arm` e `leg` sono i cm di schiacciamento ammessi.
private struct StLimbs: OptionSet { let rawValue: Int; static let armL = StLimbs(rawValue: 1), armR = StLimbs(rawValue: 2), legL = StLimbs(rawValue: 4), legR = StLimbs(rawValue: 8)
    static let arms: StLimbs = [.armL, .armR], legs: StLimbs = [.legL, .legR] }
private func stClear(_ p: inout Pose, _ limbs: StLimbs, arm: Float = 3.2, leg: Float = 2.4) {
    for _ in 0..<40 {
        let k = solve(p); var b = Build(); b.body(k); var moved = false
        func worst(_ a: V3, _ c: V3, _ ra: Float, _ rb: Float, _ g: Set<Int32>, _ best: inout (d: Float, u: Float, q: V3, g: Set<Int32>)) {
            for j in 0...8 { let u = Float(j) / 8, q = lerp(a, c, u), d = lerp(ra, rb, u) - bodyDist(b, q, groups: g); if d > best.d { best = (d, u, q, g) } }
        }
        func away(_ q: V3, _ g: Set<Int32>) -> V3 {
            let e: Float = 0.5
            let n = V3(bodyDist(b, q + V3(e, 0, 0), groups: g) - bodyDist(b, q - V3(e, 0, 0), groups: g),
                       bodyDist(b, q + V3(0, e, 0), groups: g) - bodyDist(b, q - V3(0, e, 0), groups: g),
                       bodyDist(b, q + V3(0, 0, e), groups: g) - bodyDist(b, q - V3(0, 0, e), groups: g))
            return length(n) > 1e-4 ? normalize(n) : V3(0, 1, 0)
        }
        for s: Float in [1, -1] {
            let a = k.arm(s), l = k.leg(s)
            if limbs.contains(s > 0 ? .armL : .armR) {
                var f: (d: Float, u: Float, q: V3, g: Set<Int32>) = (arm, 0, .zero, []), e = f
                worst(lerp(a.el, a.wr, 0.1), a.wr, 3.6, 2.6, s > 0 ? [G.uR, G.fR] : [G.uL, G.fL], &f)
                worst(lerp(a.el, a.wr, 0.1), a.wr, 3.6, 2.6, [G.head, G.tL, G.tR, G.sL, G.sR], &f)
                worst(lerp(a.sh, a.el, 0.4), a.el, 4.2, 3.8, [G.head, G.tL, G.tR, G.sL, G.sR], &e)
                var dw = V3.zero, dp = V3.zero
                if !limbs.contains(s > 0 ? .armR : .armL) {      // è il braccio fermo a entrare in questo
                    let o = k.arm(-s); var g: (d: Float, u: Float, q: V3, g: Set<Int32>) = (arm, 0, .zero, [])
                    worst(lerp(o.el, o.wr, 0.1), o.wr, 3.6, 2.6, s > 0 ? [G.uL, G.fL] : [G.uR, G.fR], &g)
                    if g.d > arm { dw -= away(g.q, g.g) * min(2, (g.d - arm) * 0.7); moved = true }
                }
                if f.d > arm { dw = away(f.q, f.g) * min(2, (f.d - arm) * 0.7); moved = true }
                if e.d > arm { let n = away(e.q, e.g); dp = n * min(0.3, (e.d - arm) * 0.12); dw += n * min(1, (e.d - arm) * 0.25); moved = true }
                if dw != .zero || dp != .zero {
                    let cur = s > 0 ? p.armL : p.armR, new: Arm
                    switch cur {
                    case .grip(let w, let pole): new = .grip(w + dw, pole: pole + dp)
                    case .palm(let w, let pole, let h): new = .palm(w + (w.y < 4 ? V3(dw.x, 0, dw.z) : dw), pole: pole + dp, hand: h)
                    case .fist(let w, let pole, let h): new = .fist(w + dw, pole: pole + dp, hand: h)
                    case .fk(let u, let v): new = .fk(normalize(u + dp * 0.4), normalize(v + dw * 0.035))
                    case .fkOpen(let u, let v, let h): new = .fkOpen(normalize(u + dp * 0.4), normalize(v + dw * 0.035), h)
                    }
                    if s > 0 { p.armL = new } else { p.armR = new }
                }
            }
            if limbs.contains(s > 0 ? .legL : .legR) {
                let oth: Set<Int32> = s > 0 ? [G.tR, G.sR, G.shoeR] : [G.tL, G.sL, G.shoeL]
                var f: (d: Float, u: Float, q: V3, g: Set<Int32>) = (leg, 0, .zero, []), c = f
                worst(l.foot.pt(V3(0, 0, 2)), l.foot.pt(V3(0, 13, 0)), 3.5, 2.5, oth, &f)
                worst(l.foot.pt(V3(0, 0, 2)), l.foot.pt(V3(0, 13, 0)), 3.5, 2.5, [G.torso, G.head], &f)
                worst(l.kn, l.an, 5, 3.6, oth, &c)
                var da = V3.zero, dk = V3.zero
                if !limbs.contains(s > 0 ? .legR : .legL) {      // è la gamba ferma a entrare in questa
                    let o = k.leg(-s), mine: Set<Int32> = s > 0 ? [G.tL, G.sL, G.shoeL] : [G.tR, G.sR, G.shoeR]
                    var g: (d: Float, u: Float, q: V3, g: Set<Int32>) = (leg, 0, .zero, [])
                    worst(o.kn, o.an, 5, 3.6, mine, &g)
                    if g.d > leg { da -= away(g.q, g.g) * min(1.5, (g.d - leg) * 0.6); moved = true }
                }
                if f.d > leg { da = away(f.q, f.g) * min(1.5, (f.d - leg) * 0.6); moved = true }
                if c.d > leg { let n = away(c.q, c.g); da += n * min(1.5, (c.d - leg) * 0.5 * c.u); dk = n * min(0.2, (c.d - leg) * 0.08 * (1 - c.u)); moved = true }
                if da != .zero || dk != .zero {
                    let cur = s > 0 ? p.legL : p.legR, new: Leg
                    switch cur {
                    case .ik(let an, let pole, let toe): new = .ik(an + da, pole: pole + dk, toe: toe)
                    case .track(let an, let toe): new = .track(an + da, toe: toe)
                    case .fk(let t, let sh, let toe):
                        if length(t - sh) < 1e-4 { let d = normalize(t + dk * 0.25 + da * 0.014); new = .fk(d, d, toe) }   // la gamba tesa resta tesa
                        else { new = .fk(normalize(t + dk * 0.5), normalize(sh + da * 0.028), toe) }
                    }
                    if s > 0 { p.legL = new } else { p.legR = new }
                }
            }
        }
        if !moved { break }
    }
}
private let stAll: Set<Int32> = [G.torso, G.head, G.uL, G.uR, G.fL, G.fR, G.tL, G.tR, G.sL, G.sR]

private func stFloorRule() -> Rule { Rule("il corpo non affonda nel pavimento (punto più basso, cm)", nil, -1.8...80) { stLow($0.b, stAll) } }
private func stTouch(_ name: String, _ g: Set<Int32>, _ t: Float? = nil, _ r: ClosedRange<Float> = -1.8...1.8) -> Rule { Rule(name, t, r) { stLow($0.b, g) } }
private func stSpine(_ r: ClosedRange<Float> = -12...6) -> Rule { Rule("schiena neutra", nil, r) { $0.spine } }

private extension Props {
    /// Tappetino sottile a filo del pavimento.
    mutating func stMat(_ z0: Float, _ z1: Float, half: Float = 30) { box(V3(0, -0.9, (z0 + z1) / 2), V3(half, 0.6, (z1 - z0) / 2), round: 0.5) }
    /// Parete verticale perpendicolare a Z (o a X), faccia a `at`.
    mutating func stWallZ(_ z: Float, x0: Float = -36, x1: Float = 36, h: Float = 190) { box(V3((x0 + x1) / 2, h / 2, z), V3((x1 - x0) / 2, h / 2, 2), round: 0.6) }
}

/// Limiti cambiati dopo la prima misura perché erano sbagliati.
private let stLimitNotes: [String: String] = [
    "chair_lower_back_fold": "busto ammesso da 55°: oltre, l'anca supera la flessione possibile nello scheletro",
    "windmill_toe_touch": "ginocchia da 155°, piedi a 45-65 cm; disegnato un solo lato (l'alternanza farebbe scattare le braccia)",
    "chair_chest_opener": "gomiti ad almeno 34 cm dal centro",
    "cobra_stretch": "col bacino a terra i gomiti restano piegati (60-150°)",
    "cat_cow": "escursione della schiena ampliata per rendere leggibili le due posizioni",
    "couch_stretch": "estensione dell'anca posteriore portata a 17-26°",
    "foam_roll_hamstrings": "a busto inclinato le mani stanno fino a 55 cm dietro il bacino",
    "foam_roll_calves": "a busto inclinato le mani stanno fino a 55 cm dietro il bacino",
]

private func st(_ id: String, _ title: String, _ covers: [String], _ primary: [Mu], _ secondary: [Mu] = [], cam: Cam, rules: [Rule],
                rest: Float = 1, frames: Int = 24, feetMove: Bool = false, loop: Bool = false, load: Float? = nil,
                props: @escaping (Skel, Float) -> Props = { _, _ in Props() }, pose: @escaping (Float) -> Pose) -> Move {
    Move(id: id, title: title, primary: primary, secondary: secondary, cam: cam, rest: loop ? 0.25 : rest, frames: frames, loop: loop,
         pose: pose, props: props, rules: rules, covers: covers, load: load, feetMove: feetMove, note: stNote + (stLimitNotes[id].map { ". Limite corretto: " + $0 } ?? ""))
}
private let matProps: (Skel, Float) -> Props = { _, _ in var q = Props(); q.stMat(-90, 90); return q }

// MARK: - quadrupedia

/// Quadrupedia con le ginocchia in z = 0; `phi` = coscia dalla verticale (positivo = bacino verso i talloni). Collo del piede a terra.
private func stKneel(phi: Float, pitch: Float, half: Float = 9.2) -> Pose {
    var p = Pose()
    let len = (1 + pow((half - 9.2) / Dim.th, 2)).squareRoot()      // ginocchia larghe: la coscia si apre
    p.root = V3(0, 5.3 + Dim.th * cos(rad(phi)) / len, -Dim.th * sin(rad(phi)) / len)
    p.pitch = pitch
    p.legs { s in .fk(V3(s * (half - 9.2) / Dim.th, -cos(rad(phi)), sin(rad(phi))), V3(0, 0.05, -1), V3(0, -0.25, -1)) }
    return p
}
/// Piega il torace (e se serve il bacino) finché la spalla è all'altezza `y`.
private func stShoulderY(_ p: inout Pose, _ y: Float) {
    for _ in 0..<20 { p.tho.x += (solve(p).L.sh.y - y) * 0.9 }
}
private let stWristY: Float = 2.9
private func stPalm(_ p: inout Pose, x: Float, z: Float, pole: V3 = V3(0.15, 0.1, -1), dir: V3 = V3(0, 0, 1)) {
    p.arms { s in .palm(V3(s * x, stWristY, z), pole: V3(s * pole.x, pole.y, pole.z), hand: V3(s * dir.x, dir.y, dir.z)) }
    p.grips { _ in V3(1, 0, 0) }
}
private let stQuadHandZ: Float = { var p = stKneel(phi: 0, pitch: 83); stShoulderY(&p, 57); return solve(p).L.sh.z + 1 }()

private func stCatPose(_ c: Float) -> Pose {      // c: -1 mucca, 0 neutra, 1 gatto
    let cow = max(0, -c), cat = max(0, c)
    var p = stKneel(phi: 0, pitch: 83 + 21 * cow - 40 * cat)
    p.lum = V3(-18 * cow + 32 * cat, 0, 0); p.tho = V3(-12 * cow + 24 * cat, 0, 0); p.protract = -3.5 * cow + 6 * cat
    p.neck = V3(-4 - 24 * cow + 36 * cat, 0, 0)
    stShoulderY(&p, 56.8)
    stPalm(&p, x: 18, z: stQuadHandZ)
    return p
}
private let stQuadRules: [Rule] = [
    Rule("cosce verticali sotto il bacino (gradi)", nil, 0...4) { angle($0.s.lL.hip - $0.s.lL.kn, V3(0, 1, 0)) },
    Rule("mani sotto le spalle (cm)", nil, -10...10) { $0.s.L.wr.z - $0.s.L.sh.z },
    Rule("braccia tese", nil, 160...180) { $0.elbow() },
    Rule("ginocchia ad angolo retto", nil, 85...100) { $0.knee() },
    Rule("mano a terra (cm)", nil, 1.5...4) { $0.s.L.wr.y },
    stTouch("ginocchio a terra (cm)", [G.sL, G.tL]), stFloorRule()
]

private func stCatCow() -> Move {
    st("cat_cow", "Gatto e mucca", ["cat_cow", "pos:catcow"], [.schiena], [.addome], cam: Cam(az: 82, el: 8), rules: stQuadRules + [
        Rule("mucca: schiena inarcata", 0, -42 ... -14) { $0.spine },
        Rule("gatto: schiena arrotondata", 1, 30...62) { $0.spine }
    ], rest: 1, props: matProps) { t in stCatPose(lerp(-1, 1, t)) }
}
private func stCat() -> Move {
    st("cat_stretch", "Gatto", ["fx_cat_stretch"], [.schiena], cam: Cam(az: 82, el: 8), rules: stQuadRules + [
        Rule("partenza neutra", 0, -8...6) { $0.spine },
        Rule("schiena arrotondata", 1, 30...62) { $0.spine }
    ], props: matProps) { t in stCatPose(t) }
}

/// Aria fra la faccia superiore del tallone e i glutei (o la coscia): il punto più vicino.
private func stHeelGap(_ b: Build, _ an: V3) -> Float {
    var best: Float = 1e3
    for dz: Float in [-4, -2, 0, 2, 4, 6] {
        var y = an.y
        while bodyDist(b, V3(an.x, y, an.z + dz), groups: [G.sL, G.shoeL]) < 0 && y < an.y + 25 { y += 0.25 }
        best = min(best, bodyDist(b, V3(an.x, y, an.z + dz), groups: [G.torso, G.tL]))
    }
    return best
}

private func stChild() -> Move {
    func pose(_ t: Float) -> Pose {
        let a = smooth01(t)
        var p = stKneel(phi: lerp(0, 66.5, a), pitch: lerp(83, 81, a), half: 13)
        p.lum = V3(14 * a, 0, 0); p.tho = V3(14 * a, 0, 0)
        stShoulderY(&p, lerp(57, 25, a))
        p.neck = V3(-4, 0, 0)
        // il collo si piega quanto serve perché la fronte arrivi a terra
        var lo: Float = -20, hi: Float = 75
        for _ in 0..<16 { p.neck.x = (lo + hi) / 2; if stLow(stBuild(p), [G.head]) > lerp(30, 0.2, a) { lo = p.neck.x } else { hi = p.neck.x } }
        var z = stQuadHandZ + 50 * a
        stPalm(&p, x: lerp(18, 26, a), z: z, pole: V3(0.9, 0.35, -0.2))
        // le mani avanzano finché le braccia sono distese
        for _ in 0..<60 where a > 0 {
            let j = solve(p)
            z += (lerp(length(j.L.wr - j.L.sh), 53.2, min(1, a * 1.5)) - length(j.L.wr - j.L.sh)) * 0.6
            stPalm(&p, x: lerp(18, 26, a), z: z, pole: V3(0.9, 0.35, -0.2))
        }
        return p
    }
    return st("childs_pose", "Posizione del bambino", ["fx_childs_pose", "pos:child"], [.schiena], [.glutei], cam: Cam(az: 58, el: 32), rules: [
        Rule("partenza in quadrupedia: braccia tese", 0, 160...180) { $0.elbow() },
        Rule("glutei sui talloni (aria fra tallone e gluteo, cm)", 1, -3...4) { stHeelGap($0.b, $0.s.lL.an) },
        Rule("busto sulle cosce (angolo dell'anca)", 1, 24...40) { $0.hip() },
        Rule("braccia distese avanti", 1, 150...180) { $0.elbow() },
        Rule("fronte a terra (cm)", 1, -1.5...1.5) { stLow($0.b, [G.head]) },
        Rule("mani avanti alle spalle (cm)", 1, 40...60) { $0.s.L.wr.z - $0.s.L.sh.z },
        stTouch("ginocchia a terra (cm)", [G.sL, G.tL]), stFloorRule()
    ], props: matProps, pose: pose)
}

// MARK: - cobra

private func stCobra() -> Move {
    func base(_ t: Float) -> Pose {
        var p = Pose()
        p.root = V3(0, 11, 0); p.pitch = 90
        p.lum = V3(lerp(-7, -22, t), 0, 0); p.tho = V3(lerp(-7, -20, t), 0, 0); p.neck = V3(lerp(-16, -4, t), 0, 0)
        p.legs { s in .fk(V3(0, -0.03, -1), V3(0, 0.0, -1), V3(0, -0.3, -1)) }
        stGround(&p, [G.tL, G.tR])
        return p
    }
    let sh = solve(base(1)).L.sh
    let hz = sh.z + 3
    return st("cobra_stretch", "Cobra", ["cobra_stretch"], [.addome], [.schiena], cam: Cam(az: 80, el: 10), rules: [
        stTouch("bacino a terra (cm)", [G.torso]),
        Rule("bacino a terra: anche (cm)", nil, 6...13) { $0.s.lL.hip.y },
        Rule("petto sollevato alla fine (spalle, cm)", 1, 26...45) { $0.s.L.sh.y },
        Rule("spalle basse in partenza (cm)", 0, 6...24) { $0.s.L.sh.y },
        Rule("gomiti piegati, non bloccati (bacino a terra)", 1, 60...150) { $0.elbow() },
        Rule("estensione moderata della schiena", 1, -48 ... -25) { $0.spine },
        Rule("gambe distese", nil, 170...180) { $0.knee() },
        stFloorRule()
    ], props: matProps) { t in
        var p = base(t)
        stPalm(&p, x: 21, z: hz, pole: V3(0.35, 0.5, -1))
        return p
    }
}

// MARK: - cane a testa in giù

private func stDownDog() -> Move {
    let footZ: Float = -62, handZ: Float
    func end() -> Pose {
        var p = Pose(); p.root = V3(0, 72, 0); p.pitch = 128; p.tho = V3(-3, 0, 0); p.neck = V3(0, 0, 0)
        return p
    }
    do {
        let sh = solve(end()).L.sh, dy = sh.y - stWristY, dx: Float = 18 - sh.x, r: Float = 54.3
        handZ = sh.z + max(0, r * r - dy * dy - dx * dx).squareRoot()
    }
    return st("downward_dog", "Cane a testa in giù", ["downward_dog"], [.femorali], [.polpacci, .spalle], cam: Cam(az: 84, el: 8), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("gambe quasi tese alla fine", 1, 160...178) { $0.knee() },
        Rule("anche in alto (cm)", 1, 62...80) { $0.s.lL.hip.y },
        Rule("schiena lunga, non ingobbita", 1, -14...6) { $0.spine },
        Rule("testa fra le braccia (braccio-busto, gradi)", 1, 150...180) { $0.armLift() },
        Rule("mani a terra (cm)", nil, 1.5...4) { $0.s.L.wr.y },
        Rule("talloni bassi alla fine (caviglia, cm)", 1, 8...14) { $0.s.lL.an.y },
        stFloorRule()
    ], feetMove: true, props: { _, _ in var q = Props(); q.stMat(-85, 95); return q }) { t in
        var p = Pose()
        let a = smooth01(t)
        // partenza: quadrupedia con le dita dei piedi puntate; mani ferme, braccia sempre tese
        let z0 = handZ - 49
        p.root = V3(0, lerp(49.3, 72, a), lerp(z0, 0, a)); p.pitch = lerp(83, 128, a)
        p.tho = V3(lerp(0, -3, a), 0, 0); p.neck = V3(lerp(-8, 0, a), 0, 0)
        stPalm(&p, x: 18, z: handZ)
        for _ in 0..<14 {
            let sh = solve(p).L.sh, dy = sh.y - stWristY, dx: Float = 18 - sh.x
            p.root.z += (handZ - max(0, 54.4 * 54.4 - dy * dy - dx * dx).squareRoot() - sh.z) * 0.9
        }
        let an = V3(9.2, lerp(16.3, 11.4, a), lerp(z0 - 40.5, footZ, a))
        p.legs { s in .ik(V3(s * an.x, an.y, an.z), pole: V3(s * 0.02, lerp(-1, 0, a), 1), toe: V3(0, lerp(-0.55, -0.2, a), lerp(0.85, 1, a))) }
        stPalm(&p, x: 18, z: handZ)
        return p
    }
}

// MARK: - affondo in ginocchio

private enum StArms { case hips, up, grabFoot, thigh }
/// In ginocchio sul destro, sinistro avanti. `ext` = gradi di coscia posteriore oltre la verticale.
private func stHalfKneel(ext: Float, pitch: Float, frontZ: Float, rearShin: V3, rearToe: V3) -> Pose {
    var p = Pose()
    p.root = V3(0, 5.3 + Dim.th * cos(rad(ext)), Dim.th * sin(rad(ext)))
    p.pitch = pitch
    p.legL = .ik(V3(11, Dim.ankleY, frontZ), pole: V3(0.05, 1, 0.6), toe: V3(0.05, 0, 1))
    p.legR = .fk(V3(0, -cos(rad(ext)), -sin(rad(ext))), rearShin, rearToe)
    return p
}
private func stHipsArms(_ p: inout Pose) {
    let k = solve(p)
    p.arms { s in .grip(k.pelvis.pt(V3(s * 17.5, 7, 0)), pole: V3(s, 0.2, -0.5)) }
    p.grips { _ in V3(0, 0, 1) }
}
private func stHalfKneelRules(_ extEnd: ClosedRange<Float>) -> [Rule] {
    [
        stTouch("ginocchio posteriore a terra (cm)", [G.sR, G.tR]),
        Rule("piede anteriore a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("ginocchio anteriore sopra la caviglia alla fine (stinco, gradi)", 1, 0...14) { $0.shin() },
        Rule("ginocchio anteriore circa ad angolo retto alla fine", 1, 80...105) { $0.knee() },
        Rule("busto eretto alla fine", 1, 0...10) { $0.trunk },
        stSpine(-10...6),
        Rule("anca posteriore in estensione alla fine (coscia dietro la verticale, gradi)", 1, extEnd) { let d = $0.s.lR.hip - $0.s.lR.kn; return atan2(d.z, d.y) * 180 / .pi },
        stFloorRule()
    ]
}
private func stHipFlexor(_ id: String, _ title: String, _ covers: [String], arms: StArms) -> Move {
    st(id, title, covers, [.quadricipiti], [.glutei], cam: Cam(az: 76, el: 9), rules: stHalfKneelRules(12...24) + (arms == .up ? [
        Rule("braccia in alto alla fine", 1, 150...180) { $0.armLift() }, Rule("braccia tese alla fine", 1, 160...180) { $0.elbow() }] : []),
       props: matProps) { t in
        var p = stHalfKneel(ext: lerp(0, 17, t), pitch: lerp(0, -3, t), frontZ: 56, rearShin: V3(0, 0.05, -1), rearToe: V3(0, -0.25, -1))
        stHipsArms(&p)
        if arms == .up {
            let a = smooth01(t), deg = lerp(10, 164, a)
            p.arms { s in .fk(dirS(deg, out: lerp(30, 10, a), side: s), dirS(deg + lerp(28, 10, a), out: lerp(0, 5, a), side: s)) }
        }
        return p
    }
}

private func stCouch() -> Move {
    // sinistro avanti, stinco destro appoggiato al sostegno verticale, piede in alto
    let wall: Float = -18
    func pose(_ t: Float) -> Pose {
        var p = stHalfKneel(ext: lerp(14, 22, t), pitch: lerp(26, -2, t), frontZ: 60, rearShin: V3(0, 1, -0.3), rearToe: V3(0, 0.15, -1))
        let k = solve(p)
        let h = lerp(k.lL.kn + V3(2, 9, -2), k.pelvis.pt(V3(17.5, 7, 0)), smooth01(t))
        p.armL = .grip(V3(max(h.x, 12), h.y, h.z), pole: V3(1, 0, -0.6))
        p.armR = .grip(V3(-max(h.x, 12) + lerp(14, 0, t), h.y, h.z), pole: V3(-1, 0, -0.6))
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
    return st("couch_stretch", "Couch stretch", ["couch_stretch"], [.quadricipiti], [.glutei], cam: Cam(az: 76, el: 9), rules: stHalfKneelRules(17...26) + [
        Rule("stinco posteriore verso l'alto (dalla verticale, gradi)", nil, 0...22) { 180 - $0.shin(-1) },
        Rule("tallone verso il gluteo (ginocchio posteriore)", 1, 28...50) { $0.knee(-1) }
    ], props: { _, _ in var q = Props(); q.stMat(-40, 90); q.box(V3(-9, 19, wall - 11), V3(19, 19, 11), round: 2.5); return q }, pose: pose)
}

private func stFloorA() -> [Move] {
    [stChild(), stCatCow(), stCat(), stCobra(), stDownDog(),
     stHipFlexor("hip_flexor_stretch", "Flessori dell'anca in ginocchio", ["hip_flexor_stretch", "pos:hip_flexor"], arms: .hips),
     stHipFlexor("kneeling_hip_flexor_arms_up", "Flessori in ginocchio, braccia in alto", ["fx_kneeling_hip_flexor"], arms: .up),
     stCouch()]
}

// MARK: - in piedi

private func stUp(half: Float = 11) -> Pose { var p = Pose(); p.stand(half: half, out: 9); return p }
private let stSide: (Float) -> Arm = { s in .fk(dirS(1, out: 8, side: s), dirS(8, out: 3, side: s)) }
private let stFeetRule = Rule("piedi a terra (caviglia, cm)", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) }
private func stNeckTilt(_ o: O) -> V3 { o.s.chest.r.transpose * o.s.head.r.columns.1 }
private func stNeckFace(_ o: O) -> V3 { o.s.chest.r.transpose * o.s.head.r.columns.2 }

private func stNeck(_ id: String, _ title: String, _ covers: [String], cam: Cam, _ neck: V3, _ rules: [Rule]) -> Move {
    var m = st(id, title, covers, [], cam: cam, rules: rules + [
        Rule("spalle ferme e pari (differenza di altezza, cm)", nil, 0...0.6) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("busto eretto", nil, 0...6) { $0.trunk }, stSpine(), stFeetRule
    ]) { t in var p = stUp(); p.neck = neck * t; p.arms(stSide); return p }
    m.focus = (V3(0, 146, 0), 30)      // si muove solo la testa: da lontano non si legge
    return m
}

private func stOverhead() -> Move {
    st("overhead_stretch", "Allungamento in alto", ["pos:overhead", "fx_overhead_stretch", "fx_upward_stretch"], [.spalle], [.schiena], cam: Cam(az: 28, el: 8), rules: [
        Rule("braccia tese in alto alla fine", 1, 150...180) { $0.elbow() },
        Rule("mani sopra la testa alla fine (cm)", 1, 12...40) { $0.s.L.wr.y - $0.s.head.pt(V3(0, 26, 0)).y },
        Rule("mani unite alla fine (distanza polsi, cm)", 1, 6...16) { length($0.s.L.wr - $0.s.R.wr) },
        stSpine(), Rule("busto eretto, senza inarcare", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        // le mani salgono davanti al corpo a braccia quasi tese, poi spingono i palmi in alto
        let ang = lerp(14, 178, a)
        let dir = normalize(V3(-lerp(0.02, 0.17, a), -cos(rad(ang)), sin(rad(ang))))
        p.armL = .fk(dirS(10, out: 8, side: 1), dirS(20, out: 0, side: 1))
        var w = V3()
        for _ in 0..<6 {
            w = solve(p).L.sh + dir * 53.8
            p.arms { s in .palm(V3(s * max(7, w.x), w.y, w.z), pole: V3(s, 0, -0.25), hand: V3(-s, 0.05, 0.05)) }
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stCrossArm() -> Move {
    st("cross_body_shoulder", "Spalla incrociata", ["pos:cross_arm", "fx_shoulder_stretch"], [.spalle], cam: Cam(az: 22, el: 12), rules: [
        Rule("braccio allungato quasi teso", nil, 155...180) { $0.elbow(1) },
        Rule("braccio davanti al petto alla fine (gradi dal fianco)", 1, 70...105) { $0.armLift(1) },
        Rule("braccio verso la spalla opposta (polso oltre la linea mediana, cm)", 1, 10...34) { -$0.s.L.wr.x },
        Rule("spalla bassa (differenza, cm)", nil, -3...4) { $0.s.L.sh.y - $0.s.R.sh.y },
        Rule("busto non ruotato", nil, -0.1...4) { angle($0.s.chest.r.columns.2, V3(0, 0, 1)) },
        stSpine(), stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t); p.protract = 3 * a
        let k = solve(p)
        let wr = k.L.sh + slerpDir(V3(0.05, -0.55, 0.83), V3(-0.78, -0.07, 0.62), a) * 54.2
        p.armL = .palm(wr, pole: V3(0.2, -1, 0), hand: wr - k.L.sh)
        let j = solve(p)
        p.armR = .grip(lerp(j.L.el, j.L.wr, 0.3) + V3(0, -3, 5), pole: V3(-0.6, -1, 0))
        p.gripAxisR = V3(0, 1, 0)
        stClear(&p, .armR); return p
    }
}

private func stTriceps() -> Move {
    st("overhead_triceps", "Tricipiti sopra la testa", ["pos:tricep", "fx_overhead_triceps", "fx_triceps_stretch", "fx_tricep_side_stretch"], [.tricipiti], cam: Cam(az: 208, el: 20), rules: [
        Rule("gomito molto piegato", 1, 30...60) { $0.elbow(-1) },
        Rule("braccio in alto (gradi dal fianco)", 1, 155...180) { $0.armLift(-1) },
        Rule("mano dietro la nuca (cm dietro la testa)", 1, 5...16) { $0.s.head.o.z - $0.s.R.grip.z },
        Rule("l'altra mano sul gomito (cm)", 1, 2...9) { length($0.s.L.grip - $0.s.R.el) },
        Rule("collo dritto", nil, 0...8) { $0.headTilt },
        stSpine(), Rule("busto eretto", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        // il braccio destro parte già in alto col gomito piegato, poi la sinistra lo spinge un poco
        p.armR = .fk(slerpDir(V3(-0.3, 0.93, 0.18), V3(-0.12, 0.99, -0.06), a), slerpDir(V3(0.6, -0.55, -0.55), V3(0.55, -0.78, -0.3), a))
        let k = solve(p)
        p.armL = .grip(k.R.el + V3(3.5, 3, -2), pole: V3(1, -0.4, 0.5))
        p.gripAxisL = V3(0, 0, 1)
        return p
    }
}

private func stSideBend() -> Move {
    st("standing_side_bend", "Inclinazione laterale in piedi", ["pos:side_bend", "fx_standing_lateral_stretch"], [.addome], [.schiena], cam: Cam(az: 4, el: 6), rules: [
        Rule("inclinazione laterale del busto alla fine", 1, 16...34) { asin(-$0.trunkDir.x) * 180 / .pi },
        Rule("nessuna rotazione del busto", nil, -0.1...5) { atan2(-$0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x).magnitude * 180 / .pi },
        Rule("braccio in alto (gradi dal fianco)", 1, 150...180) { $0.armLift(1) },
        Rule("braccio in alto quasi teso", 1, 150...180) { $0.elbow(1) },
        Rule("busto non piegato in avanti (cm)", nil, -4...4) { $0.s.head.o.z - $0.s.pelvis.o.z },
        stFeetRule
    ]) { t in
        var p = stUp(half: 11); let a = smooth01(t)
        p.lum = V3(0, 0, 14 * a); p.tho = V3(0, 0, 15 * a)
        let ang = lerp(12, 196, a)
        p.armL = .fk(V3(sin(rad(ang)), -cos(rad(ang)), 0), V3(sin(rad(ang + 9 + 6 * a)), -cos(rad(ang + 9 + 6 * a)), 0))
        p.armR = stSide(-1)
        return p
    }
}

private func stWrist() -> Move {
    st("wrist_extensor_stretch", "Polsi e avambracci", ["pos:wrist"], [], cam: Cam(az: 88, el: 16), rules: [
        Rule("braccio allungato teso", nil, 165...180) { $0.elbow(1) },
        Rule("braccio davanti (gradi dal fianco)", nil, 65...95) { $0.armLift(1) },
        Rule("polso in estensione moderata alla fine", 1, 50...75) { $0.wrist(1) },
        Rule("l'altra mano sulle dita (cm)", 1, 0...6) { length($0.s.R.grip - ($0.s.L.wr + $0.s.L.hand.r.columns.1 * 12)) },
        stSpine(), Rule("busto eretto", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        let u = normalize(V3(-0.45, -0.34, 0.83)), hand = slerpDir(u, V3(0, -0.95, 0.3), 0.15 + 0.77 * a)
        p.armL = .fkOpen(u, u, hand); p.gripAxisL = V3(1, 0, 0)
        let k = solve(p)
        p.armR = .grip(k.L.wr + k.L.hand.r.columns.1 * 12 + V3(-1.5, -1, 1), pole: V3(-1, -0.6, 0))
        p.gripAxisR = V3(1, 0, 0)
        return p
    }
}

private func stChestOpen() -> Move {
    st("chest_hands_behind_back", "Petto con mani dietro la schiena", ["pos:chest_open", "fx_chest_and_front_of_shoulder_stretch"], [.petto], [.spalle], cam: Cam(az: 138, el: 10), rules: [
        Rule("braccia tese alla fine", 1, 160...180) { $0.elbow() },
        Rule("mani intrecciate (distanza, cm)", 1, 3...9) { length($0.s.L.grip - $0.s.R.grip) },
        Rule("braccia dietro e sollevate alla fine (gradi dal fianco)", 1, 28...50) { $0.armLift() },
        Rule("spalle basse (cm rispetto alla partenza)", 1, 138...147) { $0.s.L.sh.y },
        stSpine(), Rule("busto non piegato in avanti", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        p.protract = -3.5 * a; p.shrug = -1 * a; p.tho = V3(-7 * a, 0, 0)
        let k = solve(p), r: Float = 61.6, z = lerp(-18, -33, a), dx = k.L.sh.x - 3, dz = z - k.L.sh.z
        let y = k.L.sh.y - max(0, r * r - dx * dx - dz * dz).squareRoot()
        p.arms { s in .grip(V3(s * 3, y, z), pole: V3(s * 0.6, 0, -1)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func stWallChest(door: Bool) -> Move {
    let wx: Float = door ? 50 : 51.5
    let id = door ? "doorway_chest_stretch" : "wall_chest_stretch"
    return st(id, door ? "Petto allo stipite" : "Pettorali al muro", door ? ["doorway_chest_stretch"] : ["pos:chest_wall"], [.petto], [.spalle], cam: Cam(az: -28, el: 14), rules: [
        Rule("gomito a circa 90 gradi", nil, 75...110) { $0.elbow(1) },
        Rule("gomito all'altezza della spalla (cm)", nil, -6...4) { $0.s.L.el.y - $0.s.L.sh.y },
        Rule("avambraccio sul muro (cm fra gomito e parete)", nil, 2.5...6) { wx - $0.s.L.el.x },
        Rule("mano sul muro (cm)", nil, 2.5...9) { wx - $0.s.L.wr.x },
        Rule("busto ruotato dalla parte opposta alla fine", 1, 20...40) { atan2($0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        stSpine(), stFeetRule
    ], props: { _, _ in
        var q = Props()
        if door { q.box(V3(wx + 4, 100, 0), V3(4, 100, 6), round: 0.8) } else { q.box(V3(wx + 2, 95, -4), V3(2, 95, 22), round: 0.6) }
        return q
    }) { t in
        var p = Pose(); let a = smooth01(t)
        p.root = V3(0, Dim.hipY - (door ? 3.6 : 0.8), 0)
        p.yaw = -14 * a; p.lum = V3(0, -7 * a, 0); p.tho = V3(0, -9 * a, 0)
        if door {
            p.legL = .track(V3(11, Dim.ankleY, 20), toe: V3(0.05, 0, 1)); p.legR = .track(V3(-11, Dim.ankleY, -8), toe: V3(-0.2, 0, 1))
            p.root.z = 4
        } else { p.plant(half: 11, out: 9); p.neck = V3(0, 0, 0) }
        let el = V3(wx - 4.2, door ? 141 : 143, -6)
        for _ in 0..<16 {
            let sh = solve(p).L.sh, dy = el.y - sh.y, dz = el.z - sh.z
            p.root.x += (el.x - max(0, Dim.ua * Dim.ua - dy * dy - dz * dz).squareRoot() - sh.x) * 0.8
        }
        let sh = solve(p).L.sh
        p.armL = .fkOpen(el - sh, V3(0, 1, 0.12), V3(0, 1, 0.05)); p.gripAxisL = V3(0, 0, 1)
        p.armR = stSide(-1)
        return p
    }
}

private func stFold() -> Move {
    st("standing_forward_fold", "Piegamento in avanti in piedi", ["pos:fold"], [.femorali], [.schiena], cam: Cam(az: 80, el: 8), rules: [
        Rule("ginocchia morbide", 1, 150...170) { $0.knee() },
        Rule("busto in basso (testa sotto il bacino, cm)", 1, 25...70) { $0.s.pelvis.o.y - $0.s.head.pt(V3(0, 14, 0)).y },
        Rule("braccia che pendono (dalla verticale)", 1, 0...10) { angle($0.s.L.wr - $0.s.L.sh, V3(0, -1, 0)) },
        Rule("braccia rilassate, quasi tese", 1, 160...180) { $0.elbow() },
        Rule("schiena rilassata, arrotondata", 1, 15...50) { $0.spine },
        stFeetRule
    ], load: 0) { t in
        var p = Pose(); let a = smooth01(t)
        p.plant(half: 11, out: 9); p.root = V3(0, lerp(92.4, 88.5, a), 0)
        p.pitch = lerp(0, 85, a); p.lum = V3(18 * a, 0, 0); p.tho = V3(22 * a, 0, 0); p.neck = V3(18 * a, 0, 0)
        p.balance(over: 3)
        p.arms { s in .fk(dirS(lerp(1, -1, a), out: lerp(8, 3, a), side: s), dirS(lerp(13, 9, a), out: lerp(3, 2, a), side: s)) }
        return p
    }
}

private func stQuadStand() -> Move {
    st("standing_quad_stretch", "Quadricipiti in piedi", ["pos:quad", "fx_quad_stretch"], [.quadricipiti], cam: Cam(az: 80, el: 8), rules: [
        Rule("ginocchio molto piegato, tallone verso il gluteo", 1, 28...45) { $0.knee(1) },
        Rule("ginocchia vicine (cm)", 1, 0...22) { abs($0.s.lL.kn.x - $0.s.lR.kn.x) },
        Rule("ginocchio che punta a terra (coscia dalla verticale)", nil, 0...14) { angle($0.s.lL.kn - $0.s.lL.hip, V3(0, -1, 0)) },
        Rule("la mano tiene il piede (cm dalla caviglia)", 1, 0...9) { length($0.s.L.grip - $0.s.lL.an) },
        Rule("gamba d'appoggio quasi tesa", nil, 165...180) { $0.knee(-1) },
        stSpine(), Rule("busto eretto", nil, 0...8) { $0.trunk }
    ], feetMove: true, props: { _, _ in var q = Props(); q.box(V3(-57, 90, 4), V3(2, 90, 18), round: 0.6); return q }) { t in
        var p = Pose(); let a = smooth01(t)
        p.stand(half: 9.5, out: 4, soft: 0.35); p.pitch = -3 * a; p.tho = V3(-1, 0, 0)
        p.legL = .fk(dirS(lerp(0, -8, a)), dirS(lerp(-95, -152, a)), V3(0, lerp(-0.1, 0.75, a), lerp(-1, -0.65, a)))
        // la mano va incontro al piede che sale
        var e = p; e.pitch = -3; e.legL = .fk(dirS(-8), dirS(-152), V3(0, 0.75, -0.65))
        let k = solve(e)
        p.armL = .grip(lerp(V3(24, 80, 2), k.lL.an + V3(4, 0, 2), a), pole: V3(0.6, 0, -1)); p.gripAxisL = V3(0, 1, 0)
        p.armR = .palm(V3(-52.5, 128, 8), pole: V3(0, -1, -0.3), hand: V3(0, 1, 0.1)); p.gripAxisR = V3(0, 0, 1)
        return p
    }
}

private func stHamStand() -> Move {
    let h: Float = 24
    return st("standing_hamstring_step", "Femorali in piedi con tallone su rialzo", ["pos:ham_stand", "fx_standing_hamstring_and_calf_stretch"], [.femorali], [.polpacci], cam: Cam(az: 82, el: 8), rules: [
        Rule("gamba allungata tesa", nil, 170...180) { $0.knee(1) },
        Rule("tallone appoggiato sul rialzo (caviglia, cm sopra il rialzo)", nil, 5.5...9) { $0.s.lL.an.y - h },
        Rule("punta del piede in alto (gradi dalla verticale)", nil, 0...30) { angle($0.s.lL.foot.r.columns.1, V3(0, 1, 0)) },
        Rule("ginocchio d'appoggio morbido", nil, 160...178) { $0.knee(-1) },
        Rule("inclinazione dall'anca alla fine", 1, 30...50) { $0.trunk },
        stSpine(), Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y }
    ], props: { _, _ in var q = Props(); q.step(9.2, 66, w: 30, d: 26, h: h); return q }) { t in
        var p = Pose(); let a = smooth01(t)
        p.root = V3(0, 92, -1)
        p.pitch = lerp(4, 40, a); p.lum = V3(-2, 0, 0); p.neck = V3(-12 * a, 0, 0)
        p.legR = .track(V3(-10, Dim.ankleY, 0), toe: V3(-0.12, 0, 1))
        let an = V3(9.2, h + 7, 57)
        p.legL = .ik(an, pole: V3(0, 1, 0), toe: V3(0, 1, 0.3))
        for _ in 0..<12 { let l = solve(p).lL.hip, v = l - an; p.root.y += (an.y + max(0, 84.85 * 84.85 - v.z * v.z - v.x * v.x).squareRoot()) - l.y }
        let k = solve(p)
        // mani sulla coscia della gamba allungata
        p.arms { s in .grip(lerp(k.lL.hip, k.lL.kn, 0.55) + V3(s * 4, 10.5, 0), pole: V3(s, 0, -0.6)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stCalf(soleus: Bool) -> Move {
    let wall: Float = 56, back: Float = soleus ? -20 : -40
    var rules: [Rule] = [
        Rule("tallone posteriore a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("piede posteriore diritto in avanti (gradi)", nil, 0...6) { angle($0.s.lL.foot.r.columns.1, V3(0, 0, 1)) },
        Rule("mani al muro (cm fra polso e parete)", nil, 1...4.5) { wall - $0.s.L.wr.z },
        Rule("mani circa all'altezza delle spalle (cm)", 1, -8...8) { $0.s.L.wr.y - $0.s.L.sh.y },
        stSpine(), stFeetRule
    ]
    rules += soleus ? [Rule("ginocchio posteriore piegato alla fine", 1, 135...155) { $0.knee(1) },
                       Rule("stinco posteriore inclinato in avanti (caviglia flessa)", 1, 24...40) { $0.shin(1) }]
                    : [Rule("ginocchio posteriore teso", nil, 168...180) { $0.knee(1) },
                       Rule("stinco posteriore inclinato (caviglia flessa) alla fine", 1, 18...34) { $0.shin(1) }]
    rules.append(Rule("ginocchio anteriore piegato alla fine", 1, soleus ? 110...145 : 95...135) { $0.knee(-1) })
    return st(soleus ? "soleus_wall_stretch" : "calf_wall_stretch", soleus ? "Soleo al muro (ginocchio piegato)" : "Polpacci al muro",
              soleus ? ["pos:soleus", "fx_standing_soleus_and_achilles_stretch"] : ["pos:calf", "fx_calf_stretch_hands_against_wall", "fx_standing_gastrocnemius_calf_stretch"],
              [.polpacci], cam: Cam(az: 82, el: 8), rules: rules,
              props: { _, _ in var q = Props(); q.stWallZ(wall + 2); return q }) { t in
        var p = Pose(); let a = smooth01(t)
        p.legL = .track(V3(10, Dim.ankleY, back), toe: V3(0, 0, 1))
        p.legR = .track(V3(-10, Dim.ankleY, back + (soleus ? 30 : 50)), toe: V3(0, 0, 1))
        p.pitch = lerp(soleus ? 8 : 12, soleus ? 10 : 20, a); p.neck = V3(-4 * a, 0, 0)
        if soleus {
            p.root = V3(0, lerp(89, 86, a), lerp(back + 16, back + 22, a))
        } else {
            // gamba posteriore tesa: il bacino si muove su un arco attorno al tallone
            let z = lerp(back + 31, back + 40, a), d: Float = 84.8
            p.root = V3(0, 80, z)
            for _ in 0..<10 { let h = solve(p).lL.hip, v = h - V3(10, Dim.ankleY, back); p.root.y += Dim.ankleY + max(0, d * d - v.x * v.x - v.z * v.z).squareRoot() - h.y }
        }
        let sh = solve(p).L.sh
        p.arms { s in .palm(V3(s * 19, sh.y, wall - 2.5), pole: V3(s * 0.4, -1, -0.2), hand: V3(0, 1, 0.05)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stStanding() -> [Move] {
    [stNeck("neck_side_stretch", "Collo laterale", ["pos:neck_side", "fx_side_neck_stretch"], cam: Cam(az: 8, el: 6), V3(0, 0, -36), [
        Rule("orecchio verso la spalla: inclinazione alla fine", 1, 28...45) { asin(stNeckTilt($0).x) * 180 / .pi },
        Rule("testa senza rotazione", nil, 0...6) { abs(atan2(stNeckFace($0).x, stNeckFace($0).z)) * 180 / .pi }]),
     stNeck("neck_flexion_stretch", "Mento al petto", ["pos:neck_fwd", "fx_chin_to_chest_stretch"], cam: Cam(az: 74, el: 6), V3(42, 0, 0), [
        Rule("flessione del collo alla fine", 1, 34...48) { atan2(stNeckTilt($0).z, stNeckTilt($0).y) * 180 / .pi },
        Rule("testa al centro", nil, 0...3) { abs(stNeckTilt($0).x) * 57 }]),
     stNeck("neck_rotation_stretch", "Collo in rotazione", ["pos:neck_turn"], cam: Cam(az: 22, el: 2), V3(3, -70, 0), [
        Rule("rotazione della testa alla fine", 1, 50...75) { abs(atan2(stNeckFace($0).x, stNeckFace($0).z)) * 180 / .pi },
        Rule("testa non inclinata (gradi)", nil, -8...8) { -asin(stNeckFace($0).y) * 180 / .pi }]),
     stOverhead(), stCrossArm(), stTriceps(), stSideBend(), stWrist(), stChestOpen(), stWallChest(door: false), stWallChest(door: true),
     stFold(), stQuadStand(), stHamStand(), stCalf(soleus: false), stCalf(soleus: true)]
}

private let stSeatY: Float = 11.4
private func stSit(pitch: Float = 0) -> Pose { var p = Pose(); p.root = V3(0, stSeatY, 0); p.pitch = pitch; return p }
private let stSeatRule = Rule("bacino a terra (punto più basso, cm)", nil, -1.8...1.8) { stLow($0.b, [G.torso]) }
/// Gamba distesa da seduti: `dir` = direzione orizzontale (x verso l'esterno, z avanti).
private func stLongLeg(_ dir: SIMD2<Float>, side: Float, hip: Float) -> Leg {
    let d = simd_normalize(dir), slope = (hip - 7.6) / Dim.th      // il ginocchio resta appoggiato anche se il bacino ruota
    return .fk(V3(side * d.x, -slope, d.y), V3(side * d.x, 0, d.y), V3(side * 0.1, 1, 0.12))
}
/// Seduti con le mani che scendono lungo le gambe tese: `reach` = bersaglio della mano sinistra.
private func stHands(_ p: inout Pose, _ target: V3, pole: V3 = V3(1, -0.2, 0)) {
    p.arms { s in .grip(V3(s * target.x, target.y, target.z), pole: V3(s * pole.x, pole.y, pole.z)) }
}

private func stForward(one: Bool, calf: Bool = false) -> Move {
    let id = one ? "seated_hamstring_one_leg" : "seated_forward_fold"
    func pose(_ t: Float) -> Pose {
        let a = smooth01(t)
        var p = stSit(pitch: lerp(6, 40, a)); p.neck = V3(-8 * a, 0, 0); p.lum = V3(3 * a, 0, 0); stGround(&p, [G.torso])
        p.legL = stLongLeg(SIMD2(0.02, 1), side: 1, hip: p.root.y)
        // gamba piegata: pianta contro l'interno della coscia distesa
        p.legR = one ? .ik(V3(-4, 7.5, 26), pole: V3(-1, 0.03, 0.45), toe: V3(0.45, 0.06, 0.9)) : stLongLeg(SIMD2(0.02, 1), side: -1, hip: p.root.y)
        let k = solve(p), aim = lerp(k.lL.kn + V3(3, 9, -12), lerp(k.lL.kn, k.lL.an, one ? 0.72 : 0.62) + V3(3, 8, 0), a)
        if one {
            p.armL = .grip(aim, pole: V3(1, -0.3, 0)); p.armR = .grip(aim + V3(-8, 1, 0), pole: V3(-1, -0.3, 0))
        } else { stHands(&p, aim) }
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, one ? .arms : []); return p
    }
    return st(id, one ? "Femorali da seduti, una gamba tesa" : "Piegamento in avanti da seduti",
              one ? ["pos:hamstring", "fx_seated_hamstring"] : ["seated_forward_fold", "fx_seated_floor_hamstring_stretch"],
              [.femorali], [.schiena], cam: Cam(az: one ? 66 : 82, el: one ? 24 : 10), rules: [
        Rule("gamba davanti tesa", nil, 170...180) { $0.knee(1) },
        Rule("schiena lunga, non ingobbita", nil, -8...8) { $0.spine },
        Rule("inclinazione dall'anca alla fine", 1, 30...48) { $0.trunk },
        Rule("mani oltre il ginocchio alla fine (cm)", 1, 4...40) { $0.gripC.z - $0.s.lL.kn.z },
        Rule("punta del piede in alto (gradi dalla verticale)", nil, 0...20) { angle($0.s.lL.foot.r.columns.1, V3(0, 1, 0)) },
        stSeatRule, stFloorRule()
    ] + (one ? [Rule("l'altra gamba piegata, ginocchio aperto di lato", nil, 28...60) { $0.knee(-1) }] : []), props: matProps, pose: pose)
}

private func stStraddle() -> Move {
    st("seated_straddle", "Adduttori a gambe larghe (straddle)", ["pos:adductor", "fx_the_straddle", "fx_groin_and_back_stretch"], [.femorali], [.quadricipiti], cam: Cam(az: 28, el: 30), rules: [
        Rule("gambe tese", nil, 170...180) { $0.knee() },
        Rule("apertura delle gambe (gradi fra le cosce)", nil, 75...100) { angle($0.s.lL.kn - $0.s.lL.hip, $0.s.lR.kn - $0.s.lR.hip) },
        Rule("busto dritto, non ingobbito", nil, -8...8) { $0.spine },
        Rule("inclinazione dall'anca alla fine", 1, 28...45) { $0.trunk },
        Rule("mani a terra davanti (polso, cm)", nil, 1.5...5) { $0.s.L.wr.y },
        stSeatRule, stFloorRule()
    ], props: { _, _ in var q = Props(); q.stMat(-30, 90, half: 75); return q }) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(22, 38, a)); p.neck = V3(-8 * a, 0, 0); stGround(&p, [G.torso])
        let h = p.root.y
        p.legs { s in stLongLeg(SIMD2(0.72, 0.7), side: s, hip: h) }
        let z = lerp(24, 52, a)
        p.arms { s in .palm(V3(s * 10, stWristY, z), pole: V3(s, 0.3, -0.4), hand: V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stButterfly() -> Move {
    st("butterfly_stretch", "Farfalla", ["pos:butterfly", "butterfly_stretch"], [.quadricipiti], cam: Cam(az: 24, el: 20), rules: [
        Rule("piante dei piedi unite (distanza caviglie, cm)", nil, 6...14) { length($0.s.lL.an - $0.s.lR.an) },
        Rule("talloni vicini al bacino (cm)", nil, 24...40) { $0.s.lL.an.z },
        Rule("ginocchia che scendono alla fine (altezza, cm)", 1, 4...16) { $0.s.lL.kn.y },
        Rule("ginocchia più alte in partenza (cm)", 0, 14...34) { $0.s.lL.kn.y },
        Rule("schiena dritta", nil, -8...6) { $0.spine },
        stSeatRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: 9); stGround(&p, [G.torso])
        p.legs { s in .ik(V3(s * 4.5, 7, 31), pole: V3(s, lerp(0.75, 0.04, a), 0.1), toe: V3(-s * 0.05, 0.06, 1)) }
        let k = solve(p), mid = (k.lL.an + k.lR.an) / 2
        p.arms { s in .grip(mid + V3(s * 4, 6, 8), pole: V3(s * 0.7, 0, -0.3)) }
        p.grips { _ in V3(0, 0, 1) }
        stClear(&p, .legs, leg: 2.2); return p
    }
}

private func stNinety() -> Move {
    st("hip_90_90", "Anche a 90 gradi (90/90)", ["pos:ninety", "hip_90_90"], [.glutei], cam: Cam(az: -34, el: 38), rules: [
        Rule("ginocchio davanti a 90 gradi", nil, 82...100) { $0.knee(1) },
        Rule("ginocchio di lato a 90 gradi", nil, 82...100) { $0.knee(-1) },
        Rule("ginocchia a terra (la più alta, cm)", nil, 2...9) { max($0.s.lL.kn.y, $0.s.lR.kn.y) },
        Rule("schiena dritta", nil, -8...6) { $0.spine },
        Rule("busto inclinato sulla gamba davanti alla fine", 1, 20...38) { $0.trunk },
        stSeatRule, stFloorRule()
    ], props: { _, _ in var q = Props(); q.stMat(-55, 75, half: 65); return q }) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(6, 30, a)); p.neck = V3(-6 * a, 0, 0); stGround(&p, [G.torso])
        let slope = (p.root.y - 7) / Dim.th
        p.legL = .fk(V3(0.12, -slope, 1), V3(-1, -0.02, 0.1), V3(-0.3, 0.1, 1))
        p.legR = .fk(V3(-1, -slope, -0.05), V3(0.05, -0.02, -1), V3(-0.25, -0.1, -1))
        let k = solve(p)
        // mani sulla gamba davanti
        p.armL = .grip(k.lL.kn + V3(1, 9, -3), pole: V3(1, 0, -0.5))
        p.armR = .grip(lerp(k.lL.kn, k.lL.an, 0.5) + V3(0, 10, 0), pole: V3(-1, 0, -0.3))
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stSeatedTwist() -> Move {
    // gamba destra distesa, piede sinistro appoggiato a terra oltre il ginocchio destro
    st("seated_spinal_twist", "Torsione da seduti", ["pos:seated_twist"], [.schiena], [.glutei], cam: Cam(az: -20, el: 18), rules: [
        Rule("partenza col busto rivolto alle gambe (torsione, gradi)", 0, -4...6) { atan2(-$0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("torsione del busto verso il ginocchio alto alla fine", 1, 40...52) { atan2(-$0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("gomito contro il ginocchio alla fine (cm)", 1, 5...11) { length($0.s.R.el - $0.s.lL.kn) },
        Rule("bacino fermo", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("schiena dritta", nil, -10...6) { $0.spine },
        Rule("piede incrociato oltre la gamba distesa (cm)", nil, 2...16) { $0.s.lR.an.x - $0.s.lL.an.x },
        Rule("ginocchio alto (cm)", nil, 25...50) { $0.s.lL.kn.y },
        Rule("gamba distesa", nil, 170...180) { $0.knee(-1) },
        stSeatRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: -7); p.shrug = -3.5; p.lum = V3(0, 20 * a, 0); p.tho = V3(0, 27 * a, 0); p.neck = V3(0, 20 * a, 0)
        p.legR = stLongLeg(SIMD2(0.04, 1), side: -1, hip: p.root.y)
        p.legL = .ik(V3(-16, Dim.ankleY, 30), pole: V3(0.1, 1, 0.5), toe: V3(-0.15, 0, 1))
        let k = solve(p), kn = k.lL.kn
        // il gomito destro va sul lato esterno del ginocchio alto; la mano sinistra a terra dietro
        let elbow = kn + V3(-7.5, 1, 1), u = normalize(elbow - k.R.sh)
        let fore = normalize(V3(0.35, 0.8, 0.45))
        let rest = kn + V3(-3, 6, 3) - k.R.sh
        p.armR = .fk(slerpDir(normalize(V3(-0.25, -0.75, 0.55)), u, a), slerpDir(normalize(rest), fore, a)); p.gripAxisR = V3(0, 1, 0)
        p.armL = .palm(V3(lerp(22, 8, a), stWristY, lerp(-18, -26, a)), pole: V3(1, 0.1, -0.5), hand: V3(0.3, 0, -1))
        p.gripAxisL = V3(1, 0, 0)
        stClear(&p, .legL); return p
    }
}

private func stSeatFig4() -> Move {
    let seat: Float = 45
    return st("seated_glute_figure_four", "Gluteo da seduti", ["pos:seat_fig4", "fx_seated_glute"], [.glutei], cam: Cam(az: 40, el: 14), rules: [
        Rule("caviglia sul ginocchio opposto (cm)", nil, 7...14) { length($0.s.lL.an - $0.s.lR.kn) },
        Rule("ginocchio incrociato aperto di lato (cm dal centro)", nil, 25...50) { $0.s.lL.kn.x },
        Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("schiena lunga", nil, -8...6) { $0.spine },
        Rule("inclinazione dall'anca alla fine", 1, 28...45) { $0.trunk },
        Rule("bacino sulla seduta (punto più basso sopra il piano, cm)", nil, -1.8...1.5) { stLow($0.b, [G.torso]) - seat }
    ], props: { _, _ in
        var q = Props(); q.box(V3(0, seat - 3, -9), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-23, 5] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.5) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(3, 37, a)); p.root.y = seat + stSeatY; p.neck = V3(-8 * a, 0, 0); stGround(&p, [G.torso], at: seat - 0.3)
        p.legR = .track(V3(-11, Dim.ankleY, 40), toe: V3(-0.1, 0, 1))
        let knee = solve(p).lR.kn
        p.legL = .ik(knee + V3(3, 10, -1), pole: V3(1, 0.1, 0.2), toe: V3(-1, 0.05, 0.1))
        let k = solve(p)
        p.armL = .grip(lerp(k.lL.kn, k.lL.an, 0.25) + V3(0, 7, 0), pole: V3(1, 0.2, -0.6))
        p.armR = .grip(k.lL.an + V3(-1, 7, 0), pole: V3(-1, 0, -0.4))
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .legL); return p
    }
}

private func stSeated() -> [Move] {
    [stForward(one: false), stForward(one: true), stStraddle(), stButterfly(), stNinety(), stSeatedTwist(), stSeatFig4()]
}

private let stSupineY: Float = 11
/// Supino con la testa verso -Z; il bacino è in z = 0.
private func stLie() -> Pose {
    var p = Pose(); p.root = V3(0, stSupineY, 0); p.pitch = -90; p.neck = V3(4, 0, 0)
    stGround(&p, [G.torso])
    return p
}
/// Braccia a terra: `out` = gradi dal fianco (0 lungo il corpo, 90 a croce).
private func stFloorArms(_ p: inout Pose, out: Float) {
    let k = solve(p), d = V3(sin(rad(out)), 0, cos(rad(out)))
    p.arms { s in
        let sh = k.arm(s).sh, r: Float = 53.5, dy = sh.y - stWristY, h = max(0, r * r - dy * dy).squareRoot()
        return .palm(V3(sh.x + s * d.x * h, stWristY, sh.z + d.z * h), pole: V3(s, 1, 0), hand: V3(s * d.x, 0, d.z))
    }
    p.grips { _ in V3(cos(rad(out)), 0, -sin(rad(out))) }
}
/// Torsione: il bacino ruota di `roll`, il torace resta piatto; le spalle restano alla loro altezza.
private func stRolled(_ roll: Float) -> Pose {
    var p = stLie(); let y0 = solve(p).L.sh.y
    p.roll = roll; p.lum = V3(0, roll / 2, 0); p.tho = V3(0, roll / 2, 0)
    stGround(&p, [G.torso])
    for _ in 0..<12 { let k = solve(p); p.pitch += (y0 - (k.L.sh.y + k.R.sh.y) / 2) * 0.8 }
    return p
}
/// Gamba distesa a terra verso +Z.
private func stFlatLeg(_ side: Float, hip: Float) -> Leg {
    let slope = (hip - 7.6) / Dim.th
    return .fk(V3(side * 0.02, -slope, 1), V3(side * 0.02, 0, 1), V3(side * 0.15, 1, 0.25))
}
private func stBentFoot(_ side: Float, z: Float = 46) -> Leg { .ik(V3(side * 11, Dim.ankleY, z), pole: V3(side * 0.05, 1, 0.2), toe: V3(side * 0.08, 0, 1)) }
private let stBackRule = stTouch("bacino e schiena a terra (cm)", [G.torso])
private let stHeadRule = stTouch("testa a terra (cm)", [G.head], nil, -1.8...3)

private func stKneesChest() -> Move {
    st("knees_to_chest", "Ginocchia al petto", ["pos:knees_chest", "fx_hug_knees_to_chest"], [.glutei], [.schiena], cam: Cam(az: 66, el: 22), rules: [
        Rule("ginocchia verso il petto alla fine (cm fra ginocchio e spalle lungo il corpo)", 1, 5...30) { $0.s.lL.kn.z - $0.s.L.sh.z },
        Rule("anca molto flessa", 1, 40...70) { $0.hip() },
        Rule("ginocchia piegate", 1, 35...75) { $0.knee() },
        Rule("mani attorno alle gambe (cm dallo stinco)", 1, 0...14) { length($0.s.L.grip - lerp($0.s.lL.kn, $0.s.lL.an, 0.25)) },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        p.legs { s in .fk(V3(s * 0.05, lerp(0.72, 0.72, a), lerp(0.69, -0.69, a)), V3(0, lerp(-0.75, -0.12, a), lerp(0.66, 1, a)), V3(0, 0.55, 0.83)) }
        let k = solve(p)
        p.arms { s in .grip(lerp(k.arm(s).sh + V3(s * 8, -5, 55), lerp(k.leg(s).kn, k.leg(s).an, 0.25) + V3(s * 4, 8, 0), a), pole: V3(s, 0.2, 0)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stFig4() -> Move {
    st("supine_figure_four", "Glutei da sdraiati, caviglia sul ginocchio (quattro)", ["pos:fig4", "fx_ankle_on_the_knee", "fx_it_band_and_glute_stretch"], [.glutei], cam: Cam(az: 62, el: 26), rules: [
        Rule("caviglia sul ginocchio opposto (cm)", nil, 7...14) { length($0.s.lL.an - $0.s.lR.kn) },
        Rule("ginocchio incrociato aperto di lato (cm)", nil, 22...50) { $0.s.lL.kn.x },
        Rule("coscia tirata verso il petto alla fine (gradi oltre la verticale)", 1, 15...45) { let d = $0.s.lR.kn - $0.s.lR.hip; return atan2(-d.z, d.y) * 180 / .pi },
        Rule("partenza col piede a terra (caviglia, cm)", 0, 7.5...9.5) { $0.s.lR.an.y },
        Rule("mani dietro la coscia alla fine (cm)", 1, 0...13) { length($0.s.R.grip - lerp($0.s.lR.hip, $0.s.lR.kn, 0.55)) },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        let hipR = solve(p).lR.hip
        let start = V3(-11, Dim.ankleY, 42)
        // la gamba d'appoggio parte col piede a terra e poi sale con la coscia oltre la verticale
        let v = start - hipR, d0 = length(v)
        let endAn = hipR + Dim.th * normalize(V3(0, 0.88, -0.47)) + Dim.sh * normalize(V3(0, -0.05, 1))
        let an = hipR + slerpDir(v, endAn - hipR, a) * lerp(d0, length(endAn - hipR), a)
        p.legR = .ik(an, pole: V3(0, 1, lerp(0.1, -0.5, a)), toe: V3(0, lerp(0, 0.6, a), 1))
        let knee = solve(p).lR.kn
        p.legL = .ik(knee + V3(3.5, 9, 3), pole: V3(1, 0.1, -0.1), toe: V3(-1, 0.1, 0.2))
        let k = solve(p), mid = lerp(k.lR.hip, k.lR.kn, 0.55)
        p.armR = .grip(lerp(V3(-24, 5, k.R.sh.z + 56), mid + V3(-6, -4, 6), a), pole: V3(-1, 0.1, 0))
        // la mano sinistra entra nello spazio fra le gambe passando per il centro del triangolo
        let w0 = V3(24, 5, k.L.sh.z + 56), w1 = mid + V3(3, -4, 8), via = (k.lL.hip + k.lL.kn + k.lL.an) / 3, u = 1 - a
        p.armL = .grip(w0 * (u * u) + via * (2 * u * a) + w1 * (a * a), pole: V3(1, 0.5, 0))
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .armL); return p
    }
}

private func stLyingHam(other: Bool) -> Move {
    // other = l'altra gamba piegata col piede a terra
    st(other ? "supine_hamstring_stretch" : "leg_up_hamstring_stretch", other ? "Femorali da sdraiati" : "Femorali con gamba alzata, l'altra distesa",
       other ? ["pos:lying_ham", "fx_lying_hamstring"] : ["fx_leg_up_hamstring_stretch"], [.femorali], [.polpacci], cam: Cam(az: 80, el: 14), rules: [
        Rule("gamba alzata quasi tesa", 1, 160...178) { $0.knee(1) },
        Rule("gamba verso il soffitto alla fine (gradi dalla verticale, + verso la testa)", 1, -8...20) { let d = $0.s.lL.kn - $0.s.lL.hip; return atan2(-d.z, d.y) * 180 / .pi },
        Rule("mani dietro la coscia (cm)", 1, 0...14) { length($0.s.L.grip - lerp($0.s.lL.hip, $0.s.lL.kn, 0.6)) },
        Rule("l'altro ginocchio", nil, other ? 60...120 : 170...180) { $0.knee(-1) },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        p.legR = other ? stBentFoot(-1, z: 44) : stFlatLeg(-1, hip: p.root.y)
        // la gamba parte già alzata a metà, col ginocchio morbido, e si avvicina al busto
        let th = lerp(18, -6, a), sh = lerp(46, -3, a)
        p.legL = .fk(V3(0, cos(rad(th)), sin(rad(th))), V3(0, cos(rad(sh)), sin(rad(sh))), V3(0, lerp(0.7, 0.15, a), lerp(-0.7, -1, a)))
        let k = solve(p), at = lerp(k.lL.hip, k.lL.kn, lerp(0.32, 0.6, a))
        p.arms { s in .grip(at + V3(s * 6, -3, lerp(1, 7, a)), pole: V3(s, lerp(0.9, 0.1, a), -0.2)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stBridge() -> Move {
    st("glute_bridge_stretch", "Ponte leggero", ["pos:bridge", "fx_pelvic_tilt_into_bridge"], [.glutei], [.femorali], cam: Cam(az: 82, el: 10), rules: [
        Rule("bacino sollevato alla fine (cm)", 1, 26...40) { $0.s.lL.hip.y },
        Rule("partenza col bacino a terra (cm)", 0, -1.8...1.5) { stLow($0.b, [G.torso]) },
        Rule("spalle, bacino e ginocchia quasi in linea alla fine (angolo dell'anca)", 1, 160...180) { $0.hip() },
        Rule("schiena senza inarcare", nil, -10...12) { $0.spine },
        Rule("piedi a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("stinco quasi verticale alla fine", 1, 0...20) { $0.shin() },
        stHeadRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var flat = stLie(); flat.lum = V3(5, 0, 0); stGround(&flat, [G.torso])
        let neckZ = solve(flat).L.sh.z, y0 = solve(flat).L.sh.y
        var p = flat
        let th = 25 * a
        p.pitch = -90 - th; p.neck = V3(8, 0, 0); p.lum = V3(lerp(5, 0, a), 0, 0)
        for _ in 0..<8 { let sh = solve(p).L.sh; p.root.y += y0 - sh.y; p.root.z += neckZ - sh.z }
        // il collo si piega quanto serve perché la testa resti appoggiata
        for _ in 0..<12 { p.neck.x += (0.5 - stLow(stBuild(p), [G.head])) * 1.5 }
        p.legs { s in stBentFoot(s, z: 38) }
        stFloorArms(&p, out: 6)
        return p
    }
}

private func stSupineTwist() -> Move {
    st("supine_spinal_twist", "Torsione da sdraiati, un ginocchio di lato", ["pos:supine_twist", "fx_dancers_stretch"], [.schiena], [.glutei], cam: Cam(az: 24, el: 42), rules: [
        Rule("spalle a terra (scarto di altezza fra le due, cm)", nil, 0...3) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("il ginocchio attraversa il corpo (cm oltre la linea mediana)", 1, 20...45) { -$0.s.lL.kn.x },
        Rule("il ginocchio scende verso terra (cm)", 1, 6...24) { $0.s.lL.kn.y },
        Rule("braccia aperte a croce (gradi dal fianco)", nil, 80...100) { $0.armLift() },
        Rule("l'altra gamba distesa", nil, 170...180) { $0.knee(-1) },
        stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stRolled(38 * a)
        p.legR = stFlatLeg(-1, hip: solve(p).lR.hip.y)
        let thigh = slerpDir(V3(0, 0.95, -0.32), V3(-0.93, -0.08, 0.36), a)
        p.legL = .fk(thigh, slerpDir(V3(0, -0.15, 1), V3(-0.1, -0.08, 1), a), V3(0, 0.3, 1))
        stFloorArms(&p, out: 90)
        return p
    }
}

private func stBothKneesTwist() -> Move {
    st("lying_spinal_twist_knees", "Torsione da sdraiati, ginocchia di lato", ["spinal_twist"], [.schiena], cam: Cam(az: 24, el: 42), rules: [
        Rule("spalle a terra (scarto di altezza fra le due, cm)", nil, 0...3) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("ginocchia di lato alla fine (cm oltre la linea mediana)", 1, 22...48) { -$0.s.lL.kn.x },
        Rule("ginocchia piegate", nil, 70...110) { $0.knee() },
        Rule("braccia aperte a croce (gradi dal fianco)", nil, 80...100) { $0.armLift() },
        stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stRolled(52 * a)
        let dir = slerpDir(V3(0, 0.95, 0.1), V3(-0.98, 0.05, 0.1), a * 0.85)
        p.legs { _ in .fk(dir, V3(0, -0.05, 1), V3(0, 0.4, 1)) }
        stFloorArms(&p, out: 90)
        return p
    }
}

// MARK: - proni

/// Prono con la testa verso +Z; il bacino è in z = 0.
private func stSphinx() -> Move {
    func base(_ a: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 11, 0); p.pitch = lerp(89, 83, a)
        p.lum = V3(lerp(-6, -20, a), 0, 0); p.tho = V3(lerp(-6, -18, a), 0, 0); p.neck = V3(lerp(-18, -6, a), 0, 0)
        p.legs { s in .fk(V3(0, -0.03, -1), V3(0, 0.0, -1), V3(0, -0.3, -1)) }
        stGround(&p, [G.tL, G.tR])
        return p
    }
    return st("sphinx_stretch", "Sfinge", ["pos:sphinx"], [.schiena], [.addome], cam: Cam(az: 80, el: 11), rules: [
        stTouch("bacino a terra (cm)", [G.torso]),
        Rule("gomiti a terra sotto le spalle (cm lungo il corpo)", 1, -4...4) { $0.s.L.el.z - $0.s.L.sh.z },
        Rule("gomiti a terra (altezza, cm)", nil, 2.5...6) { $0.s.L.el.y },
        Rule("avambracci a terra (polso, cm)", nil, 1.5...6) { $0.s.L.wr.y },
        Rule("petto sollevato alla fine (spalle, cm)", 1, 28...36) { $0.s.L.sh.y },
        Rule("estensione moderata", 1, -42 ... -22) { $0.spine },
        Rule("gambe distese", nil, 170...180) { $0.knee() },
        stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = base(a)
        let sh = solve(p).L.sh
        // il gomito poggia a terra: a petto basso sta più avanti della spalla, poi le scorre sotto
        let dy = sh.y - 4, dz = max(0, Dim.ua * Dim.ua - dy * dy - 1).squareRoot()
        p.arms { s in .fkOpen(V3(s * 1, -dy, dz), V3(s * -0.04, -0.02, 1), V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stSupine() -> [Move] {
    [stKneesChest(), stFig4(), stLyingHam(other: true), stLyingHam(other: false), stBridge(), stSupineTwist(), stBothKneesTwist(), stSphinx()]
}

private func stWristFloor() -> Move {
    let hz = stQuadHandZ + 4
    return st("wrist_flexor_floor_stretch", "Polsi a quattro zampe, dita verso le ginocchia", ["pos:wrist_floor", "fx_kneeling_forearm_stretch"], [], cam: Cam(az: 84, el: 14), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("dita verso le ginocchia (mano rivolta indietro, gradi)", nil, 0...10) { angle($0.s.L.hand.r.columns.1, V3(0, 0, -1)) },
        Rule("palmo a terra (polso, cm)", nil, 1.5...4) { $0.s.L.wr.y },
        Rule("peso indietro alla fine (cm fra spalle e mani)", 1, -22 ... -10) { $0.s.L.sh.z - $0.s.L.wr.z },
        Rule("schiena neutra", nil, -12...8) { $0.spine },
        stTouch("ginocchia a terra (cm)", [G.sL, G.tL]), stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stKneel(phi: lerp(0, 22, a), pitch: 83)
        p.neck = V3(-6, 0, 0)
        stPalm(&p, x: 18, z: hz, dir: V3(0, 0, -1))
        // braccia tese: il busto si inclina quanto serve perché le spalle restino a distanza di braccio dalle mani
        for _ in 0..<24 {
            let sh = solve(p).L.sh, d = length(sh - V3(18, stWristY, hz))
            p.pitch += (d - 54.1) * 0.9
        }
        return p
    }
}

private func stLatKneel() -> Move {
    let top: Float = 40, hz: Float = 100
    return st("kneeling_lat_stretch", "Dorsali in ginocchio con le mani su una panca", ["pos:lat_kneel"], [.schiena], [.spalle], cam: Cam(az: 80, el: 10), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("mani sulla panca (polso, cm sopra il piano)", nil, 1.5...4) { $0.s.L.wr.y - top },
        Rule("braccia in linea col busto alla fine (gradi dal fianco)", 1, 160...180) { $0.armLift() },
        Rule("petto che scende (spalle sotto le mani, cm)", 1, 0...18) { $0.s.L.wr.y - $0.s.L.sh.y },
        Rule("schiena lunga, inarcata solo un poco", nil, -18...4) { $0.spine },
        stTouch("ginocchia a terra (cm)", [G.sL, G.tL]), stFloorRule()
    ], props: { _, _ in
        var q = Props(); q.stMat(-70, 60)
        q.box(V3(0, top - 3.5, hz + 8), V3(30, 3.5, 13), round: 2)
        for x: Float in [-26, 26] { q.box(V3(x, (top - 7) / 2, hz + 8), V3(2.5, (top - 7) / 2, 10), round: 0.6) }
        return q
    }) { t in
        let a = smooth01(t)
        let w = V3(18, top + 2.9, hz)
        func body(_ phi: Float) -> Pose {
            var p = stKneel(phi: phi, pitch: lerp(84, 110, a))
            p.lum = V3(lerp(0, -6, a), 0, 0); p.tho = V3(lerp(0, -6, a), 0, 0); p.neck = V3(-4, 0, 0)
            p.arms { s in .palm(V3(s * w.x, w.y, w.z), pole: V3(s, -0.6, 0), hand: V3(0, 0, 1)) }
            p.grips { _ in V3(1, 0, 0) }
            return p
        }
        // le ginocchia restano ferme: il bacino ruota indietro quanto serve per tenere le braccia tese
        var lo: Float = -20, hi: Float = 45
        for _ in 0..<18 { let m = (lo + hi) / 2, p = body(m); if length(solve(p).L.sh - w) < 54.1 { lo = m } else { hi = m } }
        return body(lo)
    }
}

private func stPigeon() -> Move {
    st("pigeon_stretch", "Piccione", ["pos:pigeon", "pigeon_stretch"], [.glutei], cam: Cam(az: 42, el: 30), rules: [
        Rule("ginocchio davanti a terra (cm)", nil, 2.5...9) { $0.s.lL.kn.y },
        Rule("caviglia davanti a terra (cm)", nil, 2.5...9) { $0.s.lL.an.y },
        Rule("stinco davanti di traverso (dalla linea delle anche, gradi)", nil, 0...50) { let d = $0.s.lL.an - $0.s.lL.kn; return atan2(abs(d.z), -d.x) * 180 / .pi },
        Rule("gamba dietro distesa", nil, 165...180) { $0.knee(-1) },
        Rule("busto che si abbassa (inclinazione alla fine)", 1, 55...75) { $0.trunk },
        Rule("schiena lunga", nil, -12...10) { $0.spine },
        stFloorRule()
    ], props: { _, _ in var q = Props(); q.stMat(-100, 90, half: 38); return q }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 15, 0); p.pitch = lerp(36, 64, a); p.lum = V3(lerp(-4, 4, a), 0, 0); p.neck = V3(-14, 0, 0)
        let h = solve(p)
        // davanti: coscia in avanti e in fuori, stinco di traverso
        let kn = V3(22, 6.5, 37), an = V3(-13, 8.9, 22)
        p.legL = .fk(kn - h.lL.hip, an - kn, V3(-1, 0, -0.1))
        let slope = (h.lR.hip.y - 7) / Dim.th
        p.legR = .fk(V3(-0.02, -slope, -1), V3(0, -0.02, -1), V3(0, -0.3, -1))
        p.arms { s in
            let start = V3(s * 24, stWristY, 30), end = V3(s * 14, stWristY, 62)
            return .palm(lerp(start, end, a), pole: V3(s * 0.5, lerp(0.1, 0.5, a), -1), hand: V3(0, 0, 1))
        }
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .arms); stMirror(&p, from: 1); return p
    }
}

private func stDeepSquat() -> Move {
    st("deep_squat_hold", "Squat profondo", ["pos:deep_squat", "deep_squat_hold"], [.quadricipiti], [.glutei], cam: Cam(az: 34, el: 10), rules: [
        Rule("accosciata profonda: ginocchia molto piegate alla fine", 1, 30...55) { $0.knee() },
        Rule("anca sotto il ginocchio alla fine (coscia, gradi)", 1, 0...40) { $0.thigh() },
        Rule("talloni a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("ginocchia in linea con le punte", nil, 0...10) { $0.kneeTrack() },
        Rule("schiena non ingobbita", nil, -10...12) { $0.spine },
        Rule("gomiti all'interno delle ginocchia (cm)", 1, 0...14) { $0.s.lL.kn.x - $0.s.L.el.x },
        Rule("mani giunte (distanza, cm)", 1, 3...9) { length($0.s.L.grip - $0.s.R.grip) }
    ], load: 0) { t in
        let a = smooth01(t)
        var p = Pose(); p.plant(half: 24, out: 27)
        p.root = V3(0, lerp(92, 27, a), 0); p.pitch = lerp(0, 34, a); p.lum = V3(lerp(0, 4, a), 0, 0); p.neck = V3(lerp(0, -26, a), 0, 0)
        p.balance(over: 3)
        let k = solve(p), c = k.chest.pt(V3(0, lerp(2, 6, a), lerp(17, 25.5, a)))
        p.arms { s in .grip(c + V3(s * 3, 0, 0), pole: V3(s * lerp(1, 0.0, a), -1, lerp(-0.6, -0.15, a))) }
        p.grips { _ in V3(0, 1, 0) }
        stClear(&p, .arms, arm: 3.95); return p
    }
}

private func stToesSit() -> Move {
    st("toes_tucked_sit", "Piante dei piedi: seduti sui talloni con le dita a terra", ["pos:foot"], [], cam: Cam(az: 82, el: 8), rules: [
        Rule("glutei sui talloni (aria fra tallone e gluteo, cm)", 1, -3...4) { stHeelGap($0.b, $0.s.lL.an) },
        Rule("in partenza bacino sollevato dai talloni (cm)", 0, 8...40) { stHeelGap($0.b, $0.s.lL.an) },
        Rule("busto eretto", nil, 0...10) { $0.trunk },
        Rule("piede verticale sulle dita (gradi dalla verticale)", nil, 0...12) { angle($0.s.lL.foot.r.columns.1, V3(0, -1, 0)) },
        stSpine(), stTouch("ginocchia a terra (cm)", [G.tL]), Rule("punta delle dita a terra (cm)", nil, -1.5...2.5) { stLow($0.b, [G.shoeL]) }
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = Pose()
        let phi = lerp(10, 48, a)
        p.root = V3(0, 5.3 + Dim.th * cos(rad(phi)), -Dim.th * sin(rad(phi))); p.pitch = lerp(6, 3, a)
        let anY: Float = 19.8, dy = anY - 5.3
        p.legs { _ in .fk(V3(0, -cos(rad(phi)), sin(rad(phi))), V3(0, dy, -max(0, Dim.sh * Dim.sh - dy * dy).squareRoot()), V3(0, -1, 0.03)) }
        let k = solve(p)
        p.arms { s in .grip(lerp(k.leg(s).hip, k.leg(s).kn, lerp(0.2, 0.6, a)) + V3(s * 6, lerp(3, 11, a), lerp(12, 3, a)), pole: V3(s, 0, -0.6)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stOther() -> [Move] { [stWristFloor(), stLatKneel(), stPigeon(), stDeepSquat(), stToesSit()] }


// MARK: - altre del catalogo

private func stThoracic(needle: Bool) -> Move {
    let hz = stQuadHandZ
    var rules: [Rule] = [
        Rule("cosce verticali sotto il bacino (gradi)", nil, 0...6) { angle($0.s.lL.hip - $0.s.lL.kn, V3(0, 1, 0)) },
        Rule("anche ferme (bacino senza rotazione)", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("braccio d'appoggio quasi teso", nil, needle ? 60...180 : 160...180) { $0.elbow(1) },
        stTouch("ginocchia a terra (cm)", [G.sL, G.tL]), stFloorRule()
    ]
    rules += needle ? [
        Rule("il braccio passa sotto il petto verso l'altro lato (mano oltre la linea mediana, cm)", 1, 14...50) { $0.s.R.grip.x },
        Rule("la spalla arriva a terra (punto più basso di spalla e braccio, cm)", 1, -1.8...1.5) { stLow($0.b, [G.uR]) },
        Rule("torsione della schiena alta", 1, 25...55) { abs(atan2($0.s.chest.r.columns.0.y, $0.s.chest.r.columns.0.x)) * 180 / .pi }
    ] : [
        Rule("gomito verso il soffitto alla fine (cm sopra la spalla)", 1, 8...30) { $0.s.R.el.y - $0.s.R.sh.y },
        Rule("mano dietro la testa (cm)", nil, 5...17) { length($0.s.R.grip - $0.s.head.pt(V3(0, 16, 0))) },
        Rule("rotazione della schiena alta alla fine", 1, 28...55) { abs(atan2($0.s.chest.r.columns.0.y, $0.s.chest.r.columns.0.x)) * 180 / .pi }
    ]
    return st(needle ? "thread_the_needle" : "quadruped_thoracic_rotation", needle ? "Thread the needle" : "Rotazione toracica a quattro zampe",
              needle ? ["thread_the_needle"] : ["thoracic_rotation"], [.schiena], cam: Cam(az: needle ? 58 : 28, el: needle ? 16 : 16), rules: rules, props: matProps) { t in
        let a = smooth01(t)
        var p = stKneel(phi: 0, pitch: needle ? lerp(83, 137, a) : 83)
        // la torsione avviene attorno all'asse del busto (y locale)
        let tw: Float = needle ? lerp(0, 40, a) : lerp(-12, 42, a)
        let dir: Float = needle ? 1 : -1
        p.lum = V3(0, dir * tw * 0.25, 0); p.tho = V3(0, dir * tw * 0.75, 0); p.neck = V3(-4, dir * tw * 0.5, 0)
        let supportL = V3(needle ? 20 : 18, stWristY, needle ? lerp(hz, hz + 14, a) : hz)
        p.armL = .palm(supportL, pole: V3(1, 0.2, -0.6), hand: V3(0, 0, 1)); p.gripAxisL = V3(1, 0, 0)
        // il braccio d'appoggio resta teso: il busto compensa la torsione
        if !needle { for _ in 0..<24 { let d = length(solve(p).L.sh - supportL); p.pitch += (d - 54.0) * 0.9 } }
        if needle {
            let k = solve(p)
            let start = V3(-18, stWristY, hz), mid = V3(2, stWristY + 4, hz - 4), end = V3(k.R.sh.x + 50, stWristY, k.R.sh.z - 2)
            let w = a < 0.5 ? lerp(start, mid, a * 2) : lerp(mid, end, a * 2 - 1)
            p.armR = .palm(w, pole: V3(-1, 0.6, -0.4), hand: slerpDir(V3(0, 0, 1), V3(1, 0, 0), a)); p.gripAxisR = V3(0, 0, 1)
            // la testa si appoggia a terra senza affondare
            for _ in 0..<30 { let low = stLow(stBuild(p), [G.head]); if low < -0.3 { p.neck.x -= 3 } }
        } else {
            let k = solve(p), h = k.head.pt(V3(-10.8, 14, -4.5))
            // il gomito parte verso il braccio d'appoggio e finisce verso il soffitto
            p.armR = .grip(h, pole: k.chest.dir(slerpDir(V3(-0.45, -0.2, 1), V3(-1, -0.15, -0.25), a))); p.gripAxisR = V3(0, 0, 1)
        }
        return p
    }
}

private func stProneQuad() -> Move {
    st("prone_quad_stretch", "Quadricipiti da proni", ["fx_lying_prone_quadriceps"], [.quadricipiti], cam: Cam(az: 80, el: 14), rules: [
        stTouch("bacino a terra (cm)", [G.torso]),
        Rule("tallone verso il gluteo: ginocchio molto piegato alla fine", 1, 30...55) { $0.knee(1) },
        Rule("la mano tiene la caviglia (cm)", 1, 0...9) { length($0.s.L.grip - $0.s.lL.an) },
        Rule("coscia a terra (gradi dall'orizzontale)", nil, 0...10) { abs($0.thigh(1)) },
        Rule("schiena non inarcata troppo", nil, -18...4) { $0.spine },
        Rule("l'altra gamba distesa", nil, 170...180) { $0.knee(-1) },
        stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 11, 0); p.pitch = 90; p.lum = V3(-5, 0, 0); p.tho = V3(-6, 0, 0); p.neck = V3(-4, 0, 0)
        stGround(&p, [G.torso])
        let slope = (p.root.y - 7.6) / Dim.th
        let bend = lerp(105, 142, a)
        p.legL = .fk(V3(0, -slope, -1), V3(0, sin(rad(bend)), -cos(rad(bend))), V3(0, lerp(0.3, 0.75, a), lerp(-1, 0.65, a)))
        p.legR = .fk(V3(0, -slope, -1), V3(0, 0, -1), V3(0, -0.3, -1))
        let k = solve(p)
        p.armL = .grip(lerp(k.L.sh + V3(8, -6, -48), k.lL.an + V3(5, 1, 0), a), pole: V3(1, 0.3, 0)); p.gripAxisL = V3(1, 0, 0)
        p.armR = .palm(V3(-10, stWristY, k.R.sh.z + 22), pole: V3(-1, 0.1, -0.2), hand: V3(1, 0, 0.3)); p.gripAxisR = V3(0, 0, 1)
        return p
    }
}

private func stElevatedQuad() -> Move {
    let h: Float = 42
    return st("standing_elevated_quad_stretch", "Quadricipiti con piede dietro su rialzo", ["fx_standing_elevated_quad_stretch"], [.quadricipiti], cam: Cam(az: 80, el: 10), rules: [
        Rule("piede posteriore sul rialzo (caviglia, cm sopra il piano)", nil, 3...9) { $0.s.lL.an.y - h },
        Rule("ginocchio posteriore piegato", nil, 60...110) { $0.knee(1) },
        Rule("ginocchio d'appoggio leggermente piegato", nil, 155...176) { $0.knee(-1) },
        Rule("busto dritto", nil, 0...8) { $0.trunk }, stSpine(-12...6),
        Rule("anca posteriore in estensione alla fine (gradi)", 1, 8...28) { let d = $0.s.lL.hip - $0.s.lL.kn; return atan2(d.z, d.y) * 180 / .pi }
    ], feetMove: true, props: { _, _ in var q = Props(); q.step(9.5, -48, w: 26, d: 22, h: h); q.box(V3(-57, 90, 4), V3(2, 90, 18), round: 0.6); return q }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, lerp(92.1, 91.6, a), lerp(-4, 4, a)); p.pitch = lerp(2, -3, a)
        p.legR = .track(V3(-10, Dim.ankleY, 8), toe: V3(-0.08, 0, 1))
        let an = V3(9.5, h + 6, -44)
        p.legL = .ik(an, pole: V3(0, -0.6, 1), toe: V3(0, -0.2, -1))
        p.armL = .fk(dirS(2, out: 8, side: 1), dirS(10, out: 3, side: 1))
        p.armR = .palm(V3(-52.5, 128, 8), pole: V3(0, -1, -0.3), hand: V3(0, 1, 0.1)); p.gripAxisR = V3(0, 0, 1)
        return p
    }
}

private func stAnkleMobility() -> Move {
    let wall: Float = 24
    return st("ankle_mobility_knee_to_wall", "Mobilità della caviglia al muro", ["ankle_mobility"], [.polpacci], cam: Cam(az: 84, el: 8), rules: [
        Rule("tallone a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("ginocchio verso il muro alla fine (cm dalla parete)", 1, 4...8) { wall - $0.s.lL.kn.z },
        Rule("stinco inclinato in avanti alla fine (gradi)", 1, 25...42) { $0.shin(1) },
        Rule("partenza con stinco quasi verticale", 0, 0...16) { $0.shin(1) },
        Rule("ginocchio in linea con la punta", nil, 0...6) { $0.kneeTrack(1) },
        Rule("mani al muro (cm)", nil, 1...4.5) { wall - $0.s.L.wr.z },
        stSpine()
    ], props: { _, _ in var q = Props(); q.stWallZ(wall + 2); return q }) { t in
        let a = smooth01(t)
        var p = Pose()
        p.legL = .track(V3(10, Dim.ankleY, -3), toe: V3(0, 0, 1)); p.legR = .track(V3(-10, Dim.ankleY, -40), toe: V3(0, 0, 1))
        p.root = V3(0, lerp(86, 80, a), lerp(-24, -8, a)); p.pitch = lerp(4, 7, a)
        let sh = solve(p).L.sh
        p.arms { s in .palm(V3(s * 19, sh.y - 4, wall - 2.5), pole: V3(s * 0.4, -1, -0.2), hand: V3(0, 1, 0.05)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stArmCircles() -> Move {
    st("arm_circles", "Circonduzioni delle braccia", ["fx_arm_circles"], [.spalle], cam: Cam(az: 58, el: 8), rules: [
        Rule("braccia tese", nil, 168...180) { $0.elbow() },
        Rule("braccia aperte di lato, cerchio ampio (gradi dal fianco)", nil, 60...125) { $0.armLift() },
        stSpine(), Rule("busto fermo", nil, 0...4) { $0.trunk }, stFeetRule
    ], loop: true) { t in
        var p = stUp(half: 13)
        let w = t * 2 * .pi
        p.arms { s in let d = normalize(V3(s, 0.36 * sin(w), 0.36 * cos(w))); return .fk(d, d) }
        return p
    }
}

private func stHang() -> Move {
    let barY: Float = 225
    return st("one_arm_hang", "Sospensione a una mano", ["fx_one_handed_hang"], [.schiena], [.spalle], cam: Cam(az: 196, el: 4), rules: [
        Rule("braccio disteso", 1, 165...180) { $0.elbow(1) },
        Rule("spalla attiva (spalle non risucchiate alle orecchie, cm mano-spalla)", 1, 50...62) { $0.s.L.grip.y - $0.s.L.sh.y },
        Rule("piedi sollevati da terra alla fine (cm)", 1, 10...40) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        Rule("corpo verticale, senza dondolio", nil, 0...8) { $0.trunk },
        Rule("la mano è alla sbarra (cm)", nil, 0...1) { abs($0.s.L.grip.y - barY) }
    ], feetMove: true, props: { _, _ in var q = Props(); q.highBar(V3(0, barY, 0), half: 58); return q }) { t in
        let a = smooth01(t)
        var p = Pose(); p.roll = 0
        // si parte appesi con le punte vicine a terra, poi il corpo si distende sotto la spalla
        let reach = Dim.ua + Dim.fa + Dim.grip - 0.2
        p.shrug = lerp(1, 2, a)
        p.armR = .fk(dirS(2, out: 9, side: -1), dirS(6, out: 4, side: -1))
        p.armL = .grip(V3(14, barY, 0), pole: V3(1, -0.2, 0.2)); p.gripAxisL = V3(1, 0, 0)
        p.root = V3(0, 110, 0)
        for _ in 0..<14 {
            let sh = solve(p).L.sh, dx: Float = 14 - sh.x
            p.root.y += (barY - (reach * reach - dx * dx - sh.z * sh.z).squareRoot() - sh.y) * 0.9
        }
        p.legs { s in .fk(dirS(lerp(8, 2, a), out: 2, side: s), dirS(lerp(-30, -6, a), out: 1, side: s), V3(0, -0.9, 0.3)) }
        return p
    }
}

private func stToeTouch() -> Move {
    st("standing_toe_touch", "Tocca punta in piedi", ["fx_standing_toe_touches"], [.femorali], [.schiena], cam: Cam(az: 80, el: 8), rules: [
        Rule("gambe quasi estese, non bloccate", nil, 165...178) { $0.knee() },
        Rule("braccia in alto in partenza (gradi dal fianco)", 0, 150...180) { $0.armLift() },
        Rule("mani verso le punte alla fine (cm da terra)", 1, 8...45) { $0.gripC.y },
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("discesa dall'anca (inclinazione)", 1, 85...135) { $0.trunk },
        stFeetRule
    ], load: 0) { t in
        let a = smooth01(t)
        var p = Pose(); p.plant(half: 11, out: 4); p.root = V3(0, 92.2, 0)
        p.pitch = lerp(0, 92, a); p.lum = V3(12 * a, 0, 0); p.tho = V3(14 * a, 0, 0); p.neck = V3(8 * a, 0, 0)
        p.root.y = lerp(93.1, 90.6, a); p.root.z = -20.6 * a
        let deg = lerp(158, 12, a)
        p.arms { s in .fk(dirS(deg, out: 5, side: s), dirS(deg + 9, out: 3, side: s)) }
        return p
    }
}

private func stBehindHead(dynamic: Bool) -> Move {
    st(dynamic ? "elbows_back" : "chest_hands_behind_head", dynamic ? "Gomiti indietro" : "Petto con mani dietro la testa",
       dynamic ? ["fx_elbows_back"] : ["fx_behind_head_chest_stretch"], [.petto], [.spalle], cam: Cam(az: dynamic ? 56 : 36, el: 30), rules: [
        Rule("mani dietro la testa (cm dalla nuca)", nil, 4...15) { length($0.s.L.grip - $0.s.head.pt(V3(0, 13, -8))) },
        Rule("gomiti larghi alla fine (gradi davanti al piano di lato)", 1, -25...5) { $0.armFront() },
        Rule("gomiti avanti in partenza (gradi)", 0, dynamic ? 55...90 : 20...50) { $0.armFront() },
        Rule("testa non spinta avanti", nil, 0...6) { $0.headTilt },
        stSpine(), Rule("busto eretto", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in
        let a = smooth01(t)
        var p = stUp(); p.tho = V3(-6 * a, 0, 0); p.protract = -3 * a
        let k = solve(p), ang = lerp(dynamic ? 62 : 38, -2, a)
        p.arms { s in .grip(k.head.pt(V3(s * 5, 13, -10.5)), pole: k.chest.dir(V3(s * cos(rad(ang)), 0.1, sin(rad(ang))))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func stMore() -> [Move] {
    [stThoracic(needle: false), stThoracic(needle: true), stProneQuad(), stElevatedQuad(), stAnkleMobility(),
     stArmCircles(), stHang(), stToeTouch(), stBehindHead(dynamic: false), stBehindHead(dynamic: true)]
    + [stRollThoracic(), stRollLeg(calf: false), stRollLeg(calf: true), stRollGlute(), stRollQuad(),
       stWristCircles(), stAnkleCircles(), stBearCrawl()]
    + stSecond()
}

// MARK: - rullo

private let stR: Float = 7
private func stRollerProps(_ z: Float, x: Float = 0, half: Float = 17) -> (Skel, Float) -> Props {
    { _, _ in var q = Props(); q.stMat(-110, 110); q.roller(V3(x, stR - 0.3, z), half: half, r: stR); return q }
}
/// Alza o abbassa il bacino finché i gruppi indicati poggiano sul rullo.
private func stOnRoller(_ p: inout Pose, _ c: V3, _ groups: Set<Int32>) {
    for _ in 0..<30 { let d = bodyDist(stBuild(p), c, groups: groups) - stR; p.root.y -= max(-6, min(6, d)) * 0.8 }
}
private func stRollRule(_ name: String, _ c: V3, _ groups: Set<Int32>) -> Rule {
    Rule(name, nil, -1.8...1.8) { bodyDist($0.b, c, groups: groups) - stR }
}

private func stRollThoracic() -> Move {
    let zc: Float = -34, c = V3(0, stR - 0.3, -34)
    return st("thoracic_extension_roller", "Estensione sul rullo, schiena alta", ["foam_roll_thoracic"], [.schiena], cam: Cam(az: 82, el: 12), rules: [
        stRollRule("schiena alta appoggiata sul rullo (cm)", c, [G.torso]),
        Rule("rullo sotto le scapole, mai sulla zona lombare (cm dalla spalla)", nil, 6...20) { zc - $0.s.L.sh.z },
        Rule("bacino a terra (altezza anca, cm)", nil, 8...13) { $0.s.lL.hip.y },
        Rule("estensione della schiena alta alla fine", 1, -34 ... -14) { $0.spine },
        Rule("piedi a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("mani dietro la testa (cm)", nil, 4...16) { length($0.s.L.grip - $0.s.head.pt(V3(0, 13, -8))) },
        Rule("la testa non tocca terra (cm)", nil, 1.5...60) { stLow($0.b, [G.head]) },
        stFloorRule()
    ], props: stRollerProps(zc)) { t in
        let a = smooth01(t)
        var p = stLie()
        p.tho = V3(lerp(2, -26, a), 0, 0); p.lum = V3(2, 0, 0); p.neck = V3(lerp(20, 8, a), 0, 0)
        // il busto si inclina quanto serve perché le scapole poggino sul rullo, col bacino a terra
        var lo: Float = -90, hi: Float = -45
        for _ in 0..<18 { let m = (lo + hi) / 2; p.pitch = m; if bodyDist(stBuild(p), c, groups: [G.torso]) > stR { hi = m } else { lo = m } }
        p.pitch = lo
        p.legs { s in stBentFoot(s, z: 40) }
        let k = solve(p)
        p.arms { s in .grip(k.head.pt(V3(s * 5, 13, -10.5)), pole: k.chest.dir(V3(s, 0.15, 0.35))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func stRollLeg(calf: Bool) -> Move {
    let zc: Float = calf ? 60 : 24
    let c = V3(9.5, stR - 0.3, zc), groups: Set<Int32> = calf ? [G.sL] : [G.tL]
    return st(calf ? "foam_roll_calves" : "foam_roll_hamstrings", calf ? "Rullo sui polpacci" : "Rullo sui femorali",
              [calf ? "fx_calves_smr" : "fx_hamstring_smr"], [calf ? .polpacci : .femorali], cam: Cam(az: 76, el: 14), rules: [
        stRollRule(calf ? "polpaccio appoggiato sul rullo (cm)" : "retro della coscia appoggiato sul rullo (cm)", c, groups),
        Rule("il rullo scorre lungo il muscolo, non sull'articolazione (cm oltre il ginocchio verso il piede)", nil, calf ? 6...34 : -34 ... -8) { zc - $0.s.lL.kn.z },
        Rule("bacino sollevato da terra (cm)", nil, 2...40) { stLow($0.b, [G.torso]) },
        Rule("gamba sul rullo distesa", nil, 165...180) { $0.knee(1) },
        Rule("braccia a sostegno, mani dietro il bacino (cm)", nil, 6...55) { $0.s.lL.hip.z - $0.s.L.wr.z },
        Rule("mani a terra", nil, 1.5...4) { $0.s.L.wr.y },
        stSpine(-12...10), stFloorRule()
    ], feetMove: true, props: stRollerProps(zc, x: 9.5, half: 12)) { t in
        let a = smooth01(t)
        var p = Pose(); p.pitch = calf ? -56 : -52; p.neck = V3(12, 0, 0)
        // il corpo scorre avanti e indietro, le mani restano ferme
        let z0 = calf ? lerp(8, -2, a) : lerp(-2, 9, a)
        p.root = V3(0, calf ? 27 : 24, z0)
        let dir = calf ? V3(0.02, -0.16, 1) : V3(0.02, -0.14, 1)
        p.legL = .fk(dir, dir, V3(0, 1, 0.2))
        for _ in 0..<30 { let d = bodyDist(stBuild(p), c, groups: groups) - stR; p.root.y -= max(-6, min(6, d)) * 0.8 }
        p.legR = .ik(V3(-14, Dim.ankleY, z0 + 46), pole: V3(0, 1, 0.2), toe: V3(0, 0, 1))
        p.arms { s in .palm(V3(s * 22, stWristY, calf ? -45 : -40), pole: V3(s * 0.2, 0, -1), hand: V3(s * 0.4, 0, -1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stRollGlute() -> Move {
    let zc: Float = -2, c = V3(8, stR - 0.3, -2)
    return st("foam_roll_glutes", "Rullo sul gluteo", ["fx_piriformis_smr"], [.glutei], cam: Cam(az: 58, el: 18), rules: [
        stRollRule("gluteo appoggiato sul rullo (cm)", c, [G.torso, G.tL]),
        Rule("caviglia incrociata sul ginocchio opposto (cm)", nil, 7...16) { length($0.s.lL.an - $0.s.lR.kn) },
        Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("mani a terra dietro il corpo (cm)", nil, 8...45) { $0.s.lL.hip.z - $0.s.L.wr.z },
        stSpine(-12...10), stFloorRule()
    ], feetMove: true, props: stRollerProps(zc, x: 4)) { t in
        let a = smooth01(t)
        var p = Pose(); p.pitch = -52; p.neck = V3(12, 0, 0); p.root = V3(0, 24, lerp(-4, 3, a))
        stOnRoller(&p, c, [G.torso, G.tL])
        p.legR = .ik(V3(-11, Dim.ankleY, 40), pole: V3(0, 1, 0.1), toe: V3(0, 0, 1))
        let knee = solve(p).lR.kn
        p.legL = .ik(knee + V3(3.5, 9.5, 2), pole: V3(1, 0.2, 0), toe: V3(-1, 0.1, 0.1))
        p.arms { s in .palm(V3(s * 23, stWristY, -42), pole: V3(s * 0.2, 0, -1), hand: V3(s * 0.4, 0, -1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stRollQuad() -> Move {
    let zc: Float = -24, c = V3(9.5, stR - 0.3, -24)
    return st("foam_roll_quads", "Rullo sui quadricipiti", ["fx_quadriceps_smr"], [.quadricipiti], [.addome], cam: Cam(az: 80, el: 14), rules: [
        stRollRule("coscia appoggiata sul rullo (cm)", c, [G.tL]),
        Rule("rullo sopra il ginocchio, mai sulla rotula (cm dal ginocchio)", nil, 8...36) { zc - $0.s.lL.kn.z },
        Rule("gambe distese", nil, 168...180) { $0.knee() },
        Rule("gomiti a terra (altezza, cm)", nil, 2.5...6.5) { $0.s.L.el.y },
        Rule("zona lombare non inarcata", nil, -10...10) { $0.spine },
        stFloorRule()
    ], feetMove: true, props: stRollerProps(zc, half: 19)) { t in
        let a = smooth01(t)
        var p = Pose(); p.pitch = 87; p.neck = V3(-14, 0, 0); p.root = V3(0, 22, lerp(-4, 7, a))
        p.legs { s in .fk(V3(s * 0.02, -0.02, -1), V3(s * 0.02, 0.04, -1), V3(0, -0.5, -1)) }
        stOnRoller(&p, c, [G.tL, G.tR])
        // il busto si inclina finché i gomiti, sotto le spalle, toccano terra
        for _ in 0..<24 { let sh = solve(p).L.sh; p.pitch += (sh.y - 4 - Dim.ua * 0.97) * 0.5 }
        stOnRoller(&p, c, [G.tL, G.tR])
        let sh = solve(p).L.sh, dy = sh.y - 4, dz = max(0, Dim.ua * Dim.ua - dy * dy - 1).squareRoot()
        p.arms { s in .fkOpen(V3(s * 1, -dy, dz), V3(s * -0.04, -0.02, 1), V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

// MARK: - mobilità in movimento

private func stWristCircles() -> Move {
    st("wrist_circles", "Cerchi con i polsi", ["fx_wrist_circles"], [], cam: Cam(az: 40, el: 16), rules: [
        Rule("gomiti fermi ai fianchi (cm dal busto in avanti)", nil, -6...10) { $0.s.L.el.z - $0.s.L.sh.z },
        Rule("gomiti piegati circa ad angolo retto", nil, 75...115) { $0.elbow() },
        stSpine(), Rule("busto fermo", nil, 0...4) { $0.trunk }, stFeetRule
    ], loop: true) { t in
        var p = stUp()
        let w = t * 4 * .pi
        let sh = solve(p).L.sh
        p.arms { s in
            let wr = V3(s * 18, sh.y - 29, 26)
            return .palm(wr, pole: V3(s * 0.3, -0.6, -1), hand: normalize(V3(s * 0.75 * cos(w), 0.75 * sin(w), 1)))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stAnkleCircles() -> Move {
    st("ankle_circles", "Cerchi con le caviglie", ["fx_ankle_circles"], [.polpacci], cam: Cam(az: 66, el: 10), rules: [
        Rule("piede sollevato da terra (caviglia, cm)", nil, 14...40) { $0.s.lL.an.y },
        Rule("gamba ferma (caviglia che si sposta, cm)", nil, 0...1) { length($0.s.lL.an - V3(10, 24, 14)) },
        Rule("mano al muro (cm)", nil, 0...1.5) { abs($0.s.R.wr.x + 52.5) },
        stSpine(), Rule("busto dritto", nil, 0...5) { $0.trunk }
    ], feetMove: true, loop: true, props: { _, _ in var q = Props(); q.box(V3(-57, 90, 4), V3(2, 90, 18), round: 0.6); return q }) { t in
        var p = Pose(); p.root = V3(-3, 92.2, 0)
        let w = t * 2 * .pi
        p.legR = .track(V3(-10, Dim.ankleY, 0), toe: V3(-0.08, 0, 1))
        p.legL = .ik(V3(10, 24, 14), pole: V3(0, 0.3, 1), toe: normalize(V3(0.6 * cos(w), -0.15 + 0.55 * sin(w), 1)))
        p.armL = .fk(dirS(2, out: 8, side: 1), dirS(10, out: 3, side: 1))
        p.armR = .palm(V3(-52.5, 122, 8), pole: V3(0, -1, -0.3), hand: V3(0, 1, 0.1)); p.gripAxisR = V3(0, 0, 1)
        return p
    }
}

private func stBearCrawl() -> Move {
    st("bear_crawl", "Bear crawl", ["bear_crawl"], [.addome, .spalle], [.quadricipiti], cam: Cam(az: 72, el: 14), rules: [
        Rule("ginocchia staccate di pochi centimetri da terra", nil, 7...17) { min($0.s.lL.kn.y, $0.s.lR.kn.y) },
        Rule("busto quasi parallelo al pavimento", nil, 75...100) { $0.trunk },
        Rule("schiena piatta", nil, -8...8) { $0.spine },
        Rule("bacino fermo, non alto (cm)", nil, 46...56) { $0.s.lL.hip.y },
        Rule("braccia a sostegno", nil, 150...180) { $0.elbow() },
        stFloorRule()
    ], feetMove: true, loop: true, props: matProps) { t in
        var p = Pose(); p.root = V3(0, 53.5, 0); p.pitch = 87; p.neck = V3(-14, 0, 0)
        // coppie diagonali: mentre una avanza sollevata, l'altra resta a terra e scorre indietro
        func gait(_ off: Float) -> (Float, Float) {
            let u = (t + off).truncatingRemainder(dividingBy: 1)
            return u < 0.5 ? (lerp(3, -3, u * 2), 0) : (lerp(-3, 3, smooth01((u - 0.5) * 2)), 1.8 * sin(.pi * (u - 0.5) * 2))
        }
        let a = gait(0), b = gait(0.5)
        p.legL = .ik(V3(11, 19 + b.1 * 2.6, -38 + b.0 * 2), pole: V3(0.1, -0.6, 1), toe: V3(0, -0.85, 0.5))
        p.legR = .ik(V3(-11, 19 + a.1 * 2.6, -38 + a.0 * 2), pole: V3(-0.1, -0.6, 1), toe: V3(0, -0.85, 0.5))
        let hz = solve(p).L.sh.z
        p.armL = .palm(V3(18, stWristY + a.1, hz + a.0), pole: V3(1, 0.2, -0.6), hand: V3(0, 0, 1)); p.gripAxisL = V3(1, 0, 0)
        p.armR = .palm(V3(-18, stWristY + b.1, hz + b.0), pole: V3(-1, 0.2, -0.6), hand: V3(0, 0, 1)); p.gripAxisR = V3(1, 0, 0)
        for _ in 0..<20 { let sh = solve(p).L.sh, d = length(sh - V3(18, stWristY, hz)); p.pitch += max(-3, min(3, (d - 54.55) * 0.6)) }
        return p
    }
}

// MARK: - secondo giro

private func stOneKnee() -> Move {
    st("one_knee_to_chest", "Un ginocchio al petto", ["fx_one_knee_to_chest"], [.glutei], [.schiena], cam: Cam(az: 74, el: 18), rules: [
        Rule("ginocchio verso il petto alla fine (cm fra ginocchio e spalle lungo il corpo)", 1, 5...30) { $0.s.lL.kn.z - $0.s.L.sh.z },
        Rule("l'altra gamba distesa a terra", nil, 170...180) { $0.knee(-1) },
        Rule("mani sullo stinco (cm)", 1, 0...14) { length($0.s.L.grip - lerp($0.s.lL.kn, $0.s.lL.an, 0.25)) },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        p.legR = stFlatLeg(-1, hip: p.root.y)
        // parte col ginocchio già piegato a metà, poi lo abbraccia e lo porta verso il petto
        let th = slerpDir(V3(0, 0.75, 0.66), V3(0, 0.72, -0.69), a)
        p.legL = .fk(th, slerpDir(V3(0, -0.7, 0.7), V3(0, -0.12, 1), a), V3(0, 0.55, 0.83))
        let k = solve(p)
        p.arms { s in .grip(lerp(k.arm(s).sh + V3(s * 8, -5, 55), lerp(k.lL.kn, k.lL.an, 0.25) + V3(s * 6, 8, 0), a), pole: V3(s, 0.1, 0)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stKneeAcross(glute: Bool) -> Move {
    // ginocchio sul lato opposto con la mano opposta (spalle a terra) / gluteo: ginocchio verso la spalla opposta
    st(glute ? "lying_glute_stretch" : "knee_across_body", glute ? "Gluteo da sdraiati, ginocchio verso la spalla opposta" : "Ginocchio sul lato opposto",
       [glute ? "fx_lying_glute" : "fx_knee_across_the_body"], [.glutei], cam: Cam(az: glute ? 30 : 24, el: 42), rules: (glute ? [
        Rule("ginocchio verso la spalla opposta (cm oltre la linea mediana)", 1, 6...24) { -$0.s.lL.kn.x },
        Rule("ginocchio verso il petto (cm dalle spalle lungo il corpo)", 1, 5...30) { $0.s.lL.kn.z - $0.s.L.sh.z },
        Rule("mani sulla gamba (cm)", 1, 0...14) { length($0.s.R.grip - $0.s.lL.kn) },
        Rule("l'altro piede a terra", nil, 7.5...9) { $0.s.lR.an.y }
    ] : [
        Rule("il ginocchio attraversa il corpo (cm oltre la linea mediana)", 1, 18...45) { -$0.s.lL.kn.x },
        Rule("la mano opposta guida il ginocchio (cm)", 1, 0...12) { length($0.s.R.grip - $0.s.lL.kn) },
        Rule("l'altro braccio aperto (gradi dal fianco)", nil, 80...100) { $0.armLift(1) }
    ]) + [stTouch("testa a terra (cm)", [G.head], nil, -1.8...3), stFloorRule()], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = glute ? stLie() : stRolled(26 * a)
        if glute {
            p.legR = stBentFoot(-1, z: 44)
            p.legL = .fk(slerpDir(V3(0, 0.78, 0.62), V3(-0.42, 0.66, -0.62), a), slerpDir(V3(0, -0.7, 0.7), V3(0.3, -0.1, 0.95), a), V3(0, 0.55, 0.83))
        } else {
            p.legR = stBentFoot(-1, z: 44)
            p.legL = .fk(slerpDir(V3(0, 0.85, -0.45), V3(-0.8, 0.45, -0.4), a), slerpDir(V3(0, -0.4, 0.92), V3(-0.1, -0.35, 0.93), a), V3(0, 0.5, 0.86))
        }
        let k = solve(p)
        if glute {
            p.arms { s in .grip(lerp(k.arm(s).sh + V3(s * 8, -5, 55), k.lL.kn + V3(s * 6, 7, 2), a), pole: V3(s, 0.1, 0)) }
            p.grips { _ in V3(1, 0, 0) }
        } else {
            stFloorArms(&p, out: 90)
            p.armR = .grip(k.lL.kn + V3(-3, 7, 0), pole: V3(-0.3, 1, -0.2)); p.gripAxisR = V3(0, 0, 1)
        }
        stClear(&p, glute ? [] : .legL); return p
    }
}

private func stWorlds() -> Move {
    st("worlds_greatest_stretch", "World's greatest stretch", ["fx_worlds_greatest_stretch"], [.glutei, .schiena], cam: Cam(az: 66, el: 12), rules: [
        Rule("affondo lungo: ginocchio davanti piegato", nil, 60...110) { $0.knee(1) },
        Rule("gamba dietro distesa", nil, 155...180) { $0.knee(-1) },
        Rule("mano d'appoggio a terra (polso, cm)", nil, 1.5...4) { $0.s.R.wr.y },
        Rule("braccio che sale verso il soffitto alla fine (mano sopra la spalla, cm)", 1, 38...56) { $0.s.L.wr.y - $0.s.L.sh.y },
        Rule("in partenza la mano è a terra accanto al piede (polso, cm)", 0, 1.5...4) { $0.s.L.wr.y },
        Rule("piede davanti a terra", nil, 7.5...9) { $0.s.lL.an.y },
        stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(-2, 42, 0); p.pitch = 70; p.neck = V3(-12, 22 * a, 0)
        p.lum = V3(0, 14 * a, 0); p.tho = V3(0, 34 * a, 0)
        p.legL = .ik(V3(21, Dim.ankleY, 40), pole: V3(0.6, 0.4, 1), toe: V3(0.15, 0, 1))
        p.legR = .ik(V3(-12, 19.5, -81.5), pole: V3(0, -1, 0), toe: V3(0, -0.85, 0.5))
        let support = V3(-11, stWristY, 46)
        for _ in 0..<30 { let d = length(solve(p).R.sh - support); p.pitch += max(-4, min(4, (d - 53.6) * 0.8)) }
        p.armR = .palm(support, pole: V3(-1, 0.2, -0.5), hand: V3(0, 0, 1)); p.gripAxisR = V3(1, 0, 0)
        let k = solve(p), sh = k.L.sh
        let down = V3(6, stWristY, 42) - sh
        let mid = 52 * normalize(V3(1, -0.1, 0.2)), up = 54 * normalize(V3(0.2, 1, -0.05))
        let w = a < 0.5 ? sh + slerpDir(down, mid, a * 2) * min(53.5, lerp(length(down), 52, a * 2)) : sh + slerpDir(mid, up, a * 2 - 1) * lerp(52, 54, a * 2 - 1)
        p.armL = .palm(w, pole: V3(1, 0, -1), hand: slerpDir(V3(0, 0, 1), up, a)); p.gripAxisL = V3(1, 0, 0)
        stClear(&p, .armL); return p
    }
}

private func stInchworm() -> Move {
    let anZ: Float = -60, z0: Float = -32, z1: Float = 62
    return st("inchworm", "Inchworm", ["fx_inchworm"], [.addome], [.femorali], cam: Cam(az: 82, el: 8), rules: [
        Rule("gambe quasi tese", nil, 155...180) { $0.knee() },
        Rule("braccia quasi tese alla fine", 1, 155...180) { $0.elbow() },
        Rule("plank alla fine: mani sotto le spalle (cm)", 1, -10...10) { $0.s.L.sh.z - $0.s.L.wr.z },
        Rule("plank alla fine: corpo in linea (angolo dell'anca)", 1, 160...180) { $0.hip() },
        Rule("in partenza mani a terra vicino ai piedi (cm)", 0, 15...45) { $0.s.L.wr.z - $0.s.lL.an.z },
        stFloorRule()
    ], feetMove: true) { t in
        // le mani avanzano alternate (quattro passi a testa), i piedi restano dove sono
        let n: Float = 16
        func hand(_ first: Bool) -> (Float, Float) {
            let k = t * n - (first ? 0 : 1)
            let done = max(0, min(8, floor((k + 1) / 2))), frac = k - 2 * done
            let moving = frac > 0 && frac < 1 && done < 8
            return (z0 + (z1 - z0) * min(8, done + (moving ? frac : 0)) / 8, moving ? 3 * sin(.pi * frac) : 0)
        }
        let l = hand(true), r = hand(false), mz = (l.0 + r.0) / 2
        let u = max(0, min(1, (mz - z0) / (z1 - z0)))
        var p = Pose()
        let an = V3(10, lerp(8.4, 19.2, u) + 2.4 * sin(.pi * u), anZ), ang = lerp(-6, 75, u)
        p.root = V3(0, an.y + 84.4 * cos(rad(ang)), an.z + 84.4 * sin(rad(ang)))
        p.neck = V3(lerp(6, -14, u), 0, 0)
        let toe = slerpDir(V3(0, 0, 1), V3(0, -0.85, 0.5), u)
        p.legs { s in .ik(V3(s * an.x, an.y, an.z), pole: V3(0, -0.2, 1), toe: toe) }
        let target = V3(18, stWristY, mz)
        var lo: Float = 40, hi: Float = 165
        for _ in 0..<18 { p.pitch = (lo + hi) / 2; let sh = solve(p).L.sh; if length(sh - target) > 52.7 + smooth01((u - 0.85) / 0.15) && sh.y > stWristY + 10 { lo = p.pitch } else { hi = p.pitch } }
        p.armL = .palm(V3(18, stWristY + l.1, l.0), pole: V3(1, 0, -1), hand: V3(0, 0, 1)); p.gripAxisL = V3(1, 0, 0)
        p.armR = .palm(V3(-18, stWristY + r.1, r.0), pole: V3(-1, 0, -1), hand: V3(0, 0, 1)); p.gripAxisR = V3(1, 0, 0)
        return p
    }
}

private func stScorpion() -> Move {
    st("scorpion_stretch", "Scorpione", ["scorpion_stretch"], [.glutei], [.schiena], cam: Cam(az: 58, el: 34), rules: [
        Rule("spalle a terra (scarto di altezza fra le due, cm)", nil, 0...4) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("il piede passa sopra il corpo verso l'altro lato (cm oltre la linea mediana)", 1, 15...60) { -$0.s.lL.an.x },
        Rule("ginocchio piegato", 1, 60...120) { $0.knee() },
        Rule("braccia a croce (gradi dal fianco)", nil, 80...100) { $0.armLift() },
        stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 11, 0); p.pitch = 90; p.neck = V3(-6, 0, 0)
        stGround(&p, [G.torso])
        let y0 = solve(p).L.sh.y
        p.roll = 40 * a; p.lum = V3(0, -20 * a, 0); p.tho = V3(0, -20 * a, 0)
        stGround(&p, [G.torso])
        for _ in 0..<12 { let k = solve(p); p.pitch -= (y0 - (k.L.sh.y + k.R.sh.y) / 2) * 0.8 }
        let slope = (solve(p).lR.hip.y - 8) / Dim.th
        p.legR = .fk(V3(-0.03, -slope, -1), V3(0, 0.01, -1), V3(0, -0.3, -1))
        p.legL = .fk(slerpDir(V3(0.02, 0, -1), V3(-0.55, 0.42, -0.72), a), slerpDir(V3(0, 0.25, -1), V3(-0.8, 0.1, 0.55), a), V3(0, -0.3, -1))
        stGround(&p, [G.torso, G.tR, G.sR])
        let k = solve(p)
        p.arms { s in
            let sh = k.arm(s).sh, dy = sh.y - stWristY, h = max(0, 53.4 * 53.4 - dy * dy).squareRoot()
            return .palm(V3(sh.x + s * h, stWristY, sh.z), pole: V3(0, 1, -1), hand: V3(s, 0, 0))
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stAdductorElbows() -> Move {
    st("adductor_groin_stretch", "Adduttori da seduti, gomiti sulle cosce", ["fx_adductor_groin"], [], cam: Cam(az: 28, el: 22), rules: [
        Rule("piante dei piedi unite (distanza caviglie, cm)", nil, 6...14) { length($0.s.lL.an - $0.s.lR.an) },
        Rule("ginocchia che scendono alla fine (altezza, cm)", 1, 4...18) { $0.s.lL.kn.y },
        Rule("gomiti sulle cosce (cm fra gomito e coscia)", 1, -2...2.5) { $0.gap($0.s.L.el, 3.8, [G.tL]) },
        Rule("schiena dritta", nil, -8...8) { $0.spine },
        stSeatRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(24, 36, a)); stGround(&p, [G.torso])
        p.legs { s in .ik(V3(s * 4.5, 7, 31), pole: V3(s, lerp(0.45, 0.04, a), 0.1), toe: V3(-s * 0.05, 0.06, 1)) }
        let target = { () -> V3 in let k = solve(p); return lerp(k.lL.hip, k.lL.kn, 0.66) + V3(0, 10, 0) }
        // il busto si inclina finché il gomito arriva sulla coscia
        for _ in 0..<30 { let d = length(solve(p).L.sh - target()); p.pitch = max(10, min(48, p.pitch + max(-3, min(3, (d - Dim.ua) * 0.8)))) }
        let k = solve(p), mid = (k.lL.an + k.lR.an) / 2
        p.arms { s in
            let sh = k.arm(s).sh, leg = k.leg(s)
            let el = lerp(leg.hip, leg.kn, 0.66) + V3(0, 10, 0), u = normalize(el - sh)
            let hand = mid + V3(s * 4, 7, -2)
            return .fk(u, normalize(hand - (sh + u * Dim.ua)))
        }
        p.grips { _ in V3(0, 0, 1) }
        stClear(&p, .legs, leg: 2.2); return p
    }
}

private func stSecond() -> [Move] {
    [stWorlds(), stInchworm(), stOneKnee(), stScorpion(), stAdductorElbows(),
     stKneeAcross(glute: false), stKneeAcross(glute: true),
     stRunner(), stSuperman(), stScissor(), stOverheadLat(), stChairHam()]
}

private func stRunner() -> Move {
    st("runners_stretch", "Allungamento del corridore", ["fx_runners_stretch"], [.femorali], [.glutei], cam: Cam(az: 74, el: 10), rules: [
        Rule("ginocchio davanti sopra la caviglia (cm)", 1, -8...9) { $0.s.lL.kn.z - $0.s.lL.an.z },
        Rule("gamba dietro distesa alla fine", 1, 158...180) { $0.knee(-1) },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { $0.s.R.wr.y },
        Rule("bacino che scende avanti (cm di altezza dell'anca)", 1, 34...48) { $0.s.lL.hip.y },
        Rule("piede davanti a terra", nil, 7.5...9) { $0.s.lL.an.y },
        stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, lerp(58, 46, a), lerp(-8, -2, a)); p.pitch = 70; p.neck = V3(-14, 0, 0)
        p.legL = .ik(V3(19, Dim.ankleY, 40), pole: V3(0.6, 0.4, 1), toe: V3(0.15, 0, 1))
        p.legR = .ik(V3(-12, 19.5, -81.5), pole: V3(0, -1, 0), toe: V3(0, -0.85, 0.5))
        for _ in 0..<30 { let d = length(solve(p).R.sh - V3(-11, stWristY, 44)); p.pitch += max(-4, min(4, (d - 53.4) * 0.8)) }
        p.arms { s in .palm(V3(s > 0 ? 7 : -11, stWristY, 44), pole: V3(s, 0.2, -0.5), hand: V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stSuperman() -> Move {
    st("superman_stretch", "Superman", ["fx_superman"], [.schiena], [.glutei], cam: Cam(az: 82, el: 10), rules: [
        Rule("braccia avanti, tese", nil, 155...180) { $0.elbow() },
        Rule("mani sollevate da terra alla fine (polso, cm)", 1, 12...30) { $0.s.L.wr.y },
        Rule("piedi sollevati alla fine (caviglia, cm)", 1, 14...32) { $0.s.lL.an.y },
        Rule("gambe tese", nil, 165...180) { $0.knee() },
        Rule("estensione moderata della schiena", 1, -30 ... -8) { $0.spine },
        Rule("bacino a terra (punto più basso, cm)", nil, -1.8...1.8) { stLow($0.b, [G.torso]) },
        stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 11, 0); p.pitch = 90; p.lum = V3(-12 * a, 0, 0); p.tho = V3(-12 * a, 0, 0); p.neck = V3(-6, 0, 0)
        stGround(&p, [G.torso])
        let slope = (p.root.y - 7.6) / Dim.th
        let leg = normalize(V3(0, lerp(-slope, 0.14, a), -1))
        p.legs { _ in .fk(leg, leg, V3(0, -0.3, -1)) }
        let sh = solve(p).L.sh
        let y = lerp(-(sh.y - 4) / 54, 0.07, a)
        let arm = normalize(V3(0.06, y, 1))
        p.arms { s in .fkOpen(V3(s * arm.x, arm.y, arm.z), V3(s * arm.x, arm.y + 0.04, arm.z), V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stScissor() -> Move {
    st("scissor_kick", "Forbici", ["fx_scissor_kick"], [.addome], cam: Cam(az: 78, el: 16), rules: [
        Rule("gambe tese", nil, 168...180) { $0.knee() },
        Rule("gambe sollevate di poco da terra (caviglie, cm)", nil, 14...55) { min($0.s.lL.an.y, $0.s.lR.an.y) },
        Rule("mani sotto i glutei (cm dal bacino)", nil, 0...20) { length($0.s.L.grip - $0.s.lL.hip) },
        Rule("zona lombare a terra", nil, -4...14) { $0.spine },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, loop: true, props: matProps) { t in
        var p = stLie()
        let w = t * 2 * .pi
        // le gambe si incrociano: una passa sopra mentre l'altra passa sotto
        p.legs { s in
            let up = rad(19 + s * 7 * sin(w)), x = -s * 0.14 * (0.5 + 0.5 * cos(w))
            let d = V3(x, sin(up), cos(up))
            return .fk(d, d, V3(0, 1, -0.2))
        }
        let k = solve(p)
        p.arms { s in .palm(V3(s * 20, stWristY, k.arm(s).sh.z + 51), pole: V3(s, 0.2, 0), hand: V3(-s * 0.15, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .legs); return p
    }
}

private func stOverheadLat() -> Move {
    st("overhead_lat_stretch", "Dorsali con braccio sopra la testa", ["fx_overhead_lat"], [.schiena], cam: Cam(az: 8, el: 8), rules: [
        Rule("inclinazione laterale alla fine (gradi)", 1, 12...30) { angle(V3($0.trunkDir.x, $0.trunkDir.y, 0), V3(0, 1, 0)) },
        Rule("busto non in avanti", nil, -8...8) { asin($0.trunkDir.z) * 180 / .pi },
        Rule("braccio allungato sopra la testa (gradi dal fianco)", nil, 150...180) { $0.armLift(-1) },
        Rule("l'altra mano sul polso (cm)", 1, 0...9) { length($0.s.L.grip - $0.s.R.wr) },
        Rule("bacino fermo", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        p.lum = V3(0, 0, -11 * a); p.tho = V3(0, 0, -12 * a)
        let k = solve(p)
        let u = k.chest.dir(normalize(V3(0.14, 0.98, 0))), f = k.chest.dir(normalize(V3(0.34, 0.94, -0.02)))
        p.armR = .fk(u, f)
        let j = solve(p)
        p.armL = .grip(j.R.wr, pole: j.chest.dir(V3(1, 0.2, 0.7))); p.gripAxisL = V3(0, 0, 1)
        return p
    }
}

private func stChairHam() -> Move {
    let seat: Float = 45
    return st("chair_hamstring_stretch", "Femorali sulla sedia, gamba distesa", ["fx_chair_leg_extended_stretch"], [.femorali], cam: Cam(az: 82, el: 8), rules: [
        Rule("gamba distesa, tallone a terra", nil, 165...180) { $0.knee(1) },
        Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("busto inclinato dall'anca alla fine", 1, 30...45) { $0.trunk },
        Rule("schiena lunga", nil, -8...8) { $0.spine },
        Rule("mani sulla coscia (cm)", nil, 4...16) { length($0.s.L.grip - lerp($0.s.lL.hip, $0.s.lL.kn, 0.6)) },
        stFloorRule()
    ], feetMove: true, props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -6), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-20, 8] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.6) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, seat + 10, 0); p.pitch = lerp(4, 38, a); p.neck = V3(lerp(0, -12, a), 0, 0)
        let hip = solve(p).lL.hip
        let dy = hip.y - 10.2, len: Float = Dim.th + Dim.sh - 0.6
        p.legL = .ik(V3(10, 10.2, hip.z + max(0, len * len - dy * dy).squareRoot()), pole: V3(0, 1, 0.3), toe: V3(0, 0.8, 0.6))
        p.legR = .ik(V3(-12, Dim.ankleY, 40), pole: V3(-0.1, 0.5, 1), toe: V3(-0.1, 0, 1))
        let k = solve(p)
        p.arms { s in .grip(lerp(k.lL.hip, k.lL.kn, 0.6) + V3(s * 6, 9, -1), pole: V3(s, 0, -0.5)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

// MARK: - terzo giro

private func stArmBack() -> Move {
    // la mano resta ferma nello spazio: gira il busto dall'altra parte, non il braccio
    func turn(_ a: Float) -> Pose { var p = stUp(); p.lum = V3(0, -12 * a, 0); p.tho = V3(0, -16 * a, 0); return p }
    let sh = solve(turn(1)).L.sh
    let w = sh + normalize(V3(0.14, -0.73, -0.67)) * 54.2
    return st("shoulder_arm_back", "Spalle a braccio teso", ["pos:arm_back"], [.spalle], [.petto], cam: Cam(az: 98, el: 8), rules: [
        Rule("braccio teso alla fine", 1, 162...180) { $0.elbow(1) },
        Rule("braccio dietro il corpo (gradi dalla verticale)", nil, 30...55) { let d = $0.s.L.wr - $0.s.L.sh; return atan2(-d.z, -d.y) * 180 / .pi },
        Rule("mano ferma mentre gira il busto (cm dal punto)", nil, 0...0.5) { length($0.s.L.wr - w) },
        Rule("palmo verso il basso (normale del palmo, componente verticale)", 1, -1 ... -0.5) { $0.s.L.hand.r.columns.2.y },
        Rule("busto ruotato dalla parte opposta alla fine", 1, 20...35) { atan2($0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("bacino fermo", nil, 0...2) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("spalle pari (differenza, cm)", nil, -2...2) { $0.s.L.sh.y - $0.s.R.sh.y },
        Rule("busto eretto", nil, 0...6) { $0.trunk }, stSpine(), stFeetRule
    ]) { t in
        var p = turn(smooth01(t))
        p.armL = .palm(w, pole: V3(0.2, 0.3, -1), hand: normalize(V3(0.05, -0.55, -0.84))); p.gripAxisL = V3(-1, 0, 0)
        p.armR = stSide(-1)
        return p
    }
}

private func stLookUp() -> Move {
    var m = stNeck("neck_extension_look_up", "Guardare il soffitto", ["fx_looking_at_ceiling"], cam: Cam(az: 80, el: 4), V3(-38, 0, 0), [
        Rule("testa all'indietro alla fine, moderata (gradi)", 1, 30...45) { -atan2(stNeckTilt($0).z, stNeckTilt($0).y) * 180 / .pi },
        Rule("testa al centro", nil, 0...3) { abs(stNeckTilt($0).x) * 57 }])
    m.focus = (V3(0, 146, 0), 32)
    return m
}

private func stShrugUp() -> Move {
    let y0 = solve(stUp()).L.sh.y
    var m = st("shoulder_shrug_raise", "Sollevamento delle spalle", ["fx_shoulder_raise"], [.spalle], cam: Cam(az: 14, el: 6), rules: [
        Rule("spalle su alla fine (cm)", 1, 4...9) { $0.s.L.sh.y - y0 },
        Rule("spalle rilassate in partenza (cm)", 0, -0.5...0.5) { $0.s.L.sh.y - y0 },
        Rule("spalle pari (differenza, cm)", nil, 0...0.5) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("braccia distese lungo i fianchi", nil, 160...180) { $0.elbow() },
        Rule("testa non portata avanti (cm)", nil, -2...3) { $0.s.head.o.z - $0.s.chest.pt(V3(0, 26, -1.5)).z },
        stSpine(), Rule("busto eretto", nil, 0...6) { $0.trunk }, stFeetRule
    ]) { t in var p = stUp(); p.shrug = 6.5 * smooth01(t); p.arms(stSide); return p }
    m.focus = (V3(0, 130, 0), 40)
    return m
}

private func stUpperBack() -> Move {
    st("upper_back_push", "Allungamento della schiena alta", ["fx_upper_back_stretch"], [.schiena], [.spalle], cam: Cam(az: 74, el: 10), rules: [
        Rule("braccia tese avanti alla fine", 1, 155...180) { $0.elbow() },
        Rule("mani unite (distanza, cm)", nil, 3...9) { length($0.s.L.grip - $0.s.R.grip) },
        Rule("mani spinte lontano dal petto (cm davanti alla spalla)", 1, 50...62) { $0.gripC.z - $0.s.L.sh.z },
        Rule("mani circa all'altezza delle spalle alla fine (cm)", 1, -14...4) { $0.gripC.y - $0.s.L.sh.y },
        Rule("schiena alta arrotondata alla fine", 1, 18...34) { $0.spine },
        Rule("schiena dritta in partenza", 0, -6...6) { $0.spine },
        Rule("zona lombare ferma (busto, gradi)", 1, 4...22) { $0.trunk },
        Rule("capo lasciato cadere alla fine", 1, 18...40) { $0.headTilt },
        stFeetRule
    ]) { t in
        var p = stUp(); let a = smooth01(t)
        p.lum = V3(2 * a, 0, 0); p.tho = V3(25 * a, 0, 0); p.protract = 5.5 * a; p.shrug = -0.5 * a; p.neck = V3(27 * a, 0, 0)
        let sh = solve(p).L.sh
        let dy = lerp(-16, -7, a), dx = sh.x - 3
        let z = sh.z + max(0, pow(lerp(30, 61.3, a), 2) - dx * dx - dy * dy).squareRoot()
        p.arms { s in .grip(V3(s * 3, sh.y + dy, z), pole: V3(s, -0.5, 0)) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func stDynChest() -> Move {
    st("dynamic_chest_opener", "Apertura dinamica del petto", ["fx_dynamic_chest_stretch"], [.petto], [.spalle], cam: Cam(az: 28, el: 24), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("braccia all'altezza delle spalle (gradi dal fianco)", nil, 80...100) { $0.armLift() },
        Rule("partenza con le braccia avanti (direzione, gradi)", 0, 78...92) { $0.armFront() },
        Rule("fine con le braccia aperte e un poco indietro (direzione, gradi)", 1, -20 ... -6) { $0.armFront() },
        Rule("schiena non inarcata", nil, -8...6) { $0.spine },
        Rule("busto eretto", nil, 0...6) { $0.trunk }, stFeetRule
    ], frames: 28) { t in
        var p = stUp(); let a = smooth01(t)
        let th = rad(lerp(2, 103, a))
        p.protract = lerp(1, -3, a)
        p.arms { s in let d = V3(s * sin(th), -0.02, cos(th)); return .fkOpen(d, d, d) }
        p.grips { s in V3(0, -s, 0) }
        return p
    }
}

private func stHam9090() -> Move {
    st("supine_hamstring_90_90", "Femorali 90/90", ["fx_90_90_hamstring"], [.femorali], cam: Cam(az: 82, el: 14), rules: [
        Rule("coscia verticale (gradi)", nil, 0...8) { angle($0.s.lL.kn - $0.s.lL.hip, V3(0, 1, 0)) },
        Rule("partenza col ginocchio a 90 gradi", 0, 84...96) { $0.knee(1) },
        Rule("ginocchio quasi disteso alla fine", 1, 150...170) { $0.knee(1) },
        Rule("mani dietro la coscia (cm)", nil, 5...13) { length($0.s.L.grip - lerp($0.s.lL.hip, $0.s.lL.kn, 0.4)) },
        Rule("mani intrecciate (distanza, cm)", nil, 3...16) { length($0.s.L.grip - $0.s.R.grip) },
        stBackRule, stHeadRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        p.legR = stBentFoot(-1)
        let k0 = rad(lerp(90, 20, a))       // angolo dello stinco dalla verticale (90 = orizzontale verso i piedi)
        p.legL = .fk(V3(-0.1, 1, 0.02), V3(0, cos(k0), sin(k0)), V3(0, lerp(0.9, 0.2, a), lerp(0.4, -1, a)))
        let k = solve(p), back = lerp(k.lL.hip, k.lL.kn, 0.3)
        p.arms { s in .grip(back + V3(s * 4.8, 0, 7), pole: V3(s, 0.6, 0)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stChairTwist() -> Move {
    let seat: Float = 45
    return st("chair_spinal_twist", "Torsione sulla sedia, mano sul ginocchio opposto", ["fx_middle_back_stretch"], [.schiena], cam: Cam(az: 96, el: 30), rules: [
        Rule("torsione del busto alla fine", 1, 32...45) { atan2(-$0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("partenza frontale", 0, -3...3) { atan2(-$0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("mano sul ginocchio opposto (cm)", 1, 5...12) { length($0.s.R.grip - $0.s.lL.kn) },
        Rule("l'altra mano dietro il corpo (cm dietro il bacino)", 1, 10...30) { $0.s.pelvis.o.z - $0.s.L.grip.z },
        Rule("bacino fermo", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("schiena dritta", nil, -8...6) { $0.spine },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -6), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-20, 8] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.6) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, seat + 10, -2); p.lum = V3(0, 17 * a, 0); p.tho = V3(0, 23.5 * a, 0); p.neck = V3(0, 16 * a, 0)
        p.legs { s in .ik(V3(s * 11, Dim.ankleY, 40), pole: V3(s * 0.1, 0.5, 1), toe: V3(s * 0.1, 0, 1)) }
        let k = solve(p), knee = k.lL.kn
        p.armR = .grip(lerp(k.lR.kn + V3(0, 8, -7), knee + V3(-1, 8, -8), a), pole: V3(-1, -0.6, 0.1))
        p.armL = .grip(lerp(V3(20, seat + 16, 8), V3(10, seat + 4, -21), a), pole: V3(0.35, 0.1, -1))
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stSeatBack(deltoid: Bool) -> Move {
    let id = deltoid ? "seated_front_delt_stretch" : "seated_biceps_stretch"
    let handZ: Float = -60, handX: Float = deltoid ? 24 : 19
    return st(id, deltoid ? "Deltoide anteriore da seduti, dita in fuori" : "Bicipiti da seduti, dita all'indietro",
              [deltoid ? "fx_seated_front_deltoid" : "fx_seated_biceps"], [deltoid ? .spalle : .bicipiti], [.petto], cam: Cam(az: deltoid ? 44 : 78, el: deltoid ? 26 : 12), rules: [
        Rule("braccia quasi tese", nil, 155...180) { $0.elbow() },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { $0.s.L.wr.y },
        Rule("mani ferme dietro il bacino (cm)", nil, 14...50) { $0.s.pelvis.o.z - $0.s.L.wr.z },
        Rule(deltoid ? "dita in fuori (gradi dal lato)" : "dita all'indietro (gradi)", nil, 0...15) { angle($0.s.L.hand.r.columns.1, deltoid ? V3(1, 0, 0) : V3(0, 0, -1)) },
        Rule("bacino che scivola in avanti (cm davanti alle mani alla fine)", 1, 30...50) { $0.s.pelvis.o.z - $0.s.L.wr.z },
        Rule("busto un poco indietro alla fine", 1, 18...34) { $0.trunk },
        Rule("schiena dritta", nil, -10...6) { $0.spine },
        stSeatRule, stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(-22, -23.2, a)); p.neck = V3(6 * a, 0, 0); p.shrug = -2.5; p.protract = lerp(-1.2, -2.5, a)
        stGround(&p, [G.torso])
        p.root.z = lerp(0, 2, a)
        let h = p.root.y
        p.legs { s in stLongLeg(SIMD2(0.06, 1), side: s, hip: h) }
        // le mani restano dove il braccio arriva in ogni istante
        var hz = handZ
        for b: Float in [0, 0.25, 0.5, 0.75, 1] {
            var q = stSit(pitch: lerp(-22, -23.2, b)); q.shrug = -2.5; q.protract = lerp(-1.2, -2.5, b); stGround(&q, [G.torso]); q.root.z = lerp(0, 2, b)
            q.arms { s in .palm(V3(s * handX, stWristY, hz), pole: V3(s * 0.2, 0.2, deltoid ? -1 : 1), hand: V3(0, 0, -1)) }
            let sh = solve(q).L.sh, dy = sh.y - stWristY, dx = handX - sh.x
            hz = max(hz, sh.z - max(0, 54.2 * 54.2 - dy * dy - dx * dx).squareRoot())
        }
        p.arms { s in .palm(V3(s * handX, stWristY, hz), pole: V3(s * 0.2, 0.2, deltoid ? -1 : 1), hand: deltoid ? V3(s, 0, 0) : V3(s * 0.05, 0, -1)) }
        p.grips { s in deltoid ? V3(0, 0, -s) : V3(-1, 0, 0) }
        return p
    }
}

private func stLyingGroin() -> Move {
    st("supine_butterfly_stretch", "Farfalla da supini", ["fx_lying_bent_leg_groin"], [], cam: Cam(az: 34, el: 44), rules: [
        Rule("piante dei piedi unite (distanza caviglie, cm)", nil, 6...14) { length($0.s.lL.an - $0.s.lR.an) },
        Rule("partenza con le ginocchia in alto (cm)", 0, 30...52) { $0.s.lL.kn.y },
        Rule("ginocchia aperte verso terra alla fine (cm)", 1, 6...22) { $0.s.lL.kn.y },
        Rule("apertura delle ginocchia alla fine (cm dal centro)", 1, 30...48) { $0.s.lL.kn.x },
        Rule("braccia distese lungo il corpo, non spingono le ginocchia (cm)", nil, 15...90) { length($0.s.L.grip - $0.s.lL.kn) },
        stBackRule, stHeadRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        p.legs { s in .ik(V3(s * 4.5, 10.5, 40), pole: V3(s * lerp(0.1, 1, a), lerp(1, 0.08, a), 0), toe: V3(-s * 0.05, 0.06, 1)) }
        stFloorArms(&p, out: 14)
        stClear(&p, .legs, leg: 2.2); return p
    }
}

private func stHalfLocust() -> Move {
    st("half_locust", "Mezza cavalletta", ["fx_one_half_locust"], [.glutei], [.schiena], cam: Cam(az: 80, el: 14), rules: [
        Rule("gamba sollevata tesa", nil, 170...180) { $0.knee(1) },
        Rule("gamba sollevata alla fine (caviglia, cm)", 1, 20...36) { $0.s.lL.an.y },
        Rule("l'altra gamba resta a terra (caviglia, cm)", nil, 4...10) { $0.s.lR.an.y },
        Rule("bacino a terra, non ruotato (gradi)", nil, 0...2) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("bacino a terra (punto più basso, cm)", nil, -1.8...1.8) { stLow($0.b, [G.torso]) },
        Rule("fronte a terra (cm)", nil, -1.8...3) { stLow($0.b, [G.head]) },
        Rule("braccia lungo i fianchi (mani, cm da terra)", nil, -1...8) { stLow($0.b, [G.fL]) },
        stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 11, 0); p.pitch = 90
        stGround(&p, [G.torso])
        var lo: Float = -5, hi: Float = 40
        for _ in 0..<16 { p.neck = V3((lo + hi) / 2, 0, 0); if stLow(stBuild(p), [G.head]) > 0 { lo = p.neck.x } else { hi = p.neck.x } }
        let slope = (p.root.y - 7.6) / Dim.th
        let flat = normalize(V3(0.02, -slope, -1)), up = normalize(V3(0.02, 0.22, -1))
        let l = slerpDir(flat, up, a)
        p.legL = .fk(l, l, V3(0, -0.3, -1)); p.legR = .fk(V3(-flat.x, flat.y, flat.z), V3(-flat.x, flat.y, flat.z), V3(0, -0.3, -1))
        let sh = solve(p).L.sh, dy = sh.y - 4, r: Float = 53.8
        p.arms { s in .fkOpen(V3(s * 0.12, -dy / r, -1), V3(s * 0.12, -dy / r, -1), V3(0, 0, -1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stIronCross() -> Move {
    st("iron_cross_stretch", "Iron cross, gamba tesa verso la mano opposta", ["fx_iron_crosses_stretch"], [.glutei], [.schiena], cam: Cam(az: 30, el: 46), rules: [
        Rule("gamba che ruota tesa", nil, 165...180) { $0.knee(1) },
        Rule("l'altra gamba distesa a terra", nil, 170...180) { $0.knee(-1) },
        Rule("partenza con la gamba in alto (gradi dalla verticale)", 0, 0...12) { angle($0.s.lL.an - $0.s.lL.hip, V3(0, 1, 0)) },
        Rule("piede oltre il corpo alla fine (cm dal centro)", 1, -90 ... -35) { $0.s.lL.an.x },
        Rule("piede vicino a terra alla fine (caviglia, cm)", 1, 7...30) { $0.s.lL.an.y },
        Rule("spalle a terra (altezza, cm)", nil, 7...15) { max($0.s.L.sh.y, $0.s.R.sh.y) },
        Rule("braccia aperte a croce", nil, 75...100) { $0.armLift() },
        stHeadRule, stFloorRule()
    ], feetMove: true, props: { _, _ in var q = Props(); q.stMat(-90, 100, half: 80); return q }) { t in
        let a = smooth01(t)
        var p = stRolled(-62 * a)
        let h = p.root.y
        let slope = (h - 7.6) / Dim.th, flat = V3(-0.02, -slope, 1)
        _ = flat
        let hipR = solve(p).lR.hip
        p.legR = .ik(V3(-10, 9.5, hipR.z + max(0, 84.9 * 84.9 - pow(hipR.y - 9.5, 2) - pow(hipR.x + 10, 2)).squareRoot()), pole: V3(0, 1, 0), toe: V3(-0.15, 1, 0.25))
        // la gamba sale dritta, poi scende di lato oltre il corpo (verso la mano destra)
        let up = V3(0, 1, 0.03), over = normalize(V3(-0.93, -0.01, 0.45))
        let d = slerpDir(up, over, a)
        p.legL = .fk(d, d, slerpDir(V3(0, 0, -1), V3(0, 1, 0), a))
        stFloorArms(&p, out: 90)
        return p
    }
}

private func stAllFoursQuad() -> Move {
    let hz = stQuadHandZ
    return st("all_fours_quad_stretch", "Quadricipiti a quattro zampe", ["fx_all_fours_quad_stretch"], [.quadricipiti], cam: Cam(az: 78, el: 12), rules: [
        Rule("tallone vicino al gluteo (angolo del ginocchio alla fine)", 1, 20...48) { $0.knee(1) },
        Rule("la mano afferra il piede dello stesso lato (cm)", 1, 0...9) { length($0.s.L.grip - $0.s.lL.an) },
        Rule("l'altra mano sotto la spalla (cm)", nil, -10...10) { $0.s.R.wr.z - $0.s.R.sh.z },
        Rule("mano d'appoggio a terra", nil, 1.5...4) { $0.s.R.wr.y },
        Rule("braccio d'appoggio teso", nil, 160...180) { $0.elbow(-1) },
        Rule("schiena neutra, non inarcata", nil, -9...6) { $0.spine },
        Rule("coscia piegata circa sotto il bacino (gradi dalla verticale)", nil, 0...10) { angle($0.s.lL.hip - $0.s.lL.kn, V3(0, 1, 0)) },
        stTouch("ginocchio a terra (cm)", [G.tR, G.sR]), stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stKneel(phi: 0, pitch: 83); stShoulderY(&p, 57)
        stPalm(&p, x: 18, z: hz)
        let bend = rad(lerp(0, 65, a))
        let shin = V3(0, sin(bend) + 0.05 * (1 - a), -cos(bend))      // il piede sale verso il gluteo, dietro
        p.legL = .fk(V3(0, -1, 0), shin, lerp(V3(0, -0.25, -1), V3(0, -0.3, 1), a))
        let k0 = solve(p), an = k0.lL.an
        var q = p; q.armL = .grip(an + V3(5, 2, 0), pole: V3(1, 0.3, 0))
        let e = solve(q).L
        // il braccio va al piede passando di lato, lontano dal busto
        let w0 = k0.L.wr, w1 = e.wr, wm = V3(48, 36, k0.L.sh.z - 24), u = 1 - a
        let w = w0 * (u * u) + wm * (2 * u * a) + w1 * (a * a)
        p.armL = .palm(w, pole: lerp(V3(0.15, 0.1, -1), V3(1, 0.4, 0), a), hand: normalize(lerp(V3(0, 0, 1), normalize(e.wr - e.el), a)))
        p.gripAxisL = V3(1, 0, 0)
        stClear(&p, .armL, arm: 3.7); return p
    }
}

private func stChairFold() -> Move {
    let seat: Float = 45
    return st("chair_lower_back_fold", "Allungamento lombare sulla sedia", ["fx_chair_lower_back_stretch"], [.schiena], cam: Cam(az: 80, el: 10), rules: [
        Rule("partenza seduti, busto eretto", 0, 0...10) { $0.trunk },
        Rule("busto piegato tra le ginocchia alla fine", 1, 55...115) { $0.trunk },
        Rule("schiena arrotondata morbidamente alla fine", 1, 14...40) { $0.spine },
        Rule("mani verso il pavimento alla fine (polso, cm)", 1, 2...22) { $0.s.L.wr.y },
        Rule("ginocchia aperte quanto serve (distanza, cm)", nil, 28...55) { $0.s.lL.kn.x - $0.s.lR.kn.x },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -6), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-20, 8] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.6) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, seat + 10, -2); p.pitch = lerp(3, 48, a); p.lum = V3(16 * a, 0, 0); p.tho = V3(20 * a, 0, 0); p.shrug = 3 * a; p.protract = 3 * a; p.neck = V3(8 * a, 0, 0)
        p.legs { s in .ik(V3(s * 23, Dim.ankleY, 41), pole: V3(s * 0.4, 0.5, 1), toe: V3(s * 0.15, 0, 1)) }
        let k = solve(p)
        p.arms { s in
            let onKnee = k.leg(s).kn + V3(-s * 1, 9, -10), low = V3(s * 7, 12, 52)
            // le mani passano davanti alle ginocchia e poi scendono in mezzo
            let via = V3(s * 7, k.leg(s).kn.y + 8, k.leg(s).kn.z + 14)
            return .grip(onKnee * ((1 - a) * (1 - a)) + via * (2 * a * (1 - a)) + low * (a * a), pole: V3(s * lerp(1, 0.15, a), 0, lerp(-0.3, -1, a)))
        }
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .arms); return p
    }
}

private func stCalfElbows() -> Move {
    let wall: Float = 46, back: Float = -40
    return st("calf_stretch_forearms_wall", "Polpacci con gli avambracci al muro", ["fx_calf_stretch_elbows_against_wall"], [.polpacci], cam: Cam(az: 82, el: 8), rules: [
        Rule("tallone posteriore a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("gamba posteriore tesa", nil, 167...180) { $0.knee(1) },
        Rule("piede posteriore diritto in avanti (gradi)", nil, 0...6) { angle($0.s.lL.foot.r.columns.1, V3(0, 0, 1)) },
        Rule("gamba anteriore piegata alla fine", 1, 95...140) { $0.knee(-1) },
        Rule("avambraccio appoggiato: gomito al muro (cm)", nil, 2.5...6) { wall - $0.s.L.el.z },
        Rule("avambraccio appoggiato: polso al muro (cm)", nil, 2.5...7) { wall - $0.s.L.wr.z },
        Rule("mani unite (distanza polsi, cm)", nil, 4...12) { length($0.s.L.wr - $0.s.R.wr) },
        Rule("stinco posteriore inclinato (caviglia flessa) alla fine", 1, 20...36) { $0.shin(1) },
        stSpine(), stFeetRule
    ], props: { _, _ in var q = Props(); q.stWallZ(wall + 2); return q }) { t in
        let a = smooth01(t)
        var p = Pose()
        p.legL = .track(V3(10, Dim.ankleY, back), toe: V3(0, 0, 1))
        p.legR = .track(V3(-10, Dim.ankleY, back + 52), toe: V3(0, 0, 1))
        p.pitch = lerp(32, 21, a); p.neck = V3(-8, 0, 0)
        let z = lerp(back + 34, back + 43, a), d: Float = 84.8
        p.root = V3(0, 80, z)
        for _ in 0..<10 { let h = solve(p).lL.hip, v = h - V3(10, Dim.ankleY, back); p.root.y += Dim.ankleY + max(0, d * d - v.x * v.x - v.z * v.z).squareRoot() - h.y }
        let sh = solve(p).L.sh, ez = wall - 4, dz = ez - sh.z, dx = 13 - sh.x
        let ey = sh.y - max(0, Dim.ua * Dim.ua - dz * dz - dx * dx).squareRoot()
        let el = V3(13, ey, ez)
        let k2 = solve(p)
        p.arms { s in
            let e = V3(s * el.x, el.y, el.z), sh = k2.arm(s).sh
            let f = normalize(V3(-s * 9, 23, 0.3))
            return .fk(e - sh, f)
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stRollRhomboids() -> Move {
    let zc: Float = -34, c = V3(0, stR - 0.3, -34)
    return st("foam_roll_rhomboids", "Rullo sui romboidi, braccia incrociate", ["fx_rhomboids_smr"], [.schiena], cam: Cam(az: 82, el: 12), rules: [
        stRollRule("schiena alta appoggiata sul rullo (cm)", c, [G.torso]),
        Rule("rullo sulla schiena alta, mai lombare né collo (cm dalla spalla)", nil, 0...17) { zc - $0.s.L.sh.z },
        Rule("bacino sollevato da terra (altezza anca, cm)", nil, 17...30) { $0.s.lL.hip.y },
        Rule("piedi a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("braccia incrociate sul petto (mano vicina alla spalla opposta, cm)", nil, 0...14) { length($0.s.L.grip - $0.s.R.sh) },
        Rule("piccoli spostamenti avanti e indietro (spalla, cm dalla posizione centrale)", nil, 0...8) { abs($0.s.L.sh.z + 41) },
        Rule("testa sollevata da terra (cm)", nil, 1.5...60) { stLow($0.b, [G.head]) },
        stFloorRule()
    ], frames: 26, feetMove: true, props: stRollerProps(zc)) { t in
        let shift = lerp(-6, 6, smooth01(t))
        var p = Pose(); p.root = V3(0, 23, 8); p.pitch = -97; p.neck = V3(22, 0, 0); p.tho = V3(5, 0, 0); p.protract = 4
        for _ in 0..<14 {
            p.root.z += (-41 + shift - solve(p).L.sh.z)
            stOnRoller(&p, c, [G.torso])
        }
        p.legs { s in .ik(V3(s * 11, Dim.ankleY, 46), pole: V3(s * 0.05, 1, 0.2), toe: V3(s * 0.08, 0, 1)) }
        let k = solve(p)
        p.armL = .grip(k.R.sh + k.chest.dir(V3(3, -6, 9)), pole: k.chest.dir(V3(1, -0.8, 0.6)))
        p.armR = .grip(k.L.sh + k.chest.dir(V3(-3, -9, 12)), pole: k.chest.dir(V3(-1, -0.8, 0.6)))
        p.grips { _ in V3(0, 1, 0) }
        stClear(&p, .arms); return p
    }
}

private func stWallBiceps() -> Move {
    let wx: Float = 72.5
    func turn(_ a: Float) -> Pose {
        var p = stUp(); p.yaw = -8 * a; p.lum = V3(0, -10 * a, 0); p.tho = V3(0, -14 * a, 0); return p
    }
    let sh = solve(turn(1)).L.sh, wxw = wx - 2.5
    let dx = wxw - sh.x, r: Float = 54.3
    let w = V3(wxw, sh.y, sh.z - max(0, r * r - dx * dx).squareRoot())
    return st("wall_biceps_stretch", "Braccio teso contro il muro, busto che ruota via", ["fx_standing_biceps_stretch", "fx_one_arm_against_wall"], [.bicipiti], [.petto], cam: Cam(az: -26, el: 30), rules: [
        Rule("braccio disteso alla fine", 1, 165...180) { $0.elbow(1) },
        Rule("mano ferma sul muro (cm dalla parete)", nil, 1.5...3.5) { wx - $0.s.L.wr.x },
        Rule("mano all'altezza della spalla (cm)", nil, -3...3) { $0.s.L.wr.y - $0.s.L.sh.y },
        Rule("braccio dietro la linea delle spalle alla fine (gradi)", 1, -50 ... -15) { $0.armFront(1) },
        Rule("busto ruotato dalla parte opposta alla fine", 1, 22...38) { atan2($0.s.chest.r.columns.0.z, $0.s.chest.r.columns.0.x) * 180 / .pi },
        Rule("spalla bassa (differenza, cm)", nil, -2...2) { $0.s.L.sh.y - $0.s.R.sh.y },
        stSpine(), stFeetRule
    ], props: { _, _ in var q = Props(); q.box(V3(wx + 2, 90, -22), V3(2, 90, 22), round: 0.6); return q }) { t in
        var p = turn(smooth01(t))
        p.armL = .palm(w, pole: V3(0.2, -1, 0), hand: V3(0, 0, -1)); p.gripAxisL = V3(0, -1, 0)
        p.armR = stSide(-1)
        return p
    }
}

private func stLatSupport() -> Move {
    let top: Float = 88, hz: Float = 71
    return st("lat_stretch_support", "Dorsali con le mani su un supporto", ["lat_stretch"], [.schiena], [.spalle], cam: Cam(az: 82, el: 10), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("mani appoggiate sul supporto (polso sopra il piano, cm)", nil, 1.5...4) { $0.s.L.wr.y - top },
        Rule("petto verso il pavimento alla fine (busto dalla verticale)", 1, 70...95) { $0.trunk },
        Rule("schiena lunga, non arrotondata", nil, -10...6) { $0.spine },
        Rule("bacino indietro alla fine (cm dietro i talloni)", 1, 8...35) { -$0.s.lL.hip.z },
        Rule("braccia in linea col busto alla fine (gradi dal fianco)", 1, 140...180) { $0.armLift() },
        Rule("ginocchia morbide", nil, 150...180) { $0.knee() },
        stFeetRule
    ], props: { _, _ in var q = Props(); q.box(V3(0, top - 3, hz + 10), V3(28, 3, 14), round: 1.5)
        for x: Float in [-24, 24] { q.box(V3(x, (top - 6) / 2, hz + 20), V3(2, (top - 6) / 2, 2), round: 0.6) }; return q }) { t in
        let a = smooth01(t)
        var p = Pose(); p.pitch = lerp(38, 80, a); p.neck = V3(-6 * a, 0, 0); p.tho = V3(lerp(0, -5, a), 0, 0)
        p.root = V3(0, lerp(92.6, 84, a), lerp(0, -20, a))
        let w = V3(20, top + 2.7, hz)
        p.arms { s in .palm(V3(s * 20, w.y, w.z), pole: V3(s, -0.4, 0), hand: V3(0, 0, 1)) }
        for _ in 0..<30 {
            let sh = solve(p).L.sh
            p.root.z += (length(w - sh) - lerp(54.1, 54.4, a)) * (w.z > sh.z ? 0.8 : -0.8)
        }
        p.legs { s in .track(V3(s * 13, Dim.ankleY, 0), toe: V3(s * 0.1, 0, 1)) }
        p.arms { s in .palm(V3(s * 20, w.y, w.z), pole: V3(s, -0.4, 0), hand: V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stDynBack() -> Move {
    // mani ferme sulle ginocchia: la schiena passa da lunga ad arrotondata
    func base(_ a: Float) -> Pose {
        var p = Pose(); p.root = V3(0, 85, -16); p.pitch = lerp(60, 34, a)
        p.lum = V3(lerp(-4, 20, a), 0, 0); p.tho = V3(lerp(-6, 24, a), 0, 0); p.neck = V3(lerp(-20, 22, a), 0, 0)
        p.legs { s in .track(V3(s * 14, Dim.ankleY, 0), toe: V3(s * 0.12, 0, 1)) }
        return p
    }
    return st("dynamic_back_stretch", "Schiena lunga e arrotondata, mani sulle ginocchia", ["fx_dynamic_back_stretch"], [.schiena], [.addome], cam: Cam(az: 82, el: 8), rules: [
        Rule("mani sulle ginocchia (cm)", nil, 4...11) { length($0.s.L.grip - $0.s.lL.kn) },
        Rule("schiena lunga in partenza", 0, -16 ... -2) { $0.spine },
        Rule("schiena arrotondata alla fine", 1, 34...55) { $0.spine },
        Rule("ginocchia leggermente flesse", nil, 135...165) { $0.knee() },
        Rule("braccia che sostengono, quasi tese", nil, 130...180) { $0.elbow() },
        Rule("sguardo giù con la schiena tonda (testa rispetto al busto)", 1, 14...34) { $0.headTilt },
        stFeetRule
    ], frames: 28) { t in
        var p = base(smooth01(t))
        let k = solve(p)
        p.arms { s in .grip(k.leg(s).kn + V3(s * 1, 5, 4), pole: V3(s, 0, -0.3)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stHipCircles() -> Move {
    st("standing_hip_circles", "Cerchi con l'anca in piedi", ["fx_standing_hip_circles"], [], cam: Cam(az: 28, el: 12), rules: [
        Rule("gamba d'appoggio tesa", nil, 168...180) { $0.knee(-1) },
        Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("ginocchio sollevato (flessione della coscia, gradi dalla verticale)", nil, 18...92) { angle($0.s.lL.kn - $0.s.lL.hip, V3(0, -1, 0)) },
        Rule("cerchio ampio: ginocchio di lato e davanti (cm davanti al bacino)", 0, 30...45) { $0.s.lL.kn.z },
        Rule("ginocchio portato in fuori a metà giro (cm dal centro)", 0.25, 30...48) { $0.s.lL.kn.x },
        Rule("busto fermo ed eretto", nil, 0...6) { $0.trunk }, stSpine(),
        Rule("mani sui fianchi (cm)", nil, 0...9) { length($0.s.L.grip - $0.s.pelvis.pt(V3(15, 4, 0))) }
    ], frames: 30, feetMove: true, loop: true) { t in
        let th = t * 2 * .pi
        var p = Pose(); p.root = V3(-4, Dim.hipY - 0.2, 0)
        p.legR = .ik(V3(-12, Dim.ankleY, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.12, 0, 1))
        let flex = rad(55 + 30 * cos(th)), abd = rad(28 + 24 * sin(th))
        let thigh = V3(sin(abd), -cos(abd) * cos(flex), cos(abd) * sin(flex))
        p.legL = .fk(thigh, V3(0, -1, -0.12), V3(0.1, -0.35, 1))
        let k = solve(p)
        p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 4, 0)), pole: V3(s, 0, -0.4)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stWindmills() -> Move {
    st("windmill_toe_touch", "Windmill, mano al piede opposto", ["fx_windmills"], [.femorali], [.schiena], cam: Cam(az: 14, el: 14), rules: [
        Rule("gambe quasi tese", nil, 155...180) { $0.knee() },
        Rule("braccia tese e aperte a croce", nil, 165...180) { $0.elbow() },
        Rule("braccia in linea (gradi fra le due)", nil, 165...180) { angle($0.s.L.wr - $0.s.L.sh, $0.s.R.wr - $0.s.R.sh) },
        Rule("mano destra verso il piede sinistro (cm)", 1, 0...30) { length($0.s.R.grip - $0.s.lL.an) },
        Rule("eretto in partenza (busto, gradi)", 0, 0...6) { $0.trunk },
        Rule("piedi fermi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        Rule("piedi divaricati (cm)", nil, 45...65) { $0.s.lL.an.x - $0.s.lR.an.x }
    ], frames: 30) { t in
        let a = smooth01(t), side: Float = 1
        var p = Pose(); p.root = V3(0, lerp(90.1, 87.5, a), -22 * a)
        p.pitch = 80 * a; p.yaw = 25 * side * a; p.lum = V3(18 * a, 35 * side * a, 0); p.tho = V3(22 * a, 40 * side * a, 0); p.neck = V3(-6 * a, 0, 0)
        p.legs { s in .track(V3(s * 26, Dim.ankleY, 0), toe: V3(s * 0.22, 0, 1)) }
        let c = solve(p).chest.r
        p.arms { s in let d = c * V3(s, 0, 0); return .fkOpen(d, d, d) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stChairBehindHead() -> Move {
    let seat: Float = 45
    return st("chair_chest_opener", "Apertura del petto sulla sedia, mani dietro la testa", ["fx_chair_upper_body_stretch"], [.petto], [.spalle], cam: Cam(az: 30, el: 12), rules: [
        Rule("mani intrecciate dietro la testa (cm)", nil, 2...14) { length($0.s.L.grip - $0.s.head.pt(V3(0, 12, -9))) },
        Rule("gomiti aperti di lato alla fine (cm dal centro)", 1, 34...52) { $0.s.L.el.x },
        Rule("gomiti portati indietro alla fine (direzione, gradi)", 1, -14...8) { $0.armFront() },
        Rule("gomiti più avanti in partenza (direzione, gradi)", 0, 35...60) { $0.armFront() },
        Rule("testa non spinta in avanti (cm)", nil, -3...3) { $0.s.head.o.z - $0.s.chest.pt(V3(0, 26, -1.5)).z },
        Rule("schiena non inarcata", nil, -8...6) { $0.spine },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -6), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-20, 8] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.6) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, seat + 10, -2); p.tho = V3(-4 * a, 0, 0); p.protract = lerp(1.5, -3, a)
        p.legs { s in .ik(V3(s * 11, Dim.ankleY, 40), pole: V3(s * 0.1, 0.5, 1), toe: V3(s * 0.1, 0, 1)) }
        let k = solve(p), f = rad(lerp(48, 10, a))
        p.arms { s in .grip(k.head.pt(V3(s * 4, 12, -9)), pole: k.chest.dir(V3(s * cos(f), 0.25, sin(f)))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func stChairOverhead() -> Move {
    let seat: Float = 45
    return st("seated_overhead_stretch", "Allungamento sopra la testa da seduti", ["fx_seated_overhead_stretch"], [.spalle], [.schiena], cam: Cam(az: 28, el: 10), rules: [
        Rule("braccia tese in alto alla fine", 1, 150...180) { $0.elbow() },
        Rule("mani sopra la testa alla fine (cm)", 1, 12...40) { $0.s.L.wr.y - $0.s.head.pt(V3(0, 26, 0)).y },
        Rule("mani unite alla fine (distanza polsi, cm)", 1, 6...16) { length($0.s.L.wr - $0.s.R.wr) },
        Rule("busto eretto, non inclinato indietro", nil, 0...5) { $0.trunk },
        stSpine(), Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -6), V3(22, 3, 17), round: 1.5)
        for x: Float in [-19, 19] { for z: Float in [-20, 8] { q.box(V3(x, (seat - 6) / 2, z), V3(2, (seat - 6) / 2, 2), round: 0.6) } }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, seat + 10, -2)
        p.legs { s in .ik(V3(s * 11, Dim.ankleY, 40), pole: V3(s * 0.1, 0.5, 1), toe: V3(s * 0.1, 0, 1)) }
        let ang = lerp(40, 178, a)
        let dir = normalize(V3(-lerp(0.02, 0.17, a), -cos(rad(ang)), sin(rad(ang))))
        var w = V3()
        for _ in 0..<6 {
            w = solve(p).L.sh + dir * lerp(44, 53.8, a)
            p.arms { s in .palm(V3(s * max(7, w.x), w.y, w.z), pole: V3(s, 0, -0.25), hand: V3(-s, 0.05, 0.05)) }
        }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stFrog() -> Move {
    st("frog_adductor_stretch", "Rana: ginocchia larghe, avambracci a terra", ["frog_stretch"], [], cam: Cam(az: 44, el: 34), rules: [
        Rule("ginocchia larghe (distanza, cm)", nil, 55...85) { $0.s.lL.kn.x - $0.s.lR.kn.x },
        Rule("piedi rivolti in fuori (gradi dal lato)", nil, 0...55) { angle($0.s.lL.foot.r.columns.1, V3(1, 0, 0)) },
        Rule("bacino indietro verso i talloni alla fine (cm dietro le ginocchia)", 1, 18...36) { $0.s.lL.kn.z - $0.s.lL.hip.z },
        Rule("schiena piatta", nil, -8...8) { $0.spine },
        Rule("avambracci a terra (gomito, cm)", nil, 2...7) { $0.s.L.el.y },
        Rule("mani a terra (polso, cm)", nil, 2...7) { $0.s.L.wr.y },
        stTouch("ginocchia a terra (cm)", [G.sL, G.tL]), stFloorRule()
    ], feetMove: true, props: { _, _ in var q = Props(); q.stMat(-80, 85, half: 50); return q }) { t in
        let a = smooth01(t)
        let phi = rad(lerp(0, 34, a)), half: Float = 33
        let dx = half - 9.2, l = Dim.th, h = max(0, l * l - dx * dx).squareRoot()
        var p = Pose(); p.root = V3(0, 5.3 + h * cos(phi), -h * sin(phi)); p.pitch = lerp(88, 92, a); p.neck = V3(-10, 0, 0)
        p.legs { s in .fk(V3(s * dx, -h * cos(phi), h * sin(phi)), V3(s * 0.05, 0.03, -1), V3(s, -0.1, -0.7)) }
        // il busto scende finché il gomito sta sotto la spalla, a terra
        for _ in 0..<24 { let sh = solve(p).L.sh; p.pitch += (sh.y - (Dim.ua + 3.8)) * 0.7 }
        let sh = solve(p).L.sh
        p.arms { s in .fkOpen(V3(0.03 * s, -1, 0.02), V3(-s * 0.12, 0, 1), V3(0, 0, 1)) }
        p.neck = V3(lerp(-18, -14, a), 0, 0); _ = sh
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stToeTouchSupine() -> Move {
    st("supine_toe_touchers", "Toccare le punte da supini", ["fx_toe_touchers"], [.addome], cam: Cam(az: 80, el: 10), rules: [
        Rule("gambe tese in alto (gradi dalla verticale)", nil, 0...10) { angle($0.s.lL.an - $0.s.lL.hip, V3(0, 1, 0)) },
        Rule("ginocchia tese", nil, 170...180) { $0.knee() },
        Rule("braccia tese verso i piedi", nil, 160...180) { $0.elbow() },
        Rule("spalle staccate da terra alla fine (cm)", 1, 26...45) { $0.s.L.sh.y },
        Rule("spalle a terra in partenza (cm)", 0, 6...15) { $0.s.L.sh.y },
        Rule("mani vicine ai piedi alla fine (cm)", 1, 0...30) { length($0.s.L.grip - $0.s.lL.an) },
        stTouch("bacino a terra (cm)", [G.torso]), stFloorRule()
    ], feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = stLie(); p.lum = V3(30 * a, 0, 0); p.tho = V3(30 * a, 0, 0); p.neck = V3(lerp(4, 14, a), 0, 0)
        p.legs { s in .fk(V3(s * 0.02, 1, 0), V3(s * 0.02, 1, 0), V3(0, 0.1, -1)) }
        stGround(&p, [G.torso])
        let k = solve(p)
        p.arms { s in
            let d = normalize(k.leg(s).an + V3(s * 4, 0, -4) - k.arm(s).sh)
            return .fkOpen(d, d, d)
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stCrossLunge() -> Move {
    st("crossover_reverse_lunge", "Affondo indietro incrociato", ["fx_crossover_reverse_lunge"], [.glutei], [.quadricipiti], cam: Cam(az: 152, el: 20), rules: [
        Rule("partenza in piedi (ginocchio)", 0, 160...180) { $0.knee(1) },
        Rule("piede dietro incrociato oltre quello davanti (cm)", 1, 8...30) { $0.s.lR.an.x - $0.s.lL.an.x },
        Rule("piede dietro arretrato (cm)", 1, 35...60) { $0.s.lR.an.z - $0.s.lL.an.z },
        Rule("ginocchio davanti piegato alla fine", 1, 80...115) { $0.knee(-1) },
        Rule("ginocchio dietro vicino a terra alla fine (cm)", 1, 7...22) { $0.s.lL.kn.y },
        Rule("piede davanti fermo e piatto (caviglia, cm)", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("busto eretto", nil, 0...18) { $0.trunk }, stSpine(),
        Rule("mani sui fianchi (cm)", nil, 0...9) { length($0.s.L.grip - $0.s.pelvis.pt(V3(15, 4, 0))) }
    ], frames: 28, feetMove: true) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(lerp(0, -7, a), lerp(Dim.hipY - 0.8, 59.5, a), lerp(0, -18, a)); p.pitch = 10 * a
        p.legR = .ik(V3(-10, Dim.ankleY, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        let lift = sin(.pi * a) * 8
        p.legL = .ik(V3(lerp(10, -28, a), lerp(Dim.ankleY, 18.5, a) + lift * 1.4, lerp(0, -46, a)), pole: V3(0.1, -0.2 * a, 1), toe: V3(0.05, -0.85 * a, 1 - 0.45 * a))
        let k = solve(p)
        p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 4, 0)), pole: V3(s, 0, -0.4)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private func stSitSquat() -> Move {
    let seat: Float = 45
    return st("sit_to_bench_squat", "Squat fino a sedersi sulla panca", ["fx_sit_squats"], [.quadricipiti], [.glutei], cam: Cam(az: 82, el: 8), rules: [
        Rule("partenza in piedi", 0, 165...180) { $0.knee() },
        Rule("seduto sul bordo alla fine (bacino sopra il piano, cm)", 1, -1.8...1.8) { stLow($0.b, [G.torso]) - 45 },
        Rule("ginocchia circa ad angolo retto alla fine", 1, 80...105) { $0.knee() },
        Rule("busto in avanti, schiena lunga (gradi)", 1, 25...45) { $0.trunk },
        Rule("schiena neutra", nil, -10...6) { $0.spine },
        Rule("piedi fermi a terra", nil, 7.5...9) { $0.s.lL.an.y },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(0, seat - 3, -40), V3(34, 3, 15), round: 1.5)
        for x: Float in [-30, 30] { q.box(V3(x, (seat - 6) / 2, -40), V3(2.5, (seat - 6) / 2, 12), round: 0.6) }
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, lerp(Dim.hipY - 0.8, seat + 10, a), lerp(0, -33, a)); p.pitch = 36 * a + 10 * sin(.pi * a); p.neck = V3(-14 * a, 0, 0)
        for _ in 0..<5 { p.root.y += (lerp(stLow(stBuild(p), [G.torso]), seat, a) - stLow(stBuild(p), [G.torso])) * 1.0 }
        p.legs { s in .track(V3(s * 13, Dim.ankleY, 0), toe: V3(s * 0.2, 0, 1)) }
        let k = solve(p)
        p.arms { s in let d = slerpDir(V3(s * 0.08, -1, 0.05), V3(0, -0.1, 1), a); _ = k; return .fk(d, d) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func stStandHipFlexor() -> Move {
    st("standing_hip_flexor_stretch", "Flessori dell'anca in piedi, con sostegno", ["fx_standing_hip_flexors"], [.quadricipiti], cam: Cam(az: -80, el: 8), rules: [
        Rule("piede dietro sulla punta (caviglia, cm)", nil, 12...22) { $0.s.lL.an.y },
        Rule("piede davanti piatto a terra (caviglia, cm)", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("retroversione del bacino alla fine (gradi)", 1, -14 ... -6) { atan2($0.s.pelvis.r.columns.1.z, $0.s.pelvis.r.columns.1.y) * 180 / .pi },
        Rule("busto eretto", nil, 0...8) { $0.trunk },
        Rule("coscia dietro la verticale alla fine (gradi)", 1, 14...30) { let d = $0.s.lL.kn - $0.s.lL.hip; return atan2(-d.z, -d.y) * 180 / .pi },
        Rule("ginocchio davanti piegato alla fine", 1, 120...155) { $0.knee(-1) },
        Rule("mano ferma sul sostegno (cm sopra il piano)", nil, 0...6) { $0.s.L.grip.y - 96 },
        stFloorRule()
    ], props: { _, _ in
        var q = Props()
        q.box(V3(42, 93, 6), V3(5, 2, 14), round: 1); q.box(V3(44, 45.5, 6), V3(2, 45.5, 2), round: 0.6)
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, lerp(85, 82, a), lerp(-6, 9.5, a)); p.pitch = lerp(2, -10, a); p.lum = V3(lerp(0, 9, a), 0, 0)
        p.legR = .ik(V3(-11, Dim.ankleY, 30), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        p.legL = .ik(V3(11, 19, -38), pole: V3(0.05, -0.2, 1), toe: V3(0.05, -0.8, 0.6))
        p.armL = .grip(V3(39, 99, 6), pole: V3(0.6, 0, -1)); p.gripAxisL = V3(0, 0, 1)
        p.armR = stSide(-1)
        return p
    }
}

private func stThird() -> [Move] {
    [stArmBack(), stLookUp(), stShrugUp(), stUpperBack(), stDynChest(), stHam9090(), stChairTwist(),
     stSeatBack(deltoid: false), stSeatBack(deltoid: true), stLyingGroin(), stHalfLocust(), stIronCross(), stAllFoursQuad(), stChairFold(), stCalfElbows(),
     stRollRhomboids(), stWallBiceps(), stLatSupport(), stDynBack(), stHipCircles(), stWindmills(), stChairBehindHead(), stChairOverhead(),
     stFrog(), stToeTouchSupine(), stCrossLunge(), stSitSquat(), stStandHipFlexor()]
}

// MARK: - quarto giro

private func st4Pelvis(_ o: O) -> Float { atan2(o.s.pelvis.r.columns.1.z, o.s.pelvis.r.columns.1.y) * 180 / .pi }
private func st4Twist(_ o: O) -> Float { atan2(-o.s.chest.r.columns.0.z, o.s.chest.r.columns.0.x) * 180 / .pi }

/// Seduti: gamba sinistra distesa avanti, destra piegata con la pianta all'interno della coscia.
private func st4LongSit(_ p: inout Pose) {
    p.legL = stLongLeg(SIMD2(0.02, 1), side: 1, hip: p.root.y)
    p.legR = .ik(V3(-4, 7.5, 26), pole: V3(-1, 0.03, 0.45), toe: V3(0.45, 0.06, 0.9))
}

private func st4HamReach() -> Move {
    st("seated_hamstring_bent_leg_reach", "Femorali da seduti, schiena lunga verso il piede", ["fx_hamstring_stretch"], [.femorali], cam: Cam(az: 62, el: 22), rules: [
        Rule("gamba davanti tesa", nil, 170...180) { $0.knee(1) },
        Rule("l'altra gamba piegata", nil, 28...60) { $0.knee(-1) },
        Rule("schiena dritta", nil, -8...8) { $0.spine },
        Rule("partenza col busto eretto", 0, 0...8) { $0.trunk },
        Rule("inclinazione dall'anca alla fine", 1, 34...48) { $0.trunk },
        Rule("mani oltre il ginocchio alla fine (cm)", 1, 4...40) { $0.gripC.z - $0.s.lL.kn.z },
        stSeatRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(3, 43, a)); p.neck = V3(-8 * a, 0, 0); stGround(&p, [G.torso])
        st4LongSit(&p)
        let k = solve(p), aim = lerp(k.lL.hip + V3(0, 9, 24), lerp(k.lL.kn, k.lL.an, 0.6) + V3(1, 8, 0), a)
        p.armL = .grip(aim, pole: V3(1, -0.3, 0)); p.armR = .grip(aim + V3(-9, 0, 0), pole: V3(-1, -0.3, 0))
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .arms); return p
    }
}

private func st4ToePull() -> Move {
    func pose(_ t: Float) -> Pose {
        let a = smooth01(t)
        var p = Pose()
        var lo: Float = 5, hi: Float = 75
        // il busto si inclina dall'anca quanto serve perché le mani prendano la punta con le braccia quasi tese
        for i in 0..<16 {
            let m = i == 15 ? lo : (lo + hi) / 2
            p = stSit(pitch: lerp(6, m, a)); p.neck = V3(-8 * a, 0, 0); p.lum = V3(5 * a, 0, 0); stGround(&p, [G.torso])
            st4LongSit(&p)
            if case .fk(let th, let sh, _) = p.legL { p.legL = .fk(th, sh, slerpDir(V3(0.08, 0.98, 0.14), V3(0.05, 1, -0.22), a)) }
            var q = stSit(pitch: m); q.lum = V3(5, 0, 0); stGround(&q, [G.torso]); st4LongSit(&q)
            if case .fk(let th, let sh, _) = q.legL { q.legL = .fk(th, sh, V3(0.05, 1, -0.22)) }
            let k = solve(q)
            if length(k.lL.foot.pt(V3(0, 13, -2)) - k.L.sh) > 57 { lo = (lo + hi) / 2 } else { hi = (lo + hi) / 2 }
        }
        let k = solve(p)
        let start = k.lL.kn + V3(0, 9, -10), end = k.lL.foot.pt(V3(0, 13, -2))
        let aim = lerp(start, end, a)
        p.armL = .grip(aim + V3(3.5, 0, 0), pole: V3(1, -0.3, 0)); p.armR = .grip(aim + V3(-4, 0, 0), pole: V3(-1, -0.3, 0))
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .arms); return p
    }
    return st("seated_toe_pull_stretch", "Polpaccio e femorali da seduti, mani alla punta del piede", ["fx_seated_calf_stretch", "fx_seated_hamstring_and_calf_stretch"], [.polpacci], [.femorali], cam: Cam(az: 72, el: 16), rules: [
        Rule("ginocchio disteso", nil, 170...180) { $0.knee(1) },
        Rule("l'altra gamba piegata", nil, 28...60) { $0.knee(-1) },
        Rule("la mano tiene la punta del piede (cm)", 1, 0...7) { length($0.s.L.grip - $0.s.lL.foot.pt(V3(0, 13, -2))) },
        Rule("punta del piede tirata verso di sé alla fine (gradi oltre la verticale)", 1, 6...20) { let f = $0.s.lL.foot.r.columns.1; return atan2(-f.z, f.y) * 180 / .pi },
        Rule("schiena lunga", nil, -8...10) { $0.spine },
        Rule("inclinazione dall'anca alla fine", 1, 32...60) { $0.trunk },
        stSeatRule, stFloorRule()
    ], props: matProps, pose: pose)
}

private func st4GroinSide() -> Move {
    st("seated_side_leg_groin_stretch", "Inguine da seduti, una gamba di lato", ["fx_intermediate_groin_stretch"], [.femorali], cam: Cam(az: 52, el: 28), rules: [
        Rule("gamba di lato tesa", nil, 170...180) { $0.knee(1) },
        Rule("l'altra gamba piegata verso l'interno", nil, 28...65) { $0.knee(-1) },
        Rule("gamba distesa aperta di lato (gradi dal davanti)", nil, 50...65) { let d = $0.s.lL.an - $0.s.lL.hip; return atan2(d.x, d.z) * 180 / .pi },
        Rule("schiena lunga", nil, -8...10) { $0.spine },
        Rule("partenza col busto eretto", 0, 0...14) { $0.trunk },
        Rule("inclinazione in avanti alla fine", 1, 34...50) { $0.trunk },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { max($0.s.L.wr.y, $0.s.R.wr.y) },
        stSeatRule, stFloorRule()
    ], props: { _, _ in var q = Props(); q.stMat(-40, 90, half: 90); return q }) { t in
        let a = smooth01(t)
        var p = stSit(pitch: lerp(5, 46, a)); p.neck = V3(-8 * a, 0, 0); p.shrug = lerp(-4, 0, a); stGround(&p, [G.torso])
        p.legL = stLongLeg(SIMD2(0.84, 0.54), side: 1, hip: p.root.y)
        p.legR = .ik(V3(-7, 7.5, 24), pole: V3(-1, 0.03, 0.45), toe: V3(0.45, 0.06, 0.9))
        // le mani partono a terra vicino al bacino e avanzano; mai oltre dove arriva il braccio
        let sh = solve(p).L.sh, dy = sh.y - stWristY, dx = sh.x - 16
        let far = sh.z + max(0, 54.3 * 54.3 - dy * dy - dx * dx).squareRoot()
        stPalm(&p, x: 16, z: min(far, lerp(14, 62, a)), pole: V3(1, 0.2, -0.3))
        stClear(&p, .arms); stMirror(&p, from: -1); return p
    }
}

private func st4KneelQuad() -> Move {
    st("kneeling_quad_foot_grab", "Flessori e quadricipiti in ginocchio, mano al piede", ["fx_intermediate_hip_flexor_and_quad_stretch"], [.quadricipiti], [.glutei], cam: Cam(az: -74, el: 10), rules: [
        Rule("ginocchio posteriore sul cuscino (cm sopra il piano)", nil, -1.8...1.8) { stLow($0.b, [G.sR, G.tR]) - 4 },
        Rule("piede anteriore a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("ginocchio anteriore non oltre il piede (stinco, gradi)", 1, 0...14) { $0.shin() },
        Rule("tallone verso il gluteo (angolo del ginocchio posteriore)", 1, 30...55) { $0.knee(-1) },
        Rule("la mano tiene il piede dietro (cm)", 1, 0...9) { length($0.s.R.grip - $0.s.lR.an) },
        Rule("busto eretto", nil, 0...12) { $0.trunk }, stSpine(),
        Rule("anca posteriore in estensione (coscia dietro la verticale, gradi)", 1, 10...24) { let d = $0.s.lR.hip - $0.s.lR.kn; return atan2(d.z, d.y) * 180 / .pi },
        stFloorRule()
    ], feetMove: true, props: { _, _ in var q = Props(); q.stMat(-45, 90); q.box(V3(-9, 2, -1), V3(10, 2, 11), round: 1.8); return q }) { t in
        let a = smooth01(t)
        let bend = rad(lerp(0, 64, a))
        var p = stHalfKneel(ext: lerp(4, 17, a), pitch: lerp(0, -2, a), frontZ: 56,
                            rearShin: V3(0, sin(bend) + 0.05 * (1 - a), -cos(bend)), rearToe: V3(0, lerp(-0.25, 0.6, a), lerp(-1, 0.7, a)))
        p.root.y += 4
        let k = solve(p)
        p.armL = .grip(k.lL.kn + V3(1, 8, -4), pole: V3(1, 0, -0.5))
        let w = lerp(k.pelvis.pt(V3(-22, 6, -6)), k.lR.an + V3(-5, 2, 0), a)
        p.armR = .grip(w, pole: V3(-1, 0.2, -0.3))
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

/// Sdraiati sul fianco sinistro, petto verso +X, testa verso -Z.
private func st4Side() -> Pose {
    var p = Pose(); p.root = V3(0, 14, 0); p.pitch = -90; p.roll = -90
    return p
}
/// Braccio sinistro a terra oltre la testa, a fare da cuscino.
private func st4PillowArm(_ p: inout Pose) {
    p.armL = .fkOpen(V3(0.06, -0.02, -1), V3(0.06, 0.0, -1), V3(0, 0, -1)); p.gripAxisL = V3(1, 0, 0)
}
/// Come stFloorRule, ma il braccio di sotto può schiacciarsi un poco sotto il peso del busto.
private func st4SideFloor() -> [Rule] {
    let under: Set<Int32> = [G.uL, G.fL]
    let rest = Set(Int32(0)..<64).subtracting(under)
    return [Rule("il corpo non affonda nel pavimento (cm)", nil, -1.8...80) { stLow($0.b, rest) },
            Rule("il braccio di sotto si schiaccia appena (cm)", nil, -2.6...6) { stLow($0.b, under) }]
}
/// Appoggia insieme bacino e spalla di sotto (la vita si flette di lato) e posa la testa sul braccio.
private func st4SettleSide(_ p: inout Pose, head y: Float = 5) {
    p.legL = .fk(V3(0, 0, 1), V3(0, 0, 1), V3(1, 0.06, 0.2))
    // la vita si flette un poco di lato: bacino e spalla di sotto poggiano insieme
    func gapAt(_ z: Float) -> Float { var q = p; q.lum.z = z; q.tho.z = z; stGround(&q, [G.torso, G.tL]); let b = stBuild(q); return stLow(b, [G.uL]) - stLow(b, [G.torso, G.tL]) }
    var lo: Float = -16, hi: Float = 16
    let up = gapAt(hi) > gapAt(lo)
    for _ in 0..<12 { let m = (lo + hi) / 2; if (gapAt(m) > -2.2) == up { hi = m } else { lo = m } }
    p.lum.z = lo; p.tho.z = lo
    stGround(&p, [G.torso, G.tL])
    var a: Float = -45, b: Float = 45
    for _ in 0..<14 { p.neck.z = (a + b) / 2; if stLow(stBuild(p), [G.head]) > y { b = p.neck.z } else { a = p.neck.z } }
}
/// Gamba di sotto distesa (o appena avanti) a terra.
private func st4LowLeg(_ p: Pose, x: Float = 0) -> V3 { let h = solve(p).lL.hip.y; return normalize(V3(x, -(h - 6.5) / 85, 1)) }

private func st4SideRaise() -> Move {
    st("side_lying_leg_raise_floor", "Sollevamento laterale della gamba sul fianco", ["fx_side_leg_raises"], [.quadricipiti], [.glutei], cam: Cam(az: 74, el: 16), rules: [
        Rule("gambe distese", nil, 170...180) { min($0.knee(1), $0.knee(-1)) },
        Rule("partenza con le gambe unite (caviglia alta, gradi sull'orizzontale)", 0, -8...8) { let d = normalize($0.s.lR.an - $0.s.lR.hip); return asin(d.y) * 180 / .pi },
        Rule("gamba sollevata alla fine (gradi sull'orizzontale)", 1, 30...42) { let d = normalize($0.s.lR.an - $0.s.lR.hip); return asin(d.y) * 180 / .pi },
        Rule("la gamba resta in linea col corpo, non va avanti (cm)", nil, -8...8) { $0.s.lR.an.x - $0.s.lR.hip.x },
        Rule("piede in linea, punta in avanti (gradi)", nil, 0...30) { angle($0.s.lR.foot.r.columns.1, V3(1, 0, 0)) },
        Rule("bacino non ruotato (fianco sopra l'altro, gradi)", nil, 0...4) { angle($0.s.pelvis.r.columns.0, V3(0, -1, 0)) },
        stTouch("fianco a terra (cm)", [G.torso])
    ] + st4SideFloor(), feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = st4Side(); st4PillowArm(&p); st4SettleSide(&p)
        let low = st4LowLeg(p)
        p.legL = .fk(low, low, V3(1, 0.06, 0.15))
        let e = rad(lerp(0, 36, a)), up = V3(0, sin(e), cos(e))
        p.legR = .fk(up, up, V3(1, 0, 0.1))
        p.armR = .palm(V3(20, stWristY, -34), pole: V3(0.3, 1, 0.3), hand: V3(0.3, 0, 1)); p.gripAxisR = V3(0, 0, 1)
        return p
    }
}

private func st4SideQuad() -> Move {
    st("side_lying_quad_stretch", "Quadricipiti sul fianco", ["fx_on_your_side_quad_stretch"], [.quadricipiti], cam: Cam(az: 58, el: 58), rules: [
        Rule("tallone verso il gluteo (angolo del ginocchio alla fine)", 1, 30...50) { $0.knee(-1) },
        Rule("la mano tiene il piede dello stesso lato (cm)", 1, 0...9) { length($0.s.R.grip - $0.s.lR.an) },
        Rule("ginocchia vicine (cm)", 1, 0...20) { length($0.s.lR.kn - $0.s.lL.kn) },
        Rule("ginocchio di sopra in linea o poco dietro l'anca (cm avanti)", 1, -16...4) { $0.s.lR.kn.x - $0.s.lR.hip.x },
        Rule("schiena non inarcata", nil, -10...8) { $0.spine },
        stTouch("fianco a terra (cm)", [G.torso])
    ] + st4SideFloor(), feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = st4Side(); st4PillowArm(&p); st4SettleSide(&p)
        let h = solve(p).lL.hip.y
        p.legL = .fk(V3(0.22, -(h - 7) / 44, 1), V3(-0.18, -0.02, 1), V3(1, 0.06, 0.3))
        let bend = rad(lerp(75, 143, a))
        let th = normalize(V3(lerp(0.06, -0.16, a), -0.2, 1))
        p.legR = .fk(th, V3(-sin(bend), 0.04, cos(bend)), V3(-0.2, 0, -1))
        let k = solve(p)
        // la mano va dal fianco alla caviglia: finché il piede è lontano il braccio si tende verso di lui
        var w = lerp(k.pelvis.pt(V3(-19, 2, 4)), k.lR.an + V3(2, 4, 0), a) - k.R.sh
        if length(w) > 60 { w *= 60 / length(w) }
        p.armR = .grip(k.R.sh + w, pole: V3(-0.6, 0.8, -0.2)); p.gripAxisR = V3(0, 1, 0)
        return p
    }
}

private func st4SideReach() -> Move {
    st("side_lying_overhead_reach", "Sul fianco, braccio oltre la testa", ["fx_side_lying_floor_stretch"], [.schiena], cam: Cam(az: -58, el: 34), rules: [
        Rule("partenza col braccio lungo il fianco (gradi)", 0, 0...30) { $0.armLift(-1) },
        Rule("braccio oltre la testa alla fine (gradi dal fianco)", 1, 135...175) { $0.armLift(-1) },
        Rule("braccio disteso alla fine", 1, 162...180) { $0.elbow(-1) },
        Rule("mano oltre la testa verso il pavimento (cm)", 1, 1...14) { stLow($0.b, [G.fR]) },
        Rule("gambe piegate", nil, 80...130) { max($0.knee(1), $0.knee(-1)) },
        Rule("busto non ruotato all'indietro (gradi)", nil, 0...8) { angle($0.s.chest.r.columns.2, V3(1, 0, 0)) },
        stTouch("fianco a terra (cm)", [G.torso])
    ] + st4SideFloor(), feetMove: true, props: matProps) { t in
        let a = smooth01(t)
        var p = st4Side(); st4PillowArm(&p); st4SettleSide(&p)
        let h = solve(p).lL.hip.y
        p.legL = .fk(V3(0.62, -(h - 7) / 44, 0.75), V3(-0.55, -0.02, 0.83), V3(1, 0.06, 0.3))
        p.legR = .fk(V3(0.5, -0.18, 0.84), V3(-0.66, -0.06, 0.75), V3(1, 0.06, 0.3))
        // il braccio sale dal fianco, passa sopra la testa e scende oltre verso il pavimento
        let d0 = normalize(V3(0.1, 0.06, 1)), up = normalize(V3(0.25, 1, 0.05)), d1 = normalize(V3(0.3, -0.42, -0.86))
        let d = a < 0.5 ? slerpDir(d0, up, a * 2) : slerpDir(up, d1, a * 2 - 1)
        p.armR = .fkOpen(d, d, d); p.gripAxisR = V3(1, 0, 0)
        return p
    }
}

private func st4SplitSquat() -> Move {
    st("static_split_squat", "Squat in affondo statico, mani sui fianchi", ["fx_split_squats"], [.quadricipiti], [.glutei, .femorali], cam: Cam(az: 68, el: 10), rules: [
        Rule("partenza con le gambe quasi distese", 0, 145...172) { $0.knee(1) },
        Rule("ginocchio anteriore ad angolo retto in basso", 1, 82...102) { $0.knee(1) },
        Rule("ginocchio posteriore vicino a terra (cm)", 1, 8...18) { $0.s.lR.kn.y },
        Rule("busto eretto", nil, 0...8) { $0.trunk }, stSpine(),
        Rule("discesa verticale (bacino avanti o indietro, cm)", nil, 0...3) { abs($0.s.pelvis.o.z) },
        Rule("piede anteriore piatto a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("piede posteriore sulla punta (caviglia, cm)", nil, 14...22) { $0.s.lR.an.y },
        Rule("ginocchio anteriore sopra il piede, non in dentro (cm)", nil, 0...5) { abs($0.s.lL.kn.x - $0.s.lL.an.x) },
        Rule("mani sui fianchi (cm)", nil, 0...9) { length($0.s.L.grip - $0.s.pelvis.pt(V3(15, 4, 0))) }
    ], load: 0) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, lerp(83, 56, a), 0); p.pitch = 3
        p.legL = .track(V3(11, Dim.ankleY, 36), toe: V3(0.04, 0, 1))
        p.legR = .ik(V3(-11, 19, -52), pole: V3(-0.04, -0.3, 1), toe: V3(-0.04, -0.82, 0.57))
        let k = solve(p)
        p.arms { s in .grip(k.pelvis.pt(V3(s * 15, 4, 0)), pole: V3(s, 0, -0.4)) }
        p.grips { _ in V3(0, 0, 1) }
        return p
    }
}

private let st4BallR: Float = 29
private func st4Ball(_ z: Float) -> (Skel, Float) -> Props {
    { _, _ in var q = Props(); q.stMat(-90, 90); q.ball(V3(0, st4BallR - 0.3, z), st4BallR); return q }
}
private func st4OnBall(_ p: inout Pose, _ z: Float, _ g: Set<Int32> = [G.torso, G.tL, G.tR]) {
    let c = V3(0, st4BallR - 0.3, z)
    for _ in 0..<40 { let d = bodyDist(stBuild(p), c, groups: g) - st4BallR; p.root.y -= max(-6, min(6, d)) * 0.8 }
}
private func st4BallRule(_ z: Float, _ name: String = "seduti sulla palla (cm)", _ g: Set<Int32> = [G.torso, G.tL, G.tR]) -> Rule {
    Rule(name, nil, -1.8...1.8) { bodyDist($0.b, V3(0, st4BallR - 0.3, z), groups: g) - st4BallR }
}
/// Seduti sulla palla, piedi larghi a terra.
private func st4BallSit(pitch: Float, half: Float = 24) -> Pose {
    var p = Pose(); p.root = V3(0, 66, 0); p.pitch = pitch
    st4OnBall(&p, -5, [G.torso])
    p.legs { s in .track(V3(s * half, Dim.ankleY, 34), toe: V3(s * 0.3, 0, 1)) }
    return p
}

private func st4Pyramid() -> Move {
    st("ball_forward_fold", "Piegamento in avanti seduti sulla palla", ["fx_pyramid"], [.schiena], [.spalle], cam: Cam(az: 58, el: 14), rules: [
        st4BallRule(-5),
        Rule("partenza col busto quasi eretto, mani sulle ginocchia", 0, 8...20) { $0.trunk },
        Rule("busto in avanti tra le ginocchia alla fine", 1, 50...95) { $0.trunk },
        Rule("schiena lunga, appena curva", nil, -8...16) { $0.spine },
        Rule("mani verso terra davanti ai piedi alla fine (polso, cm)", 1, 2...20) { $0.s.L.wr.y },
        Rule("partenza con le mani sulle ginocchia (cm)", 0, 3...11) { length($0.s.L.grip - $0.s.lL.kn) },
        Rule("piedi larghi (cm)", nil, 40...60) { $0.s.lL.an.x - $0.s.lR.an.x },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: st4Ball(-5)) { t in
        let a = smooth01(t)
        var p = st4BallSit(pitch: lerp(18, 82, a)); p.lum = V3(5 * a, 0, 0); p.tho = V3(8 * a, 0, 0); p.neck = V3(-4 * a, 0, 0); p.protract = 4 * (1 - a)
        let k = solve(p)
        p.arms { s in
            var w = lerp(k.leg(s).kn + V3(0, 8, -2), V3(s * 12, 9, 50), a) - k.arm(s).sh
            if length(w) > 61 { w *= 61 / length(w) }
            return .grip(k.arm(s).sh + w, pole: V3(s, 0.1, -0.3))
        }
        p.grips { _ in V3(1, 0, 0) }
        stClear(&p, .arms); return p
    }
}

private func st4BallTwist() -> Move {
    st("ball_torso_rotation", "Rotazione del busto seduti sulla palla", ["fx_torso_rotation"], [.addome], cam: Cam(az: -18, el: 24), rules: [
        st4BallRule(-5),
        Rule("partenza frontale", 0, -3...3) { st4Twist($0) },
        Rule("rotazione del busto alla fine (gradi)", 1, 36...48) { st4Twist($0) },
        Rule("bacino fermo (gradi)", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("schiena dritta", nil, -8...6) { $0.spine },
        Rule("mani dietro la testa (cm)", nil, 2...16) { length($0.s.L.grip - $0.s.head.pt(V3(0, 12, -9))) },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: st4Ball(-5)) { t in
        let a = smooth01(t)
        var p = st4BallSit(pitch: 0, half: 22); p.lum = V3(0, 19 * a, 0); p.tho = V3(0, 24 * a, 0); p.neck = V3(0, 8 * a, 0)
        let k = solve(p)
        p.arms { s in .grip(k.head.pt(V3(s * 4, 12, -9)), pole: k.chest.dir(V3(s, 0.2, 0.2))) }
        p.grips { _ in V3(0, 1, 0) }
        return p
    }
}

private func st4BallChest() -> Move {
    let z: Float = -36
    return st("ball_chest_opener_supine", "Petto aperto sdraiati sulla palla", ["fx_chest_stretch_on_stability_ball"], [.petto], [.spalle], cam: Cam(az: 58, el: 24), rules: [
        st4BallRule(z, "schiena appoggiata sulla palla (cm)", [G.torso]),
        st4BallRule(z, "testa appoggiata sulla palla (cm)", [G.head]),
        Rule("partenza con le braccia lungo i fianchi (gradi)", 0, 0...35) { $0.armLift(1) },
        Rule("braccia aperte di lato alla fine (gradi dal fianco)", 1, 80...110) { $0.armLift(1) },
        Rule("braccia un poco sotto il petto alla fine (mano sotto la spalla, cm)", 1, 6...30) { $0.s.L.sh.y - $0.s.L.wr.y },
        Rule("braccia simmetriche (differenza di altezza, cm)", nil, 0...1) { abs($0.s.L.wr.y - $0.s.R.wr.y) },
        Rule("schiena non troppo inarcata", nil, -24...6) { $0.spine },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: st4Ball(z)) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(0, 50, 0); p.pitch = -80; p.lum = V3(-4, 0, 0); p.tho = V3(-14, 0, 0); p.neck = V3(8, 0, 0)
        for _ in 0..<14 {
            p.root.z += (z - 6 - solve(p).L.sh.z)
            st4OnBall(&p, z, [G.torso])
        }
        // il collo si estende quanto serve perché la testa posi sulla palla
        var lo: Float = -40, hi: Float = 20
        for _ in 0..<14 { p.neck.x = (lo + hi) / 2; if bodyDist(stBuild(p), V3(0, st4BallR - 0.3, z), groups: [G.head]) - st4BallR > 0 { hi = p.neck.x } else { lo = p.neck.x } }
        p.legs { s in .ik(V3(s * 17, Dim.ankleY, 44), pole: V3(s * 0.15, 1, 0.3), toe: V3(s * 0.15, 0, 1)) }
        let k = solve(p)
        p.arms { s in
            let d0 = normalize(V3(s * 0.34, -0.12, 0.93)), d1 = normalize(V3(s * 1, -0.3, -0.02))
            let d = slerpDir(d0, d1, a)
            return .fkOpen(d, d, d)
        }
        _ = k
        p.grips { s in V3(0, 0, 1) }
        return p
    }
}

private func st4Spinal() -> Move {
    st("seated_twist_long_legs", "Torsione da seduti a gambe distese, mano sul ginocchio opposto", ["fx_spinal_stretch"], [.schiena], cam: Cam(az: 138, el: 32), rules: [
        Rule("partenza frontale", 0, -3...3) { st4Twist($0) },
        Rule("rotazione verso la mano dietro alla fine (gradi)", 1, 36...50) { st4Twist($0) },
        Rule("mano sul ginocchio opposto (cm)", 1, 4...13) { length($0.s.R.grip - $0.s.lL.kn) },
        Rule("l'altra mano a terra dietro il bacino (cm)", 1, 12...34) { $0.s.pelvis.o.z - $0.s.L.wr.z },
        Rule("mano dietro a terra (polso, cm)", nil, 1.5...4) { $0.s.L.wr.y },
        Rule("gambe distese", nil, 170...180) { min($0.knee(1), $0.knee(-1)) },
        Rule("bacino fermo", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("schiena dritta", nil, -10...6) { $0.spine },
        stSeatRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stSit(pitch: -5); p.shrug = -3; p.lum = V3(0, 19 * a, 0); p.tho = V3(0, 25 * a, 0); p.neck = V3(0, 20 * a, 0); stGround(&p, [G.torso])
        p.legL = stLongLeg(SIMD2(0.04, 1), side: 1, hip: p.root.y); p.legR = stLongLeg(SIMD2(0.04, 1), side: -1, hip: p.root.y)
        let k = solve(p)
        var w = lerp(k.lR.kn + V3(0, 9, -6), k.lL.kn + V3(-3, 9, -6), a) - k.R.sh
        if length(w) > 61 { w *= 61 / length(w) }
        p.armR = .grip(k.R.sh + w, pole: V3(-1, -0.6, 0.2))
        p.armL = .palm(V3(lerp(22, 8, a), stWristY, lerp(-14, -26, a)), pole: V3(1, 0.1, -0.5), hand: V3(0.3, 0, -1))
        p.gripAxisL = V3(1, 0, 0); p.gripAxisR = V3(1, 0, 0)
        return p
    }
}

private func st4LegGrab() -> Move {
    func pose(_ t: Float) -> Pose {
        let a = smooth01(t)
        var p = stSit(pitch: lerp(10, 44, a)); p.tho = V3(24 * a, 0, 0); p.lum = V3(6 * a, 0, 0); p.protract = 4 * a; p.neck = V3(14 * a, 0, 0); stGround(&p, [G.torso])
        p.legL = stLongLeg(SIMD2(0.08, 1), side: 1, hip: p.root.y); p.legR = stLongLeg(SIMD2(0.08, 1), side: -1, hip: p.root.y)
        let k = solve(p)
        p.arms { s in
            let l = k.leg(s), end = lerp(l.kn, l.an, 0.93) + V3(s * 4, 7, 0)
            var w = lerp(l.kn + V3(s * 2, 9, -8), end, a) - k.arm(s).sh
            if length(w) > 61 { w *= 61 / length(w) }
            return .grip(k.arm(s).sh + w, pole: V3(s, -0.2, 0))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return st("seated_ankle_grab_round_back", "Schiena alta arrotondata da seduti, mani alle caviglie", ["fx_upper_back_leg_grab"], [.schiena], [.femorali], cam: Cam(az: 70, el: 18), rules: [
        Rule("gambe quasi tese", nil, 165...180) { min($0.knee(1), $0.knee(-1)) },
        Rule("schiena alta arrotondata alla fine", 1, 22...38) { $0.spine },
        Rule("partenza con la schiena dritta", 0, -8...8) { $0.spine },
        Rule("inclinazione dall'anca alla fine", 1, 50...80) { $0.trunk },
        Rule("le mani tengono le caviglie (cm)", 1, 3...11) { length($0.s.L.grip - $0.s.lL.an) },
        Rule("mani simmetriche (cm)", nil, 0...1) { abs($0.s.L.grip.z - $0.s.R.grip.z) + abs($0.s.L.grip.y - $0.s.R.grip.y) },
        stSeatRule, stFloorRule()
    ], props: matProps, pose: pose)
}

private func st4CrossOver() -> Move {
    st("lying_bent_leg_crossover", "Da sdraiati, ginocchio oltre il corpo a braccia aperte", ["fx_lying_crossover"], [.glutei], [.schiena], cam: Cam(az: 24, el: 48), rules: [
        Rule("partenza a gambe distese", 0, 168...180) { min($0.knee(1), $0.knee(-1)) },
        Rule("ginocchio oltre il corpo alla fine (cm oltre la linea mediana)", 1, 20...55) { -$0.s.lL.kn.x },
        Rule("ginocchio della gamba che passa piegato", 1, 80...120) { $0.knee(1) },
        Rule("l'altra gamba distesa a terra", nil, 170...180) { $0.knee(-1) },
        Rule("spalle a terra (altezza, cm)", nil, 7...15) { max($0.s.L.sh.y, $0.s.R.sh.y) },
        Rule("braccia aperte a croce", nil, 75...100) { $0.armLift() },
        stHeadRule, stFloorRule()
    ], feetMove: true, props: { _, _ in var q = Props(); q.stMat(-90, 100, half: 80); return q }) { t in
        let a = smooth01(t)
        var p = stRolled(-48 * a)
        let h = p.root.y
        p.legR = stFlatLeg(-1, hip: h - 2)
        let flat = normalize(V3(0.02, -(h - 7.6) / Dim.th, 1))
        // prima si alza il ginocchio, poi passa dall'altra parte
        let up = V3(0, 1, 0.12), over = normalize(V3(-0.9, 0.05, 0.45))
        let th = a < 0.45 ? slerpDir(flat, up, a / 0.45) : slerpDir(up, over, (a - 0.45) / 0.55)
        let shA = a < 0.45 ? slerpDir(V3(0, 0, 1), V3(0, -0.15, 1), a / 0.45) : slerpDir(V3(0, -0.15, 1), V3(0.2, -0.08, 0.97), (a - 0.45) / 0.55)
        p.legL = .fk(th, shA, V3(0, 1, 0.2))
        stFloorArms(&p, out: 90)
        return p
    }
}

private func st4LowBackCurl() -> Move {
    st("supine_pelvic_curl", "Curl lombare: bacino arrotolato verso l'alto", ["fx_lower_back_curl"], [.addome], cam: Cam(az: 84, el: 8), rules: [
        Rule("partenza col bacino a terra (cm)", 0, -1.8...1.8) { stLow($0.b, [G.torso]) },
        Rule("bacino sollevato di poco alla fine (anca, cm sopra la partenza)", 1, 7...14) { $0.s.lL.hip.y - 9.5 },
        Rule("zona lombare arrotolata (flessione alla fine, gradi)", 1, 14...34) { $0.spine },
        Rule("spalle a terra (altezza, cm)", nil, 7...15) { $0.s.L.sh.y },
        Rule("piedi fermi a terra", nil, 7.5...9) { $0.s.lL.an.y },
        Rule("ginocchia piegate", nil, 55...115) { $0.knee() },
        stHeadRule, stFloorRule()
    ], props: matProps) { t in
        let a = smooth01(t)
        var p = stLie()
        let y0 = solve(p).L.sh.y, z0 = solve(p).L.sh.z
        p.pitch = -90 - 30 * a; p.lum = V3(19 * a, 0, 0); p.tho = V3(9 * a, 0, 0); p.neck = V3(4 + 2 * a, 0, 0)
        for _ in 0..<14 { let sh = solve(p).L.sh; p.root.y += y0 - sh.y; p.root.z += z0 - sh.z }
        p.legs { s in stBentFoot(s, z: 40) }
        stFloorArms(&p, out: 8)
        return p
    }
}

private func st4OnSide(_ lift: Float) -> Pose { var p = Pose(); p.roll = -(90 - lift); p.root = V3(0, 25, 0); return p }
/// Rullo lungo Z (di traverso a un corpo disteso lungo X).
private func st4RollerZ(_ x: Float, half: Float = 19) -> (Skel, Float) -> Props {
    { _, _ in var q = Props(); q.stMat(-45, 55, half: 110); q.cyl(V3(x, stR - 0.3, -half), V3(x, stR - 0.3, half), stR, round: 1.6); return q }
}
private func st4Rest(_ p: inout Pose, _ c: V3, _ g: Set<Int32>) {
    for _ in 0..<30 { let d = bodyDist(stBuild(p), c, groups: g) - stR; p.root.y -= max(-6, min(6, d)) * 0.8 }
}

private func st4RollLats() -> Move {
    let xc: Float = 26, c = V3(26, stR - 0.3, 0)
    return st("foam_roll_lats", "Rullo sul gran dorsale, sul fianco", ["fx_latissimus_dorsi_smr"], [.schiena], cam: Cam(az: 156, el: 22), rules: [
        stRollRule("fianco sotto l'ascella appoggiato sul rullo (cm)", c, [G.torso]),
        Rule("inizio: rullo appena sotto l'ascella (cm dalla spalla)", 0, 6...12) { $0.s.L.sh.x - xc },
        Rule("fine: rullo più in basso sul fianco (cm dalla spalla)", 1, 17...23) { $0.s.L.sh.x - xc },
        Rule("rullo poco sotto l'ascella, mai sulla spalla né in vita (cm dalla spalla verso il bacino)", nil, 6...22) { $0.s.L.sh.x - xc },
        Rule("braccio sopra la testa (gradi dal fianco)", nil, 150...180) { $0.armLift(1) },
        Rule("gambe piegate per la stabilità", nil, 70...140) { max($0.knee(1), $0.knee(-1)) },
        Rule("bacino vicino a terra (anca di sotto, cm)", nil, 4...18) { $0.s.lL.hip.y },
        stFloorRule()
    ], feetMove: true, props: st4RollerZ(xc)) { t in
        let a = smooth01(t), shift = lerp(-7, 7, a)
        var p = st4OnSide(15)
        p.legL = .fk(V3(-0.75, -0.05, 0.65), V3(-0.7, 0, -0.72), V3(0, 0.05, 1))
        p.root.x = xc - 40 + shift
        st4Rest(&p, c, [G.torso])
        let hl = solve(p).lL.hip.y
        p.legL = .fk(V3(-0.75, -(hl - 7) / 44, 0.65), V3(-0.7, -0.01, -0.72), V3(0, 0.05, 1))
        p.legR = .fk(V3(-0.62, -(hl + 14 - 8) / 44, 0.78), V3(-0.8, -0.03, -0.6), V3(0, 0.05, 1))
        let k = solve(p)
        let d = normalize(V3(1, -(k.L.sh.y - 5) / 62, 0.1))
        p.armL = .fkOpen(d, d, d); p.gripAxisL = V3(0, 0, 1)
        // la mano di sopra riposa sul bacino: il rullo resta in vista
        let m = solve(p)
        p.armR = .grip(m.pelvis.pt(V3(-17, 8, 3)), pole: V3(0, 1, 0.2)); p.gripAxisR = V3(1, 0, 0)
        stClear(&p, .legs); return p
    }
}

private func st4RollPeroneals() -> Move {
    let xc: Float = -62, c = V3(-62, stR - 0.3, 0)
    return st("foam_roll_peroneals", "Rullo sui peronei, sul fianco", ["fx_peroneals_smr"], [.polpacci], cam: Cam(az: 24, el: 18), rules: [
        stRollRule("lato esterno del polpaccio appoggiato sul rullo (cm)", c, [G.sL]),
        Rule("inizio: rullo sotto il ginocchio (cm dal ginocchio)", 0, 12...22) { $0.s.lL.kn.x - xc },
        Rule("fine: rullo sceso verso la caviglia (cm dal ginocchio)", 1, 26...36) { $0.s.lL.kn.x - xc },
        Rule("rullo sotto il ginocchio (cm dal ginocchio verso la caviglia)", nil, 6...34) { $0.s.lL.kn.x - xc },
        Rule("mai sulla caviglia (cm dalla caviglia)", nil, 7...36) { xc - $0.s.lL.an.x },
        Rule("bacino sollevato da terra (cm)", nil, 3...40) { stLow($0.b, [G.torso]) },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { $0.s.L.wr.y },
        Rule("gamba sul rullo distesa", nil, 165...180) { $0.knee(1) },
        Rule("piede opposto a terra davanti (caviglia, cm)", nil, 7.5...9) { $0.s.lR.an.y },
        stFloorRule()
    ], feetMove: true, props: st4RollerZ(xc)) { t in
        let a = smooth01(t), shift = lerp(-8.5, 8.5, a)
        var p = Pose(), lo: Float = 0, hi: Float = 45
        for _ in 0..<14 {
            let e = (lo + hi) / 2
            p = st4OnSide(e)
            let low = V3(-1, -0.14, 0)
            p.legL = .fk(low, low, V3(0, 0.05, 1))
            p.root.x = xc + 61 + shift
            st4Rest(&p, c, [G.sL])
            if solve(p).L.sh.y > 54 { hi = e } else { lo = e }
        }
        let k = solve(p)
        p.armL = .palm(V3(xc + 64 + 49, stWristY, 2), pole: V3(0.3, 0, -1), hand: V3(1, 0, 0.3)); p.gripAxisL = V3(0, 0, 1)
        p.legR = .ik(V3(k.lL.kn.x + 20, Dim.ankleY, 30), pole: V3(0.3, 1, 0.3), toe: V3(0.2, 0, 1))
        var w = V3(k.R.sh.x - 4, stWristY, 34) - k.R.sh; if length(w) > 53.5 { w *= 53.5 / length(w) }
        p.armR = .palm(k.R.sh + w, pole: V3(0, 0.5, -1), hand: V3(0.6, 0, 1)); p.gripAxisR = V3(1, 0, 0)
        return p
    }
}

private func st4RollShin() -> Move {
    let zc: Float = -52, c = V3(9.5, stR - 0.3, -52)
    return st("foam_roll_shin", "Rullo sul tibiale anteriore, a quattro appoggi", ["fx_anterior_tibialis_smr"], [], cam: Cam(az: 70, el: 20), rules: [
        stRollRule("stinco appoggiato sul rullo (cm)", c, [G.sL]),
        Rule("inizio: rullo verso la caviglia (cm dal ginocchio)", 0, 18...34) { $0.s.lL.kn.z - zc },
        Rule("fine: rullo sotto il ginocchio (cm dal ginocchio)", 1, 6...18) { $0.s.lL.kn.z - zc },
        Rule("rullo sotto il ginocchio, mai sulla rotula né sulla caviglia (cm dal ginocchio)", nil, 6...34) { $0.s.lL.kn.z - zc },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { max($0.s.L.wr.y, $0.s.R.wr.y) },
        Rule("l'altro ginocchio a terra (cm)", nil, -1.8...1.8) { stLow($0.b, [G.sR, G.tR]) },
        stSpine(-10...10), stFloorRule()
    ], feetMove: true, props: stRollerProps(zc, x: 9.5, half: 9)) { t in
        let a = smooth01(t), z = lerp(8, -8, a)
        var p = Pose(); p.neck = V3(-16, 0, 0); p.root = V3(0, 49, z - 4); p.pitch = 84
        // ginocchio destro fermo a terra: il bacino gli ruota sopra avanti e indietro
        let dz = p.root.z / Dim.th
        p.legR = .fk(V3(0, -(1 - dz * dz).squareRoot(), -dz), V3(0, 0, -1), V3(0, -0.25, -1))
        for _ in 0..<6 { p.root.y += 0.3 - stLow(stBuild(p), [G.sR, G.tR]) }
        // coscia sinistra indietro, stinco sul rullo
        var lo: Float = 5, hi: Float = 80
        for _ in 0..<18 {
            let m = rad((lo + hi) / 2)
            p.legL = .fk(V3(0, -cos(m), -sin(m)), V3(0, -0.02, -1), V3(0, -0.3, -1))
            if bodyDist(stBuild(p), c, groups: [G.sL]) - stR > 0 { hi = (lo + hi) / 2 } else { lo = (lo + hi) / 2 }
        }
        for _ in 0..<30 { let s0 = solve(p).L.sh; p.pitch += (s0.y - 55) * 0.5 }
        let k2 = solve(p)
        p.arms { s in
            let sh = k2.arm(s).sh
            var w = V3(s * 20, stWristY, 46) - sh; if length(w) > 54 { w *= 54 / length(w) }
            return .palm(sh + w, pole: V3(s * 0.3, 0, -1), hand: V3(0, 0, 1))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
}

private func st4RollFoot() -> Move {
    let r: Float = 4.2, zc: Float = 12, c = V3(9.5, 3.9, 12)
    return st("foam_roll_foot", "Rullo sotto il piede, in piedi con appoggio", ["fx_foot_smr"], [.polpacci], cam: Cam(az: 56, el: 16), rules: [
        Rule("pianta del piede appoggiata sul rullo (cm)", nil, -1.2...1.2) { bodyDist($0.b, c, groups: [G.shoeL]) - r },
        Rule("partenza col rullo verso il tallone (cm dalla caviglia)", 0, -3...3) { zc - $0.s.lL.an.z },
        Rule("fine col rullo verso le dita (cm dalla caviglia)", 1, 10...15) { zc - $0.s.lL.an.z },
        Rule("piede d'appoggio a terra", nil, 7.5...9) { $0.s.lR.an.y },
        Rule("busto eretto", nil, 0...8) { $0.trunk }, stSpine(),
        Rule("mano ferma sul sostegno (cm sopra il piano)", nil, 0...7) { $0.s.R.grip.y - 96 }
    ], feetMove: true, props: { _, _ in
        var q = Props(); q.stMat(-35, 50)
        q.cyl(V3(3, 3.9, zc), V3(17, 3.9, zc), r, round: 1.4)
        q.box(V3(-40, 93, 8), V3(5, 2, 14), round: 1); q.box(V3(-42, 45.5, 8), V3(2, 45.5, 2), round: 0.6)
        return q
    }) { t in
        let a = smooth01(t)
        var p = Pose(); p.root = V3(-4, Dim.hipY - 1.2, 0)
        p.legR = .ik(V3(-10, Dim.ankleY, 0), pole: V3(-0.1, 0, 1), toe: V3(-0.1, 0, 1))
        let z = zc - lerp(0, 12.5, a)
        var y: Float = 16
        for _ in 0..<10 {
            p.legL = .ik(V3(9.5, y, z), pole: V3(0.05, 0, 1), toe: V3(0.02, -0.02, 1))
            y -= max(-3, min(3, bodyDist(stBuild(p), c, groups: [G.shoeL]) - r)) * 0.9
        }
        p.legL = .ik(V3(9.5, y, z), pole: V3(0.05, 0, 1), toe: V3(0.02, -0.02, 1))
        p.armR = .grip(V3(-37, 99, 8), pole: V3(-0.6, 0, -1)); p.gripAxisR = V3(0, 0, 1)
        p.armL = stSide(1)
        return p
    }
}

// MARK: mobilità (quarto giro)

private func st4ElbowCircles() -> Move {
    func pose(_ t: Float) -> Pose {
        let th = t * 2 * .pi
        var p = stUp()
        let k = solve(p)
        // mani sulle spalle: è l'omero a girare attorno all'asse laterale, il gomito resta chiuso
        func arm(_ s: Float) -> Arm {
            let u = normalize(k.chest.dir(V3(s * 0.72, 0.69 * sin(th), 0.69 * cos(th))))
            let n = perp(k.chest.dir(V3(-s * 0.35, 1, 0.5)), u, V3(0, 0, 1)), c = cos(rad(31)), si = sin(rad(31))
            // polso piegato: la mano aperta si posa sulla spalla
            return .fkOpen(u, normalize(-u * c + n * si), k.chest.dir(V3(-s * 0.1, -0.55, -0.83)))
        }
        p.armL = arm(1); p.armR = arm(-1)
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return st("elbow_circles", "Circonduzioni dei gomiti, mani sulle spalle", ["fx_elbow_circles"], [.spalle], cam: Cam(az: 38, el: 12), rules: [
        Rule("mani sulle spalle (cm dalla spalla)", nil, 6...20) { length($0.s.L.grip - $0.s.L.sh) },
        Rule("gomito avanti a inizio giro (cm davanti alla spalla)", 0, 14...32) { $0.s.L.el.z - $0.s.L.sh.z },
        Rule("gomito in alto al primo quarto (cm sopra la spalla)", 0.25, 6...32) { $0.s.L.el.y - $0.s.L.sh.y },
        Rule("gomito indietro a metà giro (cm dietro la spalla)", 0.5, 10...32) { $0.s.L.sh.z - $0.s.L.el.z },
        Rule("gomito in basso a tre quarti (cm sotto la spalla)", 0.75, 14...32) { $0.s.L.sh.y - $0.s.L.el.y },
        Rule("gomiti simmetrici (differenza di altezza, cm)", nil, 0...1) { abs($0.s.L.el.y - $0.s.R.el.y) },
        Rule("busto fermo ed eretto", nil, 0...4) { $0.trunk }, stSpine(), stFeetRule
    ], frames: 30, loop: true, pose: pose)
}

private func st4ShoulderCircles() -> Move {
    let k0 = solve(stUp())
    let y0 = k0.L.sh.y, z0 = k0.L.sh.z
    var m = st("shoulder_circles", "Cerchi con le spalle", ["fx_shoulder_circles"], [.spalle], cam: Cam(az: 78, el: 6), rules: [
        Rule("spalle su al primo quarto (cm)", 0.25, 5...10) { $0.s.L.sh.y - y0 },
        Rule("spalle indietro a metà giro (cm)", 0.5, 4...8) { z0 - $0.s.L.sh.z },
        Rule("spalle giù a tre quarti (cm)", 0.75, 1.5...5) { y0 - $0.s.L.sh.y },
        Rule("spalle avanti a inizio giro (cm)", 0, 4...8) { $0.s.L.sh.z - z0 },
        Rule("braccia distese lungo i fianchi", nil, 160...180) { $0.elbow() },
        Rule("spalle pari (differenza, cm)", nil, 0...0.5) { abs($0.s.L.sh.y - $0.s.R.sh.y) },
        Rule("busto fermo ed eretto", nil, 0...4) { $0.trunk }, stSpine(), stFeetRule
    ], frames: 30, loop: true) { t in
        let th = t * 2 * .pi
        var p = stUp(); p.protract = 6 * cos(th); p.shrug = 2 + 5.5 * sin(th); p.arms(stSide); return p
    }
    m.focus = (V3(0, 138, 0), 41)
    return m
}

private func st4Dislocate() -> Move {
    func pose(_ t: Float) -> Pose {
        let a = t
        var p = stUp()
        let deg = lerp(24, 334, a), th = rad(deg)
        p.shrug = 4 * max(0, -cos(th))
        let t2 = rad(deg + 9)      // gomito appena morbido, così il piano del braccio resta definito
        p.arms { s in .fk(V3(s * 0.5, -cos(th) * 0.866, sin(th) * 0.866), V3(s * 0.5, -cos(t2) * 0.866, sin(t2) * 0.866)) }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    return st("stick_pass_through", "Giro completo delle braccia col bastone", ["fx_round_the_world_shoulder_stretch"], [.spalle], [.petto], cam: Cam(az: 58, el: 10), rules: [
        Rule("braccia tese", nil, 165...180) { $0.elbow() },
        Rule("presa larga (rispetto alle spalle)", nil, 1.9...2.6) { $0.gripWidth },
        Rule("partenza davanti alle cosce (mani avanti, cm)", 0, 12...35) { $0.gripC.z - $0.s.L.sh.z },
        Rule("passaggio sopra la testa (mani sopra la testa, cm)", 0.5, 0...34) { $0.gripC.y - $0.s.head.pt(V3(0, 26, 0)).y },
        Rule("fine dietro i fianchi (mani dietro, cm)", 1, 14...35) { $0.s.L.sh.z - $0.gripC.z },
        Rule("mani all'altezza dei fianchi alla fine (cm dal bacino)", 1, -12...16) { $0.gripC.y - $0.s.pelvis.o.y },
        Rule("schiena non inarcata", nil, -8...6) { $0.spine }, Rule("busto eretto", nil, 0...4) { $0.trunk }, stFeetRule
    ], frames: 30, props: { k, _ in var q = Props(); q.cap(k.L.grip + V3(10, 0, 0), k.R.grip - V3(10, 0, 0), 1.4); return q }, pose: pose)
}

private func st4Groiners() -> Move {
    let hx: Float = 20, shY: Float = 56.9
    func body(_ pitch: Float, _ z: Float, _ a: Float) -> Pose {
        var p = Pose(); p.pitch = pitch; p.lum = V3(-6 * a, 0, 0); p.neck = V3(-14, 0, 0); p.root = V3(0, 40, -45)
        let sh = solve(p).L.sh; p.root.y += shY - sh.y; p.root.z += z - sh.z
        return p
    }
    let p0 = body(73, 0, 0), h0 = solve(p0).lL.hip
    let footZ = h0.z - max(0, 84.9 * 84.9 - pow(h0.y - 19, 2)).squareRoot()
    var endZ: Float = 0
    while length(solve(body(60, endZ, 1)).lR.hip - V3(-9.2, 19, footZ)) > 84.9 && endZ > -30 { endZ -= 0.5 }
    return st("groiners", "Groiners: piede accanto alla mano dal plank", ["fx_groiners"], [.quadricipiti], [.glutei], cam: Cam(az: 58, el: 20), rules: [
        Rule("braccia tese", nil, 160...180) { $0.elbow() },
        Rule("mani a terra (polso, cm)", nil, 1.5...4) { max($0.s.L.wr.y, $0.s.R.wr.y) },
        Rule("mani sotto le spalle (cm)", 0, -8...8) { $0.s.L.wr.z - $0.s.L.sh.z },
        Rule("partenza in plank: gambe tese", 0, 170...180) { min($0.knee(1), $0.knee(-1)) },
        Rule("piede all'esterno della mano alla fine (cm oltre la mano)", 1, 8...24) { $0.s.lL.an.x - $0.s.L.wr.x },
        Rule("piede accanto alla mano alla fine (cm dietro)", 1, 0...24) { $0.s.L.wr.z - $0.s.lL.an.z },
        Rule("il bacino scende (cm)", 1, 7...22) { h0.y - $0.s.lL.hip.y },
        Rule("la gamba dietro resta quasi tesa", nil, 160...180) { $0.knee(-1) },
        stFloorRule()
    ], frames: 28, feetMove: true, props: { _, _ in var q = Props(); q.stMat(-130, 30, half: 55); return q }) { t in
        let a = smooth01(t)
        var p = body(lerp(73, 60, a), lerp(0, endZ, a), a)
        p.legR = .ik(V3(-9.2, 19, footZ), pole: V3(0, -1, 0.3), toe: V3(0, -0.85, 0.5))
        let back = V3(9.2, 19, footZ), front = V3(36, Dim.ankleY, -14)
        let an = lerp(back, front, a) + V3(8, 16, 0) * sin(.pi * a)
        p.legL = .ik(an, pole: slerpDir(V3(0, -1, 0.3), V3(0.9, 0.3, 0.5), min(1, a * 2.5)), toe: lerp(V3(0, -0.85, 0.5), V3(0.15, 0, 1), min(1, a * 1.4)))
        stPalm(&p, x: hx, z: 0)
        return p
    }
}

private func st4ProneHipCircles() -> Move {
    return st("quadruped_hip_circles", "Cerchi con l'anca sugli avambracci e le ginocchia", ["fx_hip_circles_prone"], [.glutei], cam: Cam(az: 132, el: 24), rules: [
        Rule("ginocchio piegato a 90 gradi", nil, 80...100) { $0.knee(1) },
        Rule("cerchio ampio in altezza (ginocchio nel punto alto, cm)", 0, 20...40) { $0.s.lL.kn.y },
        Rule("cerchio ampio di lato (cm dal centro a un quarto di giro)", 0.25, 26...45) { $0.s.lL.kn.x },
        Rule("bacino fermo (gradi)", nil, 0...3) { angle($0.s.pelvis.r.columns.0, V3(1, 0, 0)) },
        Rule("schiena neutra", nil, -10...8) { $0.spine },
        Rule("avambracci a terra (gomito, cm)", nil, 2...7) { max($0.s.L.el.y, $0.s.R.el.y) },
        Rule("gomiti sotto le spalle (cm)", nil, 0...8) { abs($0.s.L.el.z - $0.s.L.sh.z) },
        Rule("ginocchio d'appoggio a terra (cm)", nil, -1.8...1.8) { stLow($0.b, [G.sR, G.tR]) },
        Rule("il ginocchio che gira resta sollevato (cm)", nil, 6...50) { $0.s.lL.kn.y },
        stFloorRule()
    ], frames: 30, feetMove: true, loop: true, props: matProps) { t in
        let th = t * 2 * .pi
        var p = stKneel(phi: 0, pitch: 100)
        for _ in 0..<24 { let sh = solve(p).L.sh; p.pitch += (sh.y - (Dim.ua + 3.8)) * 0.7 }
        p.neck = V3(-16, 0, 0)
        p.arms { s in .fkOpen(V3(0.03 * s, -1, 0.02), V3(-s * 0.12, 0, 1), V3(0, 0, 1)) }
        p.grips { _ in V3(1, 0, 0) }
        let ext = rad(25 + 21 * cos(th)), abd = rad(22 + 17 * sin(th))
        let thigh = V3(sin(abd), -cos(abd) * cos(ext), -cos(abd) * sin(ext))
        p.legL = .fk(thigh, V3(0, sin(ext), -cos(ext)), V3(0, 0.3, -1))
        return p
    }
}

private func st4FrogHops() -> Move {
    func key(_ i: Int) -> (y: Float, z: Float, pitch: Float, fz: Float, fy: Float, air: Float) {
        [(44, -16, 40, 0, Dim.ankleY, 0), (76, 2, 30, 0, Dim.ankleY + 7, 0.45), (108, 27, 12, 24, 28, 1), (76, 48, 28, 52, Dim.ankleY + 7, 0.45), (44, 36, 40, 52, Dim.ankleY, 0)][i]
    }
    var m = st("frog_hops", "Salti della rana", ["fx_frog_hops"], [.quadricipiti], [.glutei, .polpacci], cam: Cam(az: 78, el: 10), rules: [
        Rule("squat profondo in partenza (angolo del ginocchio)", 0, 45...85) { $0.knee() },
        Rule("squat profondo all'atterraggio", 1, 45...85) { $0.knee() },
        Rule("in volo le gambe si distendono", 0.5, 130...180) { $0.knee() },
        Rule("in volo i piedi sono staccati da terra (caviglia, cm)", 0.5, 24...40) { $0.s.lL.an.y },
        Rule("balzo in avanti (cm)", 1, 40...65) { $0.s.lL.an.z },
        Rule("mani tra le ginocchia in squat (cm dal centro)", 0, 0...12) { abs($0.s.L.grip.x) },
        Rule("ginocchia nella direzione delle punte", 0, 0...14) { $0.kneeTrack() },
        Rule("busto eretto in squat (gradi)", 0, 20...50) { $0.trunk },
        Rule("schiena neutra", nil, -10...8) { $0.spine },
        stFloorRule()
    ], rest: 0, frames: 30, feetMove: true, props: { _, _ in var q = Props(); q.stMat(-55, 100, half: 45); return q }) { t in
        let u = t * 4, i = min(3, Int(u)), f = u - Float(i), a = key(i), b = key(i + 1)
        func mix(_ x: Float, _ y: Float) -> Float { lerp(x, y, f) }
        var p = Pose(); p.root = V3(0, mix(a.y, b.y), mix(a.z, b.z)); p.pitch = mix(a.pitch, b.pitch); p.neck = V3(-12, 0, 0)
        let fz = mix(a.fz, b.fz), fy = mix(a.fy, b.fy), air = mix(a.air, b.air)
        let toe = normalize(V3(0.55, -0.9 * air, 0.83))
        p.legs { s in .ik(V3(s * 24, fy, fz), pole: V3(s * 0.6, 0, 1), toe: V3(s * toe.x, toe.y, toe.z)) }
        let k = solve(p)
        p.arms { s in
            let low = V3(s * 6, 17 + (fy - Dim.ankleY), fz + 12), free = k.arm(s).sh + V3(s * 3, -56, 14)
            var w = lerp(low, free, min(1, air * 1.3)) - k.arm(s).sh
            if length(w) > 61 { w *= 61 / length(w) }
            return .grip(k.arm(s).sh + w, pole: V3(s, 0, -0.3))
        }
        p.grips { _ in V3(1, 0, 0) }
        return p
    }
    m.oneWay = true; m.seconds = 1.8
    return m
}

private func st4HugBall() -> Move {
    st("ball_hug_forward", "Abbraccia la palla, busto in avanti", ["fx_hug_a_ball"], [.schiena], [.polpacci, .glutei], cam: Cam(az: 76, el: 12), rules: [
        st4BallRule(-5),
        Rule("partenza col busto quasi eretto", 0, 6...20) { $0.trunk },
        Rule("busto in avanti tra le ginocchia alla fine", 1, 55...100) { $0.trunk },
        Rule("schiena arrotondata alla fine (gradi)", 1, 16...45) { $0.spine },
        Rule("le mani abbracciano la palla (cm dalla palla)", 1, 0...8) { max(length($0.s.L.grip - V3(0, st4BallR - 0.3, -5)), length($0.s.R.grip - V3(0, st4BallR - 0.3, -5))) - st4BallR },
        Rule("piedi larghi (cm)", nil, 48...70) { $0.s.lL.an.x - $0.s.lR.an.x },
        Rule("piedi a terra", nil, 7.5...9) { max($0.s.lL.an.y, $0.s.lR.an.y) },
        stFloorRule()
    ], props: st4Ball(-5)) { t in
        let a = smooth01(t)
        var p = st4BallSit(pitch: lerp(12, 78, a), half: 30); p.lum = V3(16 * a, 0, 0); p.tho = V3(18 * a, 0, 0); p.neck = V3(14 * a, 0, 0); p.protract = 6 * a
        let k = solve(p)
        p.arms { s in
            let c = V3(0, st4BallR - 0.3, -5), hug = c + normalize(V3(s * 0.98, 0.05, 0.12)) * (st4BallR + 3.5)
            var w = lerp(k.leg(s).kn + V3(0, 8, -2), hug, a) + V3(s * 8, 0, 4) * sin(.pi * a) - k.arm(s).sh
            if length(w) > 61 { w *= 61 / length(w) }
            return .grip(k.arm(s).sh + w, pole: V3(s, 0.2, -0.2))
        }
        p.grips { _ in V3(0, 0, 1) }
        stClear(&p, .arms); return p
    }
}

/// Limiti o misure del quarto giro corretti dopo la prima prova, perché erano sbagliati.
private let st4LimitNotes: [String: String] = [
    "side_lying_leg_raise_floor": "il braccio di sotto può schiacciarsi fino a 2,6 cm sotto il piano (tessuti molli sotto il busto)",
    "side_lying_quad_stretch": "il braccio di sotto può schiacciarsi fino a 2,6 cm sotto il piano (tessuti molli sotto il busto)",
    "ball_forward_fold": "per posare le mani sulle ginocchia il busto parte inclinato di 8-20°: a busto verticale il braccio non ci arriva",
    "side_lying_overhead_reach": "con le spalle sovrapposte la mano scende verso il pavimento: braccio a 135-175°; rotazione del busto misurata sulla direzione del petto, non sull'asse che comprende la flessione laterale; il braccio di sotto può schiacciarsi fino a 2,6 cm sotto il piano",
    "static_split_squat": "allineamento del ginocchio misurato come scarto laterale sul piede: l'angolo visto dall'alto non ha senso col ginocchio dietro la caviglia",
    "elbow_circles": "mani posate sulla spalla a 6-20 cm dal centro dell'articolazione",
    "stick_pass_through": "mani sopra la testa fino a 34 cm: dipende dalla larghezza della presa",
]

private func stFourth() -> [Move] {
    let all: [Move] = [st4HamReach(), st4ToePull(), st4GroinSide(), st4KneelQuad(), st4SideRaise(), st4SideQuad(), st4SideReach(), st4SplitSquat(),
     st4Pyramid(), st4BallTwist(), st4BallChest(),
     st4Spinal(), st4LegGrab(), st4CrossOver(), st4LowBackCurl(), st4RollLats(), st4RollPeroneals(), st4RollShin(), st4RollFoot(),
     st4ElbowCircles(), st4ShoulderCircles(), st4Dislocate(), st4Groiners(), st4ProneHipCircles(), st4FrogHops(), st4HugBall()]
    return all.map { m in var m = m; if let n = st4LimitNotes[m.id] { m.note += ". Limite corretto: " + n }; return m }
}
