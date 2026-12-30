#if os(iOS)
import SwiftUI
import UIKit

// La bacheca del Mac su una colonna: stessi riquadri, stesso ordine, stessa curva, stessa personalizzazione. Le pagine sono quelle di
// `mac/App`; qui c'è solo ciò che su un telefono è diverso: il formato diventa altezza, i riquadri crescono con i caratteri, si trascina col dito.

extension DeskSpan {
    /// Quanto è alto un riquadro su una colonna. Il contenuto riceve questa misura e decide quante righe mostrare.
    var phoneHeight: CGFloat {
        switch self {
        case .small: return 186
        case .wide: return 268
        case .tall, .full: return 386
        case .large: return 470
        case .high, .big: return 586
        }
    }
}

enum DeskRoom { @MainActor static var resizing: Bool { false } }

/// Alto quanto il contenuto, ma non meno di `least`. Aperto vale `open`, l'altezza di ciò che si è aperto.
private struct DeskFit: Layout {
    var least: CGFloat, open: CGFloat?
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 340
        return CGSize(width: w, height: open ?? natural(w, subviews))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let h = natural(bounds.width, subviews)
        for v in subviews { v.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: h)) }
    }
    private func natural(_ w: CGFloat, _ s: Subviews) -> CGFloat { max(s.contains(where: \.deskSnug) ? 0 : least, s.map { $0.sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0) }
}

private struct DeskHeadMenuKey: EnvironmentKey { static let defaultValue: (() -> AnyView)? = nil }
extension EnvironmentValues {
    /// Il menu del riquadro, tenendo premuto il titolo: sposta, formato, nascondi. Sul Mac è il clic destro.
    var deskHeadMenu: (() -> AnyView)? { get { self[DeskHeadMenuKey.self] } set { self[DeskHeadMenuKey.self] = newValue } }
}
struct DeskHeadMenu: ViewModifier {
    @Environment(\.deskHeadMenu) private var menu
    @ViewBuilder func body(content: Content) -> some View { if let menu { content.contentShape(Rectangle()).contextMenu { menu() } } else { content } }
}

