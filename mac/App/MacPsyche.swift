import SwiftUI

/// Il foglio di una voce del Diario: nuova, da rileggere o da correggere. Respiro e pause hanno il tempo.
struct MacPsycheEntryEditor: View {
    let editor: PsycheEditor
    @EnvironmentObject private var core: CoreStore
    @DeskDismiss() private var dismiss
    @Environment(\.deskPanelToken) private var token
    @State private var text: String
    @State private var minutes: Int
    @State private var started: Date?
    @State private var leaving = false
    private var unsaved: Bool { started != nil || text != editor.text }
    private var name: String { JournalWords.title(J(["prompt": editor.promptKey, "kind": editor.kind, "title": editor.title])) }

    init(editor: PsycheEditor) {
        self.editor = editor
        _text = State(initialValue: editor.text); _minutes = State(initialValue: max(1, editor.minutes))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(name).deskType(.big, .semibold).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: leave) { Image(systemName: "xmark") }
                    .buttonStyle(.deskIcon).deskCancel().accessibilityLabel("Chiudi")
            }
            if !editor.prompt.isEmpty { Text(L10n.s(editor.prompt)).deskType(.body).foregroundStyle(DeskSub()) }
            if editor.timed { timer }
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.s(editor.timed ? L10n.s("Una nota, se vuoi") : L10n.s("Testo"))).deskType(.body, .medium)
                TextEditor(text: $text).deskType(.body).frame(minHeight: 180)
                    .padding(8).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(L10n.s(editor.timed ? L10n.s("Nota") : L10n.s("Testo della voce")))
            }
            HStack {
                if editor.entry != nil { Button("Elimina", role: .destructive) { remove() }.buttonStyle(.desk) }
                Spacer()
                Button("Annulla", action: leave).buttonStyle(.desk)
                if started == nil {
                    Button(L10n.s(editor.timed ? L10n.s("Segna come fatta") : L10n.s("Salva"))) { save(minutes: minutes, completed: true) }
                        .buttonStyle(.deskPrimary).keyboardShortcut(.return, modifiers: .command)
                        .disabled(!editor.timed && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .deskUnsaved(unsaved).deskSheet(width: 560, pad: 22)
        .interactiveDismissDisabled(unsaved)
        .confirmationDialog("Uscire senza salvare?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Esci senza salvare", role: .destructive) { dismiss() }
            Button("Continua", role: .cancel) {}
        }
    }
    /// Nel riquadro aperto la domanda compare lì.
    private func leave() { if let token { DeskUnfold.shared.back(token) } else if unsaved { leaving = true } else { dismiss() } }
    /// Senza domanda: si torna indietro con «Annulla», come nel resto della Desk.
    private func remove() { if let id = editor.entry, UndoCenter.shared.remove(core, "mind.entries.delete", ["id": id], name: name) { dismiss() } }

    @ViewBuilder private var timer: some View {
        if let started {
            TimelineView(.periodic(from: started, by: 1)) { c in
                let left = max(0, minutes * 60 - Int(c.date.timeIntervalSince(started)))
                HStack(spacing: 16) {
                    Text(L10n.s(String(format: "%d:%02d", left / 60, left % 60)))
                        .deskType(.title, .semibold).monospacedDigit()
                        .accessibilityLabel("Restano \(left / 60) minuti e \(left % 60) secondi")
                    Button(L10n.s(left == 0 ? L10n.s("Fatto, salva") : L10n.s("Ferma e salva"))) {
                        let done = Int((Double(minutes * 60 - left) / 60).rounded())
                        save(minutes: left == 0 ? minutes : done, completed: left == 0)
                    }.buttonStyle(.deskPrimary)
                }
            }
        } else {
            HStack(spacing: 12) {
                DeskStep(String(localized: "Durata: \(minutes) \(minutes == 1 ? L10n.s("minuto") : L10n.s("minuti"))"), value: $minutes, in: 1...60)
                Button("Inizia") { started = Date() }.buttonStyle(.deskPrimary)
            }
        }
    }

    private func save(minutes: Int, completed: Bool) {
        var args: [String: Any] = ["body": text]
        if let id = editor.entry { args["id"] = id } else {
            args["kind"] = editor.kind; args["date"] = core.today; args["title"] = editor.title
            args["prompt"] = editor.promptKey; args["completed"] = completed
            if editor.timed { args["minutes"] = minutes }
            // Il giorno è quello in cui si è cominciato, anche se intanto è passata la mezzanotte.
            if let started { let s = CoreStore.stamp(started); args["date"] = s.date; args["at"] = s.at }
        }
        if core.perform("mind.entries.save", args) != nil { dismiss() }
    }
}
