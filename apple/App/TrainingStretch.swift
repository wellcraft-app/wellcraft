import SwiftUI

// Stretching: routine pronte e proprie, anteprima con durata modificabile, conduzione guidata, costanza.
// Struttura ispirata alle note «Competitor» (Bend); testi, posizioni e routine sono nostri.

// MARK: - Modello

struct StretchItem: Identifiable, Equatable {
    var id = UUID()
    var key = ""
    var name: String
    var zone = ""
    var seconds = 30
    var sides = 1
    var how = ""
    var figure = "stand"

    var perSide: Int { min(max(sides, 1), 2) }
    var total: Int { seconds * perSide }
    var dict: [String: Any] { ["key": key, "name": name, "zone": zone, "seconds": seconds, "sides": perSide, "how": how, "figure": figure] }

    init(name: String, key: String = "", zone: String = "", seconds: Int = 30, sides: Int = 1, how: String = "", figure: String = "stand") {
        self.name = name; self.key = key; self.zone = zone; self.seconds = seconds; self.sides = sides; self.how = how; self.figure = figure
    }
    /// Da un dizionario del nucleo; le routine vecchie non hanno chiave o spiegazione: si completano dal catalogo per nome.
    init(_ d: [String: Any], catalog: [StretchItem]) {
        let name = (d["name"] as? String) ?? ""
        let known = catalog.first { $0.key == (d["key"] as? String ?? "#") } ?? catalog.first { $0.name == name }
        self.init(name: name, key: known?.key ?? "", zone: (d["zone"] as? String) ?? known?.zone ?? "",
                  seconds: (d["seconds"] as? NSNumber)?.intValue ?? known?.seconds ?? 30, sides: (d["sides"] as? NSNumber)?.intValue ?? known?.sides ?? 1,
                  how: (d["how"] as? String) ?? known?.how ?? "", figure: (d["figure"] as? String) ?? known?.figure ?? "stand")
    }
    static func list(_ j: J, catalog: [StretchItem]) -> [StretchItem] {
        var raw: [[String: Any]] = []
        if let a = j.raw as? [[String: Any]] { raw = a }
        else if let s = j.string, let d = s.data(using: .utf8), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] { raw = a }
        return raw.map { StretchItem($0, catalog: catalog) }
    }
}

struct StretchDraft: Identifiable {
    let id: String
    var name: String
    var summary = ""
    var items: [StretchItem]
    var customId: Int? = nil
    var ready = false
    var total: Int { items.reduce(0) { $0 + $1.total } }
}

func stretchMinutes(_ seconds: Int) -> String {
    seconds < 90 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded())) min"
}

@MainActor func stretchCatalog(_ core: CoreStore) -> [StretchItem] {
    core.get("training.stretch.positions").array.map {
        StretchItem(name: $0["name"].str, key: $0["key"].str, zone: $0["zone"].str, seconds: $0["seconds"].int ?? 30,
                    sides: $0["sides"].int ?? 1, how: $0["how"].str, figure: $0["figure"].str)
    }
}

// MARK: - Schermata

