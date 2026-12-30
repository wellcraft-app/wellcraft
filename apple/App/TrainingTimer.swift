import SwiftUI

// Timer: For Time, AMRAP, EMOM, Tabata e misto. Impostazione rapida, conto alla rovescia, schermo pieno con cifre grandi,
// pausa, giri, segnali, preferiti. Struttura ispirata alle note «Competitor» sulle app di timer da palestra; nulla è copiato.
// La sequenza dei segmenti la costruisce il nucleo (training.timer.build / training.timer.at).

let timerModes: [(key: String, name: String)] = [("fortime", "For Time"), ("amrap", "AMRAP"), ("emom", "EMOM"), ("tabata", "Tabata"), ("mixed", "Misto")]
func timerModeName(_ key: String) -> String { key == "custom" ? L10n.s("Intervalli") : (timerModes.first { $0.key == key }?.name ?? key) }

struct TimerBlock: Identifiable, Equatable {
    var id = UUID()
    var rest = false
    var seconds = 60
    var repeatCount = 1
    var dict: [String: Any] { ["label": rest ? L10n.s("Riposo") : L10n.s("Lavoro"), "seconds": seconds, "kind": rest ? "rest" : "work", "repeat": repeatCount] }
}

/// Impostazione rapida: tutti i valori dei cinque modi, il modo scelto decide quali contano.
struct TimerSetup: Equatable {
    var mode = "tabata"
    var work = 20, rest = 10, rounds = 8
    var amrapMin = 12
    var emomEvery = 60, emomRounds = 10
    var capMin = 0
    var countdown = 10
    var blocks: [TimerBlock] = [TimerBlock(rest: false, seconds: 180), TimerBlock(rest: true, seconds: 60), TimerBlock(rest: false, seconds: 180)]

    /// Configurazione senza il modo (come si salva nei timer).
    var config: [String: Any] {
        var c: [String: Any]
        switch mode {
        case "amrap": c = ["duration_s": amrapMin * 60]
        case "emom": c = ["interval_s": emomEvery, "rounds": emomRounds]
        case "fortime": c = capMin > 0 ? ["cap_s": capMin * 60] : [:]
        case "mixed": c = ["blocks": blocks.map(\.dict)]
        default: c = ["work_s": work, "rest_s": rest, "rounds": rounds]
        }
        c["countdown_s"] = countdown
        return c
    }
    var total: Int? {
        let base: Int?
        switch mode {
        case "amrap": base = amrapMin * 60
        case "emom": base = emomEvery * emomRounds
        case "fortime": base = capMin > 0 ? capMin * 60 : nil
        case "mixed": base = blocks.reduce(0) { $0 + $1.seconds * $1.repeatCount }
        default: base = rounds * work + max(rounds - 1, 0) * rest
        }
        return base.map { $0 + countdown }
    }
    var name: String {
        switch mode {
        case "amrap": return "AMRAP \(amrapMin)"
        case "emom": return emomEvery == 60 ? "EMOM \(emomRounds)" : String(localized: "EMOM \(emomEvery) s × \(emomRounds)")
        case "fortime": return capMin > 0 ? String(localized: "For Time, tetto \(capMin) min") : L10n.s("For Time")
        case "mixed": return String(localized: "Misto, \(blocks.count) blocchi")
        default: return rest > 0 ? "\(timerModeName(mode)) \(work)/\(rest) × \(rounds)" : "\(timerModeName(mode)) \(work) s × \(rounds)"
        }
    }
    mutating func load(mode m: String, config c: J) {
        mode = m == "custom" ? "tabata" : m
        countdown = c["countdown_s"].int ?? 10
        switch mode {
        case "amrap": amrapMin = max(1, (c["duration_s"].int ?? 720) / 60)
        case "emom": emomEvery = c["interval_s"].int ?? 60; emomRounds = c["rounds"].int ?? 10
        case "fortime": capMin = (c["cap_s"].int ?? 0) / 60
        case "mixed":
            let b = c["blocks"].array.map { TimerBlock(rest: $0["kind"].str == "rest", seconds: $0["seconds"].int ?? 60, repeatCount: $0["repeat"].int ?? 1) }
            if !b.isEmpty { blocks = b }
        default: work = c["work_s"].int ?? 20; rest = c["rest_s"].int ?? 0; rounds = c["rounds"].int ?? 1
        }
    }
}

