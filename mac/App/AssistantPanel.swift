#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

/// La colonna a destra della pagina. Va messa per ultima nello `ZStack(alignment: .trailing)` di `MacRootView`.
struct AssistantDock: View {
    @EnvironmentObject private var nav: MacNavigator
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var ai = Assistant.shared
    @Environment(\.colorScheme) private var scheme
    /// Lo spazio che la pagina tiene per sé accanto al pannello: due colonne comode. Con meno, il pannello le sta sopra e si apre solo a richiesta.
    static let beside: CGFloat = 640
    private var page: AssistantPage? { AssistantPage(rawValue: nav.view.area.craft.rawValue) }
    /// Dal generale al particolare: area, parte, singola voce. Solo ciò che si vede già nella testata.
    private var point: String? {
        guard page != nil, nav.view != nav.view.area.home else { return nil }
        var out = [L10n.s(nav.view.area.title), L10n.s(nav.view.title)]
        if nav.view == .trainExercises { out[1] = L10n.s(MacView.trainStrength.title); if let n = nav.exercise.map({ core.get("training.exercises.get", ["id": $0])["name"].str }), !n.isEmpty { out.append(L10n.s(n)) } }
        return out.joined(separator: ", ")
    }
    var body: some View {
        ZStack(alignment: .trailing) {
            Color.clear.allowsHitTesting(false)
            if ai.open(on: nav.view), let page {
                AssistantPanel(ai: ai, permissions: { nav.show(.moreHome) })
                    .frame(width: ai.width).frame(maxHeight: .infinity)
                    .background(CraftTheme(dark: scheme == .dark).background)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, bottomLeadingRadius: 26))
                    .overlay(alignment: .leading) { AssistantEdge(ai: ai) }
                    .shadow(color: .black.opacity(0.18), radius: 24, x: -6)
                    .transition(DeskMotion.panel)
                    .onChange(of: page, initial: true) { _, p in withAnimation(DeskMotion.page) { ai.go(p) } }
                    .onChange(of: point, initial: true) { _, p in ai.point = p }
                    .task { await ai.look() }
            }
        }
        .animation(DeskMotion.sheet, value: ai.open(on: nav.view))
    }
}

/// Il bordo che si trascina per allargare o stringere il pannello. La larghezza resta.
private struct AssistantEdge: View {
    @ObservedObject var ai: Assistant
    @Environment(\.colorScheme) private var scheme
    @State private var from: CGFloat?
    @State private var over = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Rectangle().fill(over || from != nil ? t.sub : t.rule).frame(width: over || from != nil ? 3 : 1).padding(.vertical, 26)
            .frame(width: 10, alignment: .leading).contentShape(Rectangle())
            .onHover { h in over = h; if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .onDisappear { if over { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in if from == nil { from = ai.width }; ai.setWidth((from ?? ai.width) - g.translation.width, keep: false) }
                .onEnded { _ in from = nil; ai.setWidth(ai.width, keep: true) })
            .accessibilityElement().accessibilityLabel("Larghezza del pannello").accessibilityValue(Text(verbatim: "\(Int(ai.width))"))
            .accessibilityAdjustableAction { d in ai.setWidth(ai.width + (d == .increment ? 40 : -40), keep: true) }
    }
}

struct AssistantPanel: View {
    @ObservedObject var ai: Assistant
    let permissions: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var listing = false
    @State private var dropping = false
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        let page = ai.page, talk = ai.current, allowed = page.allowed(ai.permits)
        VStack(spacing: 0) {
            header(page, talk)
            // Il pannello resta fermo: si dà il cambio ciò che contiene, senza spostarsi.
            ZStack(alignment: .top) {
                Group {
                    if listing { AssistantPast(ai: ai) { listing = false } }
                    else if !allowed { closed(page) }
                    else { AssistantThread(talk: talk, ai: ai) }
                }.id("\(page.rawValue)\(listing)\(talk.id)").transition(DeskMotion.turn)
            }.frame(maxHeight: .infinity).clipped()
            if allowed, !listing { AssistantComposer(talk: talk, ai: ai, connect: permissions) }
        }
        .foregroundStyle(t.ink)
        .onExitCommand { if listing { listing = false } else { ai.dismiss() } }
        .onChange(of: page) { _, _ in listing = false }
        // «Chiedi» con l'elenco delle conversazioni aperto: si torna al campo, dove c'è il testo.
        .onChange(of: ai.focus) { _, _ in listing = false }
        .dropDestination(for: URL.self) { urls, _ in guard allowed, !listing, AssistantFile.fits(page) else { return false }; talk.attach(urls); return true } isTargeted: { dropping = $0 && allowed && !listing && AssistantFile.fits(page) }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 22).strokeBorder(t.accent(page.area), style: StrokeStyle(lineWidth: 2, dash: [7, 5])).padding(8).allowsHitTesting(false).accessibilityHidden(true) } }
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.s(page.title))
        .alert("Conversazioni", isPresented: Binding(get: { ai.leftover != nil }, set: { if !$0 { ai.leftover = nil } })) { Button("Va bene") {} } message: { Text(ai.leftover ?? "") }
    }

    private func header(_ page: AssistantPage, _ talk: AssistantTalk) -> some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(t.accent(page.area)).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text(L10n.s(listing ? "Conversazioni" : page.title)).todayFont(18, .semibold).accessibilityAddTraits(.isHeader).id(page.title + "\(listing)").transition(DeskMotion.turn)
                }
                Text(L10n.s(listing ? "Restano solo su questo Mac" : page.sub)).todayFont(14).foregroundStyle(t.sub).id(page.sub + "\(listing)").transition(DeskMotion.turn)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if listing {
                icon("back", "Torna alla conversazione") { listing = false }
            } else {
                if ai.past.contains(where: { $0.page == page }) { icon("doc", "Conversazioni") { listing = true } }
                AssistantFresh(talk: talk) { icon("plus", "Nuova conversazione") { withAnimation(DeskMotion.page) { ai.fresh() } } }
            }
            icon("x", "Chiudi la tua IA") { ai.dismiss() }
        }.padding(.leading, 22).padding(.trailing, 14).padding(.top, 22).padding(.bottom, 12)
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { CraftIcon(name: name, size: 18) }.buttonStyle(.deskIcon).accessibilityLabel(L10n.s(label)).help(L10n.s(label))
    }

    /// Lettura spenta: si dice che cosa manca e si va dove si accende.
    private func closed(_ page: AssistantPage) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CraftIcon(name: "lock", size: 24).foregroundStyle(t.sub).accessibilityHidden(true)
            Text(page == .today ? L10n.s("La tua IA non può ancora leggere niente") : String(localized: "La tua IA non può leggere \(L10n.s(page.area.title))")).todayFont(17, .semibold).accessibilityAddTraits(.isHeader)
            Text("Scegli tu, area per area, che cosa può leggere e che cosa può scrivere.").todayFont(15).foregroundStyle(t.sub)
            Button("Apri i permessi", action: permissions).buttonStyle(.deskPrimary)
        }
        .fixedSize(horizontal: false, vertical: true).padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
