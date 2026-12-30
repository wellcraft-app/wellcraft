#if os(macOS)
import SwiftUI

/// Collegare la propria IA: nel primo avvio e in Impostazioni → La tua IA. Qui si sceglie e si controlla; l'accesso si fa nel
/// programma ufficiale, mai in WellCraft.
struct AssistantConnect: View {
    /// Le due parti affiancate, in un riquadro largo.
    var wide = false
    @ObservedObject private var ai = Assistant.shared
    @Environment(\.colorScheme) private var scheme
    @State private var pick = Assistant.shared.kind ?? .claude
    @State private var status = Status.checking
    @State private var round = 0
    @State private var checked = false
    @State private var note: String?
    @State private var others = false
    enum Status { case checking, missing, loggedOut, ready }
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        (wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 44)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))) {
            inside
            guide
        }
        .task(id: "\(pick.rawValue)\(round)") { await look() }
        .onChange(of: pick, initial: true) { _, k in checked = UserDefaults.standard.bool(forKey: "assistant.checked.\(k.rawValue)") }
    }

    private func look() async {
        status = .checking
        guard let p = AssistantPrograms.find(pick) else { status = .missing; return }
        let ok = await pick.adapter.loggedIn(p)
        if !Task.isCancelled { status = ok ? .ready : .loggedOut }
    }

    // MARK: Dentro WellCraft

    private var inside: some View {
        MacCard(title: "Parla con la tua IA in WellCraft") {
            Text("Usi l’abbonamento che hai già. Prima di scrivere ti mostra che cosa cambia e aspetta la tua conferma.").todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true)
            DeskSegment(selection: $pick, options: AssistantKind.allCases.map { ($0, $0.name) })
            state
            Divider()
            whoReads
            privacy
            if ai.kind == pick {
                HStack(spacing: 12) {
                    // Il programma può sparire o scollegarsi dopo la scelta: allora lo dice già la riga sopra, e «Attiva» sarebbe falso.
                    if status == .ready { HStack(spacing: 6) { CraftIcon(name: "tick", size: 16).accessibilityHidden(true); Text("Attiva in WellCraft") }.todayFont(15, .semibold) }
                    Spacer(minLength: 8)
                    Button("Non usarla più qui") { ai.use(nil) }.buttonStyle(.deskLink)
                }
            } else if status == .ready {
                Button { ai.use(pick) } label: { Text(String(localized: "Usa \(pick.name) in WellCraft")) }.buttonStyle(.deskPrimary).disabled(!checked)
                if !checked { line("Segna «Ho controllato» per continuare.") }
            }
        }
    }
    private func line(_ s: String) -> some View { Text(L10n.s(s)).todayFont(14).foregroundStyle(t.sub).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private var state: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch status {
            case .checking: HStack(spacing: 8) { ProgressView().controlSize(.small).accessibilityHidden(true); Text("Controllo…").todayFont(14).foregroundStyle(t.sub) }
            case .ready: HStack(spacing: 6) { CraftIcon(name: "tick", size: 16).accessibilityHidden(true); Text(String(localized: "\(pick.program) è installato e collegato al tuo account")).todayFont(14) }
            case .missing:
                Text(MacLocalAI.ready && MacLocalAI.installed ? String(localized: "Non trovo \(pick.program), il programma ufficiale che serve qui. Installalo dal sito, oppure copia il testo qui sotto e fatti guidare.") : String(localized: "Non trovo \(pick.program), il programma ufficiale che serve qui. Installalo dal sito.")).todayFont(14)
                HStack(spacing: 12) { Link("Apri il sito ufficiale", destination: pick.site).buttonStyle(.deskLink); again }
            case .loggedOut:
                Text(String(localized: "\(pick.program) c’è, ma non è collegato al tuo account. Apri il Terminale, scrivi «\(pick.login)» e segui i passaggi.")).todayFont(14)
                HStack(spacing: 12) { Button("Copia il comando") { MoreClipboard.copy(pick.login) }.buttonStyle(.deskLink); again }
            }
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var again: some View { Button("Controlla di nuovo") { round += 1 }.buttonStyle(.deskLink) }

    /// A chi arrivano i dati, sempre in vista accanto alla scelta: nella chat non c'è un avviso.
    private var whoReads: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(pick == .claude ? "I tuoi messaggi, gli allegati e ciò che Claude legge per risponderti arrivano ad Anthropic." : "I tuoi messaggi, gli allegati e ciò che ChatGPT legge per risponderti arrivano a OpenAI.").todayFont(14)
            line("Se cambi programma a metà di una conversazione, il nuovo riceve anche ciò che vi siete già detti, tranne le aree che nel frattempo hai chiuso.")
            line("Con «Chiedi un parere anche a…» ogni modello scelto riceve la domanda e la conversazione, con gli allegati. Se avete toccato Salute o il Diario riceve solo la domanda. Consumi gli abbonamenti di tutti.")
        }.fixedSize(horizontal: false, vertical: true)
    }

    /// WellCraft non può leggere queste impostazioni: porta dove si cambiano e ricorda solo che la persona ha guardato.
    private var privacy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Se usi un piano personale, controlla che i tuoi dati non servano ad addestrare i modelli.").todayFont(14)
            if pick == .chatgpt { line("In ChatGPT: Impostazioni, Controlli dei dati, spegni «Migliora il modello per tutti». In Codex spegni anche «Include environments».") }
            HStack(spacing: 14) {
                Link("Apri le impostazioni", destination: URL(string: pick == .claude ? "https://claude.ai/settings/data-privacy-controls" : "https://chatgpt.com/")!).buttonStyle(.deskLink)
                Toggle("Ho controllato", isOn: Binding(get: { checked }, set: { checked = $0; UserDefaults.standard.set($0, forKey: "assistant.checked.\(pick.rawValue)") })).toggleStyle(DeskCheck()).todayFont(14)
            }
            line("WellCraft non può vedere questa scelta: la controlli tu.")
        }.fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Fuori da WellCraft

    private var guide: some View {
        MacCard(title: "Usala anche dalla sua app") {
            if MacLocalAI.ready, MacLocalAI.installed { line("Copia questo testo e incollalo in una chat nuova di Claude o ChatGPT. Ti guida lei, un passo alla volta.") }
            if !MacLocalAI.ready { line("In questa copia dell'app manca il collegamento: scarica di nuovo WellCraft.") }
            else if !MacLocalAI.installed { line("Prima sposta WellCraft nella cartella Applicazioni e riaprila da lì.") }
            else {
                HStack(spacing: 14) {
                    Button("Copia il testo") { copy(AssistantGuide.text, "Testo copiato: incollalo in una chat nuova.") }.buttonStyle(DeskButtonStyle(kind: status == .ready ? .normal : .primary))
                    Button("Collega Claude") { MacLocalAI.connect { note = $0 } }.buttonStyle(.deskLink)
                }
                if let note { line(note) }
            }
            DisclosureGroup(isExpanded: $others) {
                VStack(alignment: .leading, spacing: 8) {
                    line("Muse e altri programmi possono leggere e scrivere in WellCraft dalla loro finestra. «Chiedi», qui dentro, funziona con Claude e ChatGPT.")
                    line("In Muse scrivi /settings e spegni «Contributor mode» prima di collegarlo: finché è acceso, le sue condizioni vietano di inviare dati personali.")
                    if MacLocalAI.ready, MacLocalAI.installed {
                        HStack(spacing: 14) {
                            Button("Copia per Claude Code") { copy(MacLocalAI.command, "Comando copiato: incollalo nel Terminale.") }
                            Button("Copia per altre app") { copy(MacLocalAI.config, "Configurazione copiata: incollala nelle impostazioni MCP dell'app.") }
                        }.buttonStyle(.deskLink)
                    }
                }.padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text("Altre IA").todayFont(15, .semibold) }
        }
    }
    private func copy(_ text: String, _ done: String) { MoreClipboard.copy(text); note = L10n.s(done); AccessibilityNotification.Announcement(L10n.s(done)).post() }
}