/// Riga con titolo, valore e − / +.
private struct TimerStep: View {
    let title: String
    @Binding var value: Int
    var step = 5
    var range = 1...600
    var format: (Int) -> String = { "\($0)" }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            Text(L10n.s(title)).taFont(15).foregroundStyle(t.ink)
            Spacer(minLength: 8)
            Button { value = max(range.lowerBound, value - step) } label: { Text("−").taFont(22, .medium).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(TAPressStyle()).accessibilityLabel("Meno \(L10n.s(title))")
            Text(L10n.s(format(value))).taFont(17, .semibold).frame(minWidth: 56).accessibilityLabel("\(L10n.s(title)): \(format(value))")
            Button { value = min(range.upperBound, value + step) } label: { Text("+").taFont(22, .medium).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(TAPressStyle()).accessibilityLabel("Più \(L10n.s(title))")
        }.foregroundStyle(t.ink).frame(minHeight: 48)
    }
}

private func secText(_ s: Int) -> String { s % 60 == 0 && s >= 60 ? "\(s / 60) min" : s > 60 ? taClock(s) : "\(s) s" }

func timerSummary(mode: String, config c: J) -> String {
    var s = TimerSetup(); s.load(mode: mode, config: c)
    var parts: [String] = []
    switch s.mode {
    case "amrap": parts = [String(localized: "\(s.amrapMin) min, conta i giri")]
    case "emom": parts = [String(localized: "ogni \(secText(s.emomEvery)) × \(s.emomRounds)")]
    case "fortime": parts = [s.capMin > 0 ? String(localized: "tetto \(s.capMin) min") : L10n.s("tempo libero")]
    case "mixed": parts = [String(localized: "\(s.blocks.count) blocchi")]
    default: parts = [String(localized: "\(s.work) s lavoro") + (s.rest > 0 ? String(localized: " · \(s.rest) s recupero") : "") + String(localized: " · \(s.rounds) giri")]
    }
    return parts.joined()
}

// MARK: - Schermata