struct StretchScreen: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var preview: StretchDraft?
    @State private var builder: StretchDraft?
    @State private var settings = false
    @State private var info = false
    @State private var confirmStop = false
    @State private var failure: TTSaveFailure? = TrainingDemoPrep.failure.map { TTSaveFailure(message: $0, retry: {}) }
    private static let ids = (0..<40).map { "wc.stretch.\($0)" }

    var body: some View {
        let st = core.taGet("stretch")
        Group { if st.isNull { hub } else { running(st) } }
            .sheet(isPresented: $settings) { TTSoundSheet { settings = false } }
            .sheet(item: $preview) { d in StretchPreviewSheet(draft: d, edit: { builder = $0 }) { preview = nil } }
            .sheet(item: $builder) { d in StretchBuilderSheet(draft: d) { builder = nil } }
            .task { demoStart() }
    }

    /// Solo per le catture (`--demo --snapshot --run-stretch`).
    private func demoStart() {
        guard TrainingDemoPrep.has("--run-stretch"), core.taGet("stretch").isNull,
              let r = core.get("training.stretch.library").array.first(where: { $0["key"].str == "dopo_spinta" }) else { return }
        let cat = stretchCatalog(core)
        let items = StretchItem.list(r["items"], catalog: cat)
        core.taSet("stretch", ["name": r["name"].str, "items": items.map(\.dict), "start": Date().timeIntervalSince1970 - 112, "paused_total": 0])
        core.refresh()
    }

    // MARK: Elenco

    private var hub: some View {
        let cat = stretchCatalog(core)
        let library = core.get("training.stretch.library").array
        let mine = core.get("training.stretch.list").array.filter { $0["custom"].bool }
        let groups = library.reduce(into: [(String, [J])]()) { acc, r in
            if let i = acc.firstIndex(where: { $0.0 == r["category"].str }) { acc[i].1.append(r) } else { acc.append((r["category"].str, [r])) }
        }
        return TTFocusPage {
            TTFocusTop(small: "Allenamento", big: "Stretching") {
                TTRoundButton(icon: "x", label: "Chiudi") { ttClose(router) }
            } right: { TTRoundButton(icon: "gear", label: "Impostazioni del timer") { settings = true } }
        } content: {
            StretchConsistencyCard(info: $info)
            ForEach(groups, id: \.0) { g in
                TTSectionTitle(g.0)
                TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    VStack(spacing: 0) {
                        ForEach(Array(g.1.enumerated()), id: \.element.id) { i, r in
                            let items = StretchItem.list(r["items"], catalog: cat)
                            TTTapRow(lead: .glyph("body"), title: r["name"].str, subtitle: String(localized: "\(items.count) posizioni · \(r["summary"].str)"),
                                     value: stretchMinutes(r["total_s"].int ?? 0), first: i == 0) {
                                preview = StretchDraft(id: "lib-" + r["key"].str, name: r["name"].str, summary: r["summary"].str, items: items, ready: true)
                            }
                        }
                    }
                }.padding(.top, 8)
            }
            TTSectionTitle("Le mie routine")
            if !mine.isEmpty {
                TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                    VStack(spacing: 0) {
                        ForEach(Array(mine.enumerated()), id: \.element.id) { i, r in
                            let items = StretchItem.list(r["items"], catalog: cat)
                            let draft = StretchDraft(id: "mine-\(r["id"].int ?? 0)", name: r["name"].str, items: items, customId: r["id"].int)
                            HStack(spacing: 0) {
                                TTTapRow(lead: .glyph("body"), title: r["name"].str, subtitle: String(localized: "\(items.count) posizioni"), value: stretchMinutes(draft.total), first: i == 0) { preview = draft }
                                Menu {
                                    Button("Modifica") { builder = draft }
                                    Button("Elimina la routine", role: .destructive) { remove(draft) }
                                } label: { CraftIcon(name: "dots", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                    .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Altre azioni per \(L10n.s(r["name"].str))")
                            }.rowSwipe(delete: { remove(draft) })
                        }
                    }
                }.padding(.top, 8)
            }
            TTPlainAction(title: "Nuova routine", icon: "plus") { builder = StretchDraft(id: "new", name: "", items: []) }
        }
    }

    private func remove(_ d: StretchDraft) { UndoCenter.shared.remove(core, "training.stretch.delete", ["id": d.customId ?? 0], name: d.name) }

    // MARK: Conduzione

    private func steps(_ items: [StretchItem]) -> [(item: Int, side: Int, seconds: Int)] {
        items.enumerated().flatMap { i, it in (0..<it.perSide).map { (i, $0, it.seconds) } }
    }
    private func locate(_ s: [(item: Int, side: Int, seconds: Int)], _ elapsed: Int) -> (idx: Int?, into: Int, start: Int) {
        var acc = 0
        for (i, x) in s.enumerated() {
            if elapsed < acc + x.seconds { return (i, elapsed - acc, acc) }
            acc += x.seconds
        }
        return (nil, 0, acc)
    }

    private func running(_ st: J) -> some View {
        let cat = stretchCatalog(core)
        let items = StretchItem.list(st["items"], catalog: cat), s = steps(items)
        let total = s.reduce(0) { $0 + $1.seconds }
        var sw = TTStopwatch(st)
        func save(name: String, seconds: Int, then: @escaping () -> Void) {
            switch ttSaveActivity(core, kind: "stretch", name: name, start: sw.start, seconds: seconds) {
            case .success(let id):
                failure = nil; TrainingNotifier.cancel(Self.ids); core.taClear("stretch"); core.refresh()
                PlanAsk.shared.saved(core, id, area: "mobility", session: st["plan_session_id"].int); then()
            case .failure(let e): failure = TTSaveFailure(message: e.message) { save(name: name, seconds: seconds, then: then) }
            }
        }
        return TTFocusPage {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let p = locate(s, sw.elapsed(ctx.date))
                TTFocusTop(small: st["name"].str, big: p.idx.map { String(localized: "Posizione \(s[$0].item + 1) di \(items.count)") } ?? L10n.s("Finita")) {
                    TTRoundButton(icon: "x", label: "Ferma lo stretching") { confirmStop = true }
                } right: { TTRoundButton(icon: "gear", label: "Impostazioni del timer") { settings = true } }
            }
        } content: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = sw.elapsed(ctx.date)
                let p = locate(s, elapsed)
                StretchRunBody(items: items, steps: s, idx: p.idx, into: p.into, paused: sw.paused, total: total, elapsed: elapsed) {
                    if sw.paused { sw.resume() } else { sw.pause() }
                    ttStore(core, "stretch", st, sw); reschedule(items, s, from: sw.paused ? nil : sw.elapsed())
                } back: {
                    // Dentro i primi 3 secondi si torna alla posizione prima, altrimenti si riparte da questa.
                    if let i = p.idx { sw.seek(p.into > 3 || i == 0 ? p.start : p.start - s[i - 1].seconds) }
                    ttStore(core, "stretch", st, sw); reschedule(items, s, from: sw.paused ? nil : sw.elapsed())
                } skip: {
                    if let i = p.idx { sw.seek(p.start + s[i].seconds) }
                    ttStore(core, "stretch", st, sw); reschedule(items, s, from: sw.paused ? nil : sw.elapsed())
                } finish: { save(name: st["name"].str, seconds: total) { router.root() } }
            }
        }
        .modifier(TTSaveFailureBar(failure: failure))
        .modifier(TAKeepAwake())
        .onAppear { reschedule(items, s, from: sw.paused ? nil : sw.elapsed()) }
        .confirmationDialog("Fermare lo stretching?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Ferma e salva") {
                let el = sw.elapsed()
                if el >= 10 { save(name: st["name"].str, seconds: el) {} } else { TrainingNotifier.cancel(Self.ids); core.taClear("stretch"); core.refresh() }
            }
            Button("Ferma senza salvare", role: .destructive) { TrainingNotifier.cancel(Self.ids); core.taClear("stretch"); core.refresh() }
            Button("Continua", role: .cancel) {}
        }
    }

    /// Notifiche ai cambi di posizione (con l'app in background o lo schermo bloccato). `from` nil = in pausa.
    private func reschedule(_ items: [StretchItem], _ s: [(item: Int, side: Int, seconds: Int)], from elapsed: Int?) {
        TrainingNotifier.cancel(Self.ids)
        guard let elapsed else { return }
        Task {
            guard await TrainingNotifier.authorize() else { return }
            var at = 0, n = 0
            for (k, x) in s.enumerated() {
                at += x.seconds
                guard at > elapsed, n < Self.ids.count else { continue }
                let last = k == s.count - 1
                let next = last ? nil : items[s[k + 1].item].name
                TrainingNotifier.schedule(id: Self.ids[n], title: last ? L10n.s("Stretching finito") : L10n.s("Prossima posizione"),
                                          body: last ? String(localized: "\(items.count) posizioni fatte") : (next ?? ""), after: TimeInterval(at - elapsed)); n += 1
            }
        }
    }
}