/// «Nuova conversazione» c'è solo se quella aperta non è già vuota.
private struct AssistantFresh<Content: View>: View {
    @ObservedObject var talk: AssistantTalk
    @ViewBuilder let content: Content
    var body: some View { if !talk.empty { content } }
}

// MARK: - Messaggi

private struct AssistantThread: View {
    @ObservedObject var talk: AssistantTalk
    @ObservedObject var ai: Assistant
    @Environment(\.colorScheme) private var scheme
    @State private var top: UUID?
    @State private var follows = true
    @State private var height: CGFloat = 0
    @State private var before: CGFloat = 0
    @State private var editing: String?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if talk.empty, talk.queue.isEmpty { ideas }
                    let all = talk.chat.messages, last = all.last { $0.author == .person }?.id, answer = all.last { $0.author == .ai && $0.card == nil && $0.work == nil }?.id
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, m in
                        VStack(alignment: .leading, spacing: 14) {
                            if let day = day(all, i) { rule(day) }
                            row(m, last: m.id == last || m.id == answer) { if follows { proxy.scrollTo("fine", anchor: .bottom) } }
                        }.id(m.id)
                    }
                    if talk.running, talk.waiting == nil, all.last?.pair == nil, !talk.writing, talk.retrying || talk.tool == AssistantSetup.propose || all.last?.work?.steps.isEmpty != false { activity }
                    if let w = talk.trouble { AssistantTroubleView(talk: talk, why: w) }
                    ForEach(talk.queue) { q in waiting(q) }
                    Color.clear.frame(height: 1).id("fine").accessibilityHidden(true)
                }
                .scrollTargetLayout().padding(.horizontal, 22).padding(.vertical, 10)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("filo")) } action: { r in moved(r) }
            }
            .scrollPosition(id: $top, anchor: .top).coordinateSpace(name: "filo")
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: .bottom) {
                if !follows {
                    Button { follows = true; withAnimation(DeskMotion.pop) { proxy.scrollTo("fine", anchor: .bottom) } } label: {
                        CraftIcon(name: "down", size: 16).frame(width: 34, height: 34).background(t.surface, in: Circle()).overlay(Circle().strokeBorder(t.rule)).shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    }.buttonStyle(CraftPressStyle()).accessibilityLabel("Vai all’ultimo messaggio").help(L10n.s("Vai all’ultimo messaggio")).padding(.bottom, 8).transition(.opacity)
                }
            }.animation(DeskMotion.pop, value: follows)
            .onAppear {
                follows = talk.atEnd
                if let r = talk.reading, !talk.atEnd { proxy.scrollTo(r, anchor: .top) } else { proxy.scrollTo("fine", anchor: .bottom) }
            }
            .onDisappear { talk.atEnd = follows; talk.reading = follows ? nil : top }
            // Chi sta rileggendo più in alto non viene trascinato giù; chi scrive sì.
            .onChange(of: talk.chat.messages) { old, new in
                if new.last?.author == .person, new.last?.id != old.last?.id { follows = true }
                if follows { proxy.scrollTo("fine", anchor: .bottom) }
            }
            .onChange(of: talk.queue) { _, _ in follows = true; proxy.scrollTo("fine", anchor: .bottom) }
            .onChange(of: talk.trouble) { _, _ in if follows { proxy.scrollTo("fine", anchor: .bottom) } }
        }
    }
    /// Smette di seguire solo se è la persona a salire: quando cresce il testo, il suo inizio non si muove.
    private func moved(_ r: CGRect) {
        defer { before = r.minY }
        guard height > 0 else { return }
        if r.maxY - height < 60 { if !follows { follows = true } } else if r.minY > before + 1, follows { follows = false }
    }
    private func day(_ all: [AssistantMessage], _ i: Int) -> String? {
        guard let at = all[i].at else { return nil }
        if i > 0, let b = all[..<i].last(where: { $0.at != nil })?.at, Calendar.current.isDate(at, inSameDayAs: b) { return nil }
        return Calendar.current.isDateInToday(at) ? L10n.s("Oggi") : at.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(L10n.locale)).capitalizedFirst
    }
    private func rule(_ s: String) -> some View {
        HStack(spacing: 10) {
            Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
            Text(s).todayFont(13).foregroundStyle(t.sub).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Rectangle().fill(t.rule).frame(height: 1).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func row(_ m: AssistantMessage, last: Bool, grew: @escaping () -> Void) -> some View {
        if let c = m.card { AssistantCardView(talk: talk, id: m.id, card: c) }
        else if let p = m.pair { AssistantPairView(talk: talk, id: m.id, pair: p) }
        else if m.author == .line { rule(m.text) }
        else if m.author == .person { if last, editing != nil { edit(m) } else { bubble(m, last: last) } }
        else if let w = m.work { if !w.steps.isEmpty { AssistantWorkView(work: w, flow: talk.flow, busy: talk.running && m.id == talk.chat.messages.last(where: { $0.work != nil })?.id && !talk.writing && talk.waiting == nil && !w.over, grew: grew) } }
        else if !m.text.isEmpty || m.id == talk.flow.id { AssistantLive(talk: talk, flow: talk.flow, ai: ai, message: m, last: last, grew: grew) }
    }
    private func bubble(_ m: AssistantMessage, last: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(m.files ?? []) { f in AssistantFileLabel(file: f) }
                if !m.text.isEmpty { Text(m.text).todayFont(15).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).background(t.ink.opacity(t.dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 16))
            // «Tu» sta sul gruppo, mai sul testo: un testo selezionabile è una vista di AppKit, e con un'etichetta propria la vista e il nodo
            // di SwiftUI se la chiedono a vicenda all'infinito. Con VoiceOver l'app si chiudeva.
            .accessibilityElement(children: .contain).accessibilityLabel("Tu")
            if last, talk.canRedo, !m.text.isEmpty { AssistantTool(icon: "pencil", label: "Modifica il messaggio") { editing = m.text } }
        }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 48)
    }
    /// Si corregge nel suo posto: la risposta di prima sparisce quando si rimanda.
    private func edit(_ m: AssistantMessage) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextField("Messaggio alla tua IA", text: Binding(get: { editing ?? "" }, set: { editing = $0 }), axis: .vertical).textFieldStyle(.plain).todayFont(15).lineLimit(1...10).accessibilityLabel("Messaggio alla tua IA")
                .padding(.horizontal, 14).padding(.vertical, 10).background(t.surface, in: RoundedRectangle(cornerRadius: 16)).onSubmit(resend)
            HStack(spacing: 8) {
                Button("Annulla") { editing = nil }.buttonStyle(.desk)
                Button("Rimanda", action: resend).buttonStyle(.deskPrimary).disabled((editing ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(.leading, 24).onExitCommand { editing = nil }
    }
    private func resend() { if let e = editing { editing = nil; talk.resend(e) } }
    private func waiting(_ q: AssistantQueued) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(talk.running ? "In fila: parte dopo questa risposta" : "In fila: parte quando un’altra sezione ha finito").todayFont(13).foregroundStyle(t.sub)
                ForEach(q.files) { f in AssistantFileLabel(file: f) }
                if !q.text.isEmpty { Text(q.text).todayFont(15).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { talk.unqueue(q) } label: { CraftIcon(name: "x", size: 15) }.buttonStyle(.deskIcon).accessibilityLabel("Togli dalla fila").help(L10n.s("Togli dalla fila"))
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 8).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(t.rule, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .padding(.leading, 48).accessibilityElement(children: .contain)
    }

    /// Pagina vuota: le domande pronte dicono da sole che cosa si può chiedere.
    private var ideas: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Per cominciare").todayFont(15, .semibold).accessibilityAddTraits(.isHeader)
            ForEach(talk.chat.page.ideas, id: \.self) { s in
                Button { talk.send(L10n.s(s)) } label: {
                    Text(L10n.s(s)).todayFont(15, .medium).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(t.surface, in: RoundedRectangle(cornerRadius: 14)).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle())
            }
            Text("Ciò che legge per risponderti arriva al suo fornitore. Prima di scrivere ti mostra sempre che cosa cambia.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }
    private var activity: some View {
        HStack(spacing: 10) { ProgressView().controlSize(.small); Text(doing).todayFont(14).foregroundStyle(t.sub) }.accessibilityElement(children: .combine)
    }
    private var doing: String {
        if talk.retrying { return L10n.s("Connessione lenta, riprovo…") }
        guard let tool = talk.tool else { return L10n.s("Ci penso…") }
        if tool == AssistantSetup.propose || AssistantPage.op(tool) != .read { return L10n.s("Preparo le modifiche…") }
        guard let a = AssistantPage.area(of: tool), let area = CraftArea(rawValue: a) else { return L10n.s("Leggo le note…") }
        return String(localized: "Leggo \(L10n.s(area.title))…")
    }
}

/// Un comando piccolo sotto un messaggio.
struct AssistantTool: View {
    let icon: String, label: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: action) {
            Group { if CraftIcons.all.contains(icon) { CraftIcon(name: icon, size: 15) } else { Image(systemName: icon).font(.system(size: 13, weight: .medium)) } }
                .foregroundStyle(CraftTheme(dark: scheme == .dark).sub).frame(width: 26, height: 24).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle()).accessibilityLabel(L10n.s(label)).help(L10n.s(label))
    }
}

