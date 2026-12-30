import SwiftUI

// Riga della tabella della seduta: senza riquadro attorno, campi grandi, pallino della riserva
// nell'angolo del campo delle ripetizioni. A testo grande la riga si impila (due righe) invece di restringersi.

struct TASetRowView: View, Equatable {
    /// Le azioni non si confrontano: dipendono solo dalla serie e dall'esercizio, che si confrontano.
    nonisolated static func == (a: Self, b: Self) -> Bool { a.s == b.s && a.e == b.e && a.edit == b.edit && a.showPrev == b.showPrev && a.rir == b.rir }
    let s: TASetRow
    let e: TAExercise
    let edit: TAEdit?
    let showPrev: Bool
    let onField: (TAField) -> Void
    let onType: () -> Void
    let onTick: () -> Void
    /// Riserva da mostrare nel pallino: fatta o prevista.
    let rir: Int?
    let onRir: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if typeSize >= .xLarge { stacked(t) } else { compact(t) }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Disposizioni

    private func compact(_ t: CraftTheme) -> some View {
        HStack(spacing: TAMeasure.gap) {
            badge(t)
            // Il testo al centro si riprende lo spazio che serve al bersaglio del pallino.
            info(t).frame(maxWidth: .infinity).padding(.horizontal, -TAMeasure.gap / 2)
            field(.kg, t).frame(width: TAMeasure.field.width)
            field(.reps, t).frame(width: TAMeasure.field.width).overlay(alignment: .bottomTrailing) { dot }.padding(.trailing, TAMeasure.gap)
            tick(t)
        }
    }

