#if os(macOS) || !WC_STORE
import SwiftUI

// I widget di Salute: l'essenziale nello spazio della cella; il resto è negli elenchi completi di MacHealthPage.swift.
// Valori e date come sono stati scritti: nessun anello, barra, soglia, colore di giudizio o consiglio.

/// Apre un elenco completo, se serve già su una voce.
typealias HealthOpenList = (HealthList, String?) -> Void

// MARK: - Ultime misure

/// La figura mostra solo dove è stata presa una misura; sotto, o accanto, quelle che sulla figura non hanno un posto.
struct HealthMeasuresTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type
    /// I tipi che `HealthBodyMap` sa collocare. Il peso no: sta in Nutrizione.
    private static let placed: Set<String> = ["sleep", "spo2", "temperature", "glucose", "heart_rate", "pressure"]

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = HealthSeries.all(core)
        let marks = all.filter { Self.placed.contains($0.id) }, rest = all.filter { !Self.placed.contains($0.id) }
        DeskTile(icon: "health", title: "Ultime misure", area: .health, action: all.isEmpty ? nil : (title: "Tutte", spoken: "Tutte le misure", run: { list(.measures, nil) })) {
            if all.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    figure([], width: cell.inside, height: cell.inner - 82)
                    Text("Qui trovi le misure che registri, ognuna con la sua data.").deskType(.body).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    Button("Registra una misura") { ask(.measure("", 0, night: nil)) }.buttonStyle(.deskLink)
                    #if os(iOS)
                    if HealthKitBridge.available { Button("Leggi le misure da Apple Salute") { MacNavigator.shared.router?.open("s6", area: .health) }.buttonStyle(.deskLink) }
                    #endif
                }
            } else if DeskTouch.least > 0, type.isAccessibilitySize {
                // Con i caratteri molto grandi i valori attorno alla figura non ci stanno: un elenco solo.
                VStack(spacing: 0) {
                    ForEach(Array(all.prefix(6).enumerated()), id: \.element.id) { i, s in
                        if i > 0 { DeskLine() }
                        button(s) { DeskPair { Text(L10n.s(s.kind.label)).deskType(.body, .medium) } second: { Text(verbatim: s.rows[0].full).deskType(.body).monospacedDigit() } }
                    }
                }
            } else if cell.inside > 560, !rest.isEmpty {
                let shown = Array(rest.prefix(max(1, cell.rows(52))))
                HStack(spacing: 30) {
                    figure(marks, width: 360, height: cell.inner)
                    VStack(spacing: 0) { ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in if i > 0 { DeskLine() }; wide(s, t) } }
                }.frame(maxHeight: .infinity)
            } else {
                // Due per riga, al massimo tre righe: la figura prende il resto.
                let lines = min((rest.count + 1) / 2, cell.inner > 330 ? 3 : 2), shown = Array(rest.prefix(lines * 2))
                VStack(spacing: 0) {
                    figure(marks, width: cell.inside, height: cell.inner - CGFloat(lines) * max(36, DeskTouch.least) - (lines > 0 ? 6 : 0))
                    if lines > 0 {
                        HStack(alignment: .top, spacing: 22) {
                            // Una misura sola prende tutta la riga: il nome non si taglia.
                            ForEach(0..<min(2, shown.count), id: \.self) { c in
                                VStack(spacing: 0) {
                                    ForEach(Array(stride(from: c, to: shown.count, by: 2)), id: \.self) { i in if i > 1 { DeskLine() }; short(shown[i], t) }
                                }.frame(maxWidth: .infinity, alignment: .top)
                            }
                        }.padding(.top, 6)
                    }
                }
            }
        }
    }

    /// La figura con i richiami. Se è più alta del posto che ha, sfuma sotto: le misure stanno tutte più su.
    private func figure(_ marks: [HealthSeries], width: CGFloat, height: CGFloat) -> some View {
        // Ai lati servono circa 108 punti per i valori; la sagoma è larga meno di metà della sua altezza.
        let full = max(height, min(height / 0.7, (width - 216) / 0.45)), fades = full > height + 8
        return HealthBodyMap(marks: marks.map { .init(id: $0.id, label: L10n.s($0.id == "heart_rate" ? "Frequenza" : $0.kind.label), value: $0.rows[0].full) }, callouts: !marks.isEmpty) { list(.measures, $0) }
            .frame(width: width, height: full).frame(width: width, height: height, alignment: .top)
            .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: fades ? 0.86 : 1), .init(color: fades ? .clear : .black, location: 1)], startPoint: .top, endPoint: .bottom) }
            .contentShape(Rectangle()).accessibilityHidden(!marks.isEmpty)
            // `HealthBodyMap` nasconde i richiami a VoiceOver: qui ogni misura ha il suo pulsante, che non si vede e non prende i clic.
            .background {
                VStack(spacing: 0) {
                    ForEach(marks) { s in Button { list(.measures, s.id) } label: { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).focusable(false).accessibilityLabel(Text(verbatim: s.spoken(core.today))).accessibilityHint("Mostra i valori registrati") }
                }.allowsHitTesting(false)
            }
    }
    private func short(_ s: HealthSeries, _ t: CraftTheme) -> some View {
        button(s) {
            HStack(spacing: 8) {
                Text(L10n.s(s.kind.label)).deskType(.body, .medium).lineLimit(2).lineSpacing(-1).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(verbatim: s.rows[0].full).deskType(.body).monospacedDigit().fixedSize()
            }.deskHeight(max(35, DeskTouch.least))
        }
    }
    /// Con più posto: anche la data e gli ultimi dodici valori.
    private func wide(_ s: HealthSeries, _ t: CraftTheme) -> some View {
        button(s) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s(s.kind.label)).deskType(.body, .medium)
                    Text(verbatim: s.when(core.today)).deskType(.note).foregroundStyle(t.sub)
                }.lineLimit(1)
                Spacer(minLength: 6)
                if s.rows.count > 1 { HealthSpark(points: s.points(12), tint: t.accent(.health)).frame(width: 84, height: 24) }
                Text(verbatim: s.rows[0].full).deskType(.body, .semibold).monospacedDigit().fixedSize()
            }.frame(height: 51)
        }
    }
    private func button<L: View>(_ s: HealthSeries, @ViewBuilder _ label: () -> L) -> some View {
        Button { list(.measures, s.id) } label: { label().contentShape(Rectangle()) }.buttonStyle(CraftPressStyle(scale: 1)).help(s.when(core.today))
            .accessibilityLabel(Text(verbatim: s.spoken(core.today))).accessibilityHint("Mostra i valori registrati")
    }
}

