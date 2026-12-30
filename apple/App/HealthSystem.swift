import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import UserNotifications
#if canImport(UIKit)
import UIKit
typealias HealthPlatformImage = UIImage
#else
import AppKit
typealias HealthPlatformImage = NSImage
#endif

// Funzioni di sistema dell'area Salute: file dei documenti, condivisione, PDF, promemoria locali.

// MARK: - File dei documenti

/// I file importati stanno in Application Support/WellCraft/Salute/Documenti. Nel nucleo si salva solo il nome
/// relativo: il percorso assoluto cambia da un'installazione all'altra.
enum HealthFiles {
    enum Failure: LocalizedError {
        case unreadable, notSupported
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Non riesco a leggere il file. Riprova, oppure scegli un altro file."
            case .notSupported: return "Il file non è un PDF né un'immagine."
            }
        }
    }

    static var directory: URL {
        let base = CraftLaunch.dataFolder.appendingPathComponent("Salute", isDirectory: true)
            .appendingPathComponent("Documenti", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func url(_ name: String?) -> URL? {
        guard let name = DataFiles.safeName(name) else { return nil }
        let u = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    static func type(forExtension ext: String) -> String? {
        let e = ext.lowercased()
        if e == "pdf" { return "pdf" }
        if ["png", "jpg", "jpeg", "heic", "heif", "gif", "tif", "tiff", "webp"].contains(e) { return "image" }
        return nil
    }

    /// Copia un file scelto dall'utente nella cartella dei documenti (protetto finché il telefono è bloccato).
    static func importFile(at source: URL) throws -> (name: String, type: String, original: String) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let t = type(forExtension: source.pathExtension) else { throw Failure.notSupported }
        let name = UUID().uuidString + "." + source.pathExtension.lowercased()
        let dest = directory.appendingPathComponent(name)
        do { try FileManager.default.copyItem(at: source, to: dest) } catch { throw Failure.unreadable }
        ImageClean.clean(fileAt: dest)
        protect(dest)
        return (name, t, source.deletingPathExtension().lastPathComponent)
    }

    static func write(_ data: Data, ext: String) throws -> (name: String, type: String) {
        guard let t = type(forExtension: ext) else { throw Failure.notSupported }
        let name = UUID().uuidString + "." + ext.lowercased()
        let dest = directory.appendingPathComponent(name)
        do { try data.write(to: dest, options: .atomic) } catch { throw Failure.unreadable }
        ImageClean.clean(fileAt: dest)
        protect(dest)
        return (name, t)
    }

    static func delete(_ name: String?) {
        guard let name = DataFiles.safeName(name) else { return }
        FileKeeper.remove(directory.appendingPathComponent(name))
    }

    static func protect(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }

    /// Prima pagina o immagine, per l'anteprima nella scheda.
    static func thumbnail(_ url: URL, type: String?) -> Image? {
        let img: HealthPlatformImage?
        if type == "pdf" {
            img = PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 440, height: 520), for: .mediaBox)
        } else {
            img = HealthPlatformImage(contentsOfFile: url.path)
        }
        guard let img else { return nil }
        #if canImport(UIKit)
        return Image(uiImage: img)
        #else
        return Image(nsImage: img)
        #endif
    }

    static func pageCount(_ url: URL) -> Int? { PDFDocument(url: url)?.pageCount }

    /// «PDF · 1 pagina», «Immagine».
    static func description(_ url: URL?, type: String?) -> String {
        guard let url else { return type == "pdf" ? "PDF" : type == "image" ? L10n.s("Immagine") : L10n.s("Senza file") }
        if type == "pdf", let n = pageCount(url) { return String(localized: "PDF · \(n) \(n == 1 ? L10n.s("pagina") : L10n.s("pagine"))") }
        return type == "image" ? L10n.s("Immagine") : L10n.s("File")
    }

    /// PDF a una pagina da più immagini (scansione con la fotocamera).
    static func pdfData(from images: [HealthPlatformImage]) -> Data? {
        let doc = PDFDocument()
        for (i, img) in images.enumerated() {
            #if canImport(UIKit)
            guard let page = PDFPage(image: img) else { continue }
            #else
            guard let page = PDFPage(image: img) else { continue }
            #endif
            doc.insert(page, at: i)
        }
        return doc.pageCount > 0 ? doc.dataRepresentation() : nil
    }
}

extension HealthFiles {
    /// L'eliminazione dall'elenco, annullabile. Finché un accesso è attivo non c'è: prima si revoca, nella pagina del documento.
    @MainActor static func remove(_ core: CoreStore, _ d: J) -> (() -> Void)? {
        (d["shared"].int ?? 0) > 0 ? nil : { UndoCenter.shared.remove(core, "health.documents.delete", ["id": d["id"].int ?? 0, "at": HealthFmt.nowISO(core)], name: d["title"].str) }
    }
}

