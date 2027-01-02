#if os(macOS)
#if DEBUG
import UserNotifications
import SwiftUI
import AppKit

/// «Da prendere oggi»: `--desk-prendere`. Dati inventati.
extension MacDeskCheck {
    static func dosesToday() async {
        dosePlans(); await alertPlans(); doseFromAlert(); doseDays()
        let b = DeskBoards.shared, name = L10n.s("Da prendere oggi"), today = core.today, page = CraftArea.health.rawValue
        func ago(_ n: Int) -> String { MacFmt.shift(today, days: -n) }
        func list() -> [J] { core.get("health.medicines.list", ["today": today]).array }
        func id(_ n: String) -> Int { list().first { $0["name"].str == n }?["id"].int ?? 0 }
        func marks(_ n: String, _ time: String = "") -> [J] { Doses.day(core, today).first { $0["name"].str == n && $0["time"].str == time }?["marks"].array ?? [] }
        func save(_ a: [String: Any]) { core.perform("health.medicines.save", a.merging(["today": today, "status": "current", "starts": ago(60)]) { own, _ in own }) }
        let extra = TodayExtra.all(core).first { $0.id == "health.dosi" }
        check("Oggi: il riquadro è nel catalogo, spento in partenza", extra?.widget.extra == true)

        nav.show(.healthOverview); await tall(1700); await wait(1.4)
        check("senza farmaci né integratori il riquadro non c'è", box(name) == nil)

        // MARK: Il modulo scrive orari anche a promemoria spento
        HealthSpot.shared.adding = .medicine(0); await wait(1.4)
        check("modulo: di partenza nessun orario", has("Senza un orario la segni quando vuoi, anche più volte al giorno."))
        await write(0, "Vitamina di prova"); await press("Aggiungi un orario"); snap("prendere-modulo"); await press("Salva"); await wait(1.2)
        let first = list().first ?? J(nil)
        check("modulo: l'orario resta con il promemoria spento", first["remind_times"].array.map(\.str) == ["08:00"] && !first["remind"].bool)

        // MARK: Il riquadro
        let weekday = (Calendar.current.component(.weekday, from: HealthFmt.date(today) ?? Date()) + 5) % 7 + 1
        save(["kind": "medicine", "name": "Esempiol", "dose": "1", "unit": "compressa", "remind_times": ["20:00", "07:30"], "other_days": [["days": [weekday], "dose": "mezza compressa"]]])
        save(["kind": "supplement", "name": "Provacillina", "dose": "2", "unit": "gocce", "taken": "al bisogno"])
        save(["kind": "supplement", "name": "Altro giorno", "remind_times": ["09:00"], "remind_days": [weekday % 7 + 1]])
        await wait(1.4)
        let rows = Doses.day(core, today)
        check("in ordine di orario, senza ciò che oggi non c'è", rows.filter { !$0["time"].str.isEmpty }.map({ $0["time"].str }) == ["07:30", "08:00", "20:00"] && !rows.contains { $0["name"].str == "Altro giorno" })
        check("la dose scritta per oggi, e che cos'è", has("mezza compressa") && !has("compressa compressa") && MedicineText.amount("mezza", "compressa") == "mezza compressa" && has("Integratore") && has("Farmaco"))
        let all = HealthRecords.page(core)
        check("sta in cima alla pagina", all.first?.id == "prendere")
        for (size, pick) in [("piccolo", 0), ("grande", 1)] {
            b.change(page, all) { l in if let w = all.first { l.resize(w, w.spans[pick]) } }
            await wait(1.4); snap("prendere-\(size)")
            let r = box(name), h = DeskHeights.last["\(page)/prendere"]
            check("\(size): niente è tagliato", r != nil && h != nil && (r?.height ?? 0) - (h ?? 0) > -1.5)
            await press("Esempiol, \(L10n.s("Farmaco"))", 0, exact: false); await wait(0.6)
            check("\(size): un tocco segna", marks("Esempiol", "07:30").count == 1 && has(String(localized: "Preso alle \(core.nowTime)")))
            check("\(size): il riquadro non cambia altezza", abs((box(name)?.height ?? 0) - (r?.height ?? -9)) < 1)
            snap("prendere-\(size)-segnato")
            await press("Esempiol, \(L10n.s("Farmaco"))", 0, exact: false); await wait(0.6)
            check("\(size): un altro tocco annulla", marks("Esempiol", "07:30").isEmpty)
        }

        // MARK: Senza orario
        let now = String(localized: "Preso ora, \("Provacillina")"); await press(now); await press(now); await wait(0.6); snap("prendere-senza-orario")
        check("senza orario: si segna più volte", marks("Provacillina").count == 2)
        await press(String(localized: "Preso alle \(core.nowTime), \("Provacillina")")); await wait(0.6)
        check("senza orario: un tocco sull'orario ne toglie uno", marks("Provacillina").count == 1)

        // MARK: Il giorno
        let before = core.revision
        NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil); await wait(0.6)
        check("a mezzanotte, con l'app aperta, si rilegge", core.revision > before)