// MARK: - In agenda

struct HealthAgendaTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let add: () -> Void
    /// Una visita nuova nel giorno scelto.
    let on: (String) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var month = ""
    @State private var day: String?
    private static let row: CGFloat = 70

    var body: some View {
        // Il mese quando c'è posto per tutte e due le cose; più stretto resta l'elenco.
        // Sul telefono «Grande» mette il mese sopra l'elenco.
        if cell.inside > 600 && cell.inner >= HealthMonth.height(27) || DeskTouch.least > 0 && cell.span == .large { withMonth } else { plain }
    }
    private var withMonth: some View {
        let t = CraftTheme(dark: scheme == .dark), all = HealthAgendaItem.all(core), next = HealthAgendaItem.open(core)
        let phone = DeskTouch.least > 0, shape = phone ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 30))
        let row = phone ? DeskTouch.least : min(38, (cell.inner - 56 - (cell.inner > 290 ? 22 : 0)) / 6), fit = phone ? 3 : max(1, cell.rows(Self.row, less: 30 + (day == nil ? 0 : 34)))
        let shown = day.map { HealthMonthDays.on($0, all) } ?? HealthAgendaItem.brief(next, fit)
        return DeskTile(icon: "calendar", title: "In agenda", area: .health, action: ("Aggiungi", "Aggiungi una visita o una scadenza", add)) {
            shape {
                VStack(alignment: .leading, spacing: 4) {
                    HealthMonth(items: all, month: Binding(get: { month.isEmpty ? String(core.today.prefix(7)) : month }, set: { month = $0 }), day: $day, row: row)
                    if cell.inner > 290 { HealthMonthLegend() }
                }.frame(width: phone ? nil : min(330, cell.inside * 0.44))
                VStack(alignment: .leading, spacing: 0) {
                    if let day { HealthDayHead(day: day) { withAnimation(CraftMotion.animation(.content)) { self.day = nil } } }
                    if shown.isEmpty {
                        if let day { HealthDayEmpty { on(day) } }
                        else { DeskInvite(text: "Niente in programma. Le visite e le scadenze che aggiungi stanno qui, in ordine di data.", said: "Aggiungi una visita o una scadenza", run: add).padding(.bottom, 6) }
                    } else { column(shown.prefix(fit), roomy: false, t) }
                    if !shown.isEmpty { Spacer(minLength: 0) }
                    Button("Tutta l’agenda") { list(.agenda, day.flatMap { d in shown.count > fit ? HealthMonthDays.on(d, all).first?.id : nil }) }.buttonStyle(.deskLink)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: shown.isEmpty && !phone ? .leading : .topLeading)
            }
        }
    }
    private var plain: some View {
        let t = CraftTheme(dark: scheme == .dark), next = HealthAgendaItem.open(core)
        let bare = cell.rows(Self.row), wide = cell.inside > 560
        let fit = max(1, bare > 1 ? cell.rows(Self.row, less: 30) : bare), two = wide && next.count > fit
        let shown = HealthAgendaItem.brief(next, two ? fit * 2 : fit)
        // «Tutta l'agenda» c'è sempre: porta al mese.
        return DeskTile(icon: "calendar", title: "In agenda", area: .health, action: ("Aggiungi", "Aggiungi una visita o una scadenza", add)) {
            VStack(alignment: .leading, spacing: 0) {
                if next.isEmpty {
                    DeskInvite(text: "Niente in programma. Le visite e le scadenze che aggiungi stanno qui, in ordine di data.", said: "Aggiungi una visita o una scadenza", run: add).padding(.bottom, 6)
                } else {
                    HStack(alignment: .top, spacing: 30) {
                        column(shown.prefix(fit), roomy: wide && !two, t)
                        if two { column(shown.dropFirst(fit), roomy: false, t) }
                    }
                }
                if !next.isEmpty { Spacer(minLength: 0) }
                Button("Tutta l’agenda") { list(.agenda, nil) }.buttonStyle(.deskLink)
            }
        }
    }
    private func column(_ items: ArraySlice<HealthAgendaItem>, roomy: Bool, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) { ForEach(Array(items.enumerated()), id: \.element.id) { i, x in if i > 0 { DeskLine() }; line(x, roomy, t).deskHeight(Self.row - 1) } }.frame(maxWidth: .infinity, alignment: .top)
    }
    private func line(_ x: HealthAgendaItem, _ roomy: Bool, _ t: CraftTheme) -> some View {
        let what = under(x, roomy)
        #if os(iOS)
        // La riga intera apre la voce; il comando accanto c'è solo quando la data è passata.
        return DeskPair(spacing: 10, least: 0) {
            Button { list(.agenda, x.id) } label: {
                HStack(spacing: 14) {
                    date(x, t)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: x.title).deskType(.body, .semibold).deskName()
                        Text(verbatim: what).deskType(.note).foregroundStyle(t.sub).deskName()
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityHint("Apre la voce")
        } second: {
            if x.late { Button("Segna fatta") { done(x) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel(Text("Segna fatta, \(x.title)")) }
        }
        #else
        return HStack(spacing: 14) {
            date(x, t)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: x.title).deskType(.body, .semibold).lineLimit(1).help(x.title)
                Text(verbatim: what).deskType(.note).foregroundStyle(t.sub).lineLimit(2).help(what)
            }
            Spacer(minLength: 0)
            // Una data passata si chiude da qui; le altre scadenze anche, dove c'è posto. Sempre dall'elenco completo.
            let closes = x.late || (roomy && !x.visit)
            let links = roomy ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            links {
                if closes { Button("Segna fatta") { done(x) }.accessibilityLabel(Text("Segna fatta, \(x.title)")) }
                Button("Apri") { list(.agenda, x.id) }.accessibilityLabel(Text("Apri, \(x.title)"))
            }.buttonStyle(.deskLink).fixedSize()
        }.accessibilityElement(children: .contain)
        #endif
    }
    private func done(_ x: HealthAgendaItem) {
        if x.visit { core.perform("health.appointments.status", ["id": x.row, "status": "done"]) }
        else { core.perform("health.deadlines.done", ["id": x.row, "date": core.today]) }
    }
    /// Il giorno in grande e il mese sotto; con il solo mese, il mese e l'anno; senza data si dice.
    private func date(_ x: HealthAgendaItem, _ t: CraftTheme) -> some View {
        let tint = t.accent(.health), none = x.when.isEmpty
        let big = none ? "–" : x.month ? HealthFmt.month3(x.when) : HealthFmt.dayNumber(x.when)
        let small = none ? L10n.s("da fissare") : x.month ? HealthFmt.year(x.when) : [HealthFmt.month3(x.when), HealthDays.year(x.when, today: core.today)].filter { !$0.isEmpty }.joined(separator: " ")
        return VStack(spacing: -1) {
            Text(verbatim: big).deskType(.big, .semibold).tracking(-0.6)
            Text(verbatim: small).deskType(.note)
        }
        .monospacedDigit().lineLimit(1).dynamicTypeSize(...DynamicTypeSize.xLarge).foregroundStyle(tint).frame(width: 66, height: DeskTouch.least > 0 ? 58 : 52)
        .background(tint.opacity(t.dark ? 0.18 : 0.09), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: none ? L10n.s("Senza data") : x.month ? HealthFmt.monthYear(x.when) : HealthDays.short(x.when, today: core.today)))
    }
    private func under(_ x: HealthAgendaItem, _ roomy: Bool) -> String {
        var out: [String] = []
        if !x.late {
            let time = x.visit ? MacFmt.time(x.when) : ""
            if !time.isEmpty { out.append(String(localized: "Ore \(time)")) }
            if x.month { out.append(L10n.s("Entro il mese")) }
            if roomy, x.visit, let who = x.j["professional"].string, !who.isEmpty { out.append(String(localized: "Con \(who)")) }
        }
        out.append(x.detail(core))
        out = out.filter { !$0.isEmpty }
        return out.isEmpty ? L10n.kind(x.j["kind"].str) : out.joined(separator: " · ")
    }
}

