import SwiftUI

/// Una foto dal disco e una vista di sistema, su Mac e su iPhone.
enum DeskPhoto {
    static func read(_ url: URL) -> Image? {
        #if os(macOS)
        return NSImage(contentsOf: url).map { Image(nsImage: $0) }
        #else
        return UIImage(contentsOfFile: url.path).map { Image(uiImage: $0) }
        #endif
    }
    #if os(macOS)
    static func image(_ i: NSImage) -> Image { Image(nsImage: i) }
    #else
    static func image(_ i: UIImage) -> Image { Image(uiImage: i) }
    #endif
}
#if os(macOS)
typealias DeskRepresentable = NSViewRepresentable
#else
typealias DeskRepresentable = UIViewRepresentable
#endif
/// L'app si chiude: sul telefono quando va in secondo piano, perché dopo il sistema può chiuderla senza avvisare.
enum DeskQuit {
    #if os(macOS)
    static let name = NSApplication.willTerminateNotification
    #else
    static let name = UIApplication.didEnterBackgroundNotification
    #endif
}
/// Il file fuori dall'app: nel Finder, o nel foglio di condivisione.
struct DeskReveal: View {
    let file: URL
    var body: some View {
        #if os(macOS)
        Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        #else
        Button("Condividi") { HealthSharing.present([file]) { _, _ in } }
        #endif
    }
}
extension View {
    /// Esc. Sul telefono non c'è un tasto: chiude il comando sullo schermo.
    @ViewBuilder func deskEscape(perform run: (() -> Void)?) -> some View {
        #if os(macOS)
        onExitCommand(perform: run)
        #else
        self
        #endif
    }
    func deskEscape(_ run: @escaping () -> Void) -> some View { deskEscape(perform: run) }
}
extension DeskPhoto {
    static func pixels(_ url: URL) -> CGImage? {
        #if os(macOS)
        return NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return UIImage(contentsOfFile: url.path)?.cgImage
        #endif
    }
}
extension View {
    @ViewBuilder func deskDate() -> some View {
        #if os(macOS)
        datePickerStyle(.field)
        #else
        datePickerStyle(.compact)
        #endif
    }
    @ViewBuilder func deskInset() -> some View {
        #if os(macOS)
        listStyle(.inset)
        #else
        listStyle(.plain)
        #endif
    }
}
