import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// La pagina di un'area: testata a colori con la nota veloce, e sotto la bacheca dei widget. I widget si spostano, cambiano
// formato e si nascondono; ordine e posti li calcola `DeskGrid`. La pagina dice solo quali widget ha e come si disegnano in un certo spazio.

/// Le disposizioni salvate, una per pagina, solo su questo Mac. Nelle prove `disk` prende il posto delle preferenze: non si toccano quelle vere.
@MainActor final class DeskBoards: ObservableObject {
    static let shared = DeskBoards()
    @Published private var raw: [String: Data] = [:]
    /// La disposizione di prima di «Ripristina», finché si resta in modifica.
    @Published private(set) var before: [String: DeskLayout] = [:]
    @Published var editing: String?
    private var disk: [String: Data] = [:]
    /// I riquadri di ogni pagina già aperta: servono a dire se due disposizioni si vedono uguali.
    private(set) var known: [String: [DeskWidget]] = [:]
    private func key(_ page: String) -> String { "desk.board.\(page)" }

    func layout(_ page: String, _ widgets: [DeskWidget]) -> DeskLayout {
        known[page] = widgets
        return DeskLayout.read(data(page), widgets).neverEmpty(widgets)
    }
    private func data(_ page: String) -> Data? { raw[page] ?? (CraftLaunch.remembers ? UserDefaults.standard.data(forKey: key(page)) ?? earlier(page) : disk[key(page)]) }

    // Per la disposizione condivisa.
    func saved(_ page: String) -> String? { data(page).flatMap { String(data: $0, encoding: .utf8) } }
    func initial(_ page: String) -> String? { known[page].flatMap { DeskLayout.initial($0).data }.flatMap { String(data: $0, encoding: .utf8) } }
    func same(_ page: String, _ a: String?, _ b: String) -> Bool {
        guard a != b else { return true }
        // Senza riquadri («Comincia da qui») non si può dire: sembrerebbero sempre uguali.
        guard let w = known[page], !w.isEmpty else { return false }
        let x = DeskLayout.read(a.map { Data($0.utf8) }, w), y = DeskLayout.read(Data(b.utf8), w)
        return x.shown(w).map(\.id) == y.shown(w).map(\.id) && x.shown(w).allSatisfy { x.span($0) == y.span($0) }
    }
    func receive(_ page: String, _ text: String) { before[page] = nil; keep(page, Data(text.utf8)) }
    func text(_ key: String) -> String? { CraftLaunch.remembers ? UserDefaults.standard.string(forKey: key) : disk[key].flatMap { String(data: $0, encoding: .utf8) } }
    func set(_ key: String, _ value: String?) { if CraftLaunch.remembers { UserDefaults.standard.set(value, forKey: key) } else { disk[key] = value.map { Data($0.utf8) } } }
    func forget(_ pages: [String]) {
        for p in pages {
            disk[key(p)] = nil
            if CraftLaunch.remembers { UserDefaults.standard.removeObject(forKey: key(p)); UserDefaults.standard.removeObject(forKey: "phone.board.\(p)") }
        }
        before = [:]; raw = [:]
    }
    /// Sul telefono: ordine e riquadri nascosti scelti prima che la bacheca fosse quella del Mac.
    private func earlier(_ page: String) -> Data? {
        #if os(iOS)
        let d = UserDefaults.standard.data(forKey: "phone.board.\(page)")
        return page == CraftArea.mind.rawValue ? Self.renamed(d) : d
        #else
        return nil
        #endif
    }
    /// Nel Diario del telefono tre riquadri avevano un altro nome: chi li aveva nascosti o spostati li ritrova così.
    static func renamed(_ d: Data?) -> Data? {
        guard let d, var l = try? JSONDecoder().decode(DeskLayout.self, from: d) else { return d }
        let new = ["write": "scrivi", "pause": "medita", "reread": "rileggi"]
        l.order = l.order.map { new[$0] ?? $0 }; l.hidden = Set(l.hidden.map { new[$0] ?? $0 }); l.added = l.added.map { Set($0.map { new[$0] ?? $0 }) }
        return l.data
    }
    func change(_ page: String, _ widgets: [DeskWidget], _ edit: (inout DeskLayout) -> Void) {
        var l = layout(page, widgets); edit(&l); before[page] = nil; write(page, l)
    }
    func reset(_ page: String, _ widgets: [DeskWidget]) { let old = layout(page, widgets); write(page, .initial(widgets)); before[page] = old }
    func undoReset(_ page: String) { if let l = before[page] { before[page] = nil; write(page, l) } }
    func done() { let page = editing; editing = nil; before = [:]; if let page, self === DeskBoards.shared { DeskShared.shared.changed(page) } }
    private func write(_ page: String, _ l: DeskLayout) {
        keep(page, l.data)
        if self === DeskBoards.shared { DeskShared.shared.changed(page) }
    }
    private func keep(_ page: String, _ d: Data?) {
        raw[page] = d
        if CraftLaunch.remembers { UserDefaults.standard.set(d, forKey: key(page)) } else { disk[key(page)] = d }
    }
    #if DEBUG
    /// Come riaprendo l'app: si rilegge ciò che è stato salvato, o un testo rovinato.
    func reopen(_ page: String, ruined: Bool = false) { if ruined { disk[key(page)] = Data("{\"order\":7".utf8) }; editing = nil; before = [:]; raw = [:] }
    #endif
}

extension DeskWidget {
    /// Il nome di una misura dipende da quante ne ha il riquadro, non dalla sua forma.
    func label(_ s: DeskSpan) -> String {
        guard let i = spans.firstIndex(of: s), i > 0 else { return L10n.s("Piccolo") }
        return i == spans.count - 1 ? L10n.s("Grande") : L10n.s("Medio")
    }
}

