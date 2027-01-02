import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// I riquadri che si aprono sul posto. `.deskUnfold` prende il posto di `.sheet` dentro un riquadro: il contenuto diventa il modulo
// (piccolo) oppure il riquadro prende tutta la riga e gli altri scendono (grande). La disposizione salvata non cambia mai: chiudendo si torna
// a quella. Fuori da una bacheca, dove non c'è un riquadro che possa aprirsi, resta un foglio.

/// Ciò che è aperto adesso: un riquadro solo in tutta l'app. Gli strati in più sono passaggi dentro lo stesso riquadro (un elenco, poi una voce).
@MainActor final class DeskUnfold: ObservableObject {
    static let shared = DeskUnfold()
    struct Layer { let token: UUID; let slot: DeskSlot; let big: Bool; let title: String; let close: () -> Void; var height: CGFloat = 0
        /// Aperto sotto una riga: fa crescere ciò che lo contiene, non è un riquadro della bacheca.
        var line = false
    }
    struct Ask { let token: UUID; let leave: () -> Void, stay: () -> Void }
    @Published private(set) var layers: [Layer] = []
    /// La domanda sulle modifiche non salvate, dentro il riquadro.
    @Published private(set) var asking: Ask?
    /// Chi ha scritto qualcosa che non è ancora salvato. Non pubblicato: scrivere non ridisegna la bacheca.
    private var drafts: Set<UUID> = []
    /// Chi fa la domanda da sé, con le sue parole e al suo posto.
    private var words: [UUID: String] = [:]

    func top(_ page: String) -> Layer? { layers.last { !$0.line }.flatMap { $0.slot.page == page ? $0 : nil } }
    func shows(_ token: UUID) -> Bool { layers.contains { $0.token == token } }
    var unsaved: Bool { layers.contains { drafts.contains($0.token) } }

    func open(_ l: Layer) {
        guard !shows(l.token) else { return }
        if let now = layers.first, now.slot.page != l.slot.page || now.slot.tile != l.slot.tile { leave(stay: l.close) { self.push(l) } } else { push(l) }
    }
    private func push(_ l: Layer) {
        withAnimation(DeskMotion.unfold) { layers.append(l) }
        say(String(localized: "Aperto: \(l.title)"))
    }
    /// Il riquadro si è chiuso da sé, per esempio dopo un salvataggio.
    func closed(_ token: UUID) {
        guard let i = layers.firstIndex(where: { $0.token == token }) else { return }
        let gone = layers[i...], title = layers[i].title
        gone.forEach { drafts.remove($0.token); words[$0.token] = nil }
        if let a = asking, gone.contains(where: { $0.token == a.token }) { asking = nil }
        withAnimation(DeskMotion.unfold) { layers.removeSubrange(i...) }
        gone.reversed().forEach { if $0.token != token { $0.close() } }
        say(String(localized: "Chiuso: \(title)"))
    }
    /// Prima di andare altrove: con modifiche non salvate decide la persona, altrimenti si chiude e si va.
    func leave(stay: @escaping () -> Void = {}, _ then: @escaping () -> Void) {
        if let l = layers.last(where: { drafts.contains($0.token) }) { ask(Ask(token: l.token, leave: { self.shut(l); self.leave(stay: stay, then) }, stay: stay)) }
        else { closeAll(); then() }
    }
    /// Esc, e «Chiudi». Conta anche ciò che si sta scrivendo in un riquadro aperto dentro questo.
    func back(_ token: UUID) {
        guard let i = layers.firstIndex(where: { $0.token == token }) else { return }
        let l = layers[i]
        if asking != nil { keep() } else if let d = layers[i...].last(where: { drafts.contains($0.token) }) { ask(Ask(token: d.token, leave: { self.shut(d); self.back(token) }, stay: {})) } else { l.close() }
    }
    private func ask(_ a: Ask) {
        asking?.stay()
        withAnimation(CraftMotion.animation(.fade)) { asking = a }
        say(words[a.token] ?? L10n.s("Hai modifiche non salvate."))
    }
    func keep() { let a = asking; withAnimation(CraftMotion.animation(.fade)) { asking = nil }; a?.stay() }
    func discard() { let a = asking; asking = nil; if let a { drafts.remove(a.token) }; a?.leave() }
    private func closeAll() { if let first = layers.first { shut(first) } }
    /// Chiude quello e ciò che ha dentro. Quelli che lo contengono restano: se hanno modifiche, si chiede anche di quelle.
    private func shut(_ l: Layer) { closed(l.token); l.close() }

