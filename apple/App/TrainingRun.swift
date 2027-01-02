import SwiftUI

import CoreLocation

// MARK: - 15a Corsa: registrazione

struct RunRecordingScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var editDistance = false
    /// La seduta con cui si è arrivati da Cardio; nessuna: corsa libera.
    @State private var chosen: J?

    @State private var failure: TTSaveFailure? = TrainingDemoPrep.failure.map { TTSaveFailure(message: $0, retry: {}) }
    var body: some View {
        let st = core.taGet("run")
        Group { if st.isNull { prepare } else { recording(st) } }
            .sheet(isPresented: $editDistance) { DistanceSheet(current: st["distance_m"].double ?? 0) { m in
                setDistance(m); editDistance = false
            } cancel: { editDistance = false } }
            .task { TrainingDemoPrep.run(core) }
    }

    #if os(iOS)
    private static let intro = "Il tempo parte quando premi Inizia. Il GPS misura distanza e passo, anche a schermo spento; la distanza puoi sempre scriverla tu."
    #else
    private static let intro = "Il tempo parte quando premi Inizia. Sul Mac la distanza la scrivi tu; il passo lo calcola l’app."
    #endif

    /// Il GPS segue la corsa in registrazione e si ferma in pausa.
    private func follow(_ paused: Bool) {
        #if os(iOS)
        if paused { RunGPS.shared.stop() } else { RunGPS.shared.start(core) }
        #endif
    }

    #if os(iOS)
    @ObservedObject private var gps = RunGPS.shared
    #endif

    private var gpsProblem: String? {
        #if os(iOS)
        return gps.problem
        #else
        return nil
        #endif
    }

    private var prepare: some View {
        let t = CraftTheme(dark: scheme == .dark)
        return TTFocusPage {
            TTFocusTop(small: "Allenamento", big: "Corsa") {
                TTRoundButton(icon: "x", label: "Chiudi") { ttClose(router) }
            } right: { Color.clear.frame(width: 44, height: 44) }
        } content: {
            TTCard(current: true) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Registra una corsa").taFont(20, .semibold).tracking(-0.64)
                    Text(L10n.s(Self.intro))
                        .taFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    RunMapSwitch().padding(.top, 8)
                }
            }
            if let chosen {
                TTCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: PlanText.name(chosen)).taFont(17, .semibold)
                        Text(verbatim: PlanText.facts(chosen, core)).taFont(13).foregroundStyle(t.sub)
                        if !chosen["note"].str.isEmpty { Text(verbatim: L10n.core(chosen["note"].str)).taFont(15).padding(.top, 4) }
                    }.fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 12)
                TTPrimary(title: "Inizia", icon: nil) { begin(chosen) }.padding(.top, 14)
                TASecondary(title: "Corsa libera") { self.chosen = nil }.padding(.top, 8)
            } else { TTPrimary(title: "Inizia", icon: nil) { begin(J(nil)) }.padding(.top, 14) }
            let week = core.get("training.history.week", ["date": core.today])
            if (week["distance_m"].double ?? 0) > 0 {
                LibStats(items: [("Questa settimana", CardioText.mine(week["distance_m"].double ?? 0))]).padding(.top, 14)
            }
            TARunPlanSection { begin($0) }
        }
        .onAppear { if let s = TrainingRuntime.shared.runSession { chosen = s; TrainingRuntime.shared.runSession = nil } }
    }

    private func begin(_ session: J) {
        var d: [String: Any] = ["start": Date().timeIntervalSince1970, "paused_total": 0, "distance_m": 0, "laps": [Int]()]
        // Una seduta della programmazione si lega dopo il salvataggio; quelle del piano di corsa vanno nell'attività.
        if let id = session["id"].int { d[session["legacy"].isNull || session["legacy"].bool ? "plan_id" : "plan_session_id"] = id; d["name"] = session["name"].str }
        core.taSave("run", d); core.refresh()
    }

    private func recording(_ st: J) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        var sw = TTStopwatch(st)
        let laps = st["laps"].array.compactMap(\.int)
        let dist = st["distance_m"].double ?? 0
        let segments = runSegments(st["route"].array)
        let measured = !segments.isEmpty && !st["manual"].bool
        return TTFocusPage {
            TTFocusTop(small: "Corsa", big: sw.paused ? L10n.s("In pausa") : L10n.s("In registrazione")) {
                TTRoundButton(icon: "down", label: "Riduci") { ttClose(router) }
            } right: { Color.clear.frame(width: 44, height: 44) }
        } content: {
            TTCard(current: true) {
                VStack(spacing: 0) {
                    Button { editDistance = true } label: {
                        Text("\(ttKm(dist)) km").taFont(64, .semibold).tracking(-3.2)
                            .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.buttonStyle(TAPressStyle()).accessibilityLabel("Distanza \(ttKm(dist)) chilometri").accessibilityHint("Tocca per scriverla")
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let secs = sw.elapsed(ctx.date)
                        let pace = (try? core.call("training.run.pace", ["duration_s": secs, "distance_m": dist]))?["pace_s_per_km"].double
                        HStack(spacing: 8) {
                            statTile("Tempo", taClock(secs) + " min", t)
                            statTile("Passo medio", ttPace(pace) + " min/km", t)
                        }.padding(.top, 12)
                    }
                }
            }
            if !segments.isEmpty { RunRouteView(segments: segments).padding(.top, 12) }
            TTCard {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        TinyButton(title: "−0,1 km") { setDistance(max(0, dist - 100)) }
                        TinyButton(title: "+0,1 km") { setDistance(dist + 100) }
                        TinyButton(title: "Scrivi") { editDistance = true }
                    }
                    Text(L10n.s(measured ? L10n.s("Distanza dal GPS. Se la scrivi tu, resta la tua.") : gpsProblem ?? (st["manual"].bool ? L10n.s("Distanza inserita a mano.") : L10n.s("In attesa del GPS. Puoi anche scrivere la distanza."))))
                        .taFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.top, 12)
            if !measured {
                TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    VStack(spacing: 0) {
                        TTTapRow(lead: .glyph("flag"), title: "Segna un chilometro", subtitle: laps.isEmpty ? L10n.s("Registra il passo del chilometro appena finito") : String(localized: "Ultimo: \(taClock(laps.last ?? 0)) min/km"), value: "\(laps.count) km", first: true) {
                            let spent = laps.reduce(0, +)
                            let lap = max(1, sw.elapsed() - spent)
                            var d = st.dict; d["laps"] = laps + [lap]; d["distance_m"] = max(dist, Double((laps.count + 1) * 1000))
                            core.taSave("run", d); core.refresh()
                        }
                    }
                }.padding(.top, 12)
            }
            TTPrimary(title: sw.paused ? L10n.s("Riprendi") : L10n.s("Pausa"), icon: "pause") {
                if sw.paused { sw.resume() } else { sw.pause() }
                ttStore(core, "run", st, sw)
                follow(sw.paused)
            }.padding(.top, 14)
            if let failure {
                TAInlineError(title: "La corsa non è stata salvata", message: failure.message, retry: failure.retry).padding(.top, 8)
            }
            holdToEnd(t) {
                finishRun(name: st["name"].str.isEmpty ? L10n.s("Corsa") : st["name"].str, start: sw.start, seconds: sw.elapsed(), distance: dist > 0 ? dist : nil,
                          splits: laps, planId: st["plan_id"].int, route: segments.isEmpty ? nil : st.dict["route"], stop: { follow(true) })
            }.padding(.top, 8)
        }
        .onAppear { follow(sw.paused) }
    }

    private func finishRun(name: String, start: Double, seconds: Int, distance: Double?, splits: [Int], planId: Int?, route: Any?, stop: @escaping () -> Void) {
        switch ttSaveActivity(core, kind: "run", name: name, start: start, seconds: seconds, distance: distance, splits: splits, planId: planId, route: route) {
        case .success(let id):
            failure = nil; stop()
            TrainingRuntime.shared.finishedRunId = id
            let session = core.taGet("run")["plan_session_id"].int
            core.taSave("run", nil); core.refresh()
            if planId == nil { PlanAsk.shared.saved(core, id, area: "cardio", session: session) }
            router.root(); router.open("corsafine")
        case .failure(let e):
            failure = TTSaveFailure(message: e.message) { finishRun(name: name, start: start, seconds: seconds, distance: distance, splits: splits, planId: planId, route: route, stop: stop) }
        }
    }

    private func setDistance(_ m: Double) { _ = core.perform("training.run.distance", ["distance_m": m]); core.refresh() }

    private func statTile(_ small: String, _ big: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.s(small)).taFont(13).foregroundStyle(t.sub)
            Text(L10n.s(big)).taFont(17, .semibold).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.surface, in: RoundedRectangle(cornerRadius: 13))
            .background(t.accent(.training).opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityElement(children: .combine)
    }

    /// «Tieni premuto per terminare»: serve una pressione lunga; mentre si tiene, il pulsante si riempie.
    private func holdToEnd(_ t: CraftTheme, _ end: @escaping () -> Void) -> some View {
        HoldButton(t: t, action: end)
    }
}

