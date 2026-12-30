import SwiftUI

// Pezzi comuni di guida, editor e cruscotto di Allenamento.

/// Colore e icona di un programma: facoltativi, pochi e sobri. I nomi sono quelli del nucleo (program.rs).
enum CKProgram {
    static let colors = ["blu", "verde", "ocra", "rosso", "viola", "grigio"]
    static let icons: [(String, String)] = [("train", "Manubrio"), ("list", "Elenco"), ("target", "Bersaglio"), ("flag", "Bandiera"),
                                            ("flask", "Ampolla"), ("timer", "Cronometro"), ("bench", "Panca"), ("body", "Corpo")]
    static func tint(_ name: String?, _ t: CraftTheme) -> Color {
        switch name {
        case "verde": return t.color(0x2E6B40, 0x8CCB98)
        case "ocra": return t.color(0x855600, 0xE2B766)
        case "rosso": return t.color(0xA3352F, 0xF09C92)
        case "viola": return t.color(0x673F9C, 0xC6A8F0)
        case "grigio": return t.color(0x4A525E, 0xB4BCC8)
        default: return t.libTrain
        }
    }
}

/// Segno di un programma: icona nel suo colore.
struct CKBadge: View {
    var color: String?
    var icon: String?
    var size: CGFloat = 40
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let c = CKProgram.tint(color, t)
        CraftIcon(name: icon ?? "list", size: size * 0.5).foregroundStyle(c).frame(width: size, height: size)
            .background(LibMix(shape: RoundedRectangle(cornerRadius: size * 0.3), color: c, pct: 0.10, t: t))
    }
}

/// Scelta di colore e icona.
struct CKLookPicker: View {
    @Binding var color: String?
    @Binding var icon: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let cols = [GridItem(.adaptive(minimum: 44), spacing: 8)]
        VStack(alignment: .leading, spacing: 8) {
            Text("Colore").taFont(13).foregroundStyle(t.sub)
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(CKProgram.colors, id: \.self) { c in
                    let on = (color ?? "blu") == c
                    Button { color = c } label: {
                        RoundedRectangle(cornerRadius: 9).fill(CKProgram.tint(c, t)).frame(width: 28, height: 28)
                            .frame(width: 44, height: 44)
                            .overlay { if on { RoundedRectangle(cornerRadius: 13).strokeBorder(t.ink, lineWidth: 1.5) } }
                            .contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(c.capitalized)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text("Icona").taFont(13).foregroundStyle(t.sub).padding(.top, 4)
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(CKProgram.icons, id: \.0) { i in
                    let on = (icon ?? "list") == i.0
                    Button { icon = i.0 } label: {
                        CraftIcon(name: i.0, size: 22).foregroundStyle(on ? CKProgram.tint(color, t) : t.sub).frame(width: 44, height: 44)
                            .overlay { if on { RoundedRectangle(cornerRadius: 13).strokeBorder(t.ink, lineWidth: 1.5) } }
                            .contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(i.1)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

/// Figura piccola, fronte e retro, con i muscoli di una seduta accesi.
struct CKMiniBody: View {
    var muscles: [String] = []
    var height: CGFloat = 64
    var body: some View {
        FigBody(levels: FigBody.levels(Dictionary(muscles.map { ($0, 0.8) }, uniquingKeysWith: { a, _ in a })))
            .frame(width: height * 0.95, height: height).accessibilityHidden(true)
    }
}

/// Scelta singola: riga con titolo, spiegazione e segno di scelta.
struct CKChoice: View {
    let title: String
    var sub = ""
    let on: Bool
    var lead: AnyView?
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 18)
        Button(action: action) {
            HStack(spacing: 12) {
                if let lead { lead }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s(title)).taFont(16, .semibold)
                    if !sub.isEmpty { Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                if on { CraftIcon(name: "check", size: 18).foregroundStyle(t.libTrain) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 60)
            .background(shape.fill(t.surface))
            .overlay { if on { shape.strokeBorder(t.libTrain, lineWidth: 1.5) } }
            .contentShape(shape)
        }.buttonStyle(TAPressStyle()).foregroundStyle(t.ink).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Riga con un menu di valori a destra.
struct CKMenuRow: View {
    let title: String
    var sub: String?
    /// (valore, etichetta)
    let options: [(String, String)]
    @Binding var value: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let shown = options.first { $0.0 == value }?.1 ?? ""
        Menu {
            ForEach(options, id: \.0) { o in Button(L10n.s(o.1)) { value = o.0 } }
        } label: {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(title)).taFont(15, .semibold)
                    if let sub { Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub) }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                Text(L10n.s(shown)).taFont(15).foregroundStyle(value.isEmpty || value == "auto" ? t.sub : t.libTrain)
                CraftIcon(name: "right", size: 16).foregroundStyle(t.sub)
            }.frame(minHeight: 56).contentShape(Rectangle()).foregroundStyle(t.ink)
        }.menuStyle(.button).buttonStyle(TAPressStyle()).accessibilityLabel("\(L10n.s(title)): \(shown)")
    }
}

/// Elenco di righe con filetto, per viste qualunque.
struct CKLines<Content: View>: View {
    let count: Int
    @ViewBuilder let row: (Int) -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                if i > 0 { Rectangle().fill(t.rule).frame(height: 1) }
                row(i)
            }
        }
    }
}

/// Aggiunge o modifica una palestra: nome e attrezzi.
struct CKGymSheet: View {
    var gym: J = J(nil)
    var done: (Int?) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var name = ""
    @State private var on: Set<String> = []
    @State private var all: [String] = []
    @State private var error: String?
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        LibSheet(title: gym["id"].isNull ? L10n.s("Nuova palestra") : L10n.s("Palestra"), canConfirm: !name.trimmingCharacters(in: .whitespaces).isEmpty, onConfirm: save, onCancel: { dismiss() }) {
            LibCard(pad: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) { LibField(label: "Nome", text: $name, prompt: "Per esempio «Casa»") }
            if let error { Text(L10n.s(error)).taFont(13).foregroundStyle(t.sub).padding(.horizontal, 5) }
            LibTitle(text: "Attrezzi")
            LibCard(pad: libTight) {
                CKLines(count: all.count) { i in
                    CKToggle(title: gearName(all[i]), on: Binding(get: { on.contains(all[i]) }, set: { if $0 { on.insert(all[i]) } else { on.remove(all[i]) } }))
                }
            }
        }
        .onAppear {
            guard all.isEmpty else { return }
            all = core.get("training.gym.list").array.map { $0["name"].str }
            name = gym["name"].str
            on = Set(gym.isNull ? all : gym["equipment"].array.map(\.str))
        }
    }
    private func save() {
        var a: [String: Any] = ["name": name, "equipment": all.filter(on.contains)]
        if let id = gym["id"].int { a["id"] = id }
        switch core.taTry("training.gyms.save", a) {
        case .success(let r): done(r["id"].int); dismiss()
        case .failure(let e): error = e.message
        }
    }
}

/// Riga con interruttore, uguale su iPhone e Mac.
struct CKToggle: View {
    let title: String
    var sub = ""
    @Binding var on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button { on.toggle() } label: {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(L10n.s(title)).taFont(15, .semibold)
                    if !sub.isEmpty { Text(L10n.s(sub)).taFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                TASwitch(on: on)
            }.frame(minHeight: 56).contentShape(Rectangle()).foregroundStyle(t.ink)
        }.buttonStyle(TAPressStyle()).accessibilityAddTraits(.isToggle).accessibilityValue(L10n.s(on ? L10n.s("Attivo") : L10n.s("Spento")))
    }
}
