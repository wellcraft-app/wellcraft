import SwiftUI

// Il timer del Mac: Tabata, EMOM, AMRAP, For Time e intervalli propri, più le sequenze di mobilità. Il tempo si legge dall'orologio,
// non si conta: con la finestra nascosta o il Mac occupato resta esatto. Lo stato è nel nucleo, con le stesse voci del telefono.

@MainActor final class DeskTimer: ObservableObject {
    static let shared = DeskTimer()
    enum Kind: String { case timer = "timer2", stretch }
    struct Phase: Equatable {
        var label = "", kind = "", next = ""
        /// Secondi alla fine della fase; nessuno: la fase finisce quando lo dice la persona (For Time senza tetto).
        var remaining: Int?
        var into = 0, length = 0, round = 0, rounds = 0, index = 0
        var finished = false
    }
    struct Step { let label, kind: String; let seconds: Int?; let round, rounds: Int }

    @Published private(set) var kind: Kind?
    @Published private(set) var phase = Phase()
    @Published private(set) var elapsed = 0
    @Published private(set) var paused = false
    @Published private(set) var laps: [Int] = []
    @Published var failure: String?
    private(set) var name = "", mode = ""
    private(set) var steps: [Step] = []
    /// Le posizioni, quando è una sequenza: la fase `index` è un lato di una di queste.
    private(set) var items: [StretchItem] = []
    private var base = J(nil), sw = TTStopwatch(J(nil)), ended: Int?
    private var clock: Timer?, awake: NSObjectProtocol?, heard = -1
    #if os(iOS)
    private static let ids = (0..<40).map { "wc.desk.\($0)" }
    #else
    private static let ids = (0..<40).map { "wc.timer2.\($0)" }
    #endif
    private var core: CoreStore { .shared }
    var total: Int? { steps.contains { $0.seconds == nil } ? nil : steps.reduce(0) { $0 + ($1.seconds ?? 0) } }
    /// La sequenza in corso è una seduta della programmazione.
    var planned: Bool { kind == .stretch && base["plan_session_id"].int != nil }
    var view: MacView { kind == .stretch ? .trainMobility : .trainIntervals }

    // MARK: Comandi

    /// All'avvio, o quando lo stato è cambiato altrove: un timer lasciato acceso riprende dal punto giusto.
    func wake() {
        if core.taGet("interval").isNull == false { core.taClear("interval") }
        if let k = [Kind.timer, .stretch].first(where: { !core.taGet($0.rawValue).isNull }) { load(k) } else if kind != nil { rest() }
    }
    /// Falso se ce n'è già uno in corso, o se il nucleo rifiuta le misure.
    @discardableResult func start(name: String, mode: String, config: [String: Any]) -> Bool {
        guard kind == nil else { return false }
        switch core.taTry("training.timer.build", config.merging(["mode": mode]) { _, m in m }) {
        case .failure(let e): failure = e.message; return false
        case .success(let b):
            if let e = core.taSet("timer2", ["name": name, "mode": mode, "segments": b["segments"].raw ?? [], "total_s": b["total_s"].int as Any? ?? NSNull(), "start": Date().timeIntervalSince1970, "paused_total": 0, "laps": [Int]()]) { failure = e.message; return false }
            load(.timer); return true
        }
    }
    /// `session`: la seduta della programmazione da cui si parte, che alla fine risulta fatta.
    @discardableResult func start(_ draft: StretchDraft, session: Int? = nil) -> Bool {
        guard kind == nil, !draft.items.isEmpty else { return false }
        var d: [String: Any] = ["name": draft.name, "items": draft.items.map(\.dict), "start": Date().timeIntervalSince1970, "paused_total": 0]
        if let session { d["plan_session_id"] = session }
        if let e = core.taSet("stretch", d) { failure = e.message; return false }
        load(.stretch); return true
    }
    func toggle() { if sw.paused { sw.resume() } else { sw.pause() }; store() }
    /// Alla fase dopo.
    func skip() { if let r = phase.remaining { sw.skip(r); heard = phase.index + 1; store() } }
    /// All'inizio di questa fase, o di quella prima se è appena cominciata.
    func back() {
        let i = phase.into > 2 ? phase.index : max(0, phase.index - 1)
        sw.seek(steps.prefix(i).reduce(0) { $0 + ($1.seconds ?? 0) }); heard = i; store()
    }
    func lap() { laps.append(sw.elapsed()); store() }
    /// For Time e AMRAP: la persona ha finito.
    func end() { ended = sw.elapsed(); store() }
    func discard() { guard let kind else { return }; TrainingNotifier.cancel(Self.ids); core.taSave(kind.rawValue, nil); rest(); core.refresh() }
    /// I dati sono stati cancellati o sostituiti: ci si ferma senza scrivere. Anche gli avvisi delle schermate intere del telefono.
    func forget() { TrainingNotifier.cancel(["wc.desk", "wc.timer2", "wc.stretch"].flatMap { p in (0..<40).map { "\(p).\($0)" } }); rest() }
    /// Scrive l'attività nello Storico. Se non riesce, il timer resta dov'è e lo si può riprovare.
    @discardableResult func save() -> Bool {
        guard let kind else { return false }
        let seconds = min(ended ?? sw.elapsed(), total ?? .max)
        let said = mode == "amrap" && !laps.isEmpty ? name + String(localized: " · \(laps.count) giri") : name
        let splits = mode == "fortime" ? zip(laps, [0] + laps).map { $0 - $1 } : []
        switch ttSaveActivity(core, kind: kind == .timer ? "timer" : "stretch", name: said, start: sw.started, seconds: seconds, splits: splits) {
        case .success(let id):
            let session = base["plan_session_id"].int
            failure = nil; discard()
            if kind == .stretch { PlanAsk.shared.saved(core, id, area: "mobility", session: session) }
            return true
        case .failure(let e): failure = e.message; return false
        }
    }

