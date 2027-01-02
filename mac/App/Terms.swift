#if os(macOS)
import SwiftUI
import CryptoKit

/// Condizioni d'uso al primo avvio. Il testo sta solo qui, nelle due lingue, fuori dal catalogo: si cambia in un posto.
///
/// Testo approvato il 30 dicembre 2026: non si cambia senza una nuova approvazione. L'accettazione vale per questo testo, in una
/// delle due lingue: se cambia una lettera cambia l'impronta, e l'app lo richiede. Chi aveva accettato la bozza lo rivede.
enum DeskTerms {
    /// Lo legge `scripts/rilascio-desk.sh`: con una bozza il rilascio si ferma.
    static let draft = false
    static let version = 1
    static let dated = "2026-12-30"

    struct Words {
        let title: String, points: [(String, String)], accept: String
        let limits: String, limitsText: String, acceptLimits: String
        let enter: String, privacy: String, hint: String, missingLimits: String, missingTerms: String, export: String
        /// Ciò che la persona accetta: se cambia una lettera, cambia l'impronta.
        var whole: String { ([title] + points.flatMap { [$0.0, $0.1] } + [accept, limits, limitsText, acceptLimits]).joined(separator: "\n") }
        var print: String { SHA256.hash(data: Data(whole.utf8)).map { String(format: "%02x", $0) }.joined() }
    }

    static var words: Words { L10n.isItalian ? it : en }

    static let it = Words(
        title: "Prima di iniziare",
        points: [
            ("Che cos'è.", "WellCraft è un diario personale, gratuito e a codice aperto, per allenamento, alimentazione, salute e benessere. Conserva e mostra ciò che inserisci. La sviluppa Luca Pileri: contatti@wellcraft.eu."),
            ("Che cosa non è.", "Non è un dispositivo medico. Non fa diagnosi, non interpreta esami e non sostituisce un medico. Non controlla dosi e interazioni dei farmaci che scrivi. Un promemoria può non arrivare: non affidarti solo a quello. Per la tua salute rivolgiti a un professionista; in emergenza chiama il 112."),
            ("Allenamento e alimentazione.", "Schede, carichi e fabbisogni sono stime e proposte, non prescrizioni: decidi tu se seguirle. I valori degli alimenti vengono da banche dati o da te e possono essere imprecisi. Se hai una malattia, un infortunio o un disturbo alimentare, o se sei in gravidanza o in allattamento, chiedi prima a un professionista."),
            ("I tuoi dati.", "Stanno sui tuoi dispositivi e li custodisci tu. Se attivi la sincronizzazione, una copia cifrata sta anche sul server che scegli tu. Salva una copia ogni tanto: noi non li abbiamo e non possiamo recuperarli."),
            ("La tua IA.", "Se colleghi un servizio di IA, lo scegli tu. Ciò che gli permetti di leggere viene inviato a quel servizio, secondo le sue condizioni. Se chiedi a più servizi insieme, viene inviato a ognuno. Le risposte possono essere sbagliate: controllale prima di usarle e non usarle per decidere cure o farmaci."),
            ("Età.", "Devi avere almeno 18 anni."),
            ("Licenza.", "Il codice è distribuito con la Mozilla Public License 2.0. Il nome e il logo WellCraft sono riservati."),
        ],
        accept: "Ho almeno 18 anni, ho letto le condizioni d'uso e le accetto.",
        limits: "Limiti di responsabilità",
        limitsText: "WellCraft è gratuito e fornito così com'è. Nei limiti consentiti dalla legge, chi lo sviluppa non risponde dei danni causati dall'uso dell'app, dalle risposte dei servizi di IA che hai collegato o da dati che non hai ricontrollato. Restano fermi la responsabilità per dolo e colpa grave, quella per morte o danni alla persona quando la legge non permette di escluderla, e i diritti inderogabili dei consumatori.",
        acceptLimits: "Ho letto i limiti di responsabilità e li accetto in modo specifico.",
        enter: "Entra in WellCraft", privacy: "Informativa sulla privacy", hint: "Per entrare spunta le due caselle.", missingLimits: "Manca la seconda casella, qui sotto", missingTerms: "Manca la prima casella, più in alto",
        export: "Esporta i tuoi dati")

