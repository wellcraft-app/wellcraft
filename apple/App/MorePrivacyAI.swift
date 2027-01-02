import SwiftUI

// Permessi e informativa, ciò che la tua IA ha eliminato e ciò che ha scritto in Salute.
// I corpi sono comuni a iPhone e Desk: Desk li mostra in «La tua IA». I testi dei consensi vengono dal nucleo,
// che ne registra versione e impronta: qui non si riscrivono.

// MARK: - Consensi

struct MoreConsentsScreen: View {
    var body: some View { MorePage(title: "Permessi e informativa") { MoreConsentsBody() } }
}

struct MoreConsentsBody: View {
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var sync = SyncModel.shared
    @State private var history = false
    @State private var disconnecting = false
    /// Nel riquadro del Mac i permessi sono righe compatte: qui quelle aperte, e il permesso che si sta per dare.
    @State private var opened: Set<String> = []
    @State private var giving: String?
    @Environment(\.moreInline) private var inline
    @Environment(\.colorScheme) private var scheme
    /// `ai_read` e `ai_write` valgono per ogni IA, anche quella sul Mac; gli altri due solo per un server della persona.
    static let groups = [("I tuoi dispositivi", ["daily", "server", "journal"] + (RecoveryCopy.offered ? ["copy"] : [])), ("La tua IA", ["ai_read", "ai_write", "mind_read", "mind_write"]), ("Se la IA legge da un tuo server", ["ai_claude", "ai_chatgpt"])]

    /// Chi non può leggere non può nemmeno scrivere.
    static let needs = ["ai_write": "ai_read", "mind_write": "mind_read"]