    // MARK: Orologio

    private func load(_ k: Kind) {
        base = core.taGet(k.rawValue); sw = TTStopwatch(base); kind = k; heard = -1; failure = nil
        name = base["name"].str; mode = base["mode"].str; laps = base["laps"].array.compactMap(\.int); ended = base["ended_s"].int
        if k == .timer {
            items = []
            steps = base["segments"].array.map { Step(label: L10n.s($0["label"].str), kind: $0["kind"].str, seconds: $0["seconds"].int, round: $0["round"].int ?? 0, rounds: $0["rounds"].int ?? 0) }
        } else {
            items = StretchItem.list(base["items"], catalog: stretchCatalog(core)); mode = "stretch"
            steps = items.flatMap { i in (0..<i.perSide).map { s in Step(label: L10n.s(i.name), kind: "work", seconds: i.seconds, round: i.perSide > 1 ? s + 1 : 0, rounds: i.perSide > 1 ? 2 : 0) } }
        }
        tick(); run()
    }
    #if os(iOS)
    /// La schermata intera prende il timer: qui si smette di contare, lo stato resta nel nucleo.
    func yield() { TrainingNotifier.cancel(Self.ids); rest() }
    /// Con lo schermo bloccato o l'app dietro, ogni fase arriva come notifica; con il timer in corso lo schermo resta acceso.
    private func plan(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
        TrainingNotifier.follow(Self.ids, on ? notices(from: sw.elapsed()) : [])
    }
    #endif
    /// Gli avvisi da `from` secondi in poi: un cambio di fase ciascuno, e la fine.
    func notices(from: Int) -> [TrainingNotifier.Notice] {
        var at = 0, all: [TrainingNotifier.Notice] = []; let stretch = kind == .stretch
        for (k, x) in steps.enumerated() {
            guard let len = x.seconds else { break }
            at += len
            guard at > from else { continue }
            let next = k + 1 < steps.count ? steps[k + 1] : nil
            let text = next.map { stretch ? NoticeText.stretch($0.label, side: $0.round > 1) : NoticeText.phase($0.label, round: $0.round, of: $0.rounds) } ?? (stretch ? NoticeText.stretchEnd : NoticeText.timerEnd)
            all.append(.init(title: text.title, body: text.body, after: TimeInterval(at - from), end: next == nil))
        }
        return all
    }
    private func rest() {
        #if os(iOS)
        if kind != nil { TrainingNotifier.cancel(Self.ids); UIApplication.shared.isIdleTimerDisabled = false }
        #endif
        clock?.invalidate(); clock = nil; if let awake { ProcessInfo.processInfo.endActivity(awake) }; awake = nil
        kind = nil; phase = Phase(); elapsed = 0; laps = []; ended = nil; steps = []; items = []; paused = false; failure = nil
    }
    private func store() {
        guard let kind else { return }
        var extra: [String: Any] = ["laps": laps]; if let ended { extra["ended_s"] = ended }
        ttStore(core, kind.rawValue, base, sw, extra: kind == .timer ? extra : [:]); base = core.taGet(kind.rawValue)
        tick(); run()
    }
    /// L'orologio gira solo quando serve, e in quel caso il sistema non addormenta l'app dietro le altre finestre.
    private func run() {
        clock?.invalidate(); clock = nil
        let on = kind != nil && !sw.paused && !phase.finished
        #if os(iOS)
        plan(on)
        #endif
        if on {
            let c = Timer(timeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { DeskTimer.shared.tick() } }
            c.tolerance = 0.02; RunLoop.main.add(c, forMode: .common); clock = c
            if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Timer") }
        } else if let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
    }
    private func tick() {
        // Finito con l'app chiusa: il conto si ferma alla fine del timer, non all'ora in cui la si riapre.
        let now = min(ended ?? sw.elapsed(), total ?? .max), p = at(now)
        if paused != sw.paused { paused = sw.paused }
        if elapsed != now { elapsed = now }
        if p != phase { phase = p }
        // Un segnale a ogni fase nuova e alla fine; non all'apertura.
        let mark = p.finished ? steps.count : p.index
        if heard >= 0, mark > heard, ended == nil { TrainingFeedback.signal(core) }
        heard = mark
        if p.finished, clock != nil { run() }
    }
    /// Dove si è dopo `s` secondi.
    func at(_ s: Int) -> Phase {
        var gone = 0
        for (i, x) in steps.enumerated() {
            if let n = x.seconds, s >= gone + n { gone += n; continue }
            let next = i + 1 < steps.count ? steps[i + 1] : nil
            return Phase(label: x.label, kind: x.kind, next: next.map { n in n.seconds.map { "\(n.label), \(Self.text($0))" } ?? n.label } ?? "", remaining: x.seconds.map { gone + $0 - s }, into: s - gone, length: x.seconds ?? 0, round: x.round, rounds: x.rounds, index: i, finished: ended != nil)
        }
        return Phase(label: L10n.s("Finito"), index: max(0, steps.count - 1), finished: true)
    }
    static func text(_ s: Int) -> String { s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: - In piccolo, dalle altre pagine

/// Il timer in corso quando si guarda altro: fase e secondi, un clic e si torna lì.
struct DeskTimerPill: View {
    @ObservedObject private var timer = DeskTimer.shared
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if timer.kind != nil, nav.view != timer.view {
            let t = CraftTheme(dark: scheme == .dark), p = timer.phase
            Button { nav.show(timer.view) } label: {
                HStack(spacing: 10) {
                    CraftIcon(name: timer.paused ? "pause" : "timer", size: 17).foregroundStyle(t.accent(.training))
                    Text(p.finished ? L10n.s("Finito") : p.label).deskType(.body, .semibold).lineLimit(1).frame(maxWidth: 180, alignment: .leading).fixedSize()
                    Text(DeskTimer.text(p.finished ? timer.elapsed : p.remaining ?? p.into)).deskType(.head, .semibold).monospacedDigit()
                }.padding(.horizontal, 16).frame(height: 42).background(t.surface, in: Capsule()).overlay(Capsule().strokeBorder(t.rule)).shadow(color: .black.opacity(t.dark ? 0.4 : 0.14), radius: 12, y: 4).contentShape(Capsule())
            }
            .buttonStyle(CraftPressStyle()).help("Torna al timer").accessibilityLabel("\(L10n.s("Timer")), \(timer.name)").accessibilityValue(p.finished ? L10n.s("Finito") : p.label)
            .transition(DeskMotion.calm ? .opacity : .offset(y: 12).combined(with: .opacity))
        }
    }
}

// MARK: - In grande

/// La fase in corso, leggibile da lontano, con i soli comandi che servono adesso.
struct DeskTimerRunning: View {
    let cell: DeskCell
    @ObservedObject private var timer = DeskTimer.shared
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var stopping = false
    @State private var sound = true

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), p = timer.phase, open = !core.get("training.workout.active").isNull
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 24) {
                if let item, cell.inside > 520 { StretchFigureView(name: item.name, zone: item.zone, size: min(210, cell.inner - 76), animated: !timer.paused && !DeskMotion.calm, left: p.rounds == 2 ? p.round == 2 : nil).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.label).deskType(.big, .semibold).tracking(-0.4).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    // Il numero si legge dall'altra parte della stanza: è l'unico testo fuori dalle cinque misure, come sul telefono.
                    Text(DeskTimer.text(p.finished ? timer.elapsed : p.remaining ?? p.into)).font(.system(size: cell.tall ? 92 : 56, weight: .semibold)).tracking(-2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(p.kind == "rest" || p.finished ? t.ink : t.accent(.training)).contentTransition(.identity)
                    Text(under(p)).deskType(.body).foregroundStyle(t.sub).monospacedDigit().lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let item, !p.finished { Text(L10n.s(item.how)).deskType(.body).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore).accessibilityLabel(p.label).accessibilityValue("\(p.remaining.map(DeskTimer.text) ?? DeskTimer.text(timer.elapsed)). \(under(p))").accessibilityAddTraits(.updatesFrequently)
            if !p.finished { bar(p, t) }
            if let f = timer.failure { Text(f).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            if p.finished { over(open) }
            else if stopping { ask(open) }
            else { controls(p) }
        }
        .onAppear { sound = TASettings.load(core).sound }
        .onChange(of: timer.kind) { _, _ in stopping = false }
    }
    private var item: StretchItem? {
        guard timer.kind == .stretch else { return nil }
        var i = timer.phase.index
        for x in timer.items { if i < x.perSide { return x }; i -= x.perSide }
        return timer.items.last
    }
    private func under(_ p: DeskTimer.Phase) -> String {
        if p.finished { return timer.name }
        var out: [String] = []
        if timer.kind == .stretch { if p.rounds == 2 { out.append(p.round == 1 ? L10n.s("primo lato") : L10n.s("secondo lato")) } }
        else if p.rounds > 1 { out.append(String(localized: "Giro \(p.round) di \(p.rounds)")) }
        if !timer.laps.isEmpty { out.append(String(localized: "\(timer.laps.count) giri segnati")) }
        if !p.next.isEmpty { out.append(String(localized: "Poi: \(p.next)")) }
        return out.isEmpty ? timer.name : out.joined(separator: " · ")
    }
    private func bar(_ p: DeskTimer.Phase, _ t: CraftTheme) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(t.ink.opacity(t.dark ? 0.14 : 0.08))
                if let all = timer.total, all > 0 { Capsule().fill(t.accent(.training)).frame(width: max(6, g.size.width * CGFloat(min(1, Double(timer.elapsed) / Double(all))))) }
            }
        }.frame(height: timer.total == nil ? 0 : 6).accessibilityHidden(true)
    }
    #if os(iOS)
    @EnvironmentObject private var router: CraftRouter
    /// Con il dito i comandi stanno su tre righe: prima quello che serve sempre.
    private func controls(_ p: DeskTimer.Phase) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { timer.toggle() } label: { Label(timer.paused ? "Riprendi" : "Pausa", systemImage: timer.paused ? "play.fill" : "pause.fill").frame(maxWidth: .infinity) }.buttonStyle(.deskPrimary)
                    .accessibilityLabel(timer.paused ? "Riprendi il timer" : "Pausa")
                if timer.steps.count > 1 {
                    Button { timer.back() } label: { CraftIcon(name: "left", size: 17) }.buttonStyle(.deskIcon).accessibilityLabel("Fase precedente")
                    Button { timer.skip() } label: { CraftIcon(name: "right", size: 17) }.buttonStyle(.deskIcon).disabled(p.remaining == nil).accessibilityLabel("Fase successiva")
                }
            }
            if timer.mode == "fortime" || timer.mode == "amrap" {
                DeskMenus {
                    Button { timer.lap() } label: { Text("Segna un giro").frame(maxWidth: .infinity) }.buttonStyle(.desk)
                    if timer.mode == "fortime" { Button { timer.end() } label: { Text("Ho finito").frame(maxWidth: .infinity) }.buttonStyle(.desk) }
                }
            }
            DeskMenus {
                Toggle("Suono", isOn: Binding(get: { sound }, set: { sound = $0; var s = TASettings.load(core); s.sound = $0; s.save(core) })).toggleStyle(DeskCheck()).fixedSize()
                Spacer(minLength: 0)
                Button("Schermo intero") { router.open(timer.kind == .stretch ? "stretch" : "timer", area: .training) }.buttonStyle(.desk)
                Button("Ferma") { withAnimation(DeskMotion.pop) { stopping = true } }.buttonStyle(.desk)
            }
        }
    }
    private func ask(_ open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Fermare il timer?").deskType(.body, .semibold)
            Button { timer.save() } label: { Text("Ferma e salva").frame(maxWidth: .infinity) }.buttonStyle(.deskPrimary).disabled(timer.elapsed < 10)
            Button(role: .destructive) { timer.discard() } label: { Text("Ferma senza salvare").frame(maxWidth: .infinity) }.buttonStyle(.desk)
            Button { stopping = false } label: { Text("Continua").frame(maxWidth: .infinity) }.buttonStyle(.desk)
        }
    }
    private func over(_ open: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if open { Text("Hai una seduta aperta: questo timer ne fa già parte.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            Button { if open { timer.discard() } else { timer.save() } } label: { Text(L10n.s(open ? "Chiudi" : "Salva nello storico")).frame(maxWidth: .infinity) }.buttonStyle(.deskPrimary)
            Button { if open { timer.save() } else { timer.discard() } } label: { Text(L10n.s(open ? "Salva a parte" : "Non salvare")).frame(maxWidth: .infinity) }.buttonStyle(.desk)
        }
    }
    #else
    private func controls(_ p: DeskTimer.Phase) -> some View {
        HStack(spacing: 10) {
            Button { timer.toggle() } label: { Label(timer.paused ? "Riprendi il timer" : "Pausa", systemImage: timer.paused ? "play.fill" : "pause.fill") }.buttonStyle(.deskPrimary)
            if timer.mode == "fortime" || timer.mode == "amrap" { Button("Segna un giro") { timer.lap() }.buttonStyle(.desk) }
            if timer.mode == "fortime" { Button("Ho finito") { timer.end() }.buttonStyle(.desk) }
            if timer.steps.count > 1 {
                Button { timer.back() } label: { CraftIcon(name: "left", size: 17) }.buttonStyle(.deskIcon).help("Fase precedente").accessibilityLabel("Fase precedente")
                Button { timer.skip() } label: { CraftIcon(name: "right", size: 17) }.buttonStyle(.deskIcon).disabled(p.remaining == nil).help("Fase successiva").accessibilityLabel("Fase successiva")
            }
            Spacer(minLength: 0)
            Toggle("Suono", isOn: Binding(get: { sound }, set: { sound = $0; var s = TASettings.load(core); s.sound = $0; s.save(core) })).toggleStyle(DeskCheck()).fixedSize()
            Button("Ferma") { withAnimation(DeskMotion.pop) { stopping = true } }.buttonStyle(.desk)
        }
    }
    private func ask(_ open: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Fermare il timer?").deskType(.body, .semibold)
            Spacer(minLength: 0)
            Button("Continua") { stopping = false }.buttonStyle(.desk).keyboardShortcut(.cancelAction)
            Button("Ferma senza salvare", role: .destructive) { timer.discard() }.buttonStyle(.desk)
            Button("Ferma e salva") { timer.save() }.buttonStyle(.deskPrimary).disabled(timer.elapsed < 10)
        }
    }
    /// Con una seduta aperta il timer ne fa parte: si chiude e basta, ma lo si può salvare a parte.
    private func over(_ open: Bool) -> some View {
        HStack(spacing: 10) {
            if open { Text("Hai una seduta aperta: questo timer ne fa già parte.").deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
            Button(open ? "Salva a parte" : "Non salvare") { if open { timer.save() } else { timer.discard() } }.buttonStyle(.desk)
            Button(open ? "Chiudi" : "Salva nello storico") { if open { timer.discard() } else { timer.save() } }.buttonStyle(.deskPrimary)
        }
    }
    #endif
}