/// Lo spazio dato a un widget: il contenuto si adatta a questo, non si taglia. L'altezza è il massimo da cui contare quante voci mostrare: il
/// riquadro è poi alto quanto ciò che contiene.
struct DeskCell: Equatable {
    let span: DeskSpan
    let width, height: CGFloat
    var inside: CGFloat { width - DeskTileMetrics.side * 2 }
    var tall: Bool { height > DeskBoardMetrics.row * 1.5 }
    /// Quello che resta sotto il titolo.
    var inner: CGFloat { height - DeskTileMetrics.pad * 2 - DeskTileMetrics.head }
    /// Quante righe alte `h` ci stanno, tolto ciò che è già occupato.
    func rows(_ h: CGFloat, less: CGFloat = 0) -> Int { max(0, Int((inner - less) / h)) }
}
enum DeskBoardMetrics { static let row: CGFloat = 186, gap: CGFloat = 14, widest: CGFloat = 2600, side: CGFloat = 26 }
/// Quanto è grande almeno ciò che si tocca: 44 punti con il dito, niente con il puntatore.
enum DeskTouch {
    #if os(iOS)
    static let least: CGFloat = 44
    #else
    static let least: CGFloat = 0
    #endif
}
/// Due cose sulla stessa riga. Sul telefono, con i caratteri molto grandi, la seconda va sotto e nessuna si taglia.
struct DeskPair<A: View, B: View>: View {
    var align: VerticalAlignment = .center, spacing: CGFloat? = 12, least: CGFloat = 8
    @ViewBuilder let first: A
    @ViewBuilder let second: B
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        if DeskTouch.least > 0, type.isAccessibilitySize { VStack(alignment: .leading, spacing: 4) { first; second }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8) }
        else { HStack(alignment: align, spacing: spacing) { first; Spacer(minLength: least); second } }
    }
}
/// Cose affiancate sul Mac, una sotto l'altra sul telefono.
struct DeskSide<Content: View>: View {
    var align: VerticalAlignment = .center, spacing: CGFloat = 10
    @ViewBuilder let content: Content
    var body: some View {
        if DeskTouch.least > 0 { VStack(alignment: .leading, spacing: 8) { content } } else { HStack(alignment: align, spacing: spacing) { content } }
    }
}
/// Un elenco che sul Mac scorre in uno spazio fisso. Sul telefono scorre la pagina: uno scorrimento dentro l'altro ferma il dito.
struct DeskScrollOnMac<Content: View>: View {
    let high: CGFloat
    @ViewBuilder let content: Content
    var body: some View { if DeskTouch.least > 0 { content } else { ScrollView { content }.frame(maxHeight: high) } }
}
/// I comandi di una voce: in fila; sul telefono vanno a capo invece di uscire dal bordo.
struct DeskLinks<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder let content: Content
    var body: some View { if DeskTouch.least > 0 { LibFlow(spacing: 14) { content } } else { HStack(spacing: spacing) { content } } }
}
extension View {
    /// La colonna a sinistra di una riga. Sul telefono non è una colonna: la data sta sopra il titolo, larga quanto serve.
    @ViewBuilder func deskLead(_ w: CGFloat) -> some View { if DeskTouch.least > 0 { self } else { frame(width: w, alignment: .leading) } }
}
/// I menu sopra un elenco, su una riga alta `high`. Sul telefono, con i caratteri molto grandi, uno sotto l'altro.
struct DeskMenus<Content: View>: View {
    var high: CGFloat?, spacing: CGFloat? = 10
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        if DeskTouch.least > 0, type.isAccessibilitySize { VStack(alignment: .leading, spacing: 8) { content }.fixedSize(horizontal: false, vertical: true) }
        else { HStack(spacing: spacing) { content }.frame(height: high) }
    }
}
/// Quante righe al massimo; sul telefono, con i caratteri molto grandi, quante ne servono.
private struct DeskLines: ViewModifier {
    let n: Int
    @Environment(\.dynamicTypeSize) private var type
    func body(content: Content) -> some View {
        let free = DeskTouch.least > 0 && type.isAccessibilitySize
        content.lineLimit(free ? nil : n).fixedSize(horizontal: false, vertical: free)
    }
}
extension View { func deskLines(_ n: Int) -> some View { modifier(DeskLines(n: n)) } }
private struct DeskSnugKey: LayoutValueKey { static let defaultValue = false }
extension LayoutSubview { var deskSnug: Bool { self[DeskSnugKey.self] } }
extension View {
    /// Il riquadro è alto quanto ciò che contiene, senza vuoti; sul Mac crescono insieme quelli della stessa riga. Un grafico deve dichiarare la sua altezza.
    func deskSnug(_ on: Bool = true) -> some View { layoutValue(key: DeskSnugKey.self, value: on) }
}
enum DeskTileMetrics { static let pad: CGFloat = 16, side: CGFloat = 20, head: CGFloat = 44, radius: CGFloat = 22 }

#if os(macOS)
/// Lo spazio della pagina, deciso dalla finestra una volta sola.
enum DeskRoom {
    /// Qualcuno sta tirando il bordo della finestra.
    @MainActor static var resizing: Bool { NSApp.windows.contains { $0.inLiveResize } }
}
#endif
private struct DeskRoomKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
extension EnvironmentValues { var deskRoom: CGFloat? { get { self[DeskRoomKey.self] } set { self[DeskRoomKey.self] = newValue } } }

#if os(macOS)
// MARK: - Pagina

/// Titolo e giorno: gli stessi, nello stesso punto, in ogni pagina di un'area.
struct DeskHeading: View {
    let title: String
    var detail = ""
    /// Una frase al posto della riga della data, subito sotto il titolo. `wraps`: a capo, quando accanto ai comandi non ci sta intera.
    var caption: String?
    var wraps = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.s(title)).deskType(.title, .semibold).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            if let caption {
                if wraps {
                    // Occupa una riga sola come nelle altre sezioni, e la seconda scende nello spazio sotto: comandi e nota restano fermi.
                    Text(verbatim: " ").deskType(.body, .medium).accessibilityHidden(true).frame(width: 300, alignment: .leading)
                        .overlay(alignment: .topLeading) { Text(verbatim: caption).deskType(.note, .medium).opacity(0.92).frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
                } else { Text(verbatim: caption).deskType(.body, .medium).opacity(0.92).fixedSize() }
            }
            // Senza data lo spazio resta: il campo della nota non sale.
            else { Text(verbatim: detail.isEmpty ? " " : detail).deskType(.body, .medium).lineLimit(1).minimumScaleFactor(0.8).opacity(0.92).accessibilityHidden(detail.isEmpty) }
        }.frame(width: caption == nil ? 190 : nil, alignment: .leading).deskStay("titolo \(title) \(detail)")
    }
}

