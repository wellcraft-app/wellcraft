#if os(macOS)
import SwiftUI

/// Un messaggio scritto mentre la tua IA risponde: parte da solo appena ha finito.
struct AssistantQueued: Identifiable, Equatable { let id = UUID(); let text: String; let files: [AssistantFile]; let point: String?; var whole = false
    /// A chi si chiede, fissato all'invio: prima chi risponde, poi chi dà un parere. Vuoto: risponde solo il modello della chat.
    var to: [AssistantPick] = []
}

/// Una conversazione viva. Tiene da sé tutto ciò che serve a un turno: così una risposta continua mentre la persona è in
/// un'altra sezione, e lì ne può cominciare una seconda senza che le due si tocchino.
@MainActor final class AssistantTalk: ObservableObject, Identifiable {
    private unowned let ai: Assistant
    private var core: CoreStore { ai.core }
    nonisolated let id: UUID

    @Published private(set) var chat: AssistantChat
    @Published var draft = "" { didSet { if draft != oldValue { keepSoon() } } }
    /// Gli allegati pronti per il prossimo messaggio.
    @Published private(set) var files: [AssistantFile] = [] { didSet { if files != oldValue { keepSoon() } } }
    @Published var refused: String?
    @Published private(set) var queue: [AssistantQueued] = [] { didSet { if queue.map(\.id) != oldValue.map(\.id) { keepSoon() } } }
    private var keeping: Task<Void, Never>?
    @Published private(set) var running = false { didSet { if running != oldValue { ai.changed() } } }
    /// Lo strumento in uso, per dire che cosa sta facendo.
    @Published private(set) var tool: String?
    @Published private(set) var retrying = false
    @Published private(set) var trouble: AssistantTrouble?
    /// Dove si era arrivati a leggere: cambiando sezione si ritrova. `nil`: in fondo.
    var reading: UUID?
    var atEnd = true

    /// I turni dei pareri, uno per modello, e quelli che aspettano il loro posto.
    private var turns: [AITurn] = []
    private var later: [() -> Void] = []
    /// Il messaggio dei pareri in corso: chi è di un giro già chiuso non tocca quello nuovo.
    private var round: UUID?
    private var halted = false
    /// «Passa anche questa conversazione»: vale per una domanda sola.
    @Published var whole = false
    private var program: (any AssistantProgram)?
    private var gate: AssistantGate?
    private var request: AssistantGate.Request?
    private var live: UUID?
    /// Il testo che si sta scrivendo sullo schermo, a passo costante: il messaggio salvato riceve quello intero.
    let flow = AssistantFlow()
    private var work: UUID?
    private var began = Date()
    /// Chi sta rispondendo adesso: cambiare scelta a metà vale dal messaggio dopo.
    private var by: AssistantPick?
    private var retried = false
    /// Dopo un no, nello stesso turno la persona non riceve altre schede: l'IA deve prima ascoltarla.
    private var refusing = false
    /// Fatti successi nell'app che l'IA deve sapere al prossimo messaggio.
    private var facts: [String] = []
    /// L'impronta delle istruzioni date in questo turno.
    private var rules: String?
    private var gone = false

    init(_ ai: Assistant, _ chat: AssistantChat) {
        self.ai = ai; self.chat = chat; id = chat.id
        draft = chat.draft ?? ""; files = chat.unsent ?? []
        // L'ultimo messaggio senza risposta: WellCraft si è chiusa a metà.
        if chat.messages.last?.author == .person { trouble = .interrupted }
    }

    var empty: Bool { chat.messages.isEmpty }
    /// Niente da perdere chiudendola: non risponde, non ha messaggi in fila né un testo o allegati non inviati, anche se non si è mai scritto niente.
    var restful: Bool { !running && queue.isEmpty && draft.isEmpty && files.isEmpty }

    /// Ciò che non si è ancora inviato sta nel file della conversazione: si ritrova nell'elenco, e anche riaprendo l'app.
    private func keepSoon() {
        keeping?.cancel(); guard !gone else { return }
        keeping = Task { [weak self] in try? await Task.sleep(nanoseconds: 600_000_000); if !Task.isCancelled { self?.keepDraft() } }
    }
    func keepDraft() {
        keeping?.cancel()
        guard !gone, pend() else { return }
        if empty, chat.draft == nil, chat.unsent == nil { ai.forget(chat) } else { ai.keep(chat) }
    }
    /// Anche i messaggi in fila: chiudendo l'app tornano nel campo. Falso se non è cambiato niente.
    private func pend() -> Bool {
        let text = (queue.map(\.text) + [draft]).filter { !$0.isEmpty }.joined(separator: "\n"), all = queue.flatMap(\.files) + files
        let (d, f) = (text.isEmpty ? nil : text, all.isEmpty ? nil : all)
        guard chat.draft != d || chat.unsent != f else { return false }
        chat.draft = d; chat.unsent = f; return true
    }
    /// C'è una scheda che aspetta la persona.
    var waiting: UUID? { chat.messages.last { $0.card?.state == .waiting }?.id }
    /// Il programma che risponde: durante un turno quello che lo ha cominciato.
    var now: AssistantPick { by ?? chat.pick }

    /// La persona ha scelto il modello per questa chat: il predefinito non lo tocca più.
    var chosen = false
    /// Il modello che doveva rispondere e non c'è: lo si dice finché la persona non ne sceglie uno.
    @Published var instead: String?

    func pick(_ p: AssistantPick) {
        guard p != chat.pick else { return }
        chat.pick = p
        if trouble == .model || trouble == .limit || trouble == .missing || trouble == .loggedOut { trouble = nil }
        if !empty { save() }
    }
    func rename(_ s: String) {
        let s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        chat.name = s.isEmpty ? nil : String(s.prefix(120)); save(touch: false)
    }

    // MARK: Allegati

    /// `named`: il nome che vede la persona, quando quello del file non dice niente.
    func attach(_ urls: [URL], named: String? = nil) {
        refused = nil
        for u in urls {
            guard files.count < AssistantFile.most else { refused = String(localized: "Puoi allegare fino a \(AssistantFile.most) file per messaggio."); return }
            do { files.append(try AssistantFile.take(u, try ai.folder(id), named: named)) } catch { refused = error.localizedDescription }
        }
    }
    func detach(_ f: AssistantFile) {
        files.removeAll { $0.id == f.id }
        if let talk = try? ai.folder(id) { f.remove(talk) }
    }

    // MARK: Un turno

