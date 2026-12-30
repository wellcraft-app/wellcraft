import SwiftUI

// Impostazioni → «Abitudini e note» (sul telefono in «Profilo e note»): ciò che la tua IA propone di ricordare, e ciò che le hai confermato.
// Legge e scrive solo con i comandi `context.*`. `explicit: true` dice al nucleo che ha deciso la persona, non un agente.

struct MoreContextScreen: View {
    var body: some View { MorePage(title: "Abitudini e note") { MoreContextBody() } }
}

struct MoreContextBody: View {
    @EnvironmentObject private var core: CoreStore
    /// Nota da dimenticare per sempre, in attesa del sì.
    @State private var erasing: J?

    var body: some View {
        let notes = core.get("context.list")["notes"].array
        let proposed = notes.filter { $0["status"].str == "proposed" }
        let active = notes.filter { $0["status"].str == "confirmed" || $0["status"].str == "expired" }
        // Dimenticate, e note senza una versione confermata (solo proposte rifiutate o superate): si vedono e si eliminano.
        let forgotten = notes.filter { ["forgotten", "rejected", "superseded"].contains($0["status"].str) }
        VStack(alignment: .leading, spacing: 0) {
            if proposed.isEmpty && active.isEmpty && forgotten.isEmpty {
                MoreCard(pad: true, spacing: 0) {
                    Text("Ancora nessuna nota").todayFont(17, .semibold)
                    MoreBody(text: "La tua IA può proporre abitudini e preferenze da ricordare. Valgono solo quelle che confermi tu.")
                }
            }
            if !proposed.isEmpty {
                MoreLabel(text: "Da confermare")
                ForEach(Array(proposed.enumerated()), id: \.offset) { _, n in
                    card(n, change: active.contains { $0["id"].str == n["id"].str }) {
                        MoreButton(title: "Conferma", style: .ghost) { decide("context.confirm", n) }
                        MoreButton(title: "Rifiuta", style: .dangerGhost) { decide("context.reject", n) }
                    }
                }
            }
            if !active.isEmpty {
                MoreLabel(text: "Confermate")
                ForEach(Array(active.enumerated()), id: \.offset) { _, n in
                    card(n) { MoreButton(title: "Dimentica", style: .ghost) { forget(n, hard: false) } }
                }
                MoreNote(text: "Una nota dimenticata non guida più la tua IA. La puoi ripristinare.")
            }
            if !forgotten.isEmpty {
                MoreLabel(text: "Dimenticate e rifiutate")
                ForEach(Array(forgotten.enumerated()), id: \.offset) { _, n in
                    card(n) {
                        if n["status"].str == "forgotten" {
                            MoreButton(title: "Ripristina", style: .ghost) { _ = core.perform("context.restore", ["id": n["id"].str, "explicit": true]) }
                        }
                        MoreButton(title: "Elimina", style: .dangerGhost) { erasing = n }
                    }
                }
            }
        }
        .alert("Eliminare per sempre?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), presenting: erasing) { n in
            Button("Elimina", role: .destructive) { forget(n, hard: true) }
            Button("Annulla", role: .cancel) {}
        } message: { n in Text("«\(n["title"].str)» e la sua storia spariscono da tutti i dispositivi collegati. Non si potrà più recuperare.") }
    }

    private func card<B: View>(_ n: J, change: Bool = false, @ViewBuilder buttons: () -> B) -> some View {
        MoreCard(pad: true, spacing: 10) {
            Text(n["title"].str).todayFont(17, .semibold).fixedSize(horizontal: false, vertical: true)
            if !n["body"].str.isEmpty { MoreBody(text: n["body"].str) }
            MoreNote(text: details(n, change: change))
            HStack(spacing: 10) { buttons() }.padding(.top, 10)
        }
        .padding(.bottom, 10)
    }

    private func details(_ n: J, change: Bool) -> String {
        var out = [L10n.s(Self.kinds[n["kind"].str] ?? "Nota"), L10n.s(Self.areas[n["area"].str] ?? "Generale")]
        if n["status"].str == "proposed" { out.append(change ? L10n.s("cambia una nota che hai confermato") : n["source"].str.hasPrefix("agent:") ? L10n.s("proposta dalla tua IA") : L10n.s("proposta")) }
        if n["status"].str == "rejected" { out.append(L10n.s("rifiutata")) }
        if n["status"].str == "superseded" { out.append(L10n.s("mai confermata")) }
        if n["status"].str == "expired" { out.append(L10n.s("scaduta")) } else if n["review_due"].bool { out.append(L10n.s("da rivedere: vale ancora?")) }
        return out.joined(separator: " · ")
    }
    private func decide(_ cmd: String, _ n: J) {
        _ = core.perform(cmd, ["id": n["id"].str, "version": n["version"].int ?? 1, "explicit": true])
    }
    private func forget(_ n: J, hard: Bool) {
        _ = core.perform("context.forget", ["id": n["id"].str, "hard": hard, "preview": false, "explicit": true])
    }

    private static let kinds = ["habit": "Abitudine", "preference": "Preferenza", "constraint": "Vincolo", "event": "Evento", "routine": "Routine", "note": "Nota"]
    private static let areas = ["nutrition": "Nutrizione", "training": "Allenamento", "pantry": "Credenza", "health": "Salute", "general": "Generale"]
}
