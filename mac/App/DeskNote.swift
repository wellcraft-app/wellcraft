import SwiftUI

// La nota nella testata: un interruttore apre e chiude il campo, che da chiuso non occupa spazio. La scelta è una per tutte le sezioni: cambiando pagina il campo resta aperto e fermo. Vale
// solo su questo dispositivo. Il testo già scritto resta in `QuickNoteDraft` anche a campo chiuso.

@MainActor final class DeskNotes: ObservableObject {
    static let shared = DeskNotes()
    @Published private var opened: Bool?
    /// Appena aperto con il pulsante: il cursore va nel campo. Aprendo una pagina che lo aveva già aperto, no.
    var wants: QuickNoteField.Place?
    /// Cresce a ogni apertura: la richiesta arriva anche al campo che c'è già, quando si riapre mentre si sta chiudendo.
    @Published private(set) var called = 0
    #if DEBUG
    /// Solo per la prova che confronta con il comportamento di prima.
    var deaf = false
    #endif
    /// Il testo della nota è andato nella chat: il campo di quella sezione si svuota.
    @Published private(set) var asked = 0
    private(set) var taken: QuickNoteField.Place?
    /// Quello che c'è scritto nel campo aperto, per la chat. A campo chiuso niente: non si porta ciò che non si vede.
    func text(_ p: QuickNoteField.Place) -> String { open(p) ? QuickNoteDraft.kept[p]?.text ?? "" : "" }
    /// Il testo è arrivato nel campo della chat: solo adesso la nota si svuota.
    func empty(_ p: QuickNoteField.Place) { QuickNoteDraft.kept[p] = nil; taken = p; asked += 1 }
    /// Dove è disegnato il pulsante, senza il pallino: lo legge la prova che lo vuole fermo in tutte le sezioni.
    var drawn: [QuickNoteField.Place: CGRect] = [:]
    #if DEBUG && os(iOS)
    /// Lo stesso per il campo, sul telefono. `measure` fa rileggere le misure anche a una pagina già aperta.
    var fields: [QuickNoteField.Place: CGRect] = [:]
    @Published var measure = 0
    #endif
    private let key = "desk.note"

    func open(_ p: QuickNoteField.Place) -> Bool { opened ?? (CraftLaunch.remembers && UserDefaults.standard.bool(forKey: key)) }
    func set(_ p: QuickNoteField.Place, _ on: Bool) {
        guard open(p) != on else { return }
        wants = on ? p : nil
        withAnimation(DeskMotion.reflow) { opened = on }
        if on { called += 1 }
        if CraftLaunch.remembers { UserDefaults.standard.set(on, forKey: key) }
    }
}

/// «Nota +» e «Chiedi», sempre qui anche a campo aperto: «Chiedi» porta nella chat quello che c'è scritto nella nota.
struct DeskNoteButtons: View {
    let place: QuickNoteField.Place
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var notes = DeskNotes.shared
    @Environment(\.deskBandCopy) private var copy
    #if os(macOS)
    @ObservedObject private var ai = Assistant.shared
    #endif
    private var name: String { L10n.s(place == .mind ? "Pensiero libero" : "Nota") }

    var body: some View {
        let on = notes.open(place), n = QuickNote.waiting(core, place)
        Button { notes.set(place, !on) } label: { Label { Text(verbatim: "\(name) +").fixedSize() } icon: { Image(systemName: "note.text") } }
            .buttonStyle(DeskBandButton(main: on))
            // Prima del pallino: messi dopo, VoiceOver leggerebbe anche lui come un secondo pulsante «Nota» che non fa niente.
            .accessibilityLabel(name)
            .accessibilityValue([L10n.s(on ? "aperto" : "chiuso"), n > 0 ? QuickNote.count(n) : nil].compactMap { $0 }.joined(separator: ", "))
            .help([L10n.s(on ? "Chiudi il campo della nota" : "Scrivi o detta una nota"), n > 0 ? QuickNote.count(n) : nil].compactMap { $0 }.joined(separator: " · "))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if copy == nil { notes.drawn[place] = $0 } }
            #if DEBUG && os(iOS)
            .modifier(PhoneNoteFrame { if copy == nil { notes.drawn[place] = $0 } })
            #endif
            .deskBandPiece(.note)
            .overlay(alignment: .topTrailing) { if n > 0 { badge(n).deskBandPiece(.rest) } }
            .deskStay("nota \(name) \(on) \(n)")
            .environment(\.deskBandBare, false) // il nome resta sempre: il pulsante è lungo uguale in ogni sezione
        #if os(macOS)
        if ai.available {
            Button { let s = notes.text(place); if ai.ask(s, from: AssistantPage(rawValue: place.tint.rawValue) ?? .today), !s.isEmpty { notes.empty(place) } } label: { Label("Chiedi", systemImage: "bubble.left") }
                .accessibilityLabel("Chiedi alla tua IA").help("Chiedi alla tua IA").deskStay("chiedi")
        }
        #endif
    }
    private func badge(_ n: Int) -> some View {
        Text(verbatim: n > 99 ? "99+" : "\(n)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20).background(Color(hex: 0xC4232B), in: Capsule())
            .overlay(Capsule().stroke(.white, lineWidth: 1.5)).fixedSize().offset(x: 7, y: -7).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// I pezzi della fila dei comandi. Sul telefono, mentre una sezione lascia il posto a un'altra, la testata ferma ne mostra una copia: un pezzo uguale
/// nelle due sezioni resta com'è, gli altri si danno il cambio.
enum BandPiece: CaseIterable { case note, rest, gear }
private struct DeskBandCopyKey: EnvironmentKey { static let defaultValue: BandPiece? = nil }
extension EnvironmentValues {
    /// Presente solo nelle copie della fila: si vede quel pezzo e basta, gli altri tengono il posto.
    var deskBandCopy: BandPiece? { get { self[DeskBandCopyKey.self] } set { self[DeskBandCopyKey.self] = newValue } }
}
extension View {
    @ViewBuilder func deskBandPiece(_ p: BandPiece) -> some View {
        #if os(iOS)
        modifier(BandPieceLook(piece: p))
        #else
        self
        #endif
    }
}
#if os(iOS)
struct BandPieces: PreferenceKey {
    static let defaultValue: [BandPiece: CGRect] = [:]
    static func reduce(value: inout [BandPiece: CGRect], nextValue: () -> [BandPiece: CGRect]) { value.merge(nextValue()) { a, _ in a } }
}
private struct BandPieceLook: ViewModifier {
    let piece: BandPiece
    @Environment(\.deskBandCopy) private var copy
    func body(content: Content) -> some View {
        content.opacity(copy == nil || copy == piece ? 1 : 0)
            .background { if piece != .rest, copy == nil { GeometryReader { g in Color.clear.preference(key: BandPieces.self, value: [piece: g.frame(in: .named("fila"))]) } } }
    }
}
#endif

/// Quanto si stringono i comandi della testata quando non ci stanno: prima gli altri, poi «Chiedi»; la nota tiene il nome.
private struct DeskBandBareKey: EnvironmentKey { static let defaultValue = false }
/// La fila dei comandi scorre di lato: un pulsante che non si vede tutto non si vede affatto, così a riposo nessuno appare tagliato.
private struct DeskBandScrollsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var deskBandScrolls: Bool { get { self[DeskBandScrollsKey.self] } set { self[DeskBandScrollsKey.self] = newValue } } }
extension EnvironmentValues { var deskBandBare: Bool { get { self[DeskBandBareKey.self] } set { self[DeskBandBareKey.self] = newValue } } }
