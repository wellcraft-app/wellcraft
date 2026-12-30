import SwiftUI

// Pezzi nuovi della seduta: i comandi dell'esercizio a icone, il tempo di recupero che si svuota, la riserva a cinque pulsanti.

// MARK: - Comandi dell'esercizio

/// Una voce dell'esercizio. Le prime sei restano sempre in vista come icone; le altre si vedono aprendo i nomi.
struct TAAction: Identifiable {
    enum Kind: String { case replace, order, note, focus, progress, plates, superset, warmup, goals, info, remove }
    let kind: Kind
    let title: String
    let icon: String
    /// La nota c'è già.
    var marked = false
    let go: () -> Void
    var id: String { kind.rawValue }
    var always: Bool { switch kind { case .replace, .order, .note, .focus, .progress, .plates: true; default: false } }
}

/// Riga di sole icone, senza scorrere, con la freccia che apre i nomi completi; aperta, una griglia.
struct TAActionPills: View {
    let actions: [TAAction]
    let open: Bool
    /// Nella vista concentrata la griglia si apre verso l'alto.
    var upward = false
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        TAThemed { t in if open { grid(t) } else { row(t) } }
    }

    private func row(_ t: CraftTheme) -> some View {
        HStack(spacing: 0) {
            ForEach(actions.filter(\.always)) { a in
                Button(action: a.go) {
                    CraftIcon(name: a.icon, size: 20).foregroundStyle(t.ink).frame(width: TAMeasure.tap, height: TAMeasure.tap)
                        .background(Circle().fill(t.surface))
                        .overlay(alignment: .topTrailing) { if a.marked { mark(t).offset(x: -1, y: 1) } }
                        .contentShape(Circle())
                }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(a.title)).accessibilityValue(a.marked ? L10n.s("Già scritta") : "")
                Spacer(minLength: 2)
            }
            Button(action: toggle) {
                CraftIcon(name: "down", size: 18).rotationEffect(.degrees(upward ? 180 : 0)).foregroundStyle(t.ink)
                    .frame(width: TAMeasure.tap, height: TAMeasure.tap)
                    .overlay(Circle().strokeBorder(t.edge, lineWidth: 1)).contentShape(Circle())
            }.buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s("Tutti i comandi dell’esercizio")).accessibilityHint(L10n.s("Apre i nomi completi"))
        }
    }

    private func grid(_ t: CraftTheme) -> some View {
        // Col testo grande una colonna sola: i nomi restano interi.
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: type >= .xLarge ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(actions) { a in
                Button(action: a.go) { name(a.title, a.icon, marked: a.marked, a.kind == .remove ? t.taDanger : t.ink, t).background(RoundedRectangle(cornerRadius: 22).fill(t.surface)) }
                    .buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s(a.title)).accessibilityValue(a.marked ? L10n.s("Già scritta") : "")
            }
            Button(action: toggle) { name("Riduci", "down", turned: !upward, t.ink, t).overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(t.edge, lineWidth: 1)) }
                .buttonStyle(TAPressStyle()).accessibilityLabel(L10n.s("Mostra solo le icone"))
        }
    }

    private func name(_ title: String, _ icon: String, marked: Bool = false, turned: Bool = false, _ color: Color, _ t: CraftTheme) -> some View {
        HStack(spacing: 9) {
            CraftIcon(name: icon, size: 18).rotationEffect(.degrees(turned ? 180 : 0))
            Text(L10n.s(title)).taFont(15, .medium).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if marked { mark(t) }
        }.foregroundStyle(color).padding(.horizontal, 14).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: TAMeasure.tap, alignment: .leading).contentShape(RoundedRectangle(cornerRadius: 22))
    }

    private func mark(_ t: CraftTheme) -> some View {
        Circle().fill(t.taTrain).frame(width: 9, height: 9).overlay(Circle().stroke(t.surface, lineWidth: 2)).accessibilityHidden(true)
    }
}

// MARK: - Tempo di recupero

