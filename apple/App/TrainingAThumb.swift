import SwiftUI

// Miniature degli esercizi nella seduta: striscia orizzontale, quella corrente piena, le altre attenuate,
// sotto ognuna una barretta di avanzamento.

/// L'unico punto in cui la seduta mostra la figura dell'esercizio (disegnata in codice, vedi FigureView).
struct TAExerciseFigure: View {
    let name: String
    let muscle: String
    var body: some View { FigureView(name: name, muscle: muscle).accessibilityHidden(true) }
}

/// La striscia segue la pagina in vista; si ridisegna solo se cambiano esercizi o pagina.
struct TAThumbStripLive: View {
    @ObservedObject var pager: TAPagerState
    let list: [TAExercise]
    let currentId: Int?
    let select: (Int) -> Void
    let add: () -> Void
    /// Esercizio con la figura ingrandita: la sua miniatura si nasconde finché non torna al suo posto.
    let zoomed: Int?
    let zoom: (Int, CGRect) -> Void
    let hub: TAThumbHub
    let reorder: ([Int]) -> Void
    var body: some View { TAThumbStrip(list: list, currentId: pager.shown ?? currentId, zoomed: zoomed, select: select, add: add, zoom: zoom, hub: hub, reorder: reorder).equatable() }
}

struct TAThumbStrip: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { a.list == b.list && a.currentId == b.currentId && a.zoomed == b.zoomed }
    let list: [TAExercise]
    let currentId: Int?
    let zoomed: Int?
    let select: (Int) -> Void
    let add: () -> Void
    let zoom: (Int, CGRect) -> Void
    let hub: TAThumbHub
    let reorder: ([Int]) -> Void
    /// Dove stanno sullo schermo le miniature aperte, una voce per esercizio (un oggetto fermo: seguirle non ridisegna la striscia).
    @State private var place = TAThumbPlace()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TAThemed { t in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: TAMeasure.thumbGap) {
                        ForEach(list) { e in tile(e, t).modifier(moves(e)).id(e.id) }
                        Button(action: add) {
                            VStack(spacing: 0) {
                                CraftIcon(name: "plus", size: 22).foregroundStyle(t.sub)
                            }.frame(width: TAMeasure.thumb.width, height: TAMeasure.thumb.height)
                                .background(RoundedRectangle(cornerRadius: TAMeasure.thumbRadius).fill(t.surface.opacity(0.55)))
                                .contentShape(Rectangle())
                        }.buttonStyle(TAPressStyle()).accessibilityLabel("Aggiungi un esercizio")
                    }.padding(.horizontal, TAMeasure.margin).padding(.vertical, 4)
                }
                .onChange(of: currentId) { _, id in
                    guard let id else { return }
                    if reduceMotion { proxy.scrollTo(id, anchor: .center) } else { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
                }
                .onAppear { if let currentId { proxy.scrollTo(currentId, anchor: .center) } }
            }
        }
    }

    private func moves(_ e: TAExercise) -> TAThumbMoves {
        let items: [TAOrder.Item] = list.map { ($0.id, $0.superset) }
        func step(_ by: Int) -> (() -> Void)? {
            guard let ids = TAOrder.step(items, e.id, by: by) else { return nil }
            return { reorder(ids) }
        }
        return TAThumbMoves(hub: hub, id: e.id, dim: e.id != currentId, before: step(-1), after: step(1))
    }

    private func tile(_ e: TAExercise, _ t: CraftTheme) -> some View {
        let on = e.id == currentId
        let total = max(e.work.count, 1)
        return Button { if on { zoom(e.id, place.rects[e.id] ?? .zero) } else { select(e.id) } } label: {
            VStack(spacing: 2) {
                TAExerciseFigure(name: e.name, muscle: e.muscle).padding(2)
                    .frame(width: TAMeasure.thumb.width, height: TAMeasure.thumb.height)
                    .background(RoundedRectangle(cornerRadius: TAMeasure.thumbRadius).fill(t.surface))
                    .opacity(zoomed == e.id ? 0 : 1).animation(nil, value: zoomed)
                    .background { if on { GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, r in place.rects[e.id] = r } } } }
                    .overlay(alignment: .topTrailing) {
                        if e.superset != nil { CraftIcon(name: "swap", size: 14).foregroundStyle(t.taTrain).padding(3) }
                    }
                // Sotto la miniatura: piena per l'esercizio aperto, per gli altri le serie fatte.
                ZStack(alignment: .leading) {
                    Capsule().fill(t.edge.opacity(0.45))
                    Capsule().fill(on ? t.ink : t.taTrain).frame(width: TAMeasure.thumb.width * (on ? 1 : CGFloat(e.doneCount) / CGFloat(total)))
                }.frame(width: TAMeasure.thumb.width, height: TAMeasure.thumbBar)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TAPressStyle())
        .accessibilityLabel(String(localized: "\(L10n.s(e.name)), \(e.doneCount) serie su \(e.work.count)") + (e.superset != nil ? L10n.s(", in superserie") : ""))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? L10n.s("Mostra l’esecuzione") : "")
    }
}