struct DeskBoardPage<Trail: View, Content: View>: View {
    let area: CraftArea
    /// La disposizione di una pagina che divide l'area con altre; senza, quella dell'area.
    var board: String?
    let title: String
    /// Una riga breve accanto al titolo, per esempio il giorno.
    var detail = ""
    /// Una frase da vedere sempre, per esteso: sta subito sotto il titolo.
    var caption: String?
    let place: QuickNoteField.Place
    let widgets: [DeskWidget]
    let name: (String) -> String
    /// Quello che sta sopra la bacheca, quando c'è: per esempio il primo avvio.
    var lead: AnyView?
    /// Un widget nascosto che qualcuno ha chiesto: si vede finché serve, in cima, senza rimetterlo nella disposizione.
    var summon: String?
    /// Ciò che si sceglie personalizzando, oltre ai riquadri: in Allenamento, che cosa si allena.
    var choices: AnyView?
    /// I riquadri da rimettere sono nel catalogo di `choices`: la fila in testata non li ripete.
    var catalog = false
    /// Quante colonne al massimo.
    var most = 4
    /// In fondo alla pagina, sotto i riquadri: resta anche con tutti i riquadri nascosti.
    var foot: AnyView?
    @ViewBuilder let trail: Trail
    @ViewBuilder let content: (String, DeskCell) -> Content
    @ObservedObject private var boards = DeskBoards.shared
    @ObservedObject private var notes = DeskNotes.shared
    @Environment(\.deskLayer) private var layer
    private var page: String { board ?? area.rawValue }
    /// L'altezza che si vede: anche una pagina corta arriva in fondo, e sotto i riquadri c'è sfondo su cui fare clic.
    @State private var seen: CGFloat = 0
    /// Un clic sullo sfondo conferma, come «Fatto».
    private func finish() { withAnimation(DeskMotion.pop) { boards.done() } }

    var body: some View {
        let editing = boards.editing == page
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                band(editing)
                    .background { if editing { Color.clear.contentShape(Rectangle()).onTapGesture {} } }
                VStack(spacing: DeskBoardMetrics.gap) {
                    lead
                    if !editing { DeskSharedQuestion() }
                    if editing, let choices { choices.background { Color.clear.contentShape(Rectangle()).onTapGesture {} }.transition(.opacity) }
                    if !widgets.isEmpty { DeskBoard(page: page, widgets: widgets, name: name, summon: summon, most: most, content: content) }
                    if let foot { foot.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 8) }
                }
                    .deskPart(.body).padding(.horizontal, DeskBoardMetrics.side).padding(.top, -50).padding(.bottom, 32)
                    .frame(maxWidth: DeskBoardMetrics.widest).frame(maxWidth: .infinity)
            }.frame(maxWidth: .infinity, minHeight: seen, alignment: .top)
            .background { if editing { Color.clear.contentShape(Rectangle()).onTapGesture(perform: finish).accessibilityHidden(true) } }
        }
        .onGeometryChange(for: CGFloat.self) { max(0, $0.size.height - $0.safeAreaInsets.top - $0.safeAreaInsets.bottom) } action: { seen = $0 }
        .environment(\.deskArea, area)
        .onDisappear { if boards.editing == page { boards.done() } }
    }

    private func band(_ editing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Una riga sola, alta uguale in tutte le sezioni: il titolo a sinistra, tutti i comandi insieme a destra, la nota per prima. Se non ci
            // stanno si stringono prima loro, poi «Chiedi», poi gli spazi; la nota tiene il nome; per ultimo scorrono, senza andare a capo.
            if caption != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) { heading(); commands(editing) }
                    HStack(alignment: .center, spacing: 16) { heading(); commands(editing, gear: true) }
                    HStack(alignment: .center, spacing: 16) { heading(); commands(editing, gear: true, all: true) }
                    HStack(alignment: .center, spacing: 16) { heading(wraps: true); fitting(editing) }
                }
            } else { HStack(alignment: .center, spacing: 16) { heading(); fitting(editing) } }
            // La nota resta al suo posto anche in modifica, solo nascosta: quello che si è scritto non si perde.
            let open = notes.open(place)
            if open || editing {
                ZStack(alignment: .topLeading) {
                    if open {
                        QuickNoteField(place: place).environment(\.onBand, true).environment(\.noteSpot) { layer?.report(note: editing ? nil : $0) }.opacity(editing ? 0 : 1).allowsHitTesting(!editing).disabled(editing).accessibilityHidden(editing)
                            .onDisappear { layer?.report(note: nil) }
                    }
                    if editing { tray }
                }.transition(.opacity).deskPart(.head)
            }
            // Sotto il campo, così il campo sta nello stesso punto anche dove ci sono le schede.
            DeskTabRow().deskStay("schede")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, DeskBoardMetrics.side + 12).padding(.top, 20).padding(.bottom, 70)
        .frame(maxWidth: DeskBoardMetrics.widest).frame(maxWidth: .infinity)
        .background {
            GeometryReader { g in
                // Sopra la testata lo stesso fondo continua: tirando la pagina verso il basso non si scopre una fascia vuota.
                DeskBandFill(area: area).frame(height: g.size.height + 400)
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28)).offset(y: -400)
            }.padding(.horizontal, 14).deskPart(.band)
        }.deskBand()
    }

    private func heading(wraps: Bool = false) -> some View {
        DeskHeading(title: title, detail: detail, caption: caption, wraps: wraps)
    }
    private func fitting(_ editing: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            commands(editing)
            commands(editing, gear: true)
            commands(editing, gear: true, all: true)
            commands(editing, gear: true, all: true, note: true)
            commands(editing, gear: true, all: true, note: true, gap: 8)
            commands(editing, gear: true, all: true, note: true, gap: 5)
            commands(editing, gear: true, all: true, note: true, slides: true, gap: 5)
        }
    }
    private func commands(_ editing: Bool, gear: Bool = false, all: Bool = false, note: Bool = false, slides: Bool = false, gap: CGFloat = 12) -> some View {
        HStack(spacing: gap) {
            Spacer(minLength: 0)
            if editing { tools.deskStay("modifica \(page)") }
            else {
                DeskNoteButtons(place: place).environment(\.deskBandBare, note)
                if slides { ScrollView(.horizontal, showsIndicators: false) { rest(gear, gap) }.scrollBounceBehavior(.basedOnSize) } else { rest(gear, gap) }
            }
        }.environment(\.deskBandBare, all).buttonStyle(DeskBandButton()).menuStyle(.button).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
    }
    private func rest(_ gear: Bool, _ gap: CGFloat) -> some View {
        HStack(spacing: gap) {
                trail
                if !widgets.isEmpty { Button { DeskUnfold.shared.leave { withAnimation(DeskMotion.pop) { boards.editing = page } } } label: { Label("Personalizza", image: "icon-gear") }.environment(\.deskBandBare, gear).help(L10n.s("Sposta, ridimensiona o nascondi i riquadri")).deskStay("personalizza \(gear)") }
        }.fixedSize()
    }

    @ViewBuilder private var tools: some View {
        if boards.before[page] != nil { Button("Annulla il ripristino") { withAnimation(DeskMotion.reflow) { boards.undoReset(page) } } }
        else { Button("Ripristina") { withAnimation(DeskMotion.reflow) { boards.reset(page, widgets) } }.help(L10n.s("Torna alla disposizione iniziale")) }
        Button("Fatto", action: finish).buttonStyle(DeskBandButton(main: true)).keyboardShortcut(.cancelAction)
    }
    /// Che cosa si può fare, e i widget nascosti da rimettere.
    private var tray: some View {
        let hidden = catalog ? [] : boards.layout(page, widgets).put(away: widgets)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Text("Trascina i riquadri, scegli il formato o nascondili.").deskType(.body, .medium)
                ForEach(hidden, id: \.id) { w in
                    Button { act { $0.add(w.id) } } label: { Label { Text(name(w.id)) } icon: { Image(systemName: "plus") } }.accessibilityLabel("\(L10n.s("Aggiungi")), \(name(w.id))")
                }
            }.buttonStyle(DeskBandButton()).frame(minHeight: 54)
        }.scrollBounceBehavior(.basedOnSize)
    }
    private func act(_ edit: (inout DeskLayout) -> Void) { withAnimation(DeskMotion.reflow) { boards.change(page, widgets, edit) } }
}
#endif
/// Il fondo della testata: il colore dell'area; Oggi ha i quattro colori. Uguale in chiaro e in scuro, il testo sopra è sempre bianco.
struct DeskBandFill: View {
    let area: CraftArea
    var body: some View { LinearGradient(stops: area.bandStops, startPoint: .leading, endPoint: .init(x: 1, y: 0.62)) }
}

