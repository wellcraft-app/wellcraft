import Foundation

/// Stima delle ore di sonno dal movimento del telefono. È un calcolo e basta: non chiede permessi, non legge
/// sensori e non salva. Trova quando il telefono è rimasto fermo più a lungo di notte; se quello è davvero il sonno lo dice la persona.
enum SleepEstimate {
    /// Un tratto dello storico del telefono: fermo oppure no, da qui fino al tratto dopo.
    struct Sample: Equatable {
        let start: Date
        let still: Bool
    }

    struct Night: Equatable {
        let start: Date
        let end: Date
        /// Risultato di un turno di notte o di un riposo di giorno: si propone lo stesso, ma dicendolo.
        let daytime: Bool
        var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    }

    /// Quanto può durare un movimento in mezzo (alzarsi, guardare l'ora) senza spezzare la notte.
    static let pause: TimeInterval = 20 * 60
    /// Sotto le tre ore non si propone nulla: è più facile che sia il telefono lasciato su un tavolo.
    static let shortest: TimeInterval = 3 * 3600
    static let longest: TimeInterval = 14 * 3600

    /// L'intervallo da proporre per la notte che finisce il giorno di `now`, o niente. `samples` può arrivare in qualunque ordine.
    static func night(_ samples: [Sample], now: Date, calendar: Calendar = .current) -> Night? {
        let day = calendar.startOfDay(for: now)
        // Dalle 18 del giorno prima: `date(bySettingHour:)` tiene conto del cambio dell'ora, togliere 24 ore no.
        guard let before = calendar.date(byAdding: .day, value: -1, to: day), let from = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: before), from < now else { return nil }
        let list = samples.filter { $0.start < now }.sorted { $0.start < $1.start }
        var still: [(start: Date, end: Date)] = []
        for (i, x) in list.enumerated() where x.still {
            let s = max(x.start, from), e = i + 1 < list.count ? list[i + 1].start : now
            guard e > s else { continue }
            if let last = still.last, s.timeIntervalSince(last.end) <= pause { still[still.count - 1].end = max(last.end, e) } else { still.append((s, e)) }
        }
        let long = still.filter { $0.end.timeIntervalSince($0.start) >= shortest && $0.end.timeIntervalSince($0.start) <= longest }
        // Prima ciò che cade per metà o più fra le 21 e le 10; solo se non c'è, il riposo di giorno.
        func atNight(_ x: (start: Date, end: Date)) -> Bool {
            guard let a = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: before), let b = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) else { return false }
            return min(x.end, b).timeIntervalSince(max(x.start, a)) * 2 >= x.end.timeIntervalSince(x.start)
        }
        func longestOf(_ l: [(start: Date, end: Date)]) -> (start: Date, end: Date)? { l.max { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) } }
        if let n = longestOf(long.filter(atNight)) { return Night(start: n.start, end: n.end, daytime: false) }
        // Il telefono fermo adesso non è un riposo finito.
        return longestOf(long.filter { !atNight($0) && now.timeIntervalSince($0.end) > 60 }).map { Night(start: $0.start, end: $0.end, daytime: true) }
    }
}
