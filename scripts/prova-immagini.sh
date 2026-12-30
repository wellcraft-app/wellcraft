#!/bin/sh
# Prova di ImageClean.swift con immagini inventate, in una cartella temporanea.
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'S'
import CoreGraphics
import Foundation
import ImageIO
var bad = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "OK  " : "NO  ") + what); if !ok { bad += 1 } }
func make(_ type: String, frames: Int = 1) -> Data? {
    let g = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    g.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); g.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
    let out = NSMutableData()
    guard let d = CGImageDestinationCreateWithData(out, type as CFString, frames, nil) else { return nil }
    let p: [CFString: Any] = [kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 12.5, kCGImagePropertyGPSLongitudeRef: "E"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05", kCGImagePropertyExifLensModel: "Lente inventata"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Marca inventata", kCGImagePropertyTIFFModel: "Modello inventato", kCGImagePropertyTIFFOrientation: 6]]
    for _ in 0..<frames { CGImageDestinationAddImage(d, g.makeImage()!, p as CFDictionary) }
    return CGImageDestinationFinalize(d) ? out as Data : nil
}
func props(_ d: Data) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(d as CFData, nil)!, 0, nil) as! [CFString: Any] }
for (t, name) in [("public.jpeg", "JPEG"), ("public.heic", "HEIC"), ("public.tiff", "TIFF"), ("public.png", "PNG")] {
    guard let d = make(t) else { check(false, "\(name): immagine di prova"); continue }
    check(!ImageClean.isClean(d), "\(name): l'immagine di prova ha i metadati")
    let o = ImageClean.stripped(d)
    check(o != nil && ImageClean.isClean(o!), "\(name): ripulita")
    if let o {
        check((props(o)[kCGImagePropertyOrientation] as? Int) == 6, "\(name): resta diritta")
        let raw = String(decoding: o, as: UTF8.self)
        check(!raw.contains("inventat") && !raw.contains("2026:01:02"), "\(name): niente nemmeno nei byte")
    }
}
check(ImageClean.stripped(Data("%PDF-1.4 inventato".utf8)) == nil, "un file che non è un'immagine non si tocca")
check(ImageClean.stripped(make("public.tiff", frames: 2)!) == nil, "più pagine: non si tocca")
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let f = dir.appendingPathComponent("a.jpg"), src = make("public.jpeg")!
try! src.write(to: f)
let s = ImageClean.shareable(f)
check(s != f && ImageClean.isClean(try! Data(contentsOf: s)) && (try! Data(contentsOf: f)) == src, "condividere usa una copia ripulita, l'originale resta")
try? FileManager.default.removeItem(at: s.deletingLastPathComponent())
check(ImageClean.clean(fileAt: f) && ImageClean.isClean(try! Data(contentsOf: f)) && ImageClean.shareable(f) == f, "il file importato si ripulisce")
let p = dir.appendingPathComponent("b.pdf"); try! Data("pdf".utf8).write(to: p)
check(!ImageClean.clean(fileAt: p) && (try! Data(contentsOf: p)) == Data("pdf".utf8), "un PDF resta uguale")
exit(bad == 0 ? 0 : 1)
S
swiftc -o "$T/prova" apple/App/ImageClean.swift "$T/main.swift"
"$T/prova" "$T"