    func draft(_ token: UUID, _ on: Bool, words w: String? = nil) { if on { drafts.insert(token) } else { drafts.remove(token) }; words[token] = on ? w : nil }
    func speaks(_ token: UUID) -> Bool { words[token] != nil }
    func height(_ token: UUID, _ h: CGFloat) {
        guard let i = layers.firstIndex(where: { $0.token == token }), abs(layers[i].height - h) > 0.5 else { return }
        withAnimation(DeskMotion.unfold) { layers[i].height = h }
    }
    private func say(_ s: String) { AccessibilityNotification.Announcement(s).post() }
}

/// Il riquadro in cui ci si trova, messo dalla bacheca. `full` è la larghezza di una riga intera.
struct DeskSlot: Equatable { let page: String, tile: String; let width, full: CGFloat }
private struct DeskSlotKey: EnvironmentKey { static let defaultValue: DeskSlot? = nil }
private struct DeskPanelKey: EnvironmentKey { static let defaultValue: UUID? = nil }
private struct DeskPaddedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var deskSlot: DeskSlot? { get { self[DeskSlotKey.self] } set { self[DeskSlotKey.self] = newValue } }
    /// Il modulo è dentro un riquadro aperto, non in un foglio.
    var deskPanelToken: UUID? { get { self[DeskPanelKey.self] } set { self[DeskPanelKey.self] = newValue } }
    var deskPadded: Bool { get { self[DeskPaddedKey.self] } set { self[DeskPaddedKey.self] = newValue } }
}
/// Chiude il foglio o il riquadro aperto in cui ci si trova.
@propertyWrapper struct DeskDismiss: DynamicProperty {
    @Environment(\.dismiss) private var sheet
    @Environment(\.deskClose) private var tile
    init() {}
    @MainActor var wrappedValue: () -> Void { if let tile { return tile }; let s = sheet; return { s() } }
}
private struct DeskCloseKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues { fileprivate var deskClose: (() -> Void)? { get { self[DeskCloseKey.self] } set { self[DeskCloseKey.self] = newValue } } }
extension DeskMotion {
    /// La molla della bacheca. Con «Riduci movimento» i riquadri cambiano posto subito e il contenuto si dissolve.
    static var unfold: Animation? { reflow ?? CraftMotion.animation(.fade) }
    /// Il contenuto di un riquadro che lascia il posto a un altro. In chiusura dura quanto il riquadro impiega a stringersi:
    /// se sparisse prima, resterebbe per un attimo un grande riquadro bianco.
    static func swap(_ opening: Bool) -> Animation? { off ? nil : .easeInOut(duration: (opening ? 0.22 : 0.42) * slow) }
}

enum DeskUnfoldForm: Equatable {
    /// Il contenuto diventa il modulo. Se il riquadro è più stretto di `least` prende la riga intera.
    case inside(least: CGFloat = 270)
    case row
}

extension View {
    /// `bare`: il contenuto ha già i margini di un riquadro.
    func deskUnfold<Item: Identifiable, V: View>(item: Binding<Item?>, _ form: DeskUnfoldForm = .row, title: String, bare: Bool = false, @ViewBuilder content: @escaping (Item) -> V) -> some View {
        modifier(DeskUnfoldModifier(item: item, form: form, title: title, bare: bare, panel: content))
    }
    func deskUnfold<V: View>(isPresented: Binding<Bool>, _ form: DeskUnfoldForm = .row, title: String, bare: Bool = false, @ViewBuilder content: @escaping () -> V) -> some View {
        deskUnfold(item: Binding<DeskOnly?>(get: { isPresented.wrappedValue ? DeskOnly() : nil }, set: { isPresented.wrappedValue = $0 != nil }), form, title: title, bare: bare) { _ in content() }
    }
    /// Misura e fondo di un foglio; dentro un riquadro aperto prende lo spazio che c'è, fino a `inside`.
    func deskSheet(width: CGFloat, height: CGFloat? = nil, pad: CGFloat = 0, inside: CGFloat = .infinity) -> some View { modifier(DeskSheetSize(width: width, height: height, pad: pad, inside: inside)) }
    /// «Annulla» risponde a Esc nei fogli. In un riquadro aperto Esc lo gestisce il riquadro, che chiede delle modifiche non salvate.
    func deskCancel() -> some View { modifier(DeskCancel()) }
    /// Ciò che si sta scrivendo: se cambia rispetto a com'era all'apertura, chiudendo si chiede.
    func deskDraft<V: Equatable>(_ value: V) -> some View { modifier(DeskDraft(value: value)) }
    /// Come `deskDraft`, quando il modulo sa già che cosa è salvato e resta aperto dopo il salvataggio.
    func deskUnsaved(_ on: Bool) -> some View { modifier(DeskUnsaved(on: on)) }
    /// Come `deskUnsaved`, con parole proprie: la domanda prende il posto di questa vista, senza cambiarne l'altezza.
    func deskUnsavedHere(_ on: Bool, _ text: String) -> some View { modifier(DeskAskHere(on: on, text: text)) }
    /// Il comando che ha aperto il riquadro: chiudendo, tastiera e VoiceOver tornano qui.
    func deskOpener(_ open: Bool) -> some View { modifier(DeskOpener(open: open)) }
}
extension View {
    /// Fuori dalle bacheche: il modulo si apre sotto la riga che lo ha chiesto e la pagina scende. Con `instead` prende il posto del contenuto,
    /// per esempio la colonna di destra di un elenco.
    func deskBelow<Item: Identifiable, V: View>(item: Binding<Item?>, title: String, instead: Bool = false, @ViewBuilder content: @escaping (Item) -> V) -> some View {
        modifier(DeskBelowModifier(item: item, title: title, instead: instead, panel: content))
    }
    func deskBelow<V: View>(isPresented: Binding<Bool>, title: String, instead: Bool = false, @ViewBuilder content: @escaping () -> V) -> some View {
        deskBelow(item: Binding<DeskOnly?>(get: { isPresented.wrappedValue ? DeskOnly() : nil }, set: { isPresented.wrappedValue = $0 != nil }), title: title, instead: instead) { _ in content() }
    }
}
struct DeskOnly: Identifiable { let id = 0 }