    var body: some View {
        let p = core.get("privacy.get")
        let choices = p["choices"].array
        let notice = choices.first { $0["purpose"].str == "notice" } ?? J(nil)
        let consents = choices.filter { $0["kind"].str == "consent" }
        let read = notice["granted"].bool
        // I giorni mancanti e «Riapri l'account» stanno in Sincronizzazione.
        if let day = sync.closing, sync.onInternet {
            MoreWarn(lead: "Account chiuso. ", tail: sync.closingLeft == nil && sync.closingDone
                ? String(localized: "La cancellazione dal server era prevista per il \(Fmt.date(day)).")
                : sync.closingLeft.map { $0 < 0 } ?? false ? L10n.s("I tuoi dati stanno per essere cancellati dal server.")
                : String(localized: "I tuoi dati si cancellano dal server il \(Fmt.date(day)). Per riaprirlo vai in Sincronizzazione.")).padding(.bottom, 12)
        }
        if EraseAsked.pending(core) {
            MoreWarn(lead: "Un altro dispositivo chiede di cancellare tutto. ", tail: "Qui i dati ci sono ancora: decidi tu.")
            MoreButton(title: "Cancella tutto qui", style: .dangerGhost) { EraseAsked.answer(true, core) }
            MoreButton(title: "Tieni i dati") { EraseAsked.answer(false, core) }.padding(.bottom, 12)
        }
        if inline != nil {
            line("notice", notice["title"].str, read ? String(localized: "Letta il \(when(notice))") : L10n.s("Da leggere"), open: !read || opened.contains("notice")) { EmptyView() } more: {
                MoreBody(text: notice["text"].str)
                Link("Leggi la pagina completa", destination: CraftLinks.privacy).todayFont(15, .semibold).padding(.top, 10)
                if !read { MoreButton(title: notice["renew"].bool ? L10n.s("Ho letto il testo nuovo") : L10n.s("Ho letto")) { set("notice", true); opened.remove("notice") } }
            }
            if !read { MoreNote(text: "Prima leggi «Dove stanno i tuoi dati».") }
        } else { MoreCard(pad: true, spacing: 0) {
            Text(L10n.s(notice["title"].str)).todayFont(17, .semibold)
            MoreBody(text: notice["text"].str)
            Link("Leggi la pagina completa", destination: CraftLinks.privacy).todayFont(15, .semibold).padding(.top, 10)
            if read { MoreNote(text: String(localized: "Letta il \(when(notice))")) }
            else { MoreButton(title: notice["renew"].bool ? L10n.s("Ho letto il testo nuovo") : L10n.s("Ho letto")) { set("notice", true) } }
        } }
        if consents.contains(where: { $0["granted"].bool }) || sync.isLinked {
            MoreButton(title: "Scollega tutto", style: .dangerGhost) { disconnecting = true }
                .alert("Scollegare tutto?", isPresented: $disconnecting) {
                    Button("Scollega tutto", role: .destructive) { Task { await sync.disconnectAll() } }
                    Button("Annulla", role: .cancel) {}
                } message: { Text((CraftStore.hidesUnfinished ? L10n.s("Gli altri dispositivi e le IA collegate a un tuo server smettono di ricevere i tuoi dati. Ciò che hanno già ricevuto resta a loro. Qui non cambia nulla.") : L10n.s("Gli altri dispositivi, le tue IA e i professionisti smettono di ricevere i tuoi dati, e la copia sul server si cancella. Ciò che hanno già ricevuto resta a loro. Qui non cambia nulla. Per ricollegare una IA servirà un codice nuovo, e dovrai riaccendere qui la sua voce.")) + (sync.onInternet ? L10n.s(" Le prove delle tue scelte restano sul server, fino a 12 mesi dopo la chiusura.") : "")) }
            if SyncModel.disconnectPending, sync.closing == nil {
                MoreWarn(lead: "Il server ti restituisce ciò che manca, poi cancella: al massimo 7 giorni. ", strong: "Serve la rete", tail: "; se questo dispositivo non può farlo, ripeti «Scollega tutto» dall’iPhone.")
            }
        }
        ForEach(Self.groups, id: \.0) { name, purposes in
        MoreLabel(text: name)
        if purposes.contains("ai_read") {
            #if os(macOS)
            MoreNote(text: "Sono le stesse scelte di «Che cosa può fare la tua IA»: se ne cambi una, cambia anche l’altra.")
            #else
            MoreNote(text: "Valgono per la IA collegata sul Mac, insieme alla tabella in «Impostazioni» della Desk.")
            #endif
        }
        if inline != nil { Color.clear.frame(height: 10) }
        ForEach(purposes.compactMap { p in consents.first { $0["purpose"].str == p } }) { c in
            let blocked = !c["granted"].bool && (!read || Self.needs[c["purpose"].str].map { !granted($0, in: consents) } ?? false)
            if inline != nil { choice(c, blocked: blocked, read: read, consents) } else { MoreCard(pad: true, spacing: 8) {
                MoreToggleRow(title: c["title"].str, isOn: Binding(get: { c["granted"].bool && !closed(c["purpose"].str) }, set: { set(c["purpose"].str, $0) }), enabled: !blocked)
                MoreBody(text: c["text"].str)
                if c["elsewhere"].bool { MoreNote(text: "L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.") }
                else if c["granted"].bool, closed(c["purpose"].str) {
                    MoreNote(text: "Hai dato il consenso, ma nella tabella è spento: la tua IA non può farlo.")
                    MoreButton(title: "Togli il consenso", style: .dangerGhost) { set(c["purpose"].str, false) }
                }
                else if c["renew"].bool { MoreNote(text: "Il testo è cambiato: per continuare serve di nuovo il tuo sì.") }
                else if blocked { MoreNote(text: read ? String(localized: "Prima accendi «\(consents.first { $0["purpose"].str == Self.needs[c["purpose"].str] }?["title"].str ?? "")».") : L10n.s("Prima leggi «Dove stanno i tuoi dati».")) }
            } }
        }
        }
        MoreNote(text: String(localized: "Riguarda: \(p["covers"].str)"))
        if p["erasing"].bool { MoreWarn(lead: "Cancellazione dal server in corso: ", strong: "si completa alla prossima sincronizzazione", tail: ". Sui tuoi dispositivi non cambia nulla.") }
        MoreNote(text: String(localized: "Versione \(p["version"].int ?? 1) dei testi."))
        let log = p["history"].array
        if !log.isEmpty {
            MoreCard(spacing: 12) {
                MoreRow(icon: "doc", title: "Le tue scelte", value: "\(log.count)", chevron: false) { history.toggle() }
                if history {
                    ForEach(Array(log.enumerated()), id: \.offset) { _, h in
                        MoreInfoRow(title: "\(title(h["purpose"].str, choices)): \(h["purpose"].str == "notice" ? L10n.s("letta") : h["granted"].bool ? L10n.s("dato") : L10n.s("tolto"))",
                                    detail: String(localized: "\(when(h)) · versione \(h["version"].int ?? 0) · impronta \(h["text_hash"].str.prefix(8))"))
                    }
                }
            }
        }
    }