    private func stacked(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                badge(t)
                info(t).frame(maxWidth: .infinity)
                tick(t)
            }
            HStack(spacing: 10) {
                field(.kg, t, caption: e.unilateral ? L10n.s("kg per lato") : "kg")
                field(.reps, t, caption: e.unilateral ? L10n.s("Ripetizioni per lato") : L10n.s("Ripetizioni")).overlay(alignment: .bottomTrailing) { dot }
            }
        }.padding(.vertical, 6)
    }

    // MARK: Parti

    /// Pallino della riserva sull'angolo del campo: prevista finché la serie è da fare, poi quella fatta.
    /// È accanto al pulsante del campo, non dentro; il bersaglio sporge dal campo fin dove comincia quello della casella,
    /// così il numero (al centro) apre sempre il tastierino.
    @ViewBuilder private var dot: some View {
        if s.type != "warmup" {
            Button(action: onRir) {
                TARirDot(rir: rir).padding(.trailing, 2 + TAMeasure.gap)
                    .frame(width: TAMeasure.tap, height: TAMeasure.tap, alignment: .bottomTrailing).contentShape(Rectangle())
            }.buttonStyle(TAPressStyle())
                .offset(x: 2 * TAMeasure.gap, y: 1)
                .accessibilityLabel(L10n.s((s.done ? String(localized: "Serie \(s.label), riserva fatta: ") : String(localized: "Serie \(s.label), riserva prevista: ")) + TARir.spoken(rir)))
                .accessibilityHint("Cambia la riserva")
        }
    }

    /// Cerchio con «R» o il numero; si tocca per cambiare il tipo di serie.
    private func badge(_ t: CraftTheme) -> some View {
        Button(action: onType) {
            Text(L10n.s(s.label)).taFont(15, .medium)
                .foregroundStyle(s.type == "warmup" ? t.taTrain : t.ink)
                .frame(width: TAMeasure.circle, height: TAMeasure.circle)
                .background {
                    Circle().fill(t.surface)
                    if s.type == "warmup" { Circle().fill(t.taTrain.opacity(0.14)) }
                }
                .frame(width: TAMeasure.tap, height: TAMeasure.tap).contentShape(Rectangle())
        }.buttonStyle(TAPressStyle()).padding(.horizontal, (TAMeasure.circle - TAMeasure.tap) / 2)
            .accessibilityLabel("Serie \(s.label)").accessibilityHint("Cambia il tipo di serie o la toglie")
    }

    /// Due righe al centro: l'obiettivo e, più chiara, la riserva.
    private func two(_ lines: [String], _ small: String, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                Text(L10n.s(lines[0])).taFont(15).lineLimit(1).fixedSize()
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(L10n.s(l)).taFont(13).lineLimit(1).fixedSize() }
                Text(L10n.s(lines[lines.count - 1])).taFont(13).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(L10n.s(small)).taFont(13).foregroundStyle(t.sub).lineLimit(1).minimumScaleFactor(0.8)
        }.multilineTextAlignment(.center)
    }

    @ViewBuilder private func info(_ t: CraftTheme) -> some View {
        if showPrev {
            two([s.prev], s.prev == "—" ? L10n.s("prima volta") : L10n.s("volta scorsa"), t)
        } else if s.type == "warmup" {
            two(s.kg.map { ["\(taNum($0)) kg × \(s.reps ?? 0)", "\(taNum($0)) × \(s.reps ?? 0)"] } ?? [String(localized: "\(s.reps ?? 0) rip.")], "riscaldam.", t)
                .accessibilityElement(children: .combine)
        } else {
            let o = TASessionData.objective(s, in: e)
            two(o.kg.map { ["\($0) kg × \(o.reps)", "\($0) × \(o.reps)"] } ?? [String(localized: "\(o.reps) rip.")], "RIR \(o.rir)", t)
                .accessibilityElement(children: .combine)
        }
    }

    private func value(_ f: TAField) -> String {
        if let edit, edit.setId == s.id, edit.field == f { return edit.buffer }
        switch f {
        case .kg: return s.kg.map { taNum($0) } ?? ""
        case .reps: return s.reps.map(String.init) ?? ""
        }
    }

    private func field(_ f: TAField, _ t: CraftTheme, caption: String? = nil) -> some View {
        let active = edit?.setId == s.id && edit?.field == f
        let v = value(f)
        let shape = RoundedRectangle(cornerRadius: TAMeasure.fieldRadius)
        let name = (f == .kg ? L10n.s("Carico") : L10n.s("Ripetizioni")) + String(localized: ", serie \(s.label)")
        return Button { onField(f) } label: {
            VStack(spacing: 0) {
                if let caption { Text(L10n.s(caption)).taFont(13).foregroundStyle(t.sub) }
                Text(L10n.s(v.isEmpty ? "—" : v)).taFont(15).foregroundStyle(v.isEmpty ? t.sub : t.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: TAMeasure.field.height)
            }
            .padding(.top, caption == nil ? 0 : 4)
            .background { shape.fill(t.surface); if s.done { shape.fill(t.taTrain.opacity(0.09)) } }
            .overlay { shape.strokeBorder(active ? t.taTrain : Color.clear, lineWidth: 2) }
            .frame(minHeight: TAMeasure.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(TAPressStyle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: active)
        .accessibilityLabel(L10n.s(name))
        .accessibilityValue(v.isEmpty ? L10n.s("vuoto") : v + (f == .reps ? ", " + L10n.s(TARir.spoken(rir)) : ""))
        .accessibilityHint("Apre il tastierino")
        .accessibilityAdjustableAction { dir in
            let up = dir == .increment
            onAdjust?(f, up)
        }
    }

    var onAdjust: ((TAField, Bool) -> Void)? = nil

    private func tick(_ t: CraftTheme) -> some View {
        Button(action: onTick) {
            ZStack {
                TACheckBox(on: s.done)
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.3), value: s.done)
            .taCheckTarget()
        }.buttonStyle(TAPressStyle()).padding(.trailing, -TAMeasure.margin)
            .accessibilityLabel(L10n.s(s.done ? String(localized: "Serie \(s.label) fatta, tocca per togliere la spunta") : String(localized: "Serie \(s.label) da fare, tocca per spuntarla")))
    }
}

/// Casella quadrata da 18 pt, uguale in testa alla tabella e nelle righe.
struct TACheckBox: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(on ? t.action : Color.clear)
            RoundedRectangle(cornerRadius: 4).strokeBorder(on ? Color.clear : t.edge, lineWidth: 1.5)
            if on { CraftIcon(name: "check", size: 13).foregroundStyle(t.onAction) }
        }.frame(width: TAMeasure.check, height: TAMeasure.check)
    }
}

extension View {
    /// Bersaglio di 44 pt attorno alla casella, che resta allineata al margine destro della pagina.
    func taCheckTarget() -> some View {
        padding(.leading, 10).frame(width: TAMeasure.tap, height: TAMeasure.tap, alignment: .leading).contentShape(Rectangle())
    }
}