// MARK: - Note

struct HealthNotesTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = core.get("health.journal.list").array
        let rest = all.count > cell.rows(36), h: CGFloat = rest && !cell.tall && DeskTouch.least == 0 ? 28 : 36
        let shown = Array(all.prefix(max(1, rest ? cell.rows(h, less: 26) : all.count)))
        DeskTile(icon: "pencil", title: "Note", area: .health, action: ("Scrivi", "Scrivi", { ask(.note(0)) })) {
            VStack(alignment: .leading, spacing: 0) {
                if all.isEmpty { DeskInvite(text: "Qui trovi ciò che annoti, anche dal campo in alto.", said: "Scrivi") { ask(.note(0)) } }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, n in if i > 0 { DeskLine() }; row(n, t).deskHeight(max(h - 1, DeskTouch.least)) }
                if !all.isEmpty { Spacer(minLength: 0) }
                if rest { Button("Tutte le note") { list(.notes, nil) }.buttonStyle(.deskLink) }
            }
        }
    }
    private func row(_ n: J, _ t: CraftTheme) -> some View {
        let text = n["text"].str.split(whereSeparator: \.isNewline).joined(separator: " "), day = HealthDays.short(n["at"].str, today: core.today)
        let state = n["sorted"].str == "open" ? L10n.s("Da riordinare") : ""
        return Button { list(.notes, nil) } label: {
            // Con i caratteri molto grandi, sul telefono, la data va sotto: accanto stringeva il testo.
            let under = DeskTouch.least > 0 && type.isAccessibilitySize
            (under ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 14))) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: text).deskType(.body).deskName().multilineTextAlignment(.leading)
                    if DeskTouch.least > 0, !state.isEmpty { Text(verbatim: state).deskType(.note).foregroundStyle(t.sub) }
                }
                if !under { Spacer(minLength: 0) }
                if DeskTouch.least == 0, !state.isEmpty { Text(verbatim: state).deskType(.note).foregroundStyle(t.sub).fixedSize() }
                Text(verbatim: day).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
            }.frame(maxWidth: under ? .infinity : nil, alignment: .leading).padding(.vertical, under ? 8 : 0).frame(maxHeight: DeskTouch.least > 0 ? nil : .infinity).contentShape(Rectangle())
        }
        .buttonStyle(CraftPressStyle(scale: 1)).help(String(text.prefix(300)))
        .accessibilityLabel(Text(verbatim: [String(text.prefix(200)), day, state].filter { !$0.isEmpty }.joined(separator: ", "))).accessibilityHint("Apre tutte le note")
    }
}

