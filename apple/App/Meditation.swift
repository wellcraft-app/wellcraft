import SwiftUI
import AVFoundation

// Meditazione guidata: percorsi brevi letti frase per frase. Ogni frase è un file audio dentro l'app; i
// silenzi li tiene l'app, così un testo si corregge senza rifare tutto. Il testo si legge sempre. Nessun servizio esterno.
// I testi stanno in Meditation.json, scritto da scripts/testi-meditazione.py.

struct Meditation {
    struct Path: Decodable, Identifiable { let id, it, en, about_it, about_en: String; var title: String { L10n.isItalian ? it : en }; var about: String { L10n.isItalian ? about_it : about_en } }
    struct Phrase: Decodable { let it, en: String; let pause, voice_it, voice_en: Double; var text: String { L10n.isItalian ? it : en }; var voice: Double { L10n.isItalian ? voice_it : voice_en } }
    struct Session: Decodable, Identifiable {
        let id, path, it, en: String; let phrases: [Phrase]
        var title: String { L10n.isItalian ? it : en }
        /// <seduta>-<numero>-<lingua>.m4a
        func audio(_ i: Int) -> URL? { Bundle.main.url(forResource: String(format: "%@-%02d-%@", id, i + 1, L10n.isItalian ? "it" : "en"), withExtension: "m4a") }
        var hasVoice: Bool { phrases.indices.allSatisfy { audio($0) != nil } }
        var minutes: Int { max(1, Int((phrases.reduce(0) { $0 + $1.voice + $1.pause } / 60).rounded())) }
        /// Come si riconosce, fra le voci del Diario, chi l'ha già ascoltata.
        var mark: String { "guided:\(id)" }
    }
    private struct File: Decodable { let paths: [Path]; let sessions: [Session] }
    private static let file: File? = Bundle.main.url(forResource: "Meditation", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0) }
    static var sessions: [Session] { file?.sessions ?? [] }
    /// Nella versione da distribuire un percorso compare solo quando ha tutti i suoi audio; in quella di prova anche senza voce.
    static var paths: [Path] {
        (file?.paths ?? []).filter { p in
            #if DEBUG
            return true
            #else
            return sessions.filter { $0.path == p.id }.allSatisfy(\.hasVoice)
            #endif
        }
    }
    /// La seduta da proporre: la prima fra le meno ascoltate. Finito il percorso si ricomincia, un giorno alla volta.
    static func next(_ path: String, done: [String: Int]) -> Session? {
        let l = sessions.filter { $0.path == path }, least = l.map { done[$0.mark] ?? 0 }.min()
        return l.first { (done[$0.mark] ?? 0) == least }
    }
}

