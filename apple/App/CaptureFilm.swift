#if DEBUG && os(iOS)
import UIKit

/// Solo nelle prove: `--pellicola <cartella>/<nome>` scorre la pagina aperta e ne salva una fotografia per schermata.
@MainActor enum CaptureFilm {
    static func start() {
        guard let base = CraftLaunch.value("--pellicola") else { return }
        Task { @MainActor in
            #if !WC_STORE
            if let m = CraftLaunch.value("--modulo"), let s = sheet(m) { try? await Task.sleep(nanoseconds: 1_200_000_000); HealthSpot.shared.adding = s }
            #endif
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            var shot = 0
            func save() {
                let image = UIGraphicsImageRenderer(bounds: w.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 2; return f }()).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                shot += 1; try? image.pngData()?.write(to: URL(fileURLWithPath: "\(base)-\(shot).png"))
            }
            /// `--pellicola-schermo`: la foto la fa chi ha lanciato l'app, con ora e batteria. Trova `<base>-<n>.chiedi` e lo toglie a foto fatta.
            func take() async {
                guard CraftLaunch.args.contains("--pellicola-schermo") else { return save() }
                shot += 1; let ask = "\(base)-\(shot).chiedi"; try? "foto".write(toFile: ask, atomically: true, encoding: .utf8)
                for _ in 0..<100 where FileManager.default.fileExists(atPath: ask) { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            await take()
            while shot < 14, let s = page(w) {
                let end = s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height, next = min(end, s.contentOffset.y + s.bounds.height * 0.62)
                guard next > s.contentOffset.y + 2 else { break }
                s.setContentOffset(CGPoint(x: s.contentOffset.x, y: next), animated: false)
                try? await Task.sleep(nanoseconds: 900_000_000); await take()
            }
            try? "fatto".write(toFile: base + ".txt", atomically: true, encoding: .utf8)
        }
    }
    #if !WC_STORE
    /// `--modulo <nome>`: un modulo di Salute, che si apre dentro la pagina e non ha una schermata sua.
    private static func sheet(_ m: String) -> HealthSheet? {
        switch m {
        case "misura": return .measure("", 0, night: nil)
        case "esame": return .lab(0, nil)
        case "visita": return .visit(0)
        case "scadenza": return .deadline(0)
        case "nota": return .note(0)
        case "documento": return .document(0, nil, visit: nil)
        case "farmaco": return .medicine(0)
        case "dite": return .about(0)
        case "composizione": return .reading(0)
        case "dosi": return .doses(0)
        default: return HealthList(rawValue: m).map { .all($0) }
        }
    }
    #endif
    /// L'elenco verticale più grande davvero in vista.
    private static func page(_ w: UIWindow) -> UIScrollView? {
        var all: [UIScrollView] = []
        func walk(_ v: UIView) { if v.isHidden || v.alpha == 0 { return }; if let s = v as? UIScrollView { all.append(s) }; v.subviews.forEach(walk) }
        walk(w)
        return all.filter { s in
            let r = s.convert(s.bounds, to: w)
            return s.contentSize.height + s.adjustedContentInset.bottom > s.bounds.height + 2 && r.midX > 0 && r.midX < w.bounds.width && s.contentSize.width <= s.bounds.width + 2
        }.max { $0.bounds.height < $1.bounds.height }
    }
}
#endif