    /// Mentre risponde, il messaggio si mette in fila e si può togliere.
    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !files.isEmpty, !gone else { return }
        // Tornati nel campo da più messaggi possono essere troppi: si dice, invece di lasciarne fuori qualcuno in silenzio.
        guard files.count <= AssistantFile.most else { refused = String(localized: "Puoi allegare fino a \(AssistantFile.most) file per messaggio."); return }
        let q = AssistantQueued(text: text, files: files, point: ai.point, whole: whole, to: ai.asksBoth ? ai.pair : [])
        draft = ""; files = []; refused = nil; whole = false
        queue.append(q); pump()
    }
    func unqueue(_ q: AssistantQueued) {
        guard queue.contains(q) else { return }
        queue.removeAll { $0.id == q.id }
        back(q)
    }
    /// Un messaggio non partito torna nel campo, con i suoi allegati.
    func back(_ q: AssistantQueued) {
        draft = [q.text, draft].filter { !$0.isEmpty }.joined(separator: "\n")
        files += q.files
    }
    /// Fa partire il primo in fila, se tocca a lui: una risposta per conversazione, e poche in tutto.
    func pump() {
        guard !running, !gone, let q = queue.first else { return }
        guard allowed else { return hold() }
        guard ai.room else { return }
        let all = ai.choices
        guard q.to.allSatisfy({ p in all.contains { $0.same(p) } }) else {
            hold(); refused = L10n.s("Un modello scelto per questo messaggio non è più disponibile. Controlla a chi chiederlo e invia di nuovo."); return
        }
        go(queue.removeFirst())
    }
    /// La tua IA è ancora accesa e può ancora leggere quest'area: si guarda quando si parte, non quando si scrive.
    private var allowed: Bool { ai.kind != nil && chat.page.allowed(ai.permits) }
    private func go(_ q: AssistantQueued) {
        let last = chat.messages.last { $0.by != nil }?.by
        if q.to.isEmpty, let last, last.kind != chat.pick.kind || last.model != chat.pick.model { line(String(localized: "Da qui risponde \(chat.pick.label)")) }
        chat.messages.append(AssistantMessage(author: .person, text: q.text, at: Date(), files: q.files.isEmpty ? nil : q.files, point: q.point))
        retried = false; atEnd = true
        save(); if q.to.isEmpty { start() } else { startBoth(q.whole, q.to) }
    }
    private func line(_ s: String) { chat.messages.append(AssistantMessage(author: .line, text: s, at: Date())) }

    /// Riprova l'ultimo messaggio della persona, dopo un intoppo.
    func retry() {
        guard !running, chat.messages.contains(where: { $0.author == .person }) else { return }
        retried = false; start()
    }
    /// L'ultimo scambio si può rifare o correggere solo se non ha scritto niente: ciò che è scritto resta, e la conversazione deve dirlo.
    var canRedo: Bool {
        guard !running, let i = chat.messages.lastIndex(where: { $0.author == .person }) else { return false }
        return chat.messages[i...].allSatisfy { m in m.card.map { [.declined, .editing, .expired].contains($0.state) } ?? true }
    }
    /// Un'altra risposta allo stesso messaggio, anche da un altro modello.
    func redo(_ p: AssistantPick? = nil) {
        guard canRedo, let i = chat.messages.lastIndex(where: { $0.author == .person }) else { return }
        cut(i + 1); if let p { chat.pick = p }
        facts.append("La persona chiede un'altra risposta a questo stesso messaggio: non tenere conto di quella di prima.")
        retried = false; save(); start()
    }
    /// Corregge l'ultimo messaggio e lo rimanda.
    func resend(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canRedo, !text.isEmpty, let i = chat.messages.lastIndex(where: { $0.author == .person }) else { return }
        let old = chat.messages[i]
        cut(i)
        facts.append("La persona ha corretto il suo ultimo messaggio: vale questo, non quello di prima.")
        chat.messages.append(AssistantMessage(author: .person, text: text, at: Date(), files: old.files, point: ai.point))
        retried = false; save(); let all = whole; whole = false; if ai.asksBoth { startBoth(all, ai.pair) } else { start() }
    }
    private func cut(_ from: Int) {
        // Con lo scambio se ne va anche la prova di che cosa si era letto. Le sessioni che l'hanno visto si lasciano qui, prima di perderla:
        // se quell'area è chiusa, o si chiude più tardi, nessuno le riprende.
        var rest = chat; rest.messages.removeSubrange(from...)
        if AssistantRecall.closed(chat, ai.permits) != nil || !AssistantRecall.areas(Array(chat.messages[from...])).isSubset(of: AssistantRecall.areas(rest)) {
            let folder = try? ai.folder(id)
            for (k, v) in chat.known {
                guard let kind = AssistantKind(rawValue: k), let folder, let path = AssistantPrograms.find(kind) else { continue }
                Task { _ = await kind.adapter.forget(path, session: v.session, folder: folder) }
            }
            chat.known = [:]
        }
        let out = Set(chat.messages[from...].map(\.id)), before = from > 0 ? chat.messages[from - 1].id : nil
        for (k, v) in chat.known where v.seen.map(out.contains) == true { chat.known[k]?.seen = before }
        chat.messages.removeSubrange(from...)
    }

    private func start() {
        trouble = nil; tool = nil; retrying = false; refusing = false; live = nil
        chat.messages.removeAll { $0.id == work && $0.work?.steps.isEmpty == true }; work = nil
        let pick = chat.pick
        guard let i = chat.messages.lastIndex(where: { $0.author == .person }) else { return }
        guard let path = AssistantPrograms.find(pick.kind) else { return stopWith(.missing) }
        guard MacLocalAI.ready, let folder = try? ai.folder(id), let g = try? AssistantGate() else { return stopWith(.server) }
        g.asked = { [weak self] in self?.asked($0) }
        g.look = { [weak self] name, args in
            guard let self else { return ["error": "WellCraft non risponde."] }
            let (r, areas) = AssistantRecall.answer(name, args, all: self.ai.everyone, not: self.id, self.ai.permits)
            if !areas.isEmpty { self.chat.carried = (self.chat.carried ?? []).union(areas) }
            return r
        }
        gate = g
        // Che cosa manca a questo programma: tutto, se è appena arrivato; altrimenti ciò che si è detto senza di lui.
        let system = AssistantPrompt.system(chat.page, core: core, permits: ai.permits), mark = AssistantPrompt.mark(system)
        // Codex tiene le istruzioni con cui la conversazione è cominciata: se nel frattempo sono cambiate (una versione nuova, un permesso),
        // se ne apre una nuova con il racconto di ciò che si è detto. Claude le riceve da capo a ogni messaggio.
        // Lo stesso vale per tutti se nel frattempo si è chiusa un'area di cui si è parlato: ciò che la riguarda non riparte.
        let shut = AssistantRecall.closed(chat, ai.permits)
        if let old = chat.known[pick.kind.rawValue], old.rules != mark, pick.kind == .chatgpt || shut != nil {
            chat.known[pick.kind.rawValue] = nil
            Task { _ = await pick.kind.adapter.forget(path, session: old.session, folder: folder) }
        }
        rules = mark
        let known = chat.known[pick.kind.rawValue]
        let from = known.flatMap { k in chat.messages.firstIndex { $0.id == k.seen } }.map { $0 + 1 } ?? 0
        let end = min(i, shut?.from ?? i), missed = from < end ? chat.messages[from..<end] : []
        let (story, left, sent) = AssistantPrompt.recap(missed)
        // Si dice quando il programma non sa davvero qualcosa che c'è sopra.
        let held = chat.messages[min(i, max(from, end))..<i].contains { $0.author != .line } ? shut?.areas ?? [] : []
        if !held.isEmpty { chat.messages.insert(AssistantMessage(author: .line, text: String(localized: "\(pick.label) non riceve ciò che riguarda \(held.map { L10n.s($0) }.joined(separator: ", ")): adesso è chiuso."), at: Date()), at: i) }
        if left > 0 { chat.messages.insert(AssistantMessage(author: .line, text: String(localized: "\(pick.label) riceve gli ultimi messaggi: i primi \(left) restano fuori."), at: Date()), at: i) }
        let m = chat.messages[i + (left > 0 ? 1 : 0) + (held.isEmpty ? 0 : 1)]
        let stamp = "[WellCraft: oggi è \(core.today), ore \(core.nowTime).\(m.point.map { " La persona è in: \($0)." } ?? "")\(facts.isEmpty ? "" : " " + facts.joined(separator: " "))]\n\n"
        let files = (sent + (m.files ?? [])).suffix(AssistantFile.most)
        let setup = AssistantSetup(server: MacLocalAI.tool, database: core.openedPath, gate: g.folder, tools: AssistantPage.tools(ai.permits),
                                   system: system, folder: folder, pick: pick, files: Array(files))
        // I pareri già raccolti su questa domanda: chi risponde li legge senza nomi e decide.
        var views = ""
        if let n = chat.messages.lastIndex(where: { $0.pair != nil }), n > i, let pair = chat.messages[n].pair, pair.enough, sealed(n) == nil { views = AssistantCompare.final(pair.sides); chat.messages[n].pair?.decided = false }
        let p = pick.kind.adapter.init(program: path)
        program = p; by = pick; running = true; began = Date(); opened = Set(AIPermits.areas.map(\.id).filter { ai.permits.has($0, .read) })
        let w = AssistantMessage(author: .ai, at: began, by: pick, work: AssistantWork(quiet: quiet))
        chat.messages.append(w); work = w.id
        let gap = held.isEmpty ? "" : "[WellCraft: una parte della conversazione riguardava \(held.joined(separator: ", ")), che ora è chiusa, e qui non c'è. Se serve, dillo alla persona.]\n\n"
        p.send(story + gap + views + stamp + (m.text.isEmpty ? "Guarda gli allegati." : m.text), session: known?.session, setup: setup) { [weak self, weak p] e in
            // Un turno già chiuso non deve parlare dentro quello dopo.
            guard let self, let p, self.program === p else { return }
            self.on(e)
        }
    }
    // MARK: Pareri di altri modelli

    /// La conversazione ha toccato Salute o il Diario: a chi dà un parere va solo la domanda, salvo che la persona dica altro per quella volta.
    var delicate: Bool { !chat.messages.isEmpty && !AssistantRecall.areas(chat).isDisjoint(with: ["health", "mind"]) }

    /// Il turno conta come uno solo. Le risposte stanno in un messaggio; le sessioni si tolgono subito, e chi continua riceve il racconto.
    private func startBoth(_ all: Bool, _ picks: [AssistantPick]) {
        guard let i = chat.messages.lastIndex(where: { $0.author == .person }), let folder = try? ai.folder(id) else { return stopWith(.server) }
        trouble = nil; tool = nil; halted = false
        let m = chat.messages[i], before = Array(chat.messages[..<i]), delicate = !before.isEmpty && self.delicate
        // Prima di passare qualcosa si guardano i permessi di adesso: ciò che riguarda un'area chiusa non parte, per nessuno.
        let past = before.prefix(min(i, AssistantRecall.closed(chat, ai.permits)?.from ?? i)), (story, left, old) = AssistantPrompt.recap(past[...])
        let alone = delicate && !all && picks.count > 1
        let stamp = "[WellCraft: oggi è \(core.today), ore \(core.nowTime).\(m.point.map { " La persona è in: \($0)." } ?? "")]\n\n"
        let letters = Array("ABCD".prefix(picks.count).map(String.init)).shuffled()
        var p = AssistantPair(sides: picks.enumerated().map { n, x in .init(by: x, letter: letters[n]) }); p.alone = alone ? true : nil
        let two = AssistantMessage(author: .ai, at: Date(), pair: p, open: AIPermits.areas.map(\.id).filter { ai.permits.has($0, .read) })
        if left > 0 { line(String(localized: "Ricevono gli ultimi messaggi: i primi \(left) restano fuori.")) }
        chat.messages.append(two); running = true; save()
        let system = AssistantPrompt.system(chat.page, core: core, permits: ai.permits), tools = chat.page.reading(ai.permits)
        round = two.id
        turns = picks.enumerated().map { n, x in AITurn(x, grown: { [weak self] s in self?.pair(two.id) { $0.sides[n].text = s } }) { [weak self] w in self?.sideDone(two.id, n, w) } }
        later = turns.enumerated().map { n, t in { [weak self] in
            guard let self else { return }
            // Era in fila: se intanto si è chiusa un'area o si è spento il suo programma, la richiesta già pronta non parte.
            guard self.allowed, self.ai.choices.contains(where: { $0.same(picks[n]) }), (two.open ?? []).allSatisfy({ self.ai.permits.has($0, .read) }) else {
                return self.sideDone(two.id, n, .stopped, said: L10n.s("Non è partita: intanto è cambiato ciò che la tua IA può leggere."))
            }
            // Chi risponde in questa chat la conversazione la conosce già.
            let blind = alone && n > 0
            self.pair(two.id) { $0.sides[n].queued = nil }
            t.ask((blind ? "" : story) + stamp + (m.text.isEmpty ? "Guarda gli allegati." : m.text), system: system + AssistantCompare.limits(alone: blind), tools: tools,
                  files: Array(((blind ? [] : old) + (m.files ?? [])).suffix(AssistantFile.most)), from: folder, ai: self.ai, core: self.core)
        } }
        let now = max(1, Assistant.atOnce - ai.live.values.filter { $0 !== self && $0.running }.count)
        pair(two.id) { p in for n in p.sides.indices where n >= now { p.sides[n].queued = true } }
        for _ in 0..<min(now, later.count) where round == two.id { nextSide() }
    }
    private func nextSide() { if !later.isEmpty { later.removeFirst()() } }
    private func pair(_ id: UUID, _ change: (inout AssistantPair) -> Void) {
        guard let i = chat.messages.firstIndex(where: { $0.id == id }), chat.messages[i].pair != nil else { return }
        change(&chat.messages[i].pair!)
    }
    private func sideDone(_ id: UUID, _ n: Int, _ w: AssistantTrouble?, said: String? = nil) {
        pair(id) { p in
            p.sides[n].running = false; p.sides[n].queued = nil
            if round == id, turns.indices.contains(n) { p.sides[n].read = turns[n].read; if w == nil { p.sides[n].text = turns[n].text } }
            if let w { p.sides[n].failed = said ?? (w == .stopped ? L10n.s("Fermata") : AssistantTroubleView.words(w, p.sides[n].by).title) }
        }
        if !halted, round == id { nextSide() }
        // Chi era in fila può aver già chiuso il giro da sé, e fatto partire la risposta finale o la domanda dopo.
        guard round == id, !turns.isEmpty, let p = chat.messages.first(where: { $0.id == id })?.pair, !p.running else { return }
        if !halted, !gone, allowed, p.enough, Assistant.finalAlways, chat.messages.firstIndex(where: { $0.id == id }).map(sealed) == .some(nil) { turns = []; round = nil; save(); return start() }
        ended(L10n.s("Le risposte sono pronte"))
    }
    /// Le aree lette da quelle risposte che adesso sono chiuse, con il loro nome. Nessuna: si possono rimandare.
    private func sealed(_ i: Int) -> String? {
        var only = AssistantChat(page: chat.page, pick: chat.pick); only.messages = [chat.messages[i]]
        return AssistantRecall.closed(only, ai.permits).map { $0.areas.map { L10n.s($0) }.joined(separator: ", ") }
    }
    /// La risposta finale quando la chiede la persona. Vale solo sull'ultima domanda.
    func decide(_ id: UUID) {
        guard !running, let n = chat.messages.firstIndex(where: { $0.id == id }), chat.messages[n].pair?.enough == true, let i = chat.messages.lastIndex(where: { $0.author == .person }), i < n else { return }
        if let shut = sealed(n) { line(String(localized: "La risposta finale non parte: i pareri riguardano \(shut), e adesso è chiuso.")); save(); return }
        retried = false; start()
    }
    private func ended(_ said: String) {
        turns = []; round = nil; if !gone { save() }
        if ai.current === self { AccessibilityNotification.Announcement(said).post() }
        running = false; ai.next()
    }
    /// Un terzo turno, a chi risponde di solito: concordanze e differenze, senza un vincitore.
    func compare(_ id: UUID) {
        guard !running, let i = chat.messages.firstIndex(where: { $0.id == id }), let p = chat.messages[i].pair, p.enough, let folder = try? ai.folder(self.id) else { return }
        // Le risposte ripartono intere: se una ha letto un'area che adesso è chiusa, il confronto non parte.
        if let shut = sealed(i) { line(String(localized: "Il confronto non parte: le risposte riguardano \(shut), e adesso è chiuso.")); save(); return }
        let question = chat.messages[..<i].last { $0.author == .person }?.text ?? ""
        pair(id) { $0.compared = .init(by: chat.pick) }; running = true
        let one = AITurn(chat.pick, grown: { [weak self] s in self?.pair(id) { $0.compared?.text = s } }) { [weak self] w in
            guard let self else { return }
            let text = self.turns.first?.text ?? ""
            self.pair(id) { p in
                // Fermato o non riuscito: si può richiedere, e le due risposte restano.
                if w == .stopped { p.compared = nil } else { p.compared?.running = false; if let w { p.compared?.failed = AssistantTroubleView.words(w, self.chat.pick).title } else { p.compared?.text = text } }
            }
            self.ended(L10n.s("Il confronto è pronto"))
        }
        turns = [one]
        one.ask(AssistantCompare.prompt(question, p.sides.filter(\.good)), system: AssistantCompare.system, tools: ["system_ping"], files: [], from: folder, ai: ai, core: core)
    }
    /// Da qui risponde lui, e conosce la sua risposta.
    func keep(_ id: UUID, _ s: AssistantPair.Side) { guard !running else { return }; pair(id) { $0.kept = s.by.kind; $0.keptSide = s.letter }; ai.asksBoth = false; ai.choose(s.by); save() }

    private func stopWith(_ t: AssistantTrouble) { trouble = t; running = false; by = nil; hold() }

    private func on(_ e: AssistantEvent) {
        guard running, let by else { return }
        let k = by.kind.rawValue
        switch e {
        case .session(let s):
            // Il programma ha appena detto quale versione risponde: lo dicono anche la riga e la risposta.
            if by.kind == .claude, let m = AssistantModels.list(.claude).first(where: { $0.id == by.model }), m.name != by.name {
                self.by?.name = m.name
                if chat.pick.kind == .claude, chat.pick.model == m.id { chat.pick.name = m.name }
            }
            if chat.known[k]?.session != s || chat.known[k]?.rules != rules { chat.known[k] = .init(session: s, seen: chat.known[k]?.seen, rules: rules) }
        case .delta(let t): retrying = false; tool = nil; if !t.isEmpty { answering(); flow.add(t); speak() }
        case .text(let t):
            retrying = false
            if !t.isEmpty { answering(); flow.set(t); flow.end(); speak() }
            settle()
        case .thinking: settle(); retrying = false
        case .thought(let t): think(t)
        case .tool(let t, let call):
            settle(); retrying = false; tool = t
            if AssistantWork.sensitive(t, ai.permits) { step { $0.quiet = true; $0.steps.removeAll { $0.tool == nil } } }
            if t != AssistantSetup.propose { step { $0.over = false; $0.steps.append(.init(tool: t, call: call)) } }
        case .toolDone(let call): step { w in if let i = w.steps.lastIndex(where: { $0.call == call && !$0.done }) { w.steps[i].done = true } }; if working?.steps.contains(where: { $0.tool != nil && !$0.done }) != true { tool = nil }
        case .waiting: retrying = true
        case .compacted: settle(); line(L10n.s("La parte più vecchia è riassunta per fare posto al resto"))
        case .done: finish(nil)
        case .failed(.sessionLost) where !retried && chat.known[k] != nil:
            // Il programma non ha più la conversazione: si ricomincia, raccontando ciò che è stato detto.
            retried = true; close(); chat.known[k] = nil
            if let i = chat.messages.lastIndex(where: { $0.author == .person }) { chat.messages.insert(AssistantMessage(author: .line, text: L10n.s("Riparte da un riassunto di ciò che vi siete detti"), at: Date()), at: i) }
            start()
        case .failed(let t): finish(t)
        }
    }
    // MARK: Il testo e il lavoro che si vedono

    /// Sta scrivendo la risposta, o un pezzo di risposta: il blocco del lavoro si ripiega.
    var writing: Bool { live != nil }
    private var working: AssistantWork? { chat.messages.first { $0.id == work }?.work }
    private func step(_ change: (inout AssistantWork) -> Void) {
        guard let i = chat.messages.firstIndex(where: { $0.id == work }), chat.messages[i].work != nil else { return }
        change(&chat.messages[i].work!)
    }
    private func answering() {
        guard live == nil else { return }
        settle()
        step { $0.seconds = Int(Date().timeIntervalSince(began).rounded()); $0.over = true }
        let m = AssistantMessage(author: .ai, at: Date(), by: by)
        flow.begin(m.id); live = m.id; chat.messages.append(m)
    }
    /// In Salute e nel Diario, e dopo averli letti, si vedono solo i passi: un riassunto del ragionamento potrebbe commentare ciò che ha letto.
    private var quiet: Bool { [.health, .mind].contains(chat.page) || chat.messages.contains { $0.work?.quiet == true || ($0.read ?? []).contains { AssistantWork.sensitive($0, ai.permits) } } }
    private func think(_ t: String) {
        guard let w = working, !w.quiet, !t.isEmpty else { return }
        retrying = false; tool = nil
        if let s = w.steps.last, s.tool == nil, flow.id == s.id, !s.done { return flow.add(t) }
        settle()
        let s = AssistantWork.Step(text: "")
        step { $0.over = false; $0.steps.append(s) }
        flow.begin(s.id); flow.add(t)
    }
    /// Il testo arrivato finora entra nella conversazione; quello sullo schermo finisce di scorrere da solo.
    private func settle() {
        guard let id = flow.id else { return }
        if live == id, let i = chat.messages.firstIndex(where: { $0.id == id }) { chat.messages[i].text = flow.full }
        else { step { w in if let i = w.steps.firstIndex(where: { $0.id == id && !$0.done }) { w.steps[i].text = flow.full.trimmingCharacters(in: .whitespacesAndNewlines); w.steps[i].done = true } } }
        live = nil; flow.end()
    }
    /// VoiceOver riceve le frasi intere, una dopo l'altra.
    private func speak() { if ai.current === self, let s = flow.sentences() { AccessibilityNotification.Announcement(AssistantText.plain(s)).post() } }
    private func close() {
        gate?.close(); gate = nil; program = nil; request = nil
        if let i = chat.messages.lastIndex(where: { $0.card?.state == .waiting }) { chat.messages[i].card?.state = .expired }
    }
    private var opened = Set<String>()
    private func finish(_ t: AssistantTrouble?) {
        settle(); close(); tool = nil; retrying = false
        step { w in if !w.over { w.seconds = Int(Date().timeIntervalSince(began).rounded()); w.over = true } }
        chat.messages.removeAll { $0.id == work && $0.work?.steps.isEmpty == true || $0.author == .ai && $0.card == nil && $0.work == nil && $0.pair == nil && $0.text.isEmpty }
        work = nil
        // Dopo un intoppo il programma può non aver ricevuto il messaggio: al prossimo glielo si racconta.
        if t == nil || t == .stopped, let by, chat.known[by.kind.rawValue] != nil { chat.known[by.kind.rawValue]?.seen = chat.messages.last?.id }
        if t == nil { facts = [] }
        // Un permesso può essere cambiato mentre rispondeva: contano le aree aperte all'inizio e quelle aperte adesso.
        let open = opened.union(AIPermits.areas.map(\.id).filter { ai.permits.has($0, .read) }).sorted()
        for n in chat.messages.indices.reversed() { if chat.messages[n].author == .person { break }; if chat.messages[n].author == .ai, chat.messages[n].pair == nil { chat.messages[n].open = open } }
        if let n = chat.messages.lastIndex(where: { $0.pair?.decided == false }) { chat.messages[n].pair?.decided = t == nil ? true : nil }
        by = nil; trouble = t == .stopped ? nil : t
        if !gone { save() }
        core.refreshIfChanged()
        speak()
        if t != nil { hold() }
        running = false
        ai.next()
    }
    /// Dopo uno stop o un intoppo la fila non parte da sola: torna nel campo, da rileggere.
    func hold() {
        guard !queue.isEmpty else { return }
        draft = (queue.map(\.text) + [draft]).filter { !$0.isEmpty }.joined(separator: "\n"); files += queue.flatMap(\.files); queue = []
    }
    func stop() {
        guard running else { return hold() }
        if request != nil { decide(.no) }
        halted = true; program?.stop()
        // Chi è ancora in fila non è mai partito: si chiude qui.
        if !later.isEmpty, let n = chat.messages.lastIndex(where: { $0.pair?.running == true }) { later = []; for k in chat.messages[n].pair!.sides.indices where chat.messages[n].pair!.sides[k].queued == true { chat.messages[n].pair!.sides[k].queued = nil; chat.messages[n].pair!.sides[k].running = false; chat.messages[n].pair!.sides[k].failed = L10n.s("Fermata") } }
        turns.forEach { $0.stop() }
    }
    /// Eliminata: il turno si ferma e ciò che arriva dopo non riscrive il file.
    func end() {
        gone = true; queue = []; stop(); close(); running = false; by = nil
    }

    // MARK: La conferma

    private func asked(_ r: AssistantGate.Request) {
        guard running, !refusing, request == nil else { return r.answer(.no) }
        let rows = AssistantChanges.rows(r.changes)
        // Senza una riga da leggere non c'è niente da confermare.
        guard !rows.isEmpty else { return r.answer(.no) }
        let m = AssistantMessage(author: .ai, card: AssistantCard(rows: rows, undoable: r.undoable, canActivate: r.activates ? true : nil, bin: AssistantChanges.deletes(r.steps) ? true : nil), at: Date(), by: by)
        settle(); request = r; tool = nil
        step { $0.seconds = Int(Date().timeIntervalSince(began).rounded()); $0.over = true }
        chat.messages.append(m); save()
        r.ended = { [weak self] end in self?.written(m.id, end, r) }
        ai.changed()
        let n = rows.count == 1 ? L10n.s("Una modifica da confermare") : String(localized: "\(rows.count) modifiche da confermare")
        AccessibilityNotification.Announcement(ai.current === self ? n : "\(L10n.s(chat.page.area.title)): \(n)").post()
    }
    private func card(_ id: UUID, _ change: (inout AssistantCard) -> Void) {
        guard let i = chat.messages.firstIndex(where: { $0.id == id }), chat.messages[i].card != nil else { return }
        change(&chat.messages[i].card!)
        if !gone { save() }
        ai.changed()
    }

    func activate(_ id: UUID, _ on: Bool) { card(id) { $0.activate = on } }
    func confirm() {
        guard let request, let id = waiting else { return }
        card(id) { $0.state = .writing }
        ai.write(self) { [weak self] in
            guard let self else { return false }
            guard self.request === request else { return false }
            request.answer(self.card(id)?.activate == true && request.activates ? .active : .yes)
            return self.request != nil
        }
    }
    /// «Modifica»: niente si scrive, e la persona dice che cosa cambiare.
    func edit() { decide(.edit); ai.callFocus() }
    /// «Lascia stare»: niente si scrive, e non serve altro.
    func leave() { decide(.no) }
    private func decide(_ d: AssistantGate.Decision) {
        guard let request, let id = waiting else { return }
        refusing = true; self.request = nil
        card(id) { $0.state = d == .edit ? .editing : .declined }
        request.answer(d)
    }

    /// Com'è finita: le righe vere, per annullare proprio quelle.
    private func written(_ id: UUID, _ end: J?, _ r: AssistantGate.Request) {
        if request === r { request = nil }
        card(id) { c in
            guard let end else {
                // Senza una risposta partita non può aver scritto niente.
                if c.state == .writing, r.answered { c.state = .failed; c.error = L10n.s(Self.unsure) } else if [.waiting, .writing].contains(c.state) { c.state = .expired }
                return
            }
            let changes = end["changes"].array
            c.flip = changes.isEmpty ? nil : end["flip"].string
            c.state = end["ok"].bool ? .done : .failed
            c.program = AssistantChanges.program(changes)
            if !end["ok"].bool { c.error = end["error"].string.map(L10n.core); if !changes.isEmpty { c.rows = AssistantChanges.rows(changes) } }
        }
        core.refreshIfChanged()
        ai.wrote(self)
    }
    func undo(_ id: UUID) {
        guard let c = card(id), c.state == .done || c.state == .failed else { return }
        if c.flip != nil { return flip(id, back: true) }
        guard !c.undo.isEmpty else { return }
        var left = c.undo
        do {
            try AssistantChanges.revert(c.undo, core) { s in left.removeAll { $0 == s } }
            card(id) { $0.undo = []; $0.state = .undone; $0.error = nil }
            facts.append(Self.undone)
        } catch {
            card(id) { $0.undo = left; $0.error = String(localized: "Non riesco ad annullare: \(error.localizedDescription)") }
        }
    }
    /// Rimette le stesse modifiche, senza chiederle di nuovo alla tua IA.
    func redo(_ id: UUID) { if card(id)?.state == .undone { flip(id, back: false) } }

    /// Tutto o niente: se una voce è cambiata nel frattempo il nucleo lo dice e non tocca nulla.
    private func flip(_ id: UUID, back: Bool) {
        guard let items = card(id)?.flip else { return }
        do {
            try core.run("trash.flip", ["items": items, "to": back ? "before" : "after"])
            card(id) { $0.error = nil; if back { $0.ended = $0.state; $0.state = .undone } else { $0.state = $0.ended ?? .done; $0.ended = nil } }
            // Una riga tolta e rimessa ha un numero nuovo: la scheda si ritrova dal nome.
            if !back, let c = card(id), let p = c.program, !core.get("training.programs.list").array.contains(where: { $0["id"].int == p }) { let n = c.rows.first?.title; card(id) { $0.program = core.get("training.programs.list").array.first { $0["name"].str == n }?["id"].int } }
            facts.append(back ? Self.undone : "La persona ha ripristinato le modifiche che aveva annullato: ora ci sono di nuovo.")
            AccessibilityNotification.Announcement(L10n.s(back ? "undo.done" : "Ripristinato")).post()
        } catch { card(id) { $0.error = error.localizedDescription; if (error as? CoreFailure)?.code == "changed" { $0.stale = true } } }
    }
    private func card(_ id: UUID) -> AssistantCard? { chat.messages.first { $0.id == id }?.card }
    private static let undone = "La persona ha annullato le modifiche confermate poco fa: non ci sono più."
    /// Il cestino è stato svuotato: ciò che era eliminato per sempre non resta nemmeno nelle ricevute.
    func forgetDeleted() { if Self.keepsDeleted(chat) { chat = Self.withoutDeleted(chat); save(touch: false) } }
    static func keepsDeleted(_ c: AssistantChat) -> Bool { c.messages.contains { $0.card?.flip != nil && $0.card?.bin == true } }
    static func withoutDeleted(_ c: AssistantChat) -> AssistantChat {
        var c = c
        for i in c.messages.indices where c.messages[i].card?.bin == true { c.messages[i].card?.flip = nil }
        return c
    }

    static let unsure = "Il collegamento si è chiuso mentre scrivevo. Controlla la pagina prima di riprovare."
    private func save(touch: Bool = true) {
        if touch { chat.updated = Date() }
        if !gone { _ = pend() }
        ai.keep(chat)
    }
}