/// Il testo da incollare nella propria IA. È per un'altra IA, non un'etichetta: sta qui intero nelle due lingue, non nel catalogo.
@MainActor enum AssistantGuide {
    static var codex: String { MacLocalAI.command.replacingOccurrences(of: "claude mcp add --scope user wellcraft --", with: "codex mcp add wellcraft --") }
    static var text: String { L10n.isItalian ? italian : english }

    private static var italian: String { """
    Aiutami a collegarti a WellCraft, un'app per il mio benessere che ho installato su questo Mac. Io non sono una persona tecnica: guidami con parole semplici, un passo alla volta, e aspetta la mia risposta prima di passare al successivo.

    Prima di tutto dimmi se in questa chat puoi eseguire comandi sul mio Mac. Se puoi, fai tu i passaggi, spiegandomi ogni comando e chiedendomi il permesso prima di eseguirlo. Se non puoi, dimmi che cosa aprire e che cosa incollare. Se da qui non è possibile collegarti, dimmelo subito e indicami quale app o programma ufficiale della tua azienda serve.

    I passi
    1. Controlla che il programma ufficiale della tua azienda sia installato e che io abbia fatto l'accesso con il mio abbonamento. Se manca, indicami solo il sito ufficiale. Password e codici li inserisco io: non chiedermeli mai in chat.
    2. Collega WellCraft con il comando adatto a te:
       - Claude Code: \(MacLocalAI.command)
       - Codex, di ChatGPT: \(codex)
       - altro programma, con questa configurazione MCP:
    \(MacLocalAI.config)
       Se WellCraft è già collegato, dimmelo e non creare un doppione.
    3. Fammi aprire WellCraft, in Impostazioni, La tua IA. Lì scelgo io che cosa puoi leggere, aggiungere o eliminare, area per area. Spiegami le scelte, ma non decidere al posto mio.
    4. Fai una prova: chiama lo strumento di WellCraft che verifica il collegamento, senza leggere i miei dati. Dimmi se funziona.
    5. Chiudi dicendomi che cosa ho acceso, come spegnerlo e una prima cosa utile da chiederti.

    Regole
    - Usa solo i comandi scritti qui. Non aprire né modificare direttamente i file di WellCraft.
    - Non cambiare altre impostazioni del Mac e non togliere protezioni.
    - Non leggere i miei dati durante la configurazione e non chiedermi informazioni sulla salute.
    - Se qualcosa non funziona, fermati, spiegami l'errore in una frase e proponi un solo rimedio.
    """ }

