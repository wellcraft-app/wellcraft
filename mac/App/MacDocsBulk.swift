#if os(macOS)
import SwiftUI

// «Importa documenti»: tanti file, una schermata. A sinistra l'elenco, a destra l'originale e ciò che se ne è copiato.
// Niente passaggi, niente finestre sopra, nessun «Conferma tutti»: ogni documento si guarda e si conferma con un tocco solo.

struct MacDocsBulk: View {
    let area: CraftArea
    let close: () -> Void
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var queue = DocQueue.shared
    @ObservedObject private var ai = Assistant.shared
    @Environment(\.colorScheme) private var scheme
    @State private var chosen: Int?
    @State private var over = false
    @State private var width: CGFloat = 0
    @State private var undoing: J?
    @State private var watched: URL?
    #if WC_REFERTI
    @AppStorage(LabRead.key) private var trial = false
    #endif

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), list = queue.list(area, core)
        let left = list.filter { $0["state"].str != "done" }, narrow = width > 0 && width < 820
        let now = list.first { $0["id"].int == chosen } ?? (narrow ? nil : left.first { $0["state"].str == "ready" } ?? left.first)
        VStack(alignment: .leading, spacing: 14) {
            head(list, left, t)
            if left.contains(where: { $0["state"].str == "ready" && !$0["read_by"].str.isEmpty }) { DocNoticeView(text: notice) }
            ForEach(queue.refused, id: \.self) { Text(verbatim: $0).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            if list.isEmpty { empty(t) }
            else if left.isEmpty { finished(t) }
            else {
                HStack(alignment: .top, spacing: 14) {
                    if !narrow || now == nil { rows(list, now, t).frame(width: narrow ? nil : 270).frame(maxWidth: narrow ? .infinity : nil) }
                    if let now {
                        DocCheck(doc: now, area: area, wide: width > 1080, back: narrow ? { chosen = nil } : nil, read: canRead ? { queue.read(area, ai: ai, core: core, only: now["id"].int) } : nil) { done(now, $0) }
                            .id("\(now["id"].int ?? 0)-\(now["state"].str)").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay { if over { RoundedRectangle(cornerRadius: 22).strokeBorder(t.accent(area), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).padding(10).allowsHitTesting(false) } }
        .onDrop(of: HealthDrop.types + [.zip], isTargeted: $over) { items in HealthDrop.read(items) { u, temporary in queue.take([u], area: area, core: core, temporary: temporary) } }
        .onAppear {
            queue.resume(area, core); watched = DocFolder.url(area)
            DocFolder.bring(area, core)
        }
        .alert("Annullare l’importazione?", isPresented: Binding(get: { undoing != nil }, set: { if !$0 { undoing = nil } }), presenting: undoing) { _ in
            Button("Annulla importazione", role: .destructive) { queue.undo(area, core); chosen = nil }
            Button("Non ora", role: .cancel) {}
        } message: { r in
            Text(verbatim: undoWords(r))
        }
    }
    private var canRead: Bool { DocQueue.reads(area, ai, core) }
    private var notice: String {
        #if WC_REFERTI
        if area == .health { return DocNotice.values }
        #endif
        return DocNotice.text
    }

    // MARK: In cima

    private func head(_ list: [J], _ left: [J], _ t: CraftTheme) -> some View {
        let waiting = left.filter { ["new", "failed"].contains($0["state"].str) }, plain = left.filter { $0["state"].str == "new" && $0["id"].int != queue.halfway && (area != .health || !$0["date"].str.isEmpty) }
        let busy = queue.reading != nil && queue.area == area
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Importa documenti").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
                    if !list.isEmpty { Text(verbatim: count(list, left)).deskType(.note).foregroundStyle(t.sub).monospacedDigit() }
                }
                Spacer(minLength: 8)
                if !list.isEmpty, !left.isEmpty {
                    if busy { ProgressView().controlSize(.small); Button("Ferma") { queue.stop() }.buttonStyle(.desk) }
                    else if canRead, !waiting.isEmpty { Button("Riordina con la tua IA") { queue.read(area, ai: ai, core: core) }.buttonStyle(.deskPrimary) }
                    if !busy, !plain.isEmpty { Button(plain.count == 1 ? L10n.s("Aggiungi 1 documento così com’è") : String(localized: "Aggiungi \(plain.count) documenti così come sono")) { keepPlain(plain) }.buttonStyle(.desk) }
                }
                Menu {
                    Button("Aggiungi file…", action: browse)
                    if let watched { Button("Non guardare più «\(watched.lastPathComponent)»") { DocFolder.set(nil, area); self.watched = nil } } else { Button("Guarda una cartella…", action: watch) }
                    if !list.isEmpty { Divider(); Button("Annulla importazione…", role: .destructive, action: askUndo) }
                } label: { Text("Altro") }.fixedSize()
                Button("Chiudi", action: close).deskCancel()
            }
            if !waiting.isEmpty, !busy { note(t) }
            #if WC_REFERTI
            if area == .health { Toggle(isOn: $trial) { Text(verbatim: LabRead.said("Prova: la tua IA legge i referti", "Trial: your AI reads the reports")) }.toggleStyle(DeskSwitch()).frame(maxWidth: 420).onChange(of: trial) { _, on in if !on { queue.stop() } } }
            #endif
        }
    }
    @ViewBuilder private func note(_ t: CraftTheme) -> some View {
        if canRead, let kind = ai.kind {
            Text(kind == .claude ? "I documenti che fai riordinare arrivano ad Anthropic, col tuo abbonamento." : "I documenti che fai riordinare arrivano a OpenAI, col tuo abbonamento.").deskType(.note).foregroundStyle(t.sub)
        } else if area == .health { Text("Controlla nome, tipo e data di ogni documento. Ciò che non si capisce dal file resta vuoto.").deskType(.note).foregroundStyle(t.sub) }
    }
    private func count(_ list: [J], _ left: [J]) -> String {
        let ready = left.filter { $0["state"].str == "ready" }.count
        var out = [list.count == 1 ? L10n.s("1 documento") : String(localized: "\(list.count) documenti")]
        if ready > 0 { out.append(String(localized: "\(ready) da controllare")) }
        if list.count > left.count { out.append(String(localized: "\(list.count - left.count) fatti")) }
        return out.joined(separator: " · ")
    }

    // MARK: L'elenco

    private func rows(_ list: [J], _ now: J?, _ t: CraftTheme) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(list) { d in
                    let on = d["id"].int == now?["id"].int, s = state(d), under = "\(Self.which(d)) · \(s.words)"
                    Button { withAnimation(DeskMotion.pop) { chosen = d["id"].int } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if queue.reading == d["id"].int { ProgressView().controlSize(.small).frame(width: 18) } else { Image(systemName: s.icon).frame(width: 18).accessibilityHidden(true) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: d["title"].str).deskType(.body, .medium).lineLimit(2).multilineTextAlignment(.leading)
                                Text(verbatim: under).deskType(.note).foregroundStyle(on ? AnyShapeStyle(TrainingWeekStrip.onAccent(t)) : AnyShapeStyle(t.sub)).lineLimit(2).multilineTextAlignment(.leading)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .foregroundStyle(on ? TrainingWeekStrip.onAccent(t) : t.ink).padding(.horizontal, 12).padding(.vertical, 9)
                        .background(on ? t.accent(area) : .clear, in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
                    }.buttonStyle(CraftPressStyle(scale: 1)).disabled(d["state"].str == "done").accessibilityLabel(Text(verbatim: "\(d["title"].str), \(under)")).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(8)
        }.deskPanel()
    }
    /// Più documenti possono avere lo stesso nome: li distingue la data letta o, se manca, il file da cui vengono.
    private static func which(_ d: J) -> String { d["date"].str.isEmpty ? d["original"].str : HealthFmt.short(d["date"].str) }
    private func state(_ d: J) -> (icon: String, words: String) {
        switch d["state"].str {
        case "done": return ("checkmark", L10n.s("Controllato"))
        case "reading": return ("hourglass", L10n.s("Sta leggendo…"))
        case "ready": return ("eye", L10n.s("Da controllare"))
        case "failed": return ("exclamationmark.circle", String(localized: "Non riuscito: \(L10n.s(d["trouble"].str))"))
        default: return (AreaDocs.icon(d), d["date"].str.isEmpty && area == .health ? L10n.s("Manca la data") : L10n.s("In attesa"))
        }
    }

    // MARK: Vuoto e finito

    private func empty(_ t: CraftTheme) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.down.on.square").font(.system(size: 28)).foregroundStyle(t.accent(area)).accessibilityHidden(true)
            Text("Trascina qui i tuoi documenti").deskType(.big, .semibold)
            Text(L10n.s(area == .health ? "PDF, foto o uno ZIP, anche tanti insieme. Gli originali restano dove sono." : "PDF, foto, testi o uno ZIP, anche tanti insieme. Gli originali restano dove sono.")).deskType(.body).foregroundStyle(t.sub).multilineTextAlignment(.center)
            Button("Scegli i file…", action: browse).buttonStyle(.deskPrimary)
        }.frame(maxWidth: 440).padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).deskPanel()
    }
    /// Che cosa è entrato davvero: si conta sull'archivio, così il conto torna anche dopo un'uscita a metà.
    private var tally: (docs: Int, values: Int, empty: Int, twins: Int) {
        let done = queue.list(area, core).filter { $0["state"].str == "done" }, ids = Set(done.compactMap { $0["doc_id"].int })
        let blank = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let values = area == .health ? core.get("labs.list").array.filter { $0["source"].str == "ai" && ids.contains($0["document_id"].int ?? 0) }.count : 0
        return (done.count, values, area == .health ? done.flatMap { $0["items"].array }.filter { blank($0["name"].str) || blank($0["value_text"].str) }.count : 0, done.flatMap { $0["items"].array }.filter { $0["twin"].bool }.count)
    }
    private func finished(_ t: CraftTheme) -> some View {
        let tally = tally
        return VStack(spacing: 12) {
            Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(t.accent(area)).accessibilityHidden(true)
            Text(tally.docs == 1 ? L10n.s("1 documento aggiunto") : String(localized: "\(tally.docs) documenti aggiunti")).deskType(.big, .semibold)
            if area == .health, tally.values > 0 { Text(tally.values == 1 ? L10n.s("1 valore è negli esami del sangue.") : String(localized: "\(tally.values) valori sono negli esami del sangue.")).deskType(.body).foregroundStyle(t.sub) }
            if tally.twins > 0 { Text(tally.twins == 1 ? L10n.s("1 valore era già registrato: non è stato scritto due volte.") : String(localized: "\(tally.twins) valori erano già registrati: non sono stati scritti due volte.")).deskType(.body).foregroundStyle(t.sub) }
            if tally.empty > 0 { Text(tally.empty == 1 ? L10n.s("1 riga vuota è rimasta fuori.") : String(localized: "\(tally.empty) righe vuote sono rimaste fuori.")).deskType(.body).foregroundStyle(t.sub) }
            HStack(spacing: 10) {
                Button("Annulla importazione…", action: askUndo).buttonStyle(.desk)
                Button("Fatto") { queue.finish(area); close() }.buttonStyle(.deskPrimary)
            }
        }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity).deskPanel()
    }

    // MARK: Azioni

    private func done(_ d: J, _ r: J) {
        let next = queue.list(area, core).first { $0["state"].str == "ready" }
        withAnimation(DeskMotion.pop) { chosen = next?["id"].int }
        AccessibilityNotification.Announcement(String(localized: "«\(d["title"].str)» è fra i documenti")).post()
    }
    /// Senza IA non c'è niente di copiato da controllare: entrano i file com'erano, con il nome e la data che si vedono.
    private func keepPlain(_ all: [J]) { for d in all { _ = queue.check(d["id"].int ?? 0, core) }; chosen = queue.halfway }
    private func browse() {
        let p = NSOpenPanel(); p.allowedContentTypes = (area == .health ? [.pdf, .image] : AreaDocs.types) + [.zip]; p.allowsMultipleSelection = true
        if p.runModal() == .OK { queue.take(p.urls, area: area, core: core) }
    }
    private func watch() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = L10n.s("Guarda questa cartella")
        guard p.runModal() == .OK, let u = p.url else { return }
        DocFolder.set(u, area); watched = u; DocFolder.bring(area, core)
    }
    private func askUndo() {
        var docs = 0, values = 0, kept = 0
        for b in Set(queue.list(area, core).map { $0["batch"].str }) { let r = core.perform("labs.queue.undo", ["batch": b, "preview": true]) ?? J(nil); docs += r["docs"].int ?? 0; values += r["values"].int ?? 0; kept += r["kept"].int ?? 0 }
        undoing = J(["docs": docs, "values": values, "kept": kept])
    }
    private func undoWords(_ r: J) -> String {
        let d = r["docs"].int ?? 0, v = r["values"].int ?? 0, kept = r["kept"].int ?? 0
        var out = [d == 0 ? L10n.s("I file in attesa escono da WellCraft.") : d == 1 ? L10n.s("Esce da WellCraft anche 1 documento già aggiunto.") : String(localized: "Escono da WellCraft anche \(d) documenti già aggiunti.")]
        if v > 0 { out.append(v == 1 ? L10n.s("Con lui 1 valore negli esami.") : String(localized: "Con loro \(v) valori negli esami.")) }
        // Aggiunti con una versione di prima, che non teneva il segno per riconoscerli: non si elimina ciò di cui non si è certi.
        if kept > 0 { out.append(kept == 1 ? L10n.s("1 documento già aggiunto resta fra i documenti: non è certo che sia di questa importazione. Se non ti serve, eliminalo da lì.") : String(localized: "\(kept) documenti già aggiunti restano fra i documenti: non è certo che siano di questa importazione. Se non ti servono, eliminali da lì.")) }
        out.append(L10n.s("Gli originali restano dove sono."))
        return out.joined(separator: " ")
    }
}

