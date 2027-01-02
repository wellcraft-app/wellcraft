import Foundation

/// Perché un carico è cambiato: il nucleo lo scrive in italiano (`core/src/calc.rs`, `training.rs`, `training_a.rs`) e così resta in archivio.
/// Qui si traduce solo ciò che si mostra, frase per frase, con le stesse parole di Windows. Una frase non in elenco, come quelle scritte dalla persona, resta com'è.
extension L10n {
    static func reason(_ it: String) -> String {
        if isItalian || it.isEmpty { return it }
        let whole = s(it)
        if whole != it { return whole }
        let out = reasons.reduce(it) { text, r in r.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: r.1) }
        // Il nucleo scrive i decimali con la virgola.
        return out == it ? it : out.replacingOccurrences(of: "([0-9]),([0-9])", with: "$1.$2", options: .regularExpression)
    }

    private static let reasons: [(NSRegularExpression, String)] = [
        ("Due sedute di fila sotto l'obiettivo", "Two workouts in a row below the goal"),
        ("Obiettivo non ancora raggiunto in tutte le serie", "Goal not reached in every set yet"),
        ("Tutte le serie all'obiettivo con le ripetizioni in riserva previste", "Every set at the goal with the planned reps in reserve"),
        ("Calibrazione conclusa", "Calibration finished"),
        ("Non tutte le serie previste sono state fatte", "Not all planned sets were done"),
        ("Nessuna serie di lavoro confrontabile in questa seduta.", "No comparable working set in this workout."),
        ("Non tutte le serie sono arrivate al tetto dell'intervallo: il carico resta e si consolida.", "Not every set reached the top of the range: the load stays, to settle in."),
        ("Una serie è rimasta sotto il minimo: il carico resta e si consolida.", "One set stayed below the minimum: the load stays, to settle in."),
        ("Non tutte le serie sono arrivate al minimo dell'intervallo: il carico resta e si consolida.", "Not every set reached the bottom of the range: the load stays, to settle in."),
        ("Senza RIR registrato si sale al massimo di un gradino.", "Without a logged RIR it goes up one step at most."),
        ("Ripetizioni oltre l'intervallo, ma RIR non registrato: sale solo di un gradino.", "Reps above the range, but no RIR logged: it goes up only one step."),
        ("Ripetizioni sotto l'intervallo e RIR non registrato: scende di un gradino.", "Reps below the range and no RIR logged: it goes down one step."),
        ("RIR non registrato: carico invariato, obiettivo di ripetizioni prudente.", "RIR not logged: load unchanged, cautious rep goal."),
        ("Obiettivo centrato: dentro la seduta il carico resta, la progressione si decide a fine seduta.", "Goal met: the load stays during the workout, progression is decided at the end."),
        ("È la prima volta con questo esercizio: il peso si regola subito.", "It’s the first time with this exercise: the weight adjusts right away."),
        ("Senza carico si muovono solo le ripetizioni obiettivo.", "With no load, only the rep goal changes."),
        ("%@ sedute di fila sotto l'obiettivo: scarico di circa il %@% e si riparte dal minimo dell'intervallo.", "%@ workouts in a row below the goal: deload of about %@% and restart from the bottom of the range."),
        ("%@ ripetizioni con RIR %@: dentro l'intervallo, la prossima punta a %@.", "%@ reps with RIR %@: within the range, aim for %@ next time."),
        ("Tetto dell'intervallo (%@) con RIR %@: sale di un gradino e si riparte da %@.", "Top of the range (%@) with RIR %@: it goes up one step and restarts from %@."),
        ("%@ ripetizioni con RIR %@ (obiettivo %@ con RIR %@): circa %@ in più del previsto.", "%@ reps with RIR %@ (goal %@ with RIR %@): about %@ more than planned."),
        ("%@ ripetizioni con RIR %@ (obiettivo %@ con RIR %@): circa %@ in meno del previsto.", "%@ reps with RIR %@ (goal %@ with RIR %@): about %@ fewer than planned."),
        ("%@ ripetizioni con RIR %@, obiettivo %@ con RIR %@.", "%@ reps with RIR %@, goal %@ with RIR %@."),
        ("Un gradino dell'attrezzo sarebbe un salto troppo grande: il carico resta %@ kg.", "One step on this equipment would be too big a jump: the load stays at %@ kg."),
    ].compactMap { it, en in
        let pattern = NSRegularExpression.escapedPattern(for: it).replacingOccurrences(of: "%@", with: "(-?[0-9]+(?:[.,][0-9]+)?)")
        var n = 0, out = ""
        for (i, part) in en.components(separatedBy: "%@").enumerated() { if i > 0 { n += 1; out += "$\(n)" }; out += part }
        return (try? NSRegularExpression(pattern: pattern)).map { ($0, out) }
    }
}
