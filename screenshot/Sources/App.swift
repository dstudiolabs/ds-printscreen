// DS PrintScreen («Снимок экрана») — программа строки меню на DStudioKit.
// Сочетание (по умолчанию ⇧⌘9) настраивается в «Основное». Нужна «Запись экрана» — выдаётся в мастере первого запуска.
import AppKit
import Carbon
import SwiftUI

let SYMBOL = "camera.viewfinder"
let TAGLINE = "app.tagline"
let FEED = "https://dstudio.com.ua/soft/ds-printscreen/latest.json"
/// ⇧⌘9
let DEFAULT_COMBO = KeyCombo(keyCode: UInt32(kVK_ANSI_9), mods: UInt32(cmdKey | shiftKey))

@main
final class AppDelegate: NSObject, NSApplicationDelegate, KitMenuBarOwner {
    var menuBar: MenuBarController?
    let shots = ShotController()

    static func main() {
        let app = NSApplication.shared
        let name = Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? L("app.name")
        if MainActor.assumeIsolated({ kitHandleCLI(symbol: SYMBOL, name: name, tagline: TAGLINE) }) { return }
        let d = AppDelegate()
        app.delegate = d
        app.run()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        var cfg = KitConfig(tagline: TAGLINE, symbol: SYMBOL, updateFeed: FEED)
        cfg.features = [("keyboard", "feat.hotkey"),
                        ("pencil.tip.crop.circle", "feat.marks"),
                        ("doc.on.clipboard", "feat.done")]
        cfg.permissions = [.screenRecording(why: "perm.screen.why")]
        cfg.generalPane = { [shots] in AnyView(ShotSettings(c: shots)) }
        cfg.onboardingFinish = { [shots] in AnyView(ShotFinish(c: shots)) }
        cfg.stateDump = { [shots] in shots.state() }
        Kit.start(cfg)
        shots.start()
        menuBar = MenuBarController(icon: LogoArt.menuIcon(symbol: SYMBOL), tooltip: Kit.shared.name) { [shots] in ShotPanel(c: shots) }
        shots.hideMenuPanel = { [weak self] in self?.menuBar?.hide() }
        installHooks()
    }

    func applicationWillTerminate(_ n: Notification) { shots.stop() }

    /// Свои тестовые хуки: demo — нарисовать экраны выделения в PNG; selftest — проверки функции без экрана
    func installHooks() {
        let h = Kit.shared.hooks
        h.on("demo") { args in shotDemo(args.first ?? NSTemporaryDirectory() + "shot-demo") }
        h.on("selftest") { [shots] args in shots.selfTest(out: args.first ?? NSTemporaryDirectory() + "shot-selftest.json") }
        h.on("hotkey") { [shots] args in
            // hotkey activate — включить сохранённое сочетание (при проверке они выключены, чтобы не мешать Маку владельца)
            if args.first == "activate" { shots.hotkey?.activate() }
        }
    }
}

// MARK: управление снимками

@MainActor
final class ShotController: ObservableObject {
    var session: ShotSession?
    var thumb: ThumbPanel?
    var thumbTimer: Timer?
    var hotkey: HotKeySetting?
    var hideMenuPanel: () -> Void = {}
    @Published var todayCount = 0
    @Published var lastFile: URL?

    var d: UserDefaults { Kit.shared.defaults }
    /// сколько секунд висит миниатюра
    var thumbSeconds: Double {
        get { d.object(forKey: "shot.thumbSeconds") as? Double ?? 7 }
        set { d.set(newValue, forKey: "shot.thumbSeconds"); objectWillChange.send() }
    }
    /// сохранять копию в папку (кроме временной)
    var saveCopy: Bool {
        get { d.bool(forKey: "shot.saveCopy") }
        set { d.set(newValue, forKey: "shot.saveCopy"); objectWillChange.send() }
    }
    var copyFolder: URL {
        get { d.string(forKey: "shot.folder").map { URL(fileURLWithPath: $0) }
              ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent(L("shot.folder")) }
        set { d.set(newValue.path, forKey: "shot.folder"); objectWillChange.send() }
    }

