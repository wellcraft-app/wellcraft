#if os(macOS) || !WC_STORE
import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Una dose come l'ha scritta la persona: la voce, il giorno e l'orario previsti.
struct MedicineDose: Hashable { var id: Int, day: String, time: String }

/// Gli avvisi dei farmaci e degli integratori, logica pura: che cosa suona, quando, con quali parole.
/// Ripete ciò che la persona ha scelto: niente conteggi, dosi saltate o insistenza. Il nome c'è solo se l'ha acceso lei.
struct MedicineAlert: Equatable {
    /// Un orario scritto dalla persona. `late`: quanti giorni dopo suona, quando il silenzio lo porta al mattino.
    struct Slot: Equatable { var time: String, late: Int }
    var id: String, body: String
    var when: DateComponents
    var repeats: Bool
    /// Di quale voce, e per quali orari: più di uno se il silenzio li porta allo stesso momento.
    var medicine = 0
    var slots: [Slot] = []
    /// L'ora scritta dalla persona, anche se il silenzio lo fa suonare dopo. Mai che cos'è.
    var title: String {
        if slots.isEmpty { return L10n.s("Alcuni promemoria stanno per fermarsi") }
        return Self.title(slots.map(\.time))
    }
    static func title(_ times: [String]) -> String {
        let f = ListFormatter(); f.locale = L10n.locale
        let said = L10n.isItalian ? times.map { $0.hasPrefix("01:") ? "dell’\($0.dropFirst())" : "delle \($0)" } : times
        return String(localized: "Promemoria \(f.string(from: said) ?? said.joined(separator: ", "))")
    }

    /// Ogni avviso suona su un dispositivo solo, a meno che la persona non li abbia scelti tutti e due: il nucleo restituisce quelli di qui.
    static var device: String {
        #if os(iOS)
        "phone"
        #else
        "mac"
        #endif
    }
    /// iOS tiene al massimo 64 avvisi per app: qui se ne usano meno, il resto è per visite, scadenze e promemoria generali.
    static let most = 40

