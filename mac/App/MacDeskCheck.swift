#if os(macOS)
#if DEBUG
import SwiftUI
import AppKit
import PDFKit

/// Collaudo della panoramica di Desk (`--demo --db <archivio di prova> --desk-check [cartella per le immagini]`, solo in Debug):
/// preme i pulsanti tramite l'accessibilità e manda i tasti alla finestra, che resta trasparente. Dati inventati; si lancia isolato.
@MainActor
enum MacDeskCheck {
    private static var started = false
    static var nav: MacNavigator!, router: CraftRouter!
    static var core: CoreStore { .shared }
    private static var good = 0, bad = 0
    struct El { let label: String, value: String, enabled: Bool, node: NSAccessibilityProtocol }

    static func startIfRequested(_ n: MacNavigator, _ r: CraftRouter) {
        // Il banco può girare anche su una copia di un archivio inventato (`banco-desk.sh --archivio`), senza `--demo`.
        guard CraftLaunch.args.contains("--desk-check"), CraftLaunch.args.contains("--demo") || CraftLaunch.args.contains("--desk-bench") || CraftLaunch.args.contains("--desk-registro"), CraftLaunch.value("--db") != nil, !started else { return }
        started = true; nav = n; router = r
        if CraftLaunch.args.contains("--desk-condizioni") { return } // parte dalla schermata delle condizioni (`startTerms`)
        // Una prova non eredita il pannello, il programma e le conversazioni lasciati da quella prima.
        if CraftLaunch.args.contains("--demo") { 
            let ai = Assistant.shared, d = UserDefaults.standard; ai.use(nil); ai.shown = false
            d.dictionaryRepresentation().keys.filter { k in ["checked", "model", "effort", "current", "width"].contains { k.hasPrefix("assistant.\($0)") } }.forEach(d.removeObject)
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        // La finestra di prova è trasparente ma può trovarsi davanti: un tasto battuto dalla persona non deve cambiarle pagina né chiuderla.
        // Si scrive solo che è arrivato, mai quale.
        if CraftLaunch.args.contains("--demo") {
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { e in
                guard e.cgEvent?.getIntegerValueField(.eventSourceStateID) == Int64(CGEventSourceStateID.hidSystemState.rawValue) else { return e }
                print("   un tasto della persona è arrivato alla finestra di prova (\(e.modifierFlags.contains(.command) ? "con" : "senza") ⌘): fermato"); return nil
            }
        }
        // Il banco misura l'app come la si usa: l'albero di accessibilità si costruisce solo se richiesto (`--bench-ax`).
        if CraftLaunch.args.contains("--desk-bench") { if CraftLaunch.args.contains("--bench-ax") { var out: CFTypeRef?; AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), "AXWindows" as CFString, &out) }; print(String(format: "BANCO avvio: radice comparsa a %.0f ms dal lancio", processAge() * 1000)); Task { await bench() }; return }
        var out: CFTypeRef?   // SwiftUI costruisce l'albero di accessibilità solo se qualcuno lo chiede
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), "AXWindows" as CFString, &out)
        if CraftLaunch.args.contains("--desk-tastiera") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await keyboard(); print("FINE: tastiera"); exit(0) }
            return
        }
        // Casi difficili, con `--lunghi`: ogni pagina larga e stretta, da guardare.
        if CraftLaunch.args.contains("--desk-casi") {
            Task {
                await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true
                for (name, v) in [("oggi", MacView.todayDay), ("allenamento", .trainHome), ("schede", .trainPrograms), ("nutrizione", .nutHome), ("salute", .healthOverview), ("diario", .mindHome), ("impostazioni", .moreHome)] {
                    for (size, w) in [("largo", 1440.0), ("stretto", 1040.0)] {
                        main?.setContentSize(NSSize(width: w, height: 1500)); nav.show(v); await wait(1.5); snap("\(name)-\(size)")
                    }
                }
                print("FINE: casi"); exit(0)
            }
            return
        }
        if CraftLaunch.args.contains("--desk-passaggi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await passages(); print("FINE: passaggi"); exit(0) }
            return
        }
        if CraftLaunch.args.contains("--desk-fermi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await steady(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-riquadri") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await unfolding(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-condivisi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await sharedLayouts(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-esami") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await labs(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-preferiti") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await labsPick(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-programmi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await plansPage(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-guida") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await guide(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-guida-iniziale") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await firstGuide(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-settimana") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await weekPlan(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-registri") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await records(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-prendere") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await dosesToday(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-salute-oggi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await todayHealth(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-vuoti") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await sparse(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-spazio") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await space(); print("FINE: spazio"); exit(0) }
            return
        }
        #if WC_REFERTI
        if CraftLaunch.args.contains("--desk-referti-veri") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await realReports(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        #endif
        if CraftLaunch.args.contains("--desk-file") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: CraftLaunch.value("--mac-size")?.split(separator: "x").first.flatMap { Double($0) } ?? 1440, height: 1000)); await wait(1); await looseFiles(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-nota") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; pretendKey(); await noteButton(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-cursore") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; pretendKey(); await noteCursor(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-riordino") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; pretendKey(); await tidyNotes(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-menu") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; pretendKey(); await exerciseMenus(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-seduta") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await workoutPage(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-prima") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await beforeReports(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-schermo") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await wideSession(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-correzioni") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await fixesOnScreen(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-avvisi") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await mutedForms(); await reminderPlace(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-online") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await foodsOnline(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-importa") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: CraftLaunch.value("--mac-size")?.split(separator: "x").first.flatMap { Double($0) } ?? 1440, height: 1000)); await wait(1); await bulk(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-impostazioni") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await settingsPlaces(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
            return
        }
        if CraftLaunch.args.contains("--desk-animazioni") {
            Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1150)); await wait(1); await drawing(); print("FINE: animazioni"); exit(0) }
            return
        }
        Task { if CraftLaunch.args.contains("--desk-pagine") { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await pages() } else if CraftLaunch.args.contains("--desk-bacheca") { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await welcome(); await todayPage(); await board() } else if CraftLaunch.args.contains("--desk-ia-finta") { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await assistant() } else if CraftLaunch.args.contains("--desk-registro") { await aiLog() } else if CraftLaunch.args.contains("--desk-motion") { await motion() } else if CraftLaunch.args.contains("--desk-notes") { await notes() } else if CraftLaunch.args.contains("--desk-ia-vera") { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await realAssistant() } else if CraftLaunch.args.contains("--desk-ia") { await wait(3); main?.alphaValue = 0; await localAI() } else if CraftLaunch.args.contains("--desk-difetti") { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; main?.setContentSize(NSSize(width: 1440, height: 1000)); await wait(1); await defects() } else if CraftLaunch.args.contains("--desk-files") { await wait(3); main?.alphaValue = 0; files() } else if CraftLaunch.args.contains("--desk-shots") { await shots() } else { await run() }; check("VoiceOver: ogni campo di testo ha un nome", nameless.isEmpty); if !nameless.isEmpty { print("   senza nome:", nameless.sorted()) }; print(String(localized: "FINE: \(good) riusciti, \(bad) no")); exit(bad == 0 ? 0 : 1) }
    }
    /// `--desk-condizioni --mac-condizioni`: comincia prima che l'app si apra.
    static func startTerms() {
        guard CraftLaunch.args.contains("--desk-condizioni"), CraftLaunch.args.contains("--demo"), !started, !waiting else { return }
        waiting = true; setvbuf(stdout, nil, _IOLBF, 0)
        var out: CFTypeRef?; AXUIElementCopyAttributeValue(AXUIElementCreateApplication(getpid()), "AXWindows" as CFString, &out)
        Task { await wait(3); main?.alphaValue = 0; main?.ignoresMouseEvents = true; await terms(); print("FINE: \(good) riusciti, \(bad) no"); exit(bad == 0 ? 0 : 1) }
    }
    private static var waiting = false
    static func wait(_ s: Double = 0.7) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
    /// La finestra su cui lavorano i passi; senza, la prima aperta.
    static var chosen: NSWindow?
    static var main: NSWindow? { chosen ?? NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && !($0 is NSPanel) && $0.frame.width > 900 } }
    static var top: NSWindow? { var w = main; while let s = w?.attachedSheet { w = s }; return w }

    /// Campi di testo incontrati senza un nome per VoiceOver: a fine giro devono essere zero.
    private static var nameless: Set<String> = []
    static func elements() -> [El] {
        var out: [El] = []
        func walk(_ any: Any, _ depth: Int) {
            guard depth < 80, let o = any as? NSObject, o.responds(to: #selector(NSAccessibilityProtocol.accessibilityRole)) else { return }
            let e = unsafeBitCast(o, to: NSAccessibilityProtocol.self)
            // Se il sistema si interrompe leggendo un nome, l'ultima riga dice su quale elemento.
            if CraftLaunch.args.contains("--desk-elementi") {
                fputs("\(depth) \(Swift.type(of: o)) \((o as? NSView).map { NSStringFromRect($0.frame) } ?? "")\n", stderr)
            }
            // Alcuni elementi di sistema rispondono con un oggetto che non è una stringa: convertirlo alla cieca interrompe la prova.
            func text(_ s: Selector) -> String {
                guard o.responds(to: s), let v = o.perform(s)?.takeUnretainedValue() else { return "" }
                return v as? String ?? (v as? NSAttributedString)?.string ?? ""
            }
            let label = text(#selector(NSAccessibilityProtocol.accessibilityLabel)), value = text(#selector(NSAccessibilityProtocol.accessibilityValue))
            let on = o.responds(to: #selector(NSAccessibilityProtocol.isAccessibilityEnabled)) ? e.isAccessibilityEnabled() : true
            // I menu a comparsa espongono il nome come titolo.
            let title = label.isEmpty ? text(#selector(NSAccessibilityProtocol.accessibilityTitle)) : ""
            if CraftLaunch.args.contains("--desk-elementi") {
                let all = [("nome", #selector(NSAccessibilityProtocol.accessibilityLabel)), ("valore", #selector(NSAccessibilityProtocol.accessibilityValue)), ("titolo", #selector(NSAccessibilityProtocol.accessibilityTitle)), ("segnaposto", #selector(NSAccessibilityProtocol.accessibilityPlaceholderValue))]
                let said = all.compactMap { n, s in o.responds(to: s) ? (o.perform(s)?.takeUnretainedValue()).map { "\(n)=\(Swift.type(of: $0)):\("\($0)".prefix(90))" } : nil }
                fputs("      \(e.accessibilityRole()?.rawValue ?? "") \(said.joined(separator: " | "))\n", stderr)
            }
            if let r = e.accessibilityRole(), r == .textField || r == .textArea, label.isEmpty, title.isEmpty, top?.className.contains("Alert") == false { nameless.insert("\(nav.view), \(Swift.type(of: o)), \(NSStringFromRect(e.accessibilityFrame())), \(top?.className ?? ""), \(text(#selector(NSAccessibilityProtocol.accessibilityPlaceholderValue)))") }
            out.append(El(label: label.isEmpty ? value.isEmpty ? title : value : label, value: value, enabled: on, node: e))
            guard o.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) else { return }
            for c in e.accessibilityChildren() ?? [] { walk(c, depth + 1) }
        }
        if let v = top?.contentView { walk(v, 0) }
        return out
    }
    /// Finestra alta: le righe sotto il bordo nascono solo quando si vedono, e qui si prova la pagina intera.
    static func tall(_ h: CGFloat = 3200, width: CGFloat = 1440) async {
        guard let w = main else { return }
        // Il sistema riduce le finestre all'altezza dello schermo: solo nel collaudo si toglie il limite.
        let s = #selector(NSWindow.constrainFrameRect(_:to:))
        let free: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, r, _ in r }
        if let m = class_getInstanceMethod(object_getClass(w), s) { class_replaceMethod(object_getClass(w), s, imp_implementationWithBlock(free), method_getTypeEncoding(m)) }
        w.setContentSize(NSSize(width: width, height: h)); await wait()
        check("collaudo: la finestra è alta \(Int(h))", (w.contentView?.frame.height ?? 0) >= h - 1)
    }
    /// In inglese vale anche il testo tradotto: le prove si scrivono con i nomi italiani.
    static func has(_ s: String) -> Bool { let e = L10n.isItalian ? s : L10n.s(s); return elements().contains { $0.label.contains(s) || $0.value.contains(s) || $0.label.contains(e) || $0.value.contains(e) } }
    /// Editor su una scheda nuova: un solo giorno, nessun esercizio.
    /// «Nuova scheda» apre la guida. Prima apriva un editor vuoto.
    private static var askedHow: Bool { has("Come vuoi cominciare?") }
    /// File preparati da altri (solo questo: `--desk-files`). Dati inventati, accanto all'archivio di prova.
    /// Venti alimenti inventati cancellati da un altro dispositivo: in «Privacy» c'è una riga, e un tocco li rimette.
    private static func removedElsewhere() async {
        let other = "11111111-2222-4333-8444-555555555555", mine = "Cibo inventato "
        func foods() -> Int { core.get("nutrition.foods.list").array.filter { $0["name"].str.hasPrefix(mine) }.count }
        for i in 0..<20 { _ = core.perform("nutrition.foods.save", ["name": "\(mine)\(i)", "kcal": 100]) }
        let changes = core.get("sync.export_since", ["since": 0])["content"]["changes"].array
            .filter { $0["tbl"].str == "foods" && $0["row"]["name"].str.hasPrefix(mine) }
        let ms = String(Int(Date().timeIntervalSince1970 * 1000) + 60_000), clock = String(repeating: "0", count: 15 - ms.count) + ms + ".0000000000." + other
        let gone = changes.map { ["tbl": "foods", "gid": $0["gid"].str, "op": "del", "hlc": clock, "origin": other] }
        _ = core.perform("sync.apply", ["packet": ["format": "wellcraft-sync", "version": 1, "device": other, "created_at": "2026-12-26T10:00:00", "since": 0, "cursor": 1,
            "encryption": ["alg": "none"], "content": ["changes": gone, "seen": [String: String](), "conflicts": [Any]()] as [String: Any]] as [String: Any]])
        nav.open(.privacy); await wait(1)
        check("20 voci eliminate altrove: una riga in «Privacy»", foods() == 0 && has("20 voci eliminate da un altro dispositivo")); snap("eliminate-altrove")
        await press("20 voci eliminate da un altro dispositivo", exact: false); await wait()
        check("un tocco le rimette e la riga sparisce", foods() == 20 && !has("20 voci eliminate da un altro dispositivo") && has("Voci ripristinate: 20"))
        router.root()
    }

    private static func files() {
        // Senza la copia di sicurezza non si sostituisce nulla: qui «Copie» non si può creare, c'è un file con quel nome.
        let fm = FileManager.default, copies = core.databaseURL.deletingLastPathComponent().appendingPathComponent("Copie")
        let kept = copies.appendingPathExtension("tenuta"), had = fm.fileExists(atPath: copies.path)
        let foods = { (try? core.call("nutrition.foods.list", [:]).array.count) ?? -1 }, before = foods()
        if had { try? fm.moveItem(at: copies, to: kept) }
        try? Data().write(to: copies)
        let empty = Data(#"{"format":"wellcraft","version":1,"tables":{}}"#.utf8)
        var stopped = false
        do { try MoreData.importAll(core, data: empty) } catch { stopped = true }
        check("importazione: senza copia di sicurezza non si sostituisce nulla", stopped && before > 0 && foods() == before)
        stopped = false
        do { try MoreData.loadDemo(core) } catch { stopped = true }
        check("dati di prova: senza copia di sicurezza non si sostituisce nulla", stopped)
        // Un altro dispositivo ha chiesto di cancellare tutto, ma una foto qui è bloccata: la persona lo deve sapere.
        let photo = core.databaseURL.deletingLastPathComponent().appendingPathComponent("Foto/bloccata.jpg")
        try? fm.createDirectory(at: photo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("inventata".utf8).write(to: photo)
        try? fm.setAttributes([.immutable: true], ofItemAtPath: photo.path)
        core.failure = nil
        MoreData.erasedElsewhere(core, root: core.databaseURL.deletingLastPathComponent())
        check("cancellazione chiesta altrove: una foto che resta si segnala", fm.fileExists(atPath: photo.path) && core.failure?.code == "files")
        core.failure = nil
        try? fm.setAttributes([.immutable: false], ofItemAtPath: photo.path)
        try? fm.removeItem(at: copies)
        if had { try? fm.moveItem(at: kept, to: copies) }
        // Un .xlsx con cento voci non compresse che puntano tutte allo stesso mega di dati: aperto, sarebbe di cento mega.
        func le(_ v: Int, _ n: Int) -> Data { var d = Data(); for k in 0..<n { d.append(UInt8((v >> (8 * k)) & 255)) }; return d }
        func join(_ parts: [Data]) -> Data { var d = Data(); for x in parts { d.append(x) }; return d }
        let body = Data(repeating: 32, count: 1 << 20)
        var zip = join([le(0x0403_4B50, 4), Data(count: 26), body]), dir = Data()
        for i in 0..<100 {
            let name = Data("xl/a\(i).xml".utf8)
            dir.append(join([le(0x0201_4B50, 4), Data(count: 16), le(body.count, 4), le(body.count, 4), le(name.count, 2), Data(count: 16), name]))
        }
        let start = zip.count
        zip.append(join([dir, le(0x0605_4B50, 4), Data(count: 6), le(100, 2), le(dir.count, 4), le(start, 4), Data(count: 2)]))
        var why = ""
        do { _ = try LibXLSX.rows(from: zip) } catch let e as LibXLSX.Failure { why = e.message } catch {}
        check("un .xlsx che si gonfia si rifiuta prima di aprirlo", why.contains("archivio zip"))
        if !why.contains("archivio zip") { print("   motivo: \(why)") }
    }
    static func check(_ what: String, _ ok: Bool) {
        if ok { good += 1 } else { bad += 1 }; print(ok ? "OK " : "NO ", what)
        // Un avviso rimasto aperto coprirebbe tutte le prove dopo: conta come errore, una volta, e si chiude.
        if !ok, let f = core.failure { bad += 1; print("NO  avviso d'errore:", f.message); core.failure = nil }
    }
    /// Preme il primo elemento con quell'etichetta (o l'n-esimo).
    @discardableResult static func press(_ label: String, _ nth: Int = 0, exact: Bool = true, rightmost: Bool = false) async -> Bool {
        let en = L10n.isItalian ? label : L10n.s(label)
        var hits = elements().filter { (exact ? $0.label == label || $0.label == en : $0.label.contains(label) || $0.label.contains(en)) && $0.enabled && ($0.node as AnyObject).responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress)) }
        if rightmost { hits.sort { $0.node.accessibilityFrame().midX > $1.node.accessibilityFrame().midX } }
        guard hits.indices.contains(nth) else { check("trovo «\(label)»", false); return false }
        _ = hits[nth].node.accessibilityPerformPress()
        await wait(); return true
    }
    private static func event(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: top?.windowNumber ?? 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
    }
    /// Scorciatoia: passa dai menu, come farebbe l'app.
    @discardableResult static func key(_ c: String, _ mods: NSEvent.ModifierFlags) async -> Bool {
        // Codice vero del tasto: i caratteri li calcola il sistema, come con una tastiera.
        let codes: [String: CGKeyCode] = ["k": 40, "l": 37, "s": 1, "n": 45, "t": 17, "r": 15, ",": 43, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "ò": 41, "à": 39, "[": 33, "]": 30]
        guard let code = codes[c], let cg = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { print("tasto senza codice:", c); return false }
        var flags: CGEventFlags = []
        if mods.contains(.command) { flags.insert(.maskCommand) }; if mods.contains(.shift) { flags.insert(.maskShift) }
        if mods.contains(.option) { flags.insert(.maskAlternate) }; if mods.contains(.control) { flags.insert(.maskControl) }
        cg.flags = flags
        guard let e = NSEvent(cgEvent: cg) else { return false }
        NSApp.mainMenu?.update()
        // Come fa macOS: prima la finestra davanti, con le scorciatoie dei suoi pulsanti, poi il menu.
        let window = top?.performKeyEquivalent(with: e) == true
        let ok = window || NSApp.mainMenu?.performKeyEquivalent(with: e) == true
        if CraftLaunch.args.contains("--desk-tasti") {
            let items = (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }.filter { !$0.keyEquivalent.isEmpty }
            print("TASTO \(c): finestra \(window), esito \(ok), voci attive \(items.filter(\.isEnabled).count) su \(items.count), davanti \(top.map { "\(Swift.type(of: $0)) \($0.windowNumber)" } ?? "-"), finestre \(NSApp.windows.map { "\(Swift.type(of: $0)):\($0.isVisible)" })")
        }
        await wait(); return ok
    }
    static func type(_ c: String, _ code: UInt16 = 0) async { if let e = event(c, code, code >= 123 ? [.numericPad, .function] : []) { top?.sendEvent(e) }; await wait(0.25) }
    /// Solo in questo processo di prova: la finestra si crede in primo piano, altrimenti macOS non passa i gesti del mouse. Non ruba lo schermo.
    static func pretendKey() {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for (c, sel) in [(NSWindow.self as AnyClass, #selector(getter: NSWindow.isKeyWindow)), (NSWindow.self, #selector(getter: NSWindow.isMainWindow)), (NSApplication.self, #selector(getter: NSApplication.isActive))] {
            if let m = class_getInstanceMethod(c, sel) { method_setImplementation(m, imp_implementationWithBlock(yes)) }
        }
    }
    static func snap(_ name: String) {
        guard let dir = CraftLaunch.value("--desk-check"), !dir.hasPrefix("-"), let v = top?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        // Una PDFView in questa fotografia esce sempre bianca, anche fuori da WellCraft: la pagina si ridisegna dov'è sullo schermo.
        if let g = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
            for p in pdfs() {
                for page in p.visiblePages {
                    let box = page.bounds(for: p.displayBox), r = p.convert(p.convert(box, from: page), to: nil)
                    g.saveGState(); g.clip(to: p.convert(p.visibleRect, to: nil)); g.translateBy(x: r.minX, y: r.minY); g.scaleBy(x: r.width / box.width, y: r.height / box.height)
                    page.draw(with: p.displayBox, to: g); g.restoreGState()
                }
            }
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    static func pdfs() -> [PDFView] {
        var found: [PDFView] = []
        func walk(_ v: NSView) { if let p = v as? PDFView { found.append(p) } else { v.subviews.forEach(walk) } }
        if let v = top?.contentView { walk(v) }
        return found
    }
    static func home() async { nav.weekOffset = 0; router.root(); nav.show(.todayDay); await wait() }

    private static var page: NSScrollView? {
        var found: [NSScrollView] = []
        func walk(_ v: NSView) { if let s = v as? NSScrollView { found.append(s) }; v.subviews.forEach(walk) }
        if let v = main?.contentView { walk(v) }
        return found.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }
    static func scrollTop() async { if let s = page { s.contentView.scroll(to: .zero); s.reflectScrolledClipView(s.contentView); await wait(0.6) } }
    /// Scende di quasi una schermata nella pagina più grande; falso se è già in fondo.
    static func scrollDown() async -> Bool {
        guard let s = page, let d = s.documentView else { return false }
        let clip = s.contentView, end = d.frame.height - clip.bounds.height, y = min(end, clip.bounds.origin.y + clip.bounds.height * 0.9)
        guard y > clip.bounds.origin.y + 1 else { return false }
        clip.scroll(to: NSPoint(x: 0, y: y)); s.reflectScrolledClipView(clip); await wait(0.6)
        return true
    }
    /// Registro della tua IA (`--desk-registro`, senza `--demo`): serve un archivio inventato in cui l'IA ha scritto in Salute.
    private static func aiLog() async {
        await wait(3)
        guard let w = main else { check("finestra aperta", false); return }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1600, height: 1000)); w.makeKey(); await wait(1)
        let left = { core.get("health.ai.list").array.filter { $0["undoable"].bool } }
        guard let first = left().first else { check("l'archivio ha una voce da annullare", false); return }
        let title = first["title"].str, before = left().count
        nav.show(.aiLog); await wait(1); snap("registro")
        check("la voce scritta dall'IA si può annullare", has("Annulla: \(title)"))
        await press("Annulla: \(title)"); await wait(1); snap("registro-domanda"); check("prima chiede", main?.attachedSheet != nil && left().count == before)
        await press("Annulla la modifica"); await wait(1); snap("registro-dopo")
        check("annullata: la voce non c'è più", left().count == before - 1 && !has("Annulla: \(title)"))
    }

    /// Cattura a richiesta (`--desk-shots`, con `--desk-check <cartella>`): ogni vista di ogni area (Salute e Psiche comprese), qualche foglio
    /// e le scorciatoie, ognuno in un'immagine. Serve a guardare a occhio testi tagliati, residui di lingua e numeri; non controlla nulla.
    private static func shots() async {
        await wait(3)
        guard let w = main else { check("finestra aperta", false); return }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1600, height: 1300)); w.makeKey(); await wait(1)
        // Dati inventati in Salute e Psiche, per non fotografare schermate vuote.
        _ = core.perform("health.deadlines.save", ["title": "Controllo della vista", "kind": "Controllo", "due": "2026-12-20"])
        _ = core.perform("health.appointments.save", ["title": "Visita sportiva", "starts_at": "2026-12-10T10:00:00", "minutes": 30])
        _ = core.perform("health.measurements.save", ["kind": "weight", "value": 78.4, "unit": "kg", "at": core.today + "T08:00:00"])
        _ = core.perform("mind.checkin.save", ["date": core.today, "energy": 3, "mood": 4, "stress": 2])
        _ = core.perform("mind.entries.save", ["kind": "journal", "title": "Giornata tranquilla", "body": "Colazione con calma, poi due passi prima del lavoro.", "date": core.today, "at": core.today + "T08:15:00"])
        core.setMacRole(.both); await wait()
        for a in MacShellRules.areas(core) { for v in a.views {
            router.root(); nav.show(v); await wait(1.2); snap("vista-" + v.rawValue.replacingOccurrences(of: "/", with: "_"))
        } }
        // Nomi di seduta lunghi, con e senza spazi: si guardano nelle immagini.
        for (w, name) in zip(core.get("training.history.list").array, ["Spinta pesante del lunedì con panca inclinata e tricipiti lunghi", "SpintaPesanteDelLunediConPancaInclinataETricipitiLunghissimiAA"]) {
            _ = core.perform("training.workout.rename", ["id": w["id"].int ?? 0, "name": name])
        }
        for v in [MacView.trainHome, .trainHistory] { nav.show(v); await wait(1.2); snap("nomi-lunghi-" + v.rawValue.replacingOccurrences(of: "/", with: "_")) }
        nav.open(.privacy); await wait(1)
        check("in «Privacy» non c'è il blocco dell'app", has("Registro delle uscite") && !has("Blocco con")); router.root()
        await removedElsewhere()
        nav.show(.settings); await wait(); check("nelle Impostazioni non c'è il blocco dell'app", has("Aree visibili") && !has("Blocco")); await press("Nuovo promemoria"); snap("foglio-promemoria"); await press("Annulla")
        // «Hai un suggerimento?»: il modulo si apre e il testo entra intero nell'email. Non si preme l'invio: aprirebbe la posta.
        await press("Hai un suggerimento?", exact: false); await wait(1)
        check("suggerimento: si apre il modulo", main?.attachedSheet != nil && has("Inviacelo via mail")); snap("foglio-suggerimento")
        await press("Chiudi"); await wait(0.8); check("suggerimento: «Chiudi» chiude il modulo", main?.attachedSheet == nil)
        let mail = MoreSuggestion.idea.mail("Più recupero & «serie»\n100% + 5?").flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        check("suggerimento: il testo entra intero nell'email", mail?.path == "contatti@wellcraft.eu"
            && mail?.queryItems?.first { $0.name == "body" }?.value == "Più recupero & «serie»\r\n100% + 5?")
        nav.shortcuts = true; await wait(); snap("scorciatoie"); await press("Chiudi")
        nav.palette = true; await wait(); snap("ricerca"); nav.palette = false; await wait()
        // Grafici della pressione su casi limite: valori lontani, vicini, un buco, a cavallo d'anno.
        func bp(_ list: [(String, Double?, Double?)]) -> [DeskChartPoint] {
            DeskChart.points(list.map { d in J(["at": d.0, "value": d.1 as Any? ?? NSNull(), "value2": d.2 as Any? ?? NSNull()] as [String: Any]) }, date: { $0["at"].str }, value: "value", second: "value2")
        }
        let cases: [(String, [DeskChartPoint])] = [
            ("lontani", bp([("2026-12-01", 118, 76), ("2026-12-02", 122, 79), ("2026-12-04", 120, 78)])),
            ("vicini", bp([("2026-12-01", 92, 88), ("2026-12-02", 91, 89), ("2026-12-04", 90, 88)])),
            ("buco-e-anno", bp([("2026-12-20", 118, 76), ("2026-12-24", 121, 77), ("2026-12-28", nil, nil), ("2027-01-03", 119, 75), ("2027-01-09", 122, 78)]))]
        for (n, pts) in cases {
            let view = DeskChart(points: pts, name: L10n.s("Massima"), unit: "mmHg", tint: .purple, secondName: L10n.s("Minima")).frame(width: 760, height: 175).padding(18).background(.white)
            let r = ImageRenderer(content: view); r.scale = 2
            if let dir = CraftLaunch.value("--desk-check"), let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("grafico-\(n).png"))
            }
        }
        print("immagini salvate:", CraftLaunch.value("--desk-check") ?? "-")
    }

    /// «Abitudini e note» (`--desk-notes`): conferma, proposta su una nota confermata, dimentica, ripristina, elimina.
    private static func notes() async {
        await wait(3)
        guard let w = main else { check("finestra aperta", false); return }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1440, height: 1100)); w.makeKey(); await wait(1)
        func all() -> [J] { core.get("context.list")["notes"].array }
        func state(_ s: String) -> Int { all().filter { $0["status"].str == s }.count }
        for n in all() { _ = core.perform("context.forget", ["id": n["id"].str, "hard": true, "preview": false, "explicit": true]) }
        nav.show(.aiStatus); await wait(); check("senza note lo dice", has("Ancora nessuna nota"))
        guard let id = core.perform("context.propose", ["area": "nutrition", "kind": "preference", "title": "Preferisce cene leggere", "preview": false])?["note"]["id"].str else { check("proposta scritta", false); return }
        await wait(); check("la proposta si vede", has("Preferisce cene leggere")); snap("note-proposta")
        await press("Conferma"); check("Conferma la rende attiva", state("confirmed") == 1 && state("proposed") == 0)
        _ = core.perform("context.propose", ["id": id, "title": "Pranzo sempre in ufficio", "preview": false]); await wait()
        check("nota confermata e proposta insieme", has("Preferisce cene leggere") && has("Pranzo sempre in ufficio")); snap("note-insieme")
        await press("Rifiuta"); check("Rifiuta lascia la nota com’era", state("confirmed") == 1 && has("Preferisce cene leggere") && !has("Pranzo sempre in ufficio"))
        await press("Dimentica"); check("Dimentica", state("forgotten") == 1 && has("Preferisce cene leggere")); snap("note-dimenticata")
        await press("Ripristina"); check("Ripristina", state("confirmed") == 1 && state("forgotten") == 0)
        await press("Dimentica"); await press("Elimina"); check("prima di eliminare chiede", all().count == 1)
        await press("Elimina"); await wait(); check("Elimina toglie la nota", all().isEmpty && !has("Preferisce cene leggere"))
    }
    /// Scrive in un campo del foglio aperto, come farebbe la persona. `nth` conta i campi dall'alto.
    private static func fill(_ nth: Int, _ text: String) async {
        var fields: [NSView] = []
        func walk(_ v: NSView) { if let f = v as? NSTextField, f.isEditable { fields.append(f) } else if let t = v as? NSTextView, t.isEditable, !t.isFieldEditor { fields.append(t) }; v.subviews.forEach(walk) }
        guard let w = top, let root = w.contentView else { return }
        walk(root); fields.sort { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
        guard fields.indices.contains(nth) else { check("trovo il campo \(nth) del foglio", false); return }
        w.makeFirstResponder(fields[nth]); await wait(0.2)
        let editor = fields[nth] as? NSTextView ?? (fields[nth] as? NSTextField)?.currentEditor() as? NSTextView
        editor?.insertText(text, replacementRange: NSRange(location: 0, length: editor?.string.utf16.count ?? 0)); await wait(0.3)
    }
    /// Difetti che perdevano o cambiavano dati (`--desk-difetti`): A-03, A-04, A-07, A-08, A-09, A-10. Dati inventati.
    private static func defects() async {
        func diary() -> [J] { core.get("nutrition.diary.day", ["date": core.today])["meals"].array.flatMap { $0["items"].array } }
        // A-04: un alimento del catalogo mai usato prima si aggiunge davvero.
        let fresh = core.get("catalog.search", ["q": "mela", "limit": 20])
        let food = (fresh.array.isEmpty ? fresh["items"].array : fresh.array).first { $0["id"].int == nil && $0["catalog_id"].int != nil }
        check("catalogo: trovo un alimento mai usato", food != nil)
        if let food {
            let own = core.ownFood(food); check("catalogo: prende un id suo", (own?["id"].int ?? 0) > 0)
            let before = diary().count
            _ = core.perform("nutrition.diary.add", ["date": core.today, "meal": "Spuntino", "items": [["food_id": own?["id"].int ?? 0, "grams": 150]]])
            check("catalogo: entra nel diario", diary().count == before + 1)
        }
        // A-03: via subito, «Annulla» lo rimette.
        nav.show(.nutHome); await wait()
        let first = diary().first { !$0["quick"].bool } ?? J(nil), n = diary().count
        core.removeEntry(first); await wait()
        check("diario: la voce si toglie e compare «Annulla»", diary().count == n - 1 && has("Eliminato: ")); snap("annulla")
        await press("Annulla"); check("diario: «Annulla» la rimette", diary().count == n && !has("Eliminato: "))
        core.removeEntry(diary().first { !$0["quick"].bool } ?? J(nil)); await wait(UndoCenter.seconds + 1)
        check("diario: poi la barra sparisce e non resta copia", !has("Eliminato: ") && (try? core.run("trash.forget"))?["deleted"].int == 0)
        // A-09: i grammi si salvano anche passando a un altro campo.
        if let it = diary().first(where: { !$0["quick"].bool && ($0["grams"].double ?? 0) > 0 }) {
            await press(L10n.s(it["meal"].str))   // i pasti partono chiusi
            var fields: [NSTextField] = []
            func walk(_ v: NSView) { if let f = v as? NSTextField, f.isEditable { fields.append(f) }; v.subviews.forEach(walk) }
            if let v = main?.contentView { walk(v) }
            let g = Int(it["grams"].double ?? 0)
            if let f = fields.first(where: { $0.stringValue.filter(\.isNumber) == String(g) }), let other = fields.first(where: { $0 !== f }) {
                main?.makeFirstResponder(f); await wait(0.2)
                (f.currentEditor() as? NSTextView)?.insertText("77", replacementRange: NSRange(location: 0, length: f.stringValue.utf16.count)); await wait(0.2)
                main?.makeFirstResponder(other); await wait()
                check("grammi: salvati cambiando campo", diary().contains { $0["grams"].double == 77 })
            } else { check("grammi: trovo il campo di una voce", false) }
        }
        // A-07: ciò che si rilegge da un campo vale quanto prima, in ogni lingua.
        for v in [1320.0, 62.5, 36.6, 0.5] { check("numeri: \(v) si riscrive uguale", Double(Fmt.typed(v, digits: 1).replacingOccurrences(of: ",", with: ".")) == v) }
        // A-08: una bozza per programma, e la pagina non perde ciò che si stava scrivendo.
        core.taKeepDraft(1, ["id": 1, "name": "Uno"]); core.taKeepDraft(nil, ["name": "Nuova"]); core.taKeepDraft(2, ["id": 2, "name": "Due"])
        check("bozze: ognuna al suo posto", core.taDraft(1)["name"].str == "Uno" && core.taDraft(nil)["name"].str == "Nuova" && core.taDraft(2)["name"].str == "Due")
        for i in [1, 2] { core.taDropDraft(i) }; core.taDropDraft(nil)
        core.taSet("program.draft", ["id": 3, "name": "Vecchia"]); core.taKeepDraft(4, ["id": 4, "name": "Quattro"])
        check("bozze: quella della versione di prima si ritrova", core.taDraft(3)["name"].str == "Vecchia"); core.taDropDraft(3); core.taDropDraft(4)
        nav.show(.trainPrograms); await wait(); await press("Aggiungi un giorno"); let days = elements().filter { $0.label == "Elimina il giorno" }.count
        nav.show(.todayDay); await wait(); nav.show(.trainPrograms); await wait(1)
        check("scheda: uscendo e tornando le modifiche ci sono", has("Modifiche non ancora salvate") && elements().filter { $0.label == "Elimina il giorno" }.count == days); snap("scheda-ripresa")
    }

    /// Con le animazioni accese (`--desk-motion`, senza --no-motion): cambi rapidi e catture a metà movimento. Conta la pagina finale.
    private static func motion() async {
        await wait(3)
        guard let w = main else { check("finestra aperta", false); return }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1400, height: 900)); w.makeKey(); await wait(1)
        await home()
        let once = elements().filter { $0.label == "La tua settimana" }.count
        nav.show(.trainHome); await wait(0.12); snap("moto-1-allenamento-a-120ms")
        await wait(0.12); snap("moto-2-allenamento-a-240ms")
        for v in [MacView.nutHome, .healthOverview, .mindHome, .trainPrograms, .nutHome, .todayDay] { nav.show(v); await wait(0.03) }
        await wait(1); snap("moto-3-assestato")
        check("sei cambi in 180 ms: arriva Oggi", nav.view == .todayDay && has("La tua settimana"))
        check("niente pagine rimaste in scena", elements().filter { $0.label == "La tua settimana" }.count == once)
    }

    /// Ciò che tiene insieme le pagine: barra, ricerca, scorciatoie, aree nascoste, seduta da tastiera, registro. Le pagine hanno `--desk-pagine`.
    private static func run() async {
        await wait(3)
        guard let w = main else { check("finestra aperta", false); return }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1440, height: 1000)); w.makeKey(); await wait(1)
        // I menu rispondono solo alla finestra attiva: la si attiva soltanto se nessuno sta usando il Mac.
        let idle = [CGEventType.keyDown, .mouseMoved, .leftMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0
        if idle > 600 { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); await wait(1) }
        // Con lo schermo bloccato nessuna finestra diventa attiva: solo qui, l'app crede che lo sia.
        if !w.isKeyWindow {
            for sel in ["isKeyWindow", "isMainWindow"] { if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(sel)) { method_setImplementation(m, imp_implementationWithBlock({ (o: NSWindow) -> Bool in o === top } as @convention(block) (NSWindow) -> Bool)) } }
            for (c, sel) in [("NSApplication", "isActive")] { if let m = class_getInstanceMethod(NSClassFromString(c), NSSelectorFromString(sel)) { method_setImplementation(m, imp_implementationWithBlock({ (_: NSObject) -> Bool in true } as @convention(block) (NSObject) -> Bool)) } }
            if let m = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("keyWindow")) { method_setImplementation(m, imp_implementationWithBlock({ (_: NSObject) -> NSWindow? in top } as @convention(block) (NSObject) -> NSWindow?)) }
            if let m = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("mainWindow")) { method_setImplementation(m, imp_implementationWithBlock({ (_: NSObject) -> NSWindow? in main } as @convention(block) (NSObject) -> NSWindow?)) }
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            w.becomeKey(); w.becomeMain()
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: w); NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: w)
            await wait(1); print("finestra attiva simulata")
        }
        pretendKey()   // il fuoco della barra va solo a una finestra attiva
        let local = DeskLocal.shared
        check("senza problemi la barra non avvisa", DeskSignal.problems(SyncModel.shared).isEmpty)
        // Sincronizzazione ferma, modifiche in attesa, dati di prova e dati propri.
        let hour = 3_600_000.0, at = Date(), ms = at.timeIntervalSince1970 * 1000
        func trouble(_ code: String, since: Double? = nil, mac: Bool = true, hosting: Bool = false, internet: Bool = false) -> SyncTrouble? {
            SyncTrouble.of(code: code, message: "Prova", mac: mac, hosting: hosting, internet: internet, since: since)
        }
        check("un accesso rifiutato si dice, con che cosa fare", ["relay_unauthorized", "relay_forbidden", "wrong_slot", "wrong_key", "no_key"].allSatisfy { trouble($0)?.rejected == true && trouble($0)?.todo.isEmpty == false })
        check("un accesso rifiutato arriva subito in Oggi", trouble("relay_unauthorized", since: ms)?.shows(after: 3, now: at) == true)
        check("un server che non risponde arriva in Oggi solo se dura", trouble("network", since: ms - hour)?.shows(after: 3, now: at) == false && trouble("network", since: ms - 4 * hour)?.shows(after: 3, now: at) == true && trouble("network")?.shows(after: 3, now: at) == false)
        check("casella di questo Mac, server e iPhone hanno testi diversi", Set([trouble("network", hosting: true), trouble("network"), trouble("network", mac: false)].compactMap { $0?.title }).count == 3)
        check("un account in chiusura non è un guasto", trouble("relay_closing") == nil)
        check("le modifiche in attesa si dicono dopo un'ora", SyncTrouble.waiting(3, since: ms - 0.9 * hour, now: at) == nil && SyncTrouble.waiting(3, since: ms - 1.1 * hour, now: at) != nil && SyncTrouble.waiting(0, since: ms - 5 * hour, now: at) == nil)
        func merge(_ here: Int, _ hereTrial: Bool, _ there: Int?, _ thereTrial: Bool?, same: Bool = false) -> SyncMerge { SyncMerge.of(here: here, hereTrial: hereTrial, there: there, thereTrial: thereTrial, sameGroup: same) }
        func stops(_ m: SyncMerge) -> Bool { if case .stop = m { return true }; return false }
        check("una copia di prova non si unisce ai dati propri", stops(merge(5, false, 9, true)) && stops(merge(5, true, 9, false)) && stops(merge(0, true, nil, false)))
        check("due copie di prova, o un archivio vuoto, si uniscono", merge(5, true, 0, true) == .free && merge(0, false, 9, false) == .free && merge(0, false, 9, true) == .free)
        check("se tutti e due hanno dati si chiede", merge(5, false, 9, false) == .both(here: 5, there: 9) && merge(5, false, nil, nil) == .both(here: 5, there: nil))
        check("un codice rifatto per lo stesso gruppo non chiede nulla", merge(5, false, 9, false, same: true) == .free)
        // Grafici: un dato che manca interrompe la linea, le unità non si mescolano, le date illeggibili non contano.
        let rows = J([["at": "2026-12-04T08:00:00", "value": 121.0, "value2": 78.0, "unit": "mmHg"], ["at": "2026-12-01T08:00:00", "value": 118.0, "value2": 76.0, "unit": "mmHg"],
                      ["at": "2026-12-02T08:00:00", "unit": "mmHg"], ["at": "2026-12-03T08:00:00", "value": 119.0, "value2": 0.0, "unit": "mmHg"], ["at": "?", "value": 300.0, "unit": "mmHg"]] as [[String: Any]]).array
        let pts = DeskChart.points(rows, date: { $0["at"].str }, value: "value", second: "value2")
        check("grafico: ordine di data e righe illeggibili fuori", pts.map(\.value) == [118, 119, 121])
        check("grafico: un valore mancante interrompe la linea", pts.map(\.run) == [0, 1, 1])
        check("grafico: una minima mancante o a zero non si disegna", pts.map { $0.second == nil } == [false, true, false] && pts[0].secondRun != pts[2].secondRun)
        let units = DeskChart.sameUnit(J([["at": "2026-12-01", "value": 94.0, "unit": "mg/dL"], ["at": "2026-12-02", "value": 5.2, "unit": "mmol/L"], ["at": "2026-12-03", "value": 96.0, "unit": "mg/dL"]] as [[String: Any]]).array)
        let drawn = DeskChart.points(units.rows, date: { $0["at"].str }, value: "value")
        check("grafico: solo l'unità più recente", units.mixed && units.unit == "mg/dL" && drawn.map(\.value) == [94, 96])
        check("grafico: una misura in un'altra unità interrompe la linea", drawn.map(\.run) == [0, 1])
        // Nome interno nuovo: le preferenze di prima passano una volta sola e non coprono quelle nuove.
        let named = "desk.prova.\(UUID().uuidString)"
        if let d = UserDefaults(suiteName: named) {
            func now() -> [String: Any] { d.persistentDomain(forName: named) ?? [:] }
            d.set("nuovo", forKey: "scelto")
            MacOldPreferences.copy(["scelto": "vecchio", "nut.section": "diario"], into: d, having: now())
            check("le preferenze di prima passano al nome nuovo", d.string(forKey: "nut.section") == "diario" && d.string(forKey: "scelto") == "nuovo")
            d.removeObject(forKey: "nut.section")
            MacOldPreferences.copy(["nut.section": "diario"], into: d, having: now())
            check("le preferenze di prima passano una volta sola", d.string(forKey: "nut.section") == nil)
            d.removePersistentDomain(forName: named)
        } else { check("preferenze di prova col nome nuovo", false) }

        // Barra laterale, anche da tastiera: l'anello parte dalla voce cliccata.
        await home(); await press("Oggi", 0); check("clic su «Oggi» nella barra", nav.view == .todayDay)
        await type("\u{F701}", 125); await type("\u{F701}", 125); await type("\r", 36); check("barra: ↓ ↓ e Invio → Nutrizione", nav.area == .nutrition)
        for _ in 0..<4 { await type("\u{F700}", 126) }; await type("\r", 36); check("barra: ↑ fino in cima e Invio → Oggi", nav.area == .today)
        await press("Riduci la barra laterale"); check("barra ridotta", local.collapsed); snap("barra-ridotta")
        await press("Allenamento", 0); check("area dalla barra ridotta", nav.area == .training)
        await press("Apri la barra laterale"); check("barra aperta", !local.collapsed)
        router.select(.nutrition); await wait(); check("una schermata del telefono cambia area anche in Desk", nav.area == .nutrition)

        // Un'area nascosta in Aspetto sparisce dalla barra, da Oggi e dalla ricerca.
        for (key, name) in [("health", "Salute"), ("nutrition", "Nutrizione"), ("training", "Allenamento"), ("mind", "Diario")] {
            await home(); let was = elements().contains { $0.label == name }
            _ = core.perform("settings.set", ["key": "areas.\(key)", "value": false]); await wait(1)
            check("\(name) nascosta dalla barra e da Oggi", was && !elements().contains { $0.label == name })
            if key == "health" { snap("oggi-senza-salute") }
            _ = core.perform("settings.set", ["key": "areas.\(key)", "value": true]); await wait(1)
            check("\(name) di nuovo visibile", elements().contains { $0.label == name })
        }

        // Tastiera. I menu si aggiornano solo quando qualcuno li guarda.
        for m in NSApp.mainMenu?.items ?? [] { if let sub = m.submenu { sub.delegate?.menuNeedsUpdate?(sub); sub.update() } }
        let back = NSApp.mainMenu?.items.compactMap { $0.submenu?.items.first { $0.title == DeskKey.previous.title }?.keyEquivalent }.first ?? "["
        let ahead = NSApp.mainMenu?.items.compactMap { $0.submenu?.items.first { $0.title == DeskKey.next.title }?.keyEquivalent }.first ?? "]"
        let programs = core.get("training.programs.list").array
        if let id = programs.first?["id"].int { _ = core.perform("training.programs.duplicate", ["id": id]) }
        check("c'è una copia da cercare", core.get("training.programs.list").array.count == programs.count + 1)
        await home()
        let k = await key("k", .command); check("⌘K apre", k && nav.palette); snap("ricerca")
        for c in "stor" { await type(String(c)) }; await type("\r", 36); check("scrivo «stor» e Invio → Storico sedute", !nav.palette && nav.view == .trainHistory)
        await key("k", .command); await type("\u{F701}", 125); await type("\u{F701}", 125); await type("\u{F700}", 126); await type("\r", 36); check("frecce e Invio → Allenamento", !nav.palette && nav.view == .trainHome)
        await key("k", .command); await type("\u{1b}", 53); check("Esc chiude la ricerca", !nav.palette)
        await key("k", .command); await key("k", .command); check("⌘K una seconda volta chiude", !nav.palette)
        nav.show(.todayDay); await wait(); await key("k", .command); for c in "copia" { await type(String(c)) }; await type("\r", 36); await wait()
        check("⌘K apre una scheda per nome", nav.view == .trainPrograms && has("(copia)"))
        await key("k", .command); for c in "zzz" { await type(String(c)) }; check("nessun risultato", has("Nessun risultato")); await type("\r", 36); check("Invio senza risultati non fa nulla", nav.palette); nav.palette = false; await wait()
        await key("k", .command); await press("Libreria esercizi", exact: false); check("clic su un risultato", !nav.palette && nav.view == .trainLibrary); nav.palette = false; await wait()
        await key("k", [.command, .option]); check("⌥⌘K elenco delle scorciatoie", w.attachedSheet != nil); snap("scorciatoie")
        await press("Chiudi"); check("«Chiudi»", w.attachedSheet == nil)
        await key("s", [.command, .control]); check("⌃⌘S barra", local.collapsed); await key("s", [.command, .control]); check("⌃⌘S di nuovo", !local.collapsed)
        for (i, a) in MacArea.person.enumerated() { await key("\(i + 1)", .command); check("⌘\(i + 1) \(a.title)", nav.area == a) }
        await home(); await key(back, .command); check("⌘[ in Oggi non porta altrove", nav.view == .todayDay && nav.dayOffset == 0)
        nav.show(.nutHome); await wait(); await key(back, .command); check("⌘[ in Nutrizione", nav.dayOffset == -1 && nav.view == .nutHome)
        await key(ahead, .command); check("⌘] in Nutrizione", nav.dayOffset == 0)
        await key(back, .command); await key("t", [.command, .option]); check("⌥⌘T", nav.dayOffset == 0)
        nav.show(.nutPlan); await wait(); await key(back, .command); check("⌘[ nel piano: una settimana", nav.weekOffset == -1 && nav.view == .nutPlan); nav.weekOffset = 0
        // In Alimenti e Ricette cambia il giorno restando lì; Spesa e Credenza partono sempre da oggi.
        for v in [MacView.nutFoods, .nutSaved] { nav.show(v); await wait(); await key(back, .command); check("⌘[ in \(v.title): il giorno prima, senza uscire", nav.dayOffset == -1 && nav.view == v); nav.dayOffset = 0 }
        for v in [MacView.nutShopping, .nutPantry] { nav.show(v); await wait(); await key(back, .command); check("⌘[ in \(v.title) non cambia niente", nav.dayOffset == 0 && nav.view == v) }
        nav.show(.mindHome); await wait(); await key(back, .command); check("⌘[ nel Diario", nav.mindOffset == -1); await key(ahead, .command); await key(ahead, .command); check("Diario: niente giorni futuri", nav.mindOffset == 0)
        await key(",", .command); check("⌘, apre le Impostazioni", nav.view == .moreHome)
        await key("s", [.command, .shift]); await wait(0.6); check("⇧⌘S senza collegamento apre Sincronizzazione nel suo riquadro", nav.view == .moreHome && (has("Crea il collegamento") || has("crea il collegamento")))
        let r = core.revision; await key("r", .command); check("⌘R", core.revision > r)
        await key("n", [.command, .shift]); check("⇧⌘N apre la guida", nav.view == .trainPrograms && askedHow); snap("nuova-scheda")
        await home(); await key("k", .command); for c in "nuova sch" { await type(String(c)) }; await type("\r", 36); await wait()
        check("«Nuova scheda» da ⌘K apre la guida", nav.view == .trainPrograms && askedHow)
        await home(); nav.show(.trainPrograms); await wait(); check("tornando, la richiesta non si ripete", !askedHow)
        if !CraftStore.hidesUnfinished { for (i, role) in MacRole.choices.enumerated().reversed() { await key("\(i + 1)", [.command, .control]); check("⌃⌘\(i + 1) \(role.title)", core.macRole == role) } }
        nav.show(.nutHome); await wait(); router.open("credenza", area: .nutrition); await wait(1); check("una schermata del telefono si apre in un foglio, senza pannello di lato", router.path.isEmpty && main?.attachedSheet != nil); await type("\u{1b}", 53); await wait(1); check("Esc chiude il foglio", main?.attachedSheet == nil); router.sheet = nil; await wait()
        router.go(.training, "storico"); await wait(); check("«Vedi lo storico» porta alla pagina Storico", nav.view == .trainHistory && router.path.isEmpty && main?.attachedSheet == nil)

        _ = core.perform("training.workout.start", ["name": "Seduta di prova"]); await wait()
        // Tipo di serie: il cerchio col numero apre le scelte sotto le serie e «Annulla» le chiude (prima era un foglio).
        if let wid = core.get("training.workout.active")["id"].int, let ex = core.get("training.exercises.list").array.first?["id"].int {
            _ = core.perform("training.workout.add_exercises", ["workout_id": wid, "exercise_ids": [ex], "sets": 2]); await wait()
        }
        nav.show(.trainWorkout); await wait(1.2)
        await press("Serie 1"); await wait(0.8)
        check("tipo di serie: le scelte si aprono sotto le serie", main?.attachedSheet == nil && DeskUnfold.shared.layers.count == 1 && has("Serie di lavoro") && has("Elimina la serie")); snap("tipo-serie")
        await press("Annulla"); await wait(0.8)
        check("tipo di serie: «Annulla» chiude", DeskUnfold.shared.layers.isEmpty)
        await press("Serie 1"); await wait(0.8); await press("Back-off", exact: false); await wait(0.8)
        check("tipo di serie: la scelta si salva e chiude", DeskUnfold.shared.layers.isEmpty && core.get("training.workout.active")["exercises"][0]["sets"][0]["set_type"].str == "backoff")
        if let id = core.get("training.workout.active")["exercises"][0]["sets"][0]["id"].int { _ = core.perform("training.set.update", ["id": id, "set_type": "working"]); await wait() }
        // La stessa schermata con la tastiera del Mac: cifre, punto o virgola, Cancella, Invio, Esc.
        let firstSet = { core.get("training.workout.active")["exercises"][0]["sets"][0] }
        if let id = firstSet()["id"].int { _ = core.perform("training.set.update", ["id": id, "load_kg": 40, "reps": 8, "propagate": true]); await wait() }
        // La seduta del Mac è una griglia: peso e ripetizioni si scrivono nei campi, senza tastierino.
        await write(0, "52,5"); await type("\r", 36); await wait()
        check("seduta: il peso si scrive con la tastiera", firstSet()["load_kg"].double == 52.5)
        if let id = firstSet()["id"].int { _ = core.perform("training.set.update", ["id": id, "rir": 5]); await wait() }
        await write(1, "12"); await type("\r", 36); await wait()
        check("seduta: le ripetizioni si scrivono con la tastiera", firstSet()["reps"].int == 12); snap("seduta-tastiera")
        check("seduta: scritta la riserva, propone le serie dopo", has("Applica") && core.get("training.workout.active")["exercises"][0]["sets"][1]["load_kg"].double == 52.5)
        await press("Applica"); check("seduta: la proposta si applica col sì", (core.get("training.workout.active")["exercises"][0]["sets"][1]["load_kg"].double ?? 0) > 52.5); snap("seduta-proposta")

        // Registro della tua IA
        nav.show(.aiLog); await wait(); check("registro vuoto spiegato", has("Registro vuoto"))
        for r in [("T17:05:00", "Muse", "nutrition.water.add", "Modifica: Aggiunge acqua"), ("T16:58:00", "Claude", "training.next", "Lettura: Prossima seduta")] {
            _ = core.perform("settings.mcp_log.add", ["at": core.today + r.0, "client": r.1, "command": r.2, "summary": r.3])
        }
        await wait()
        check("registro: conteggi e righe", has("chiamate oggi") && has("Aggiunge acqua") && has("Prossima seduta")); snap("da-attivita")
        await press("Modifiche"); check("filtro Modifiche", has("Aggiunge acqua") && !has("Prossima seduta"))
        await press("Tutte"); await press("Prossima seduta", exact: false); check("riga espansa: dettaglio", has("training.next"))
        check("una chiamata non si annulla", !has("Annulla: Aggiunge acqua"))
        check("nessun errore", core.failure == nil)
        await localAI()
        let n = NSApp.windows.filter(\.isVisible).count; await key("n", [.command, .option]); await wait(1); check("⌥⌘N apre una finestra", NSApp.windows.filter(\.isVisible).count > n)
    }
    /// «Collega la tua IA»: avvia il server come lo avvierebbero Claude Code, un'altra app e l'estensione, e cerca un esercizio appena salvato qui.
    private static func localAI() async {
        let mark = "Prova collegamento \(UUID().uuidString.prefix(8))"
        core.perform("training.exercises.save", ["name": mark, "muscle": "Petto", "equipment": "Manubri"])
        core.put("mcp.enabled", "true"); core.put("mcp.allow.training", "true")
        func answers(_ tool: String, _ args: [String]) -> Bool {
            let p = Process(), i = Pipe(), o = Pipe()
            p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardInput = i; p.standardOutput = o
            guard (try? p.run()) != nil else { return false }
            i.fileHandleForWriting.write(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"training_exercises_list","arguments":{"q":"\#(mark)"}}}"#.utf8 + [10]))
            try? i.fileHandleForWriting.close()
            let out = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
            return out.contains(mark)
        }
        let line = MacLocalAI.command, start = "claude mcp add --scope user wellcraft -- "
        check("IA: il comando per Claude Code legge questo archivio", line.hasPrefix(start) && answers("/bin/sh", ["-c", String(line.dropFirst(start.count))]))
        let server = ((try? JSONSerialization.jsonObject(with: Data(MacLocalAI.config.utf8))) as? [String: [String: [String: Any]]])?["mcpServers"]?["wellcraft"]
        check("IA: la configurazione per altre app legge questo archivio", answers(server?["command"] as? String ?? "", server?["args"] as? [String] ?? []))
        var ok = false
        if let file = try? MacLocalAI.makeExtension() {
            let dir = file.deletingLastPathComponent().appendingPathComponent("aperta").path
            if let z = try? Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", file.path, dir]) {
                z.waitUntilExit()
                let m = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dir + "/manifest.json")))) as? [String: Any]
                let c = (m?["server"] as? [String: Any])?["mcp_config"] as? [String: Any]
                ok = answers(c?["command"] as? String ?? "", (c?["args"] as? [String] ?? []).map { $0.replacingOccurrences(of: "${__dirname}", with: dir) })
            }
        }
        check("IA: l'estensione per Claude legge questo archivio", ok)
        core.put("mcp.enabled", "false"); core.put("mcp.allow.training", "false")
    }

}
// MARK: - Banco di prova delle prestazioni (`--desk-bench`, con `--perf-log` per contare le chiamate al nucleo)
// Misura il blocco del thread principale: non dipende dallo schermo e funziona con la finestra trasparente.
// Righe «BANCO»: nome | blocco ms | stallo max ms | nucleo ms | chiamate | CPU ms | più pesanti.
extension MacDeskCheck {
    static func processAge() -> Double {
        var kp = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &kp, &size, nil, 0) == 0 else { return 0 }
        let tv = kp.kp_proc.p_starttime
        return Date().timeIntervalSince1970 - (Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6)
    }
    static func cpu() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }
    private static func row(_ name: String, window: Double = 0.9, _ action: () -> Void) async {
        let c0 = cpu()
        let r = await CraftBench.measure(name, window: window, action)
        print(String(format: "BANCO %@ | %.1f | %.1f | %.1f | %d | %.0f | %@", r.name, r.blockMs, r.maxStallMs, r.coreMs, r.calls, (cpu() - c0) * 1000, r.top))
    }
    /// Un passo ogni 8,3 ms per `steps` passi: fotogrammi che a 120 Hz non arriverebbero allo schermo.
    private static func play(_ name: String, _ steps: Int, _ step: @escaping (Int) -> Void) async {
        let hz = 1.0 / 120, t0 = CACurrentMediaTime(), c0 = cpu()
        var last = t0, worst = 0.0, lost = 0, k = 0
        CraftPerf.resetCore()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let t = Timer(timeInterval: hz, repeats: true) { t in
                let n = CACurrentMediaTime(), gap = n - last; last = n
                worst = max(worst, gap); lost += max(0, Int((gap / hz).rounded()) - 1)
                MainActor.assumeIsolated { step(k) }; k += 1
                if k >= steps { t.invalidate(); c.resume() }
            }
            RunLoop.main.add(t, forMode: .common)
        }
        print(String(format: "BANCO %@ | peggiore %.1f ms | persi %d su %d | nucleo %.1f ms × %d | CPU %.0f ms", name, worst * 1000, lost, steps, CraftPerf.coreTotalMs, CraftPerf.coreCalls, (cpu() - c0) * 1000))
    }
    private static func textFields(_ v: NSView?) -> [NSTextField] {
        guard let v else { return [] }
        if let f = v as? NSTextField, f.isEditable, !f.isHidden { return [f] }
        return v.subviews.flatMap(textFields)
    }
    private static func scrollViews(_ v: NSView) -> [NSScrollView] {
        if let s = v as? NSScrollView { return [s] }
        return v.subviews.flatMap(scrollViews)
    }
    /// Scorre la colonna più lunga della finestra fino in fondo e torna su.
    private static func scroll(_ name: String) async {
        guard let root = main?.contentView else { return }
        let all = scrollViews(root).filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 200 }
        guard let sv = all.max(by: { $0.documentView!.frame.height < $1.documentView!.frame.height }) else { print(String(localized: "BANCO \(name) | niente da scorrere")); return }
        let clip = sv.contentView
        await play("scorrimento \(name) (\(Int(sv.documentView!.frame.height)) pt)", 240) { k in
            let maxY = max(0, (sv.documentView?.frame.height ?? 0) - clip.bounds.height)
            let y = k < 120 ? min(maxY, CGFloat(k) * 14) : max(0, CGFloat(240 - k) * 14)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y)); sv.reflectScrolledClipView(clip)
        }
    }

    /// La finestra trasparente farebbe entrare l'app in App Nap, che rallenta i timer e falserebbe la misura.
    private static var awake: NSObjectProtocol?
    static func bench() async {
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "banco di prova")
        await wait(0.3)
        // Avvio: fino al primo mezzo secondo senza blocchi del thread principale.
        var calm = 0.0, last = CACurrentMediaTime()
        while calm < 0.5 { await wait(0.016); let n = CACurrentMediaTime(); if n - last > 0.03 { calm = 0 } else { calm += n - last }; last = n }
        print(String(format: "BANCO avvio: pronta (thread principale calmo) a %.0f ms dal lancio", (processAge() - 0.5) * 1000))
        guard let w = main else { print("BANCO nessuna finestra"); exit(1) }
        w.alphaValue = 0; w.ignoresMouseEvents = true
        w.setContentSize(NSSize(width: 1440, height: 900)); await wait(1)
        if let n = CraftLaunch.value("--bench-riquadri").flatMap(Int.init) {
            let w = MacTodayPage.widgets(core, core.get("today.page", ["date": core.today, "now": core.nowTime])), b = DeskBoards.shared
            b.reset("today", w); b.change("today", w) { l in for x in w.prefix(n) { l.add(x.id) } }
            nav.show(.todayDay); await wait(2)
            print("BANCO riquadri su Oggi: \(b.layout("today", w).shown(w).count)")
            for i in 1...3 { nav.show(.trainHome); await wait(1.2); await row("apre Oggi con \(n) riquadri, \(i)") { nav.show(.todayDay) }; await wait(1.2) }
            await scroll("Oggi con \(n) riquadri"); await row("riposo 3 s", window: 3) {}
            print("BANCO fine"); fflush(stdout); exit(0)
        }
        print("BANCO name | blocco ms | stallo max ms | nucleo ms | chiamate | CPU ms | più pesanti")
        await row("riposo 3 s", window: 3) {}
        let rounds = Int(CraftLaunch.value("--bench-rounds") ?? "") ?? 2
        let views = MacShellRules.areas(core).flatMap(\.views)
        for r in 1...rounds {
            for v in views { await row("r\(r) → \(v.rawValue)") { router.root(); nav.show(v) } }
        }
        nav.show(.todayDay); await wait(1)
        await row("riposo su Oggi 3 s", window: 3) {}
        await row("scrittura su Oggi") { core.put("desk.bench", "1") }
        await row("aggiorna (core.refresh) su Oggi") { core.refresh() }
        await row("ritorno nell'app su Oggi (didBecomeActive)") { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp) }
        await row("di nuovo nell'app, archivio non cambiato") { NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp) }
        nav.show(.nutHome); await wait(1)
        await row("scrittura su Nutrizione") { core.put("desk.bench", "2") }
        for v in [MacView.todayDay, .trainHome, .nutHome, .nutFoods, .trainLibrary, .healthOverview] {
            nav.show(v); await wait(1.2); await scroll(v.rawValue)
        }
        // Ricerca: tasti veri nel campo di ricerca della pagina.
        for v in [MacView.trainLibrary, .nutFoods] {
            nav.show(v); await wait(1.2)
            guard let field = textFields(main?.contentView).first, main?.makeFirstResponder(field) == true else { print(String(localized: "BANCO ricerca \(v.rawValue) | nessun campo")); continue }
            await wait(0.3)
            await play(String(localized: "digitazione nella ricerca \(v.rawValue) (5 tasti)"), 120) { k in
                if k % 24 == 0, let e = event(String("panca".dropFirst(k / 24).prefix(1)), 0, []) { top?.sendEvent(e) }
            }
            print(String(localized: "BANCO testo nella ricerca: «\((top?.firstResponder as? NSTextView)?.string ?? "nessun campo attivo")»"))
            main?.makeFirstResponder(nil); await wait(0.3)
        }
        // Seduta in corso: riposo (il tempo scorre ogni secondo) e spunta di una serie (due scritture).
        let wid = core.perform("training.workout.start", ["name": "Seduta del banco"])?["id"].int ?? 0
        if let ex = core.get("training.exercises.list").array.first?["id"].int { _ = core.perform("training.workout.add_exercises", ["workout_id": wid, "exercise_ids": [ex], "sets": 3]) }
        nav.show(.trainWorkout); await wait(1.5)
        await row("riposo 3 s con seduta in corso", window: 3) {}
        let set = core.get("training.workout.active")["exercises"][0]["sets"][0]["id"].int ?? 0
        await row("spunta una serie (set.update + after_set)") {
            core.perform("training.set.update", ["id": set, "done": true])
            _ = core.perform("training.workout.after_set", ["set_id": set])
        }
        nav.show(.todayDay); await wait(1)
        nav.palette = true; await wait(1)
        await play("digitazione nella palette (10 tasti)", 120) { k in
            if k % 12 == 0, let e = event(String("pancabil".dropFirst(k / 12 % 8).prefix(1)), 0, []) { top?.sendEvent(e) }
        }
        print(String(localized: "BANCO testo nella palette: «\((top?.firstResponder as? NSTextView)?.string ?? "nessun campo attivo")»"))
        nav.palette = false; await wait(0.5)
        print("BANCO fine"); fflush(stdout); exit(0)
    }
}
#endif
#endif