struct IntervalTimerScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var setup = TimerSetup()
    @State private var settings = false
    @State private var confirmStop = false
    @State private var error: String?
    @State private var failure: TTSaveFailure? = TrainingDemoPrep.failure.map { TTSaveFailure(message: $0, retry: {}) }
    private static let ids = (0..<40).map { "wc.timer2.\($0)" }

    var body: some View {
        let st = core.taGet("timer2")
        Group { if st.isNull { hub } else { running(st) } }
            .sheet(isPresented: $settings) { TTSoundSheet { settings = false } }
            .task { prepare() }
    }

    /// Un timer del vecchio formato rimasto acceso non si può più mostrare: si toglie. Per le catture, `--run-timer`.
    private func prepare() {
        if !core.taGet("interval").isNull { core.taClear("interval") }
        guard TrainingDemoPrep.has("--run-timer"), core.taGet("timer2").isNull else { return }
        start(name: "Tabata", mode: "tabata", config: ["work_s": 20, "rest_s": 10, "rounds": 8, "countdown_s": 10], offset: 146)
    }

    // MARK: Elenco e impostazione rapida

    private var hub: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let presets = core.get("training.timer.presets").array
        let favorites = presets.filter { $0["favorite"].bool }, saved = presets.filter { !$0["favorite"].bool }
        let library = core.get("training.timer.library").array
        return TTFocusPage {
            TTFocusTop(small: "Allenamento", big: "Timer") {
                TTRoundButton(icon: "x", label: "Chiudi") { ttClose(router) }
            } right: { TTRoundButton(icon: "gear", label: "Impostazioni del timer") { settings = true } }
        } content: {
            quickCard(t)
            if !favorites.isEmpty { section("Preferiti", favorites, t) }
            TTSectionTitle("Pronti")
            TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                VStack(spacing: 0) {
                    ForEach(Array(library.enumerated()), id: \.element.id) { i, p in
                        HStack(spacing: 0) {
                            TTTapRow(lead: .glyph("timer"), title: p["name"].str, subtitle: p["summary"].str, first: i == 0) {
                                start(name: p["name"].str, mode: p["mode"].str, config: p["config"].dict)
                            }
                            Menu {
                                Button("Modifica nell'impostazione rapida") { setup.load(mode: p["mode"].str, config: p["config"]) }
                                Button("Aggiungi ai preferiti") { save(name: p["name"].str, mode: p["mode"].str, config: p["config"].dict, favorite: true) }
                            } label: { CraftIcon(name: "dots", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Altre azioni per \(L10n.s(p["name"].str))")
                        }
                    }
                }
            }.padding(.top, 8)
            if !saved.isEmpty { section("Salvati", saved, t) }
        }
    }

    private func section(_ title: String, _ list: [J], _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            TTSectionTitle(title)
            TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                        HStack(spacing: 0) {
                            TTTapRow(lead: .glyph("timer"), title: p["name"].str, subtitle: "\(timerModeName(p["mode"].str)) · " + timerSummary(mode: p["mode"].str, config: p["config"]), first: i == 0) {
                                start(name: p["name"].str, mode: p["mode"].str, config: p["config"].dict)
                            }
                            Menu {
                                Button("Modifica nell'impostazione rapida") { setup.load(mode: p["mode"].str, config: p["config"]) }
                                Button(L10n.s(p["favorite"].bool ? L10n.s("Togli dai preferiti") : L10n.s("Aggiungi ai preferiti"))) {
                                    core.perform("training.timer.preset.favorite", ["id": p["id"].int ?? 0, "favorite": p["favorite"].bool ? 0 : 1])
                                }
                                Button("Elimina il timer", role: .destructive) { remove(p) }
                            } label: { CraftIcon(name: "dots", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Altre azioni per \(L10n.s(p["name"].str))")
                        }.rowSwipe(delete: { remove(p) })
                    }
                }
            }.padding(.top, 8)
        }
    }
    private func remove(_ p: J) { UndoCenter.shared.remove(core, "training.timers.delete", ["id": p["id"].int ?? 0], name: L10n.s(p["name"].str)) }

    private func quickCard(_ t: CraftTheme) -> some View {
        TTCard(current: true) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Impostazione rapida").taFont(13, .medium).foregroundStyle(t.accent(.training))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(timerModes, id: \.key) { m in
                            let on = setup.mode == m.key
                            Button { setup.mode = m.key } label: {
                                Text(L10n.s(m.name)).taFont(15, .medium).foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 14).frame(minHeight: 44)
                                    .background(on ? t.action : t.background, in: Capsule())
                            }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }.padding(.vertical, 10)
                }
                Text(L10n.s(modeHelp)).taFont(13).foregroundStyle(t.sub).padding(.bottom, 4).fixedSize(horizontal: false, vertical: true)
                fields
                Divider().padding(.vertical, 4)
                TimerStep(title: "Conto alla rovescia", value: $setup.countdown, step: 5, range: 0...30, format: { $0 == 0 ? L10n.s("Nessuno") : "\($0) s" })
                HStack {
                    Text("Durata totale").taFont(15).foregroundStyle(t.sub)
                    Spacer()
                    Text(L10n.s(setup.total.map { taClock($0) + " min" } ?? L10n.s("Finché finisci"))).taFont(17, .semibold)
                }.padding(.top, 4).accessibilityElement(children: .combine)
                if let error { TAInlineError(title: "Timer non valido", message: error) { self.error = nil }.padding(.top, 8) }
                TTPrimary(title: "Avvia") { start(name: setup.name, mode: setup.mode, config: setup.config) }.padding(.top, 12)
                TTSecondary(title: "Salva nei preferiti") { save(name: setup.name, mode: setup.mode, config: setup.config, favorite: true) }.padding(.top, 8)
            }
        }
    }

    private var modeHelp: String {
        switch setup.mode {
        case "fortime": return "Il tempo corre finché finisci. Tocca «Giro» per segnare i giri."
        case "amrap": return "Più giri possibili nel tempo dato. Tocca «+1 giro» a ogni giro completo."
        case "emom": return "Un lavoro all'inizio di ogni intervallo: si riparte da zero a ogni scatto."
        case "tabata": return "Lavoro e recupero a ripetizione, come da protocollo: 20 e 10 secondi per 8 giri."
        default: return "Una sequenza di blocchi di lavoro e di riposo, nell'ordine che scegli."
        }
    }

    @ViewBuilder private var fields: some View {
        switch setup.mode {
        case "fortime":
            TimerStep(title: "Tetto di tempo", value: $setup.capMin, step: 1, range: 0...180, format: { $0 == 0 ? L10n.s("Nessuno") : "\($0) min" })
        case "amrap":
            TimerStep(title: "Durata", value: $setup.amrapMin, step: 1, range: 1...120, format: { "\($0) min" })
        case "emom":
            TimerStep(title: "Ogni", value: $setup.emomEvery, step: 5, range: 5...600, format: secText)
            TimerStep(title: "Giri", value: $setup.emomRounds, step: 1, range: 1...100)
        case "mixed":
            ForEach(Array(setup.blocks.indices), id: \.self) { i in
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Blocco \(i + 1): \(setup.blocks[i].rest ? L10n.s("riposo") : L10n.s("lavoro"))").taFont(15, .medium)
                        Spacer()
                        Menu {
                            Button(L10n.s(setup.blocks[i].rest ? L10n.s("Rendi lavoro") : L10n.s("Rendi riposo"))) { setup.blocks[i].rest.toggle() }
                            Button("Togli il blocco", role: .destructive) { if setup.blocks.count > 1 { setup.blocks.remove(at: i) } }.disabled(setup.blocks.count < 2)
                        } label: { CraftIcon(name: "dots", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Altre azioni per il blocco \(i + 1)")
                    }
                    TimerStep(title: "Durata", value: $setup.blocks[i].seconds, step: 15, range: 5...3600, format: secText)
                    TimerStep(title: "Ripetizioni", value: $setup.blocks[i].repeatCount, step: 1, range: 1...50)
                }
            }
            HStack(spacing: 8) {
                TTSecondary(title: "Aggiungi lavoro") { setup.blocks.append(TimerBlock(rest: false, seconds: 60)) }
                TTSecondary(title: "Aggiungi riposo") { setup.blocks.append(TimerBlock(rest: true, seconds: 30)) }
            }.padding(.vertical, 6)
        default:
            TimerStep(title: "Lavoro", value: $setup.work, step: 5, range: 5...600, format: secText)
            TimerStep(title: "Recupero", value: $setup.rest, step: 5, range: 0...600, format: { $0 == 0 ? L10n.s("Nessuno") : secText($0) })
            TimerStep(title: "Giri", value: $setup.rounds, step: 1, range: 1...100)
        }
    }

    // MARK: Avvio e salvataggio

    private func start(name: String, mode: String, config: [String: Any], offset: Int = 0) {
        var args = config; args["mode"] = mode
        switch core.taTry("training.timer.build", args) {
        case .failure(let e): error = e.message
        case .success(let b):
            error = nil
            let segs = b["segments"].raw ?? []
            core.taSet("timer2", ["name": name, "mode": mode, "segments": segs, "total_s": b["total_s"].int as Any? ?? NSNull(),
                                  "start": Date().timeIntervalSince1970 - Double(offset), "paused_total": 0, "laps": [Int]()])
            core.refresh()
        }
    }

    private func save(name: String, mode: String, config: [String: Any], favorite: Bool) {
        switch core.taTry("training.timer.preset.save", ["name": name, "mode": mode, "config": config, "favorite": favorite ? 1 : 0]) {
        case .success: error = nil
        case .failure(let e): error = e.message
        }
    }

    // MARK: A schermo pieno

    private func running(_ st: J) -> some View {
        let segs = st["segments"].raw ?? []
        var sw = TTStopwatch(st)
        let laps = st["laps"].array.compactMap(\.int)
        let ended = st["ended_s"].int
        let mode = st["mode"].str
        func at(_ e: Int) -> J { (try? core.call("training.timer.at", ["segments": segs, "elapsed_s": e])) ?? J(nil) }
        func save(seconds: Int, then: @escaping () -> Void) {
            var name = st["name"].str
            if mode == "amrap" { name += String(localized: " · \(laps.count) giri") }
            let splits = mode == "fortime" ? zip(laps, [0] + laps).map { $0 - $1 } : []
            switch ttSaveActivity(core, kind: "timer", name: name, start: sw.start, seconds: seconds, splits: splits) {
            case .success: failure = nil; clear(); then()
            case .failure(let e): failure = TTSaveFailure(message: e.message) { save(seconds: seconds, then: then) }
            }
        }
        return TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = ended ?? sw.elapsed(ctx.date)
            let ph = at(elapsed)
            let done = ended != nil || ph["finished"].bool
            TimerRunBody(ph: ph, name: st["name"].str, mode: mode, elapsed: ended ?? elapsed, total: st["total_s"].int, laps: laps, paused: sw.paused, done: done, failure: failure,
                         close: { confirmStop = true },
                         toggle: {
                             if sw.paused { sw.resume() } else { sw.pause() }
                             ttStore(core, "timer2", st, sw); reschedule(segs, from: sw.paused ? nil : sw.elapsed())
                         },
                         skip: {
                             if let remaining = ph["remaining_s"].int { sw.skip(remaining) }
                             ttStore(core, "timer2", st, sw); reschedule(segs, from: sw.paused ? nil : sw.elapsed())
                         },
                         lap: {
                             ttStore(core, "timer2", st, sw, extra: ["laps": laps + [sw.elapsed()]])
                         },
                         end: {
                             TrainingNotifier.cancel(Self.ids)
                             ttStore(core, "timer2", st, sw, extra: ["ended_s": sw.elapsed()])
                         },
                         finish: { save(seconds: ended ?? ph["total_s"].int ?? elapsed) { router.root() } },
                         discard: { clear() })
        }
        .modifier(TAKeepAwake())
        .onAppear { reschedule(segs, from: sw.paused || ended != nil ? nil : sw.elapsed()) }
        .confirmationDialog("Fermare il timer?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Ferma e salva") {
                let el = ended ?? sw.elapsed()
                if el >= 10 { save(seconds: el) {} } else { clear() }
            }
            Button("Ferma senza salvare", role: .destructive) { clear() }
            Button("Continua", role: .cancel) {}
        }
    }

    private func clear() {
        TrainingNotifier.cancel(Self.ids)
        core.taClear("timer2"); core.refresh()
    }

    /// Notifiche ai cambi di segmento (con l'app in background o lo schermo bloccato). `from` nil = in pausa o finito.
    private func reschedule(_ segs: Any, from elapsed: Int?) {
        TrainingNotifier.cancel(Self.ids)
        guard let elapsed, let list = segs as? [[String: Any]] else { return }
        Task {
            guard await TrainingNotifier.authorize() else { return }
            var at = 0, n = 0
            for (k, x) in list.enumerated() {
                guard let len = (x["seconds"] as? NSNumber)?.intValue else { break }
                at += len
                guard at > elapsed, n < Self.ids.count else { continue }
                let last = k == list.count - 1
                let next = last ? nil : list[k + 1]
                TrainingNotifier.schedule(id: Self.ids[n], title: last ? L10n.s("Timer finito") : ((next?["label"] as? String) ?? L10n.s("Avanti")),
                                          body: last ? L10n.s("Tutto fatto") : (((next?["rounds"] as? NSNumber)?.intValue ?? 0) > 1 ? String(localized: "Giro \((next?["round"] as? NSNumber)?.intValue ?? 1) di \((next?["rounds"] as? NSNumber)?.intValue ?? 1)") : ""),
                                          after: TimeInterval(at - elapsed)); n += 1
            }
        }
    }
}

