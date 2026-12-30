import SwiftUI

// Figure degli esercizi: tracciati calcolati in `scripts/figure/studio` e letti da `figure.bin`.
// L'app non calcola pose: legge linee già pronte, un fotogramma alla volta.
//
// Un esercizio ha una figura solo se quella figura mostra proprio lui (elenco `names`, scritto insieme ai disegni).
// Altrimenti si vede il corpo con il muscolo in tinta: mai l'esecuzione di un altro esercizio.

/// Aree di una figura. I codici sono gli stessi dello studio.
enum FigKind {
    static let line: UInt8 = 0, detail: UInt8 = 1, cable: UInt8 = 2, groove: UInt8 = 3
    static let plate: UInt8 = 30, body: UInt8 = 31, cloth: UInt8 = 32, shade: UInt8 = 33, hair: UInt8 = 34, organs: UInt8 = 50
    static func muscle(_ name: String) -> UInt8? {
        ["petto": 11, "addome": 12, "schiena": 13, "spalle": 14, "bicipiti": 15, "tricipiti": 16, "quadricipiti": 17, "femorali": 18, "glutei": 19, "polpacci": 20][
            name.trimmingCharacters(in: .whitespaces).lowercased()]
    }
}

/// Un fotogramma: un tracciato per area, nelle coordinate della figura.
struct FigFrame { var paths: [UInt8: Path] = [:] }

struct FigInfo: Decodable {
    let id: String
    let offset: Int, bytes: Int
    let width: Int, height: Int
    let frames: Int, rest: Int
    let loop: Bool
    let oneWay: Bool?
    let hold: Double?      // secondi di tenuta alla fine (stretching)
    let left: Bool?        // lato disegnato, dove conta: vero = sinistro
    let seconds: Double
}

final class FigureStore: @unchecked Sendable {
    static let shared = FigureStore(url: Bundle.main.url(forResource: "figure", withExtension: "bin"))

    private struct Index: Decodable { let figures: [FigInfo]; let names: [String: Int] }
    private let data: Data
    private let base: Int
    private let figures: [FigInfo]
    private let names: [String: Int]
    private let ids: [String: Int]
    private let lock = NSLock()
    private var still: [Int: FigFrame] = [:]
    private let moving = NSCache<NSNumber, Box>()
    private final class Box { let frames: [FigFrame]; init(_ f: [FigFrame]) { frames = f } }

    init(url: URL?) {
        moving.countLimit = 4
        guard let url, let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 8, d.prefix(4) == Data("WCF1".utf8),
              let i = try? JSONDecoder().decode(Index.self, from: d.subdata(in: 8..<8 + Self.u32(d, 4))) else {
            data = Data(); base = 0; figures = []; names = [:]; ids = [:]; return
        }
        data = d; base = 8 + Self.u32(d, 4); figures = i.figures; names = i.names
        ids = Dictionary(i.figures.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "it_IT")).lowercased()
            .replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespaces)
    }
    /// La figura che mostra esattamente questo esercizio, se esiste.
    func figure(named name: String) -> Int? { names[Self.norm(name)] }
    func figure(id: String) -> Int? { ids[id] }
    func info(_ i: Int) -> FigInfo { figures[i] }
    /// Le altre viste della stessa esecuzione, se ci sono: «lato», «fronte», «retro».
    func views(_ i: Int) -> [String] { ["lato", "fronte", "retro"].filter { ids[figures[i].id + "@" + $0] != nil } }
    func view(_ i: Int, _ name: String) -> Int? { ids[figures[i].id + "@" + name] }
    var count: Int { figures.count }
    var allNames: [String: Int] { names }

    /// Il fotogramma da ferma (resta in memoria: serve a ogni riga degli elenchi).
    func rest(_ i: Int) -> FigFrame {
        lock.lock(); let hit = still[i]; lock.unlock()
        if let hit { return hit }
        let f = decode(i, only: figures[i].rest).first ?? FigFrame()
        lock.lock(); still[i] = f; lock.unlock()
        return f
    }
    /// Tutti i fotogrammi (in memoria solo per le ultime figure animate).
    func all(_ i: Int) -> [FigFrame] {
        if let b = moving.object(forKey: NSNumber(value: i)) { return b.frames }
        let f = decode(i, only: nil); moving.setObject(Box(f), forKey: NSNumber(value: i)); return f
    }

    private static func u32(_ d: Data, _ o: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[d.startIndex + o + $1]) << (8 * $1) } }

    private func decode(_ i: Int, only: Int?) -> [FigFrame] {
        let g = figures[i]
        guard let raw = try? (data.subdata(in: base + g.offset..<base + g.offset + g.bytes) as NSData).decompressed(using: .lzfse) as Data else { return [] }
        return raw.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            func at(_ n: Int) -> Int { (0..<4).reduce(0) { $0 | Int(p[n * 4 + $1]) << (8 * $1) } }
            var out: [FigFrame] = []
            for f in only.map({ $0...$0 }) ?? 0...(g.frames - 1) {
                var o = at(f)
                func varint() -> Int { var v = 0, s = 0; while o < p.count { let b = Int(p[o]); o += 1; v |= (b & 127) << s; if b < 128 { break }; s += 7 }; return v }
                func delta() -> Int { let v = varint(); return (v >> 1) ^ -(v & 1) }
                var frame = FigFrame()
                for _ in 0..<varint() {
                    let head = varint(), n = varint(); var x = varint(), y = varint()
                    var pts = [CGPoint(x: x, y: y)]; pts.reserveCapacity(n)
                    for _ in 1..<max(n, 1) { x += delta(); y += delta(); pts.append(CGPoint(x: x, y: y)) }
                    frame.paths[UInt8(head >> 1), default: Path()].addLines(pts)
                    if head & 1 == 1 { frame.paths[UInt8(head >> 1)]?.closeSubpath() }
                }
                out.append(frame)
            }
            return out
        }
    }
}