// MARK: - Intervalli

struct MacIntervalsPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var timer = DeskTimer.shared
    @State private var setup = TimerSetup()
    static let board = MacTrainingPage.board(.trainIntervals)
    static let widgets = [DeskWidget("timer", .large), DeskWidget("pronti", .tall), DeskWidget("fatti", .full)]
    static let names = ["timer": "Timer", "pronti": "Timer pronti", "fatti": "Sedute fatte"]
    var body: some View {
        DeskBoardPage(area: .training, board: Self.board, title: "Allenamento", place: .training, widgets: Self.widgets, name: { L10n.s(Self.names[$0] ?? $0) }, choices: AnyView(TrainChoicesPanel()), trail: { TrainMore().deskStay("altro") }) { id, cell in
            switch id {
            case "timer":
                DeskTile(icon: "timer", title: timer.kind == .timer ? timer.name : L10n.s("Timer"), area: .training) {
                    if timer.kind == .timer { DeskTimerRunning(cell: cell) }
                    else if timer.kind == .stretch { DeskEmpty(text: "Stai seguendo una sequenza di mobilità: finiscila o fermala, poi avvia il timer.", action: ("Vai alla sequenza", { nav.show(.trainMobility) })) }
                    else { TimerSetupForm(setup: $setup, cell: cell) }
                }.deskSnug()
            case "pronti": TimerPresetsTile(cell: cell) { setup = $0 }.deskSnug()
            default: TrainDoneTile(area: .intervals, title: "Sedute fatte", cell: cell).deskSnug()
            }
        }
        .environment(\.noteExample, "Com’è andata? Per esempio: Tabata, 8 giri di squat")
    }
}