/// Schermo pieno: il colore dice la fase (lavoro, recupero, conto alla rovescia), la cifra riempie lo schermo.
private struct TimerRunBody: View {
    let ph: J
    let name: String
    let mode: String
    let elapsed: Int
    let total: Int?
    let laps: [Int]
    let paused: Bool
    let done: Bool
    let failure: TTSaveFailure?
    let close: () -> Void
    let toggle: () -> Void
    let skip: () -> Void
    let lap: () -> Void
    let end: () -> Void
    let finish: () -> Void
    let discard: () -> Void
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var core: CoreStore

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let kind = ph["kind"].str
        let open = ph["remaining_s"].isNull && !done
        // Colori della fase.
        let bg: Color = done ? t.background : kind == "work" ? t.accent(.training) : kind == "rest" ? t.surface : t.action
        let fg: Color = done ? t.ink : kind == "work" ? (t.dark ? Color(hex: 0x12151A) : .white) : kind == "rest" ? t.ink : t.onAction
        let shown = open ? (ph["into_s"].int ?? 0) : (ph["remaining_s"].int ?? 0)
        let rounds = ph["rounds"].int ?? 0
        let tick = !paused && !open && !done && shown <= 3 ? shown : -1
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                TTRoundButton(icon: "x", label: "Ferma il timer", action: close)
                VStack(spacing: 0) {
                    Text(L10n.s(name)).taFont(13).opacity(0.8)
                    Text(L10n.s(done ? L10n.s("Finito") : rounds > 1 ? String(localized: "\(ph["label"].str.hasPrefix(L10n.s("Minuto")) ? "" : L10n.s("Giro "))\(ph["round"].int ?? 1) di \(rounds)") : timerModeName(mode))).taFont(17, .semibold).lineLimit(1)
                }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
                Color.clear.frame(width: 44, height: 44)
            }.padding(.horizontal, 14).frame(minHeight: 52)
            if done {
                resultBody(t)
            } else {
                Spacer(minLength: 8)
                Text(L10n.s(paused ? L10n.s("In pausa") : kind == "countdown" ? L10n.s("Pronti") : ph["label"].str)).taFont(24, .semibold).lineLimit(1).minimumScaleFactor(0.6)
                Text(L10n.s(taClock(shown)))
                    .font(.system(size: 168, weight: .semibold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.25).padding(.horizontal, 12)
                    .accessibilityLabel("\(open ? L10n.s("Passati") : L10n.s("Rimasti")) \(shown / 60) minuti e \(shown % 60) secondi")
                if let next = ph["next"].raw as? [String: Any], let label = next["label"] as? String {
                    Text("Poi: \(L10n.s(label))\((next["seconds"] as? NSNumber).map { " · \(taClock($0.intValue))" } ?? "")").taFont(17).opacity(0.85)
                }
                if kind != "countdown", let total { Text("Totale \(taClock(elapsed)) di \(taClock(total))").taFont(15).opacity(0.75).padding(.top, 6) }
                else if kind != "countdown" { Text("Totale \(taClock(elapsed))").taFont(15).opacity(0.75).padding(.top, 6) }
                if mode == "amrap" || mode == "fortime", kind != "countdown" {
                    Text(L10n.s(mode == "amrap" ? String(localized: "Giri: \(laps.count)") : (laps.isEmpty ? L10n.s("Nessun giro segnato") : String(localized: "Ultimo giro: \(taClock(laps.last! - (laps.dropLast().last ?? 0)))")))).taFont(20, .semibold).padding(.top, 10)
                }
                Spacer(minLength: 8)
                VStack(spacing: 10) {
                    if (mode == "amrap" || mode == "fortime") && kind != "countdown" {
                        bigButton(mode == "amrap" ? L10n.s("+1 giro") : L10n.s("Giro"), fg: fg, bg: fg.opacity(0.18), action: lap)
                    }
                    HStack(spacing: 10) {
                        bigButton(paused ? L10n.s("Riprendi") : L10n.s("Pausa"), fg: bg, bg: fg, action: toggle)
                        if open { bigButton("Fatto", fg: fg, bg: fg.opacity(0.18), action: end) }
                        else { bigButton(kind == "countdown" ? L10n.s("Salta") : L10n.s("Salta fase"), fg: fg, bg: fg.opacity(0.18), action: skip) }
                    }
                }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 18).frame(maxWidth: 620)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(fg).background(bg.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.25), value: kind)
        .sensoryFeedback(.impact(weight: .light), trigger: tick)
        .onChange(of: "\(ph["index"].int ?? -1)") { _, _ in if !paused { TrainingFeedback.signal(core) } }
    }

    private func bigButton(_ title: String, fg: Color, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.s(title)).taFont(20, .semibold).foregroundStyle(fg).frame(maxWidth: .infinity, minHeight: 60)
                .background(bg, in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(CraftPressStyle())
    }

    private func resultBody(_ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            Text("Tempo").taFont(17).foregroundStyle(t.sub)
            Text(L10n.s(taClock(elapsed))).font(.system(size: 120, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.3)
            if mode == "amrap" { Text("\(laps.count) giri completi").taFont(24, .semibold).padding(.top, 4) }
            if mode == "fortime", !laps.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(zip(laps, [0] + laps).map { $0 - $1 }.enumerated()), id: \.offset) { i, s in
                        HStack { Text("Giro \(i + 1)"); Spacer(); Text(L10n.s(taClock(s) + " min")) }.taFont(15).frame(minHeight: 32)
                    }
                }.padding(.horizontal, 24).padding(.top, 8).frame(maxWidth: 420)
            }
            Spacer(minLength: 8)
            if let failure { TAInlineError(title: "Non salvato", message: failure.message, retry: failure.retry).padding(.horizontal, 14) }
            VStack(spacing: 8) {
                TTPrimary(title: "Salva e chiudi", icon: nil, action: finish)
                TTSecondary(title: "Non salvare", action: discard)
            }.padding(.horizontal, TAMeasure.margin).padding(.bottom, 18).frame(maxWidth: 620)
        }
    }
}