private struct DeskUnfoldModifier<Item: Identifiable, Panel: View>: ViewModifier {
    @Binding var item: Item?
    let form: DeskUnfoldForm, title: String, bare: Bool
    let panel: (Item) -> Panel
    @Environment(\.deskSlot) private var slot
    /// Aperto dentro un altro riquadro aperto: i margini ci sono già e la larghezza è quella che resta.
    @Environment(\.deskPadded) private var padded
    @ObservedObject private var store = DeskUnfold.shared
    @State private var token = UUID()

    @ViewBuilder func body(content: Content) -> some View {
        if let slot {
            let on = item != nil && store.shows(token)
            content.opacity(on ? 0 : 1).disabled(on).allowsHitTesting(!on).accessibilityHidden(on)
                .overlay(alignment: .topLeading) {
                    if on, let item { DeskUnfoldPanel(token: token, bare: bare, close: { self.item = nil }) { panel(item).id(item.id) }
                        // A tutta riga la larghezza è già quella finale, anche mentre il riquadro si stringe: i testi non vanno a capo da capo.
                        .frame(width: big(slot) ? slot.full - (padded ? DeskTileMetrics.side * 2 : 0) : nil, alignment: .topLeading).transition(.opacity) }
                }
                // La bacheca toglie il movimento a ciò che cambia misura: la dissolvenza fra riquadro e contenuto aperto va chiesta qui.
                .animation(DeskMotion.swap(on), value: on)
                .onChange(of: item?.id, initial: true) { _, now in
                    if now == nil { store.closed(token) } else { store.open(.init(token: token, slot: slot, big: big(slot), title: L10n.s(title), close: { item = nil })) }
                }
                .onDisappear { store.closed(token) }
        } else { content.sheet(item: $item, content: panel) }
    }
    private func big(_ s: DeskSlot) -> Bool { if case .inside(let least) = form { return s.width < least } else { return true } }
}

private struct DeskBelowModifier<Item: Identifiable, Panel: View>: ViewModifier {
    @Binding var item: Item?
    let title: String, instead: Bool
    let panel: (Item) -> Panel
    @Environment(\.deskSlot) private var slot
    @Environment(\.deskPanelToken) private var parent
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var store = DeskUnfold.shared
    @State private var token = UUID()

