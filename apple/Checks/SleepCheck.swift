import Foundation

// Prova del calcolo del sonno, con dati inventati: scripts/prova-sonno.sh
@main enum SleepCheck {
    static func main() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Rome")!
        let f = DateFormatter(); f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        let at = { (s: String) in f.date(from: s)! }
        typealias S = SleepEstimate.Sample
        func still(_ s: String) -> S { S(start: at(s), still: true) }
        func move(_ s: String) -> S { S(start: at(s), still: false) }
        var bad = 0
        func check(_ name: String, _ samples: [S], now: String, _ want: (String, String, Int, Bool)?) {
            let got = SleepEstimate.night(samples, now: at(now), calendar: cal)
            let ok = want.map { got == SleepEstimate.Night(start: at($0.0), end: at($0.1), daytime: $0.3) && got?.minutes == $0.2 } ?? (got == nil)
            if !ok { bad += 1 }
            print(ok ? "OK" : "NO", name, ok ? "" : "→ \(String(describing: got))")
        }
        let evening = [move("2026-12-25 18:00"), still("2026-12-25 19:30"), move("2026-12-25 20:30")]
        check("notte semplice", evening + [still("2026-12-25 23:40"), move("2026-12-26 07:10")], now: "2026-12-26 07:30", ("2026-12-25 23:40", "2026-12-26 07:10", 450, false))
        check("una pausa breve non spezza", evening + [still("2026-12-25 23:40"), move("2026-12-26 03:00"), still("2026-12-26 03:12"), move("2026-12-26 07:10")], now: "2026-12-26 07:30", ("2026-12-25 23:40", "2026-12-26 07:10", 450, false))
        check("due intervalli: il più lungo", [move("2026-12-25 18:00"), still("2026-12-25 22:00"), move("2026-12-26 01:30"), still("2026-12-26 02:30"), move("2026-12-26 08:00")], now: "2026-12-26 08:10", ("2026-12-26 02:30", "2026-12-26 08:00", 330, false))
        check("telefono ancora fermo al risveglio", [move("2026-12-25 18:00"), still("2026-12-25 23:00")], now: "2026-12-26 06:30", ("2026-12-25 23:00", "2026-12-26 06:30", 450, false))
        check("turno di notte: riposo di giorno", [move("2026-12-25 18:00"), still("2026-12-26 10:30"), move("2026-12-26 16:30")], now: "2026-12-26 17:00", ("2026-12-26 10:30", "2026-12-26 16:30", 360, true))
        check("telefono fermo adesso di giorno: niente", [move("2026-12-25 18:00"), still("2026-12-26 11:00")], now: "2026-12-26 17:00", nil)
        check("la notte vince sul pomeriggio più lungo", [move("2026-12-25 18:00"), still("2026-12-26 01:00"), move("2026-12-26 06:00"), still("2026-12-26 11:00"), move("2026-12-26 19:00")], now: "2026-12-26 20:00", ("2026-12-26 01:00", "2026-12-26 06:00", 300, false))
        check("sempre in movimento", [move("2026-12-25 18:00")], now: "2026-12-26 08:00", nil)
        check("storico assente", [], now: "2026-12-26 08:00", nil)
        check("meno di tre ore", [move("2026-12-25 18:00"), still("2026-12-26 05:00"), move("2026-12-26 07:30")], now: "2026-12-26 08:00", nil)
        check("telefono in carica in un'altra stanza tutta la sera", [still("2026-12-25 12:00"), move("2026-12-26 09:00")], now: "2026-12-26 09:10", nil)
        check("cambio dell'ora: un'ora in più", [move("2026-10-24 18:00"), still("2026-10-24 23:00"), move("2026-10-25 07:00")], now: "2026-10-25 07:30", ("2026-10-24 23:00", "2026-10-25 07:00", 540, false))
        check("cambio dell'ora: un'ora in meno", [move("2026-03-28 18:00"), still("2026-03-28 23:00"), move("2026-03-29 07:00")], now: "2026-03-29 07:30", ("2026-03-28 23:00", "2026-03-29 07:00", 420, false))
        check("ordine sparso", [move("2026-12-26 07:10"), still("2026-12-25 23:40"), move("2026-12-25 18:00")], now: "2026-12-26 07:30", ("2026-12-25 23:40", "2026-12-26 07:10", 450, false))
        print(bad == 0 ? "FINE: tutto bene" : "FINE: \(bad) da correggere"); exit(bad == 0 ? 0 : 1)
    }
}