/// La risposta mentre scorre, poi quella salvata.
private struct AssistantLive: View {
    let talk: AssistantTalk
    @ObservedObject var flow: AssistantFlow
    let ai: Assistant, message: AssistantMessage, last: Bool
    let grew: () -> Void
    var body: some View {
        if flow.id == message.id, !flow.settled { AssistantStreaming(flow: flow, grew: grew) }
        else { AssistantAnswer(talk: talk, ai: ai, message: message, last: last).onAppear(perform: grew) }
    }
}

/// Una risposta: il testo, chi l'ha scritta, che cosa ha letto, e i comandi per copiarla o rifarla.
private struct AssistantAnswer: View {
    @ObservedObject var talk: AssistantTalk
    @ObservedObject var ai: Assistant
    let message: AssistantMessage
    let last: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var open = false
    @State private var copied = false
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), done = !(last && talk.running)
        VStack(alignment: .leading, spacing: 6) {
            AssistantRich(text: message.text)
            if done {
                HStack(spacing: 2) {
                    if let by = message.by { Text(verbatim: by.label).todayFont(13).foregroundStyle(t.sub).padding(.trailing, 6).accessibilityLabel(String(localized: "Risposta di \(by.label)")) }
                    AssistantTool(icon: copied ? "tick" : "doc.on.doc", label: copied ? "Copiata" : "Copia la risposta") {
                        MoreClipboard.copy(message.text); copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    if last, talk.canRedo {
                        AssistantTool(icon: "arrow.clockwise", label: "Rifai la risposta") { talk.redo() }
                        Menu { AssistantModelMenu(ai: ai, now: message.by) { talk.redo($0) } } label: { CraftIcon(name: "swap", size: 15, said: L10n.s("Rifai con un altro modello")).foregroundStyle(t.sub).frame(width: 26, height: 24) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Rifai con un altro modello").help(L10n.s("Rifai con un altro modello"))
                    }
                    Spacer(minLength: 0)
                    if let r = message.read, !r.isEmpty {
                        Button { withAnimation(DeskMotion.pop) { open.toggle() } } label: {
                            HStack(spacing: 4) { Text("Che cosa ha letto"); CraftIcon(name: "chev", size: 11).rotationEffect(.degrees(open ? 90 : 0)) }.todayFont(13).foregroundStyle(t.sub).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityValue(L10n.s(open ? "aperto" : "chiuso"))
                    }
                }
                if open, let r = message.read {
                    VStack(alignment: .leading, spacing: 3) { ForEach(AssistantRead.names(r), id: \.self) { Text($0).todayFont(13).foregroundStyle(t.sub) } }
                        .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }
}

/// Gli strumenti usati, con le parole dell'app.
@MainActor enum AssistantRead {
    private static let words: [String: String] = [
        "notes_list": "Le note", "today_day": "Il riepilogo del giorno", "nutrition_diary_day": "I pasti del giorno", "nutrition_week": "La settimana dei pasti", "nutrition_goals_get": "Gli obiettivi",
        "nutrition_foods_search": "Gli alimenti", "catalog_search": "Il catalogo degli alimenti", "pantry_list": "La dispensa", "training_next": "La prossima seduta", "training_dashboard_get": "Il riepilogo degli allenamenti",
        "training_history_list": "Lo storico degli allenamenti", "training_workout_get": "Una seduta", "training_exercises_list": "Gli esercizi", "training_exercises_history": "L’andamento di un esercizio",
        "training_programs_list": "Le schede", "training_programs_get": "Una scheda", "health_agenda": "L’agenda", "health_appointments_list": "Le visite", "health_deadlines_list": "Le scadenze",
        "health_measurements_list": "Le misure", "health_journal_list": "Le note di Salute", "health_documents_list": "L’elenco dei documenti", "mind_overview": "Il riepilogo del Diario",
        "mind_entries_list": "Gli scritti del Diario", "mind_checkin_list": "I check-in", "docs_list": "L’elenco dei documenti", "docs_get": "Un documento",
        "training_programs_generate": "Una bozza di scheda", "training_export_program": "Una scheda", "training_gyms_list": "Le palestre", "cardio_list": "Le attività", "nutrition_water_day": "L’acqua del giorno",
        "nutrition_recipes_list": "Le ricette", "nutrition_recipes_get": "Una ricetta", "nutrition_meals_list": "I pasti salvati", "nutrition_shopping_list": "La lista della spesa", "nutrition_plan_get": "Il piano",
        "chats_search": "Le altre conversazioni", "chats_read": "Un’altra conversazione", "brain_profile_get": "Il tuo profilo", "context_resolve": "Abitudini e note", "context_list": "Abitudini e note", "week_get": "La settimana", "plans_list": "I programmi", "plans_get": "Un programma",
        "nutrition_profile_get": "Il profilo", "nutrition_energy": "La stima del dispendio", "nutrition_steps_list": "I passi", "training_body_list": "Peso e misure", "nutrition_weight_goals_list": "Gli obiettivi di peso",
        "health_medicines_day": "I farmaci e gli integratori", "health_medicines_history": "I farmaci e gli integratori",
        "health_appointments_get": "Una visita", "sleep_list": "Le ore di sonno",
        "nutrition_totals_list": "I totali importati", "training_totals_list": "I totali importati", "health_medicines_list": "I farmaci e gli integratori", "health_about_list": "Le voci su di te", "health_composition_list": "La composizione corporea",
    ]
    /// «Leggo: la prossima seduta», poi «Letto: …». Le parole sono dell'app: niente nomi di strumenti.
    static func step(_ t: String, done: Bool) -> String {
        if AssistantPage.op(t) != .read { return L10n.s(done ? "Modifiche preparate" : "Preparo le modifiche…") }
        let s = words[t].map(L10n.s) ?? AssistantPage.area(of: t).flatMap(CraftArea.init(rawValue:)).map { L10n.s($0.title) } ?? L10n.s("I tuoi dati"), low = s.prefix(1).lowercased() + s.dropFirst()
        return done ? String(localized: "Letto: \(low)") : String(localized: "Leggo: \(low)")
    }
    static func names(_ tools: [String]) -> [String] {
        tools.reduce(into: [String]()) { out, t in
            let own = words[t].map(L10n.s) ?? t, area = AssistantPage.area(of: t).flatMap(CraftArea.init(rawValue:)).map { L10n.s($0.title) }
            let s = area.map { "\($0): \(own.prefix(1).lowercased())\(own.dropFirst())" } ?? own
            if !out.contains(s) { out.append(s) }
        }
    }
}

/// Un allegato, con il nome intero al passaggio.
private struct AssistantFileLabel: View {
    let file: AssistantFile
    var remove: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        HStack(spacing: 7) {
            CraftIcon(name: file.sort == .image ? "photo" : "doc", size: 15).accessibilityHidden(true)
            Text(verbatim: file.name).todayFont(14, .medium).lineLimit(1).truncationMode(.middle)
            Text(verbatim: Int64(file.bytes).formatted(.byteCount(style: .file).locale(L10n.locale))).todayFont(13).foregroundStyle(t.sub)
            if let remove { Button(action: remove) { CraftIcon(name: "x", size: 13) }.buttonStyle(.plain).accessibilityLabel(String(localized: "Togli \(file.name)")).help(L10n.s("Togli")) }
        }
        .padding(.horizontal, 10).frame(height: 30).background(t.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10)).help(file.name)
        .accessibilityElement(children: .contain).accessibilityLabel(String(localized: "Allegato \(file.name)"))
    }
}

/// Che cosa cambia, riga per riga, e le due scelte. Dopo la conferma resta come ricevuta, con «Annulla».
private struct AssistantCardView: View {
    @ObservedObject var talk: AssistantTalk
    let id: UUID
    let card: AssistantCard
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).todayFont(15, .semibold).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(card.rows) { r in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if let k = r.kind { CraftIcon(name: Self.icon(k), size: 15).foregroundStyle(t.sub).frame(width: 18).accessibilityHidden(true) }
                        else if card.rows.contains(where: { $0.kind != nil }) { Color.clear.frame(width: 18, height: 1).accessibilityHidden(true) }   // I giorni stanno sotto la loro scheda.
                        VStack(alignment: .leading, spacing: 2) {
                            // Aggiunta, cambio ed eliminazione si leggono, non solo si vedono.
                            if let k = r.kind { Text(place(r).map { "\(L10n.s(Self.word(k))) · \($0)" } ?? L10n.s(Self.word(k))).todayFont(13).foregroundStyle(t.sub) }
                            if let a = r.about { Text(a).todayFont(13).foregroundStyle(t.sub) }
                            Text(r.title).todayFont(15, .semibold).foregroundStyle(tint(r.area)).strikethrough(r.kind == .remove)
                            if let old = r.old { Text("Prima: \(old)").todayFont(14).foregroundStyle(t.sub) }
                            if !r.sub.isEmpty { 
                                // Una riga per esercizio, con aria fra l'una e l'altra.
                                let lines = (r.old == nil ? r.sub : String(localized: "Dopo: \(r.sub)")).components(separatedBy: "\n")
                                VStack(alignment: .leading, spacing: 5) { ForEach(Array(lines.enumerated()), id: \.offset) { Text($1).todayFont(14).foregroundStyle(r.old == nil ? t.sub : t.ink) } }.padding(.top, lines.count > 1 ? 2 : 0)
                            }
                        }.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)   // Mai `.combine`: unito, il testo selezionabile non si legge più.
                    }
                }
            }.opacity([.declined, .editing, .expired, .undone].contains(card.state) ? 0.75 : 1)
            if let e = card.error { note("alert", e) }
            actions
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.surface, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
        .animation(CraftMotion.animation(.content), value: card.state)
    }
    private static func icon(_ k: AssistantRow.Kind) -> String { k == .add ? "plus" : k == .change ? "pencil" : "trash" }
    private static func word(_ k: AssistantRow.Kind) -> String { k == .add ? "Aggiungi" : k == .change ? "Cambia" : "Elimina" }
    /// Quante voci si eliminano: si dice nel titolo, prima dell'elenco.
    private var gone: Int { card.rows.filter { $0.kind == .remove }.count }
    private func tint(_ area: String) -> Color { CraftArea(rawValue: area).map { $0 == .today ? t.ink : t.accent($0) } ?? t.ink }
    /// In quale area finisce la riga: si legge, oltre a vedersi dal colore.
    private func place(_ r: AssistantRow) -> String? { CraftArea(rawValue: r.area).flatMap { $0 == .today ? nil : L10n.s($0.title) } }
    private var title: String {
        switch card.state {
        case .waiting where gone > 0 && gone == card.rows.count, .writing where gone > 0 && gone == card.rows.count:
            return gone == 1 ? L10n.s("Elimino questa voce?") : String(localized: "Elimino queste \(gone) voci?")
        case .waiting, .writing: return L10n.s(card.rows.count == 1 ? "Confermi questa modifica?" : "Confermi queste modifiche?")
        case .done: return L10n.s("Fatto")
        case .declined: return L10n.s("Non scritto")
        case .editing: return L10n.s(card.allGone ? "Non eliminato: dimmi quali togliere e quali tenere" : "Non scritto: dimmi che cosa cambiare")
        case .expired: return L10n.s("Non scritto: la richiesta è scaduta. Chiedilo di nuovo.")
        case .failed: return L10n.s("Non è riuscito")
        case .undone: return L10n.s("Annullato")
        }
    }
    /// La pagina dove quella voce si vede e si corregge.
    private func open(_ r: AssistantRow) {
        if let p = card.program { nav.openProgram = String(p); return nav.show(.trainPrograms) }
        if let v = r.page.flatMap(MacView.init(rawValue:)) { return nav.show(v) }
        switch r.area { case "training": nav.show(.trainHome); case "nutrition": nav.show(.nutHome); case "health": nav.show(.healthOverview); case "mind": nav.show(.mindHome); default: nav.show(.todayDay) }
    }
    private func note(_ icon: String, _ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { CraftIcon(name: icon, size: 15).accessibilityHidden(true); Text(s).todayFont(14).fixedSize(horizontal: false, vertical: true) }.foregroundStyle(t.sub)
    }
    @ViewBuilder private var actions: some View {
        switch card.state {
        case .waiting:
            if card.bin == true { note("trash", L10n.s("Ciò che elimini va nel cestino e si può recuperare.")) }
            if !card.undoable { note("info", L10n.s("Dopo la conferma non si annulla da qui: si corregge dalla sua pagina.")) }
            if card.canActivate == true {
                Toggle(isOn: Binding(get: { card.activate == true }, set: { talk.activate(id, $0) })) {
                    VStack(alignment: .leading, spacing: 2) { Text("Rendila la scheda attiva").todayFont(14, .medium); Text("Quella di adesso resta fra le tue schede.").todayFont(13).foregroundStyle(t.sub) }
                }.toggleStyle(.checkbox)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Lascia stare") { talk.leave() }.buttonStyle(.deskLink).accessibilityHint("Non scrive niente")
                // Una voce sola da eliminare: sì o no, non c'è altro da cambiare.
                if !card.allGone || gone > 1 { Button(card.allGone ? "Scegli quali" : "Modifica") { talk.edit() }.buttonStyle(.desk).accessibilityHint("Non scrive niente e torna al messaggio") }
                Button("Conferma") { talk.confirm() }.buttonStyle(.deskPrimary).accessibilityHint("Scrive queste modifiche in WellCraft")
            }
        case .writing: HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Scrivo…").todayFont(14).foregroundStyle(t.sub) }
        case .done, .failed:
            if card.stale == true, let r = card.rows.first { HStack { Spacer(minLength: 0); Button("Apri") { open(r) }.buttonStyle(.desk).accessibilityLabel(String(localized: "Apri \(r.title)")) } }
            else if card.flip != nil || !card.undo.isEmpty || card.program != nil { HStack(spacing: 10) { Spacer(minLength: 0)
                if let p = card.program { Button("Apri la scheda") { nav.openProgram = String(p); nav.show(.trainPrograms) }.buttonStyle(.desk) }
                if card.flip != nil || !card.undo.isEmpty { Button("Annulla") { talk.undo(id) }.buttonStyle(.desk).disabled(talk.running).accessibilityLabel("Annulla queste modifiche") } } }
        case .undone:
            if card.stale == true, let r = card.rows.first { HStack { Spacer(minLength: 0); Button("Apri") { open(r) }.buttonStyle(.desk).accessibilityLabel(String(localized: "Apri \(r.title)")) } }
            else if card.flip != nil { HStack { Spacer(minLength: 0); Button("Ripristina") { talk.redo(id) }.buttonStyle(.desk).disabled(talk.running).accessibilityLabel("Ripristina queste modifiche") } }
        default: EmptyView()
        }
    }
}