/// Il lettore: una linea del tempo sola, fatta di voce e silenzi. Mettere in pausa ferma tutt'e due.
@MainActor final class MeditationPlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var index = 0
    @Published private(set) var finished = false
    @Published private(set) var position: Double = 0
    let session: Meditation.Session
    let starts: [Double]
    let length: Double
    private var voice: AVAudioPlayer?
    private var began: Date?
    /// Quando è cominciata questa seduta: il giorno della voce è quello.
    private(set) var since: Date?
    private var base: Double = 0
    private var timer: Timer?
    private var spoken = -1
    private var seen: Date?
    private var key: String { "meditation.at.\(session.id)" }

    init(_ s: Meditation.Session) {
        session = s
        // Con gli audio veri conta la loro durata, non la stima.
        var t = 0.0, list: [Double] = []
        for (i, p) in s.phrases.enumerated() {
            list.append(t)
            t += (s.audio(i).flatMap { try? AVAudioPlayer(contentsOf: $0) }?.duration ?? p.voice) + p.pause
        }
        starts = list; length = t
        // Dove si era rimasti: solo su questo dispositivo, perché dice che cosa si è fatto nel Diario.
        let at = UserDefaults.standard.double(forKey: key)
        if at > 5, at < length - 5 { seek(Self.phrase(at, starts)) }
    }
    static func phrase(_ at: Double, _ starts: [Double]) -> Int { max(0, (starts.lastIndex { $0 <= at + 0.01 }) ?? 0) }

    func toggle() { playing ? pause() : play() }
    func play() {
        guard !playing else { return }
        if finished { seek(0) }
        if since == nil { since = Date() }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        playing = true; base = position; began = Date(); seen = began
        if let voice, spoken == index, voice.currentTime > 0 { voice.play() } else { speak() }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat(Date()) } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func pause(_ now: Date = Date()) {
        guard playing else { return }
        tick(now); stop()
        voice?.pause()
        UserDefaults.standard.set(position, forKey: key)
    }
    /// All'inizio di una frase; se si stava ascoltando si continua da lì.
    func seek(_ i: Int) {
        guard starts.indices.contains(i) else { return }
        if finished { since = nil }
        finished = false; voice?.stop(); voice = nil; spoken = -1; index = i; position = starts[i]; base = position
        if playing { began = Date(); speak() }
    }
    func close() { pause(); voice?.stop(); voice = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    /// Un battito del timer. Se dall'ultimo è passato troppo, il dispositivo dormiva o l'app era ferma: quel tempo non si è ascoltato.
    func beat(_ now: Date) {
        guard playing else { return }
        if let seen, now.timeIntervalSince(seen) > 5 {
            stop(); voice?.pause()
            UserDefaults.standard.set(position, forKey: key)
        } else { seen = now; tick(now) }
    }
    /// Separato dal timer per poterlo provare senza aspettare.
    func tick(_ now: Date) {
        guard playing, let began else { return }
        position = min(length, base + now.timeIntervalSince(began))
        let i = Self.phrase(position, starts)
        if i != index { index = i; speak() }
        if position >= length { stop(); finished = true; UserDefaults.standard.removeObject(forKey: key) }
    }
    private func stop() { playing = false; began = nil; timer?.invalidate(); timer = nil }
    private func speak() {
        spoken = index
        voice = session.audio(index).flatMap { try? AVAudioPlayer(contentsOf: $0) }
        voice?.play()
    }
}

/// I percorsi, dentro il Diario. Se non ce n'è nessuno da mostrare non occupa spazio.
struct MeditationList: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var open: Meditation.Session?
    @State private var all = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), paths = Meditation.paths
        if !paths.isEmpty {
            let done = core.get("mind.entries.list", ["kind": "pause", "limit": 200])["entries"].array.compactMap { $0["prompt"].string }.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
            VStack(alignment: .leading, spacing: 0) {
                // Sotto-titolo: la scheda che la contiene ha già il suo.
                Text("Meditazione guidata").todayFont(14, .medium).foregroundStyle(t.sub).accessibilityAddTraits(.isHeader)
                ForEach(Array((all ? paths : Array(paths.prefix(1))).enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
                    if let s = Meditation.next(p.id, done: done) { row(p, s, t) }
                }
                if paths.count > 1 { JournalLink(title: L10n.s(all ? "Mostra meno" : "Tutti i percorsi")) { all.toggle() } }
            }.frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $open) { MeditationSheet(session: $0).environmentObject(core) }
        }
    }
    private func row(_ p: Meditation.Path, _ s: Meditation.Session, _ t: CraftTheme) -> some View {
        let all = Meditation.sessions.filter { $0.path == p.id }, day = (all.firstIndex { $0.id == s.id } ?? 0) + 1
        let detail = all.count > 1 ? String(localized: "Giorno \(day) di \(all.count): \(s.title)") : p.about
        return Button { open = s } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: p.title).todayFont(15, .semibold)
                    Text(verbatim: detail).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text("\(s.minutes) min").todayFont(14).monospacedDigit().foregroundStyle(t.sub)
                Image(systemName: "play.fill").todayFont(13).foregroundStyle(t.accent(.mind)).accessibilityHidden(true)
            }.padding(.vertical, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel("\(p.title), \(detail), \(s.minutes) min")
    }
}

/// Margini e fondo della seduta: un foglio intero, oppure il riquadro aperto del Diario sul Mac.
private struct MeditationRoom: ViewModifier {
    let theme: CraftTheme
    #if os(macOS)
    @Environment(\.deskPanelToken) private var token
    func body(content: Content) -> some View {
        if token != nil { content.frame(height: 400) } else { content.padding(24).background(theme.surface.ignoresSafeArea()).frame(width: 560, height: 480) }
    }
    #else
    func body(content: Content) -> some View { content.padding(24).background(theme.surface.ignoresSafeArea()) }
    #endif
}