private struct StretchRunBody: View {
    let items: [StretchItem]
    let steps: [(item: Int, side: Int, seconds: Int)]
    let idx: Int?
    let into: Int
    let paused: Bool
    let total: Int
    let elapsed: Int
    let toggle: () -> Void
    let back: () -> Void
    let skip: () -> Void
    let finish: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 0) {
            if let idx {
                let s = steps[idx], item = items[s.item]
                let sideText = item.perSide == 2 ? (s.side == 0 ? L10n.s("Lato destro") : L10n.s("Lato sinistro")) : L10n.s("Tieni la posizione")
                TTCard(current: true, padding: .init(top: 20, leading: 18, bottom: 22, trailing: 18)) {
                    VStack(spacing: 0) {
                        StretchFigureView(name: item.name, zone: item.zone, size: 150, animated: !paused, left: item.perSide == 2 ? s.side == 1 : nil)
                        Text(L10n.s(item.name)).taFont(28, .semibold).tracking(-1.1).multilineTextAlignment(.center).padding(.top, 10)
                        Text(L10n.s(paused ? L10n.s("In pausa") : sideText)).taFont(17, .medium).foregroundStyle(t.accent(.training)).padding(.top, 2)
                        if !item.how.isEmpty { Text(L10n.s(item.how)).taFont(15).foregroundStyle(t.sub).multilineTextAlignment(.center).padding(.top, 4) }
                        TTBigClock(text: taClock(s.seconds - into)).padding(.top, 14)
                        TTNotch(fraction: Double(into) / Double(max(s.seconds, 1)), start: "0 s", end: "\(s.seconds) s", label: String(localized: "\(into) secondi passati su \(s.seconds)")).padding(.top, 14)
                    }.frame(maxWidth: .infinity)
                }
                let upcoming = steps.indices.contains(idx + 1) ? steps[idx + 1] : nil
                if let upcoming {
                    let n = items[upcoming.item]
                    TTCard(padding: .init(top: 4, leading: 16, bottom: 4, trailing: 16)) {
                        TTRow(lead: .glyph("right"), title: String(localized: "Poi: \(L10n.s(n.name))"),
                              subtitle: n.perSide == 2 ? (upcoming.item == s.item ? L10n.s("Lato sinistro") : L10n.s("Lato destro, poi sinistro")) : L10n.s("Tieni la posizione"),
                              value: "\(n.seconds) s", first: true)
                    }.padding(.top, 12)
                }
                HStack(spacing: 8) {
                    TTRoundButton(icon: "left", label: "Posizione precedente", action: back)
                    TTPrimary(title: paused ? L10n.s("Riprendi") : L10n.s("Pausa"), icon: "pause", action: toggle)
                    TTRoundButton(icon: "right", label: "Posizione successiva", action: skip)
                }.padding(.top, 14)
                Text("Passati \(taClock(elapsed)) di \(taClock(total)) min").taFont(13).foregroundStyle(t.sub).padding(.top, 10)
            } else {
                TTCard(current: true, padding: .init(top: 34, leading: 18, bottom: 26, trailing: 18)) {
                    VStack(spacing: 6) {
                        Text("Routine finita").taFont(32, .semibold).tracking(-1.28)
                        Text("\(items.count) posizioni · \(taClock(total)) min").taFont(15).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity)
                }
                TTPrimary(title: "Salva e chiudi", icon: nil, action: finish).padding(.top, 14)
            }
        }
        .onChange(of: "\(idx ?? -1)") { _, _ in if !paused { TrainingFeedback.signal(core) } }
    }
}