    func body(content: Content) -> some View {
        let on = item != nil && store.shows(token)
        VStack(alignment: .leading, spacing: instead ? 0 : 10) {
            if !(instead && on) { content.transition(.opacity) }
            if on, let item {
                if instead { ScrollView { box(item) }.transition(.opacity) } else { box(item).transition(.opacity) }
            }
        }
        .onChange(of: item?.id, initial: true) { _, now in
            if now == nil { store.closed(token); return }
            // Dentro un riquadro già aperto è un passaggio di quel riquadro; altrove è una riga a sé.
            let place = parent != nil ? slot : nil
            store.open(.init(token: token, slot: place ?? DeskSlot(page: "riga-\(token)", tile: "", width: 0, full: 0), big: false, title: L10n.s(title), close: { item = nil }, line: true))
        }
        .onDisappear { store.closed(token) }
    }
    private func box(_ item: Item) -> some View {
        DeskUnfoldPanel(token: token, bare: false, close: { self.item = nil }) { panel(item).id(item.id) }
            .environment(\.deskPadded, false)
            .background(CraftTheme(dark: scheme == .dark).background, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Il contenuto aperto: dice quanto è alto, chiede delle modifiche non salvate, dà il fuoco al primo campo.
private struct DeskUnfoldPanel<Content: View>: View {
    let token: UUID, bare: Bool, close: () -> Void
    @ViewBuilder let content: Content
    @ObservedObject private var store = DeskUnfold.shared
    @Environment(\.deskPadded) private var padded
    @State private var finder = DeskFirstField()

    var body: some View {
        let pad = !bare && !padded, top = store.layers.last?.token == token
        VStack(alignment: .leading, spacing: 12) {
            content.deskControls().environment(\.deskPanelToken, token).environment(\.deskClose, close).environment(\.deskPadded, padded || !bare)
            if store.asking?.token == token, !store.speaks(token) { question.padding(.horizontal, bare ? DeskTileMetrics.side : 0).padding(.bottom, bare ? DeskTileMetrics.pad : 0).transition(.opacity) }
        }
        .padding(.vertical, pad ? DeskTileMetrics.pad + 2 : 0).padding(.horizontal, pad ? DeskTileMetrics.side : 0)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { store.height(token, $0 + (padded ? DeskTileMetrics.pad * 2 + 4 : 0)) }
        .background { Button("Chiudi") { store.back(token) }.keyboardShortcut(top ? .cancelAction : nil).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        #if os(macOS)
        .background(DeskFieldFinder(finder: finder, token: token))
        #else
        .background(DeskInView())
        #endif
        .accessibilityAction(.escape) { store.back(token) }
        .task { try? await Task.sleep(nanoseconds: 90_000_000); finder.focus() }
    }
    private var question: some View { DeskAsk(text: L10n.s("Hai modifiche non salvate."), stay: "Continua a scrivere").modifier(DeskAskLook()).background(DeskInView()) }
}
private struct DeskAsk: View {
    let text: String, stay: LocalizedStringKey
    private var asked: some View { Text(text).deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true) }
    @ViewBuilder private var answers: some View {
        Button(stay) { DeskUnfold.shared.keep() }.fixedSize()
        Button("Scarta", role: .destructive) { DeskUnfold.shared.discard() }.fixedSize()
    }
    var body: some View {
        // In un riquadro stretto i pulsanti vanno sotto, con il nome intero.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { asked.fixedSize(); Spacer(minLength: 0); answers }
            VStack(alignment: .leading, spacing: 8) { asked; HStack(spacing: 8) { answers }.frame(maxWidth: .infinity, alignment: .trailing) }
        }
    }
}
/// La domanda al posto di ciò che c'era, senza cambiare altezza: il riquadro non si allunga e quelli accanto restano fermi.
private struct DeskAskHere: ViewModifier {
    let on: Bool, text: String
    @Environment(\.deskPanelToken) private var token
    @ObservedObject private var store = DeskUnfold.shared
    func body(content: Content) -> some View {
        let asking = token != nil && store.asking?.token == token
        content.opacity(asking ? 0 : 1).disabled(asking).accessibilityHidden(asking)
            .overlay { if asking { DeskAsk(text: text, stay: "Continua").accessibilityElement(children: .contain).transition(.opacity) } }
            .onChange(of: on ? text : nil, initial: true) { _, now in if let token { store.draft(token, now != nil, words: now) } }
    }
}
private struct DeskAskLook: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.padding(12).background(CraftTheme(dark: scheme == .dark).background, in: RoundedRectangle(cornerRadius: 14)).accessibilityElement(children: .contain)
    }
}