struct MeditationSheet: View {
    let session: Meditation.Session
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @DeskDismiss() private var dismiss
    #else
    @Environment(\.dismiss) private var dismiss
    #endif
    @Environment(\.scenePhase) private var phase
    @StateObject private var player: MeditationPlayer
    @State private var reading = false
    @State private var saved = false
    @State private var day = ""
    init(session: Meditation.Session) { self.session = session; _player = StateObject(wrappedValue: MeditationPlayer(session)) }

    @ViewBuilder private var closing: some View {
        let b = Button("Chiudi") { dismiss() }.buttonStyle(.plain).todayFont(15, .semibold).frame(minHeight: 44)
        #if os(macOS)
        b.deskCancel()
        #else
        b.keyboardShortcut(.cancelAction)
        #endif
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: session.title).todayFont(20, .semibold).tracking(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer()
                closing
            }
            if reading { script(t) } else { phrase(t) }
            controls(t)
        }
        .modifier(MeditationRoom(theme: t)).foregroundStyle(t.ink)
        #if os(iOS)
        .presentationDetents([.large])
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        // Una telefonata, le cuffie staccate o un'altra app davanti: ci si ferma lì, e si riprende da quella frase.
        .onChange(of: phase) { _, p in if p == .background { player.pause() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: DispatchQueue.main)) { n in
            if n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { player.pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: DispatchQueue.main)) { n in
            if n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { player.pause() }
        }
        #endif
        .onDisappear { player.close() }
        .onChange(of: player.finished) { _, f in if f { save() } }
    }
    private func phrase(_ t: CraftTheme) -> some View {
        ScrollView {
            Text(verbatim: player.finished ? L10n.s(!saved ? "Finita." : day == core.today ? "Finita. È fra le voci di oggi nel Diario." : "Finita. È nel Diario, nel giorno in cui l’hai cominciata.") : session.phrases[player.index].text)
                .todayFont(26, .medium).tracking(-0.4).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 36)
                .id(player.index).transition(.opacity)
        }
        .scrollBounceBehavior(.basedOnSize).animation(CraftMotion.animation(.fade), value: player.index)
    }
    private func script(_ t: CraftTheme) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(session.phrases.indices, id: \.self) { i in
                    Button { player.seek(i) } label: {
                        Text(verbatim: session.phrases[i].text).todayFont(16, i == player.index ? .semibold : .regular).foregroundStyle(i == player.index ? t.ink : t.sub)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Riparte da questa frase")
                }
            }.padding(.vertical, 18)
        }
    }
    private func controls(_ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 6) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(t.rule)
                        Capsule().fill(t.accent(.mind)).frame(width: max(5, g.size.width * player.position / max(1, player.length)))
                    }
                }.frame(height: 5)
                HStack { Text(verbatim: Self.clock(player.position)); Spacer(); Text(verbatim: Self.clock(player.length)) }.todayFont(13).monospacedDigit().foregroundStyle(t.sub)
            }.accessibilityElement(children: .ignore).accessibilityLabel("Avanzamento").accessibilityValue(String(localized: "\(Self.clock(player.position)) di \(Self.clock(player.length))"))
            HStack(spacing: 16) {
                Button { player.toggle() } label: {
                    Label { Text(player.playing ? "Pausa" : player.finished ? "Ricomincia" : player.position > 0 ? "Riprendi" : "Inizia") } icon: { Image(systemName: player.playing ? "pause.fill" : "play.fill") }
                        .todayFont(16, .semibold).foregroundStyle(t.onAction).padding(.horizontal, 22).frame(minHeight: 46).background(t.action, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(CraftPressStyle()).keyboardShortcut(.space, modifiers: [])
                Button { reading.toggle() } label: { Text(reading ? "Una frase alla volta" : "Leggi tutto il testo").todayFont(15, .semibold).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1))
                Spacer(minLength: 0)
            }
            Text(session.hasVoice ? "La voce è generata con l’IA." : "Versione di prova: la voce non c’è ancora.").todayFont(13).foregroundStyle(t.sub)
        }.padding(.top, 8)
    }
    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    private func save() {
        let began = CoreStore.stamp(player.since ?? Date()); day = began.date
        saved = core.perform("mind.entries.save", ["kind": "pause", "title": session.title, "prompt": session.mark, "minutes": session.minutes, "completed": true, "date": began.date, "at": began.at]) != nil
        AccessibilityNotification.Announcement(L10n.s("Finita.")).post()
    }
}