// MARK: - Documenti

struct HealthDocumentsTile: View {
    let cell: DeskCell
    let list: HealthOpenList
    let ask: (HealthSheet) -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), all = core.get("health.documents.list").array, big = cell.span == .wide, wide = big && cell.inside > 560
        DeskTile(icon: "doc", title: "Documenti", area: .health, action: all.isEmpty ? nil : (title: "Cerca", spoken: "Cerca un documento", run: { list(.search, nil) })) {
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 0) {
                    if all.isEmpty { Text("Ancora nessun documento.").deskType(.body) } else { count(all, latest: !big, t) }
                    // Grande: gli ultimi tre, a fianco o sotto se è stretto.
                    if big, !wide { rows(all.prefix(3), t).padding(.top, 8) }
                    if all.isEmpty { Color.clear.frame(height: 8) } else { Spacer(minLength: 6) }
                    // Chi è uscito a metà lo vede già da qui, senza aprire l'elenco.
#if os(macOS)
                    if DocsWaiting.count(.health, core) > 0 { DocsWaiting(area: .health) { ask(.bulk) } }
                    else if all.isEmpty { DeskInvite(text: "Trascina qui un PDF o una foto, oppure scegli un file", said: "Aggiungi un documento") { ask(.document(0, nil, visit: nil)) } }
                    else { Button { ask(.document(0, nil, visit: nil)) } label: {
                        Text("Trascina qui un PDF o una foto, oppure scegli un file").deskType(.note).foregroundStyle(t.sub).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityLabel("Aggiungi un documento") }
#else
                    Button("Aggiungi un PDF o una foto") { ask(.document(0, nil, visit: nil)) }.buttonStyle(.deskLink).accessibilityLabel("Aggiungi un documento")
#endif
                }.frame(maxWidth: wide && !all.isEmpty ? 220 : .infinity, alignment: .leading)
                if wide, !all.isEmpty { rows(all.prefix(3), t) }
            }
        }
    }
    /// Quanti sono e, dove non c'è posto per un elenco, qual è l'ultimo.
    private func count(_ all: [J], latest: Bool, _ t: CraftTheme) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button { list(.documents, nil) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(all.count)").deskType(.big, .semibold).tracking(-0.6).monospacedDigit()
                    if latest { Text("Ultimo: \(all[0]["title"].str), \(HealthDays.inText(all[0]["date"].str, today: core.today))").deskType(.note).foregroundStyle(t.sub).multilineTextAlignment(.leading).deskName() }
                }.contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle(scale: 1)).help(all[0]["title"].str)
                .accessibilityLabel(Text(verbatim: all.count == 1 ? L10n.s("1 documento") : String(localized: "\(all.count) documenti"))).accessibilityHint("Apre tutti i documenti")
            Spacer(minLength: 0)
            if latest { open(all[0]) }
        }
    }
    private func rows(_ some: ArraySlice<J>, _ t: CraftTheme) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(some.enumerated()), id: \.element.id) { i, d in
                if i > 0 { DeskLine() }
                HStack(spacing: 14) {
                    Text(verbatim: d["title"].str).deskType(.body).deskName().help(d["title"].str)
                    Spacer(minLength: 0)
                    Text(verbatim: HealthDays.short(d["date"].str, today: core.today)).deskType(.note).foregroundStyle(t.sub).monospacedDigit().fixedSize()
                    open(d)
                }.deskHeight(35).accessibilityElement(children: .contain)
            }
        }.frame(maxWidth: .infinity, alignment: .top)
    }
    @ViewBuilder private func open(_ d: J) -> some View {
        if let f = MacHealthFiles.url(d["file_path"].string) { Button("Apri") { macOpen(f) }.buttonStyle(.deskLink).fixedSize().accessibilityLabel(Text("Apri, \(d["title"].str)")) }
    }
}
#endif