/// Che cosa non va e come se ne esce. La nota veloce non dipende da qui e continua a funzionare.
struct AssistantTroubleView: View {
    @ObservedObject var talk: AssistantTalk
    let why: AssistantTrouble
    @Environment(\.colorScheme) private var scheme
    private var kind: AssistantKind { talk.chat.pick.kind }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), m = Self.words(why, talk.chat.pick)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { CraftIcon(name: "alert", size: 16).accessibilityHidden(true); Text(m.title).todayFont(15, .semibold) }
            Text(m.body).todayFont(14).foregroundStyle(t.sub).textSelection(.enabled)
            HStack(spacing: 10) {
                if why == .model, kind == .claude {
                    Menu { AssistantModelRows(kind: .claude, now: talk.chat.pick.model) { p in Assistant.shared.choose(p); talk.retry() } } label: {
                        HStack(spacing: 6) { Text("Scegli un altro modello"); CraftIcon(name: "down", size: 12) }
                    }.menuStyle(.button).buttonStyle(.desk).menuIndicator(.hidden).fixedSize()
                }
                Button("Riprova") { talk.retry() }.buttonStyle(.desk)
                if why == .missing { Link("Apri il sito ufficiale", destination: kind.site).buttonStyle(.deskLink) }
                if why == .loggedOut { Button("Copia il comando") { MoreClipboard.copy(kind.login) }.buttonStyle(.deskLink) }
            }
        }
        .fixedSize(horizontal: false, vertical: true).padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.surface, in: RoundedRectangle(cornerRadius: 18)).accessibilityElement(children: .contain)
        .onAppear { AccessibilityNotification.Announcement(m.title).post() }
    }

    static func words(_ w: AssistantTrouble, _ p: AssistantPick) -> (title: String, body: String) {
        let k = p.kind
        switch w {
        case .model where k == .claude: return (L10n.s("Questo modello non è disponibile con il tuo abbonamento: scegline un altro"), String(localized: "Avevi scelto \(p.name). Appena ne scegli un altro, riprovo con quello. Se il modello è appena uscito, può bastare aggiornare Claude Code."))
        case .model: return (String(localized: "\(p.label) non si può usare adesso"), L10n.s("Può dipendere dal tuo abbonamento o da un programma da aggiornare. Scegli un altro modello qui sotto, poi riprova: non lo cambio io al posto tuo."))
        case .interrupted: return (L10n.s("La risposta si è interrotta"), L10n.s("WellCraft si è chiusa prima della fine. Riprova, oppure scrivi un altro messaggio."))
        case .missing: return (String(localized: "Non trovo \(k.program)"), String(localized: "È il programma ufficiale che fa funzionare \(k.name) qui dentro. Installalo, poi riprova. Le note veloci funzionano comunque."))
        case .loggedOut: return (String(localized: "\(k.program) non è collegato al tuo account"), String(localized: "Apri il Terminale, scrivi «\(k.login)» e segui i passaggi. Poi riprova."))
        case .offline: return (L10n.s("Non c’è connessione"), L10n.s("La tua IA ha bisogno di internet. Le note veloci si salvano lo stesso: le riordini dopo."))
        case .limit: return (String(localized: "Hai raggiunto il limite di \(k.name)"), L10n.s("Dipende dal tuo abbonamento. Riprova più tardi, o scegli un altro modello qui sotto."))
        case .busy: return (String(localized: "\(k.name) è occupato"), L10n.s("Riprova fra qualche minuto."))
        case .foreign(let what): return (L10n.s("Mi sono fermata per sicurezza"), String(localized: "\(k.program) ha aperto uno strumento che non è di WellCraft (\(what)). Aggiornalo, poi riprova."))
        case .server: return (L10n.s("La tua IA non raggiunge WellCraft"), L10n.s("Chiudi e riapri WellCraft, poi riprova. Se non basta, scarica di nuovo l’app."))
        case .sessionLost: return (L10n.s("Questa conversazione non si riapre"), L10n.s("Comincia una conversazione nuova: quello che hai confermato resta."))
        case .stopped: return (L10n.s("Fermata"), "")
        case .other(let s): return (L10n.s("Non è riuscito"), s.isEmpty ? L10n.s("La tua IA si è chiusa senza rispondere. Riprova.") : String(localized: "\(k.program) risponde: «\(s)»"))
        }
    }
}