    /// Un permesso in una riga: nome, stato e interruttore. Accenderlo apre prima il testo intero; vale solo dopo «Do il consenso».
    private func choice(_ c: J, blocked: Bool, read: Bool, _ all: [J]) -> some View {
        let id = c["purpose"].str, given = c["granted"].bool, off = closed(id)
        let need = Self.needs[id].flatMap { n in all.first { $0["purpose"].str == n } }
        let status = c["elsewhere"].bool ? L10n.s("L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.")
            : given && off ? L10n.s("Hai dato il consenso, ma nella tabella è spento: la tua IA non può farlo.")
            : given ? String(localized: "Dato il \(when(c))")
            : c["renew"].bool ? L10n.s("Il testo è cambiato: per continuare serve di nuovo il tuo sì.")
            : blocked && read ? String(localized: "Prima accendi «\(L10n.s(need?["title"].str ?? ""))».") : L10n.s("Non dato")
        return VStack(alignment: .leading, spacing: 0) {
            line(id, c["title"].str, status, open: opened.contains(id) || giving == id) {
                MoreSwitch(isOn: Binding(get: { given && !off }, set: { on in
                    if on { withAnimation(CraftMotion.standard) { giving = id }; AccessibilityNotification.Announcement(L10n.s("Leggi il testo, poi scegli.")).post() }
                    else { giving = nil; set(id, false) }
                }), label: c["title"].str).disabled(blocked)
            } more: {
                MoreBody(text: c["text"].str)
                if giving == id, !(given && !off), !blocked {
                    HStack(spacing: 12) {
                        MoreButton(title: "Do il consenso", style: .primary) { set(id, true); withAnimation(CraftMotion.standard) { giving = nil } }
                        MoreButton(title: "Non ora", style: .text) { withAnimation(CraftMotion.standard) { giving = nil } }
                    }
                }
            }
            if given, off { MoreButton(title: "Togli il consenso", style: .dangerGhost) { set(id, false) }.padding(.bottom, 10) }
        }
    }
    private func line<T: View, C: View>(_ id: String, _ title: String, _ status: String, open: Bool, @ViewBuilder trail: () -> T, @ViewBuilder more: () -> C) -> some View {
        let t = CraftTheme(dark: scheme == .dark)
        return VStack(alignment: .leading, spacing: 0) {
            MoreDivider()
            HStack(spacing: 14) {
                Button { withAnimation(CraftMotion.standard) { if open { opened.remove(id); if giving == id { giving = nil } } else { opened.insert(id) } } } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.s(title)).todayFont(15, .semibold).foregroundStyle(t.ink)
                            Text(verbatim: status).todayFont(13).foregroundStyle(t.sub)
                        }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(t.sub).rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
                    }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Leggi il testo: \(L10n.s(title))")).accessibilityValue("\(status), \(L10n.s(open ? "Aperto" : "Chiuso"))")
                trail()
            }.padding(.vertical, 7)
            if open { VStack(alignment: .leading, spacing: 0) { more() }.padding(.bottom, 14).transition(.opacity) }
        }
    }

    private func granted(_ purpose: String, in list: [J]) -> Bool { list.contains { $0["purpose"].str == purpose && $0["granted"].bool } }
    private func title(_ purpose: String, _ list: [J]) -> String { list.first { $0["purpose"].str == purpose }?["title"].str ?? purpose }
    private func when(_ x: J) -> String { MoreFmt.when(x["at"].str, now: core.today) }

    /// Sul Mac: il consenso c'è, ma la tabella dei permessi è spenta.
    private func closed(_ purpose: String) -> Bool {
        #if os(macOS)
        return AIPermits.asks(purpose).map { a in !a.contains { AIPermits(core: core).has($0.area, $0.op) } } ?? false
        #else
        return false
        #endif
    }

    private func set(_ purpose: String, _ on: Bool) {
        #if os(macOS)
        // La stessa scelta della tabella: cambiano insieme.
        if let asks = AIPermits.asks(purpose) {
            let p = AIPermits(core: core)
            if on { p.turnOn([asks[0]]) } else {
                asks.forEach { p.turnOff($0.area, $0.op) }
                if granted(purpose, in: core.get("privacy.get")["choices"].array) { core.perform("privacy.set", ["purpose": purpose, "granted": false]) }
            }
            return
        }
        #endif
        guard core.perform("privacy.set", ["purpose": purpose, "granted": on]) != nil else { return }
        // La scelta sul server vale subito: si parte, o si cancella, adesso.
        if ["server", "daily", "journal"].contains(purpose), sync.isLinked { Task { await sync.syncNow() } }
    }
}