// MARK: - Costanza

struct StretchConsistencyCard: View {
    @Binding var info: Bool
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let k = core.get("training.stretch.consistency", ["date": core.today])
        let weeks = k["weeks"].array.map { $0["days"].int ?? 0 }
        TTCard(current: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Costanza").taFont(13, .medium).foregroundStyle(t.accent(.training))
                    Spacer()
                    Button { info = true } label: { CraftIcon(name: "info", size: 18).frame(width: 44, height: 28).contentShape(Rectangle()) }
                        .buttonStyle(TAPressStyle()).accessibilityLabel("Come si calcola")
                }
                Text("\(k["days_28"].int ?? 0) giorni su 28").taFont(28, .semibold).tracking(-1.1)
                HStack(spacing: 14) {
                    Text("Serie in corso: \(k["streak"].int ?? 0)").taFont(15).foregroundStyle(t.sub)
                    Text("Più lunga: \(k["longest"].int ?? 0)").taFont(15).foregroundStyle(t.sub)
                }.padding(.top, 2)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(weeks.enumerated()), id: \.offset) { _, d in
                        RoundedRectangle(cornerRadius: 3).fill(d == 0 ? t.edge : t.accent(.training)).frame(maxWidth: .infinity)
                            .frame(height: CGFloat(6 + d * 5))
                    }
                }.frame(height: 42, alignment: .bottom).padding(.top, 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Giorni di stretching nelle ultime 8 settimane: \(weeks.map(String.init).joined(separator: ", "))")
                HStack { Text("8 settimane fa"); Spacer(); Text("questa") }.taFont(13).foregroundStyle(t.sub).padding(.top, 2)
            }
        }
        .alert("Come si calcola", isPresented: $info) { Button("OK") {} } message: {
            Text("Conta i giorni in cui hai finito almeno uno stretching, negli ultimi 28 giorni. La serie conta i giorni di fila. Non c'è un obiettivo: serve solo a vedere come va. Le barre sono i giorni per settimana.")
        }
    }
}