// MARK: - Condivisione

/// Foglio di condivisione del sistema con esito: dice se l'utente ha davvero inviato e con quale app.
@MainActor
enum HealthSharing {
    #if os(macOS)
    private static var picker: NSSharingServicePicker?
    private static var delegate: PickerDelegate?
    private final class PickerDelegate: NSObject, NSSharingServicePickerDelegate {
        let done: (String?, Bool) -> Void
        init(_ done: @escaping (String?, Bool) -> Void) { self.done = done }
        func sharingServicePicker(_ p: NSSharingServicePicker, didChoose service: NSSharingService?) {
            done(service?.title, service != nil)
        }
    }
    #endif

    /// `done(nome dell'app, inviato)`.
    static func present(_ items: [Any], done: @escaping (String?, Bool) -> Void) {
        // Le immagini escono senza posizione, data e modello; nell'app restano com'erano.
        let items = items.map { ($0 as? URL).map(ImageClean.shareable) ?? $0 }
        guard items.contains(where: { ($0 as? URL).map(ImageClean.tells) ?? false }) else { return show(items, done: done) }
        let (title, text, go) = warning
        #if os(iOS)
        let a = UIAlertController(title: title, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: go, style: .destructive) { _ in show(items, done: done) })
        a.addAction(UIAlertAction(title: L10n.s("Annulla"), style: .cancel) { _ in done(nil, false) })
        guard let root = topController() else { return done(nil, false) }
        root.present(a, animated: true)
        #else
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        a.addButton(withTitle: L10n.s("Annulla")); a.addButton(withTitle: go)
        if a.runModal() == .alertSecondButtonReturn { show(items, done: done) } else { done(nil, false) }
        #endif
    }

    private static func show(_ items: [Any], done: @escaping (String?, Bool) -> Void) {
        #if os(iOS)
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { type, completed, _, _ in done(type.map { appName($0.rawValue) }, completed) }
        guard let root = topController() else { done(nil, false); return }
        vc.popoverPresentationController?.sourceView = root.view
        vc.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.maxY - 80, width: 1, height: 1)
        root.present(vc, animated: true)
        #else
        guard let view = NSApp.keyWindow?.contentView else { done(nil, false); return }
        let p = NSSharingServicePicker(items: items)
        let d = PickerDelegate(done)
        p.delegate = d
        picker = p; delegate = d
        p.show(relativeTo: CGRect(x: view.bounds.midX, y: 40, width: 1, height: 1), of: view, preferredEdge: .minY)
        #endif
    }

    #if os(iOS)
    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
    #endif

    static func appName(_ raw: String) -> String {
        let r = raw.lowercased()
        if r.contains("mail") { return "Mail" }
        if r.contains("message") || r.contains("sms") { return "Messaggi" }
        if r.contains("airdrop") { return "AirDrop" }
        if r.contains("print") { return "Stampa" }
        if r.contains("savetofiles") || r.contains("files") { return "File" }
        if r.contains("whatsapp") { return "WhatsApp" }
        return "Un'altra app"
    }
}

// Da qui in poi solo dove Salute c'è: file e condivisione, sopra, servono anche alle altre aree.
#if os(macOS) || !WC_STORE
// MARK: - PDF

@MainActor
enum HealthPDF {
    static let page = CGSize(width: 595, height: 842)

    /// Disegna una vista SwiftUI in un PDF (una pagina A4, più alta se serve) e ne dà il file temporaneo.
    static func render<V: View>(_ view: V, name: String) -> URL? {
        let renderer = ImageRenderer(content: view.frame(width: page.width, alignment: .topLeading).frame(minHeight: page.height, alignment: .top).environment(\.colorScheme, .light))
        // Una cartella sua ogni volta, e del nome solo l'ultima parte: qui non si tocca nessun altro file. Quelle vecchie si tolgono.
        let fm = FileManager.default, all = fm.temporaryDirectory.appendingPathComponent("wellcraft-pdf", isDirectory: true)
        for old in (try? fm.contentsOfDirectory(at: all, includingPropertiesForKeys: [.creationDateKey])) ?? [] where ((try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast) < Date(timeIntervalSinceNow: -3600) { try? fm.removeItem(at: old) }
        let dir = all.appendingPathComponent(UUID().uuidString, isDirectory: true), url = dir.appendingPathComponent((name as NSString).lastPathComponent)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        return ok ? url : nil
    }
}

// MARK: - Dati di prova per le catture (solo con --demo e --snapshot)

/// Stati «dopo la firma» e moduli compilati come nelle schermate del design. Mai nell'uso normale:
/// servono entrambi i flag, e `--demo` apre un archivio temporaneo.
@MainActor
enum HealthDemoPrep {
    static var active: Bool { CraftLaunch.args.contains("--demo") && CraftLaunch.args.contains("--snapshot") }

