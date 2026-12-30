import Foundation
import simd
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Studio delle figure: calcola i tracciati, controlla i movimenti, disegna tavole e filmati di prova.
// Uso: scripts/figure/studio.sh <gruppo> <uscita> [id,id] [--bozza] [--misure] [--film]

struct Drawn { var move: Move; var box: Box2; var w: Int, h: Int; var frames: [[Trac]] }
let tracer = Tracer()
let args = CommandLine.arguments
let outDir = args.count > 1 ? args[1] : "."
let only = args.count > 2 && !args[2].hasPrefix("--") ? Set(args[2].split(separator: ",").map(String.init)) : nil

func scene(_ m: Move, _ t: Float) -> (Skel, Build, Props) { let s = solve(m.pose(t)); var b = Build(); b.body(s); return (s, b, m.props(s, t)) }
func ext(_ b: Build, _ p: Props, _ cam: Cam, _ box: inout Box2) {
    for q in b.prims + p.prims {
        switch q.kind {
        case 0: box.add(cam.proj(V3(q.a.x, q.a.y, q.a.z)), q.a.w); box.add(cam.proj(V3(q.b.x, q.b.y, q.b.z)), q.b.w)
        case 2:
            let a = V3(q.a.x, q.a.y, q.a.z), e = V3(q.b.x, q.b.y, q.b.z), y = normalize(e - a), x = perp(V3(1, 0, 0), y, V3(0, 0, 1)), z = cross(x, y)
            for i in 0..<16 { let an = Float(i) * .pi / 8; let d = (x * cos(an) + z * sin(an)) * q.a.w; box.add(cam.proj(a + d), 0); box.add(cam.proj(e + d), 0) }
        case 1, 3:
            let c = V3(q.a.x, q.a.y, q.a.z), ax = [q.c0, q.c1, q.c2].map { V3($0.x, $0.y, $0.z) }, r = [q.b.x, q.b.y, q.b.z]
            func e(_ d: V3) -> Float { let v = (0..<3).map { dot(ax[$0], d) * r[$0] }; return q.kind == 1 ? (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).squareRoot() : abs(v[0]) + abs(v[1]) + abs(v[2]) }
            let p = cam.proj(c), ex = e(cam.right), ey = e(cam.up)
            box.add(p + SIMD2(ex, ey), 0); box.add(p - SIMD2(ex, ey), 0)
        default: box.add(cam.proj(V3(q.a.x, q.a.y, q.a.z)), q.a.w + q.b.x)
        }
    }
    for (a, c) in p.cables { box.add(cam.proj(a), 0); box.add(cam.proj(c), 0) }
}

