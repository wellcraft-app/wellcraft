import SwiftUI

private enum Palette {
    static func color(_ light: UInt32, _ dark: UInt32, scheme: ColorScheme) -> Color {
        let hex = scheme == .dark ? dark : light
        return Color(.sRGB, red: Double((hex >> 16) & 255) / 255,
                     green: Double((hex >> 8) & 255) / 255,
                     blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct SessionView: View {
    let session: DemoSession
    @Environment(\.colorScheme) private var scheme

    private var background: Color { Palette.color(0xDADEE5, 0x0A0B0E, scheme: scheme) }
    private var surface: Color { Palette.color(0xFFFFFF, 0x23272F, scheme: scheme) }
    private var ink: Color { Palette.color(0x12151A, 0xF2F4F7, scheme: scheme) }
    private var secondary: Color { Palette.color(0x444C58, 0xBDC5D0, scheme: scheme) }
    private var accent: Color { Palette.color(0x2B52C4, 0x8FAEFF, scheme: scheme) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Allenamento").font(.headline).foregroundStyle(accent)
                    Text("Seduta di prova").font(.title).fontWeight(.semibold)
                        .accessibilityAddTraits(.isHeader)
                    Text("Dati inventati · prova tecnica Rust + SwiftUI")
                        .font(.subheadline).foregroundStyle(secondary)
                }

                VStack(alignment: .leading, spacing: 0) {
                    Text("Tre serie inventate").font(.headline).padding(.bottom, 8)
                    ForEach(session.sets) { set in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Serie \(set.id + 1)").font(.subheadline).foregroundStyle(secondary)
                            Text("\(set.repetitions) ripetizioni × \(set.loadKg) kg")
                                .font(.body).monospacedDigit()
                        }
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .combine)
                        if set.id != session.sets.count - 1 { Divider() }
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 24))

                VStack(alignment: .leading, spacing: 8) {
                    Text("Volume totale").font(.headline)
                    Text("\(session.volumeKg.formatted(.number.locale(L10n.locale))) kg")
                        .font(.largeTitle).fontWeight(.semibold).monospacedDigit()
                        .accessibilityIdentifier("demo-volume")
                    Text("Somma di ripetizioni × carico, calcolata in Rust.")
                        .font(.subheadline).foregroundStyle(secondary)
                }
            }
            .padding(24).frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(ink).background(background)
    }
}
