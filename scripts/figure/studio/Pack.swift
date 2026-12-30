import Foundation
import simd

// Impacchettamento: ogni gruppo scrive un file `<gruppo>.part` (JSON + blocchi); `scripts/figure/unisci.swift` li unisce in `figure.bin`.
// Fotogramma: numero di tracciati, poi per ciascuno codice·2+chiuso, numero di punti, primo punto, differenze (varint a zigzag). Tutto in LZFSE.

struct PartInfo: Codable { var id: String, title: String, covers: [String], offset: Int, bytes: Int, width: Int, height: Int, frames: Int, rest: Int, loop: Bool, oneWay: Bool, seconds: Double }

func encode(_ d: Drawn, grid: Float = 1000) -> (Data, Int, Int) {
    let k = grid / Float(max(d.w, d.h)); var body = Data(), offs: [Int] = []
    func vi(_ v: Int) { var v = v; while v > 127 { body.append(UInt8(v & 127 | 128)); v >>= 7 }; body.append(UInt8(v)) }
    func zz(_ v: Int) { vi((v << 1) ^ (v >> (Int.bitWidth - 1))) }
    for f in d.frames {
        offs.append(body.count)
        let ts = f.filter { ($0.kind != Kind.body.rawValue || d.move.id.hasPrefix("health_")) && $0.pts.count > 1 }
        vi(ts.count)
        for t in ts {
            var p: [SIMD2<Int>] = []
            for q in t.pts { let v = SIMD2(Int((q.x * k).rounded()), Int((q.y * k).rounded())); let c = SIMD2(max(0, v.x), max(0, v.y)); if p.last != c { p.append(c) } }
            if p.count == 1 { p.append(p[0]) }
            vi(Int(t.kind) * 2 + (t.closed ? 1 : 0)); vi(p.count); vi(p[0].x); vi(p[0].y)
            for i in 1..<p.count { zz(p[i].x - p[i - 1].x); zz(p[i].y - p[i - 1].y) }
        }
    }
    var head = Data(); for o in offs { let v = UInt32(o + offs.count * 4); for s in 0..<4 { head.append(UInt8((v >> (8 * UInt32(s))) & 255)) } }
    return (try! ((head + body) as NSData).compressed(using: .lzfse) as Data, Int((Float(d.w) * k).rounded()), Int((Float(d.h) * k).rounded()))
}
func writePart(_ list: [Drawn], to path: String) {
    var infos: [PartInfo] = [], blob = Data()
    for d in list {
        let (z, w, h) = encode(d), m = d.move
        infos.append(PartInfo(id: m.id, title: m.title, covers: m.covers, offset: blob.count, bytes: z.count, width: w, height: h, frames: d.frames.count,
                              rest: Int((m.rest * Float(d.frames.count - 1)).rounded()), loop: m.loop, oneWay: m.oneWay, seconds: m.seconds ?? (m.loop ? 1 : 1.35)))
        blob.append(z)
    }
    let j = try! JSONEncoder().encode(infos); var out = Data(); let n = UInt32(j.count); for s in 0..<4 { out.append(UInt8((n >> (8 * UInt32(s))) & 255)) }
    try! (out + j + blob).write(to: URL(fileURLWithPath: path))
}

/// Corpo in piedi per le mappe dei muscoli.
func bodyMaps() -> [Move] {
    func still(_ id: String, _ az: Float) -> Move {
        Move(id: id, title: id, cam: Cam(az: az, el: 0), frames: 1, pose: { _ in
            var p = Pose(); p.stand(half: 11, out: 10, soft: 0.3)
            p.arms { s in .fkOpen(dirS(2, out: 17, side: s), dirS(7, out: 13, side: s), dirS(9, out: 9, side: s)) }
            p.grips { s in V3(s * 0.8, 0, -0.6) }
            return p
        })
    }
    return [still("body_front", 0), still("body_back", 180), still("health_front", 0)]
}
