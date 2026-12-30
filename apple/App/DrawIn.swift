import SwiftUI

// I widget si disegnano una volta, quando la pagina si apre: anelli che si riempiono, barre che crescono,
// grafici che si scoprono da sinistra, quadretti che si accendono. Dopo restano fermi: un dato che cambia non rifà il disegno.
// Con «Riduci movimento» e nelle catture sono già completi. I valori scritti e letti da VoiceOver sono sempre quelli veri.

extension CraftMotion {
    static func drawing(_ delay: Double = 0) -> Animation? { off || reduced ? nil : .easeOut(duration: 0.7).delay(delay) }
}

/// Fa partire il disegno la prima volta che la vista è davvero sullo schermo: nelle pagine lunghe chi sta sotto aspetta il suo turno.
private struct DrawStart: ViewModifier {
    @Binding var drawn: Bool
    let delay: Double
    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self, of: Self.seen) { if $0 { start() } }
    }
    private func start() {
        guard !drawn else { return }
        if let a = CraftMotion.drawing(delay) { withAnimation(a) { drawn = true } } else { drawn = true }
    }
    private static func seen(_ g: GeometryProxy) -> Bool {
        #if os(iOS)
        // Le sezioni vicine sono già pronte fuori dallo schermo, di lato.
        let middle = g.frame(in: .global).midX
        guard middle > 0, middle < UIScreen.main.bounds.width else { return false }
        #endif
        guard let shown = g.bounds(of: .scrollView) else { return true }
        return shown.intersects(CGRect(origin: .zero, size: CGSize(width: max(1, g.size.width), height: max(1, g.size.height))))
    }
}

/// Dà al contenuto quanto è già disegnato, da 0 a 1: `trim(to: valore * p)`, `width * p`.
struct DrawIn<Content: View>: View {
    var delay = 0.0
    @ViewBuilder let content: (Double) -> Content
    @State private var drawn = CraftMotion.drawing() == nil
    var body: some View { content(drawn ? 1 : 0).modifier(DrawStart(drawn: $drawn, delay: delay)) }
}

private struct Unveil: ViewModifier {
    @State private var drawn = CraftMotion.drawing() == nil
    func body(content: Content) -> some View {
        // Il margine negativo lascia fuori dal taglio etichette e punti sul bordo.
        content.mask { Rectangle().padding(-40).scaleEffect(x: drawn ? 1 : 0, anchor: .leading) }.modifier(DrawStart(drawn: $drawn, delay: 0.1))
    }
}
private struct LightUp: ViewModifier {
    let delay: Double
    func body(content: Content) -> some View {
        DrawIn(delay: delay) { p in content.scaleEffect(0.6 + 0.4 * p).opacity(p) }
    }
}
extension View {
    /// Un grafico che si scopre da sinistra a destra.
    func drawnOnce() -> some View { modifier(Unveil()) }
    /// Un segno che si accende, dopo quelli che lo precedono.
    func lightsUp(after delay: Double) -> some View { modifier(LightUp(delay: delay)) }
}