// MARK: - Anteprima

struct StretchStepper: View {
    @Binding var value: Int
    var step = 5
    var range = 10...300
    let label: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 0) {
            Button { value = max(range.lowerBound, value - step) } label: { Text("−").taFont(22, .medium).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(TAPressStyle()).accessibilityLabel("Meno tempo per \(L10n.s(label))")
            Text("\(value) s").taFont(15, .medium).frame(minWidth: 44)
            Button { value = min(range.upperBound, value + step) } label: { CraftIcon(name: "plus", size: 16).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(TAPressStyle()).accessibilityLabel("Più tempo per \(L10n.s(label))")
        }.foregroundStyle(t.ink)
    }
}

struct StretchPreviewSheet: View {
    @State var draft: StretchDraft
    let edit: (StretchDraft) -> Void
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var original: [Int] = []
    @State private var error: String?

    private var changed: Bool { original != draft.items.map(\.seconds) }

    var body: some View {
        TASheetPage(title: draft.name, doneTitle: "Chiudi", onDone: close) {
            if !draft.summary.isEmpty { Text(L10n.s(draft.summary)).taFont(15).padding(.top, 12).frame(maxWidth: .infinity, alignment: .leading) }
            Text("\(draft.items.count) posizioni · \(stretchMinutes(draft.total))").taFont(13).padding(.top, 4)
            TACard(padding: EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 8)) {
                VStack(spacing: 0) {
                    ForEach(Array(draft.items.indices), id: \.self) { i in
                        let it = draft.items[i]
                        VStack(spacing: 0) {
                            if i > 0 { Divider() }
                            HStack(spacing: 10) {
                                StretchFigureView(name: it.name, zone: it.zone, size: 44)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(L10n.s(it.name)).taFont(15, .medium).lineLimit(2)
                                    Text(L10n.s(it.perSide == 2 ? String(localized: "\(it.seconds) s per lato") : "\(it.seconds) s")).taFont(13).opacity(0.7)
                                }
                                Spacer(minLength: 0)
                                StretchStepper(value: $draft.items[i].seconds, label: L10n.s(it.name))
                            }.padding(.vertical, 6).frame(minHeight: 56)
                        }
                    }
                }
            }
            TAPrimary(title: "Avvia") { start() }.padding(.top, 14)
            if let error { TAInlineError(title: "Non salvato", message: error) { self.error = nil }.padding(.top, 8) }
            if draft.ready {
                TASecondary(title: "Copia fra le mie routine") { saveCopy() }.padding(.top, 8)
            } else if draft.customId != nil {
                if changed { TASecondary(title: "Salva le durate") { saveChanges() }.padding(.top, 8) }
                TASecondary(title: "Modifica la routine") { close(); edit(draft) }.padding(.top, 8)
            }
        }
        .onAppear { original = draft.items.map(\.seconds) }
        .presentationDetents([.large])
    }

    private func start() {
        guard !draft.items.isEmpty else { return }
        core.taSet("stretch", ["name": draft.name, "items": draft.items.map(\.dict), "start": Date().timeIntervalSince1970, "paused_total": 0])
        core.refresh(); close()
    }
    private func saveCopy() {
        if core.perform("training.stretch.save", ["name": draft.name, "items": draft.items.map(\.dict)]) != nil { close() } else { error = "Non sono riuscito a salvare la routine." }
    }
    private func saveChanges() {
        guard let id = draft.customId else { return }
        if core.perform("training.stretch.update", ["id": id, "name": draft.name, "items": draft.items.map(\.dict)]) != nil { original = draft.items.map(\.seconds) }
        else { error = "Non sono riuscito a salvare le durate." }
    }
}