// MARK: - Chi risponde

/// I modelli da scegliere, divisi per programma. Il primo di ogni programma è quello che la persona usa già.
struct AssistantModelMenu: View {
    @ObservedObject var ai: Assistant
    let now: AssistantPick?
    let choose: (AssistantPick) -> Void
    var body: some View {
        ForEach(AssistantKind.allCases.filter(ai.ready.contains)) { k in AssistantModelRows(kind: k, now: now?.kind == k ? now?.model : nil, choose: choose) }
    }
}
/// I modelli di un programma. Di Claude prima i nomi che seguono l'ultima versione, poi le versioni precise.
private struct AssistantModelRows: View {
    let kind: AssistantKind
    let now: String?
    let choose: (AssistantPick) -> Void
    var body: some View {
        let all = AssistantModels.list(kind), exact = kind == .claude ? all.filter { !AssistantModels.isShort($0) } : []
        Section(kind == .claude ? L10n.s("Claude, sempre l’ultima versione") : kind.name) { rows(all.filter { !exact.contains($0) }) }
        if !exact.isEmpty { Section("Claude, versione precisa") { rows(exact) } }
        if kind == .claude, !AssistantModels.current { Text("Per Opus 5.6 e Sonnet 5.6 aggiorna Claude Code") }
    }
    private func rows(_ l: [AssistantModel]) -> some View {
        ForEach(l) { m in
            Toggle(isOn: Binding(get: { now == m.id }, set: { _ in choose(AssistantModels.pick(kind, m)) })) { Text(verbatim: m.name.isEmpty ? kind.name : m.name) }
        }
    }
}