/// Pulsante sulla testata a colori.
struct DeskBandButton: ButtonStyle {
    var main = false
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration, main: main) }
    private struct Look: View {
        let configuration: Configuration, main: Bool
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.deskBandBare) private var bare
        @Environment(\.deskBandScrolls) private var scrolls
        var body: some View {
            Group { if bare { configuration.label.labelStyle(.iconOnly) } else { configuration.label.labelStyle(.titleAndIcon) } }.deskType(.body, .semibold).lineLimit(1)
                .foregroundStyle(main ? Color(hex: 0x12151A) : .white).padding(.horizontal, DeskTouch.least == 0 ? 15 : bare ? 12 : 14).frame(minWidth: DeskTouch.least, minHeight: max(36, DeskTouch.least))
                .background(.white.opacity(main ? (hover ? 0.9 : 1) : hover ? 0.28 : 0.18), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.55)
                .scaleEffect(configuration.isPressed && !CraftMotion.reduced ? 0.97 : 1).animation(CraftMotion.animation(.tap), value: configuration.isPressed)
                .onHover { hover = $0 }
                .modifier(DeskWholeOnly(on: scrolls))
        }
    }
}
/// «Altro» sulla testata: solo il nome, uguale ovunque; dove il nome non entra, solo i puntini.
struct DeskOther: View {
    @Environment(\.deskBandBare) private var bare
    var body: some View { if bare { Image(systemName: "ellipsis") } else { Text("Altro") } }
}
private struct DeskWholeOnly: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.scrollTransition(.animated(.easeOut(duration: 0.12)).threshold(.visible(0.97))) { v, phase in v.opacity(phase.isIdentity ? 1 : 0) } } else { content }
    }
}

// MARK: - Scheda

/// La scheda di un widget: icona, titolo, al massimo un'azione, e il contenuto nello spazio che resta.
struct DeskTile<Content: View>: View {
    let icon: String, title: String
    var area: CraftArea = .today
    var action: (title: String, spoken: String, run: () -> Void)?
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskSlot) private var slot
    @Environment(\.dynamicTypeSize) private var type
    @ObservedObject private var unfold = DeskUnfold.shared
    /// Il comando ha aperto questo riquadro: chiudendo, tastiera e VoiceOver tornano a lui.
    @State private var pressed = false
    private var here: Bool { slot != nil && unfold.layers.first?.slot.tile == slot?.tile && unfold.layers.first?.slot.page == slot?.page }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), below = DeskTouch.least > 0 && type.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                DeskGlyph(name: icon, area: area, size: 32)
                if !below { heading.lineLimit(1) }
                Spacer(minLength: 6)
                if let action { Button(L10n.s(action.title)) { pressed = true; action.run() }.buttonStyle(.deskLink).fixedSize(horizontal: !below, vertical: true).accessibilityLabel(L10n.s(action.spoken)).deskOpener(pressed && here) }
            }.deskHeight(32).padding(.bottom, DeskTileMetrics.head - 32).modifier(DeskHeadMenu())
            if below { heading.fixedSize(horizontal: false, vertical: true).padding(.bottom, 12) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.vertical, DeskTileMetrics.pad).padding(.horizontal, DeskTileMetrics.side).foregroundStyle(t.ink).environment(\.deskArea, area)
        .onChange(of: here) { _, on in if !on { pressed = false } }
    }
    private var heading: some View { Text(L10n.s(title)).deskType(.head, .semibold).tracking(-0.3).accessibilityAddTraits(.isHeader) }
}