private struct TimerSetupForm: View {
    @Binding var setup: TimerSetup
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var timer = DeskTimer.shared
    @State private var saved = false
    private static let about = ["fortime": "Il tempo corre finché dici «Ho finito». Con un tetto, si ferma da solo.", "amrap": "Quanti giri riesci a fare nel tempo che scegli: li segni tu.", "emom": "A ogni segnale ricomincia il lavoro.",
                                "tabata": "Lavoro e recupero che si alternano.", "mixed": "Blocchi di lavoro e di riposo, nell’ordine che vuoi."]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DeskSegment(selection: $setup.mode, options: [("tabata", "Tabata"), ("emom", "EMOM"), ("amrap", "AMRAP"), ("fortime", "For Time"), ("mixed", "Misto")], wraps: true)
            // Cambiando tipo i campi non si spostano: quelli di prima sfumano e al loro posto compaiono i nuovi.
            ZStack(alignment: .topLeading) { Text(L10n.s(Self.about[setup.mode] ?? "")).deskType(.note).foregroundStyle(DeskSub()).id(setup.mode).transition(.opacity) }
            // Alto quanto i campi: «Avvia» sta subito sotto.
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 24, alignment: .leading)], alignment: .leading, spacing: 10) {
                        switch setup.mode {
                        case "amrap": step("Durata", $setup.amrapMin, 1, 1...120, "min")
                        case "emom": step("Ogni", $setup.emomEvery, 10, 10...600, "s"); step("Giri", $setup.emomRounds, 1, 1...60, "")
                        case "fortime": step("Tetto, zero per nessuno", $setup.capMin, 1, 0...180, "min")
                        case "mixed": EmptyView()
                        default: step("Lavoro", $setup.work, 5, 5...900, "s"); step("Recupero", $setup.rest, 5, 0...900, "s"); step("Giri", $setup.rounds, 1, 1...60, "")
                        }
                        step("Conto alla rovescia", $setup.countdown, 5, 0...60, "s")
                    }
                    if setup.mode == "mixed" { blocks }
                }.id(setup.mode).transition(.opacity)
            }
            if let f = timer.failure { Text(f).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            DeskMenus(spacing: 14) {
                Button("Avvia") { timer.start(name: setup.name, mode: setup.mode, config: setup.config) }.buttonStyle(.deskPrimary).disabled(setup.mode == "mixed" && setup.blocks.isEmpty)
                Button(saved ? "Salvato fra i tuoi" : "Salva fra i tuoi") { if core.perform("training.timer.preset.save", ["name": setup.name, "mode": setup.mode, "config": setup.config]) != nil { saved = true } }.buttonStyle(.deskLink).disabled(saved)
                Spacer(minLength: 0)
                Text(setup.total.map { String(localized: "In tutto \(DeskTimer.text($0))") } ?? L10n.s("Senza limite di tempo")).deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
            }
        }.onChange(of: setup) { _, _ in saved = false; timer.failure = nil }
    }
    private func step(_ title: String, _ v: Binding<Int>, _ by: Int, _ range: ClosedRange<Int>, _ unit: String) -> some View {
        DeskPair(spacing: 8, least: 6) { Text(L10n.s(title)).deskType(.body).deskName() } second: { HStack(spacing: 8) {
            TextField("", value: Binding(get: { v.wrappedValue }, set: { v.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(62).accessibilityLabel(L10n.s(title))
            Text(unit).deskType(.note).foregroundStyle(DeskSub()).fixedSize().frame(minWidth: 24, alignment: .leading)
            Stepper("", value: v, in: range, step: by).labelsHidden().accessibilityLabel(L10n.s(title))
        } }
    }
    private func seconds(_ b: Binding<TimerBlock>) -> some View {
        HStack(spacing: 10) {
            TextField("", value: b.seconds, format: .number).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(66).accessibilityLabel("Secondi")
            Text("s, per").deskType(.note).foregroundStyle(DeskSub())
        }
    }
    private func times(_ b: Binding<TimerBlock>) -> some View {
        HStack(spacing: 10) {
            TextField("", value: b.repeatCount, format: .number).textFieldStyle(DeskFieldStyle()).multilineTextAlignment(.trailing).deskWidth(48).accessibilityLabel("Volte")
            Text(b.wrappedValue.repeatCount == 1 ? "volta" : "volte").deskType(.note).foregroundStyle(DeskSub())
        }
    }
    private var blocks: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach($setup.blocks) { $b in
                let kind = DeskSegment(selection: $b.rest, options: [(false, "Lavoro"), (true, "Riposo")])
                let gone = Button { setup.blocks.removeAll { $0.id == b.id } } label: { CraftIcon(name: "x", size: 15) }.buttonStyle(.deskIcon).accessibilityLabel("Togli il blocco")
                #if os(iOS)
                // Su una riga sola non ci stanno: prima che cosa è, sotto quanto dura.
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) { kind.deskSlides(); Spacer(minLength: 0); gone }
                    DeskMenus { seconds($b); times($b) }
                }.padding(.bottom, 6)
                #else
                HStack(spacing: 10) { kind; seconds($b); times($b); Spacer(minLength: 0); gone }
                #endif
            }
            Button("Aggiungi un blocco") { setup.blocks.append(TimerBlock(rest: !(setup.blocks.last?.rest ?? true), seconds: 60)) }.buttonStyle(.deskLink)
        }
    }
}

