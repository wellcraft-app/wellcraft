#if os(iOS)
import SwiftUI

/// Oggi sul telefono: gli stessi pezzi del Mac su una colonna. Senza Salute, nella versione pubblica, non resta un buco:
/// `today.page` manda solo le aree che ci sono.
struct TodayPhonePage: View {
    var body: some View {
        // Ogni minuto: la cosa da fare adesso segue l'ora (con --time resta ferma).
        TimelineView(.periodic(from: .now, by: 60)) { _ in TodayPhoneContent() }
    }
}

private struct TodayPhoneContent: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @State private var cardio = false

    private func load() -> (page: J?, failure: CoreFailure?) {
        _ = core.revision
        if let e = core.openError { return (nil, e) }
        do { return (try core.read("today.page", ["date": core.today, "now": core.nowTime]), nil) }
        catch { return (nil, error as? CoreFailure ?? CoreFailure(code: "core", message: "Errore sconosciuto")) }
    }

    var body: some View {
        let _ = CraftPerf.body("oggi")
        let t = CraftTheme(dark: scheme == .dark)
        let (page, failure) = load()
        let first = page?["first_run"].bool ?? false
        PhoneBoardPage(area: .today, place: .today, widgets: page == nil || first ? [] : widgets(page ?? J(nil)), hero: true) { top in
            head(top).background { TodayBanner(topInset: top) }
        } lead: {
            if let failure { TodayErrorCard(message: failure.message) { core.refresh() } }
            else if first { TodayFirstRunCard() }
            else if CraftArea.mind.isAvailable { SleepProposal(invites: false) }
        } content: { id in
            if let page { widget(id, page) }
        } tail: { EmptyView() }
        .craftPageBackground(t.background, root: true).foregroundStyle(t.ink)
        .sheet(isPresented: $cardio) { CardioForm().environmentObject(core) }
        .modifier(SleepLook())
    }

    private func widgets(_ page: J) -> [PhoneWidget] {
        [PhoneWidget("adesso", "Adesso")] + (CraftArea.nutrition.isAvailable ? [PhoneWidget("kcal", "Nutrizione")] : [])
            + (rest(page) ? [PhoneWidget("giornata", "La giornata")] : []) + (page["week"]["areas"].array.isEmpty ? [] : [PhoneWidget("settimana", "La tua settimana")])
    }
    private func rest(_ page: J) -> Bool { !page["later"].array.isEmpty || !page["done"].array.isEmpty }
    @ViewBuilder private func widget(_ id: String, _ page: J) -> some View {
        switch id {
        case "adesso":
            let now = page["now"].isNull ? nil : TodayEntry(j: page["now"])
            PhoneTile(icon: now == nil ? "tick" : now?.area.icon ?? "tick", area: now?.area ?? .today) { TodayNow(entry: now, go: go) }
        case "kcal": PhoneTile(icon: "food", area: .nutrition) { TodayKcal { router.select(.nutrition) } }
        case "giornata": PhoneTile(icon: "timer", area: .today) { TodayRest(page: page, go: go) }
        default:
            PhoneTile(icon: "calendar", area: .today) {
                TodayWeekGrid(week: page["week"], today: core.today)
                if !page["record"].isNull { Rectangle().fill(CraftTheme(dark: scheme == .dark).rule).frame(height: 1).accessibilityHidden(true); TodayRecord(record: page["record"]) }
            }
        }
    }
    private func head(_ top: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) { words.fixedSize(); Spacer(minLength: 12); register }
            VStack(alignment: .leading, spacing: 10) { words; register }
        }
        .foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.top, top + 6).padding(.horizontal, 18).padding(.bottom, 26).frame(maxWidth: 652).frame(maxWidth: .infinity)
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Oggi").todayFont(28, .semibold).tracking(-0.9).accessibilityAddTraits(.isHeader)
            Text(title).todayFont(15, .medium).opacity(0.92)
        }
    }
    private var title: String { CoreStore.dayFormatter.date(from: core.today).map { Fmt.italian("EEEE d MMMM").string(from: $0).capitalizedFirst } ?? "" }

    private var register: some View {
        Menu {
            if CraftArea.nutrition.isAvailable { Button("Un pasto") { go(.food) } }
            if CraftArea.training.isAvailable { Button("Un’attività") { go(.activity) } }
            if CraftArea.health.isAvailable { Button("Una misura") { go(.measure) }; Button("Una visita o una scadenza") { go(.visit) } }
            if CraftArea.mind.isAvailable { Button("Una pagina di Diario") { go(.write) } }
        } label: { PhoneBandLabel(title: "Registra") }
    }

    private func go(_ g: TodayGo) {
        switch g {
        case .resume: router.go(.training, "seduta")
        case .session: router.go(.training, "prima")
        case .appointment, .deadline, .measure, .visit: router.ask(.health, g)
        case .meal(let m): router.go(.nutrition, "pasto~meal=\(m.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? m)~date=\(core.today)")
        case .food: router.go(.nutrition, "aggiungi")
        case .weight: break   // solo Mac: da «Tutti i miei dati»
        case .activity: cardio = true
        case .checkin, .write: router.ask(.mind, g)
        }
    }
}
#endif
