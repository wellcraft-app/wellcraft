import SwiftUI
import AVFoundation
import Speech

// Dettatura: un clic avvia, un clic ferma. Il riconoscimento avviene solo sul dispositivo: se la lingua non c'è, lo si dice
// e resta la tastiera. L'audio passa dal microfono al riconoscimento e non si salva; il testo si vede prima di salvarlo.

/// Il volume della voce, a parte: cambia molte volte al secondo e ridisegna solo le barre.
@MainActor final class DictationLevel: ObservableObject {
    @Published private(set) var bars: [CGFloat] = Array(repeating: 0, count: 5)
    /// Le barre centrali rispondono di più: la forma resta quella di una voce anche a volume costante.
    func push(_ v: CGFloat) {
        let shape: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]
        for i in 0..<5 {
            let goal = min(1, v * shape[i] * .random(in: 0.8...1.15))
            bars[i] += (goal - bars[i]) * (goal > bars[i] ? 0.7 : 0.35)
        }
    }
    func rest() { bars = Array(repeating: 0, count: 5) }
}

@MainActor final class Dictation: ObservableObject {
    @Published private(set) var listening = false
    /// Perché non si può dettare, in parole da mostrare sotto il campo.
    @Published private(set) var trouble: String?
    /// Serve aprire le Impostazioni di sistema per dare il permesso.
    @Published private(set) var needsSettings = false
    let level = DictationLevel()

    /// Un solo campo ascolta alla volta.
    private static weak var current: Dictation?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var kept = "", last = ""
    private var write: ((String) -> Void)?
    /// L'ultimo testo scritto da qui: se nel campo ce n'è un altro, la persona sta correggendo a mano.
    private(set) var written = ""

    func toggle(from text: String, _ write: @escaping (String) -> Void) {
        if listening { stop() } else { Task { await start(from: text, write) } }
    }

    private func start(from text: String, _ write: @escaping (String) -> Void) async {
        Self.current?.stop()
        trouble = nil; needsSettings = false
        kept = text.trimmingCharacters(in: .whitespacesAndNewlines); last = ""; written = text; self.write = write
        #if DEBUG
        // Per guardare lo stato di ascolto senza microfono né permessi.
        if CraftLaunch.args.contains("--finta-dettatura") { Self.current = self; listening = true; level.push(1); level.push(1); hear("panca tre serie da otto con settanta chili"); return }
        #endif
        let locale = Locale(identifier: L10n.isItalian ? "it-IT" : "en-US")
        guard let r = SFSpeechRecognizer(locale: locale), r.supportsOnDeviceRecognition else {
            trouble = L10n.s("Su questo dispositivo manca il riconoscimento vocale nella tua lingua. Puoi scrivere con la tastiera."); return
        }
        guard await Self.speechAllowed(), await AVCaptureDevice.requestAccess(for: .audio) else {
            trouble = L10n.s("Per dettare servono il microfono e il riconoscimento vocale. Puoi permetterli nelle impostazioni di sistema."); needsSettings = true; return
        }
        do { try listen(r) } catch { stop(); trouble = L10n.s("Il microfono non risponde. Controlla che sia collegato e riprova.") }
    }

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    private func listen(_ r: SFSpeechRecognizer) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        let q = SFSpeechAudioBufferRecognitionRequest()
        q.requiresOnDeviceRecognition = true
        q.shouldReportPartialResults = true
        q.addsPunctuation = true
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { throw CocoaError(.featureUnsupported) }
        Self.tap(input, format, q) { [weak self] v in Task { @MainActor in self?.level.push(v) } }
        engine.prepare()
        try engine.start()
        recognizer = r; request = q; Self.current = self; listening = true
        task = r.recognitionTask(with: q) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, ended = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.request === q else { return }
                if let text, !text.isEmpty { self.hear(text) }
                if ended { self.stop() }
            }
        }
    }
    /// Fuori dall'attore principale: il blocco gira sul filo dell'audio.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ q: SFSpeechAudioBufferRecognitionRequest, _ volume: @escaping @Sendable (CGFloat) -> Void) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            q.append(buffer)
            guard let d = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += d[i] * d[i] }
            let db = 20 * log10(max(1e-6, (sum / Float(buffer.frameLength)).squareRoot()))
            volume(CGFloat(max(0, min(1, (db + 52) / 40))))
        }
    }

    private func hear(_ text: String) {
        (kept, last) = Self.join(kept, last, text)
        written = Self.glue(kept, last)
        write?(written)
    }
    /// Dopo una pausa il riconoscimento può ricominciare da capo: ciò che c'era prima si tiene.
    nonisolated static func join(_ kept: String, _ last: String, _ new: String) -> (String, String) {
        let restarted = new.count + 3 < last.count && !last.lowercased().hasPrefix(new.lowercased().prefix(6))
        return restarted ? (glue(kept, last), new) : (kept, new)
    }
    nonisolated static func glue(_ a: String, _ b: String) -> String { a.isEmpty ? b : b.isEmpty ? a : a + " " + b }

    func stop() {
        guard listening || request != nil else { return }
        listening = false; write = nil
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
        request?.endAudio(); task?.cancel()
        request = nil; task = nil; recognizer = nil
        if Self.current === self { Self.current = nil }
        level.rest()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
    /// La persona ha cambiato il testo a mano mentre dettava: si smette, senza toccare ciò che ha scritto.
    func edited(_ text: String) { if listening, text != written { stop() } }

    static func openSystemSettings() {
        #if os(iOS)
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        #else
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        #endif
    }
}