/// Un solco che non c'è né nel fotogramma prima né in quello dopo è un lampo: si toglie.
func steady(_ f: [[Trac]], near: Float, loop: Bool) -> [[Trac]] {
    func seen(_ t: Trac, _ list: [Trac]) -> Bool {
        let ok = t.pts.filter { p in list.contains { q in q.kind == t.kind && zip(q.pts, q.pts.dropFirst()).contains { a, b in
            let d = b - a, u = max(0, min(1, dot(p - a, d) / max(dot(d, d), 0.001))); return length(p - a - d * u) < near } } }
        return ok.count * 2 >= t.pts.count
    }
    let n = f.count
    return f.indices.map { i in f[i].filter { t in
        if t.kind != Kind.muscle.rawValue { return true }
        let near = [i - 1, i + 1].compactMap { j in loop ? (j + n) % n : (f.indices.contains(j) ? j : nil) }
        return near.contains { seen(t, f[$0]) }
    } }
}
func draw(_ m: Move) -> Drawn {
    var box = Box2(); let n = bozza ? 5 : m.frames
    func moment(_ m: Move, _ i: Int) -> Float { m.loop ? Float(i) / Float(n) : n == 1 ? 0 : 0.5 - 0.5 * cos(.pi * Float(i) / Float(n - 1)) }
    if n == 1 { let (_, b, p) = scene(m, 0); ext(b, p, m.cam, &box) } else { let k = max(12, min(40, m.frames)); for i in 0...k { let (_, b, p) = scene(m, Float(i) / Float(k)); ext(b, p, m.cam, &box) } }
    box.x0 -= 4; box.y0 -= 4; box.x1 += 4; box.y1 += 4
    if let (c, h) = m.focus { let q = m.cam.proj(c); box.x0 = q.x - h * 1.2; box.x1 = q.x + h * 1.2; box.y0 = q.y - h; box.y1 = q.y + h }
    let W = bozza ? 760 : 1200, cm = max(box.w, box.h * 1.2) / Float(W), w = Int(box.w / cm), h = Int(box.h / cm)
    var frames = [[Trac]](repeating: [], count: n); let gate = NSLock()
    let job: (Int) -> [Trac] = { i in
        var (k, b, p) = scene(m, moment(m, i)); b.sculpt(k)
        if m.id.hasSuffix("@lato") {      // di lato il disco vicino copre braccia e gambe: si vede solo quello lontano
func at(_ q: Prim) -> V3 { V3(q.a.x, q.a.y, q.a.z) }
            let near = p.prims.filter { q in q.kind == 2 && q.a.w > 11 && p.plateLabels.contains(q.label) && dot(at(q) - k.pelvis.o, m.cam.dir) < -25 }.map(at)
            p.prims.removeAll { q in q.kind == 2 && q.a.w > 5 && near.contains { length($0 - at(q)) < 9 } }
            // e il montante vicino della sbarra, con il suo piede
            func depth(_ q: Prim) -> Float { dot(at(q) - k.pelvis.o, m.cam.dir) }
            func post(_ q: Prim) -> Bool { q.kind == 3 && q.b.y > 45 && max(q.b.x, q.b.z) < 6 && depth(q) < -40 }
            if p.prims.contains(where: post) { p.prims.removeAll { q in post(q) || (q.kind == 3 && at(q).y < 12 && depth(q) < -40) } }
        }
        if m.id.hasPrefix("health_") {      // Salute: sagoma neutra, parlano gli organi
            b.cloths.removeAll { $0.id != Tone.shoe && $0.id != Tone.sole }
            for j in b.prims.indices { b.prims[j].label = 0 }
        }
        let hits = tracer.run(b, p, cam: m.cam, box: box, w: w, h: h)
        let l = Liner(w: w, h: h, cm: cm)
        var t = l.region(Kind.body.rawValue, hits) { $0.group >= 0 && $0.group < 12 }
        t += l.region(Kind.cloth.rawValue, hits) { $0.group >= 0 && $0.group < 12 && $0.face > 0 && $0.face != Tone.hair && $0.face != Tone.sole }
        t += l.region(Kind.hair.rawValue, hits) { $0.group == G.head && $0.face == Tone.hair }
        t += l.shade(hits)
        if !p.plateLabels.isEmpty { t += l.region(Kind.plate.rawValue, hits) { p.plateLabels.contains($0.group - 12) } }
        for mu in Mu.allCases where mu != .none { t += l.muscle(mu.rawValue, hits) }
        if m.id.hasPrefix("health_") {
            var q = Props(); q.prims = Organs(k).prims
            let in_ = tracer.run(b, q, cam: m.cam, box: box, w: w, h: h, body: false)
            for g in Organ.allCases { t += l.region(40 + UInt8(g.rawValue), in_, eps: 0.35) { $0.group == 12 + g.rawValue } }
            t += l.organs(in_)
        }
        t += l.lines(hits); t += l.cables(p.cables, hits, cam: m.cam, box: box)
        return t
    }
    let lanes = min(4, n); DispatchQueue.concurrentPerform(iterations: lanes) { a in for i in stride(from: a, to: n, by: lanes) { autoreleasepool { let t = job(i); gate.lock(); frames[i] = t; gate.unlock() } } }
    if n > 2 { frames = steady(frames, near: 2.5 / cm, loop: m.loop) }
    return Drawn(move: m, box: box, w: w, h: h, frames: frames)
}

