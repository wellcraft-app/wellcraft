import SwiftUI

// La pagina di un'area: una colonna centrata che scorre, con il titolo dentro. La larghezza è una delle due:
// larga con una colonna di lato, stretta per ciò che si legge o si compila.

struct DeskPage<Trail: View, Content: View>: View {
    enum Width: CGFloat { case wide = 1096, narrow = 760, board = 2548 }
    var title: String
    var width: Width = .wide
    @ViewBuilder let trail: Trail
    @ViewBuilder let content: Content
    @Environment(\.deskArea) private var area
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // La stessa testata a colori della bacheca: la prima scheda sale sul bordo.
                HStack(spacing: 10) {
                    Text(L10n.s(title)).deskType(.title, .semibold).tracking(-0.8).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).deskStay("titolo \(title)")
                    Spacer(minLength: 12)
                    trail.buttonStyle(DeskBandButton()).deskPart(.head)
                }
                .foregroundStyle(.white).frame(minHeight: 40).padding(.top, 20).padding(.bottom, 70).padding(.horizontal, 20)
                .frame(maxWidth: width.rawValue).padding(.horizontal, DeskBoardMetrics.side).frame(maxWidth: .infinity)
                .background {
                    GeometryReader { g in
                        DeskBandFill(area: area).frame(height: g.size.height + 400)
                            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28)).offset(y: -400)
                    }.padding(.horizontal, 14).deskPart(.band)
                }.deskBand()
                VStack(alignment: .leading, spacing: 14) { content }
                    .frame(maxWidth: width.rawValue).padding(.horizontal, DeskBoardMetrics.side).deskPart(.body).padding(.top, -50).padding(.bottom, 32).frame(maxWidth: .infinity)
            }
        }
    }
}
extension DeskPage where Trail == EmptyView {
    init(title: String, width: Width = .wide, @ViewBuilder content: () -> Content) { self.init(title: title, width: width, trail: { EmptyView() }, content: content) }
}

/// Due colonne: il lavoro a sinistra, il riepilogo a destra. Se la finestra è stretta la seconda va sotto.
struct DeskColumns<Main: View, Side: View>: View {
    @ViewBuilder let main: Main
    @ViewBuilder let side: Side
    @State private var width: CGFloat = 1096
    var body: some View {
        let narrow = width < 860
        let l = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        l {
            VStack(spacing: 16) { main }.frame(maxWidth: .infinity).alignmentGuide(.top) { _ in 0 }
            VStack(spacing: 16) { side }.frame(maxWidth: narrow ? .infinity : max(320, width * 0.372)).alignmentGuide(.top) { _ in 0 }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// Riga di un elenco dentro una scheda: quando · che cosa · l'azione. Il filo sta sopra ogni riga tranne la prima.
struct DeskRow<Trail: View>: View {
    var lead = ""
    let title: String
    var detail = ""
    var first = false
    var air: CGFloat = 12
    @ViewBuilder let trail: Trail
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if !first { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
            HStack(spacing: 12) {
                if !lead.isEmpty { Text(L10n.s(lead)).deskType(.body).foregroundStyle(t.sub).monospacedDigit().lineLimit(2).frame(width: 74, alignment: .leading) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.s(title)).deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty { Text(L10n.s(detail)).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                trail.buttonStyle(.deskLink)
            }.padding(.vertical, air)
        }
    }
}
extension DeskRow where Trail == EmptyView {
    init(lead: String = "", title: String, detail: String = "", first: Bool = false) { self.init(lead: lead, title: title, detail: detail, first: first, trail: { EmptyView() }) }
}

/// Stato vuoto dentro una scheda: una frase e, se serve, un'azione. Mai un rimprovero.
/// Un riquadro ancora vuoto con spazio da riempire: ciò che si può fare occupa tutto il posto e si preme. Sul telefono è alto quanto il testo.
struct DeskInvite: View {
    let text: String, said: String
    let run: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), shape = RoundedRectangle(cornerRadius: 12)
        Button(action: run) {
            Text(L10n.s(text)).deskType(.body).foregroundStyle(t.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 48, maxHeight: DeskTouch.least > 0 ? nil : .infinity)
                .overlay(shape.strokeBorder(t.sub.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))).contentShape(shape)
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel(L10n.s(said)).accessibilityValue(L10n.s(text))
    }
}
struct DeskEmpty: View {
    let text: String
    var action: (title: String, run: () -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.s(text)).deskType(.body).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true)
            if let action { Button(L10n.s(action.title), action: action.run) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
    }
}