/// Riga sottile fra due voci.
struct DeskLine: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1).accessibilityHidden(true) }
}

#if os(macOS)
/// Il menu di un riquadro, solo dove la griglia si personalizza.
private struct DeskTileMenu<Items: View>: ViewModifier {
    let on: Bool
    @ViewBuilder let items: () -> Items
    @ViewBuilder func body(content: Content) -> some View { if on { content.contextMenu(menuItems: items) } else { content } }
}

struct DeskHeadMenu: ViewModifier { func body(content: Content) -> some View { content } }

/// Solo per le prove: segna dove sta e quanto è grande un riquadro a ogni fotogramma. Nell'app vera non fa niente.
struct DeskTrace: ViewModifier {
    let name: String
    /// Conta solo ciò che si vede: la bacheca appena nata resta trasparente finché non sa le sue altezze.
    var visible = true
    #if DEBUG
    static var on = false
    static var seen: [(name: String, at: Date, rect: CGRect)] = []
    /// Quanto è rimasta nascosta ogni bacheca nata mentre si registra.
    static var hidden: [String: TimeInterval] = [:]
    private static var born: [String: Date] = [:]
    static func wait(_ page: String, _ shown: Bool) {
        guard on else { return }
        if !shown { born[page] = Date(); hidden[page] = .infinity } else { hidden[page] = born[page].map { Date().timeIntervalSince($0) } ?? 0; born[page] = nil }
    }
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("palco")) } action: { if Self.on, visible { Self.seen.append((name, Date(), $0)) } }
    }
    #else
    func body(content: Content) -> some View { content }
    #endif
}

// MARK: - Bacheca