    /// L'archivio scrive i giorni col calendario gregoriano: con un altro calendario nelle impostazioni del dispositivo l'anno non tornerebbe.
    static var civil: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    /// - Parameter list: `health.medicines.reminders`.
    /// - Parameter marked: ciò che è già segnato «Preso»: il suo avviso non suona.
    /// Senza una fine si ripete da solo. Con una data «dal» futura o una «al» ogni avviso ha il suo giorno: così dopo l'ultimo non suona più, anche
    /// se WellCraft non si apre. Se i giorni sono più di quelli che ci stanno, l'ultimo avviso lo dice: aprendo l'app si rimettono.
    static func plan(_ list: [J], now: Date, from: String, to: String, room: Int = most, marked: Set<MedicineDose> = [], cal: Calendar = civil, oneByOne: Bool = false) -> [MedicineAlert] {
        var always: [MedicineAlert] = [], dated: [(at: Date, alert: MedicineAlert)] = []
        let today = iso(now, cal)
        for m in list {
            let id = m["id"].int ?? 0, body = m["name"].string ?? L10n.s("Apri WellCraft per vederlo.")
            let days = Set(m["days"].array.compactMap(\.int)), daily = days.isEmpty || days.count == 7, starts = m["starts"].str, ends = m["ends"].str
            // `late`: chiesto alle 23, arriva quando il silenzio finisce, cioè il giorno dopo.
            let times = m["times"].array.compactMap { t -> (h: Int, min: Int, slot: Slot)? in
                let r = MoreReminders.shiftOutOfQuiet(t.str, from: from, to: to)
                guard let h = r.0, let min = r.1 else { return nil }
                return (h, min, Slot(time: t.str, late: String(format: "%02d:%02d", h, min) < t.str ? 1 : 0))
            }
            func fire(_ day: Date, _ t: (h: Int, min: Int, slot: Slot)) -> Date? {
                cal.date(byAdding: .day, value: t.slot.late, to: day).flatMap { cal.date(bySettingHour: t.h, minute: t.min, second: 0, of: $0) }
            }
            // Segnato prima che suoni: un avviso che si ripete non sa saltare un giorno solo, quindi questa voce va giorno per giorno.
            let early = marked.contains { d in
                guard d.id == id, let t = times.first(where: { $0.slot.time == d.time }), let at = date(d.day, cal).flatMap({ fire($0, t) }) else { return false }
                return at > now
            }
            // Comincia oggi, e un orario della sera suona la mattina dopo: uno che si ripete suonerebbe già stamattina, per una dose di ieri.
            let before = starts == today && times.contains { t in
                guard t.slot.late == 1, let eve = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)), let at = fire(eve, t) else { return false }
                return at > now && (daily || days.contains((cal.component(.weekday, from: eve) + 5) % 7 + 1))
            }
            if !oneByOne, !early, !before, ends.isEmpty && (starts.isEmpty || starts <= today) {
                // Orari che il silenzio porta allo stesso momento fanno un avviso solo. Lunedì è 1 nell'archivio e 2 nel calendario del sistema; 0 è ogni giorno.
                var at: [[Int]: [Slot]] = [:]
                for t in times { for d in daily ? [0] : days.map({ ($0 + t.slot.late) % 7 + 1 }) { at[[t.h * 60 + t.min, d], default: []].append(t.slot) } }
                for (k, slots) in at.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                    let when = DateComponents(hour: k[0] / 60, minute: k[0] % 60, weekday: k[1] == 0 ? nil : k[1])
                    always.append(MedicineAlert(id: "med.\(id).\(k[0])" + (k[1] == 0 ? "" : ".\(k[1])"), body: body, when: when, repeats: true, medicine: id, slots: slots))
                }
                continue
            }
            // Da ieri: un orario che il silenzio ha portato a stamattina appartiene al giorno prima. La data «al» vale per il giorno della dose:
            // l'ultima, chiesta alle 23, suona anche se il silenzio la porta al mattino dopo.
            var day = max(cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) ?? now, date(starts, cal) ?? .distantPast), n = 0
            var at: [Date: [Slot]] = [:]
            // Più di quelli che ci stanno non servono: basta sapere che ce n'è almeno uno in più.
            while n < 400, at.count <= room, ends.isEmpty || iso(day, cal) <= ends {
                if daily || days.contains((cal.component(.weekday, from: day) + 5) % 7 + 1) {
                    for t in times where !marked.contains(MedicineDose(id: id, day: iso(day, cal), time: t.slot.time)) {
                        guard let f = fire(day, t), f > now else { continue }
                        at[f, default: []].append(t.slot)
                    }
                }
                n += 1
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            for (f, slots) in at {
                let when = cal.dateComponents([.year, .month, .day, .hour, .minute], from: f)
                dated.append((f, MedicineAlert(id: "med.\(id).\(iso(f, cal)).\((when.hour ?? 0) * 60 + (when.minute ?? 0))", body: body, when: when, repeats: false, medicine: id, slots: slots)))
            }
        }
        // Troppi avvisi che si ripetono: uno per uno, dal più vicino, così nessuno sparisce senza dirlo.
        // Anche quando riempiono tutti i posti e ce ne sono altri con una data, o ne lasciano uno solo per più di uno: lì «Apri WellCraft»
        // prenderebbe il posto del più vicino, che ha «Preso».
        if always.count > room || (!oneByOne && always.count >= room - 1 && dated.count > room - always.count) { return plan(list, now: now, from: from, to: to, room: room, marked: marked, cal: cal, oneByOne: true) }
        let left = room - always.count
        dated.sort { $0.at == $1.at ? $0.alert.id < $1.alert.id : $0.at < $1.at }
        var out = always + dated.prefix(left).map(\.alert)
        // Non si smette in silenzio: l'ultimo posto serve a dirlo. Non è di una voce sola, quindi non ha «Preso».
        if dated.count > left, left > 0 {
            let last = out.count - 1
            out[last].id = "med.more"; out[last].body = L10n.s("Apri WellCraft per continuare a riceverli."); out[last].medicine = 0; out[last].slots = []
        }
        return out
    }

    // MARK: Dalla notifica alla dose

    /// Ciò che la notifica porta con sé per «Preso»: numeri e orari, mai un nome.
    var info: [String: Any] {
        let day = when.year == nil ? "" : String(format: "%04d-%02d-%02d", when.year ?? 0, when.month ?? 0, when.day ?? 0)
        return ["medicine": medicine, "at": (when.hour ?? 0) * 60 + (when.minute ?? 0), "weekday": when.weekday ?? 0, "day": day, "times": slots.map(\.time), "late": slots.map(\.late)]
    }
    /// Le dosi di una notifica consegnata in quel momento, con il giorno per cui erano scritte: non conta quando la si tocca.
    static func doses(_ info: [AnyHashable: Any], delivered: Date, cal: Calendar = civil) -> [MedicineDose] {
        guard let id = info["medicine"] as? Int, let at = info["at"] as? Int, let times = info["times"] as? [String], let late = info["late"] as? [Int], times.count == late.count else { return [] }
        var day = date(info["day"] as? String ?? "", cal)
        if day == nil {
            // Un avviso che si ripete non dice il suo giorno: è l'ultima volta in cui doveva suonare. Un Mac che dormiva lo consegna anche il mattino dopo.
            let seen = delivered.addingTimeInterval(60), c = cal.dateComponents([.hour, .minute], from: seen), wanted = info["weekday"] as? Int ?? 0
            var d = cal.startOfDay(for: seen)
            if (c.hour ?? 0) * 60 + (c.minute ?? 0) < at { d = cal.date(byAdding: .day, value: -1, to: d) ?? d }
            for _ in 0..<6 where wanted > 0 && cal.component(.weekday, from: d) != wanted { d = cal.date(byAdding: .day, value: -1, to: d) ?? d }
            day = d
        }
        guard let day else { return [] }
        return zip(times, late).compactMap { t, l in cal.date(byAdding: .day, value: -l, to: day).map { MedicineDose(id: id, day: iso($0, cal), time: t) } }
    }
    private static func date(_ s: String, _ cal: Calendar) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        return p.count == 3 ? cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
    }
    private static func iso(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// «Preso» dalla notifica, senza aprire l'app.
enum DoseAction {
    static let category = "wc.dose", button = "wc.dose.taken"
    private static let waiting = "wc.dose.waiting"

    /// All'avvio, prima di ogni finestra: il sistema può aprire WellCraft solo per consegnare il tocco.
    static func listen() {
        guard !CraftLaunch.isTrial, !CraftStore.noHealth, CraftLaunch.value("--snapshot") == nil, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationPresenter.shared
        // A telefono bloccato il sistema chiede prima di sbloccarlo: l'archivio si può aprire, e chi passa di lì non segna niente.
        let taken = UNNotificationAction(identifier: button, title: L10n.s("Preso"), options: [.authenticationRequired])
        center.setNotificationCategories([UNNotificationCategory(identifier: category, actions: [taken], intentIdentifiers: [], options: [])])
    }

    @MainActor static func took(_ info: [AnyHashable: Any], delivered: Date) async {
        let doses = MedicineAlert.doses(info, delivered: delivered), core = CoreStore.shared
        guard doses.count == 1, let d = doses.first else { return }
        // Prima si mette da parte, poi si segna: se l'archivio non si apre il tocco resta qui, e si segna alla prossima apertura.
        let list = UserDefaults.standard.array(forKey: waiting) ?? []
        UserDefaults.standard.set(list + [["id": d.id, "date": d.day, "time": d.time, "taken_at": HealthFmt.iso(Date())] as [String: Any]], forKey: waiting)
        settle(core)
        await HealthReminders.sync(core)
        #if os(iOS)
        await send()
        #endif
    }
    /// Segna i tocchi rimasti da parte. Una voce che non c'è più non si segna.
    @MainActor static func settle(_ core: CoreStore) {
        guard core.openError == nil, let list = UserDefaults.standard.array(forKey: waiting) as? [[String: Any]], !list.isEmpty else { return }
        var left: [[String: Any]] = []
        for x in list {
            do { try core.run("health.medicines.mark", x.merging(["today": HealthFmt.day(Date())]) { a, _ in a }) }
            catch { if !["not_found", "invalid_argument"].contains((error as? CoreFailure)?.code ?? "") { left.append(x) } }
        }
        if left.isEmpty { UserDefaults.standard.removeObject(forKey: waiting) } else { UserDefaults.standard.set(left, forKey: waiting) }
    }
    /// I dati sono stati cancellati o sostituiti: un avviso già sullo schermo, o un tocco da parte, segnerebbe la voce nuova che ha preso quel numero.
    @MainActor static func forget() {
        UserDefaults.standard.removeObject(forKey: waiting)
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }
    /// Segnate negli ultimi giorni: bastano per gli avvisi ancora da suonare e per quelli già sullo schermo.
    @MainActor static func marked(_ core: CoreStore, _ now: Date) throws -> Set<MedicineDose> {
        let from = HealthFmt.day(MedicineAlert.civil.date(byAdding: .day, value: -30, to: now) ?? now)
        return Set(try core.read("health.medicines.history", ["from": from]).array.filter { !$0["time"].str.isEmpty }.map { MedicineDose(id: $0["medicine_id"].int ?? 0, day: $0["date"].str, time: $0["time"].str) })
    }
    #if os(iOS)
    /// Con l'app chiusa lo scambio con il Mac non gira: gli si danno pochi secondi, così anche là l'avviso si toglie. Se non bastano, parte alla prossima apertura.
    @MainActor private static func send() async {
        guard CoreStore.shared.openError == nil, UIApplication.shared.applicationState != .active else { return }
        SyncModel.shared.start()
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        if UIApplication.shared.applicationState == .background { SyncModel.shared.stopFollowing() }
    }
    #endif
}
#endif