/// Quanto ragiona: le voci di un menu, nella chat e nelle Impostazioni.
struct AssistantEffortRows: View {
    let model: AssistantModel
    let now: String?
    let choose: (String?) -> Void
    var body: some View {
        Toggle(isOn: Binding(get: { now == nil }, set: { _ in choose(nil) })) { Text(model.effort.map { String(localized: "Predefinito (\(AssistantModels.effortName($0).lowercased()))") } ?? L10n.s("Predefinito")) }
        ForEach(model.efforts, id: \.self) { e in Toggle(isOn: Binding(get: { now == e }, set: { _ in choose(e) })) { Text(verbatim: AssistantModels.effortName(e)) } }
        Divider()
        Text("Più impegno: più lento, e consuma di più il tuo abbonamento")
    }
}

/// La riga sotto il campo: chi risponde e quanto si impegna. Un clic apre un menu.
private struct AssistantChoice: View {
    @ObservedObject var talk: AssistantTalk
    @ObservedObject var ai: Assistant
    let connect: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        // Se non ci stanno, «Chiedi un parere» va a capo intero: si accorciano al massimo i nomi dei modelli.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { models(t); Spacer(minLength: 0); both(t) }
            VStack(alignment: .leading, spacing: 2) { HStack(spacing: 14) { models(t); Spacer(minLength: 0) }; both(t) }
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        if let gone = talk.instead {
            Text(String(localized: "\(gone) ora non è disponibile: risponde \(talk.chat.pick.label).")).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        if ai.asksBoth {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Parere di \(ai.advisers.map(\.label).joined(separator: ", ")). Partono \(Assistant.requests(ai.advisers.count)) richieste ai tuoi abbonamenti.")).todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                if talk.delicate {
                    Text(talk.whole ? "Questa volta chi dà un parere riceve anche la conversazione, con ciò che riguarda Salute e il Diario." : "Questa conversazione ha toccato Salute o il Diario: chi dà un parere riceve solo la domanda.").todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    Button(talk.whole ? "Solo la domanda" : "Passa anche questa conversazione") { talk.whole.toggle() }.buttonStyle(.deskLink)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private func models(_ t: CraftTheme) -> some View {
        let p = talk.chat.pick, m = AssistantModels.list(p.kind).first { $0.id == p.model }
            Menu {
                AssistantModelMenu(ai: ai, now: p) { ai.choose($0) }
                let others = AssistantKind.allCases.filter { !ai.ready.contains($0) }
                if !others.isEmpty { Divider(); ForEach(others) { k in Button(String(localized: "Collega \(k.name)…"), action: connect) } }
                Divider()
                Button("Usa per le nuove chat") { ai.preferHere(p) }.disabled(p == ai.preferred(talk.chat.page))
            } label: { label(p.label, t).onHover { if $0 { Task { await ai.reread() } } } }.accessibilityLabel("Chi risponde").accessibilityValue(Text(verbatim: p.label)).help(L10n.s("Scegli chi risponde"))
            if let m, !m.efforts.isEmpty {
                Menu { AssistantEffortRows(model: m, now: p.effort, choose: set) } label: { label(String(localized: "Impegno: \(p.effort.map(AssistantModels.effortName)?.lowercased() ?? L10n.s("predefinito"))"), t) }.accessibilityLabel("Impegno").help(L10n.s("Quanto ragiona prima di rispondere"))
            }
    }
    @ViewBuilder private func both(_ t: CraftTheme) -> some View {
            if ai.canBoth {
                Menu {
                    if ai.asksBoth { Button("Nessun parere") { ai.asksBoth = false }; Divider() }
                    AssistantAdviserRows(options: ai.options, on: ai.asksBoth ? ai.advisers : []) { ai.advise($0, $1) }
                    Divider()
                    Text("Fino a 3. Leggono e basta, ognuno per conto suo; poi risponde chi hai scelto")
                } label: { HStack(spacing: 4) { if ai.asksBoth { CraftIcon(name: "tick", size: 12) }; Text("Chiedi un parere anche a…").lineLimit(1).fixedSize(); CraftIcon(name: "down", size: 11) }.todayFont(13, ai.asksBoth ? .semibold : .regular).foregroundStyle(ai.asksBoth ? t.ink : t.sub).padding(.vertical, 4).contentShape(Rectangle()) }
                    // Senza un valore a parte: su un menu VoiceOver leggeva solo quello, e il nome spariva.
                    .accessibilityLabel(Text(verbatim: ([L10n.s("Chiedi un parere anche a…")] + (ai.asksBoth ? ai.advisers.map(\.label) : [])).joined(separator: " ")))
            }
    }
    private func set(_ e: String?) { var p = talk.chat.pick; p.effort = e; ai.choose(p) }
    private func label(_ s: String, _ t: CraftTheme) -> some View {
        HStack(spacing: 4) { Text(verbatim: s).lineLimit(1); CraftIcon(name: "down", size: 11) }.todayFont(13).foregroundStyle(t.sub).padding(.vertical, 4).contentShape(Rectangle())
    }
}

// MARK: - Scrivere e dettare

private struct AssistantComposer: View {
    @ObservedObject var talk: AssistantTalk
    @ObservedObject var ai: Assistant
    let connect: () -> Void
    @Environment(\.colorScheme) private var scheme
    @StateObject private var voice = Dictation()
    @State private var picking = false
    @FocusState private var typing: Bool
    private var empty: Bool { talk.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && talk.files.isEmpty }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 8) {
            if let p = ai.point {
                HStack(spacing: 6) { CraftIcon(name: "target", size: 13).accessibilityHidden(true); Text(verbatim: p).todayFont(13).lineLimit(1).truncationMode(.head) }
                    .foregroundStyle(t.sub).padding(.horizontal, 4).help(L10n.s("La tua IA sa che sei qui")).accessibilityElement(children: .ignore).accessibilityLabel(String(localized: "La tua IA sa che sei in: \(p)"))
            }
            VStack(alignment: .leading, spacing: 6) {
                if !talk.files.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(talk.files) { f in AssistantFileLabel(file: f) { talk.detach(f) } }
                        Text(ai.asksBoth && Set(ai.pair.map(\.kind)).count > 1 ? "Inviandolo, l’allegato arriva ad Anthropic e a OpenAI." : talk.chat.pick.kind == .claude ? "Inviandolo, l’allegato arriva ad Anthropic, che fornisce Claude." : "Inviandolo, l’allegato arriva a OpenAI, che fornisce ChatGPT.").todayFont(13).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
                    }.padding(.top, 6).padding(.trailing, 8)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(L10n.s("Scrivi alla tua IA"), text: $talk.draft, prompt: Text("Scrivi alla tua IA").foregroundColor(t.sub), axis: .vertical)
                        .textFieldStyle(.plain).todayFont(15).lineLimit(1...8).focused($typing).onSubmit(send)
                        .padding(.vertical, 9).accessibilityLabel("Messaggio alla tua IA")
                    if AssistantFile.fits(talk.chat.page) {
                        Button { picking = true } label: { Image(systemName: "paperclip").font(.system(size: 16, weight: .medium)).frame(width: 30, height: DictationButton.side).contentShape(Rectangle()) }
                            .buttonStyle(CraftPressStyle()).accessibilityLabel("Allega un file").help(L10n.s("Allega un PDF, una foto o un testo"))
                    }
                    DictationButton(voice: voice, text: $talk.draft, compact: true)
                    // Mentre risponde si può fermare; appena si scrive qualcosa, il pulsante la mette in fila.
                    if talk.running, empty {
                        Button { talk.stop() } label: { Text("Ferma").todayFont(15, .semibold).padding(.horizontal, 14).frame(minHeight: DictationButton.side).contentShape(Rectangle()) }
                            .buttonStyle(CraftPressStyle()).accessibilityLabel("Ferma la tua IA")
                    } else {
                        Button(action: send) {
                            CraftIcon(name: "send", size: 18).foregroundStyle(t.onAction).frame(width: DictationButton.side, height: DictationButton.side)
                                .background(t.action.opacity(empty ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 13)).contentShape(Rectangle())
                        }.buttonStyle(CraftPressStyle()).disabled(empty).accessibilityLabel(talk.running ? "Metti in fila" : "Invia").help(L10n.s(talk.running ? "Metti in fila" : "Invia"))
                    }
                }
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7).background(t.surface, in: RoundedRectangle(cornerRadius: 20))
            if let r = talk.refused { HStack(alignment: .firstTextBaseline, spacing: 6) { CraftIcon(name: "alert", size: 14).accessibilityHidden(true); Text(r) }.todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
            AssistantChoice(talk: talk, ai: ai, connect: connect).padding(.horizontal, 4)
            DictationTrouble(voice: voice).padding(.horizontal, 4)
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 14)
        .fileImporter(isPresented: $picking, allowedContentTypes: AssistantFile.types, allowsMultipleSelection: true) { if case .success(let u) = $0 { talk.attach(u) } }
        .onChange(of: talk.draft) { _, v in voice.edited(v) }
        // Ogni sezione ha la sua bozza: la dettatura cominciata in una non continua nell'altra.
        .onChange(of: talk.id) { _, _ in voice.stop() }
        .onChange(of: ai.focus) { _, _ in if ai.takeFocus() { write() } }
        // Solo se lo ha chiesto la persona: quando il pannello è aperto di suo, il fuoco resta dov'è.
        .onAppear { if ai.takeFocus() { write() } }
        .onDisappear { voice.stop() }
    }
    /// Il cursore va in fondo: il sistema selezionerebbe tutto, e il primo tasto cancellerebbe il testo arrivato dalla nota.
    private func write() {
        typing = true
        #if os(macOS)
        // Il campo può prendere il cursore con un po' di ritardo: si guarda per mezzo secondo.
        Task { @MainActor in
            for _ in 0..<12 {
                await Task.yield()
                if let e = NSApp.windows.lazy.compactMap({ $0.firstResponder as? NSTextView }).first(where: { $0.string == talk.draft }) {
                    let all = (e.string as NSString).length
                    if all > 0, e.selectedRange().length == all { e.setSelectedRange(NSRange(location: all, length: 0)) }
                } else if typing, let w = NSApp.keyWindow ?? NSApp.mainWindow, w.firstResponder === w { typing = false; await Task.yield(); typing = true }
                try? await Task.sleep(nanoseconds: 40_000_000)
                if !ai.shown { break }
            }
        }
        #endif
    }
    /// Solo con Invio o con il pulsante: la dettatura scrive nel campo e si ferma lì.
    private func send() {
        guard !empty else { return }
        voice.stop(); talk.send(talk.draft)
    }
}

