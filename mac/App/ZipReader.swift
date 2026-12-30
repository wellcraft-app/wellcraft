#if os(macOS)
import Foundation
import Compression

/// Legge i file dentro uno ZIP scelto dalla persona. Un archivio non è fidato: qui si leggono solo byte, in memoria.
/// Niente percorsi (si tiene l'ultimo nome), niente collegamenti, niente archivi dentro archivi, niente password, limiti su numero e peso.
enum ZipReader {
    static let most = 300, each = 40_000_000, total = 400_000_000, whole = 500_000_000
    enum Trouble: Error { case broken, tooMany, tooBig, locked }
    struct Entry { let name: String; let method: Int, packed: Int, size: Int, crc: UInt32, at: Int }

    /// I file dell'archivio, uno per volta: `each` dice se si vuole quel nome, `take` riceve il contenuto. Un file rotto non ferma gli altri.
    static func read(_ url: URL, wants: (String) -> Bool, take: (String, Data) -> Void, broken: (String) -> Void) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= whole else { throw Trouble.tooBig }
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        let list = try entries(d)
        var sum = 0
        for e in list where wants(e.name) {
            sum += e.size
            guard e.size <= each, sum <= total else { throw Trouble.tooBig }
        }
        for e in list where wants(e.name) {
            autoreleasepool { if let x = content(d, e) { take(e.name, x) } else { broken(e.name) } }
        }
    }

    static func entries(_ d: Data) throws -> [Entry] {
        func u16(_ i: Int) throws -> Int { guard i >= 0, i + 2 <= d.count else { throw Trouble.broken }; return Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
        func u32(_ i: Int) throws -> Int { try u16(i) | u16(i + 2) << 16 }
        // La fine dell'elenco si cerca dal fondo: può esserci un commento, al massimo di 65.535 byte.
        var end = -1, i = d.count - 22
        while i >= max(0, d.count - 65_557) { if try u32(i) == 0x0605_4b50 { end = i; break }; i -= 1 }
        guard end >= 0 else { throw Trouble.broken }
        let count = try u16(end + 10), start = try u32(end + 16)
        // I formati a 64 bit e in più dischi non servono per dei referti.
        guard count != 0xFFFF, start != 0xFFFF_FFFF, try u16(end + 4) == 0 else { throw Trouble.broken }
        guard count <= most * 4 else { throw Trouble.tooMany }
        var out: [Entry] = [], at = start
        for _ in 0..<count {
            guard try u32(at) == 0x0201_4b50 else { throw Trouble.broken }
            let flags = try u16(at + 8), method = try u16(at + 10), n = try u16(at + 28)
            let packed = try u32(at + 20), size = try u32(at + 24), mode = try u32(at + 38) >> 16, local = try u32(at + 42), crc = try u32(at + 16)
            guard at + 46 + n <= d.count else { throw Trouble.broken }
            let raw = d.subdata(in: d.startIndex + at + 46 ..< d.startIndex + at + 46 + n)
            let full = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .windowsCP1252) ?? ""
            at += 46 + n + (try u16(at + 30)) + (try u16(at + 32))
            let link = mode & 0o170000 == 0o120000, name = full.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
            // Cartelle, collegamenti e file nascosti non sono documenti.
            if full.hasSuffix("/") || full.hasSuffix("\\") || link || full.hasPrefix("__MACOSX") || name.hasPrefix(".") || DataFiles.safeName(name) == nil { continue }
            guard flags & 1 == 0 else { throw Trouble.locked }
            guard try u32(local) == 0x0403_4b50 else { throw Trouble.broken }
            let body = local + 30 + (try u16(local + 26)) + (try u16(local + 28))
            guard body + packed <= d.count else { throw Trouble.broken }
            out.append(Entry(name: name, method: method, packed: packed, size: size, crc: UInt32(truncatingIfNeeded: crc), at: body))
        }
        guard out.count <= most else { throw Trouble.tooMany }
        return out
    }
    /// `nil` se il contenuto non corrisponde a ciò che l'archivio dichiara: dimensione, impronta o compressione.
    static func content(_ d: Data, _ e: Entry) -> Data? {
        let raw = d.subdata(in: d.startIndex + e.at ..< d.startIndex + e.at + e.packed), out: Data
        switch e.method {
        case 0: out = raw
        case 8:
            guard e.size > 0 else { return Data() }
            // Un byte in più di quanto dichiarato: se si riempie, l'archivio mente e non si continua.
            var buffer = Data(count: e.size + 1)
            let n = buffer.withUnsafeMutableBytes { b in raw.withUnsafeBytes { r in
                r.count == 0 ? 0 : compression_decode_buffer(b.bindMemory(to: UInt8.self).baseAddress!, e.size + 1, r.bindMemory(to: UInt8.self).baseAddress!, r.count, nil, COMPRESSION_ZLIB)
            } }
            guard n == e.size else { return nil }
            out = buffer.prefix(n)
        default: return nil
        }
        return out.count == e.size && crc(out) == e.crc ? Data(out) : nil
    }
    private static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc(_ d: Data) -> UInt32 { ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }
}
#endif