    /// s3c, s8c, s8d: Studio A ha firmato il 4 dicembre alle 17:20 (peso e misure, il referto del 12 novembre).
    static func signed(_ core: CoreStore) {
        guard active, core.get("health.consents.get", ["id": 1])["status"].str == "pending" else { return }
        core.perform("health.consents.sign", ["id": 1, "scopes": "measures,documents", "doc_ids": "1",
                                              "signature": "[[0.1,0.6],[0.3,0.2]]", "at": "2026-12-04T17:20:00"])
    }

    /// s8b: voci scelte, informativa letta, firma tracciata.
    static func signDraft() {
        guard active, HealthConsentDraft.shared.strokes[1] == nil else { return }
        let d = HealthConsentDraft.shared
        d.scopes[1] = ["measures", "documents"]; d.docs[1] = [1]; d.read.insert(1)
        d.strokes[1] = [[CGPoint(x: 0.12, y: 0.75), CGPoint(x: 0.17, y: 0.25), CGPoint(x: 0.23, y: 0.7), CGPoint(x: 0.28, y: 0.3),
                         CGPoint(x: 0.33, y: 0.72), CGPoint(x: 0.42, y: 0.45), CGPoint(x: 0.55, y: 0.6), CGPoint(x: 0.7, y: 0.42), CGPoint(x: 0.86, y: 0.5)]]
    }
}

// MARK: - Promemoria locali

/// Notifiche locali per le visite e le scadenze. Il permesso si chiede solo quando la persona accende un promemoria,
/// mai all'apertura di una schermata.
@MainActor
enum HealthReminders {
    private static let prefix = "wc.health."
    static var supported: Bool { CraftLaunch.value("--snapshot") == nil && Bundle.main.bundleIdentifier != nil }