struct DeskBoard<Content: View>: View {
    let page: String
    let widgets: [DeskWidget]
    let name: (String) -> String
    var summon: String?
    /// Una griglia che non si personalizza: niente menu, niente «Nascondi» (Impostazioni).
    var fixed = false
    var row: CGFloat = DeskBoardMetrics.row
    var most = 4
    @ViewBuilder let content: (String, DeskCell) -> Content
    @ObservedObject private var boards = DeskBoards.shared
    @ObservedObject private var unfold = DeskUnfold.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.deskArea) private var area
    @Environment(\.deskRoom) private var room
    @State private var measured: CGFloat = 0
    /// Il numero di colonne che si vede: finché non cambia, ridimensionando la finestra i riquadri seguono il bordo senza molla.
    @State private var settled = 0
    /// La larghezza a movimento finito; quella misurata solo in una finestra a sé.
    private var width: CGFloat { room.map { max(0, min(DeskBoardMetrics.widest, $0) - DeskBoardMetrics.side * 2) } ?? measured }
    /// Quanto è alto il contenuto di ogni riquadro. `DeskHeights` lo ricorda: tornando sulla pagina niente si sposta.
    @State private var high: [String: CGFloat] = [:]
    @State private var drag: Drag?
    @State private var press: Press?
    @State private var intro = true
    @GestureState private var down = false
    @State private var scroller = DeskScroller()
    @FocusState private var focus: String?
    @AccessibilityFocusState private var spoken: String?
    private let space = "bacheca"
    private let gap = DeskBoardMetrics.gap
    private var editing: Bool { boards.editing == page }

    private struct Press { let id: String; let start: CGPoint; var at: CGPoint; var armed = false, dead = false; var grab: CGPoint? }
    /// Fotografia di quando si afferra: si decide su quella, così gli altri che si spostano non cambiano il bersaglio.
    private struct Drag { let id: String; let rect: CGRect; let map: DeskMap; var origin: CGPoint; var lifted = false, settling = false }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let columns = DeskLayout.columns(width, most: most), map = map(columns), places = map.places, opened = unfold.top(page)
        // I widget stanno sopra uno spazio vuoto: con le loro misure non impediscono alla pagina di stringersi.
        Color.clear.frame(height: places.isEmpty ? (width > 0 ? 150 : 1) : map.height)
        .overlay(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
            if width > 0, places.isEmpty { empty(t) }
            if let d = drag, let p = places.first(where: { $0.id == d.id }) {
                let r = rect(p.id, map)
                RoundedRectangle(cornerRadius: DeskTileMetrics.radius).strokeBorder(t.sub.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY).accessibilityHidden(true)
            }
            // Punti d'arrivo per `scrollTo("widget-…")`: lo spostamento dei widget non conta per lo scorrimento.
            ForEach(places, id: \.id) { p in
                VStack(spacing: 0) { Color.clear.frame(height: rect(p.id, map).minY); Color.clear.frame(height: 1).id("widget-\(p.id)") }.frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
            }
            ForEach(Array(places.enumerated()), id: \.element.id) { i, p in tile(p, i, places.count, columns, map, opened, t) }
        }
        // Appena nata, la bacheca si mostra quando ogni riquadro ha la sua altezza: un istante, e nessuno si accorcia o si allunga davanti a chi guarda.
        .opacity(ready(columns) ? 1 : 0)
        #if DEBUG
        .onChange(of: width > 0 && ready(columns), initial: true) { _, on in DeskTrace.wait(page, on) }
        #endif
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured = $0 }
        // All'inizio le altezze si scoprono: il riquadro nasce già alla sua, senza muoversi.
        .animation(intro ? nil : DeskMotion.unfold, value: map)
        .onChange(of: columns, initial: true) { _, n in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { settled = n } }
        .contentShape(Rectangle())
        .simultaneousGesture(gesture, including: fixed ? .subviews : .all)
        // Fra un riquadro e l'altro è sfondo: un clic lì conferma. Sui riquadri no, nemmeno alla fine di un trascinamento.
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(space)).onEnded { v in
            guard editing, drag == nil, !places.isEmpty, !places.contains(where: { rect($0.id, map).contains(v.location) }) else { return }
            withAnimation(DeskMotion.pop) { boards.done() }
        }, including: editing ? .all : .subviews)
        .coordinateSpace(name: space)
        .background(DeskScrollFinder(scroller: scroller))
        .onChange(of: opened?.token) { _, now in if now == nil { scroller.back() } }
        .onChange(of: opened.map { [$0.slot.tile, "\($0.height)"] }) { _, now in if let now, let f = map.frames[now[0]], opened?.height ?? 0 > 0 { scroller.show(f.y, f.y + f.h) } }
        .onChange(of: editing) { _, on in if !on { drag = nil; press?.dead = true; focus = nil } }
        .onChange(of: down) { _, on in if !on { released() } }   // anche se il sistema interrompe il gesto
        .task { try? await Task.sleep(nanoseconds: 1_000_000_000); intro = false }
    }

    /// Le altezze si misurano sui riquadri chiusi: uno già aperto (una richiesta da un'altra pagina) si confronta con il suo posto da chiuso.
    /// Quelle ricordate non bastano: possono venire da un'altra larghezza, e il riquadro cambierebbe misura davanti a chi guarda.
    private func ready(_ columns: Int) -> Bool {
        fixed || !intro || map(columns, open: false).places.allSatisfy { high[key($0)] != nil }
    }
    private func key(_ p: DeskPlace) -> String { "\(page)/\(p.id)/\(p.span.rawValue)/\(p.w)x\(deep(p))" }
    /// Le righe della sua misura, anche quando con pochi dati ne occupa una sola: l'altezza del contenuto non cambia con il posto, e la scelta resta ferma.
    private func deep(_ p: DeskPlace) -> Int { max(p.h, p.span.rows(DeskLayout.columns(width, most: most))) }
    /// Il massimo da cui il contenuto conta le sue voci: dipende solo dalla misura, così altezza e contenuto non si rincorrono.
    private func limit(_ p: DeskPlace) -> CGFloat { CGFloat(deep(p)) * (row + gap) - gap }
    private func rect(_ id: String, _ m: DeskMap) -> CGRect { m.frames[id].map { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h) } ?? .zero }
    /// I posti di adesso: la disposizione salvata, più il riquadro aperto e quello nascosto che qualcuno ha chiesto.
    private func map(_ columns: Int, open: Bool = true) -> DeskMap {
        guard width > 0 else { return DeskMap(places: [], frames: [:]) }
        let l = boards.layout(page, widgets)
        var list = l.shown(widgets).map { (id: $0.id, span: l.span($0)) }
        if let summon, !list.contains(where: { $0.id == summon }), let w = widgets.first(where: { $0.id == summon }) { list.insert((id: w.id, span: l.span(w)), at: 0) }
        let o = open ? unfold.top(page).map { DeskOpened(id: $0.slot.tile, big: $0.big, height: $0.height) } : nil
        let known: ((DeskPlace) -> Double?)? = fixed ? nil : { p in (high[key(p)] ?? DeskHeights.known[key(p)]).map { Double($0) } }
        return DeskLayout.map(list, columns: columns, width: width, row: row, gap: gap, high: known, open: o)
    }
    private func empty(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hai nascosto tutti i riquadri di questa pagina.").deskType(.body)
            Button("Ripristina la disposizione iniziale") { withAnimation(DeskMotion.reflow) { boards.reset(page, widgets) } }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
    }

    // MARK: un widget

    @ViewBuilder private func tile(_ p: DeskPlace, _ i: Int, _ count: Int, _ columns: Int, _ map: DeskMap, _ opened: DeskUnfold.Layer?, _ t: CraftTheme) -> some View {
        let r = rect(p.id, map), mine = opened?.slot.tile == p.id, d = drag?.id == p.id ? drag : nil, up = d != nil && d?.lifted == true && d?.settling == false && !DeskMotion.calm
        let at = d.map { $0.settling ? r.origin : $0.origin } ?? r.origin
        let w = widgets.first { $0.id == p.id } ?? DeskWidget(p.id)
        // Aperto, il contenuto di sotto resta com'era: chiudendo lo si ritrova uguale.
        let closed = mine ? self.map(columns, open: false) : map, still = rect(p.id, closed), place = closed.places.first { $0.id == p.id } ?? p
        DeskGauge(least: limit(place)) {
            content(p.id, DeskCell(span: p.span, width: still.width, height: limit(place)))
                .environment(\.deskSlot, DeskSlot(page: page, tile: p.id, width: still.width, full: width))
            if !fixed { DeskProbe(place: key(place)) { h in if h > 0 { DeskHeights.last["\(page)/\(p.id)"] = h }; if h > 0, high[key(place)] != h { high[key(place)] = h; DeskHeights.known[key(place)] = h } } }
        }
            .frame(width: r.width, height: r.height, alignment: .topLeading)
            // Il contenuto prende subito la misura finale e il riquadro la raggiunge: i testi non si ricompongono a ogni fotogramma.
            .transaction(value: r.size) { $0.animation = nil }
            .frame(width: r.width, height: r.height, alignment: .topLeading)
            .allowsHitTesting(!editing)
            .background(t.surface, in: RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
            .clipShape(RoundedRectangle(cornerRadius: DeskTileMetrics.radius))
            .shadow(color: .black.opacity(up ? 0.24 : t.dark ? 0 : 0.07), radius: up ? 22 : 6, y: up ? 10 : 2)
            .overlay {
                // Fuoco e tasti stanno sul velo: sul widget, `focusable(false)` toglierebbe il fuoco anche a campi e pulsanti che contiene.
                if editing { frame(p, w, t)
                    .focusable().focused($focus, equals: p.id).focusEffectDisabled()
                    .onKeyPress(keys: [.leftArrow, .upArrow]) { _ in step(p.id, -1); return .handled }
                    .onKeyPress(keys: [.rightArrow, .downArrow]) { _ in step(p.id, 1); return .handled }
                    .onKeyPress(.space) { cycle(w, p.span); return .handled }
                    .onKeyPress(keys: [.delete, .deleteForward, KeyEquivalent("\u{7F}")]) { _ in hide(p.id); return .handled }
                }
            }
            .modifier(DeskTrace(name: "\(page)/\(p.id)", visible: ready(columns)))
            .scaleEffect(up ? 1.02 : 1)
            .modifier(DeskEnter(index: i, animate: intro))
            .modifier(DeskTileMenu(on: !fixed) { if opened == nil { menu(w, p.span, i, count) } })
            .accessibilityElement(children: .contain).accessibilityLabel(name(p.id))
            .accessibilityActions {
                if opened == nil, !fixed {
                if i > 0 { Button("Sposta prima") { step(p.id, -1) } }
                if i < count - 1 { Button("Sposta dopo") { step(p.id, 1) } }
                ForEach(w.spans.filter { $0 != p.span }, id: \.self) { s in Button("Formato \(w.label(s))") { resize(w, s) } }
                Button("Nascondi") { hide(p.id) }
                }
            }
            .accessibilityFocused($spoken, equals: p.id)
            .offset(x: at.x, y: at.y)
            // Quello che si trascina segue il puntatore, senza la molla degli altri.
            .animation(intro || (d != nil && d?.settling == false) || (columns == settled && DeskRoom.resizing) ? nil : DeskMotion.reflow, value: CGRect(origin: at, size: r.size))
            .zIndex(d != nil ? 2 : mine ? 1 : 0)
            .transition(.opacity)
    }

    /// In modifica: un velo da afferrare e, al centro, formati e «Nascondi».
    private func frame(_ p: DeskPlace, _ w: DeskWidget, _ t: CraftTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: DeskTileMetrics.radius), tint = t.accent(area)
        return ZStack {
            shape.fill(t.surface.opacity(0.58)).contentShape(shape).help(L10n.s("Trascina per spostare")).accessibilityHidden(true)
            shape.strokeBorder(focus == p.id ? t.ink : tint.opacity(0.55), lineWidth: focus == p.id ? 3 : 2)
            HStack(spacing: 2) {
                if w.spans.count > 1 { ForEach(w.spans, id: \.self) { s in tool(w.label(s), on: s == p.span, spoken: "\(L10n.s("Formato")) \(w.label(s)), \(name(p.id))", t) { resize(w, s) } } }
                tool(L10n.s("Nascondi"), on: false, spoken: "\(L10n.s("Nascondi")), \(name(p.id))", t) { hide(p.id) }
            }.padding(5).background(t.action, in: RoundedRectangle(cornerRadius: 14)).shadow(color: .black.opacity(0.18), radius: 9, y: 6)
        }
    }
    private func tool(_ title: String, on: Bool, spoken: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).deskType(.note, .semibold).foregroundStyle(t.onAction).fixedSize().padding(.horizontal, 11).frame(height: 34)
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
        Button("Personalizza la pagina") { boards.editing = page }
    }

    private func change(_ edit: (inout DeskLayout) -> Void) { withAnimation(DeskMotion.reflow) { boards.change(page, widgets, edit) } }
    private func step(_ id: String, _ by: Int) {
        change { $0.step(id, by, widgets) }
        let l = boards.layout(page, widgets).shown(widgets).map(\.id)
        if let i = l.firstIndex(of: id) { say(String(localized: "\(name(id)), posto \(i + 1) di \(l.count)")) }
    }
    private func resize(_ w: DeskWidget, _ s: DeskSpan) { change { $0.resize(w, s) }; say("\(name(w.id)), \(w.label(s))") }
    private func cycle(_ w: DeskWidget, _ now: DeskSpan) { if let i = w.spans.firstIndex(of: now) { resize(w, w.spans[(i + 1) % w.spans.count]) } }
    private func hide(_ id: String) { change { $0.hide(id) }; say(String(localized: "\(name(id)), nascosto")) }
    private func say(_ s: String) { AccessibilityNotification.Announcement(s).post() }

    // MARK: trascinare

    /// Un gesto solo, sulla bacheca: il widget cambia posto mentre lo si trascina. Fuori dalla modifica si entra tenendo premuto da fermi.
    private var gesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
            .updating($down) { _, s, _ in s = true }
            .onChanged { v in
                if press == nil || press?.start != v.startLocation { begin(v.startLocation) }
                guard var p = press, !p.dead else { return }
                p.at = v.location
                let far = hypot(v.translation.width, v.translation.height)
                if !p.armed { if far > 8 { p.dead = true }; press = p; return }
                if p.grab == nil, far > 3 { p.grab = v.location }
                press = p
                if let g = p.grab { moved(p.id, start: g, at: v.location) }
            }
            .onEnded { _ in released() }
    }
    /// La bacheca chiusa, con le altezze vere: su questa si afferra e si decide dove cade.
    private var placed: DeskMap { map(DeskLayout.columns(width, most: most), open: false) }
    private func begin(_ at: CGPoint) {
        let m = placed
        guard drag == nil, let p = m.places.first(where: { rect($0.id, m).contains(at) }) else { press = nil; return }
        guard unfold.layers.isEmpty else { press = nil; return }   // con un riquadro aperto non si trascina
        press = Press(id: p.id, start: at, at: at, armed: editing)
        guard !editing else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let now = press, now.start == at, now.id == p.id, !now.dead, !now.armed, !editing else { return }
            press?.armed = true; withAnimation(DeskMotion.pop) { boards.editing = page }; haptic()
        }
    }
    private func moved(_ id: String, start: CGPoint, at p: CGPoint) {
        let n = DeskLayout.columns(width, most: most)
        if drag == nil {
            let m = placed, r = rect(id, m)
            guard m.frames[id] != nil else { return }
            drag = Drag(id: id, rect: r, map: m, origin: r.origin)
            DispatchQueue.main.async { withAnimation(DeskMotion.pop) { drag?.lifted = true } }
            followEdges(id)
        }
        guard var d = drag, d.id == id, !d.settling else { return }
        d.origin = CGPoint(x: d.rect.minX + p.x - start.x, y: d.rect.minY + p.y - start.y)
        drag = d
        let one = (width - gap * CGFloat(n - 1)) / CGFloat(n) + gap
        let index = DeskLayout.target(id, x: p.x / one, y: d.map.line(p.y), d.map.places)
        if boards.layout(page, widgets).shown(widgets).firstIndex(where: { $0.id == id }) != index { change { $0.move(id, to: index, widgets) }; haptic() }
    }
    /// Vicino al bordo alto o basso la pagina scorre da sola, finché si trascina.
    private func followEdges(_ id: String) {
        Task { @MainActor in
            while let d = drag, d.id == id, !d.settling, press != nil {
                let dy = scroller.nudge()
                if dy != 0, var p = press, let g = p.grab { p.at.y += dy; press = p; moved(id, start: g, at: p.at) }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }
    private func released() {
        press = nil
        guard let id = drag?.id, drag?.settling == false else { return }
        withAnimation(DeskMotion.pop) { drag?.settling = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if drag?.id == id, drag?.settling == true { drag = nil }
        }
    }
    private func haptic() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
}

/// Le altezze già viste, finché l'app è aperta. `last`: quella di adesso di ogni riquadro, «pagina/riquadro»; la leggono le prove.
@MainActor enum DeskHeights { static var known: [String: CGFloat] = [:], last: [String: CGFloat] = [:] }

/// Dà al contenuto il posto del riquadro e misura quanto sarebbe alto da solo: l'ultimo elemento, invisibile, ha quell'altezza.
private struct DeskGauge: Layout {
    /// Per chi non è `deskSnug`: l'altezza della sua misura.
    let least: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 340, height: proposal.height ?? least)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let own = subviews.filter { !$0[DeskProbeKey.self] }, snug = own.contains(where: \.deskSnug)
        for v in own { v.place(at: b.origin, anchor: .topLeading, proposal: ProposedViewSize(width: b.width, height: b.height)) }
        guard let probe = subviews.first(where: { $0[DeskProbeKey.self] }) else { return }
        let h = own.map { $0.sizeThatFits(ProposedViewSize(width: b.width, height: nil)).height }.max() ?? 0
        probe.place(at: b.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: max(snug ? 0 : least, h).rounded(.up)))
    }
}
private struct DeskProbeKey: LayoutValueKey { static let defaultValue = false }
private struct DeskProbe: View {
    /// Cambiato posto si misura di nuovo: se l'altezza è la stessa il sistema non avviserebbe, e la riga resterebbe con quella di riserva.
    let place: String
    let told: (CGFloat) -> Void
    var body: some View {
        Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { told($0) }.id(place)
            .allowsHitTesting(false).accessibilityHidden(true).layoutValue(key: DeskProbeKey.self, value: true)
    }
}

