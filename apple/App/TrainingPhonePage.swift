#if os(iOS)
import SwiftUI
import Charts
import Combine
import UIKit

/// Allenamento sul telefono: gli stessi pezzi del Mac su una colonna. L'unico pulsante pieno sta in basso,
/// sopra la barra delle sezioni, dove arriva il pollice. Le schermate che si aprono da qui sono quelle di prima.
struct TrainingPhonePage: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.craftSwipe) private var swipe
    @Environment(\.dynamicTypeSize) private var type
    /// Il giorno della scheda che si sta guardando; nessuno: la prossima.
    @State private var picked: Int?
    @State private var cardio = false
    @State private var gym = false
    @State private var typing = false

    var body: some View {
        let _ = CraftPerf.body("allenamento")
        let t = CraftTheme(dark: scheme == .dark)
        let active = core.get("training.workout.active")
        let next = core.get("training.next")
        let program = next.isNull ? J(nil) : core.get("training.programs.get", ["id": next["program_id"].int ?? 0])
        let dayIDs = program["days"].array.filter { $0["kind"].str != "rest" }.compactMap { $0["id"].int }
        let shown = picked.flatMap { dayIDs.contains($0) ? $0 : nil } ?? next["day"]["id"].int
        let dayShown = active.isNull ? shown : active["program_day_id"].int ?? shown
        let preview = dayShown.flatMap { try? core.read("training.workout.preview", ["program_day_id": $0]) } ?? J(nil)
        let ready = core.openError == nil
        let widgets = !ready ? [] : [PhoneWidget("seduta", "Prossima seduta")] + (program.isNull ? [] : [PhoneWidget("scheda", "La scheda")])
            + [PhoneWidget("cardio", "Cardio"), PhoneWidget("progressi", "Progressi"), PhoneWidget("costanza", "Costanza")]
        PhoneBoardPage(area: .training, place: .training, widgets: widgets) { _ in
            PhoneHeader(title: "Allenamento", area: .training, command: ("plus", "Scorciatoie", { router.show("scorciatoie") }))
        } lead: {
            if let e = core.openError { TodayErrorCard(message: e.message) { core.refresh() } }
        } content: { id in
            switch id {
            case "seduta":
                if !active.isNull { running(active, preview, t) }
                else if next.isNull { noProgram(t) }
                else { today(next, preview, shown ?? 0, t) }
            case "scheda": programCard(program, next, shown ?? 0, periodized: preview["periodized"].bool, t)
            case "cardio": cardioCard(t)
            case "costanza": card("tick") { TileTitle("Costanza"); ConstancyView(area: .training, form: .month) }
            default: TrainingPhoneProgress(preview: preview)
            }
        } tail: { if ready { places(t) } }
        // Con la tastiera aperta il pulsante si toglie: non deve coprire quello che si sta scrivendo.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typing, core.openError == nil, !active.isNull || (!next.isNull && !preview["exercises"].array.isEmpty) {
                primary(active: active, name: preview["name"].str, t)
            }
        }
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .sheet(isPresented: $cardio) { CardioForm().environmentObject(core) }
        .sheet(isPresented: $gym) { TAGymSheet { gym = false }.environmentObject(core).environmentObject(router) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
        .onAppear(perform: take)
        // La pagina può essere già pronta fuori dallo schermo: la richiesta si riprende anche a passaggio finito.
        .onReceive(swipe?.$moving.eraseToAnyPublisher() ?? Empty<Bool, Never>().eraseToAnyPublisher()) { if !$0 { take() } }
    }

    /// «Registra un'attività» chiesta da un'altra pagina.
    private func take() { if router.take({ $0 == .activity }) != nil { cardio = true } }

    private func card<C: View>(_ icon: String = "train", @ViewBuilder _ c: () -> C) -> some View { PhoneTile(icon: icon, area: .training, content: c) }
    private func note(_ s: String, _ t: CraftTheme) -> some View {
        Text(s).todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
    }
    private func link(_ title: String, _ t: CraftTheme, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(L10n.s(title)).todayFont(15, .semibold).foregroundStyle(t.accent(.training)).multilineTextAlignment(.leading)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle())
    }

    // MARK: - La seduta

    private func primary(active: J, name: String, _ t: CraftTheme) -> some View {
        let running = !active.isNull
        let title = running ? L10n.s("Riprendi") : L10n.s("Inizia seduta")
        let spoken = [title, L10n.s(running ? active["name"].str : name)].joined(separator: ", ")
        return Button {
            if running { router.open("seduta") }
            else {
                // «Prima della seduta» legge qui il giorno scelto; senza scelta mostra la prossima.
                TrainingRuntime.shared.chosenDay = picked
                picked = nil
                router.open("prima")
            }
        } label: {
            Text(title).todayFont(17, .semibold).foregroundStyle(t.onAction).multilineTextAlignment(.center).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 50).background(t.action, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(CraftPressStyle())
        .accessibilityLabel(spoken)
        .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: 620).frame(maxWidth: .infinity)
        .background(t.background)
    }

    private func table(_ preview: J) -> some View {
        TrainingSessionTable(lines: preview["exercises"].array.enumerated().map { i, e in
            TrainingLine(position: i, exercise: e, last: core.get("training.exercises.sessions", ["id": e["exercise_id"].int ?? 0]).array.last { !$0["imported"].bool } ?? J(nil))
        }, stacked: true)
    }

    private func heading(_ title: String, _ detail: String, _ t: CraftTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).todayFont(22, .semibold).tracking(-0.6).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if !detail.isEmpty { note(detail, t) }
        }
    }

    private func running(_ w: J, _ preview: J, _ t: CraftTheme) -> some View {
        let done = w["sets_done"].int ?? 0, total = w["sets_total"].int ?? 0
        return card {
            TileTitle("In corso")
            heading(L10n.s(w["name"].str), String(localized: "La seduta è in corso: \(done) serie fatte su \(total)"), t)
            if w["program_day_id"].int != nil, !preview["exercises"].array.isEmpty { table(preview) }
        }
    }

    private func today(_ next: J, _ preview: J, _ day: Int, _ t: CraftTheme) -> some View {
        let isNext = day == next["day"]["id"].int
        let week = core.get("training.history.week", ["date": core.today])
        let doneToday = strength().first { $0["started_at"].str.hasPrefix(core.today) }
        let minutes = preview["estimated_min"].int ?? 0
        var words: [String] = []
        if minutes > 0 { words.append(String(localized: "Circa \(minutes) minuti")) }
        if preview["deload"].bool { words.append(L10n.s("settimana di scarico")) }
        let planned = week["planned"].int ?? 0
        var warning: String?
        if !isNext { warning = L10n.s("Non è la prossima seduta: l’ordine della scheda non cambia.") }
        else if let doneToday { warning = String(localized: "Oggi hai già fatto \(L10n.s(doneToday["name"].str)). Questa è la prossima.") }
        else if planned > 0, (week["strength_sessions"].int ?? 0) >= planned { warning = L10n.s("Da lunedì hai già fatto tutte le sedute previste in una settimana.") }
        let rest = isNext && !next["rest_first"].isNull ? next["rest_first"] : J(nil)
        return card {
            TileTitle(isNext ? "Prossima seduta" : "Seduta scelta")
            HStack(spacing: 16) {
                if let first = preview["exercises"].array.first, !type.isAccessibilitySize { SessionFigure(exercise: first) }
                heading(L10n.s(preview["name"].str), words.joined(separator: " · "), t)
            }
            if let warning { note(warning, t) }
            if !rest.isNull {
                VStack(alignment: .leading, spacing: 0) {
                    note(String(localized: "Nella scheda prima c’è un riposo: \(L10n.s(rest["name"].str))."), t)
                    link("Segna il riposo fatto", t) { core.perform("training.rest.done", ["program_day_id": rest["id"].int ?? 0]) }
                }
            }
            if preview["exercises"].array.isEmpty { note(L10n.s("Questo giorno non ha ancora esercizi."), t) }
            else { table(preview) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { sessionLinks(isNext, t) }
                VStack(alignment: .leading, spacing: 0) { sessionLinks(isNext, t) }
            }
        }
    }

    @ViewBuilder private func sessionLinks(_ isNext: Bool, _ t: CraftTheme) -> some View {
        link("Seduta libera", t, startFree)
        if !isNext { link("Torna alla prossima", t) { picked = nil } }
    }

    private func startFree() {
        if core.perform("training.workout.start", ["name": L10n.s("Seduta libera")]) != nil { router.open("seduta") }
    }

    private func noProgram(_ t: CraftTheme) -> some View {
        // Una lettura fallita non deve sembrare «non hai una scheda».
        let programs = try? core.read("training.programs.list")
        let current = programs?.array.first { $0["active"].bool }
        let any = !(programs?.array.isEmpty ?? true)
        return card {
            TileTitle("Prossima seduta")
            if programs == nil {
                note(L10n.s("Non sono riuscito a leggere la scheda."), t)
                link("Riprova", t) { core.refresh() }
            } else {
                heading(current != nil ? L10n.s("La scheda è ancora vuota") : any ? L10n.s("Nessuna scheda attiva") : L10n.s("Non hai ancora una scheda"),
                        current != nil ? String(localized: "«\(L10n.s(current?["name"].str ?? ""))» non ha ancora giorni con esercizi.") : L10n.s("Con una scheda qui trovi ogni volta la seduta da fare."), t)
                // Senza seduta da iniziare, l'unica azione piena è la scheda.
                TodayButton(title: current != nil ? "Modifica scheda" : any ? "Scegli una scheda" : "Crea una scheda") {
                    if let current { edit(current["id"].int) }
                    else { router.open(any ? "anteprima" : "nuovo") }
                }
                link("Seduta libera", t, startFree)
                if !any {
                    link("Tutte le schede", t) { router.open("anteprima") }
                    link("Importa da un file", t) { router.open("importa") }
                }
            }
        }
    }

    // MARK: - La scheda

    private func edit(_ id: Int?) {
        LibBridge.shared.programId = id
        router.open("anteprima")
    }

    /// Le sedute di forza di questo mese e del precedente: bastano per dire quando si sono fatte quelle del giro.
    private func strength() -> [J] {
        // Tolto il numero del giorno si arriva all'ultimo del mese prima, qualunque sia la sua lunghezza.
        let date = CoreStore.dayFormatter.date(from: core.today) ?? Date()
        let before = Calendar.current.date(byAdding: .day, value: -(Int(core.today.suffix(2)) ?? 1), to: date) ?? date
        return [core.today, CoreStore.dayFormatter.string(from: before)].map { String($0.prefix(7)) }
            .flatMap { core.get("training.history.list", ["kind": "strength", "month": $0]).array }
    }

    private func when(_ day: String) -> String {
        if day == core.today { return L10n.s("oggi") }
        let f = CoreStore.dayFormatter
        guard let d = f.date(from: day), let now = f.date(from: core.today),
              (1..<7).contains(Calendar.current.dateComponents([.day], from: d, to: now).day ?? 7) else { return Fmt.date(day, .short) }
        return Fmt.italian("EEEE").string(from: d)
    }

    private func programCard(_ program: J, _ next: J, _ shown: Int, periodized: Bool, _ t: CraftTheme) -> some View {
        let done = Set(next["done_ids"].array.compactMap(\.int)), history = strength(), open = core.get("training.workout.active")["program_day_id"].int
        let days = program["days"].array.map { d in
            let id = d["id"].int ?? 0, made = done.contains(id)
            var date = id == open ? L10n.s("in corso") : id == next["day"]["id"].int ? L10n.s("prossima") : ""
            if made, let at = history.first(where: { $0["program_day_id"].int == id })?["started_at"].str { date = when(String(at.prefix(10))) }
            return TrainingDay(id: id, name: L10n.s(d["name"].str), when: date, done: made, rest: d["kind"].str == "rest", shown: id == shown && picked != nil)
        }
        let training = days.filter { !$0.rest }
        return card("list") {
            TileTitle(program["name"].str)
            // Una scheda fissa non ha un ciclo scelto da nessuno: si dice solo a che punto è il giro.
            TrainingWeekStrip(week: next["week"].int ?? 1, cycles: periodized ? next["cycles"].int ?? 1 : 1,
                              done: training.filter(\.done).count, total: training.count)
            TrainingDayList(days: days) { id in picked = id == next["day"]["id"].int ? nil : id }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { programLinks(program["id"].int, t) }
                VStack(alignment: .leading, spacing: 0) { programLinks(program["id"].int, t) }
            }
        }
    }

    @ViewBuilder private func programLinks(_ id: Int?, _ t: CraftTheme) -> some View {
        link("Modifica scheda", t) { edit(id) }
        link("Sedute e ordine", t) { router.open("sedute") }
    }

    // MARK: - Cardio

    private func cardioCard(_ t: CraftTheme) -> some View {
        let week = core.get("training.history.week", ["date": core.today])
        let list = core.get("cardio.list", ["from": week["from"].str, "to": week["to"].str]).array
        let miles = CardioText.miles(core)
        let recording = !core.taGet("run").isNull
        return card("pulse") {
            TileTitle("Cardio della settimana")
            if list.isEmpty { note(L10n.s("Niente di registrato questa settimana."), t) }
            else {
                VStack(spacing: 0) {
                    ForEach(Array(list.prefix(5).enumerated()), id: \.offset) { _, a in
                        Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
                        TrainingCardioRow(activity: a, miles: miles) {
                            LibBridge.shared.workoutId = a["id"].int
                            router.open("dettaglio")
                        }
                    }
                }
            }
            Button { cardio = true } label: {
                Label("Registra cardio", systemImage: "plus").todayFont(15, .semibold).multilineTextAlignment(.center).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44).background(t.ink.opacity(t.dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 13)).contentShape(Rectangle())
            }.buttonStyle(CraftPressStyle())
            link(recording ? "Corsa in registrazione" : "Corsa con GPS e piano", t) { router.open("corsa") }
            if list.count > 5 { link("Altre nello storico", t) { router.open("storico") } }
        }
    }

    // MARK: - Il resto

    /// Tutto ciò che si apriva dalla vecchia pagina e non sta già in un riquadro.
    private func places(_ t: CraftTheme) -> some View {
        let timer = !core.taGet("timer2").isNull, stretch = !core.taGet("stretch").isNull
        let rows: [(title: String, icon: String, value: String, open: () -> Void)] = [
            ("Storico", "calendar", "", { router.open("storico") }),
            ("Esercizi", "train", "", { router.show("cerca") }),
            ("Cruscotto", "target", "", { router.open("cruscotto") }),
            ("Muscoli", "body", "", { router.open("muscoli") }),
            ("Misure del corpo", "ruler", "", { router.open("misure") }),
            ("Timer", "timer", timer ? "In corso" : "", { router.open("timer") }),
            ("Stretching", "aspect", stretch ? "In corso" : "", { router.open("stretch") }),
            ("La mia palestra", "bench", "", { gym = true }),
        ]
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true) }
                Button(action: r.open) {
                    HStack(spacing: 12) {
                        CraftIcon(name: r.icon, size: 20).foregroundStyle(t.accent(.training)).frame(width: 24).accessibilityHidden(true)
                        Text(L10n.s(r.title)).todayFont(17).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                        if !r.value.isEmpty { Text(L10n.s(r.value)).todayFont(15).foregroundStyle(t.accent(.training)) }
                        CraftIcon(name: "chev", size: 14).foregroundStyle(t.sub).accessibilityHidden(true)
                    }.padding(.vertical, 8).frame(minHeight: 50).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle()).accessibilityElement(children: .combine)
            }
        }.padding(.horizontal, 16).background(t.surface, in: RoundedRectangle(cornerRadius: 22))
    }
}