private struct HoldButton: View {
    let t: CraftTheme
    let action: () -> Void
    @State private var pressing = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17)
        Text(L10n.s(pressing ? L10n.s("Continua a tenere premuto…") : L10n.s("Tieni premuto per terminare"))).taFont(17, .medium).foregroundStyle(t.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background {
                ZStack(alignment: .leading) {
                    t.surface
                    GeometryReader { g in
                        t.accent(.training).opacity(0.30).frame(width: pressing ? g.size.width : 0)
                            .animation(pressing ? .linear(duration: 0.8) : .easeOut(duration: 0.15), value: pressing)
                    }
                }.clipShape(shape)
            }
            .overlay(shape.strokeBorder(t.edge, lineWidth: 1))
            .contentShape(shape)
            .onLongPressGesture(minimumDuration: 0.8, perform: action, onPressingChanged: { pressing = $0 })
            .sensoryFeedback(.impact(weight: .light), trigger: pressing)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Termina e salva la corsa", action)
    }
}

private struct TinyButton: View {
    let title: String
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Button(action: action) {
            Text(L10n.s(title)).taFont(15, .medium).foregroundStyle(t.ink).frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 14).fill(t.surface))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(t.edge, lineWidth: 1))
        }.buttonStyle(TAPressStyle())
    }
}

private struct DistanceSheet: View {
    let current: Double
    let save: (Double) -> Void
    let cancel: () -> Void
    @State private var text = ""
    var body: some View {
        // Non toccata: la distanza misurata resta quella, senza arrotondarla ai due decimali che si vedono.
        let v = current > 0 && text == ttKm(current) ? current / 1000 : taParse(text, thousands: false)
        TASheetPage(title: "Distanza", doneTitle: "Salva", onDone: { if let v, v >= 0 { save(v * 1000) } }) {
            TAInput(title: "Chilometri percorsi", text: $text, prompt: "5,00", numeric: true).padding(.top, 12)
            TANote(text: "Scrivi i chilometri con la virgola, per esempio 4,62.").padding(.top, 8)
        }
        .onAppear { text = current > 0 ? ttKm(current) : "" }
        .presentationDetents([.medium])
    }
}
