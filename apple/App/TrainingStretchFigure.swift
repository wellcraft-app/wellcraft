import SwiftUI

// L'unico punto in cui entrano le figure delle posizioni di stretching (disegnate in codice, vedi FigureView).
struct StretchFigureView: View {
    let name: String
    let zone: String
    var size: CGFloat = 56
    var animated = false
    var left: Bool? = nil

    /// Muscolo da colorare, solo dove la zona ne indica uno con certezza.
    private var muscle: String {
        ["spalle": L10n.s("Spalle"), "petto": L10n.s("Petto"), "schiena": L10n.s("Schiena"), "polpacci": L10n.s("Polpacci")][zone] ?? ""
    }

    var body: some View {
        FigureView(stretch: name, muscle: muscle, animated: animated, left: left).frame(width: size).accessibilityHidden(true)
    }
}