/// I propri, poi quelli pronti: un clic avvia; «Modifica» li porta nel riquadro del timer.
private struct TimerPresetsTile: View {
    let cell: DeskCell
    let edit: (TimerSetup) -> Void
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var timer = DeskTimer.shared
    @Environment(\.colorScheme) private var scheme
    private struct Row: Identifiable { let id, name, about: String; let setup: TimerSetup; let own: Int? }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let mine = core.get("training.timer.presets").array.map { row("mio-\($0["id"].int ?? 0)", $0, own: $0["id"].int) }, 
            // Un timer pronto con gli stessi valori di uno proprio si vede una volta sola, fra i propri.
            ready = core.get("training.timer.library").array.map { row("pronto-\($0["key"].str)", $0, own: nil) }.filter { r in !mine.contains { Self.same($0.setup, r.setup) } }
        DeskTile(icon: "list", title: "Timer pronti", area: .training) {
            // Alto quanto l'elenco, fino al tetto della sua misura; poi si scorre.
            DeskScrollOnMac(high: cell.inner) {
                VStack(alignment: .leading, spacing: 0) {
                    if !mine.isEmpty { Text("I tuoi").deskType(.note, .semibold).foregroundStyle(t.sub).padding(.bottom, 2) }
                    ForEach(Array(mine.enumerated()), id: \.element.id) { i, r in if i > 0 { DeskLine() }; line(r, t) }
                    if !mine.isEmpty, !ready.isEmpty { Text("Pronti").deskType(.note, .semibold).foregroundStyle(t.sub).padding(.top, 12).padding(.bottom, 2) }
                    ForEach(Array(ready.enumerated()), id: \.element.id) { i, r in if i > 0 { DeskLine() }; line(r, t) }
                }
            }
        }
    }
    private static func same(_ a: TimerSetup, _ b: TimerSetup) -> Bool { a.mode == b.mode && NSDictionary(dictionary: a.config).isEqual(to: b.config) }
    private func row(_ id: String, _ j: J, own: Int?) -> Row {
        var s = TimerSetup(); s.load(mode: j["mode"].str, config: j["config"])
        return Row(id: id, name: L10n.s(j["name"].str), about: timerSummary(mode: j["mode"].str, config: j["config"]), setup: s, own: own)
    }
    private func line(_ r: Row, _ t: CraftTheme) -> some View {
        DeskPair(spacing: 8, least: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.name).deskType(.body, .medium).deskName().help(r.name)
                Text(r.about).deskType(.note).foregroundStyle(t.sub).monospacedDigit().deskName().help(r.about)
            }.accessibilityElement(children: .combine)
        } second: {
            HStack(spacing: 8) {
            Menu {
                Button("Modifica") { edit(r.setup) }
                if let own = r.own { Button("Elimina", role: .destructive) { UndoCenter.shared.remove(core, "training.timers.delete", ["id": own], name: r.name) } }
            } label: { CraftIcon(name: "dots", size: 16, said: String(localized: "Altre azioni per \(r.name)")) }.menuStyle(.button).buttonStyle(.deskIcon).menuIndicator(.hidden).fixedSize().accessibilityLabel(String(localized: "Altre azioni per \(r.name)"))
            Button("Avvia") { timer.start(name: r.name, mode: r.setup.mode, config: r.setup.config) }.buttonStyle(.desk).disabled(timer.kind != nil).accessibilityLabel("\(L10n.s("Avvia")), \(r.name)")
            }
        }.deskHeight(48).rowSwipe(delete: r.own.map { own in { UndoCenter.shared.remove(core, "training.timers.delete", ["id": own], name: r.name) } })
    }
}