/// Che cosa non parte da questo dispositivo perché manca un permesso, con il pulsante per darlo. In Sincronizzazione si dice
/// sempre; in Oggi solo se la persona non l'ha scelto: mai chiesto per pasti e allenamenti, un sì da ridare, o un sì dato solo su un
/// altro dispositivo.
struct SyncHeldNote: View {
    var today = false
    @ObservedObject private var sync = SyncModel.shared
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    static func list(_ sync: SyncModel, today: Bool) -> [J] {
        guard sync.isLinked else { return [] }
        return sync.link["held"].array.filter { !today || $0["renew"].bool || ($0["elsewhere"].bool || $0["purpose"].str == "daily") && !$0["revoked"].bool }
    }
    static func text(_ h: J) -> String {
        #if os(macOS)
        let mac = true
        #else
        let mac = false
        #endif
        switch h["purpose"].str {
        case "daily": return L10n.s(mac ? "Pasti e allenamenti non partono da questo Mac." : "Pasti e allenamenti non partono da questo iPhone.")
        case "journal": return L10n.s(mac ? "Il Diario non parte da questo Mac." : "Il Diario non parte da questo iPhone.")
        default:
            if mac { return CraftStore.noHealth ? L10n.s("Peso e misure non partono da questo Mac.") : L10n.s("Salute e misure del corpo non partono da questo Mac.") }
            return CraftStore.noHealth ? L10n.s("Peso e misure non partono da questo iPhone.") : L10n.s("Salute e misure del corpo non partono da questo iPhone.")
        }
    }
    static func why(_ list: [J]) -> String {
        if !list.isEmpty, list.allSatisfy({ $0["elsewhere"].bool }) { return L10n.s("L'hai acceso su un altro dispositivo. Per farlo valere anche qui, accendilo.") }
        // Motivi diversi in un avviso solo: si dice ciò che è vero per tutti.
        if list.contains(where: { $0["elsewhere"].bool }) { return L10n.s("Manca il tuo permesso.") }
        if list.contains(where: { $0["renew"].bool }) { return L10n.s("Il testo del permesso è cambiato: serve di nuovo il tuo sì.") }
        return L10n.s(list.allSatisfy { $0["revoked"].bool } ? "Hai tolto il permesso. Puoi ridarlo quando vuoi." : "Manca il tuo permesso.")
    }

    var body: some View {
        let list = Self.list(sync, today: today)
        if !list.isEmpty {
            let t = CraftTheme(dark: scheme == .dark), shape = RoundedRectangle(cornerRadius: 16)
            HStack(alignment: .top, spacing: 10) {
                CraftIcon(name: "alert", size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, h in Text(Self.text(h)).deskType(.body, .semibold) }
                    Text(Self.why(list)).deskType(.note).foregroundStyle(t.sub)
                    Button("Apri i permessi") { router.open("consensi", area: .more) }.buttonStyle(.deskLink).fixedSize()
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.surface, in: shape).overlay(shape.strokeBorder(t.ink, lineWidth: 1.5)).accessibilityElement(children: .contain)
        }
    }
}

