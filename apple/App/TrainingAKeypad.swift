import SwiftUI

// Tastierino della seduta: sostituisce la tastiera di sistema. Sopra, la scala della riserva;
// a sinistra le cifre, a destra nascondi, riserva, completa e conferma.
// Lo stato (serie, campo, testo scritto) sta nella schermata: questa vista disegna soltanto e chiama.

enum TAField { case kg, reps }

struct TAEdit: Equatable {
    var setId: Int
    var field: TAField
    var buffer: String
    /// La prima cifra sostituisce il valore che c'era; le successive si aggiungono.
    var fresh = true
}

struct TAKeypad: View {
    let title: String            // «Serie 2 · kg»
    let edit: TAEdit
    let rir: Int?
    let rirChosen: Bool          // «?» scelto di proposito
    let done: Bool
    let digit: (String) -> Void
    let backspace: () -> Void
    let pickRir: (Int?) -> Void
    let stepRir: () -> Void
    let complete: () -> Void
    let confirm: () -> Void
    let hide: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.s(title)).taFont(15, .semibold)
                Spacer(minLength: 8)
                Text(L10n.s(edit.buffer.isEmpty ? "—" : edit.buffer)).taFont(20, .semibold).lineLimit(1).contentTransition(.numericText())
                    .accessibilityHidden(true)
            }.padding(.horizontal, 4)
            TARirScale(rir: rir, chosen: rirChosen, pick: pickRir)
            Text(L10n.s(TARir.explain(rir))).taFont(13).foregroundStyle(t.sub)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 6) {
                    ForEach([["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]], id: \.self) { row in
                        HStack(spacing: 6) { ForEach(row, id: \.self) { d in key(d, label: d, t) { digit(d) } } }
                    }
                    HStack(spacing: 6) {
                        if edit.field == .kg { key(",", label: "Virgola", t) { digit(",") } } else { Color.clear.frame(maxWidth: .infinity, minHeight: 52) }
                        key("0", label: "0", t) { digit("0") }
                        key("⌫", label: "Cancella", t) { backspace() }
                    }
                }
                VStack(spacing: 6) {
                    side("down", "Nascondi", label: "Nascondi il tastierino", t, action: hide)
                    side(nil, "Riserva", label: String(localized: "Riserva, \(TARir.spoken(rir)). Tocca per cambiare"), t, action: stepRir, dot: true)
                    side("check", done ? L10n.s("Fatta") : L10n.s("Completa"), label: done ? L10n.s("Serie fatta, tocca per togliere la spunta") : L10n.s("Completa la serie"), t, action: complete, on: done)
                    Button(action: confirm) {
                        VStack(spacing: 2) {
                            CraftIcon(name: "right", size: 22)
                            Text("Avanti").taFont(15, .semibold)
                        }.foregroundStyle(t.onAction).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(RoundedRectangle(cornerRadius: 14).fill(t.action))
                    }.buttonStyle(TAPressStyle()).accessibilityLabel("Conferma e passa al campo dopo")
                }.frame(width: 96)
            }.frame(height: 226)
        }
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
        .background(t.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(t.rule).frame(height: 1) }
        .monospacedDigit()
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func key(_ text: String, label: String, _ t: CraftTheme, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.s(text)).font(.system(size: 24, weight: .regular)).foregroundStyle(t.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(RoundedRectangle(cornerRadius: 12).fill(t.background))
        }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(label))
    }

    private func side(_ icon: String?, _ title: String, label: String, _ t: CraftTheme, action: @escaping () -> Void, dot: Bool = false, on: Bool = false) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if dot { TARirDot(rir: rir).accessibilityHidden(true) }
                else if let icon { CraftIcon(name: icon, size: 18) }
                Text(L10n.s(title)).taFont(13, .medium).lineLimit(1).minimumScaleFactor(0.6)
            }.foregroundStyle(on ? t.onAction : t.ink)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(RoundedRectangle(cornerRadius: 12).fill(on ? t.action : t.background))
        }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(label))
    }
}

/// Sulla Desk il campo aperto si scrive anche con la tastiera: cifre, virgola o punto, Cancella; Invio e Tab vanno avanti, Esc chiude.
struct TAHardwareKeys: ViewModifier {
    let field: String
    let digit: (String) -> Void
    let backspace: () -> Void
    let confirm: () -> Void
    let hide: () -> Void
    #if os(macOS)
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content
            .focusable().focusEffectDisabled().focused($focused)
            .onAppear { focused = true }
            .onChange(of: field) { _, _ in focused = true }
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                switch press.key {
                case .return, .tab: confirm()
                case .escape: hide()
                case .delete, .deleteForward, KeyEquivalent("\u{7F}"): backspace()   // il tasto Cancella del Mac arriva come 7F
                default:
                    let c = press.characters
                    if c == "," || c == "." { digit(",") }
                    else if c.count == 1, "0123456789".contains(c) { digit(c) }
                    else if c == "\u{3}" { confirm() }   // Invio del tastierino numerico
                    else { return .ignored }
                }
                return .handled
            }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}