    static let en = Words(
        title: "Before you start",
        points: [
            ("What it is.", "WellCraft is a free, open source personal log for training, nutrition, health and wellbeing. It stores and shows what you enter. It is developed by Luca Pileri: contatti@wellcraft.eu."),
            ("What it is not.", "It is not a medical device. It does not diagnose, interpret test results or replace a doctor. It does not check doses or interactions of the medicines you write down. A reminder may fail to arrive: do not rely on it alone. For your health, ask a professional; in an emergency call 112 or your local emergency number."),
            ("Training and nutrition.", "Programs, loads and energy needs are estimates and suggestions, not prescriptions: you decide whether to follow them. Food values come from databases or from you and may be inaccurate. If you have a medical condition, an injury or an eating disorder, or if you are pregnant or breastfeeding, ask a professional first."),
            ("Your data.", "It stays on your devices and you look after it. If you turn on sync, an encrypted copy is also kept on the server you choose. Save a copy from time to time: we do not have it and cannot recover it."),
            ("Your AI.", "If you connect an AI service, you choose it. What you let it read is sent to that service under its own terms. If you ask more than one service at once, it is sent to each of them. Its answers may be wrong: check them before using them, and do not use them to decide on treatments or medicines."),
            ("Age.", "You must be at least 18."),
            ("License.", "The code is released under the Mozilla Public License 2.0. The WellCraft name and logo are reserved."),
        ],
        accept: "I am at least 18, I have read the terms of use and I accept them.",
        limits: "Limits of liability",
        limitsText: "WellCraft is free and provided as is. To the extent permitted by law, its developer is not liable for damage caused by use of the app, by answers from AI services you connected, or by data you did not check. This does not limit liability for wilful misconduct or gross negligence, liability for death or personal injury where the law does not allow it to be excluded, or mandatory consumer rights.",
        acceptLimits: "I have read the limits of liability and I specifically accept them.",
        enter: "Enter WellCraft", privacy: "Privacy policy", hint: "To enter, tick both boxes.", missingLimits: "The second box is still empty, below", missingTerms: "The first box is still empty, further up",
        export: "Export your data")
}

/// Che cosa la persona ha accettato, e quando. Resta su questo Mac, fuori dall'archivio: non si sincronizza, non si esporta e non tocca
/// i dati che ci sono già. Ogni accettazione è una riga nuova.
@MainActor
final class DeskTermsRecord: ObservableObject {
    static let shared = DeskTermsRecord()
    static let key = "desk.terms.accepted"
    @Published private(set) var list: [[String: String]]
    private let store: UserDefaults?

    /// Con un archivio di prova la scelta non resta fra un avvio e l'altro; la copia di prova degli aggiornamenti la riceve all'avvio.
    init(store: UserDefaults? = CraftLaunch.remembers || DeskUpdates.isTest ? .standard : nil) {
        self.store = store
        list = store?.array(forKey: Self.key) as? [[String: String]] ?? []
    }

    /// L'ultima accettazione del testo di oggi, in una delle due lingue. Quella di un testo diverso resta scritta ma non basta.
    var last: [String: String]? { list.last { $0["version"] == String(DeskTerms.version) && [DeskTerms.it.print, DeskTerms.en.print].contains($0["fingerprint"] ?? "") } }

    func accept(_ w: DeskTerms.Words) {
        list.append(["version": String(DeskTerms.version), "at": ISO8601DateFormatter().string(from: Date()), "fingerprint": w.print, "language": L10n.isItalian ? "it" : "en"])
        store?.set(list, forKey: Self.key)
    }

    /// Da mostrare adesso. Nelle catture e nei collaudi solo se richiesta.
    var needed: Bool {
        guard last == nil else { return false }
        #if DEBUG
        if !CraftLaunch.remembers || CraftLaunch.capture { return CraftLaunch.args.contains("--mac-condizioni") }
        #endif
        return true
    }
}

/// Le condizioni prima, il resto dopo: vale per ogni finestra dell'app.
struct DeskTermsFirst<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ObservedObject private var record = DeskTermsRecord.shared

    var body: some View {
        if record.needed { DeskTermsGate().environmentObject(CoreStore.shared) } else { content() }
    }
}

