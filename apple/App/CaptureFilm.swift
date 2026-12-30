#if DEBUG && os(iOS)
import UIKit

/// Solo nelle prove: `--pellicola <cartella>/<nome>` scorre la pagina aperta e ne salva una fotografia per schermata.
@MainActor enum CaptureFilm {
    static func start() {
        guard let base = CraftLaunch.value("--pellicola") else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            var shot = 0
            func save() {
                let image = UIGraphicsImageRenderer(bounds: w.bounds, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 2; return f }()).image { _ in w.drawHierarchy(in: w.bounds, afterScreenUpdates: true) }
                shot += 1; try? image.pngData()?.write(to: URL(fileURLWithPath: "\(base)-\(shot).png"))
            }
            save()
            while shot < 14, let s = page(w) {
                let end = s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height, next = min(end, s.contentOffset.y + s.bounds.height * 0.62)
                guard next > s.contentOffset.y + 2 else { break }
                s.setContentOffset(CGPoint(x: s.contentOffset.x, y: next), animated: false)
                try? await Task.sleep(nanoseconds: 900_000_000); save()
            }
            try? "fatto".write(toFile: base + ".txt", atomically: true, encoding: .utf8)
        }
    }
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
