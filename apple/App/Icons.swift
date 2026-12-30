import SwiftUI

// Icone del design v6: le 61 <symbol> degli HTML, generate come asset SVG vettoriali modello
// da scripts/gen-icons.py (Assets.xcassets/icon-<nome>). Tratto 1,65 su 24 con estremi tondi,
// come la classe .icon dell'HTML.

/// Icona di linea del design v6. `name` è l'id della <symbol> nell'HTML.
struct CraftIcon: View {
    let name: String
    var size: CGFloat = 21
    /// Il nome per VoiceOver, quando l'icona è tutto ciò che un menu mostra: sul Mac, con l'icona nascosta, spariva anche il menu.
    var said: String?
    var body: some View {
        if let said { sized(Image("icon-" + name)).accessibilityLabel(said) } else { sized(Image(decorative: "icon-" + name)).accessibilityHidden(true) }
    }
    private func sized(_ i: Image) -> some View { i.resizable().renderingMode(.template).scaledToFit().frame(width: size, height: size) }
}

/// Nomi disponibili (per controllo e anteprime).
enum CraftIcons {
    static let all: [String] = ["alert", "aspect", "back", "barcode", "bell", "bench", "body", "calendar", "camera", "cert", "check", "chev", "close", "cuff", "doc", "dots", "down", "down2", "drop", "flag", "flame", "flask", "focus", "folder", "food", "gear", "health", "info", "left", "link", "list", "lock", "lungs", "mark", "mic", "mind", "moon", "more", "offline", "order", "pause", "pencil", "people", "person", "photo", "plates", "plus", "pot", "pulse", "right", "ruler", "scale", "search", "send", "record", "share", "shield", "shrink", "sign", "steth", "swap", "sync", "syringe", "tape", "target", "thermo", "tick", "timer", "tooth", "train", "trend", "trash", "upload", "user", "week", "x"]
}