/// Il grafico di un esercizio: quello che si fa oggi, o l'ultimo fatto; si cambia da un elenco con la ricerca.
private struct TrainingPhoneProgress: View {
    let preview: J
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var chosen: Int?
    @State private var picking = false
    @State private var query = ""

    private func used() -> [J] {
        core.get("training.exercises.list").array.filter { !$0["last_used"].str.isEmpty }.sorted { $0["last_used"].str > $1["last_used"].str }
    }
    private var exercise: Int? {
        if let chosen { return chosen }
        let today = preview["exercises"].array.compactMap { $0["exercise_id"].int }
        return today.first { !core.get("training.exercises.sessions", ["id": $0]).array.isEmpty } ?? used().first?["id"].int
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        PhoneTile(icon: "record", area: .training) {
            if let id = exercise {
                TileTitle(String(localized: "Progressi: \(L10n.s(core.get("training.exercises.get", ["id": id])["name"].str))"))
                chart(id, t)
                Button { query = ""; picking = true } label: {
                    Text("Cambia esercizio").todayFont(15, .semibold).foregroundStyle(t.accent(.training)).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle())
            } else {
                TileTitle("Progressi")
                Text("Il grafico compare dopo la prima seduta.").todayFont(15).foregroundStyle(t.sub)
            }
        }
        .sheet(isPresented: $picking) { picker }
    }

