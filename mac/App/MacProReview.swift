#if os(macOS)
import SwiftUI

// Da validare: i piani scritti dall'IA di un cliente, da approvare, correggere o rifiutare. Comandi `pro.plans.*`.
// La decisione resta nel registro del piano (si può cambiare idea, niente si perde) e il cliente legge
// «Visto da [nome] il [data]». Nessuna parola qui giudica valori o stato di salute.

struct MacReviewView: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var selection: String?
    @State private var open = true

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let all = core.get("pro.plans.list")["plans"].array
        let list = all.filter { open ? $0["review"].str == "unreviewed" : $0["review"].str != "unreviewed" }
        VStack(spacing: 0) {
            MacProProfileBar()
            DeskSplit {
                VStack(spacing: 0) {
                    DeskSegment(selection: $open, options: [(true, String(localized: "Da validare (\(all.filter { $0["review"].str == "unreviewed" }.count))")), (false, "Già validati")]).padding(12)
                    List(list, selection: $selection) { p in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(L10n.s(p["title"].str)).deskType(.body, .semibold)
                                Spacer(minLength: 4)
                                if !open { MacProBadge.review(p["review"].str) }
                            }
                            Text("\(p["client_name"].str) · \(MacPro.kind(p["kind"].str))").deskType(.note).foregroundStyle(DeskSub())
                            Text(L10n.s(open ? String(localized: "Scritto da \(p["written_by"].str) il \(MacPro.when(p["written_at"].str))") : p["seen_label"].str))
                                .deskType(.note).foregroundStyle(DeskSub())
                        }.padding(.vertical, 4).deskSelected(selection == p["id"].str).tag(p["id"].str)
                    }.deskList()
                    .overlay {
                        if list.isEmpty {
                            MacEmptyState(icon: open ? "checkmark.seal" : "tray",
                                          title: open ? L10n.s("Niente da validare") : L10n.s("Nessun piano validato"),
                                          text: open ? L10n.s("Quando l'IA di un cliente scrive un piano e il cliente te lo manda, lo trovi qui.") : L10n.s("I piani che approvi, correggi o rifiuti restano qui."))
                        }
                    }
                }.deskSide(300, 360, 440)
                MacPlanReview(id: selection.flatMap(Int.init)).frame(minWidth: 480)
            }
        }
        .onAppear { if selection == nil { selection = list.first?["id"].str } }
        .onChange(of: open) { _, _ in selection = nil }
        .onChange(of: list.map { $0["id"].str }) { _, ids in if selection == nil || !ids.contains(selection ?? "") { selection = ids.first } }
    }
}

private struct MacPlanReview: View {
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    let id: Int?
    @State private var correcting = false
    @State private var draft = ""
    @State private var note = ""
    @State private var confirmReject = false
    @State private var loadedFor: Int?

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        if let id, !core.get("pro.plans.get", ["id": id])["plan"].isNull {
            let detail = core.get("pro.plans.get", ["id": id])
            let p = detail["plan"]
            let name = core.get("pro.profile.get")["profile"]["name"].str
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    MacCard(title: p["title"].str, icon: "list.bullet.clipboard", area: .more) {
                        HStack(spacing: 8) { MacProBadge.review(p["review"].str); Text(L10n.s(p["client_name"].str)).deskType(.body, .medium) }
                        Text("\(MacPro.kind(p["kind"].str)) · scritto da \(p["written_by"].str) il \(MacPro.when(p["written_at"].str))")
                            .deskType(.note).foregroundStyle(t.sub)
                        if correcting {
                            TextEditor(text: $draft).deskType(.body).frame(minHeight: 180)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.rule)).accessibilityLabel("Testo corretto del piano")
                        } else {
                            Text(L10n.s(p["body"].str)).deskType(.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !p["original_body"].isNull && !correcting {
                            DisclosureGroup("Testo originale dell'IA") {
                                Text(L10n.s(p["original_body"].str)).deskType(.note).foregroundStyle(t.sub).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.deskType(.note)
                        }
                    }
                    MacCard(title: "La tua decisione", icon: "checkmark.seal", area: .more) {
                        TextField("Messaggio per il cliente (facoltativo)", text: $note, axis: .vertical).accessibilityLabel("Messaggio per il cliente (facoltativo)").lineLimit(2...4).textFieldStyle(DeskFieldStyle())
                        Label(L10n.s(name.isEmpty ? L10n.s("Scrivi il tuo nome in alto: comparirà accanto a «Visto da».") : String(localized: "Il cliente leggerà: «Visto da \(name) il \(MacPro.today(core))»")),
                              systemImage: "eye").deskType(.note).foregroundStyle(t.sub)
                        HStack {
                            if correcting {
                                Button("Salva la correzione") { decide("correct") }.buttonStyle(.deskPrimary)
                                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft == p["body"].str)
                                Button("Annulla") { correcting = false }
                            } else {
                                Button("Approva") { decide("approve") }.buttonStyle(.deskPrimary)
                                Button("Correggi…") { draft = p["body"].str; correcting = true }
                                Button("Rifiuta", role: .destructive) { confirmReject = true }
                            }
                        }
                        Text("Ogni decisione resta nel registro del piano: puoi cambiarla dopo, niente si cancella.").deskType(.note).foregroundStyle(t.sub)
                    }
                    let log = detail["reviews"].array
                    if !log.isEmpty {
                        MacCard(title: "Registro delle decisioni", icon: "clock.arrow.circlepath", area: .more) {
                            ForEach(log.reversed(), id: \.id) { r in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(MacPro.outcome(r["decision"].str)) · \(MacPro.seen(r["reviewed_by"].str, r["reviewed_at"].str))").deskType(.body)
                                    if !r["note"].str.isEmpty { Text(L10n.s(r["note"].str)).deskType(.note).foregroundStyle(t.sub) }
                                }
                            }
                        }
                    }
                }.padding(20)
            }
            .background(MacStyle.window)
            .onAppear { reset(for: id, p) }
            .onChange(of: id) { _, _ in reset(for: id, p) }
            .confirmationDialog("Rifiutare questo piano?", isPresented: $confirmReject) {
                Button("Rifiuta", role: .destructive) { decide("reject") }
                Button("Annulla", role: .cancel) {}
            } message: { Text("Il cliente vedrà che non l'hai approvato. Il piano resta nel registro e puoi cambiare decisione.") }
        } else {
            MacEmptyState(icon: "checkmark.seal", title: "Scegli un piano", text: "Qui leggi il piano scritto dall'IA e decidi se approvarlo, correggerlo o rifiutarlo.")
        }
    }

    private func reset(for id: Int, _ p: J) {
        guard loadedFor != id else { return }
        loadedFor = id; correcting = false; note = p["review_note"].str
    }

    private func decide(_ d: String) {
        guard let id else { return }
        var a: [String: Any] = ["id": id, "decision": d, "note": note]
        if d == "correct" { a["body"] = draft }
        if core.perform("pro.plans.review", a) != nil { correcting = false }
    }
}

extension MacPro {
    @MainActor static func today(_ core: CoreStore) -> String {
        let d = MacPro.parse(core.today + L10n.s("T00:00:00")) ?? Date()
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "dd/MM/yyyy"; return f.string(from: d)
    }
    static func outcome(_ decision: String) -> String {
        switch decision { case "approved": return "Approvato"; case "corrected": return "Corretto"; default: return "Non approvato" }
    }
    static func seen(_ by: String, _ at: String) -> String {
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = "dd/MM/yyyy"
        return String(localized: "Visto da \(by) il \(MacPro.parse(at).map { f.string(from: $0) } ?? at)")
    }
}
#endif