    static func status() async -> UNAuthorizationStatus {
        guard supported else { return .notDetermined }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Chiede il permesso se non è ancora stato deciso. `false` se negato.
    static func requestIfNeeded() async -> Bool {
        guard supported else { return false }
        switch await status() {
        case .authorized, .provisional: return true
        case .denied: return false
        default:
            return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    private static var running: Task<Void, Never>?
    private static var queued: Task<Void, Never>?

    /// Ricalcola le notifiche dagli appuntamenti e dalle scadenze. Non chiede mai il permesso.
    /// Un giro alla volta: due insieme si cancellerebbero gli avvisi. Chi arriva mentre uno aspetta usa quello, che leggerà già i dati nuovi.
    static func sync(_ core: CoreStore) async {
        // Con un archivio di prova niente avvisi: i dati inventati non devono suonare.
        guard supported, !CraftLaunch.isTrial else { return }
        #if os(iOS)
        watch()
        #endif
        if let queued { await queued.value; return }
        let before = running
        let turn = Task { await before?.value; queued = nil; await reschedule(core) }
        running = turn; queued = turn
        await turn.value
    }

    #if os(iOS)
    private static var watching = false
    /// Chi in Impostazioni spegne i promemoria o sposta le ore di silenzio non passa di qui: il giro si rifà lasciando l'app.
    private static func watch() {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await sync(CoreStore.shared) }
        }
    }
    #endif

    private static func reschedule(_ core: CoreStore) async {
        let center = UNUserNotificationCenter.current(), now = Date(), cal = Calendar.current
        // I tocchi su «Preso» che aspettavano l'archivio; poi via dallo schermo gli avvisi già segnati, qui o sull'altro dispositivo.
        DoseAction.settle(core)
        let marked = DoseAction.marked(core, now)
        let done = await center.deliveredNotifications().filter { n in
            guard n.request.identifier.hasPrefix(prefix + "med.") else { return false }
            let doses = MedicineAlert.doses(n.request.content.userInfo, delivered: n.date)
            return !doses.isEmpty && doses.allSatisfy(marked.contains)
        }
        if !done.isEmpty { center.removeDeliveredNotifications(withIdentifiers: done.map(\.request.identifier)) }
        // Le visite possono avere anche il promemoria di Impostazioni: si rifà prima quello, così segue la visita e qui si sa se c'è davvero.
        await MoreReminders.settled(core)
        let allowed = [.authorized, .provisional].contains(await status())
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(prefix) })
        guard allowed, core.prefs.bool("reminders.enabled", true) else { return }
        let from = core.prefs.str("reminders.quiet_from", "22:00"), to = core.prefs.str("reminders.quiet_to", "08:00")
        let general = core.get("settings.reminders.list").array.map(MoreReminder.init).filter { $0.kind == "appointment" && $0.enabled }
        var requests: [(String, String, Date)] = []
        for (i, ap) in core.get("health.appointments.list", ["when": "future", "now": HealthFmt.iso(now)]).array.enumerated() {
            guard let start = HealthFmt.date(ap["starts_at"].string), let wanted = HealthFmt.date(ap["reminder_at"].string), wanted > now else { continue }
            let at = outOfQuiet(wanted, limit: start, now: now, from: from, to: to), id = ap["id"].int ?? 0
            guard at > now, !covered(id, i, start, on: at, by: general, pending, now: now, from: from, to: to) else { continue }
            let body = "\(ap["title"].str) · \(HealthFmt.weekdayTime(ap["starts_at"].string))" + (ap["place"].str.isEmpty ? "" : " · \(ap["place"].str)")
            requests.append(("\(prefix)appt.\(id)", body, at))
        }
        if core.get("settings.get", ["key": "reminders.deadlines"])["value"].string != "false" {
            for d in core.get("health.deadlines.list").array where d["done_at"].isNull && !d["due"].str.isEmpty {
                guard let due = HealthFmt.date(d["due"].string), let days = d["remind_days"].int, days > 0,
                      let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -days, to: due) ?? due), nine > now else { continue }
                let at = outOfQuiet(nine, limit: due, now: now, from: from, to: to)
                guard at > now else { continue }
                requests.append(("\(prefix)dl.\(d["id"].int ?? 0)", String(localized: "\(d["title"].str) · scade \(HealthText.deadlineWhen(d, article: true))"), at))
            }
        }
        #if os(macOS) || !WC_STORE
        // Farmaci e integratori: titolo e testo generici, il nome solo se la persona l'ha acceso.
        let list = core.get("health.medicines.reminders", ["today": HealthFmt.day(now), "device": MedicineAlert.device]).array
        for a in MedicineAlert.plan(list, now: now, from: from, to: to, marked: marked) {
            let c = UNMutableNotificationContent()
            c.title = L10n.s("Promemoria"); c.body = a.body; c.sound = .default; c.userInfo = a.info
            // Un avviso per due orari insieme non sa quale segnare: si apre WellCraft e si sceglie.
            if a.slots.count == 1 { c.categoryIdentifier = DoseAction.category }
            try? await center.add(UNNotificationRequest(identifier: prefix + a.id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: a.when, repeats: a.repeats)))
        }
        #endif
        for (id, body, at) in requests {
            let c = UNMutableNotificationContent()
            c.title = L10n.s("Promemoria · Salute"); c.body = body; c.sound = .default
            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }

    /// Un avviso che cade nelle ore di silenzio arriva quando finiscono. Se a quel punto mancasse meno di mezz'ora, arriva un minuto
    /// prima che comincino; se quel momento è già passato, meglio tardi che mai.
    static func outOfQuiet(_ at: Date, limit: Date, now: Date, from: String, to: String) -> Date {
        let cal = Calendar.current, c = cal.dateComponents([.hour, .minute], from: at)
        let (h, m) = MoreReminders.shiftOutOfQuiet(String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0), from: from, to: to)
        guard h != c.hour || m != c.minute, let end = cal.nextDate(after: at, matching: DateComponents(hour: h, minute: m), matchingPolicy: .nextTime) else { return at }
        if end <= limit.addingTimeInterval(-1800) { return end }
        let p = from.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, let begin = cal.nextDate(after: at.addingTimeInterval(1), matching: DateComponents(hour: p[0], minute: p[1]), matchingPolicy: .nextTime, direction: .backward) else { return end }
        let early = begin.addingTimeInterval(-60)
        return early > now || end >= limit ? early : end
    }

    /// Vero se il promemoria «visita» di Impostazioni (`MoreReminders`) avvisa già di questa visita nello stesso giorno: ne basta uno.
    /// Il giorno della visita no: chi ha scelto «1 ora prima» aspetta quello.
    private static func covered(_ id: Int, _ index: Int, _ start: Date, on at: Date, by general: [MoreReminder], _ pending: [String], now: Date, from: String, to: String) -> Bool {
        let cal = Calendar.current
        guard index < 20, !cal.isDate(at, inSameDayAs: start) else { return false }   // `MoreReminders` guarda le prime venti
        return general.contains { r in
            guard let fire = cal.date(byAdding: .day, value: -r.leadDays, to: start), fire > now else { return false }
            let c = cal.dateComponents([.hour, .minute], from: fire)
            let (h, m) = MoreReminders.shiftOutOfQuiet(r.time.isEmpty ? String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) : r.time, from: from, to: to)
            guard let h, let m, let real = cal.date(bySettingHour: h, minute: m, second: 0, of: fire), real > now, cal.isDate(real, inSameDayAs: at) else { return false }
            // Conta solo ciò che è davvero in attesa.
            return pending.contains("\(MoreReminders.prefix)appt.\(id).\(r.id)")
        }
    }

    #if os(iOS)
    static func openSettings() {
        if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) }
    }
    #else
    static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(u) }
    }
    #endif
}
#endif