// MARK: disegno di prova (stesse regole dell'app)
struct Ink { var line: CGColor, bg: CGColor, mu: CGColor, plate: CGColor, body: CGColor, cloth: CGColor, organ: CGColor }
func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
let light = Ink(line: hex(0x12151A), bg: hex(0xFFFFFF), mu: hex(0x2B52C4), plate: hex(0x12151A, 0.12), body: hex(0xFFFFFF, 0), cloth: hex(0x12151A, 0.07), organ: hex(0x87367B))
let dark = Ink(line: hex(0xF2F4F7), bg: hex(0x22262E), mu: hex(0x8FAEFF), plate: hex(0xF2F4F7, 0.16), body: hex(0xFFFFFF, 0), cloth: hex(0xF2F4F7, 0.10), organ: hex(0xE29DD5))
func paint(_ d: Drawn, _ f: Int, in c: CGContext, rect: CGRect, ink: Ink, lw: CGFloat, muscles: Bool) {
    let k = min(rect.width / CGFloat(d.w), rect.height / CGFloat(d.h))
    let ox = rect.midX - CGFloat(d.w) * k / 2, oy = rect.midY - CGFloat(d.h) * k / 2
    func path(_ ts: [Trac]) -> CGPath {
        let p = CGMutablePath()
        for t in ts { p.addLines(between: t.pts.map { CGPoint(x: ox + CGFloat($0.x) * k, y: oy + CGFloat($0.y) * k) }); if t.closed { p.closeSubpath() } }
        return p
    }
    let T = d.frames[f]
    func fill(_ kind: UInt8, _ col: CGColor) { let s = T.filter { $0.kind == kind }; if s.isEmpty { return }; c.addPath(path(s)); c.setFillColor(col); c.fillPath(using: .evenOdd) }
    fill(33, ink.cloth); fill(32, ink.cloth); fill(34, ink.line.copy(alpha: 0.82)!)
    if muscles {
        for m in d.move.secondary { fill(10 + UInt8(m.rawValue), ink.mu.copy(alpha: 0.28)!) }
        for m in d.move.primary { fill(10 + UInt8(m.rawValue), ink.mu.copy(alpha: 0.85)!) }
    }
    fill(30, ink.plate)
    for g in Organ.allCases { fill(40 + UInt8(g.rawValue), ink.organ.copy(alpha: [.cervello, .cuore, .polmoni].contains(g) ? 0.34 : 0.13)!) }
    c.setLineCap(.round); c.setLineJoin(.round); c.setStrokeColor(ink.line)
    for (kinds, g) in [([0, 2] as [UInt8], CGFloat(1)), ([1], 0.7), ([3], 0.5), ([50], 0.55)] {
        c.addPath(path(T.filter { kinds.contains($0.kind) })); c.setLineWidth(lw * g); c.strokePath()
    }
}
func ctx(_ w: Int, _ h: Int) -> CGContext {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1); return c
}
func save(_ c: CGContext, _ p: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: p) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
}