/// Il riquadro del recupero: pieno di blu all'inizio, si svuota senza scatti. Le cifre sono bianche sul blu e scure (chiare, col tema scuro) sul resto.
struct TARestFill: View {
    let idle: Int
    var digits: CGFloat = 17
    var radius: CGFloat = 13
    /// Fotogrammi al secondo: un riquadro piccolo si muove di pochi pixel e gliene bastano meno.
    var fps: Double = 10
    /// Icona di pausa nell'angolo, dove il riquadro è anche un pulsante.
    var corner = false
    @ObservedObject private var runtime = TrainingRuntime.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Quanta parte resta: 1 all'inizio, 0 alla fine.
    static func part(left: Double, total: Int) -> Double { total <= 0 ? 0 : min(1, max(0, left / Double(total))) }

    var body: some View {
        let moving = runtime.restEnd != nil && runtime.restPaused == nil && runtime.remaining() > 0
        TAThemed { t in
            Group {
                // Con «Riduci movimento» un passo al secondo.
                if reduceMotion { TimelineView(.periodic(from: .now, by: 1)) { box($0.date, t) } }
                else { TimelineView(.animation(minimumInterval: 1 / fps, paused: !moving)) { box($0.date, t) } }
            }.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private func box(_ date: Date, _ t: CraftTheme) -> some View {
        let running = runtime.restEnd != nil, held = runtime.restPaused
        let left = running ? runtime.remaining(date) : idle, over = running && left == 0
        let exact = held.map(Double.init) ?? (reduceMotion ? Double(left) : runtime.restEnd?.timeIntervalSince(date) ?? 0)
        let part = running ? Self.part(left: exact, total: runtime.restTotal) : 0
        return GeometryReader { g in
            ZStack {
                t.surface
                face(left, over, held != nil).foregroundStyle(over ? t.taTrain : running ? t.ink : t.sub)
                ZStack { t.taRest; face(left, over, held != nil).foregroundStyle(.white) }
                    .mask(alignment: .leading) { Rectangle().frame(width: g.size.width * part) }
            }.frame(width: g.size.width, height: g.size.height)
        }
    }

    private func face(_ left: Int, _ over: Bool, _ held: Bool) -> some View {
        Text(over ? L10n.s("Via") : taClock(left)).font(.system(size: digits, weight: .semibold)).monospacedDigit().tracking(digits > 40 ? -digits * 0.03 : 0)
            .lineLimit(1).minimumScaleFactor(0.4).padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) { if corner { Image(systemName: held ? "play.fill" : "pause.fill").font(.system(size: 17)).padding(16) } }
    }
}

extension CraftTheme {
    /// Il blu pieno del recupero: regge le cifre bianche anche col tema scuro.
    var taRest: Color { color(0x2B52C4, 0x3D63D8) }
}

// MARK: - Riserva a cinque pulsanti

/// 0, 1, 2, 3 e «4+». Nell'archivio i valori restano quelli di sempre, da 0 a 6: «4+» scrive 4 e non tocca un 5 o un 6 già scritti.
struct TARirChips: View {
    let rir: Int?
    let pick: (Int) -> Void
    static let top = 4
    static func lit(_ rir: Int?) -> Int? { rir.map { min(max(0, $0), top) } }
    static func write(_ chip: Int, was rir: Int?) -> Int? { chip == top && (rir ?? 0) > top ? nil : chip }

    var body: some View {
        TAThemed { t in
            HStack(spacing: 6) {
                ForEach(0...Self.top, id: \.self) { v in
                    let on = Self.lit(rir) == v
                    Button { if let v = Self.write(v, was: rir) { pick(v) } } label: {
                        Text(v == Self.top ? "4+" : "\(v)").taFont(17, .semibold).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(on ? .white : t.ink)
                            .frame(maxWidth: .infinity, minHeight: TAMeasure.tap)
                            .background(RoundedRectangle(cornerRadius: 14).fill(on ? t.taRest : t.background)).contentShape(RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(TAPressStyle())
                        .accessibilityLabel(v == Self.top ? L10n.s("4 o più ripetizioni in riserva") : L10n.s(TARir.spoken(v))).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}