/// Il richiamo nelle pagine: c'è qualcosa a metà, e si riprende da lì.
struct DocsWaiting: View {
    static func count(_ a: CraftArea, _ core: CoreStore) -> Int { core.get("labs.queue.list", ["area": a.rawValue]).array.filter { $0["state"].str != "done" }.count }
    let area: CraftArea
    let open: () -> Void
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), n = Self.count(area, core)
        if n > 0 {
            HStack(spacing: 10) {
                Text(n == 1 ? L10n.s("Hai 1 documento in attesa.") : String(localized: "Hai \(n) documenti in attesa.")).deskType(.body)
                Spacer(minLength: 8)
                Button("Riprendi", action: open).buttonStyle(.desk).accessibilityLabel("Riprendi l’importazione")
            }.padding(12).background(t.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - Un documento da controllare

private struct DocCheck: View {
    let doc: J
    let area: CraftArea
    let wide: Bool
    var back: (() -> Void)?
    var read: (() -> Void)?
    let done: (J) -> Void
    @EnvironmentObject private var core: CoreStore
    @ObservedObject private var queue = DocQueue.shared
    @Environment(\.colorScheme) private var scheme
    @State private var title = ""
    @State private var kind = ""
    @State private var date = ""
    @State private var author = ""
    @State private var text = ""
    @State private var values: [DocValue] = []
    @State private var loaded = false
    @State private var original = true
    @State private var editing = false
    @FocusState private var focus: UUID?
    private let kinds = ["Referto", "Esame", "Prescrizione", "Certificato", "Vaccino", "Fattura", "Altro"]
    private var id: Int { doc["id"].int ?? 0 }
    private var copied: Bool { doc["state"].str == "ready" && !doc["read_by"].str.isEmpty }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), file = DocQueue.file(doc, area, core), busy = queue.reading == id
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if let back { Button(action: back) { Label("Tutti i documenti", systemImage: "chevron.left") }.buttonStyle(.deskLink) }
                Spacer(minLength: 0)
                if !wide { DeskSegment(selection: $original, options: [(true, "Originale"), (false, copied ? "Da controllare" : "Dati")]).accessibilityLabel("Che cosa vedi") }
            }
            HStack(alignment: .top, spacing: 14) {
                if wide || original {
                    Group { if let file { MacDocFile(url: file, title: doc["title"].str) } else { DeskEmpty(text: "Il file non è su questo Mac.").padding(18) } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).deskPanel().accessibilityLabel("Originale")
                }
                if wide || !original { form(t, busy).frame(width: wide ? 460 : nil).frame(maxWidth: wide ? nil : .infinity, maxHeight: .infinity).deskPanel() }
            }
        }
        .onAppear(perform: load).onDisappear { if queue.halfway == id { queue.halfway = nil } }
        .onChange(of: [title, kind, date, author, text] + values.map { "\($0.name)|\($0.value)|\($0.unit)|\($0.date)|\($0.choice)" }) { _, _ in store() }
    }

    private func form(_ t: CraftTheme, _ busy: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if doc["state"].str == "failed" || copied && !doc["trouble"].str.isEmpty { Text(verbatim: L10n.s(doc["trouble"].str)).deskType(.body, .medium).fixedSize(horizontal: false, vertical: true) }
                    // I dati del documento in due righe: ciò che si controlla, i valori, si vede senza scorrere.
                    HStack(alignment: .top, spacing: 12) {
                        field("Nome", $title)
                        field("Data", $date, prompt: "gg/mm/aaaa").frame(width: 130)
                    }
                    if !date.isEmpty, DocDate.iso(date) == nil { Text("Scrivila come 09/06/2026. Non può essere nel futuro.").deskType(.note).fixedSize(horizontal: false, vertical: true) }
                    else if date.isEmpty { Text(L10n.s(area == .health ? "Nel file non si capisce: scrivila guardando l’originale." : "Facoltativa.")).deskType(.note).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }
                    HStack(alignment: .top, spacing: 12) {
                        if area == .health {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Tipo").deskType(.note).foregroundStyle(t.sub)
                                DeskPick { Picker("Tipo", selection: $kind) { Text("Da scegliere").tag(""); ForEach(kinds, id: \.self) { Text(L10n.kind($0)).tag($0) } } }.fixedSize()
                            }
                        }
                        field(area == .health ? "Struttura" : "Chi l'ha scritto", $author, prompt: "Facoltativo")
                    }
                    if area == .health, copied { table(t) } else if area != .health, copied { draft(t) }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(busy)
            DeskLine()
            HStack(spacing: 10) {
                Button("Togli", role: .destructive) { queue.drop(id, area, core); back?() }.buttonStyle(.deskLink).disabled(busy).accessibilityLabel(Text("Togli dall’elenco, \(doc["title"].str)"))
                if let read, !busy { Button(L10n.s(copied ? "Rileggi" : "Riordina")) { read() }.buttonStyle(.desk).disabled(queue.reading != nil) }
                Spacer(minLength: 8)
                if busy { ProgressView().controlSize(.small); Text("Sta leggendo…").deskType(.note) }
                else { Button(copied ? DocNotice.confirm : L10n.s("Aggiungi")) { if store(), let r = queue.check(id, core) { done(r) } }.buttonStyle(.deskPrimary).disabled(!ready) }
            }.padding(14)
        }
    }
    private var ready: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty && (date.isEmpty ? area != .health : DocDate.iso(date) != nil) }
    private func field(_ name: String, _ text: Binding<String>, prompt: String = "") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.s(name)).deskType(.note).foregroundStyle(DeskSub())
            TextField(L10n.s(name), text: text, prompt: Text(L10n.s(prompt))).textFieldStyle(DeskFieldStyle()).accessibilityLabel(Text(L10n.s(name)))
        }
    }

    /// I valori come sono stati copiati. Una cella vuota è una cella che non si legge: si scrive guardando l'originale, oppure resta fuori.
    private func table(_ t: CraftTheme) -> some View {
        let dated = values.contains { !$0.date.isEmpty }, empty = values.filter(\.empty).count
        return VStack(alignment: .leading, spacing: 8) {
            Text("Valori").deskType(.body, .semibold).accessibilityAddTraits(.isHeader)
            if values.isEmpty { Text("In questo documento non ho trovato valori.").deskType(.note).foregroundStyle(t.sub) }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                if !values.isEmpty { GridRow { ForEach(["Esame", "Valore", "Unità"] + (dated ? ["Data"] : []), id: \.self) { Text(L10n.s($0)).deskType(.note).foregroundStyle(t.sub) }; Text(verbatim: "") } }
                ForEach($values) { $v in
                    GridRow {
                        cell("Esame", $v.name, v, t).focused($focus, equals: v.id)
                        cell("Valore", $v.value, v, t).frame(width: 112)
                        cell("Unità", $v.unit, v, t).frame(width: 78)
                        if dated { cell("Data", Binding(get: { DocDate.shown(v.date) }, set: { v.date = DocDate.iso($0) ?? $0 }), v, t).frame(width: 104) }
                        Button { values.removeAll { $0.id == v.id } } label: { CraftIcon(name: "x", size: 13) }.buttonStyle(.deskIcon).accessibilityLabel(Text("Togli la riga, \(v.name)"))
                    }
                    LabAsk(name: v.name, value: v.value, choice: $v.choice).gridCellColumns(dated ? 5 : 4).gridCellUnsizedAxes(.horizontal)
                }
            }
            if empty > 0 { Text(empty == 1 ? L10n.s("1 riga non si legge per intero: scrivila guardando l’originale. Se resta vuota, non entra.") : String(localized: "\(empty) righe non si leggono per intero: scrivile guardando l’originale. Se restano vuote, non entrano.")).deskType(.note).fixedSize(horizontal: false, vertical: true) }
            LabAsk.note(values.contains { !$0.empty && LabAsk.doubtful($0.value) && $0.choice.isEmpty })
            Button("Aggiungi una riga") { let v = DocValue(); values.append(v); focus = v.id }.buttonStyle(.deskLink).disabled(values.count >= 300)
        }
    }
    private func cell(_ name: String, _ text: Binding<String>, _ v: DocValue, _ t: CraftTheme) -> some View {
        let missing = text.wrappedValue.isEmpty && v.read != nil && name != "Unità" && name != "Data"
        return TextField(L10n.s(name), text: text, prompt: Text(L10n.s(missing ? "Non si legge" : ""))).textFieldStyle(DeskFieldStyle())
            .overlay { if missing { RoundedRectangle(cornerRadius: 12).strokeBorder(t.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) } }
            .accessibilityLabel(Text(verbatim: v.name.isEmpty || name == "Esame" ? L10n.s(name) : "\(L10n.s(name)), \(v.name)")).accessibilityHint(missing ? L10n.s("Non si legge") : "")
    }
    /// Il testo riordinato, da correggere accanto all'originale. I punti illeggibili si elencano sopra, con la loro riga.
    private func draft(_ t: CraftTheme) -> some View {
        let holes = DocTable.holes(text)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Testo riordinato").deskType(.body, .semibold).accessibilityAddTraits(.isHeader); Spacer(minLength: 8)
                Button(L10n.s(editing ? "Fine" : "Modifica")) { editing.toggle() }.buttonStyle(.deskLink).accessibilityLabel(L10n.s(editing ? "Fine" : "Modifica il testo"))
            }
            if !holes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: DocNotice.unread(holes.count)).deskType(.note, .semibold)
                    ForEach(Array(holes.prefix(6).enumerated()), id: \.offset) { Text(verbatim: $0.element).deskType(.note).fixedSize(horizontal: false, vertical: true) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.ink, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
            }
            if editing {
                TextEditor(text: $text).font(.system(size: 14)).lineSpacing(3).scrollContentBackground(.hidden).padding(10).frame(minHeight: 320)
                    .background(t.background, in: RoundedRectangle(cornerRadius: 14)).accessibilityLabel("Testo riordinato")
            } else { DocSheet(text: text) }
        }
    }

    private func load() {
        guard !loaded else { return }
        title = doc["title"].str; kind = doc["kind"].str; date = DocDate.shown(doc["date"].str); author = doc["author"].str; text = doc["text"].str
        values = doc["items"].array.map(DocValue.init); original = !copied; loaded = true
    }
    /// Ogni correzione si tiene subito: chi esce a metà riprende da qui.
    /// Falso se non si è salvata: allora non si conferma.
    @discardableResult private func store() -> Bool {
        guard loaded, doc["state"].str != "reading", queue.reading != id else { return false }
        var a: [String: Any] = ["id": id, "kind": kind, "author": author]
        // Vuota si toglie; scritta a metà non è una data: resta quella di prima finché non è intera.
        if let d = DocDate.written(date) { a["date"] = d; if queue.halfway == id { queue.halfway = nil } } else { queue.halfway = id }
        if !title.trimmingCharacters(in: .whitespaces).isEmpty { a["title"] = title }
        if copied { if area == .health { a["items"] = values.map(\.json) } else { a["text"] = text } }
        return core.perform("labs.queue.set", a) != nil
    }
}
#endif
