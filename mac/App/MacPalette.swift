#if os(macOS)
import SwiftUI

// ⌘K (cerca e vai) ed elenco delle scorciatoie. I menu (MacCommands) e l'elenco leggono la stessa tabella.

struct DeskKey: Identifiable {
    let title: String, group: String
    let key: KeyEquivalent
    var mods: EventModifiers = .command
    var id: String { title }
    /// «[» e «]» cambiano con la tastiera (in Italia sono «ò» e «à»): si legge il tasto dal menu.
    @MainActor private var symbol: String {
        if key == .escape { return "Esc" }
        let menu = "[]".contains(key.character) ? NSApp.mainMenu?.items.lazy.compactMap { $0.submenu?.items.first { $0.title == title }?.keyEquivalent }.first : nil
        return (menu ?? String(key.character)).uppercased()
    }
    @MainActor var text: String {
        (mods.contains(.control) ? "⌃" : "") + (mods.contains(.option) ? "⌥" : "") + (mods.contains(.shift) ? "⇧" : "") + (mods.contains(.command) ? "⌘" : "") + symbol
    }

    static let palette = DeskKey(title: "Cerca e vai", group: "Muoversi", key: "k")
    static let previous = DeskKey(title: "Giorno o settimana precedente", group: "Muoversi", key: "[")
    static let next = DeskKey(title: "Giorno o settimana successiva", group: "Muoversi", key: "]")
    static let now = DeskKey(title: "Torna a oggi", group: "Muoversi", key: "t", mods: [.command, .option])
    static let sidebar = DeskKey(title: "Riduci o apri la barra laterale", group: "Finestra", key: "s", mods: [.command, .control])
    static let window = DeskKey(title: "Apri la vista in una finestra", group: "Finestra", key: "n", mods: [.command, .option])
    static let settings = DeskKey(title: "Impostazioni", group: "Finestra", key: ",")
    static let shortcuts = DeskKey(title: "Scorciatoie da tastiera", group: "Finestra", key: "k", mods: [.command, .option])
    static let newProgram = DeskKey(title: "Nuova scheda", group: "Dati", key: "n", mods: [.command, .shift])
    static let sync = DeskKey(title: "Sincronizza ora", group: "Dati", key: "s", mods: [.command, .shift])
    static let refresh = DeskKey(title: "Aggiorna i dati", group: "Dati", key: "r")
    static func area(_ i: Int, _ a: MacArea) -> DeskKey { .init(title: a.title, group: "Aree", key: KeyEquivalent(Character("\(i + 1)"))) }
    static func role(_ i: Int, _ r: MacRole) -> DeskKey { .init(title: String(localized: "Ruolo: \(L10n.s(r.title))"), group: "Ruolo", key: KeyEquivalent(Character("\(i + 1)")), mods: [.command, .control]) }
    /// Scorciatoie scritte nelle singole viste.
    static let local = [DeskKey(title: "Salva la scheda", group: "Schede e pasti", key: "s"), DeskKey(title: "Annulla nella scheda", group: "Schede e pasti", key: "z"),
                        DeskKey(title: "Ripeti nella scheda", group: "Schede e pasti", key: "z", mods: [.command, .shift]), DeskKey(title: "Voce rapida nei pasti", group: "Schede e pasti", key: "l"),
                        DeskKey(title: "Chiudi la schermata aperta", group: "Muoversi", key: .escape, mods: [])]
    static var all: [DeskKey] {
        [palette, previous, next, now, local[4]] + MacArea.person.enumerated().map { area($0.offset, $0.element) } + [newProgram, sync, refresh]
            + local.prefix(4) + [sidebar, window, settings, shortcuts] + MacRole.choices.enumerated().map { role($0.offset, $0.element) }
    }
}
extension View {
    func deskKey(_ k: DeskKey) -> some View { keyboardShortcut(k.key, modifiers: k.mods) }
}