let bozza = args.contains("--bozza")
var list = (args.contains("--corpo") ? bodyMaps() : groupMoves).filter { only?.contains($0.id) ?? true }
if args.contains("--viste") {      // altri due angoli degli esercizi elencati in viste.txt: di lato, e di fronte o da dietro
    let f = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("viste.txt")
    // «id» da solo: di lato e dall'angolo opposto al principale. Con le viste accanto («id lato fronte») si disegnano solo quelle.
    let chosen = Dictionary(uniqueKeysWithValues: try! String(contentsOf: f, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map { r in
        let w = r.split(separator: " ").map(String.init); return (w[0], Array(w.dropFirst())) })
    list = list.filter { chosen[$0.id] != nil }.flatMap { m -> [Move] in
        let left = sin(rad(m.cam.az)) >= 0, all = ["lato": Cam(az: left ? 90 : 270, el: 4), "fronte": Cam(az: left ? 12 : 348, el: 8), "retro": Cam(az: left ? 168 : 192, el: 8)]
        let own = chosen[m.id]!
        return (own.isEmpty ? ["lato", cos(rad(m.cam.az)) >= 0 ? "retro" : "fronte"] : own).map { name in
            var v = m; v.id += "@" + name; v.cam = all[name]!; v.covers = []; return v
        }
    }
}
var problems: [String] = [], report = ""
do {
    var out = [Verdict](repeating: Verdict(), count: list.count); let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: list.count) { i in let v = judge(list[i]); lock.lock(); out[i] = v; lock.unlock() }
    for (m, v) in zip(list, out) {
        problems += v.bad
        report += "\n## \(m.title) (`\(m.id)`)\n\n\(v.bad.isEmpty ? "Superata" : "BOCCIATA") · copre: \(m.covers.joined(separator: ", ")) · fonte: \(m.note)\n\n| Esito | Criterio | Quando | Misura | Ammesso |\n| --- | --- | --- | --- | --- |\n" + v.rows.joined(separator: "\n") + "\n"
    }
    for (k, v) in Dictionary(grouping: list.map(\.id), by: { $0 }) where v.count > 1 { problems.append("id ripetuto: \(k)") }
}
if args.contains("--attraversa") {     // arti che entrano uno nell'altro: profondità massima in cm oltre il contatto (raggi medi)
    for m in list {
        var worst: [String: (Float, Float)] = [:]
        for i in 0...12 {
            let t = Float(i) / 12, o = observe(m, t)
            func probe(_ name: String, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float, _ g: Set<Int32>) {
                for j in 0...8 { let u = Float(j) / 8, d = lerp(ra, rb, u) - bodyDist(o.b, lerp(a, b, u), groups: g); if d > (worst[name]?.0 ?? 2.5) { worst[name] = (d, t) } }
            }
            for s: Float in [1, -1] {
                let l = o.s.leg(s), a = o.s.arm(s), side = s > 0 ? "sx" : "dx"
                let oth: Set<Int32> = s > 0 ? [G.tR, G.sR, G.shoeR] : [G.tL, G.sL, G.shoeL]
                probe("piede \(side) nell'altra gamba", l.foot.pt(V3(0, 0, 2)), l.foot.pt(V3(0, 13, 0)), 3.5, 2.5, oth)
                probe("stinco \(side) nell'altra gamba", l.kn, l.an, 5, 3.6, oth)
                probe("piede \(side) nel busto", l.foot.pt(V3(0, 0, 2)), l.foot.pt(V3(0, 13, 0)), 3.5, 2.5, [G.torso, G.head])
                probe("avambraccio \(side) nell'altro braccio", lerp(a.el, a.wr, 0.1), a.wr, 3.6, 2.6, s > 0 ? [G.uR, G.fR] : [G.uL, G.fL])
                probe("avambraccio \(side) in testa o gambe", lerp(a.el, a.wr, 0.1), a.wr, 3.6, 2.6, [G.head, G.tL, G.tR, G.sL, G.sR])
                probe("braccio \(side) in testa o gambe", lerp(a.sh, a.el, 0.4), a.el, 4.2, 3.8, [G.head, G.tL, G.tR, G.sL, G.sR])
            }
        }
        if !worst.isEmpty { print("\(m.id) · " + worst.sorted { $0.value.0 > $1.value.0 }.map { "\($0.key) \(String(format: "%.1f", $0.value.0)) (t \(String(format: "%.2f", $0.value.1)))" }.joined(separator: "; ")) }
    }
    exit(0)
}
if args.contains("--simmetria") {      // differenza massima fra sinistra e destra, in gradi: da leggere accanto al nome dell'esercizio
    for m in list {
        let o = (0...12).map { observe(m, Float($0) / 12) }
        func d(_ f: (O, Float) -> Float) -> Float { o.map { abs(f($0, 1) - f($0, -1)) }.max()! }
        let v = [("gomito", d { $0.elbow($1) }), ("braccio", d { $0.armLift($1) }), ("ginocchio", d { $0.knee($1) }), ("anca", d { $0.hip($1) })].filter { $0.1 > 3 }
        if !v.isEmpty { print("\(m.id) · \(m.title) · " + v.map { "\($0.0) \(Int($0.1))" }.joined(separator: ", ")) }
    }
    exit(0)
}
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
try! report.write(toFile: "\(outDir)/criteri.md", atomically: true, encoding: .utf8)
if args.contains("--misure") { print(report); print(problems.isEmpty ? "controlli: nessun errore" : "controlli:\n" + problems.joined(separator: "\n")); exit(problems.isEmpty ? 0 : 1) }
let t0 = Date()
let drawn = list.map { m in autoreleasepool { draw(m) } }     // senza, la memoria dei fotogrammi resta occupata fino alla fine
print("tracciati: \(drawn.reduce(0) { $0 + $1.frames.count }) fotogrammi in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
print("punti per fotogramma: \(drawn.map { $0.frames.map { $0.reduce(0) { $0 + $1.pts.count } }.reduce(0, +) / $0.frames.count })")
print(problems.isEmpty ? "controlli: nessun errore" : "controlli:\n" + problems.joined(separator: "\n"))
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

// tracciati per l'app: solo se tutti i criteri sono superati
if args.contains("--pacco") { if !problems.isEmpty && !args.contains("--corpo") { print(problems.joined(separator: "\n")); exit(1) }; writePart(drawn, to: "\(outDir)/part.bin")
    for d in drawn {      // tavola piccola per riguardare ogni figura: inizio, metà, fine
        let n = d.frames.count, c = ctx(900, 330); c.setFillColor(light.bg); c.fill(CGRect(x: 0, y: 0, width: 900, height: 330))
        for (i, f) in [0, (n - 1) / 2, n - 1].enumerated() { paint(d, f, in: c, rect: CGRect(x: i * 300 + 8, y: 8, width: 284, height: 314), ink: light, lw: 1.7, muscles: true) }
        save(c, "\(outDir)/\(d.move.id).png")
    }
    exit(0) }

// tavola grande per giudicare il disegno: inizio, metà e fine, chiaro sopra e scuro sotto
if args.contains("--grande") {
    for d in drawn {
        let n = d.frames.count, times = n == 1 ? [0] : [0, (n - 1) / 2, n - 1], cw = 760, ch = 820, c = ctx(cw * times.count, ch * 2)
        for (r, ink) in [light, dark].enumerated() {
            c.setFillColor(ink.bg); c.fill(CGRect(x: 0, y: r * ch, width: cw * times.count, height: ch))
            for (i, f) in times.enumerated() { paint(d, f, in: c, rect: CGRect(x: i * cw + 20, y: r * ch + 20, width: cw - 40, height: ch - 40), ink: ink, lw: 3.2, muscles: true) }
        }
        save(c, "\(outDir)/\(d.move.id)-grande.png")
    }
    exit(0)
}

// striscia di ogni esercizio: cinque momenti, più 64 e 44 pt
for d in drawn { for (name, ink) in bozza ? [("chiaro", light)] : [("chiaro", light), ("scuro", dark)] {
    let cw = 420, ch = 380, c = ctx(cw * 5 + 230, ch); c.setFillColor(ink.bg); c.fill(CGRect(x: 0, y: 0, width: cw * 5 + 230, height: ch))
    for i in 0..<5 { paint(d, (d.frames.count - 1) * i / 4, in: c, rect: CGRect(x: i * cw + 12, y: 12, width: cw - 24, height: ch - 24), ink: ink, lw: 2.6, muscles: true) }
    let rf = Int(d.move.rest * Float(d.frames.count - 1))
    paint(d, rf, in: c, rect: CGRect(x: 5 * cw + 20, y: 20, width: 192, height: 160), ink: ink, lw: 2.6, muscles: false)
    paint(d, rf, in: c, rect: CGRect(x: 5 * cw + 20, y: 220, width: 132, height: 110), ink: ink, lw: 2.2, muscles: false)
    save(c, "\(outDir)/\(d.move.id)-\(name).png")
} }
// filmato in chiaro (30 fotogrammi al secondo, da inizio a fine e ritorno); i fotogrammi temporanei si cancellano da soli
if args.contains("--film") {
    for d in drawn {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wellcraft-film-\(d.move.id)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let n = d.frames.count, seq = d.move.loop ? Array(0..<n) + Array(0..<n) : Array(repeating: 0, count: 8) + Array(0..<n) + Array(repeating: n - 1, count: 8) + (d.move.oneWay ? Array(repeating: n - 1, count: 20) : (0..<n).reversed())
        for (i, f) in seq.enumerated() {
            let c = ctx(600, 500); c.setFillColor(light.bg); c.fill(CGRect(x: 0, y: 0, width: 600, height: 500))
            paint(d, f, in: c, rect: CGRect(x: 25, y: 25, width: 550, height: 450), ink: light, lw: 2.8, muscles: true)
            save(c, dir.path + String(format: "/%03d.png", i))
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["ffmpeg", "-y", "-v", "error", "-framerate", "30", "-i", dir.path + "/%03d.png", "-filter_complex", "split[a][b];[a]palettegen=max_colors=48[p];[b][p]paletteuse=dither=none", "-loop", "0", "\(outDir)/\(d.move.id).gif"]
        try? p.run(); p.waitUntilExit()
    }
}
