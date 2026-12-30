#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

// Aprire, scegliere e salvare un file dalle pagine condivise con il Mac: qui passano dai pannelli di iOS.

@MainActor enum PhoneFiles {
    static var top: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var c = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let next = c?.presentedViewController { c = next }
        return c
    }
    private static var keep: NSObject?

    /// I file scelti, leggibili finché `done` non finisce. Una cartella non si copia: si legge dov'è.
    static func pick(_ types: [UTType], many: Bool = false, done: @escaping ([URL]) -> Void) {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: !types.contains(.folder)), d = Pick(done)
        p.allowsMultipleSelection = many; p.delegate = d; keep = d
        top?.present(p, animated: true)
    }
    private final class Pick: NSObject, UIDocumentPickerDelegate {
        let done: ([URL]) -> Void
        init(_ done: @escaping ([URL]) -> Void) { self.done = done }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
            done(urls)
            opened.forEach { $0.stopAccessingSecurityScopedResource() }
        }
    }
    static func preview(_ url: URL) {
        let q = QLPreviewController(), d = Look(url); q.dataSource = d; keep = d
        top?.present(q, animated: true)
    }
    private final class Look: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in c: QLPreviewController) -> Int { 1 }
        func previewController(_ c: QLPreviewController, previewItemAt i: Int) -> QLPreviewItem { url as NSURL }
    }
    /// «Salva su File», AirDrop o un'altra app: lo decide la persona.
    static func share(_ data: Data, name: String) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true), url = dir.appendingPathComponent((name as NSString).lastPathComponent)
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil, (try? data.write(to: url, options: .completeFileProtection)) != nil else { return nil }
        HealthSharing.present([url]) { _, _ in try? FileManager.default.removeItem(at: dir) }
        return url
    }
}

/// Apre una foto o un documento nell'anteprima di sistema.
@MainActor func macOpen(_ file: URL) { if DataFiles.viewable(file) { PhoneFiles.preview(file) } else { HealthSharing.present([file]) { _, _ in } } }
@MainActor func macSave(_ data: Data, name: String, type: UTType) -> URL? { PhoneFiles.share(data, name: name) }
#endif
