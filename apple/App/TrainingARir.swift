import SwiftUI

// Riserva (RIR) a colori: il numero è sempre scritto, il colore è un aiuto in più.
// 0–1 rosso, 2–3 ambra, 4–5 verde, 6 o più blu. Nelle righe delle serie è un pallino pieno da 20 pt;
// nel tastierino resta un filo sotto il numero.

enum TARir {
    /// Valore massimo scritto: da 6 in su si legge «6+».
    static let top = 6

    static func label(_ rir: Int?) -> String {
        guard let rir else { return "?" }
        return rir >= top ? "6+" : String(rir)
    }

    /// Frase letta da VoiceOver e usata nei suggerimenti.
    static func spoken(_ rir: Int?) -> String {
        guard let rir else { return L10n.s("riserva non indicata") }
        if rir >= top { return L10n.s("6 o più ripetizioni in riserva") }
        return rir == 1 ? L10n.s("1 ripetizione in riserva") : String(localized: "\(rir) ripetizioni in riserva")
    }

    /// Una riga che spiega cosa significa il valore, sotto i pallini del tastierino.
    static func explain(_ rir: Int?) -> String {
        guard let rir else { return "Riserva: quante ripetizioni avresti ancora potuto fare. «?» se non lo sai." }
        switch rir {
        case 0: return "0: al limite, nessuna ripetizione in più."
        case 1: return "1: ancora una ripetizione, con fatica."
        case 2: return "2: due ripetizioni ancora, impegnativo."
        case 3: return "3: tre ripetizioni ancora, controllato."
        case 4, 5: return String(localized: "\(rir): lontano dal limite.")
        default: return "6+: molto lontano dal limite, serie leggera."
        }
    }

    /// Fascia di colore: 0 rosso, 1 ambra, 2 verde, 3 blu.
    static func band(_ rir: Int) -> Int {
        switch rir { case ...1: return 0; case 2, 3: return 1; case 4, 5: return 2; default: return 3 }
    }

    static func fill(_ rir: Int, dark: Bool) -> Color {
        let light: [UInt32] = [0xB3261E, 0x8A5300, 0x2E6B2F, 0x1F4FB0]
        let night: [UInt32] = [0xEB7F76, 0xDDAE55, 0x7DBB86, 0x8CA6EA]
        return Color(hex: (dark ? night : light)[band(Swift.max(0, rir))])
    }
}

/// Pallino della riserva: numero su fondo pieno nel colore della fascia. Senza valore: «?».
struct TARirDot: View {
    let rir: Int?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let t = CraftTheme(dark: dark)
        Text(L10n.s(TARir.label(rir))).taFont(13, .bold).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(t.onAction)
            .padding(2).modifier(TASquare(side: TAMeasure.rirDot))
            .background(Circle().fill(rir.map { TARir.fill($0, dark: dark) } ?? t.sub))
            .accessibilityElement(children: .ignore).accessibilityLabel(L10n.s(TARir.spoken(rir)))
    }
}

/// Quadrato grande quanto il lato più lungo del contenuto: col testo grande il pallino resta tondo.
struct TASquare: ViewModifier {
    let side: CGFloat
    func body(content: Content) -> some View { TASquareLayout(side: side) { content } }
}

private struct TASquareLayout: Layout {
    let side: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        // Le due cifre «6+» e l'altezza della riga non devono ingrandire il cerchio al testo normale.
        let d = max(side, s.width, s.height - 4)
        return CGSize(width: d, height: d)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: .unspecified)
    }
}

/// Scala della riserva nel tastierino: una barra unica, il colore è solo un filo sotto il numero.
struct TARirScale: View {
    let rir: Int?
    let chosen: Bool
    let pick: (Int?) -> Void
    @Environment(\.colorScheme) private var scheme

    private func isOn(_ v: Int?) -> Bool { chosen && rir.map { min($0, TARir.top) } == v }

    var body: some View {
        let dark = scheme == .dark
        let t = CraftTheme(dark: dark)
        HStack(spacing: 0) {
            ForEach(0...TARir.top, id: \.self) { v in cell(v, TARir.fill(v, dark: dark), t) }
            cell(nil, t.edge, t)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 12).fill(t.background))
    }

    private func cell(_ v: Int?, _ color: Color, _ t: CraftTheme) -> some View {
        let on = isOn(v)
        return Button { pick(v) } label: {
            VStack(spacing: 5) {
                Text(L10n.s(TARir.label(v))).todayFont(17, on ? .semibold : .regular).foregroundStyle(v == nil && !on ? t.sub : t.ink)
                Capsule().fill(color).frame(width: on ? 22 : 14, height: 3).opacity(v == nil ? 0.5 : 1)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background { if on { RoundedRectangle(cornerRadius: 9).fill(color.opacity(0.18)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(TAPressStyle())
        .accessibilityLabel(L10n.s(v == nil ? L10n.s("Riserva non indicata") : String(localized: "Riserva \(TARir.label(v))")))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