private struct DeskSheetSize: ViewModifier {
    let width: CGFloat, height: CGFloat?, pad: CGFloat, inside: CGFloat
    @Environment(\.deskPanelToken) private var token
    @ViewBuilder func body(content: Content) -> some View {
        if token == nil { content.padding(pad).deskSheetSize(width, height).deskSheet() }
        else { content.frame(maxWidth: inside, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .topLeading) }
    }
}
private struct DeskCancel: ViewModifier {
    @Environment(\.deskPanelToken) private var token
    func body(content: Content) -> some View { content.keyboardShortcut(token == nil ? .cancelAction : nil) }
}
private struct DeskDraft<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.deskPanelToken) private var token
    @State private var first: V?
    func body(content: Content) -> some View {
        content
            // Un giro dopo: il modulo prima si riempie con ciò che era salvato.
            .task { try? await Task.sleep(nanoseconds: 60_000_000); if first == nil { first = value } }
            .onChange(of: value) { _, now in if let token, let first { DeskUnfold.shared.draft(token, now != first) } }
    }
}
private struct DeskUnsaved: ViewModifier {
    let on: Bool
    @Environment(\.deskPanelToken) private var token
    func body(content: Content) -> some View { content.onChange(of: on, initial: true) { _, now in if let token { DeskUnfold.shared.draft(token, now) } } }
}
private struct DeskOpener: ViewModifier {
    let open: Bool
    @FocusState private var focus: Bool
    @AccessibilityFocusState private var spoken: Bool
    func body(content: Content) -> some View {
        content.focused($focus).accessibilityFocused($spoken)
            .onChange(of: open) { was, now in
                guard was, !now else { return }
                Task { @MainActor in try? await Task.sleep(nanoseconds: 60_000_000); focus = true; spoken = true }
            }
    }
}

#if os(macOS)
/// Il primo campo di testo del riquadro aperto.
@MainActor private final class DeskFirstField {
    weak var view: NSView?
    func focus() {
        guard let view, let w = view.window, let root = w.contentView else { return }
        let box = view.convert(view.bounds, to: nil)
        if let now = w.firstResponder as? NSView, now is NSText, box.intersects(now.convert(now.bounds, to: nil)) { return }
        var found: [(NSTextField, CGRect)] = []
        func walk(_ v: NSView) {
            if v.isHiddenOrHasHiddenAncestor { return }
            if let f = v as? NSTextField, f.isEditable, f.isEnabled { let r = f.convert(f.bounds, to: nil); if box.contains(CGPoint(x: r.midX, y: r.midY)) { found.append((f, r)) } }
            v.subviews.forEach(walk)
        }
        walk(root)
        if let f = found.min(by: { abs($0.1.maxY - $1.1.maxY) > 8 ? $0.1.maxY > $1.1.maxY : $0.1.minX < $1.1.minX }) { w.makeFirstResponder(f.0) }
        else if w.firstResponder is NSText { w.makeFirstResponder(nil) }
    }
}
/// Dove sta un riquadro aperto nella finestra: serve alle prove, per cercare i campi lì dentro.
final class DeskPanelMark: NSView { var token: UUID? }
private struct DeskFieldFinder: NSViewRepresentable {
    let finder: DeskFirstField, token: UUID
    func makeNSView(context: Context) -> NSView { let v = DeskPanelMark(); v.token = token; finder.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { finder.view = v }
}
#endif

#if os(macOS)
/// La domanda nasce in fondo al modulo: se da dove si è premuto «Chiudi» non si vede, la pagina scorre fin lì.
struct DeskInView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Mark() }
    func updateNSView(_ v: NSView, context: Context) {}
    final class Mark: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Quando il modulo le ha già fatto posto.
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 380_000_000); if let self { self.scrollToVisible(self.bounds.insetBy(dx: 0, dy: -12)) } }
        }
    }
}
#endif

#if os(iOS)
/// Un modulo aperto da un altro punto («Registra», «Aggiungi» in basso, un rimando) può nascere fuori dallo schermo: la pagina scorre finché si vede.
/// Se si vede già tutto non si muove niente.
struct DeskInView: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { let v = Mark(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) {}
    final class Mark: UIView {
        private var asked = false
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !asked else { return }
            asked = true
            // Quando la pagina ha già fatto posto al modulo.
            Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 380_000_000); self?.show() }
        }
        private func show() {
            var up = superview
            while let u = up, !((u as? UIScrollView).map { $0.contentSize.height > $0.bounds.height && $0.bounds.width > 250 && $0.contentSize.width <= $0.bounds.width + 1 } ?? false) { up = u.superview }
            guard let page = up as? UIScrollView, let w = window, !page.isTracking, !page.isDragging else { return }
            let me = convert(bounds, to: page), inset = page.adjustedContentInset
            let above = max(inset.top, w.safeAreaInsets.top) + 12, below = inset.bottom + 12
            let first = page.contentOffset.y + above, last = page.contentOffset.y + page.bounds.height - below
            guard me.minY < first || me.maxY > last else { return }
            let room = page.bounds.height - above - below
            let want = me.height <= room && me.minY >= first ? me.maxY - page.bounds.height + below : me.minY - above
            let y = min(max(-inset.top, want), max(-inset.top, page.contentSize.height + inset.bottom - page.bounds.height))
            guard abs(y - page.contentOffset.y) > 1 else { return }
            page.setContentOffset(CGPoint(x: page.contentOffset.x, y: y), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}
#endif