    private static var english: String { """
    Help me connect you to WellCraft, a wellbeing app I installed on this Mac. I am not a technical person: guide me in plain words, one step at a time, and wait for my answer before moving to the next step.

    First of all, tell me whether you can run commands on my Mac from this chat. If you can, do the steps yourself, explaining each command and asking for my permission before you run it. If you can't, tell me what to open and what to paste. If you can't be connected from here, tell me right away and name the official app or program from your company that I need.

    The steps
    1. Check that your company's official program is installed and that I have signed in with my subscription. If it is missing, point me only to the official website. I enter passwords and codes myself: never ask for them in chat.
    2. Connect WellCraft with the command that fits you:
       - Claude Code: \(MacLocalAI.command)
       - Codex, by ChatGPT: \(codex)
       - another program, with this MCP configuration:
    \(MacLocalAI.config)
       If WellCraft is already connected, tell me and don't create a duplicate.
    3. Have me open WellCraft, in Settings, Your AI. There I choose what you can read, add or delete, area by area. Explain the choices, but don't decide for me.
    4. Run a test: call the WellCraft tool that checks the connection, without reading my data. Tell me if it works.
    5. Finish by telling me what I turned on, how to turn it off, and one useful thing to ask you first.

    Rules
    - Use only the commands written here. Don't open or edit WellCraft's files directly.
    - Don't change other settings on the Mac and don't remove protections.
    - Don't read my data during setup and don't ask me for health information.
    - If something doesn't work, stop, explain the error in one sentence and suggest a single fix.
    """ }
}
#endif