    func start() {
        cleanOld()
        countToday()
        hotkey = HotKeySetting(id: 1, key: "shot.hotkey", default: DEFAULT_COMBO) { [weak self] in self?.shoot() }
        // при проверке сочетание не включаем: у владельца ⇧⌘9 занят «Помощником DStudio»
        if !Kit.shared.isTest { hotkey?.activate() }
    }

    func stop() { HotKeys.shared.unregister(1) }

    func countToday() {
        todayCount = (try? FileManager.default.contentsOfDirectory(atPath: SHOTS_DIR).filter { $0.hasSuffix(".png") }.count) ?? 0
    }

    /// снимки старше суток — удалить (macOS и сама чистит временную папку, но реже)
    func cleanOld() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: SHOTS_DIR, withIntermediateDirectories: true)
        for f in (try? fm.contentsOfDirectory(atPath: SHOTS_DIR)) ?? [] {
            let p = (SHOTS_DIR as NSString).appendingPathComponent(f)
            if let dt = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date, Date().timeIntervalSince(dt) > 86400 { try? fm.removeItem(atPath: p) }
        }
    }

    var canCapture: Bool { Kit.shared.permissions.isGranted("screen") }

    func shoot() {
        hideMenuPanel()
        guard session == nil else { return }
        Kit.shared.permissions.refresh()
        guard canCapture else {
            // без разрешения — понятное окно с одной кнопкой, а не молчание
            Kit.shared.showSettings("permissions")
            return
        }
        hideThumb(animated: false)
        let s = ShotSession { [weak self] rep, saveAs in self?.finished(rep, saveAs: saveAs) }
        session = s
        Task { @MainActor in
            do {
                let shots = try await captureScreens()
                guard !shots.isEmpty else { self.session = nil; return }
                s.show(shots)
            } catch {
                self.session = nil
                notify(Kit.shared.name, L("shot.err.capture", "\(error.localizedDescription)"))
            }
        }
    }

    /// Сохранить готовую картинку: временная папка (+ копия), буфер обмена, миниатюра
    @discardableResult
    func store(_ rep: NSBitmapImageRep, pasteboard: NSPasteboard = .general) -> URL? {
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = f.string(from: Date())
        let url = URL(fileURLWithPath: SHOTS_DIR).appendingPathComponent("snimok-\(stamp).png")
        try? FileManager.default.createDirectory(atPath: SHOTS_DIR, withIntermediateDirectories: true)
        do { try png.write(to: url) } catch { notify(Kit.shared.name, L("shot.err.save", "\(error.localizedDescription)")); return nil }
        if saveCopy {
            try? FileManager.default.createDirectory(at: copyFolder, withIntermediateDirectories: true)
            try? png.write(to: copyFolder.appendingPathComponent(L("shot.filename", "\(stamp)")))
        }
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        pasteboard.clearContents()
        pasteboard.writeObjects([img])
        lastFile = url
        countToday()
        return url
    }

    func finished(_ rep: NSBitmapImageRep?, saveAs: Bool) {
        session = nil
        guard let rep, let url = store(rep) else { return }
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        if saveAs {
            let p = NSSavePanel()
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            p.nameFieldStringValue = L("shot.filename", "\(f.string(from: Date()))")
            p.allowedContentTypes = [.png]
            p.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            NSApp.activate(ignoringOtherApps: true)
            if p.runModal() == .OK, let dest = p.url { try? FileManager.default.copyItem(at: url, to: dest); showThumb(dest, img); return }
        }
        showThumb(url, img)
    }

    // MARK: миниатюра: висит thumbSeconds, при наведении не исчезает
    func showThumb(_ url: URL, _ img: NSImage) {
        hideThumb(animated: false)
        guard let screen = NSScreen.main else { return }
        let maxW: CGFloat = 240, maxH: CGFloat = 170
        let k = min(maxW / img.size.width, maxH / img.size.height, 1)
        let size = NSSize(width: max(90, (img.size.width * k).rounded()), height: max(60, (img.size.height * k).rounded()))
        let vf = screen.visibleFrame
        let target = NSRect(x: vf.maxX - size.width - 20, y: vf.minY + 20, width: size.width, height: size.height)
        let p = ThumbPanel(contentRect: target.offsetBy(dx: size.width + 40, dy: 0), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false
        let v = ThumbView(frame: NSRect(origin: .zero, size: size), file: url, image: img)
        v.onGone = { [weak self] keep in if !keep { self?.hideThumb(animated: true) } else { self?.armTimer() } }
        v.onHover = { [weak self] on in if on { self?.thumbTimer?.invalidate() } else { self?.armTimer() } }
        p.contentView = v
        p.orderFrontRegardless()
        thumb = p
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.25; c.timingFunction = .init(name: .easeOut); p.animator().setFrame(target, display: true) }
        armTimer()
    }
    func armTimer() {
        thumbTimer?.invalidate()
        thumbTimer = Timer.scheduledTimer(withTimeInterval: thumbSeconds, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.hideThumb(animated: true) } }
    }
    func hideThumb(animated: Bool) {
        thumbTimer?.invalidate(); thumbTimer = nil
        guard let p = thumb else { return }
        thumb = nil
        guard animated else { p.orderOut(nil); return }
        let to = p.frame.offsetBy(dx: p.frame.width + 40, dy: 0)
        NSAnimationContext.runAnimationGroup({ c in c.duration = 0.22; c.timingFunction = .init(name: .easeIn); p.animator().setFrame(to, display: true) },
                                             completionHandler: { p.orderOut(nil) })
    }

    func openFolder() {
        try? FileManager.default.createDirectory(atPath: SHOTS_DIR, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: SHOTS_DIR))
    }

    func state() -> [String: Any] {
        ["hotkey": hotkey?.combo.display ?? "", "hotkeyActive": hotkey?.active ?? false, "todayCount": todayCount,
         "shotsDir": SHOTS_DIR, "thumbSeconds": thumbSeconds, "saveCopy": saveCopy, "copyFolder": copyFolder.path,
         "screenPermission": canCapture]
    }

    // MARK: самопроверка функции без экрана и без нажатий

    func selfTest(out: String) {
        var r: [String: Any] = [:]
        var ok = true
        func check(_ name: String, _ v: Bool, _ note: String = "") { r[name] = v ? "ok" : "FAIL \(note)"; if !v { ok = false } }
        // 1. экран выделения рисует картинку в полном разрешении экрана (@2x) с пометками
        let W = 800, H = 500, sc = 2
        let screenRep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * sc, pixelsHigh: H * sc, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        screenRep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: screenRep)
        NSColor.systemTeal.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        NSGraphicsContext.restoreGraphicsState()
        let v = ShotView(frame: NSRect(x: 0, y: 0, width: W, height: H), image: screenRep.cgImage!)
        v.sel = NSRect(x: 100, y: 100, width: 300, height: 200)
        v.marks = [Mark(tool: .arrow, color: SHOT_COLORS[0].0, points: [NSPoint(x: 120, y: 120), NSPoint(x: 300, y: 250)]),
                   Mark(tool: .text, color: SHOT_COLORS[0].0, points: [NSPoint(x: 130, y: 260)], text: L("comp.st.verifying"))]
        let rep = v.render()
        check("render_size_2x", rep?.pixelsWide == 600 && rep?.pixelsHigh == 400, "\(rep?.pixelsWide ?? 0)x\(rep?.pixelsHigh ?? 0)")
        // красная стрелка действительно нарисована поверх снимка
        if let rep { let c = rep.colorAt(x: 2 * (210 - 100), y: 2 * (300 - 185)); check("marks_drawn", (c?.redComponent ?? 0) > 0.6 && (c?.greenComponent ?? 1) < 0.5, "\(String(describing: c))") }
        // 2. сохранение в папку и в буфер (отдельный буфер — не трогаем буфер обмена владельца)
        let pb = NSPasteboard(name: .init("ua.dstudio.screenshot.selftest"))
        let before = todayCount
        if let rep, let url = store(rep, pasteboard: pb) {
            check("file_saved", FileManager.default.fileExists(atPath: url.path))
            check("file_png_size", NSImage(contentsOf: url)?.representations.first?.pixelsWide == 600)
            check("pasteboard_has_image", pb.canReadObject(forClasses: [NSImage.self], options: nil))
            check("count_increased", todayCount == before + 1, "\(before)→\(todayCount)")
            try? FileManager.default.removeItem(at: url); countToday()
        } else { check("file_saved", false) }
        pb.releaseGlobally()
        // 3. старые снимки (старше суток) удаляются
        let old = URL(fileURLWithPath: SHOTS_DIR).appendingPathComponent("snimok-old-test.png")
        try? Data([0]).write(to: old)
        try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-90000)], ofItemAtPath: old.path)
        cleanOld()
        check("old_cleaned", !FileManager.default.fileExists(atPath: old.path))
        // 4. глобальное сочетание: редкое ⌃⌥⇧⌘F19 регистрируется и снимается (без нажатий)
        let rare = KeyCombo(keyCode: 80, mods: UInt32(cmdKey | shiftKey | optionKey | controlKey))
        check("hotkey_register", HotKeys.shared.register(99, rare) {})
        HotKeys.shared.unregister(99)
        check("hotkey_unregister", !HotKeys.shared.isRegistered(99))
        check("hotkey_display", DEFAULT_COMBO.display == "⇧⌘9", DEFAULT_COMBO.display)
        // 5. сочетание без ⌘/⌃/⌥ не принимается
        check("hotkey_reject_plain", hotkey?.trySet(KeyCombo(keyCode: 0, mods: 0)) != nil)
        r["ALL"] = ok ? "ok" : "FAIL"
        if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
    }
}