        // MARK: Storico
        core.perform("health.medicines.mark", ["id": id("Esempiol"), "date": ago(3), "time": "20:00", "taken_at": "\(ago(3))T20:04:00", "today": today])
        core.perform("health.medicines.mark", ["id": id("Esempiol"), "date": today, "time": "07:30", "taken_at": "\(today)T07:41:00", "today": today])
        HealthSpot.shared.adding = .doses(id("Esempiol")); await wait(1.4); snap("prendere-storico")
        check("storico: orari segnati e giorni vuoti", has("07:41") && has("20:04") && has(HealthFmt.weekdayShort(ago(2))))
        check("storico: nessun giudizio", !["aderenza", "saltat", "dimenticat", "mancat"].contains { has($0) })
        await type("\u{1b}", 53); await wait(0.8)

        // MARK: Elimina e annulla
        UndoCenter.shared.remove(core, "health.medicines.delete", ["id": id("Esempiol")], name: "prova"); await wait(0.6)
        check("eliminata: non è più fra quelle di oggi", !Doses.day(core, today).contains { $0["name"].str == "Esempiol" })
        await press("Annulla"); await wait(1)
        check("«Annulla» la riporta con i suoi segni", marks("Esempiol", "07:30").count == 1)

        // MARK: Oggi
        nav.show(.todayDay); await wait(1.4); check("Oggi: finché non si aggiunge non c'è", box(name) == nil)
        let widgets = MacTodayPage.widgets(core, core.get("today.page", ["date": today, "now": core.nowTime]))
        b.change("today", widgets) { $0.add("health.dosi") }; await tall(3200); await wait(1.4); snap("prendere-oggi")
        check("Oggi: aggiunto, si vede e si segna", box(name) != nil)
        await press("Vitamina di prova, ", 0, exact: false); await wait(0.6); check("Oggi: un tocco segna", marks("Vitamina di prova", "08:00").count == 1)
        b.reset("today", widgets); b.done()
    }

    private static func doseRome() -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Rome") ?? .current; return c }
    private static func doseAt(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date { doseRome().date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? Date() }
    private static func doseMed(_ id: Int, _ times: [String], _ days: [Int] = [], ends: String = "", name: String? = nil) -> J { J(["id": id, "name": name.map { $0 as Any } ?? NSNull(), "times": times, "days": days, "starts": "", "ends": ends]) }

    /// Ciò che è già segnato non suona; il resto sì. Logica pura.
    private static func dosePlans() {
        let now = doseAt(2026, 12, 7, 10)   // lunedì
        func plan(_ l: [J], _ marked: Set<MedicineDose>, now n: Date? = nil) -> [MedicineAlert] { MedicineAlert.plan(l, now: n ?? now, from: "22:00", to: "08:00", marked: marked, cal: doseRome()) }
        func times(_ l: [MedicineAlert], _ id: Int) -> [String] { l.filter { $0.medicine == id && !$0.repeats }.map { String(format: "%02d %02d:%02d", $0.when.day ?? 0, $0.when.hour ?? 0, $0.when.minute ?? 0) } }
        let one = plan([doseMed(1, ["09:00", "20:00"]), doseMed(2, ["20:00"])], [MedicineDose(id: 1, day: "2026-12-07", time: "20:00")])
        check("segnato prima dell'avviso: quell'orario di oggi non suona", !times(one, 1).contains("07 20:00") && times(one, 1).contains("08 09:00") && times(one, 1).contains("08 20:00"))
        check("le altre voci continuano a ripetersi", one.filter { $0.medicine == 2 }.map(\.repeats) == [true])
        check("mai più di quaranta avvisi, e l'ultimo lo dice", one.count == MedicineAlert.most && one.last?.id == "med.more" && one.last?.slots.isEmpty == true)
        let past = plan([doseMed(1, ["09:00", "20:00"])], [MedicineDose(id: 1, day: "2026-12-07", time: "09:00")])
        check("segnato dopo l'avviso: continua a ripetersi", past.count == 2 && past.allSatisfy(\.repeats))
        let night = plan([doseMed(1, ["23:30"])], [MedicineDose(id: 1, day: "2026-12-07", time: "23:30")], now: doseAt(2026, 12, 7, 23, 40))
        check("segnato di notte: l'avviso del mattino dopo non suona", times(night, 1).first == "09 08:00")   // gli avvisi arrivano fino a gennaio: conta il primo
        // Due orari diversi alla stessa ora d'arrivo, in giorni diversi: nessuno dei due sparisce.
        let two = plan([doseMed(1, ["08:00", "23:30"], [1])], [])
        check("23:30 di lunedì e 08:00 di lunedì: due avvisi", two.compactMap(\.when.weekday).sorted() == [2, 3])
        let spring = plan([doseMed(1, ["08:00"], ends: "2027-03-29")], [], now: doseAt(2027, 3, 27, 9)), autumn = plan([doseMed(1, ["08:00"], ends: "2026-10-26")], [], now: doseAt(2026, 10, 24, 9))
        check("cambio dell'ora: un avviso al giorno, sempre alle otto", times(spring, 1) == ["28 08:00", "29 08:00"] && times(autumn, 1) == ["25 08:00", "26 08:00"])
        let named = plan([doseMed(7, ["09:00"], name: "Esempiol")], [])
        check("identificativo e dati della notifica: mai il nome", named.first?.body == "Esempiol" && !named.contains { $0.id.contains("Esempiol") || "\($0.info)".contains("Esempiol") })
    }
    /// Visite, scadenze e Diario: ore di silenzio, letture non riuscite, avvisi rifiutati. Un nucleo finto, niente notifiche vere.
    private static func alertPlans() async {
        func at(_ iso: String) -> Date { HealthFmt.date(iso) ?? Date() }
        func core(_ given: [String: Any], broken: String = "") -> (String, [String: Any]) throws -> J {
            { cmd, _ in
                if cmd == broken { throw CoreFailure(code: "store", message: "occupato") }
                return J(given[cmd] ?? (cmd.hasPrefix("settings.") && cmd != "settings.reminders.list" ? [String: Any]() : [Any]()))
            }
        }
        func when(_ l: [UNNotificationRequest]?) -> [DateComponents] { (l ?? []).compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.dateComponents } }
        func health(_ given: [String: Any], _ now: String) -> [String] {
            when(try? HealthReminders.plan(core(given), now: at(now), marked: [], pending: [])).map { String(format: "%02d %02d:%02d", $0.day ?? 0, $0.hour ?? 0, $0.minute ?? 0) }
        }
        let visit: [String: Any] = ["health.appointments.list": [["id": 1, "title": "Visita inventata", "starts_at": "2026-12-05T18:00:00", "reminder_at": "2026-12-05T06:00:00", "place": ""] as [String: Any]]]
        check("visita: un avviso trattenuto dal silenzio resta", health(visit, "2026-12-05T07:00:00") == ["05 08:00"])
        check("visita: dopo che è suonato non torna", health(visit, "2026-12-05T08:00:00").isEmpty)
        let due: [String: Any] = ["settings.all": ["reminders.quiet_to": "10:00"], "health.deadlines.list": [["id": 1, "title": "Scadenza inventata", "due": "2026-12-20", "remind_days": 7] as [String: Any]]]
        check("scadenza: un avviso trattenuto dal silenzio resta", health(due, "2026-12-13T09:30:00") == ["13 10:00"])
        for c in ["settings.all", "settings.get", "settings.reminders.list", "health.appointments.list", "health.deadlines.list", "health.medicines.reminders"] {
            check("una lettura non riuscita non è un piano vuoto: \(c)", (try? HealthReminders.plan(core([:], broken: c), now: at("2026-12-04T12:00:00"), marked: [], pending: [])) == nil)
        }
        func more(_ r: [String: Any], _ given: [String: Any] = [:], _ now: String = "2026-12-04T12:00:00") -> [UNNotificationRequest]? {
            try? MoreReminders.plan(core(given.merging(["settings.reminders.list": [r.merging(["id": 5, "enabled": true, "title": "Diario", "body": ""]) { a, _ in a }]]) { a, _ in a }), now: at(now)) { _ in true }
        }
        let monday = when(more(["kind": "mind_journal", "time": "23:00", "weekdays": "1"])).first
        check("Diario: chiesto lunedì alle 23, con il silenzio suona martedì alle 8", monday?.weekday == 3 && monday?.hour == 8)
        let sunday = when(more(["kind": "mind_journal", "time": "23:00", "weekdays": "7"])).first, same = when(more(["kind": "mind_journal", "time": "07:00", "weekdays": "1"])).first
        check("Diario: da domenica a lunedì, e la mattina resta lo stesso giorno", sunday?.weekday == 2 && same?.weekday == 2 && same?.hour == 8)
        let list: [String: Any] = ["health.appointments.list": [["id": 1, "title": "Visita inventata", "starts_at": "2026-12-11T18:00:00"] as [String: Any]]]
        let late = more(["kind": "appointment", "time": "23:00", "lead_days": 1], list)
        check("visita da Impostazioni: spostata al mattino dopo, e dice «Oggi»", when(late).first?.day == 11 && when(late).first?.hour == 8 && late?.first?.content.title.hasPrefix(L10n.s("Oggi")) == true)
        let evening = more(["kind": "appointment", "time": "20:00", "lead_days": 1], list, "2026-12-10T19:00:00")
        check("visita da Impostazioni: conta l'ora scelta, non quella della visita", when(evening).first?.day == 10 && when(evening).first?.hour == 20)
        check("Diario: una lettura non riuscita non è un piano vuoto", (try? MoreReminders.plan(core([:], broken: "settings.reminders.list"), now: Date()) { _ in true }) == nil)
        struct No: Error {}
        func ask(_ n: Int) -> UNNotificationRequest { UNNotificationRequest(identifier: "\(n)", content: UNMutableNotificationContent(), trigger: nil) }
        var seen: [String] = []
        let done = await MoreReminders.deliver([ask(1), ask(2), ask(3)], pause: 1) { r in
            seen.append(r.identifier)
            if r.identifier == "3" || r.identifier == "1" && seen.count == 1 { throw No() }
        }
        check("un avviso rifiutato non ferma gli altri e si riprova; si contano gli accettati", done == 2 && seen == ["1", "2", "3", "1", "3"])
    }
    /// Il giorno di un avviso è quello per cui era scritto, non quello del tocco.
    private static func doseFromAlert() {
        func day(_ m: J, now: Date, delivered: Date, from: String = "23:55", to: String = "07:00", marked: Set<MedicineDose> = []) -> [String] {
            let l = MedicineAlert.plan([m], now: now, from: from, to: to, marked: marked, cal: doseRome())
            return l.first.map { MedicineAlert.doses($0.info, delivered: delivered, cal: doseRome()).map { "\($0.day) \($0.time)" } } ?? []
        }
        check("23:50, toccata dopo mezzanotte: il giorno previsto", day(doseMed(1, ["23:50"]), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 7, 23, 50)) == ["2026-12-07 23:50"])
        check("23:50, consegnata al risveglio del Mac: il giorno previsto", day(doseMed(1, ["23:50"]), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 8, 7, 15)) == ["2026-12-07 23:50"])
        check("23:30 spostata alle otto: giorno e orario di prima", day(doseMed(1, ["23:30"]), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 8, 8), from: "22:00", to: "08:00") == ["2026-12-07 23:30"])
        check("un giorno solo della settimana, spostata", day(doseMed(1, ["23:30"], [7]), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 14, 8), from: "22:00", to: "08:00") == ["2026-12-13 23:30"])
        check("a data singola, spostata", day(doseMed(1, ["23:30"], ends: "2026-12-20"), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 8, 8), from: "22:00", to: "08:00") == ["2026-12-07 23:30"])
        check("ultima dose spostata oltre la fine: suona il mattino dopo", day(doseMed(1, ["23:30"], ends: "2026-12-07"), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 8, 8), from: "22:00", to: "08:00") == ["2026-12-07 23:30"])
        check("ultima dose spostata: anche riaprendo l'app il mattino dopo", day(doseMed(1, ["23:30"], ends: "2026-12-07"), now: doseAt(2026, 12, 8, 7), delivered: doseAt(2026, 12, 8, 8), from: "22:00", to: "08:00") == ["2026-12-07 23:30"])
        check("dopo l'ultima dose non suona più niente", MedicineAlert.plan([doseMed(1, ["08:30", "23:30"], ends: "2026-12-07")], now: doseAt(2026, 12, 8, 7), from: "22:00", to: "08:00", cal: doseRome()).count == 1
            && MedicineAlert.plan([doseMed(1, ["08:30", "23:30"], ends: "2026-12-07")], now: doseAt(2026, 12, 8, 9), from: "22:00", to: "08:00", cal: doseRome()).isEmpty)
        for (y, m, d) in [(2027, 3, 28), (2026, 10, 25)] {
            let eve = String(format: "%04d-%02d-%02d 23:30", y, m, d - 1)
            check("notte del cambio dell'ora, \(d)/\(m)", day(doseMed(1, ["23:30"]), now: doseAt(y, m, d - 1, 10), delivered: doseAt(y, m, d, 8), from: "22:00", to: "08:00") == [eve])
        }
        check("due orari in un avviso solo: due dosi, quindi niente «Preso»", day(doseMed(1, ["22:30", "23:30"]), now: doseAt(2026, 12, 7, 10), delivered: doseAt(2026, 12, 8, 8), from: "22:00", to: "08:00").count == 2)
        check("una notifica senza dati non segna niente", MedicineAlert.doses([:], delivered: Date()).isEmpty)
    }
    private static func doseDays() {
        let l = DoseHistory.days([J(["id": 2, "date": "2026-12-04", "time": "", "taken_at": "2026-12-04T09:00:00"]), J(["id": 1, "date": "2026-12-01", "time": "23:50", "taken_at": "2026-12-02T00:05:00"])], today: "2026-12-04")
        check("storico: un giorno senza segno c'è, e resta vuoto", l.map(\.id) == ["2026-12-04", "2026-12-03", "2026-12-02", "2026-12-01"] && l.map(\.marks.count) == [1, 0, 0, 1])
        check("storico: segnato dopo mezzanotte, dice anche il giorno", l.last?.marks.first.map(DoseHistory.said)?.contains(HealthFmt.shortDM("2026-12-02")) == true)
        check("storico senza segni: vuoto", DoseHistory.days([], today: "2026-12-04").isEmpty)
    }
}
#endif
#endif
