#if os(macOS) || !WC_STORE
import SwiftUI

/// «Tutti i miei dati»: per ogni dato di Salute l'ultimo valore, la data, quanti ce ne sono e «Aggiorna».
/// È una vista della pagina, non un posto nuovo: ogni riga porta all'elenco vero. Ordine fisso, nessun giudizio.
struct HealthAllCard: View {
    let ask: (HealthSheet) -> Void
    /// Porta a un elenco completo, con la voce già aperta.
    let list: HealthOpenList
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""

    private struct Row: Identifiable { let id: String, name: String, last: String, date: String, count: String, history: () -> Void; var update: (title: String, run: () -> Void)? }
    private struct Part: Identifiable { let id: String; let rows: [Row] }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), q = query.trimmingCharacters(in: .whitespaces)
        let parts = all.map { p in Part(id: p.id, rows: q.isEmpty ? p.rows : p.rows.filter { $0.name.localizedStandardContains(q) || $0.last.localizedStandardContains(q) }) }.filter { !$0.rows.isEmpty }
        HealthPanel(title: "Tutti i miei dati") { EmptyView() } content: {
            TextField("Cerca fra i tuoi dati", text: $query).textFieldStyle(DeskFieldStyle()).frame(maxWidth: 320).accessibilityLabel("Cerca fra i tuoi dati").padding(.bottom, 6)
            if parts.isEmpty { Text(L10n.s(q.isEmpty ? "Ancora niente. Registra una misura, aggiungi una visita, un documento o un esame: qui li ritrovi tutti." : "Niente con queste parole.")).deskType(.body).foregroundStyle(t.sub).padding(.vertical, 12) }
            ForEach(parts) { p in
                Text(L10n.s(p.id)).deskType(.body, .semibold).foregroundStyle(t.sub).accessibilityAddTraits(.isHeader).padding(.top, 16).padding(.bottom, 2)
                ForEach(Array(p.rows.enumerated()), id: \.element.id) { i, r in
                    HealthLine(title: r.name, detail: [r.last, r.count].filter { !$0.isEmpty }.joined(separator: " · "), first: i == 0, lines: 1) {
                        Text(verbatim: r.date.isEmpty ? "" : HealthDays.short(r.date, today: core.today)).deskType(.body).foregroundStyle(t.sub).monospacedDigit().deskLead(110)
                    } trail: {
                        Button("Storico", action: r.history).accessibilityLabel(Text("Storico, \(r.name)"))
                        if let u = r.update { Button(L10n.s(u.title), action: u.run).accessibilityLabel(Text(verbatim: "\(L10n.s(u.title)), \(r.name)")) }
                    }
                }
            }
        }
    }

    private var all: [Part] {
        func many(_ n: Int, _ one: String, _ more: String) -> String { n == 1 ? L10n.s(one) : "\(n) \(L10n.s(more))" }
        var measures = HealthSeries.all(core).map { s in
            Row(id: "m-\(s.id)", name: L10n.s(s.kind.label), last: s.rows[0].full, date: s.rows[0].at, count: many(s.rows.count, "1 valore", "valori"), history: { go(.measures, s.id) },
                update: ("Aggiorna", { ask(.measure(s.kind.id, 0, night: nil)) }))
        }
        // Il peso sta in Nutrizione: qui si vede e porta là.
        let weights = core.get("training.body.list").array.filter { $0["kind"].str == "weight" }
        if let w = weights.max(by: { $0["date"].str < $1["date"].str }) {
            measures.append(Row(id: "m-weight", name: L10n.s("Peso"), last: "\(MacFmt.number(w["value"].double, 2)) \(w["unit"].str)", date: w["date"].str, count: many(weights.count, "1 valore", "valori"), history: { DeskUnfold.shared.leave { nav.show(.nutHome) } },
                                update: ("Aggiorna in Nutrizione", { DeskUnfold.shared.leave { nav.ask(.weight) } })))
        }
        let labs = LabSeries.recent(LabSeries.all(core)).map { s in
            Row(id: "e-\(s.id)", name: s.name, last: LabSeries.written(s.last), date: s.last["date"].str, count: many(s.rows.count, "1 valore", "valori"), history: { go(.labs, s.id) }, update: ("Aggiorna", { ask(.lab(0, s.id)) }))
        }
        let agenda = HealthAgendaItem.open(core)
        func next(_ visits: Bool) -> [Row] {
            agenda.filter { $0.visit == visits }.map { x in
                Row(id: "a-\(x.id)", name: x.title, last: x.month ? [HealthFmt.monthYear(x.when), x.detail(core)].filter { !$0.isEmpty }.joined(separator: " · ") : x.detail(core), date: x.month ? "" : x.when, count: "", history: { go(.agenda, x.id) },
                    update: ("Modifica", { ask(visits ? .visit(x.row) : .deadline(x.row)) }))
            }
        }
        let docs = core.get("health.documents.list").array.map { d in
            Row(id: "d-\(d.id)", name: d["title"].str, last: [L10n.kind(d["kind"].str), d["facility"].str].filter { !$0.isEmpty }.joined(separator: " · "), date: d["date"].str, count: "", history: { go(.documents, nil) }, update: ("Modifica", { ask(.document(d["id"].int ?? 0, nil, visit: nil)) }))
        }
        let notes = core.get("health.journal.list").array.map { n in
            Row(id: "n-\(n.id)", name: String(n["text"].str.split(separator: "\n").first ?? "").prefix(90).description, last: "", date: n["at"].str, count: "", history: { go(.notes, nil) }, update: ("Modifica", { ask(.note(n["id"].int ?? 0)) }))
        }
        return [Part(id: "Misure", rows: measures), Part(id: "Esami del sangue", rows: labs), Part(id: "Visite", rows: next(true)), Part(id: "Scadenze", rows: next(false)), Part(id: "Documenti", rows: docs), Part(id: "Note", rows: notes),
                Part(id: "Farmaci e integratori", rows: medicines), Part(id: "Su di te", rows: about), Part(id: "Composizione corporea", rows: readings)]
    }
    private var medicines: [Row] {
        core.get("health.medicines.list", ["today": core.today]).array.map { m in
            let id = m["id"].int ?? 0
            return Row(id: "c-\(id)", name: m["name"].str, last: MedicineText.dose(m), date: m["starts"].str, count: MedicineText.period(m), history: { go(.medicines, nil) }, update: ("Modifica", { ask(.medicine(id)) }))
        }
    }
    private var about: [Row] {
        core.get("health.about.list").array.map { x in
            let id = x["id"].int ?? 0, d = x["date"].str
            return Row(id: "u-\(id)", name: x["text"].str, last: L10n.kind(AboutText.kinds.first { $0.id == x["kind"].str }?.one ?? "Altro"), date: d.count == 10 ? d : "", count: d.count == 10 || d.isEmpty ? "" : AboutText.date(d), history: { go(.about, nil) }, update: ("Modifica", { ask(.about(id)) }))
        }
    }
    private var readings: [Row] {
        core.get("health.composition.list").array.map { x in
            let id = x["id"].int ?? 0
            return Row(id: "k-\(id)", name: x["method"].string ?? L10n.s("Metodo non indicato"), last: BodyValue.line(x), date: x["date"].str, count: "", history: { go(.composition, nil) }, update: ("Modifica", { ask(.reading(id)) }))
        }
    }
    private func go(_ l: HealthList, _ item: String?) { list(l, item) }
}
#endif