/// Tutte le conversazioni: quale si vede in ogni sezione, quali stanno rispondendo, a chi tocca scrivere.
@MainActor final class Assistant: ObservableObject {
    static let shared = Assistant(CoreStore.shared)
    let core: CoreStore
    private let root: URL
    init(_ core: CoreStore) {
        self.core = core; root = AssistantStore.root(core.openedPath)
        NotificationCenter.default.addObserver(forName: .trashEmptied, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Assistant.shared.forgetDeleted() } }
        // Chiudendo l'app i programmi avviati da qui si fermano: riaprendola lo si legge nella conversazione.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Assistant.shared.live.values.forEach { $0.hold(); $0.stop(); $0.keepDraft() }; AssistantProcess.stopAll() } }
    }

    /// Anche le conversazioni chiuse: nelle loro ricevute c'era ciò che adesso è eliminato per sempre.
    func forgetDeleted() {
        load()
        for c in past where live[c.id] == nil && AssistantTalk.keepsDeleted(c) { keep(AssistantTalk.withoutDeleted(c)) }
        live.values.forEach { $0.forgetDeleted() }
    }

    // MARK: Il pannello

    /// La persona lo vuole aperto: di base sì, e la scelta resta anche riaprendo l'app.
    @Published var shown = UserDefaults.standard.object(forKey: "assistant.panel") as? Bool ?? true { didSet { UserDefaults.standard.set(shown, forKey: "assistant.panel") } }
    static let widths: ClosedRange<CGFloat> = 360...640
    @Published var width: CGFloat = { let w = UserDefaults.standard.double(forKey: "assistant.width"); return w == 0 ? 420 : min(max(w, 360), 640) }()
    func setWidth(_ w: CGFloat, keep: Bool) {
        width = min(max(w.rounded(), Self.widths.lowerBound), Self.widths.upperBound)
        if keep { UserDefaults.standard.set(Double(width), forKey: "assistant.width") }
    }
    /// La finestra è larga abbastanza da fargli posto. Quando non lo è compare solo se lo si chiede, sopra la pagina.
    var fits = true { didSet { if fits != oldValue { over = false } } }
    @Published private var over = false
    func open(on v: MacView) -> Bool { (fits ? shown : over) && AssistantPage(rawValue: v.area.craft.rawValue) != nil && available }
    func dismiss() { shown = false; over = false }
    private var wanted = false
    func callFocus() { wanted = true; focus += 1 }
    /// Vero una volta sola per ogni richiesta.
    func takeFocus() -> Bool { defer { wanted = false }; return wanted }
    /// Cresce quando tocca alla persona scrivere: il campo prende il fuoco.
    @Published private(set) var focus = 0
    /// Il punto in cui si trova la persona, senza nomi di voci di Salute o del Diario se la lettura è spenta.
    @Published var point: String?

    // MARK: Chi risponde

    /// Il programma scelto. `nil` finché la persona non collega la sua IA: «Chiedi» allora non compare.
    @Published private(set) var kind = UserDefaults.standard.string(forKey: "assistant.kind").flatMap(AssistantKind.init(rawValue:))
    /// I programmi fra cui scegliere: installati, collegati all'account e con «Ho controllato». Quello in uso c'è sempre.
    @Published private(set) var ready: Set<AssistantKind> = []
    /// «Chiedi» compare solo con un programma scelto e ancora presente sul Mac.
    var available: Bool { kind != nil && (kind.flatMap(AssistantPrograms.find) != nil || ready.contains { AssistantPrograms.find($0) != nil }) }
    var permits: AIPermits { AIPermits(core: core) }

    func look() async {
        var out: Set<AssistantKind> = [], lost: AssistantKind?
        for k in AssistantKind.allCases {
            guard let p = AssistantPrograms.find(k) else { continue }
            let ok = await k.adapter.loggedIn(p)
            if k != kind { guard UserDefaults.standard.bool(forKey: "assistant.checked.\(k.rawValue)"), ok else { continue } } else if !ok { lost = k; continue }
            await AssistantModels.load(k); out.insert(k)
        }
        // Quello scelto si è scollegato: se non c'è altro resta, e la chat dice come ricollegarlo.
        if let lost, out.isEmpty { out.insert(lost) }
        if out != ready { ready = out } else { objectWillChange.send() }
        settle()
    }
    func use(_ k: AssistantKind?) {
        guard k != kind else { return }
        stopAll(); kind = k
        if let k { UserDefaults.standard.set(k.rawValue, forKey: "assistant.kind") } else { UserDefaults.standard.removeObject(forKey: "assistant.kind"); over = false }
        guard let k else { return }
        ready.insert(k)
        settle()
    }
    /// Dal menu della chat: vale solo per questa.
    func choose(_ p: AssistantPick) { current.chosen = true; current.instead = nil; current.pick(p) }

    // MARK: Le nuove chat

    /// Il modello predefinito, di tutte le sezioni o di una sola. `nil` in una sezione: uguale per tutte.
    func prefer(_ p: AssistantPick) {
        AssistantModels.remember(p)
        if p.kind != kind { kind = p.kind; UserDefaults.standard.set(p.kind.rawValue, forKey: "assistant.kind") }
        settle(); objectWillChange.send()
    }
    func prefer(_ p: AssistantPick?, only page: AssistantPage) { AssistantModels.setOwn(page, p); settle(); objectWillChange.send() }
    /// «Usa per le nuove chat»: dove la sezione ha una scelta sua cambia quella, altrimenti quella di tutte.
    func preferHere(_ p: AssistantPick) { if AssistantModels.own(page) != nil { prefer(p, only: page) } else { prefer(p) } }
    func preferred(_ page: AssistantPage) -> AssistantPick { AssistantModels.own(page) ?? AssistantModels.remembered(kind ?? .claude) }
    /// Chi risponde in una chat nuova. Se il predefinito non c'è, il primo disponibile e il nome di chi manca. Finché non si è guardato (`ready` vuoto) non si sa.
    private func starter(_ page: AssistantPage) -> (pick: AssistantPick, instead: String?) {
        let want = preferred(page)
        if !ready.isEmpty, !ready.contains(want.kind), let k = AssistantKind.allCases.first(where: ready.contains) { return (AssistantModels.remembered(k), want.label) }
        return (want, AssistantModels.gone(want.kind).map { "\(want.kind.name) · \($0)" })
    }
    /// Le chat ancora vuote seguono il predefinito; quelle cominciate, e quelle in cui la persona ha scelto, no.
    private func settle() {
        for (p, t) in talks where t.empty && !t.chosen { let s = starter(p); t.pick(s.pick); t.instead = s.instead }
    }
    func reread(every seconds: Double = 20) async { if kind != nil, await AssistantModels.reread(every: seconds) { settle(); objectWillChange.send() } }

    // MARK: Pareri di altri modelli

    /// Vale per la sezione aperta, finché la persona non lo spegne o continua con uno solo.
    @Published private var both: Set<AssistantPage> = []
    /// Tutti i modelli dei programmi collegati, tranne quello che risponde.
    var options: [AssistantPick] { choices.filter { !$0.same(current.chat.pick) } }
    var choices: [AssistantPick] { AssistantKind.allCases.filter(ready.contains).flatMap { k in AssistantModels.list(k).map { AssistantModels.pick(k, $0) } } }
    var canBoth: Bool { page.compares && !options.isEmpty }
    var asksBoth: Bool { get { canBoth && both.contains(page) } set { if newValue { both.insert(page) } else { both.remove(page) } } }
    /// Chi risponde, per primo, e chi dà un parere.
    var pair: [AssistantPick] { [current.chat.pick] + advisers }
    var advisers: [AssistantPick] {
        let l = options, want = views[current.id] ?? Self.preferredAdvisers, ok = want.compactMap { w in l.first { $0.same(w) } }
        if !ok.isEmpty { return Array(ok.prefix(AssistantCompare.most)) }
        // Senza una scelta: il predefinito di un altro programma, altrimenti un altro modello dello stesso.
        let k = current.chat.pick.kind
        return (l.first { $0.kind != k && $0.same(AssistantModels.remembered($0.kind)) } ?? l.first { $0.kind != k } ?? l.first).map { [$0] } ?? []
    }
    /// Scelti solo per una conversazione.
    private var views: [UUID: [AssistantPick]] = [:]
    func advise(_ p: AssistantPick, _ on: Bool) {
        var l = asksBoth ? advisers : []
        l.removeAll { $0.same(p) }; if on, l.count < AssistantCompare.most { l.append(p) }
        views[current.id] = l; asksBoth = !l.isEmpty; objectWillChange.send()
    }
    static var preferredAdvisers: [AssistantPick] {
        get { UserDefaults.standard.data(forKey: "assistant.opinions").flatMap { try? JSONDecoder().decode([AssistantPick].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "assistant.opinions"); shared.objectWillChange.send() }
    }
    /// La risposta finale parte da sola, o solo quando la si chiede.
    static var finalAlways: Bool {
        get { !UserDefaults.standard.bool(forKey: "assistant.final.asked") }
        set { UserDefaults.standard.set(!newValue, forKey: "assistant.final.asked"); shared.objectWillChange.send() }
    }
    /// Quante richieste partono: una per modello, più la risposta finale.
    static func requests(_ advisers: Int) -> Int { advisers + 1 + (finalAlways ? 1 : 0) }

    // MARK: Le conversazioni

    @Published private(set) var page = AssistantPage.today
    /// La conversazione che si vede in ogni sezione.
    private(set) var talks: [AssistantPage: AssistantTalk] = [:]
    /// Quelle al lavoro o già aperte: una lasciata a metà continua anche se non si vede più.
    private(set) var live: [UUID: AssistantTalk] = [:]
    private(set) var past: [AssistantChat] = []
    /// Tutte le conversazioni com'è ciascuna adesso, senza quelle eliminate.
    /// Una mai inviata non c'è: ciò che non si è mandato all'IA non lo legge nemmeno da qui.
    var everyone: [AssistantChat] { load(); return past.map { live[$0.id]?.chat ?? $0 }.filter { !$0.messages.isEmpty } }
    /// L'ultima eliminazione non è arrivata al programma: lo si dice.
    @Published var leftover: String?
    private var loaded = false
    /// Le conversazioni che non si riescono a scrivere, già dette.
    private var untold: Set<UUID> = []

    var current: AssistantTalk { talk(page) }
    func talk(_ p: AssistantPage) -> AssistantTalk {
        if let t = talks[p] { return t }
        load()
        // Si riprende quella lasciata aperta, di qualunque giorno sia; se non lo si sa, l'ultima.
        let saved = UserDefaults.standard.string(forKey: "assistant.current.\(p.rawValue)").flatMap(UUID.init)
        let own = past.filter { $0.page == p }
        let c = saved == nil ? own.first : own.first { $0.id == saved }
        let t = c.map(revive) ?? blank(p)
        // Durante il disegno di una vista non si può avvisare chi guarda: lo si fa subito dopo.
        DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        talks[p] = t
        return t
    }
    private func load() {
        guard !loaded else { return }
        loaded = true; past = AssistantStore.load(root).map(Self.settled)
        AssistantStore.tidy(root, past)
    }
    private func revive(_ c: AssistantChat) -> AssistantTalk {
        if let t = live[c.id] { return t }
        let t = AssistantTalk(self, c); live[c.id] = t; return t
    }
    private func blank(_ p: AssistantPage) -> AssistantTalk {
        let s = starter(p), t = AssistantTalk(self, AssistantChat(page: p, pick: s.pick))
        t.instead = s.instead; live[t.id] = t; return t
    }
    private func show(_ t: AssistantTalk, _ p: AssistantPage) {
        let old = talks[p]
        if let old, old !== t { old.keepDraft() }
        objectWillChange.send()
        talks[p] = t; UserDefaults.standard.set(t.id.uuidString, forKey: "assistant.current.\(p.rawValue)")
        if let old, old !== t, old.restful {
            live[old.id] = nil
            if old.empty { try? AssistantStore.remove(old.id, root) }
        }
    }

    /// Apre la chat di quella sezione. Un testo finisce nel suo campo, sotto l'eventuale bozza, e lo invia la persona. Falso se il campo non c'è: la tua IA
    /// non è collegata o non può leggere la sezione. Chi ha passato il testo lo tiene.
    @discardableResult func ask(_ text: String = "", from page: AssistantPage) -> Bool {
        guard available else { return false }
        shown = true; if !fits { over = true }
        go(page); callFocus()
        guard page.allowed(permits) else { return false }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = draft.isEmpty ? text : draft + "\n" + text }
        return true
    }
    /// Cambiando pagina si vede subito la conversazione di quella pagina, anche mentre un'altra risponde.
    func go(_ p: AssistantPage) { load(); _ = talk(p); if page != p { page = p } }
    func fresh(_ p: AssistantPage? = nil) {
        let p = p ?? page
        if let t = talks[p], t.empty, t.restful {
            // Già vuota: si riparte dal predefinito, come in una nuova.
            let s = starter(p); t.chosen = false; t.pick(s.pick); t.instead = s.instead
        } else { show(blank(p), p) }
        if page != p { page = p }
        callFocus()
    }
    func open(_ c: AssistantChat) { show(revive(c), c.page); if page != c.page { page = c.page } }
    func rename(_ c: AssistantChat, _ s: String) { revive(c).rename(s); if talks[c.page]?.id != c.id, live[c.id]?.restful == true { live[c.id] = nil } }
    /// Una scheda rimasta in attesa quando l'app si è chiusa non si può più confermare.
    private static func settled(_ c: AssistantChat) -> AssistantChat {
        var c = c
        for i in c.messages.indices {
            if c.messages[i].card?.state == .waiting { c.messages[i].card?.state = .expired }
            for n in (c.messages[i].pair?.sides ?? []).indices where c.messages[i].pair?.sides[n].running == true { c.messages[i].pair?.sides[n].running = false; c.messages[i].pair?.sides[n].failed = L10n.s("Interrotta: WellCraft si è chiusa") }
            if c.messages[i].pair?.decided == false { c.messages[i].pair?.decided = nil }
            if c.messages[i].pair?.compared?.running == true { c.messages[i].pair?.compared = nil }
            if c.messages[i].card?.state == .writing { c.messages[i].card?.state = .failed; c.messages[i].card?.error = L10n.s(AssistantTalk.unsure) }
        }
        return c
    }

    func folder(_ id: UUID) throws -> URL { try AssistantStore.folder(root, id) }
    func keep(_ c: AssistantChat) {
        // Se non si riesce a scriverla lo si dice una volta, finché non torna a salvarsi.
        if AssistantStore.save(c, root) { untold.remove(c.id) }
        else if untold.insert(c.id).inserted { leftover = L10n.s("Non riesco a salvare questa conversazione: se chiudi WellCraft, gli ultimi messaggi si perdono. Controlla lo spazio libero sul Mac.") }
        objectWillChange.send()
        past.removeAll { $0.id == c.id }; past.append(c); past.sort { $0.updated > $1.updated }
        if talks[c.page]?.id == c.id { UserDefaults.standard.set(c.id.uuidString, forKey: "assistant.current.\(c.page.rawValue)") }
    }

    /// Una mai inviata da cui si è tolto tutto: non resta nell'elenco.
    func forget(_ c: AssistantChat) {
        guard past.contains(where: { $0.id == c.id }) else { return }
        objectWillChange.send(); past.removeAll { $0.id == c.id }; try? AssistantStore.remove(c.id, root)
    }

    func remove(_ c: AssistantChat) {
        let c = live[c.id]?.chat ?? c
        live[c.id]?.end(); live[c.id] = nil
        // Claude ritrova la sua copia solo dal percorso reale, e dopo l'eliminazione non lo può più ricavare.
        let folder = AssistantStore.real(root).appendingPathComponent(c.id.uuidString, isDirectory: true)
        do { try AssistantStore.remove(c.id, root) } catch { leftover = L10n.s("Non riesco a eliminare questa conversazione. Riprova."); return }
        past.removeAll { $0.id == c.id }
        if talks[c.page]?.id == c.id { show(blank(c.page), c.page) }
        next()
        for (k, known) in c.known {
            guard let kind = AssistantKind(rawValue: k) else { continue }
            Task {
                // Anche ogni programma ne tiene una copia: si chiede a lui di toglierla.
                var gone = false
                if let path = AssistantPrograms.find(kind) { gone = await kind.adapter.forget(path, session: known.session, folder: folder) }
                if !gone { leftover = String(localized: "Da WellCraft è eliminata. \(kind.program) ne tiene una copia sua, che da qui non sono riuscita a togliere: puoi eliminarla da lì.") }
            }
        }
    }
    /// Una cancellazione interrotta, all'avvio: via solo le conversazioni che c'erano allora.
    func wipe(only files: Set<String>) {
        AssistantStore.load(root).filter { files.contains("\(DataFiles.talks)/\($0.id.uuidString).json") }.forEach(remove)
    }
    /// Per «Cancella tutto»: ferma, dimentica e toglie ogni conversazione da questo Mac.
    func wipe() {
        let all = AssistantStore.load(root)
        live.values.forEach { $0.hold() }; live.values.forEach { $0.end() }
        all.forEach(remove)
        try? FileManager.default.removeItem(at: root)
        objectWillChange.send()
        live = [:]; talks = [:]; past = []; loaded = false; writer = nil; line = []; use(nil); page = .today
        let d = UserDefaults.standard
        AssistantKind.allCases.forEach { d.removeObject(forKey: "assistant.checked.\($0.rawValue)") }
        AssistantPage.allCases.forEach { d.removeObject(forKey: "assistant.current.\($0.rawValue)") }
        d.removeObject(forKey: AssistantStore.unsaved); untold = []
        // La cartella da guardare e i nomi dei file già visti sono anch'essi della persona.
        CraftArea.allCases.forEach { DocFolder.set(nil, $0) }
    }

    // MARK: Più risposte insieme

    /// Quante sezioni possono rispondere nello stesso momento: ognuna è un programma in funzione.
    static let atOnce = 3
    var room: Bool { live.values.filter(\.running).count < Self.atOnce }
    func next() { for t in live.values where !t.running { t.pump() }; changed() }
    /// Prima tornano nel campo i messaggi in fila: fermando una risposta tocca subito al primo che aspetta.
    func stopAll() { live.values.forEach { $0.hold() }; live.values.forEach { $0.stop() }; DocQueue.shared.stop(); DocTidy.shared.stop() }
    /// Le sezioni che aspettano una conferma e quelle che stanno rispondendo: un segno nel menu.
    @Published private(set) var asking: Set<AssistantPage> = []
    @Published private(set) var busy: Set<AssistantPage> = []
    func changed() {
        let w = Set(live.values.filter { $0.waiting != nil }.map(\.chat.page)), b = Set(live.values.filter(\.running).map(\.chat.page))
        if w != asking { asking = w }
        if b != busy { busy = b }
    }

    /// Le scritture confermate passano una alla volta: la seconda aspetta che la prima sia finita, e il suo «Annulla» conta anche quella.
    private var writer: UUID?
    private var line: [(AssistantTalk, () -> Bool)] = []
    func write(_ t: AssistantTalk, _ go: @escaping () -> Bool) { line.append((t, go)); turnToWrite() }
    func wrote(_ t: AssistantTalk) { if writer == t.id { writer = nil; turnToWrite() } }
    private func turnToWrite() {
        while writer == nil, !line.isEmpty {
            let (t, go) = line.removeFirst()
            writer = t.id
            if !go() { writer = nil }
        }
    }

    // MARK: La conversazione che si vede

    var chat: AssistantChat { current.chat }
    var running: Bool { current.running }
    var trouble: AssistantTrouble? { current.trouble }
    var draft: String { get { current.draft } set { current.draft = newValue } }
    func send(_ s: String) { current.send(s) }
    func retry() { current.retry() }
    func stop() { current.stop() }
}
#endif