/// La sincronizzazione è ferma: che cosa è successo, da quando, che cosa fare (`SyncModel.trouble`). In Oggi porta a Sincronizzazione.
struct SyncStopNote: View {
    var today = false
    @ObservedObject private var sync = SyncModel.shared
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let s = today ? sync.troubleForToday : sync.trouble {
            let t = CraftTheme(dark: scheme == .dark), shape = RoundedRectangle(cornerRadius: 16)
            HStack(alignment: .top, spacing: 10) {
                CraftIcon(name: "alert", size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).deskType(.body, .semibold)
                    if let since = s.sinceText(now: Date()) { Text(since).deskType(.note).foregroundStyle(t.sub) }
                    Text(L10n.s(s.todo)).deskType(.note).foregroundStyle(t.sub)
                    if today {
                        Button("Apri Sincronizzazione") { router.open("sync", area: .more) }.buttonStyle(.deskLink).fixedSize()
                    } else {
                        #if os(iOS)
                        if s.rejected { Button("Usa un codice nuovo") { router.open("sync-unisciti", area: .more) }.buttonStyle(.deskLink).fixedSize() }
                        #endif
                    }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.surface, in: shape).overlay(shape.strokeBorder(t.ink, lineWidth: 1.5)).accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Cancellazione chiesta da un altro dispositivo

/// Una richiesta arrivata con la sincronizzazione non cancella da sola: decide la persona, qui. Sta sulla radice di iPhone e Mac;
/// se in quel momento c'è una scheda aperta, la stessa scelta resta in Permessi e informativa.
struct EraseAsked: ViewModifier {
    @ObservedObject private var core = CoreStore.shared

    static func pending(_ core: CoreStore) -> Bool { core.openError == nil && core.get("sync.erase.asked")["asked"].bool }

    static func answer(_ yes: Bool, _ core: CoreStore) {
        if yes { MoreData.eraseAsked(core) } else { core.perform("sync.erase.refuse") }
    }

    func body(content: Content) -> some View {
        content.background {
            Color.clear.alert("Cancellare tutto anche qui?", isPresented: Binding(get: { Self.pending(core) }, set: { _ in })) {
                Button("Cancella tutto qui", role: .destructive) { Self.answer(true, core) }
                Button("Tieni i dati", role: .cancel) { Self.answer(false, core) }
            } message: { Text("Un altro dispositivo collegato ha chiesto di cancellare tutti i tuoi dati. Se non sei stato tu, tieni i dati e controlla i dispositivi collegati in Sincronizzazione.") }
        }
    }
}

// MARK: - Eliminato dalla tua IA

struct MoreTrashScreen: View {
    var body: some View { MorePage(title: "Eliminato dalla tua IA") { MoreTrashBody() } }
}

struct MoreTrashBody: View {
    @EnvironmentObject private var core: CoreStore
    @State private var emptying = false

    var body: some View {
        let list = core.get("trash.list").array
        if list.isEmpty {
            MoreCard(pad: true, spacing: 0) {
                Text("Niente da recuperare").todayFont(17, .semibold)
                MoreBody(text: "Quando la tua IA elimina qualcosa, lo trovi qui e puoi ripristinarlo.")
            }
        } else {
            MoreCard(spacing: 0) {
                ForEach(list) { t in
                    MoreRow(icon: t["area"].str == "nutrition" ? "food" : t["area"].str == "health" ? "health" : "train", area: t["area"].str == "nutrition" ? .food : t["area"].str == "health" ? .health : .train, title: t["title"].str,
                            detail: "\(t["what"].str) · \(MoreFmt.when(t["at"].str, now: core.today)) · \(t["client"].str)", value: "Ripristina", chevron: false) {
                        _ = core.perform("trash.restore", ["id": t["id"].int ?? 0])
                    }
                }
            }
            MoreNote(text: "Ripristinare una voce la riporta su tutti i dispositivi collegati.")
            if list.contains(where: { $0["cmd"].str == "health.documents.delete" }) { MoreNote(text: "Gli accessi a un documento eliminato restano revocati anche se lo ripristini.") }
            MoreButton(title: "Svuota", style: .danger) { emptying = true }
                .alert("Eliminare per sempre?", isPresented: $emptying) {
                    Button("Elimina", role: .destructive) { empty() }
                    Button("Annulla", role: .cancel) {}
                } message: { Text("Queste voci non si potranno più recuperare.") }
        }
    }

    /// Solo adesso si tolgono i file di documenti e foto: finché si potevano ripristinare servivano.
    private func empty() {
        guard let r = core.perform("trash.empty") else { return }
        Self.removeFiles(r)
        NotificationCenter.default.post(name: .trashEmptied, object: nil)
    }
    static func removeFiles(_ r: J) {
        r["documents"].array.forEach { HealthFiles.delete($0.string) }
        if let root = AreaDocFiles.folder() { r["area_docs"].array.forEach { if let n = DataFiles.safeName($0.string) { FileKeeper.remove(root.appendingPathComponent(n)) } } }
        r["photos"].array.forEach { if let path = $0.string, !path.contains("..") { LibPhotoStore.remove(path) } }
    }
}

extension Notification.Name { static let trashEmptied = Notification.Name("wellcraft.trash.emptied") }

/// La cartella dei documenti di Allenamento e Nutrizione, accanto all'archivio aperto (anche quello di prova).
@MainActor enum AreaDocFiles {
    static func folder(_ core: CoreStore = .shared) -> URL? {
        core.openedPath.hasPrefix("/") ? URL(fileURLWithPath: core.openedPath).deletingLastPathComponent().appendingPathComponent(DataFiles.documents, isDirectory: true) : nil
    }
}

// MARK: - Registro della tua IA

/// Tutto ciò che la tua IA ha fatto, in un elenco solo: le chiamate e, per Salute e corpo, la voce che ha scritto.
/// Le righe hanno la forma del registro (`at`, `client`, `command`, `summary`); `undo` c'è quando la modifica si può ancora annullare.
@MainActor enum AILog {
    /// Comandi che lasciano una voce annotata: la riga della voce prende il posto della chiamata.
    private static let noted = ["health.", "mind.", "training.body.", "training.photos.", "nutrition.steps.", "nutrition.weight_goals."]

    static func rows(_ core: CoreStore, calls: [J]? = nil) -> [J] {
        let calls = (calls ?? core.get("settings.mcp_log.list").array).filter { MoreMCPScreen.isMCP($0) }
        let changes = core.get("health.ai.list", ["all": true, "limit": 500]).array
        let seen = Set(changes.flatMap { c in near(c["at"].str).map { $0 + "|" + c["client"].str } })
        let kept = calls.filter { l in
            !(l["summary"].str.split(separator: ":").first == "Modifica" && noted.contains { l["command"].str.hasPrefix($0) } && seen.contains(l["at"].str + "|" + l["client"].str))
        }
        let written = changes.map { c -> J in
            let what = L10n.s(c["what"].str), title = c["title"].str
            var row: [String: Any] = ["id": -(c["id"].int ?? 0), "at": c["at"].str, "client": c["client"].str, "command": c["new"].bool ? String(localized: "\(what): aggiunta") : String(localized: "\(what): modifica"), "summary": ["Modifica", title].joined(separator: ": "), "title": title, "new": c["new"].bool]
            if c["undoable"].bool { row["undo"] = c["id"].int }
            return J(row)
        }
        return (kept + written).sorted { $0["at"].str > $1["at"].str }
    }
    /// La chiamata si annota appena dopo la voce: lo stesso secondo o i due seguenti.
    private static func near(_ at: String) -> [String] {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let d = f.date(from: at) else { return [at] }
        return (0...2).map { f.string(from: d.addingTimeInterval(Double($0))) }
    }
}

/// «Annulla» su una modifica della tua IA, con la domanda prima.
struct AIUndoButton: View {
    let row: J
    @EnvironmentObject private var core: CoreStore
    @State private var asking = false
    var body: some View {
        if let id = row["undo"].int {
            Button("undo.action") { asking = true }.accessibilityLabel(String(localized: "Annulla: \(row["title"].str)"))
                .alert("Annullare questa modifica?", isPresented: $asking) {
                    Button("Annulla la modifica", role: .destructive) { _ = core.perform("health.ai.undo", ["id": id]) }
                    Button("Lascia com'è", role: .cancel) {}
                } message: { Text(row["new"].bool ? "La voce scritta dalla tua IA si toglie." : "La voce torna com'era prima che la tua IA la cambiasse.") }
        }
    }
}

/// In fondo al dettaglio di una voce di Salute: chi l'ha scritta.
struct AIHealthMark: View {
    let tbl: String
    let id: Int?
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if let id, core.get("health.ai.list", ["all": true]).array.contains(where: { $0["tbl"].str == tbl && $0["row_id"].int == id }) {
            Text("Scritto dalla tua IA").todayFont(13)
                .foregroundStyle(CraftTheme(dark: scheme == .dark).sub).padding(.horizontal, 5).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
