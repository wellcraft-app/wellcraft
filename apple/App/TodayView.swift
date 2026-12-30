import SwiftUI

// Oggi: tutto viene da `today.day` (nucleo). Moduli, ordine e visibilità da `today.modules.*`.

struct TodayView: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var expanded: CraftArea?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    /// Lettura di `today.day`: il fallimento non apre l'alert globale ma lo stato «errore» della schermata.
    private func load() -> (day: J?, failure: CoreFailure?) {
        _ = core.revision
        if let e = core.openError { return (nil, e) }
        do { return (try core.read("today.day", ["date": core.today, "now": core.nowTime]), nil) }
        catch let e as CoreFailure { return (nil, e) }
        catch { return (nil, CoreFailure(code: "core", message: "Errore sconosciuto")) }
    }

    var body: some View {
        // Si aggiorna ogni minuto: la tacca «adesso» segue l'ora (con --time resta ferma).
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let (day, failure) = load()
            TodaySurface(day: day, failure: failure, expanded: $expanded)
        }
    }
}

/// La pagina vera e propria; riceve i dati già letti (così anche le schermate di stato la riusano).
struct TodaySurface: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    let day: J?
    let failure: CoreFailure?
    @Binding var expanded: CraftArea?
    private var t: CraftTheme { CraftTheme(dark: scheme == .dark) }

    var body: some View {
        let _ = CraftPerf.body("oggi")
        // Il gradiente della testata arriva sotto la barra di stato: il contenitore ignora l'area sicura in alto
        // e la testata aggiunge da sé lo spazio dell'inset.
        GeometryReader { outer in
            ScrollView {
                VStack(spacing: 0) {
                    TodayHero(date: Fmt.date(core.today, .full), topInset: outer.safeAreaInsets.top, completion: day?["completion"]["value"].double)
                    VStack(spacing: 8) { content }
                        .padding(.horizontal, 16).padding(.top, -28).padding(.bottom, 24)
                }.frame(maxWidth: 620).frame(maxWidth: .infinity)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .background(TopPullLock())
            }.ignoresSafeArea(edges: .top)
        }.craftPageBackground(t.background, root: true).foregroundStyle(t.ink).monospacedDigit()
    }

    @ViewBuilder private var content: some View {
        if let failure {
            TodayErrorCard(message: failure.message) { core.refresh() }
        } else if let day {
            if day["first_run"].bool {
                TodayFirstRunCard()
            } else {
                ForEach(rows(day), id: \.self) { row in
                    if row.count == 1 { module(row[0], day) } else {
                        HStack(alignment: .top, spacing: 8) { ForEach(row, id: \.self) { module($0, day) } }.fixedSize(horizontal: false, vertical: true)
                    }
                }
                TodayProgressCard(facts: day["progress"].array)
                TodayRecordsCard()
                TodayMonthCard()
                customizeButton
            }
        }
    }

    /// I moduli visibili, nell'ordine scelto. Peso e scadenze, se vicini, stanno affiancati (non con il testo grande).
    private func rows(_ day: J) -> [[String]] {
        let small = ["measurements", "deadlines"]
        var out: [[String]] = []
        for name in day["modules"].array.filter({ $0["visible"].bool }).map({ $0["module"].str }) where !(CraftStore.noHealth && name == "deadlines") {
            if textSize < .xxLarge, small.contains(name), let last = out.last, last.count == 1, small.contains(last[0]) { out[out.count - 1].append(name) }
            else { out.append([name]) }
        }
        return out
    }

    @ViewBuilder private func module(_ name: String, _ day: J) -> some View {
        switch name {
        case "summaries": TodaySummaries(day: day, expanded: $expanded)
        case "mind": TodayMindCard(mind: day["mind"])
        case "checklist": TodayChecklistCard(date: day["date"].str, items: day["checklist"].array)
        case "day": TodayDayCard(day: day)
        case "next_session": TodayNextSession(next: day["training"]["next"], active: day["training"]["active"])
        case "measurements": TodayWeightCard(weight: day["weight"])
        case "deadlines": TodayDeadlinesCard(items: day["deadlines"]["items"].array)
        default: EmptyView()
        }
    }

    private var customizeButton: some View {
        Button { router.show("personalizza") } label: {
            Label("Personalizza Oggi", systemImage: "slider.horizontal.3").todayFont(15, .medium)
                .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(t.sub)
        }.buttonStyle(CraftPressStyle(scale: 1))
    }
}

struct TodayHero: View {
    let date: String
    var topInset: CGFloat = 0
    /// Quanta parte di ciò che era previsto oggi è fatta; nil = niente di previsto, niente anello.
    var completion: Double?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        headline.background { TodayBanner(topInset: topInset) }
    }
    private var headline: some View {
        // Accanto al titolo; con il testo grande va sotto.
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    CraftLogoMark(lineWidth: 2.8).frame(width: 26, height: 19)
                    Text("WellCraft").todayFont(15, .medium)
                }.padding(.top, 12)
                Text("Oggi").todayFont(38, .semibold).tracking(-1.5).padding(.top, 12).padding(.bottom, 5)
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.s(date)).todayFont(15)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let completion { TodayRing(value: completion) }
        }.padding(.top, topInset).padding(.horizontal, 24).padding(.bottom, 46)
            .foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Blocca il trascinamento oltre l'inizio della pagina (la testata non si allunga); in fondo il rimbalzo resta.
#if os(iOS)
private struct TopPullLock: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: Probe, context: Context) { v.attach() }

    final class Probe: UIView {
        private var watch: NSKeyValueObservation?
        private weak var scroll: UIScrollView?
        override func didMoveToWindow() { super.didMoveToWindow(); attach() }
        func attach() {
            var v = superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            guard let s = v as? UIScrollView, s !== scroll else { return }
            scroll = s
            s.bounces = false
            watch = s.observe(\.contentOffset) { s, _ in
                let allowed = s.contentOffset.y > -s.adjustedContentInset.top + 40
                if s.bounces != allowed { s.bounces = allowed }
            }
        }
    }
}
#else
private struct TopPullLock: View { var body: some View { EmptyView() } }
#endif