/// Il pulsante: microfono e «Detta»; mentre ascolta si inverte e mostra cinque barre che seguono la voce.
struct DictationButton: View {
    @ObservedObject var voice: Dictation
    @Binding var text: String
    /// Solo il segno, senza parola: dove lo spazio è poco.
    var compact = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), on = voice.listening
        Button { voice.toggle(from: text) { text = $0 } } label: {
            HStack(spacing: 8) {
                ZStack {
                    CraftIcon(name: "mic", size: 18).opacity(on ? 0 : 1)
                    if on { DictationBars(level: voice.level) }
                }.frame(width: 20, height: 20)
                // Con le barre ferme serve una parola che dica che sta ascoltando.
                if compact, on, CraftMotion.reduced { Text("In ascolto").todayFont(15, .medium).lineLimit(1).fixedSize() }
                if !compact {
                    // Le due parole occupano lo stesso posto: il campo accanto non si sposta.
                    ZStack { Text("Detta").opacity(on ? 0 : 1); Text(CraftMotion.reduced ? "In ascolto" : "Ferma").opacity(on ? 1 : 0) }.todayFont(15, .medium).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(on ? t.onAction : t.ink)
            .padding(.horizontal, compact && !(on && CraftMotion.reduced) ? 0 : 14).frame(minWidth: Self.side, minHeight: Self.side)
            .background(on ? t.action : t.ink.opacity(t.dark ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(CraftPressStyle())
        .animation(CraftMotion.animation(.tap), value: on)
        .accessibilityLabel(on ? "Ferma la dettatura" : "Detta")
        .background {
            if on { Button("") { voice.stop() }.keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true) }
        }
        .onDisappear { voice.stop() }
    }
    #if os(iOS)
    static let side: CGFloat = 44
    #else
    static let side: CGFloat = 36
    #endif
}

private struct DictationBars: View {
    @ObservedObject var level: DictationLevel
    private static let still: [CGFloat] = [0.35, 0.65, 0.9, 0.55, 0.3]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule().frame(width: 2.4, height: 4 + 14 * (CraftMotion.reduced ? Self.still[i] : level.bars[i]))
            }
        }.frame(height: 20).animation(CraftMotion.reduced ? nil : .easeOut(duration: 0.09), value: level.bars).accessibilityHidden(true)
    }
}

/// Il motivo per cui non si può dettare, sotto il campo.
struct DictationTrouble: View {
    @ObservedObject var voice: Dictation
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let why = voice.trouble {
            VStack(alignment: .leading, spacing: 4) {
                Text(why).todayFont(14).foregroundStyle(CraftTheme(dark: scheme == .dark).sub).fixedSize(horizontal: false, vertical: true)
                if voice.needsSettings { Button("Apri le impostazioni di sistema") { Dictation.openSystemSettings() }.buttonStyle(.plain).todayFont(14, .semibold).frame(minHeight: 30) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