final class TAThumbPlace { var rects: [Int: CGRect] = [:] }

/// La figura dell'esercizio in corso, ingrandita dalla sua miniatura: parte da lì, mostra l'esecuzione, torna lì.
struct TAFigureZoom: View {
    let exercise: J
    let from: CGRect          // riquadro della miniatura, coordinate dello schermo
    let close: () -> Void
    @State private var open = false
    @State private var caption = false      // nome e chiusura: compaiono quando la figura ha quasi finito di crescere
    @State private var started = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TAThemed { t in
            GeometryReader { g in
                let origin = g.frame(in: .global).origin, foot: CGFloat = 76
                let width = max(120, min(g.size.width - 2 * TAMeasure.margin, 520, (g.size.height - foot - 32) * FigureView.tile))
                let full = CGSize(width: width, height: width / FigureView.tile + foot)
                let small = from.offsetBy(dx: -origin.x, dy: -origin.y)
                let big = open || reduceMotion
                let shape = RoundedRectangle(cornerRadius: big ? 22 : TAMeasure.thumbRadius)
                Color.black.opacity(open ? 0.45 : 0).ignoresSafeArea()
                    .contentShape(Rectangle()).onTapGesture(perform: shut).accessibilityHidden(true)
                figure
                    .padding(big ? 12 : 2)
                    .frame(width: big ? full.width : small.width, height: big ? full.height - foot : small.height)
                    .frame(height: big ? full.height : small.height, alignment: .top)
                    .overlay(alignment: .bottomLeading) {
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.s(exercise["name"].str)).taFont(20, .semibold).tracking(taTr(20, -0.032)).lineLimit(2).minimumScaleFactor(0.7)
                                Text(L10n.kind(exercise["muscle"].str)).taFont(15).foregroundStyle(t.sub).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button(action: shut) {
                                CraftIcon(name: "x", size: 20).foregroundStyle(t.ink).frame(width: TAMeasure.tap, height: TAMeasure.tap).contentShape(Rectangle())
                            }.buttonStyle(CraftPressStyle()).accessibilityLabel("Chiudi")
                        }
                        .padding(.leading, 20).padding(.trailing, 8).frame(width: full.width, height: foot)
                        .opacity(caption ? 1 : 0)
                    }
                    .background(t.surface, in: shape).clipShape(shape)
                    .contentShape(shape).onTapGesture(perform: shut)
                    .opacity(reduceMotion && !open ? 0 : 1)
                    .position(x: big ? g.size.width / 2 : small.midX, y: big ? g.size.height / 2 : small.midY)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityAction(.escape, shut)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.12)) { open = true }
            withAnimation(.easeOut(duration: 0.18).delay(reduceMotion ? 0 : 0.2)) { caption = true }
        }
    }

    private var figure: some View {
        var f = FigureView(exercise: exercise, animated: true); f.since = started; return f
    }

    private func shut() {
        guard open else { return }
        withAnimation(.easeOut(duration: 0.08)) { caption = false }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.3)) { open = false } completion: { close() }
    }
}