struct DeskBoard<Content: View>: View {
    let page: String
    let widgets: [DeskWidget]
    let name: (String) -> String
    var summon: String?
    var fixed = false
    var row: CGFloat = DeskBoardMetrics.row
    var most = 4
    @ViewBuilder let content: (String, DeskCell) -> Content
    @ObservedObject private var boards = DeskBoards.shared
    @ObservedObject private var unfold = DeskUnfold.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskArea) private var area
    @State private var width: CGFloat = 0
    @State private var intro = true
    @State private var drag: Drag?
    @State private var scroller = DeskScroller()
    @AccessibilityFocusState private var spoken: String?
    /// In modifica i riquadri sono tutti alti uguali: con una mano si arriva da cima a fondo.
    @ScaledMetric(relativeTo: .body) private var short: CGFloat = 132
    private let space = "bacheca"
    private let gap = DeskBoardMetrics.gap
    private var editing: Bool { boards.editing == page }

    /// `grab`: dove il dito tiene il riquadro. `y`: il bordo alto, adesso.
    private struct Drag { let id: String; let grab: CGFloat; var y: CGFloat; var settling = false }

    private var shown: [DeskWidget] {
        let l = boards.layout(page, widgets)
        var list = l.shown(widgets)
        if let summon, !list.contains(where: { $0.id == summon }), let w = widgets.first(where: { $0.id == summon }) { list.insert(w, at: 0) }
        return list
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), list = shown, l = boards.layout(page, widgets), opened = unfold.top(page)
        VStack(spacing: gap) {
            if list.isEmpty { empty(t) }
            if width > 0 { ForEach(Array(list.enumerated()), id: \.element.id) { i, w in tile(w, l.span(w), i, list.count, opened, t).id("widget-\(w.id)") } }
        }
        .frame(maxWidth: .infinity, minHeight: width > 0 ? nil : 150, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Oltre, su una colonna di telefono le parole si spezzano.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .coordinateSpace(name: space)
        .background(DeskScrollFinder(scroller: scroller))
        .onChange(of: opened?.token) { _, now in if now == nil { scroller.back() } }
        .onChange(of: editing) { _, on in if !on { drag = nil } }
        .task { try? await Task.sleep(nanoseconds: 1_000_000_000); intro = false }
    }

    private func empty(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hai nascosto tutti i riquadri di questa pagina.").deskType(.body)
            Button("Ripristina la disposizione iniziale") { withAnimation(DeskMotion.reflow) { boards.reset(page, widgets) } }.buttonStyle(.desk)
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
    }

    @ViewBuilder private func tile(_ w: DeskWidget, _ span: DeskSpan, _ i: Int, _ count: Int, _ opened: DeskUnfold.Layer?, _ t: CraftTheme) -> some View {
        let mine = opened?.slot.tile == w.id, d = drag?.id == w.id ? drag : nil, up = d?.settling == false
        let high = fixed ? row : span.phoneHeight, shape = RoundedRectangle(cornerRadius: DeskTileMetrics.radius)
        // Finché l'altezza di ciò che si apre non è nota resta quella di prima: stringendosi, la pagina scorreva altrove.
        DeskFit(least: high, open: editing ? short : mine ? opened.flatMap { $0.height > 0 ? max($0.height, 60) : nil } : nil) {
            content(w.id, DeskCell(span: span, width: width, height: high))
                .environment(\.deskSlot, DeskSlot(page: page, tile: w.id, width: width, full: width))
                .environment(\.deskHeadMenu, fixed || editing || opened != nil ? nil : { AnyView(menu(w, span, i, count)) })
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .allowsHitTesting(!editing).accessibilityElement(children: editing ? .ignore : .contain).accessibilityHidden(editing)
        .background(t.surface, in: shape).clipShape(shape)
        .shadow(color: .black.opacity(up ? 0.24 : t.dark ? 0 : 0.07), radius: up ? 22 : 6, y: up ? 10 : 2)
        .overlay { if editing { veil(w, span, i, count, t) } }
        .scaleEffect(up && !DeskMotion.calm ? 1.02 : 1)
        .modifier(DeskEnter(index: i, animate: intro))
        .accessibilityElement(children: .contain).accessibilityLabel(name(w.id))
        .accessibilityActions {
            if opened == nil, !fixed {
                if i > 0 { Button("Sposta prima") { step(w.id, -1) } }
                if i < count - 1 { Button("Sposta dopo") { step(w.id, 1) } }
                ForEach(w.spans.filter { $0 != span }, id: \.self) { s in Button("Formato \(w.label(s))") { resize(w, s) } }
                Button("Nascondi") { hide(w.id) }
            }
        }
        .accessibilityFocused($spoken, equals: w.id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { r in if mine, !editing { scroller.show(r.minY, r.maxY) } }
        .offset(y: d.map { $0.settling ? 0 : $0.y - top(i) } ?? 0)
        .animation(up ? nil : DeskMotion.reflow, value: d?.y)
        .zIndex(d != nil ? 2 : mine ? 1 : 0)
        .transition(.opacity)
    }
    private func top(_ i: Int) -> CGFloat { CGFloat(i) * (short + gap) }

    /// In modifica: il velo da trascinare, i formati e «Nascondi».
    private func veil(_ w: DeskWidget, _ now: DeskSpan, _ i: Int, _ count: Int, _ t: CraftTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: DeskTileMetrics.radius)
        return ZStack(alignment: .bottom) {
            shape.fill(t.surface.opacity(0.66)).allowsHitTesting(false).accessibilityHidden(true)
            DeskLift(scroller: scroller) { phase, y in lift(w.id, i, phase, y) }.accessibilityHidden(true)
            shape.strokeBorder(t.accent(area).opacity(0.55), lineWidth: 2).allowsHitTesting(false)
            HStack(alignment: .firstTextBaseline) { Text(verbatim: name(w.id)).deskType(.head, .semibold).lineLimit(1); Spacer(minLength: 8); Image(systemName: "line.3.horizontal").deskType(.head).foregroundStyle(t.sub) }
                .padding(.horizontal, DeskTileMetrics.side).padding(.top, DeskTileMetrics.pad).frame(maxHeight: .infinity, alignment: .top)
                .background { shape.fill(t.surface).frame(height: 54).frame(maxHeight: .infinity, alignment: .top).padding(2) }
                .allowsHitTesting(false).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                tools(w, now, t)
                ScrollView(.horizontal, showsIndicators: false) { tools(w, now, t) }
            }.padding(10)
        }
    }
    private func tools(_ w: DeskWidget, _ now: DeskSpan, _ t: CraftTheme) -> some View {
        HStack(spacing: 2) {
            if w.spans.count > 1 { ForEach(w.spans, id: \.self) { s in tool(w.label(s), on: s == now, spoken: "\(L10n.s("Formato")) \(w.label(s)), \(name(w.id))", t) { resize(w, s) } } }
            tool(L10n.s("Nascondi"), on: false, spoken: "\(L10n.s("Nascondi")), \(name(w.id))", t) { hide(w.id) }
        }.padding(4).background(t.action, in: RoundedRectangle(cornerRadius: 14))
    }
    private func tool(_ title: String, on: Bool, spoken: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).deskType(.note, .semibold).foregroundStyle(t.onAction).fixedSize().padding(.horizontal, 12).frame(minHeight: 44)
                .background(t.onAction.opacity(on ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(spoken).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func menu(_ w: DeskWidget, _ now: DeskSpan, _ i: Int, _ count: Int) -> some View {
        Button("Sposta prima") { step(w.id, -1) }.disabled(i == 0)
        Button("Sposta dopo") { step(w.id, 1) }.disabled(i == count - 1)
        if w.spans.count > 1 {
            Picker("Formato", selection: Binding(get: { now }, set: { resize(w, $0) })) { ForEach(w.spans, id: \.self) { Text(w.label($0)).tag($0) } }.pickerStyle(.inline)
        }
        Button("Nascondi") { hide(w.id) }
        Divider()
        Button("Personalizza la pagina") { withAnimation(DeskMotion.pop) { boards.editing = page } }
    }

    private func change(_ edit: (inout DeskLayout) -> Void) { withAnimation(DeskMotion.reflow) { boards.change(page, widgets, edit) } }
    private func step(_ id: String, _ by: Int) {
        change { $0.step(id, by, widgets) }
        let l = boards.layout(page, widgets).shown(widgets).map(\.id)
        if let i = l.firstIndex(of: id) { say(String(localized: "\(name(id)), posto \(i + 1) di \(l.count)")) }
    }
    private func resize(_ w: DeskWidget, _ s: DeskSpan) { change { $0.resize(w, s) }; say("\(name(w.id)), \(w.label(s))") }
    private func hide(_ id: String) { change { $0.hide(id) }; say(String(localized: "\(name(id)), nascosto")) }
    private func say(_ s: String) { AccessibilityNotification.Announcement(s).post() }

    // MARK: trascinare

    /// Un attimo fermi sul riquadro, poi si trascina: senza quell'attimo il dito scorre la pagina.
    private func lift(_ id: String, _ i: Int, _ phase: DeskLift.Phase, _ y: CGFloat) {
        switch phase {
        case .began: haptic(); drag = Drag(id: id, grab: y - top(i), y: top(i)); followEdges(id)
        case .moved: moved(to: y)
        case .ended: released()
        }
    }
    private func moved(to y: CGFloat) {
        guard var d = drag, !d.settling else { return }
        d.y = y - d.grab; drag = d
        let list = boards.layout(page, widgets).shown(widgets)
        let index = max(0, min(list.count - 1, Int(((d.y + short / 2) / (short + gap)).rounded(.down))))
        if list.firstIndex(where: { $0.id == d.id }) != index { change { $0.move(d.id, to: index, widgets) }; haptic() }
    }
    private func followEdges(_ id: String) {
        Task { @MainActor in
            while let d = drag, d.id == id, !d.settling {
                let dy = scroller.nudge(d.y, d.y + short)
                if dy != 0 { moved(to: d.y + d.grab + dy) }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }
    private func released() {
        guard let id = drag?.id else { return }
        withAnimation(DeskMotion.pop) { drag?.settling = true }
        Task { @MainActor in try? await Task.sleep(nanoseconds: 300_000_000); if drag?.id == id, drag?.settling == true { drag = nil } }
    }
    private func haptic() { UISelectionFeedbackGenerator().selectionChanged() }
}

/// La vista che scorre: porta in vista il riquadro aperto e segue il dito vicino ai bordi.
@MainActor final class DeskScroller {
    weak var view: UIView?
    private var start: CGFloat?, reached: CGFloat?
    private var sv: UIScrollView? {
        var v = view?.superview
        while let x = v { if let s = x as? UIScrollView { return s }; v = x.superview }
        return nil
    }
    private func room(_ s: UIScrollView) -> (top: CGFloat, bottom: CGFloat) { (s.contentOffset.y + s.adjustedContentInset.top, s.contentOffset.y + s.bounds.height - s.adjustedContentInset.bottom) }
    /// `top` e `bottom` nella bacheca. Se non ci sta tutto, vale l'inizio.
    func show(_ top: CGFloat, _ bottom: CGFloat) {
        guard let s = sv, let view, !s.isTracking, !s.isDecelerating else { return }
        let zero = view.convert(CGPoint.zero, to: s).y, r = room(s), low = zero + top - 14, high = zero + bottom + 14
        let by = low < r.top ? low - r.top : high > r.bottom ? min(low - r.top, high - r.bottom) : 0
        if start == nil { start = s.contentOffset.y }
        reached = s.contentOffset.y + by
        if abs(by) > 1 { move(s, s.contentOffset.y + by) }
    }
    func back() {
        guard let start, let reached, let s = sv else { return }
        self.start = nil; self.reached = nil
        if abs(s.contentOffset.y - reached) < 3 { move(s, start) }
    }
    private func move(_ s: UIScrollView, _ y: CGFloat) {
        let to = CGPoint(x: s.contentOffset.x, y: max(-s.adjustedContentInset.top, min(y, max(-s.adjustedContentInset.top, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height))))
        if DeskMotion.calm || DeskMotion.off { s.contentOffset = to; return }
        UIView.animate(withDuration: 0.4 * DeskMotion.slow, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { s.contentOffset = to }
    }
    /// Un passo se il riquadro trascinato è a ridosso del bordo; restituisce di quanto si è mossa la pagina.
    func nudge(_ top: CGFloat, _ bottom: CGFloat) -> CGFloat {
        guard let s = sv, let view else { return 0 }
        let zero = view.convert(CGPoint.zero, to: s).y, r = room(s), band: CGFloat = 40
        let up = min(1, max(0, (r.top + band - (zero + top)) / band)), down = min(1, max(0, (zero + bottom - (r.bottom - band)) / band))
        guard up > 0 || down > 0 else { return 0 }
        let from = s.contentOffset.y, most = max(-s.adjustedContentInset.top, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height)
        s.contentOffset.y = max(-s.adjustedContentInset.top, min(most, from + (down - up) * 9))
        return s.contentOffset.y - from
    }
}
/// Tenere premuto e trascinare, col riconoscitore del sistema: quello di SwiftUI tratteneva lo scorrimento partito da un riquadro.
struct DeskLift: UIViewRepresentable {
    enum Phase { case began, moved, ended }
    let scroller: DeskScroller
    let run: (Phase, CGFloat) -> Void
    func makeCoordinator() -> Hand { Hand(self) }
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), g = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Hand.pressed(_:)))
        g.minimumPressDuration = 0.2; v.addGestureRecognizer(g); return v
    }
    func updateUIView(_ v: UIView, context: Context) { context.coordinator.lift = self }
    @MainActor final class Hand: NSObject {
        var lift: DeskLift
        init(_ l: DeskLift) { lift = l }
        @objc func pressed(_ g: UILongPressGestureRecognizer) {
            let y = g.location(in: lift.scroller.view).y
            switch g.state {
            case .began: lift.run(.began, y)
            case .changed: lift.run(.moved, y)
            case .ended, .cancelled, .failed: lift.run(.ended, y)
            default: break
            }
        }
    }
}
struct DeskScrollFinder: UIViewRepresentable {
    let scroller: DeskScroller
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; scroller.view = v; return v }
    func updateUIView(_ v: UIView, context: Context) { scroller.view = v }
}