    @ViewBuilder private func chart(_ id: Int, _ t: CraftTheme) -> some View {
        let sessions = core.get("training.exercises.sessions", ["id": id]).array
        // A corpo libero non c'è un carico: si guardano le ripetizioni.
        let loaded = sessions.contains { ($0["load_kg"].double ?? 0) > 0 }
        let points: [(date: Date, value: Double)] = sessions.compactMap { s in
            guard let d = CoreStore.dayFormatter.date(from: String(s["date"].str.prefix(10))), let v = s[loaded ? "load_kg" : "reps"].double else { return nil }
            return (d, v)
        }
        let value: (Double) -> String = { loaded ? Fmt.kg($0) : String(localized: "\(Int($0)) rip.") }
        if points.count > 1 {
            Chart(Array(points.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Data", p.date), y: .value("Valore", p.value)).foregroundStyle(t.accent(.training)).accessibilityHidden(true)
                PointMark(x: .value("Data", p.date), y: .value("Valore", p.value)).foregroundStyle(t.accent(.training))
                    .accessibilityLabel(Fmt.italian("d MMMM").string(from: p.date)).accessibilityValue(value(p.value))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartReading(points.map { ChartValue(date: $0.date, value: $0.value, text: "\(Fmt.italian("EEE d MMM").string(from: $0.date)) · \(value($0.value))") })
            .drawnOnce()
            .frame(height: 180)
            .accessibilityLabel(loaded ? L10n.s("Carico") : L10n.s("Ripetizioni"))
        } else if points.count == 1, let only = sessions.first(where: { $0["imported"].bool && $0["load_kg"].double != nil }), !sessions.contains(where: { !$0["imported"].bool }) {
            Text("Totale importato, il \(Fmt.date(only["date"].str)): \(value(points[0].value)). Il grafico compare dal secondo giorno.")
                .todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        } else if let only = sessions.first(where: { !$0["imported"].bool }) {
            Text("Una seduta, il \(Fmt.date(only["date"].str)): \(value(only[loaded ? "load_kg" : "reps"].double ?? 0)). Il grafico compare dalla seconda.")
                .todayFont(15).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Nessuna seduta con questo esercizio.").todayFont(15).foregroundStyle(t.sub)
        }
    }

    private var picker: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = used().filter { q.isEmpty || L10n.s($0["name"].str).localizedCaseInsensitiveContains(q) }
        return NavigationStack {
            List {
                if list.isEmpty { Text("Nessun esercizio fatto con questo nome.").foregroundStyle(.secondary) }
                ForEach(list, id: \.id) { e in
                    Button { chosen = e["id"].int; picking = false } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.s(e["name"].str)).foregroundStyle(.primary)
                            Text(Fmt.date(e["last_used"].str, .short)).font(.footnote).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Cerca un esercizio"))
            .navigationTitle("Cambia esercizio").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { picking = false } } }
        }
    }
}
#endif