/// Le ultime tre volte di una parte senza dettagli da aprire: giorno, nome, durata. Le altre sono nello Storico.
struct TrainDoneTile: View {
    let area: TrainArea
    let title: String
    let cell: DeskCell
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = core.get("training.history.brief").array.filter { $0["area"].str == area.rawValue }
        let across = min(3, max(1, Int(cell.inside / 300))), each = (3 + across - 1) / across, list = Array(all.prefix(3))
        DeskTile(icon: "calendar", title: title, area: .training, action: all.count > list.count ? ("Vedi tutto", L10n.s("Storico"), { TrainKept.shared.history = area.rawValue; nav.show(.trainHistory) }) : nil) {
            if list.isEmpty { DeskEmpty(text: "Compaiono qui quando ne salvi una.") }
            else {
                HStack(alignment: .top, spacing: 32) {
                    ForEach(0..<min(across, (list.count + each - 1) / each), id: \.self) { c in
                        VStack(spacing: 0) {
                            ForEach(Array(list.dropFirst(c * each).prefix(each).enumerated()), id: \.element.id) { i, a in
                                if i > 0 { DeskLine() }
                                DeskPair(spacing: 10) {
                                    Text(L10n.s(a["name"].str)).deskType(.body, .medium).deskName().help(L10n.s(a["name"].str))
                                } second: {
                                    Text(verbatim: "\(MacTrainingPage.when(a["started_at"].str, today: core.today)) · \(Fmt.duration(a["duration_s"].int))").deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
                                }.deskHeight(35).accessibilityElement(children: .combine)
                            }
                        }.frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
        }
    }
}

// MARK: - Mobilità

struct MacMobilityPage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @ObservedObject private var timer = DeskTimer.shared
    @Environment(\.colorScheme) private var scheme
    @State private var sheet: PageSheet?
    @State private var kind = "tutte"
    @State private var from = "sequenze"
    /// La seduta scelta al posto della prossima.
    @State private var picked: Int?
    @State private var guide = false
    @ObservedObject private var boards = DeskBoards.shared
    private enum PageSheet: Identifiable {
        case look(StretchDraft), build(StretchDraft), all, choose, sessions, write(PlanEdit)
        var id: String { switch self { case .look(let d): return "look-" + d.id; case .build(let d): return "build-" + d.id; case .all: return "all"; case .choose: return "choose"; case .sessions: return "sessions"; case .write(let d): return "write-\(d.id)" } }
    }
    static let board = MacTrainingPage.board(.trainMobility)
    static let widgets = [DeskWidget(top: "prossima", .tall, .large, start: .large), DeskWidget(top: "programma", .tall), DeskWidget(top: "genera", .full), DeskWidget("sequenze", .large), DeskWidget("costanza", .small), DeskWidget("fatte", .small)]
    static let names = ["prossima": "Prossima seduta", "programma": "Programmazione attiva", "genera": "Nuova programmazione", "sequenze": "Sequenze", "costanza": "Giorni di mobilità", "fatte": "Ultime volte"]

    var body: some View {
        let next = try? core.read("plans.next", ["area": "mobility", "date": core.today]), plan = next ?? J(nil), widgets = Self.widgets.generateFirst(next != nil && plan.isNull)
        // Una seduta cominciata dal suo riquadro va avanti lì; se il riquadro è nascosto, fra le sequenze.
        let above = timer.planned && !boards.layout(Self.board, widgets).hidden.contains("prossima")
        DeskBoardPage(area: .training, board: Self.board, title: "Allenamento", place: .training, widgets: widgets, name: { L10n.s(Self.names[$0] ?? $0) }, choices: AnyView(TrainChoicesPanel()), trail: { TrainMore().deskStay("altro") }) { id, cell in
            switch id {
            case "prossima":
                Group {
                    if above { DeskTile(icon: "body", title: timer.name, area: .training) { DeskTimerRunning(cell: cell) } }
                    else { PlanNextTile(area: .mobility, next: next, picked: $picked, busy: timer.kind != nil, cell: cell, start: start, choose: { open(.choose, in: id) }, generate: { guide = true }) }
                }.deskUnfold(item: item(id), title: "Prossima seduta") { panel($0, plan) }.deskSnug()
            case "programma":
                PlanActiveTile(area: .mobility, next: plan, shown: PlanNextTile.session(plan, picked)["id"].int, cell: cell, edit: { write(plan["plan"], "plans.get") }, base: { write(plan["plan"], "plans.base", ["source": "plan"]) },
                               write: { open(.write(.empty("mobility")), in: id) }, pick: { choose($0, plan) }, all: { open(.sessions, in: id) })
                    .deskUnfold(item: item(id), title: "Programmazione attiva") { panel($0, plan) }.deskSnug()
            case "genera":
                PlanGenerateTile(area: .mobility, cell: cell, run: { guide = true }, write: { open(.write(.empty("mobility")), in: id) })
                    .deskUnfold(item: item(id), title: "Nuova programmazione") { panel($0, plan) }.deskSnug()
            case "sequenze":
                Group {
                    if timer.kind == .stretch, !above { DeskTile(icon: "body", title: timer.name, area: .training) { DeskTimerRunning(cell: cell) } }
                    else { list(cell) }
                }
                .deskUnfold(item: item(id), title: "Sequenze") { panel($0, plan) }.deskSnug()
            case "costanza": days(cell).deskSnug()
            default: TrainDoneTile(area: .mobility, title: "Ultime volte", cell: cell).deskSnug()
            }
        }
        .sheet(isPresented: $guide) {
            PlanGuide(area: "mobility") { r in
                guide = false
                if let r { PlanFlow.offer(core, r["undo"], PlanText.name(core.get("plans.get", ["id": r["id"].int ?? 0]))) }
            }
        }
        .environment(\.noteExample, "Com’è andata? Per esempio: 10 minuti di mobilità per la schiena")
    }
    @ViewBuilder private func panel(_ which: PageSheet, _ plan: J) -> some View {
        switch which {
        case .look(let d):
            StretchLook(draft: d, busy: timer.kind != nil, edit: { sheet = .build(StretchDraft(id: d.id, name: d.name, items: d.items, customId: d.customId)) }, start: { sheet = nil; timer.start(d) },
                        base: { write(J(nil), "plans.base", d.customId.map { ["source": "routine", "id": $0] as [String: Any] } ?? ["source": "ready", "key": String(d.id.dropFirst(4))]) }) { sheet = nil }
        case .build(let d): StretchBuilderSheet(draft: d) { sheet = nil }.deskSheet(width: 520, height: 680, inside: 640)
        case .all: MacTrainingListSheet(title: L10n.s("Sequenze"), close: { sheet = nil }) { sequences }
        case .choose: PlanChooseSheet(next: plan, shown: PlanNextTile.session(plan, picked)["id"].int, pick: { choose($0, plan); sheet = nil }) { sheet = nil }
        case .sessions:
            MacTrainingListSheet(title: PlanText.name(plan["plan"]), close: { sheet = nil }) { PlanSessionRows(sessions: plan["sessions"].array, next: plan, shown: nil) { choose($0, plan); sheet = nil } }
        case .write(let d): PlanEditorSheet(draft: d) { sheet = nil }
        }
    }
    private func item(_ id: String) -> Binding<PageSheet?> { Binding(get: { from == id ? sheet : nil }, set: { sheet = $0 }) }
    private func open(_ s: PageSheet, in id: String) { DeskUnfold.shared.leave { from = id; sheet = s } }
    private func choose(_ id: Int, _ plan: J) { picked = id == plan["session"]["id"].int ? nil : id }
    private func start(_ s: J?) {
        guard let s else { return open(.all, in: "prossima") }
        if timer.start(StretchDraft(id: "plan", name: PlanText.name(s), items: StretchItem.list(s["items"], catalog: stretchCatalog(core))), session: s["id"].int) { picked = nil }
    }
    /// L'editor con ciò che risponde il nucleo: il programma stesso, o una copia da cambiare.
    private func write(_ p: J, _ cmd: String, _ more: [String: Any] = [:]) {
        var a = more
        if let id = p["id"].int { a["id"] = id }
        guard let j = try? core.read(cmd, a), !j.isNull else { return }
        let d = PlanEdit.of(j, plan: cmd == "plans.get" ? p["id"].int : nil, core)
        // Da una sequenza si resta nel riquadro da cui la si guardava.
        if p.isNull { sheet = .write(d) } else { open(.write(d), in: "programma") }
    }
    private func list(_ cell: DeskCell) -> some View {
        DeskTile(icon: "body", title: "Sequenze", area: .training, action: ("Nuova sequenza", "Nuova sequenza", { open(.build(StretchDraft(id: "new", name: "", items: [])), in: "sequenze") })) { sequences }
    }
    private var sequences: some View {
        let cat = stretchCatalog(core), tint = CraftTheme(dark: scheme == .dark).accent(.training)
        let mine = core.get("training.stretch.list").array.map { StretchDraft(id: "mine-\($0["id"].int ?? 0)", name: $0["name"].str, items: StretchItem.list($0["items"], catalog: cat), customId: $0["id"].int) }
        let ready = core.get("training.stretch.library").array.map { StretchDraft(id: "lib-" + $0["key"].str, name: L10n.s($0["name"].str), summary: L10n.s($0["summary"].str), items: StretchItem.list($0["items"], catalog: cat), ready: true) }
        // Uguale posizione per posizione: basta la propria. Se cambia qualcosa restano tutte e due, e la propria ha il segno «Tua».
        let same = { (a: StretchDraft, b: StretchDraft) in a.items.map { "\($0.key.isEmpty ? $0.name : $0.key)|\($0.seconds)|\($0.perSide)" } == b.items.map { "\($0.key.isEmpty ? $0.name : $0.key)|\($0.seconds)|\($0.perSide)" } }
        let all = mine + ready.filter { r in !mine.contains { same($0, r) } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 28, alignment: .top)], alignment: .leading, spacing: 0) {
                    ForEach(all) { d in
                        DeskPair(least: 0) {
                            Button { if case .all? = sheet { sheet = .look(d) } else { open(.look(d), in: "sequenze") } } label: {
                                HStack(spacing: 12) {
                                    if let f = d.items.first { StretchFigureView(name: f.name, zone: f.zone, size: 44).accessibilityHidden(true) }
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 7) {
                                            Text(d.name).deskType(.body, .medium).deskName().help(d.summary)
                                            if !d.ready { Text("Tua").deskType(.note, .semibold).foregroundStyle(tint).padding(.horizontal, 7).padding(.vertical, 1).background(tint.opacity(0.12), in: Capsule()).fixedSize() }
                                        }
                                        Text(String(localized: "\(d.items.count) posizioni · \(stretchMinutes(d.total))")).deskType(.note).foregroundStyle(DeskSub()).monospacedDigit().deskLines(1)
                                    }
                                    Spacer(minLength: 4)
                                }.contentShape(Rectangle())
                            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityElement(children: .combine).accessibilityHint("Mostra le posizioni")
                        } second: {
                            Button("Inizia") { if case .all? = sheet { sheet = nil }; timer.start(d) }.buttonStyle(.desk).disabled(timer.kind != nil).accessibilityLabel("\(L10n.s("Inizia")), \(d.name)")
                        }.deskHeight(56)
                    }
                }
    }
    /// Quanti giorni, e settimana per settimana. Nessuna serie da non interrompere.
    private func days(_ cell: DeskCell) -> some View {
        let k = core.get("training.stretch.consistency", ["date": core.today]), weeks = k["weeks"].array.map { $0["days"].double ?? 0 }
        return DeskTile(icon: "calendar", title: "Giorni di mobilità", area: .training) {
            HStack(alignment: .bottom, spacing: 20) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(k["days_28"].int ?? 0)").deskType(.title, .semibold).monospacedDigit()
                    Text("negli ultimi 28 giorni").deskType(.note).foregroundStyle(DeskSub())
                }.fixedSize().accessibilityElement(children: .combine)
                TrainBars(values: weeks, tint: CraftTheme(dark: false).accent(.training)).frame(maxWidth: 220).frame(height: 64)
            }.frame(maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// Le posizioni di una sequenza prima di cominciarla.
private struct StretchLook: View {
    let draft: StretchDraft
    let busy: Bool
    let edit: () -> Void, start: () -> Void, base: () -> Void, close: () -> Void
    @EnvironmentObject private var core: CoreStore
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.name).deskType(.big, .semibold).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    Text([draft.summary, String(localized: "\(draft.items.count) posizioni · \(stretchMinutes(draft.total))")].filter { !$0.isEmpty }.joined(separator: " ")).deskType(.note).foregroundStyle(DeskSub()).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let id = draft.customId {
                    Button("Elimina", role: .destructive) { if UndoCenter.shared.remove(core, "training.stretch.delete", ["id": id], name: draft.name) { close() } }.buttonStyle(.deskLink)
                    Button("Modifica", action: edit).buttonStyle(.desk)
                }
                Button("Chiudi", action: close).buttonStyle(.desk).deskCancel()
                Button("Inizia", action: start).buttonStyle(.deskPrimary).disabled(busy)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 28, alignment: .top)], alignment: .leading, spacing: 14) {
                ForEach(draft.items) { i in
                    HStack(alignment: .top, spacing: 12) {
                        StretchFigureView(name: i.name, zone: i.zone, size: 60).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.s(i.name)).deskType(.body, .semibold)
                            Text(i.perSide > 1 ? String(localized: "\(i.seconds) s per lato") : "\(i.seconds) s").deskType(.note).foregroundStyle(DeskSub()).monospacedDigit()
                            Text(L10n.s(i.how)).deskType(.note).fixedSize(horizontal: false, vertical: true)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }
            Button("Usa come base", action: base).buttonStyle(.deskLink).accessibilityHint("Ne fa una programmazione da cambiare: la sequenza resta com’è")
        }.deskSheet(width: 720, pad: 24)
    }
}