// MARK: интерфейс

struct ShotPanel: View {
    @ObservedObject var c: ShotController
    @ObservedObject var perms: PermissionCenter = Kit.shared.permissions
    @EnvironmentObject var kit: Kit
    var body: some View {
        VStack(spacing: 8) {
            if !perms.isGranted("screen") {
                VStack(alignment: .leading, spacing: 8) {
                    Notice(text: L("panel.needperm"), symbol: "lock.fill", color: DS.orange)
                    PrimaryButton(title: L("panel.allowscreen"), symbol: "lock.open.fill", wide: true) { c.hideMenuPanel(); kit.showSettings("permissions") }
                }
            }
            PanelActionButton(title: L("panel.capture"), subtitle: L("panel.capture.sub"), symbol: "camera.viewfinder",
                              trailing: c.hotkey?.combo.display) { c.shoot() }
            PanelActionButton(title: L("panel.today"), subtitle: c.todayCount == 0 ? L("panel.today.empty") : L("panel.today.count", "\(c.todayCount)"),
                              symbol: "folder", prominent: false) { c.hideMenuPanel(); c.openFolder() }
        }
    }
}

struct ShotSettings: View {
    @ObservedObject var c: ShotController
    var body: some View {
        SettingsGroup(L("set.group")) {
            SettingsRow("keyboard", L("set.hotkey"), detail: L("set.hotkey.detail")) {
                if let h = c.hotkey { HotKeyRecorder(setting: h) }
            }
            SettingsRow("rectangle.inset.bottomright.filled", L("set.thumb"), detail: L("set.thumb.detail")) {
                ChoiceButtons(options: [(4.0, L("sec.4"), "hare"), (7.0, L("sec.7"), "clock"), (15.0, L("sec.15"), "tortoise")],
                              selection: Binding(get: { c.thumbSeconds }, set: { c.thumbSeconds = $0 }))
            }
            SettingsRow("folder", L("set.copy"), detail: c.saveCopy ? c.copyFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                        : L("set.copy.off"), divider: false) {
                HStack(spacing: 8) {
                    if c.saveCopy {
                        SecondaryButton(title: L("set.copy.choose"), symbol: "folder.badge.gearshape") { pickFolder() }
                    }
                    KitToggle(isOn: Binding(get: { c.saveCopy }, set: { c.saveCopy = $0 }))
                }
            }
        }
    }
    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = L("set.copy.prompt")
        p.directoryURL = c.copyFolder
        if p.runModal() == .OK, let u = p.url { c.copyFolder = u }
    }
}

struct ShotFinish: View {
    @ObservedObject var c: ShotController
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Text(L("finish.press")).font(.system(size: 15)).foregroundStyle(DS.dim)
                KeyCaps(text: c.hotkey?.combo.display ?? "⇧⌘9")
                Text(L("finish.select")).font(.system(size: 15)).foregroundStyle(DS.dim)
            }
            Text(L("finish.hint"))
                .font(DS.small).foregroundStyle(DS.faint).multilineTextAlignment(.center)
        }
    }
}