/// La vista che scorre, per farla avanzare mentre si trascina un widget vicino al bordo.
@MainActor private final class DeskScroller {
    weak var view: NSView?
    private var start: CGFloat?, reached: CGFloat?, glide: Task<Void, Never>?
    /// Porta in vista il riquadro aperto, da `top` a `bottom` nella bacheca. Se non ci sta tutto, vale l'inizio.
    func show(_ top: CGFloat, _ bottom: CGFloat) {
        guard let view, let sv = view.enclosingScrollView, let doc = sv.documentView, doc.isFlipped else { return }
        let clip = sv.contentView, zero = view.convert(view.bounds, to: doc).minY, now = clip.bounds.origin.y, inset = clip.contentInsets.top
        let low = zero + top - 14 - inset, high = zero + bottom + 14 - clip.bounds.height
        let to = low < now ? low : high > now ? min(low, high) : now
        if start == nil { start = now }
        reached = to
        if abs(to - now) > 1 { move(to) }
    }
    /// Chiudendo si torna dove si era, se nel frattempo la persona non è andata altrove.
    func back() {
        guard let start, let reached, let sv = view?.enclosingScrollView else { return }
        self.start = nil; self.reached = nil
        // Richiudendo la pagina si accorcia, e il sistema può averla già tirata su: conta il punto più basso che le resta.
        let y = sv.contentView.bounds.origin.y, limit = max(0, (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height)
        if glide != nil || abs(y - reached) < 3 || abs(y - min(reached, limit)) < 3 { move(start) }
    }
    private func move(_ to: CGFloat) {
        glide?.cancel()
        glide = Task { @MainActor [weak self] in
            guard let sv = self?.view?.enclosingScrollView else { return }
            let clip = sv.contentView, from = clip.bounds.origin.y, began = ProcessInfo.processInfo.systemUptime, long = DeskMotion.calm || DeskMotion.off ? 0.01 : 0.36 * DeskMotion.slow
            var last = from
            while !Task.isCancelled {
                let k = min(1, (ProcessInfo.processInfo.systemUptime - began) / long), e = 1 - pow(1 - k, 3)
                // La persona ha scorso: comanda lei.
                if abs(clip.bounds.origin.y - last) > 2 { break }
                let doc = sv.documentView?.frame.height ?? 0
                last = max(-clip.contentInsets.top, min(from + (to - from) * e, max(0, doc - clip.bounds.height)))
                clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: last)); sv.reflectScrolledClipView(clip)
                if k >= 1 { break }
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            // Dove si è arrivati davvero: la fine della pagina può venire prima.
            if !Task.isCancelled { self?.glide = nil; if self?.reached != nil { self?.reached = last } }
        }
    }
    /// Scorre di un passo se il puntatore è a meno di 70 punti dal bordo; restituisce di quanto si è mossa.
    func nudge() -> CGFloat {
        guard let view, let w = view.window, let sv = view.enclosingScrollView, let doc = sv.documentView else { return 0 }
        let clip = sv.contentView, box = clip.convert(clip.bounds, to: nil), y = w.mouseLocationOutsideOfEventStream.y
        let band: CGFloat = 70
        let up = min(1, max(0, (y - (box.maxY - band)) / band)), down = min(1, max(0, (box.minY + band - y) / band))
        guard up > 0 || down > 0 else { return 0 }
        let old = clip.bounds.origin.y, step = (down - up) * 14 * (doc.isFlipped ? 1 : -1)
        let low = doc.frame.minY - clip.contentInsets.top, high = max(low, doc.frame.maxY - clip.bounds.height + clip.contentInsets.bottom)
        let new = min(max(old + step, low), high)
        guard new != old else { return 0 }
        clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: new)); sv.reflectScrolledClipView(clip)
        return (new - old) * (doc.isFlipped ? 1 : -1)
    }
}
private struct DeskScrollFinder: NSViewRepresentable {
    let scroller: DeskScroller
    func makeNSView(context: Context) -> NSView { let v = NSView(); scroller.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { scroller.view = v }
}
#endif