// MARK: - Costruttore

struct StretchBuilderSheet: View {
    @State var draft: StretchDraft
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @State private var picking = false
    @State private var error: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let nameOK = !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
        TASheetPage(title: draft.customId == nil ? L10n.s("Nuova routine") : L10n.s("Modifica routine"), doneTitle: "Salva", onDone: { save() }) {
            TAInput(title: "Nome", text: $draft.name, prompt: "Per esempio Mattina").padding(.top, 12)
            if draft.items.isEmpty {
                TANote(text: "Aggiungi le posizioni dal catalogo: ognuna ha la sua durata, che poi puoi cambiare.").padding(.top, 10)
            } else {
                TACard(padding: EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 4)) {
                    VStack(spacing: 0) {
                        ForEach(Array(draft.items.indices), id: \.self) { i in
                            let it = draft.items[i]
                            VStack(spacing: 0) {
                                if i > 0 { Divider() }
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(L10n.s(it.name)).taFont(15, .medium).lineLimit(2)
                                        Text(L10n.s(it.perSide == 2 ? String(localized: "\(it.seconds) s per lato") : "\(it.seconds) s")).taFont(13).foregroundStyle(t.sub)
                                    }
                                    Spacer(minLength: 0)
                                    StretchStepper(value: $draft.items[i].seconds, label: L10n.s(it.name))
                                    Menu {
                                        Button("Sposta su") { move(i, -1) }.disabled(i == 0)
                                        Button("Sposta giù") { move(i, 1) }.disabled(i == draft.items.count - 1)
                                        Button(L10n.s(it.perSide == 2 ? L10n.s("Un solo lato") : L10n.s("Due lati"))) { draft.items[i].sides = it.perSide == 2 ? 1 : 2 }
                                        Button("Togli", role: .destructive) { draft.items.remove(at: i) }
                                    } label: { CraftIcon(name: "dots", size: 18).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                        .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Altre azioni per \(L10n.s(it.name))")
                                }.padding(.vertical, 4).frame(minHeight: 56)
                            }
                        }
                    }
                }
                Text("\(draft.items.count) posizioni · \(stretchMinutes(draft.total))").taFont(13).foregroundStyle(t.sub).padding(.top, 8).padding(.horizontal, 5)
            }
            TASecondary(title: "Aggiungi posizioni") { picking = true }.padding(.top, 12)
            if let error { TAInlineError(title: "Non salvato", message: error) { self.error = nil }.padding(.top, 8) }
            if !nameOK || draft.items.isEmpty {
                TANote(text: "Per salvare servono un nome e almeno una posizione.").padding(.top, 8)
            }
        }
        .sheet(isPresented: $picking) { StretchPickerSheet(chosen: Set(draft.items.map(\.key))) { added in draft.items += added; picking = false } cancel: { picking = false } }
        .presentationDetents([.large])
    }

    private func move(_ i: Int, _ d: Int) { draft.items.swapAt(i, i + d) }

    private func save() {
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !draft.items.isEmpty else { error = "Servono un nome e almeno una posizione."; return }
        let items = draft.items.map(\.dict)
        let r = draft.customId.map { core.taTry("training.stretch.update", ["id": $0, "name": name, "items": items]) }
            ?? core.taTry("training.stretch.save", ["name": name, "items": items])
        switch r { case .success: close(); case .failure(let e): error = e.message }
    }
}