// MARK: - Pagina

/// La fila dei comandi quando non entra: parte da sinistra e scorre col dito. Un pulsante che non si vede tutto non si vede; una freccia dice che ce n'è altri.
private struct PhoneBandScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var end: CGFloat = .infinity
    @State private var room: CGFloat = 0
    var body: some View {
        let more = end > room + 4
        ScrollView(.horizontal, showsIndicators: false) {
            content.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("comandi")).maxX } action: { end = $0 }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .coordinateSpace(name: "comandi").scrollClipDisabled().environment(\.deskBandScrolls, true)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.compact.right").font(.system(size: 20, weight: .semibold)).opacity(more ? 0.85 : 0).offset(x: 11)
                .animation(CraftMotion.animation(.tap), value: more).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Le misure fra testata e pagina, in un posto solo (3-bis). Dove il primo riquadro sale sulla fascia, sotto le schede c'è il posto per lui;
/// altrove la fascia finisce poco sotto le schede e la pagina comincia dopo un distacco solo.
@MainActor enum PhoneBand {
    /// Quanto la pagina comincia sopra il fondo del titolo fermo. Più della curva degli angoli (35,2 punti): con 34 restava scoperto un filo chiaro ai due bordi.
    static let under: CGFloat = 38
    static func foot(_ rise: CGFloat) -> CGFloat { 14 + 32 * rise }
    static func start(_ rise: CGFloat) -> CGFloat { 16 - 44 * rise }
    /// Com'era la fascia della scheda di prima: la nuova parte da lì.
    static var last: [CraftArea: CGFloat] = [:]
    #if DEBUG
    /// Dove finisce l'ultima riga della testata e dove comincia la pagina.
    static var foots: [CraftArea: CGFloat] = [:], starts: [CraftArea: CGFloat] = [:]
    #endif
}

