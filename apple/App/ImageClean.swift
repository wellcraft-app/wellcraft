import Foundation
import ImageIO

// Toglie dalle immagini posizione, data e modello del telefono.
// Solo Foundation e ImageIO: si prova da solo con `scripts/prova-immagini.sh`, su immagini inventate.

enum ImageClean {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff"]

    /// L'immagine senza metadati, diritta come prima. `nil` se non è un'immagine singola che si sa riscrivere:
    /// chi chiama tiene l'originale.
    static func stripped(_ data: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) == 1, let type = CGImageSourceGetType(src),
              let before = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return nil }
        let orientation = (before[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard let out = copied(src, type, orientation) ?? redrawn(src, type, orientation), isClean(out),
              let s = CGImageSourceCreateWithData(out as CFData, nil), let after = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              after[kCGImagePropertyPixelWidth] as? Int == before[kCGImagePropertyPixelWidth] as? Int,
              after[kCGImagePropertyPixelHeight] as? Int == before[kCGImagePropertyPixelHeight] as? Int,
              (after[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1 == orientation else { return nil }
        return out
    }

    /// Nessuna posizione, data di scatto, marca, modello o numero di serie, in nessuna delle immagini del file.
    static func isClean(_ data: Data) -> Bool {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(s) > 0 else { return false }
        return (0..<CGImageSourceGetCount(s)).allSatisfy { isClean(s, $0) }
    }
    private static func isClean(_ s: CGImageSource, _ i: Int) -> Bool {
        guard let p = CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any] else { return false }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        return p[kCGImagePropertyGPSDictionary] == nil && p[kCGImagePropertyMakerAppleDictionary] == nil
            && exif[kCGImagePropertyExifDateTimeOriginal] == nil && exif[kCGImagePropertyExifDateTimeDigitized] == nil
            && exif[kCGImagePropertyExifLensModel] == nil && exif[kCGImagePropertyExifBodySerialNumber] == nil
            && tiff[kCGImagePropertyTIFFMake] == nil && tiff[kCGImagePropertyTIFFModel] == nil && tiff[kCGImagePropertyTIFFDateTime] == nil
    }

    /// Senza ricomprimere: cambiano solo i metadati (JPEG, PNG, TIFF).
    private static func copied(_ src: CGImageSource, _ type: CFString, _ orientation: Int) -> Data? {
        let meta = CGImageMetadataCreateMutable()
        CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, orientation as CFNumber)
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, type, 1, nil),
              CGImageDestinationCopyImageSource(dst, src, [kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: false] as CFDictionary, nil),
              isClean(out as Data) else { return nil }
        return out as Data
    }

    /// Ricomprimendo, per i formati dove non si può (HEIC).
    private static func redrawn(_ src: CGImageSource, _ type: CFString, _ orientation: Int) -> Data? {
        let out = NSMutableData()
        guard let img = CGImageSourceCreateImageAtIndex(src, 0, nil), let dst = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImagePropertyOrientation: orientation, kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }

    /// Ripulisce un file appena copiato nella cartella dell'app. Se non si può, il file resta com'era.
    @discardableResult
    static func clean(fileAt url: URL) -> Bool {
        guard extensions.contains(url.pathExtension.lowercased()), let data = try? Data(contentsOf: url), let out = stripped(data) else { return false }
        return (try? out.write(to: url, options: .atomic)) != nil
    }

    /// Un'immagine, di qualunque formato, che porta ancora quei dati: prima di condividerla si chiede.
    static func tells(_ url: URL) -> Bool {
        guard url.isFileURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe), let s = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(s) as String?, type != "com.adobe.pdf", CGImageSourceGetCount(s) > 0 else { return false }
        return !isClean(data)
    }

    /// Per condividere un'immagine già salvata: una copia ripulita nella cartella temporanea. L'originale non cambia.
    static func shareable(_ url: URL) -> URL {
        guard url.isFileURL, extensions.contains(url.pathExtension.lowercased()), let data = try? Data(contentsOf: url), !isClean(data), let out = stripped(data) else { return url }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wellcraft-condividi-" + UUID().uuidString, isDirectory: true)
        let copy = dir.appendingPathComponent(url.lastPathComponent)
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil,
              (try? out.write(to: copy, options: .atomic)) != nil else { return url }
        return copy
    }
}