// MARK: - Conversazioni passate

private struct AssistantPast: View {
    @ObservedObject var ai: Assistant
    let done: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var asked: AssistantChat?
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var search = ""
    @FocusState private var naming: Bool
    private var all: [AssistantChat] { ai.past.filter { $0.page == ai.page } }
    private var found: [AssistantChat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        func has(_ s: String) -> Bool { s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return all.filter { c in has(c.title) || c.messages.contains { has($0.text) } }
    }
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                CraftIcon(name: "search", size: 15).foregroundStyle(t.sub).accessibilityHidden(true)
                TextField("Cerca nelle conversazioni", text: $search).textFieldStyle(.plain).todayFont(15).accessibilityLabel("Cerca nelle conversazioni")
            }.padding(.horizontal, 14).frame(height: 38).background(t.surface, in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 22)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if found.isEmpty { Text(all.isEmpty ? "Nessuna conversazione" : "Nessuna conversazione con queste parole").todayFont(15).foregroundStyle(t.sub) }
                    ForEach(found) { c in row(c, t) }
                }.padding(.horizontal, 22).padding(.vertical, 10)
            }
        }
        .confirmationDialog("Eliminare questa conversazione?", isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { c in
            Button("Elimina", role: .destructive) { ai.remove(c) }
            Button("Annulla", role: .cancel) {}
        } message: { _ in Text("Non si può recuperare. Ciò che hai confermato resta in WellCraft.") }
    }
    @ViewBuilder private func row(_ c: AssistantChat, _ t: CraftTheme) -> some View {
        let when = c.updated.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(L10n.locale)), live = ai.live[c.id]
        let state = live?.waiting != nil ? L10n.s("Aspetta la tua conferma") : live?.running == true ? L10n.s("Sta rispondendo") : nil
        HStack(spacing: 4) {
            if renaming == c.id {
                TextField("Nome della conversazione", text: $name).textFieldStyle(.plain).accessibilityLabel("Nome della conversazione").todayFont(15, .medium).focused($naming).onSubmit { save(c) }.onExitCommand { renaming = nil }
                Button("Salva") { save(c) }.buttonStyle(.desk)
            } else {
                Button { withAnimation(DeskMotion.page) { ai.open(c) }; done() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title.isEmpty ? L10n.s("Solo allegati") : c.title).todayFont(15, .medium).lineLimit(2).multilineTextAlignment(.leading)
                        Text(verbatim: [when, state].compactMap { $0 }.joined(separator: ", ")).todayFont(14).foregroundStyle(t.sub)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(ai.current.id == c.id ? .isSelected : [])
                Button { name = c.title; renaming = c.id; naming = true } label: { CraftIcon(name: "pencil", size: 16) }.buttonStyle(.deskIcon)
                    .accessibilityLabel(String(localized: "Rinomina la conversazione «\(c.title)»")).help(L10n.s("Rinomina"))
                Button { asked = c } label: { CraftIcon(name: "trash", size: 17) }.buttonStyle(.deskIcon)
                    .accessibilityLabel(String(localized: "Elimina la conversazione «\(c.title)»")).help(L10n.s("Elimina"))
            }
        }.padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 10).background(t.surface, in: RoundedRectangle(cornerRadius: 14))
    }
    private func save(_ c: AssistantChat) { ai.rename(c, name); renaming = nil }
}
#endif