/// Sta al posto dell'app finché non si accetta: niente da chiudere, saltare o aggirare. L'archivio è già aperto e resta com'è.
/// Chi ha già dei dati può esportarli anche senza accettare.
struct DeskTermsGate: View {
    @ObservedObject var record: DeskTermsRecord = .shared
    @EnvironmentObject private var core: CoreStore
    @Environment(\.colorScheme) private var scheme
    @State private var terms = false
    @State private var limits = false
    @State private var export = MoreExportState()
    /// Il benvenuto, prima delle condizioni. Chi l'ha già passato e ha chiuso l'app riparte dalle condizioni.
    @State private var welcome = !UserDefaults.standard.bool(forKey: Self.seen) || !CraftLaunch.remembers
    static let seen = "desk.benvenuto.visto"
    /// Prima del benvenuto, la lingua: solo a chi comincia e non ne ha già scelta una per l'app.
    @State private var language = !CraftLaunch.remembers || (L10n.chosen == "system" && !UserDefaults.standard.bool(forKey: Self.seen))
    /// Solo a chi comincia: con dei dati, o con condizioni già accettate una volta, si vedono solo le condizioni.
    private var fresh: Bool {
        #if DEBUG
        if CraftLaunch.args.contains("--desk-benvenuto") { return record.list.isEmpty }   // l'archivio della prova ha sempre dei dati
        #endif
        return record.list.isEmpty && !owns
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        Group {
            if fresh, welcome, language {
                LanguageFirst { L10n.start(in: $0); core.refresh(); withAnimation(DeskMotion.swap(true)) { language = false } }.transition(.opacity)
            } else if fresh, welcome {
                DeskWelcomePage { if CraftLaunch.remembers { UserDefaults.standard.set(true, forKey: Self.seen) }; withAnimation(DeskMotion.swap(true)) { welcome = false } }.transition(.opacity)
            } else { conditions(t).transition(.opacity) }
        }
        .frame(minWidth: 620, minHeight: 460)
        .foregroundStyle(t.ink).background(t.background).ignoresSafeArea()
        .moreExporter($export)
        #if DEBUG
        .onAppear { MacDeskCheck.startTerms() }
        #endif
        .alert(item: $core.failure) { f in Alert(title: Text("Non è riuscito"), message: Text(L10n.s(f.message))) }
    }
    private func conditions(_ t: CraftTheme) -> some View {
        let w = DeskTerms.words
        return ScrollViewReader { page in VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(verbatim: w.title).deskType(.title, .semibold).tracking(-0.6).accessibilityAddTraits(.isHeader)
                    DeskTermsText(words: w, terms: $terms, limits: $limits)
                }
                .frame(maxWidth: 640, alignment: .leading).padding(.horizontal, 28).padding(.top, 52).padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            Rectangle().fill(t.edge.opacity(0.5)).frame(height: 1).accessibilityHidden(true)
            VStack(alignment: .trailing, spacing: 10) {
                // Una riga sua, sempre al suo posto: accanto al pulsante, a finestra stretta, si tagliava.
                Button { withAnimation(DeskMotion.swap(true)) { page.scrollTo(terms ? DeskTermsText.limitsBox : DeskTermsText.termsBox, anchor: .center) } } label: {
                    Text(verbatim: terms == limits ? w.hint : terms ? w.missingLimits : w.missingTerms).fixedSize()
                }.buttonStyle(.deskLink).opacity(terms && limits ? 0 : 1).disabled(terms && limits).accessibilityHidden(terms && limits)
                HStack(spacing: 16) {
                    Link(destination: CraftLinks.privacy) { Text(verbatim: w.privacy) }.buttonStyle(.deskLink).fixedSize()
                    if owns { Button { core.prepareFullExport(into: &export) } label: { Text(verbatim: w.export) }.buttonStyle(.deskLink).fixedSize() }
                    Spacer(minLength: 8)
                    if fresh { Button("Indietro") { withAnimation(DeskMotion.swap(true)) { welcome = true } }.buttonStyle(.desk).keyboardShortcut(.cancelAction) }
                    Button { record.accept(w); DeskUpdates.shared.look() } label: { Text(verbatim: w.enter) }
                        .buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).disabled(!(terms && limits))
                }
            }
            .frame(maxWidth: 640).padding(.horizontal, 28).padding(.vertical, 14).frame(maxWidth: .infinity)
        } }
    }
    private var owns: Bool { !core.get("today.page", ["date": core.today, "now": core.nowTime])["first_run"].bool }
}

/// Il testo intero. Con le caselle al primo avvio, senza quando si rilegge.
struct DeskTermsText: View {
    let words: DeskTerms.Words
    var terms: Binding<Bool>?
    var limits: Binding<Bool>?
    static let termsBox = "condizioni", limitsBox = "limiti"
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(words.points.enumerated()), id: \.offset) { i, p in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(i + 1).").deskType(.body).foregroundStyle(t.sub).monospacedDigit().frame(width: 20, alignment: .trailing).accessibilityHidden(true)
                    (Text(verbatim: p.0).fontWeight(.semibold) + Text(verbatim: " " + p.1)).deskType(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }   // Mai `.combine`: unito, il testo selezionabile sparisce per VoiceOver.
            }
            if let terms { box(words.accept, terms).id(Self.termsBox) }
            Text(verbatim: words.limits).deskType(.head, .semibold).padding(.top, 14).accessibilityAddTraits(.isHeader)
            Text(verbatim: words.limitsText).deskType(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let limits { box(words.acceptLimits, limits).id(Self.limitsBox) }
        }
    }
    private func box(_ s: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) { Text(verbatim: s).deskType(.body, .semibold).fixedSize(horizontal: false, vertical: true).padding(.leading, 4) }
            .toggleStyle(DeskCheck()).padding(.vertical, 6)
    }
}

/// In Impostazioni, «Fonti e licenze»: il testo si rilegge quando si vuole, con la data in cui è stato accettato.
struct DeskTermsAgain: View {
    @ObservedObject private var record = DeskTermsRecord.shared
    @State private var open = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark), w = DeskTerms.words
        VStack(alignment: .leading, spacing: 8) {
            Text("Condizioni d'uso").deskType(.head, .semibold).accessibilityAddTraits(.isHeader)
            if let at = record.last?["at"].flatMap({ ISO8601DateFormatter().date(from: $0) }) {
                Text(String(localized: "Accettate il \(at.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: L10n.locale)))")).deskType(.note).foregroundStyle(t.sub)
            }
            Button(open ? "Chiudi le condizioni" : "Leggi le condizioni") { withAnimation(DeskMotion.swap(true)) { open.toggle() } }.buttonStyle(.deskLink)
            if open { DeskTermsText(words: w).frame(maxWidth: 640, alignment: .leading).padding(.top, 6).transition(.opacity) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