struct StretchPickerSheet: View {
    let chosen: Set<String>
    let add: ([StretchItem]) -> Void
    let cancel: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var zone = ""
    @State private var picked: [StretchItem] = []
    private static let zones = ["collo", "spalle", "braccia", "petto", "schiena", "fianchi", "gambe", "polpacci", "piedi"]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = stretchCatalog(core)
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let list = all.filter { (zone.isEmpty || $0.zone == zone) && (q.isEmpty || L10n.s($0.name).lowercased().contains(q)) }
        TASheetPage(title: "Posizioni", doneTitle: picked.isEmpty ? L10n.s("Annulla") : String(localized: "Aggiungi \(picked.count)"), onDone: { picked.isEmpty ? cancel() : add(picked) }) {
            TAInput(title: "Cerca", text: $query, prompt: "Per esempio collo").padding(.top, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("Tutte", zone.isEmpty) { zone = "" }
                    ForEach(Self.zones, id: \.self) { z in chip(L10n.s(z.capitalized), zone == z) { zone = z } }
                }.padding(.vertical, 10)
            }
            TACard(padding: EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12), top: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.key) { i, it in
                        let on = picked.contains { $0.key == it.key }
                        VStack(spacing: 0) {
                            if i > 0 { Divider() }
                            Button {
                                if on { picked.removeAll { $0.key == it.key } } else { picked.append(it) }
                            } label: {
                                HStack(spacing: 10) {
                                    StretchFigureView(name: it.name, zone: it.zone, size: 40)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(L10n.s(it.name)).taFont(15, .medium).foregroundStyle(t.ink)
                                        Text("\(L10n.s(it.zone.capitalized)) · \(it.sides == 2 ? "\(it.seconds) s per lato" : "\(it.seconds) s")").taFont(13).foregroundStyle(t.sub)
                                    }
                                    Spacer(minLength: 0)
                                    CraftIcon(name: on ? "check" : "plus", size: 18).foregroundStyle(on ? t.accent(.training) : t.sub)
                                }.padding(.vertical, 6).frame(minHeight: 56).contentShape(Rectangle())
                            }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    if list.isEmpty { Text("Nessuna posizione trovata.").taFont(15).padding(.vertical, 16) }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func chip(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return Button(action: action) {
            Text(L10n.s(title)).taFont(15, .medium).foregroundStyle(on ? t.onAction : t.ink).padding(.horizontal, 14).frame(minHeight: 44)
                .background(on ? t.action : t.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(t.edge, lineWidth: on ? 0 : 1))
        }.buttonStyle(TAPressStyle()).accessibilityAddTraits(on ? .isSelected : [])
    }
}