struct DeskShortcutsSheet: View {
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let groups = DeskKey.all.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        VStack(alignment: .leading, spacing: 14) {
            Text("Scorciatoie da tastiera").deskType(.big, .semibold)
            HStack(alignment: .top, spacing: 16) {
                ForEach([0, 1], id: \.self) { side in
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(groups.enumerated().filter { $0.offset % 2 == side }.map(\.element), id: \.self) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.s(g)).deskType(.note, .semibold).foregroundStyle(t.sub)
                                ForEach(DeskKey.all.filter { $0.group == g }) { k in
                                    HStack { Text(L10n.s(k.title)).deskType(.body); Spacer(); Text(L10n.s(k.text)).deskType(.body, .medium).foregroundStyle(t.sub) }.frame(height: 26)
                                }
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(t.surface, in: RoundedRectangle(cornerRadius: 18))
                        }
                    }
                }
            }
            HStack { Spacer(); Button("Chiudi", action: close).buttonStyle(.deskPrimary).keyboardShortcut(.defaultAction).background { Button("") { close() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) } }
        }.padding(24).frame(width: 720).deskSheet()
    }
}

// MARK: - ⌘K

struct DeskPalette: View {
    @EnvironmentObject private var core: CoreStore
    @EnvironmentObject private var nav: MacNavigator
    @EnvironmentObject private var router: CraftRouter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focus: Bool

    private struct Item: Identifiable { let id: String, title: String, group: String, icon: String; var key = ""; let run: () -> Void }