/// La pagina di un'area: gli stessi argomenti del Mac, così le pagine non cambiano. In Oggi la testata scorre con la pagina; nelle altre il titolo
/// sta fermo e sotto passa la fascia con comandi, schede e nota.
struct DeskBoardPage<Trail: View, Content: View>: View {
    let area: CraftArea
    var board: String?
    let title: String
    var detail = ""
    var caption: String?
    let place: QuickNoteField.Place
    let widgets: [DeskWidget]
    let name: (String) -> String
    var lead: AnyView?
    var summon: String?
    var choices: AnyView?
    var catalog = false
    /// Serve al Mac: qui la colonna è una.
    var most = 4
    var foot: AnyView?
    @ViewBuilder let trail: Trail
    @ViewBuilder let content: (String, DeskCell) -> Content
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var boards = DeskBoards.shared
    @ObservedObject private var notes = DeskNotes.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.craftSwipe) private var swipe
    @Environment(\.deskView) private var view
    @State private var passed = false
    /// 1: il primo riquadro sale sulla fascia. 0: la pagina comincia sotto.
    @State private var rise: CGFloat?
    private var climbs: Bool { hero || !widgets.isEmpty }
    private var lift: CGFloat { rise ?? PhoneBand.last[area] ?? (climbs ? 1 : 0) }
    private func settle(_ on: Bool, first: Bool) {
        let to: CGFloat = on ? 1 : 0
        swipe?.spots[area, default: .init()].climbs = on
        if first { rise = lift }
        PhoneBand.last[area] = to
        guard rise != to else { return }
        // La fascia della scheda nuova nasce alta come quella di prima, poi si adatta con la curva di «Nota +».
        DispatchQueue.main.async { withAnimation(CraftMotion.off || CraftMotion.reduced ? nil : DeskMotion.reflow) { rise = to } }
    }
    private var page: String { board ?? area.rawValue }
    private var hero: Bool { area == .today }
    /// Il giorno sotto il titolo, scritto allo stesso modo in tutte le sezioni. Nutrizione dice quello che si sta guardando.
    /// Su Oggi il titolo dice già «Oggi»: accanto resta solo la data.
    private var day: String {
        if area == .nutrition { return detail }
        let d = NutritionWords.weekday(core.today, "EEEE d MMMM")
        return area == .today ? d.capitalizedFirst : String(localized: "Oggi, \(d)")
    }
    private func finish() { withAnimation(DeskMotion.pop) { boards.done() } }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if hero {
                GeometryReader { g in
                    ScrollView { VStack(spacing: 0) {
                        head(g.safeAreaInsets.top).background { TodayBanner(topInset: g.safeAreaInsets.top, continues: true).modifier(SwipeYield(swipe: swipe)) }
                        inside.padding(.top, 4 - PhoneHeader.under)   // «Nota +» alla stessa altezza delle altre sezioni
                    } }.modifier(PhonePlainTop()).ignoresSafeArea(edges: .top)
                        .overlay(alignment: .top) {
                            t.background.frame(height: g.safeAreaInsets.top).frame(maxHeight: .infinity, alignment: .top)
                                .ignoresSafeArea(edges: .top).opacity(passed ? 1 : 0).allowsHitTesting(false).accessibilityHidden(true)
                        }
                }
            } else {
                VStack(spacing: 0) {
                    PhoneHeader(title: title, area: area, detail: day)
                    ScrollView { inside }.padding(.top, -PhoneBand.under)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .deskControls().environment(\.deskArea, area)
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .onDisappear { if boards.editing == page { boards.done() } }
    }

    private func head(_ top: CGFloat) -> some View {
        let name = PhoneTitle(title: title, detail: day, brand: true).padding(.trailing, 14).foregroundStyle(.white)
        return name.modifier(SwipeYield(swipe: swipe))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).minY } action: { swipe?.spots[area, default: .init()].title = $0 }
            .background { if let swipe { HeadPort(swipe: swipe, area: area, title: AnyView(name.frame(maxHeight: .infinity, alignment: .top))).accessibilityHidden(true) } }
            .padding(.top, top).padding(.bottom, PhoneHeader.under).frame(maxWidth: .infinity)
    }

    private var inside: some View {
        let editing = boards.editing == page
        return VStack(spacing: 0) {
            band(editing)
            VStack(spacing: DeskBoardMetrics.gap) {
                if area == .training { PhoneRunning() }
                lead
                if !editing { DeskSharedQuestion() }
                if editing, let choices { choices.transition(.opacity) }
                if !widgets.isEmpty { DeskBoard(page: page, widgets: widgets, name: name, summon: summon, content: content) }
                // In fondo all'elenco, sotto il pollice: «Fatto» della testata a quel punto è fuori vista.
                if editing { Button { finish() } label: { Text("Fatto").frame(maxWidth: .infinity) }.buttonStyle(DeskButtonStyle(kind: .primary, tall: true)).transition(.opacity) }
                if let foot { foot.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6).padding(.top, 8) }
            }
            #if DEBUG
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).minY } action: { PhoneBand.starts[area] = $0 }
            #endif
            // `minWidth: 0`: un contenuto più largo di un pixel (colonne arrotondate) non deve allargare la pagina, e con lei il campo della nota.
            .padding(.horizontal, 16).padding(.top, PhoneBand.start(lift)).padding(.bottom, 24).frame(minWidth: 0, maxWidth: 620)
        }.frame(maxWidth: .infinity)
        .onAppear { settle(climbs, first: true) }.onChange(of: climbs) { _, on in settle(on, first: false) }
    }

    private func band(_ editing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(editing)
            under(editing).modifier(SwipeYield(swipe: swipe, row: area))
        }
        #if DEBUG
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).maxY } action: { PhoneBand.foots[area] = $0 }
        #endif
        .foregroundStyle(.white).padding(.horizontal, 16).frame(maxWidth: 620)
        .padding(.top, hero ? 8 : 8 + PhoneBand.under - 34).padding(.bottom, PhoneBand.foot(lift)).frame(maxWidth: .infinity)
        .background {
            GeometryReader { g in
                CraftBannerFill(width: g.size.width) { $0 == area ? 1 : 0 }.frame(height: g.size.height + (hero ? 0 : 500))
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 23, bottomTrailingRadius: 23)).offset(y: hero ? 0 : -500)
            }.modifier(SwipeYield(swipe: swipe))
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).maxY } action: { y in
            swipe?.spots[area, default: .init()].band = y
            if hero, passed != (y <= 0) { passed = y <= 0 }
        }
        .onChange(of: notes.open(place) && !editing, initial: true) { _, on in swipe?.spots[area, default: .init()].noted = on }
    }

    /// Nota, schede e avviso, sotto i comandi. `still`: la copia per la testata ferma di un passaggio.
    @ViewBuilder private func under(_ editing: Bool, still: SectionSwipe? = nil) -> some View {
            if notes.open(place), !editing {
                Group { if let still { QuickNoteStill(place: place, swipe: still) } else { QuickNoteField(place: place) } }
                    .environment(\.onBand, true).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
            // Sotto il campo, come sul Mac: le schede di Allenamento non lo spostano.
            if let still { DeskTabStill(swipe: still) } else { DeskTabRow() }
            if let caption { Text(verbatim: caption).deskType(.note, .medium).opacity(0.92).fixedSize(horizontal: false, vertical: true) }
            if editing { Text(verbatim: L10n.s("Tieni premuto un riquadro e trascinalo. Scegli il formato o nascondilo.")).deskType(.note, .medium).fixedSize(horizontal: false, vertical: true).transition(.opacity) }
            if editing, !catalog { hidden }
    }

    /// La fila nella pagina, e le sue copie per la testata ferma di un passaggio.
    private func header(_ editing: Bool) -> some View {
        commands(editing).coordinateSpace(name: "fila")
            .modifier(SwipeYield(swipe: swipe, row: area))
            .onPreferenceChange(BandPieces.self) { p in MainActor.assumeIsolated { swipe?.spots[area, default: .init()].pieces = p } }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("sezioni")).minY } action: { swipe?.report(area, row: $0) }
            .background {
                if let swipe {
                    RowPort(swipe: swipe, area: area, row: copy(commands(editing)), more: copy(VStack(alignment: .leading, spacing: 12) { under(editing, still: swipe) })).accessibilityHidden(true)
                }
            }
    }
    private func copy(_ v: some View) -> AnyView {
        AnyView(v.padding(.horizontal, 16).frame(maxWidth: 620).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .foregroundStyle(.white).deskControls().environment(\.deskArea, area).environment(\.deskView, view))
    }
    /// I comandi del Mac, con la nota per prima e ferma al margine del titolo. Se non ci stanno perde il nome prima «Personalizza», poi gli altri, poi la nota.
    private func commands(_ editing: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            row(editing)
            row(editing, all: true)
            row(editing, all: true, note: true)
            // Alta uguale: anche quando i comandi scorrono, il campo sotto non si muove. Crescono quanto il titolo, così scorrono di rado.
            PhoneBandScroll { row(editing, all: true, note: true) }
        }.frame(height: DeskTouch.least).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    private func row(_ editing: Bool, all: Bool = false, note: Bool = false) -> some View {
        // Un gruppo solo a sinistra. La nota è la prima, al margine: così resta nello stesso punto con uno o tre comandi accanto.
        HStack(spacing: 10) {
            if editing {
                Group {
                if boards.before[page] != nil { Button("Annulla il ripristino") { withAnimation(DeskMotion.reflow) { boards.undoReset(page) } } }
                else { Button("Ripristina") { withAnimation(DeskMotion.reflow) { boards.reset(page, widgets) } }.accessibilityHint("Torna alla disposizione iniziale") }
                Button("Fatto", action: finish).buttonStyle(DeskBandButton(main: true))
                }.deskBandPiece(.rest)
            } else {
                DeskNoteButtons(place: place).environment(\.deskBandBare, note)
                trail.deskBandPiece(.rest)
                if !widgets.isEmpty {
                    Button { DeskUnfold.shared.leave { withAnimation(DeskMotion.pop) { boards.editing = page } } } label: { Label("Personalizza", image: "icon-gear") }
                        .environment(\.deskBandBare, true).accessibilityHint("Sposta, ridimensiona o nascondi i riquadri").deskBandPiece(.gear)
                }
            }
        }.environment(\.deskBandBare, all).buttonStyle(DeskBandButton()).menuStyle(.button).menuIndicator(.hidden).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// I riquadri nascosti da rimettere, dove non c'è un catalogo.
    @ViewBuilder private var hidden: some View {
        let l = boards.layout(page, widgets).put(away: widgets)
        if !l.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(l, id: \.id) { w in
                        Button { withAnimation(DeskMotion.reflow) { boards.change(page, widgets) { $0.add(w.id) } } } label: { Label { Text(name(w.id)) } icon: { Image(systemName: "plus") } }
                            .accessibilityLabel("\(L10n.s("Aggiungi")), \(name(w.id))")
                    }
                }.buttonStyle(DeskBandButton())
            }
        }
    }
}

/// Il primo campo del riquadro aperto: sul telefono la tastiera coprirebbe metà di ciò che si è appena aperto, quindi si aspetta il tocco.
@MainActor final class DeskFirstField { func focus() {} }
#endif