    private var items: [Item] {
        var out: [Item] = []
        for a in MacShellRules.areas(core) {
            for v in a.views where TrainArea.of(v).map({ TrainAreas.on(core, $0) }) ?? (v != .trainWorkout || !core.get("training.workout.active").isNull) {
                let single = a.views.count == 1 || v == a.home
                out.append(Item(id: "vista:\(v.rawValue)", title: single ? a.title : v.title, group: single ? L10n.s("Area") : a.title, icon: a.icon) { router.root(); nav.show(v) })
            }
        }
        for s in SettingsTile.allCases { out.append(Item(id: "impostazioni:\(s.id)", title: s.title, group: L10n.s("Impostazioni"), icon: s.icon) { router.root(); nav.open(s) }) }
        out.append(Item(id: "sync", title: "Sincronizza ora", group: "Azione", icon: "sync", key: DeskKey.sync.text) { if SyncModel.shared.isLinked { Task { await SyncModel.shared.syncNow() } } else { nav.show(.sync) } })
        if MacShellRules.areas(core).contains(.training) {
            out.append(Item(id: "nuova", title: "Nuova scheda", group: "Azione", icon: "plus", key: DeskKey.newProgram.text) { nav.show(.trainPrograms); nav.newProgramRequest += 1 })
        }
        // Sono riquadri, ma si cercano per nome.
        if MacShellRules.areas(core).contains(.nutrition) {
            for v in [MacView.nutHydration, .nutFast] { out.append(Item(id: "vista:\(v.rawValue)", title: v.title, group: MacArea.nutrition.title, icon: v == .nutFast ? "timer" : "drop") { router.root(); nav.show(v) }) }
        }
        if MacShellRules.areas(core).contains(.health) { out.append(Item(id: "esami", title: "Esami del sangue", group: "Salute", icon: "flask") { nav.show(.healthOverview); HealthSpot.shared.ask(.labs) }) }
        out.append(Item(id: "dati", title: "Aggiorna i dati", group: "Azione", icon: "sync", key: DeskKey.refresh.text) { core.refresh() })
        out.append(Item(id: "barra", title: DeskLocal.shared.collapsed ? L10n.s("Apri la barra laterale") : L10n.s("Riduci la barra laterale"), group: "Azione", icon: "list", key: DeskKey.sidebar.text) { DeskLocal.shared.collapsed.toggle() })
        out.append(Item(id: "finestra", title: "Apri la vista in una finestra", group: "Azione", icon: "aspect", key: DeskKey.window.text) { openWindow(id: "vista", value: nav.view) })
        out.append(Item(id: "tasti", title: "Scorciatoie da tastiera", group: "Azione", icon: "info", key: DeskKey.shortcuts.text) { nav.shortcuts = true })
        if !query.isEmpty, MacShellRules.areas(core).contains(.training) {
            for x in TrainArea.allCases where !TrainAreas.on(core, x) {
                out.append(Item(id: "accendi:\(x.rawValue)", title: String(localized: "Accendi \(L10n.s(x.title))"), group: "Allenamento", icon: "plus") { core.put(TrainAreas.key(x), "true"); nav.show(x.view) })
            }
            for x in TrainAreas.sports where !TrainAreas.on(core, x) || !TrainAreas.on(core, .cardio) {
                out.append(Item(id: "accendi:\(x.id)", title: String(localized: "Accendi \(L10n.s(x.name))"), group: "Allenamento", icon: "plus") { core.put(TrainAreas.key(.cardio), "true"); core.put(TrainAreas.key(x), "true"); nav.show(.trainCardio) })
            }
            // Stavano in Impostazioni: si trovano con le parole di prima.
            out.append(Item(id: "palestra", title: "La mia palestra: attrezzi, bilanciere, dischi, recupero di base", group: "Allenamento", icon: "bench") { nav.gym = true; nav.show(.trainStrength) })
            out.append(Item(id: "alleni", title: "Che cosa alleni?", group: "Allenamento", icon: "gear") { nav.show(.trainHome); Task { @MainActor in try? await Task.sleep(nanoseconds: 420_000_000); withAnimation(DeskMotion.pop) { DeskBoards.shared.editing = MacTrainingPage.board } } })
            for p in core.get("training.programs.list").array {
                out.append(Item(id: "scheda:\(p.id)", title: p["name"].str, group: "Scheda", icon: "list") { nav.openProgram = p.id; nav.show(.trainPrograms) })
            }
        }
        func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: MacFmt.it) }
        let words = plain(query).split(separator: " ")
        // Prima ciò che comincia con le parole cercate.
        let hits = out.filter { i in let text = plain(i.title + " " + i.group); return words.allSatisfy { text.contains($0) } }
        guard !words.isEmpty else { return hits }
        return hits.filter { plain($0.title).hasPrefix(words[0]) } + hits.filter { !plain($0.title).hasPrefix(words[0]) }
    }

    var body: some View {
        let t = CraftTheme(dark: scheme == .dark)
        let list = items
        ZStack(alignment: .top) {
            Color.black.opacity(t.dark ? 0.45 : 0.18).contentShape(Rectangle()).onTapGesture { nav.palette = false }.accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    CraftIcon(name: "search", size: 18).foregroundStyle(t.sub)
                    TextField("Cerca una vista, una scheda o un'azione", text: $query).accessibilityLabel("Cerca una vista, una scheda o un'azione").textFieldStyle(.plain).deskType(.head).focused($focus)
                        .onSubmit { run(list) }
                        .onKeyPress(.downArrow) { index = min(index + 1, max(0, list.count - 1)); return .handled }
                        .onKeyPress(.upArrow) { index = max(index - 1, 0); return .handled }
                        .onKeyPress(.escape) { nav.palette = false; return .handled }
                }.padding(.horizontal, 18).frame(height: 52)
                Rectangle().fill(t.rule).frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, it in row(it, i == index, t) { index = i; run(list) }.id(it.id) }
                            if list.isEmpty { Text("Nessun risultato.").deskType(.body).foregroundStyle(t.sub).padding(20) }
                        }.padding(8)
                    }.frame(height: min(380, CGFloat(max(1, list.count)) * 42 + (list.isEmpty ? 34 : 14)))
                    .onChange(of: index) { _, i in if list.indices.contains(i) { proxy.scrollTo(list[i].id) } }
                }
            }
            .frame(width: 560).background(t.surface, in: RoundedRectangle(cornerRadius: 22)).clipShape(RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(t.rule, lineWidth: 1)).shadow(color: .black.opacity(0.22), radius: 30, y: 12).padding(.top, 90)
        }
        .foregroundStyle(t.ink)
        .onChange(of: query) { _, _ in index = 0 }
        .onAppear { query = CraftLaunch.value("--mac-palette") ?? ""; focus = true }
        .accessibilityAddTraits(.isModal)
    }
    private func run(_ list: [Item]) {
        guard list.indices.contains(index) else { return }
        nav.palette = false
        list[index].run()
    }
    private func row(_ it: Item, _ on: Bool, _ t: CraftTheme, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                DeskIcon(name: it.icon).foregroundStyle(t.sub).frame(width: 20)
                Text(L10n.s(it.title)).deskType(.body, on ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 8)
                Text(L10n.s(it.key.isEmpty ? it.group : it.key)).deskType(.note).foregroundStyle(t.sub)
            }.padding(.horizontal, 12).frame(height: 40).background(t.ink.opacity(on ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
        }.buttonStyle(CraftPressStyle(scale: 1)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
