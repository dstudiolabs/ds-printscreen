// DStudioKit — общая основа программ DStudio для Mac.
//
// Программа описывает себя одной структурой KitConfig и вызывает Kit.start(config) в applicationDidFinishLaunching.
// Основа даёт: тему (лайм на графите, светлая/тёмная), окно настроек с боковым меню, мастер первого запуска
// с разрешениями, «Компоненты» (скачать/проверить/удалить), обновления по latest.json, «О программе»,
// значок в строке меню с панелью, глобальные сочетания клавиш и тестовые хуки для снимков без мыши.
//
// Название программы — ОДНО место: APP_NAME в <программа>/app.conf (попадает в Info.plist, отсюда читаем).
//
// Проверка без мыши (DSKIT_TEST=1): окна открываются ПОЗАДИ остальных и не забирают фокус, системные запросы
// разрешений не показываются, автозапуск не трогается. DSKIT_PROFILE=<папка> — чистые настройки: свой домен
// UserDefaults и своя папка данных (для «круга с нуля»). Команды — DistributedNotification «<bundle id>.kit»
// со строкой, например: `show settings components`, `theme dark`, `state /tmp/s.json` (см. Hooks.swift).
import AppKit
import SwiftUI

/// Раздел окна настроек
struct SettingsPane: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let view: () -> AnyView
}

/// Описание программы для основы
struct KitConfig {
    /// одна фраза: что делает программа
    var tagline: String
    /// SF Symbol программы (значок на плашке, мастер, «О программе»)
    var symbol: String
    /// 2–4 пункта для экрана «Здравствуйте» мастера: (SF Symbol, текст)
    var features: [(String, String)] = []
    var permissions: [Permission] = []
    var components: [ComponentSpec] = []
    /// адрес latest.json (константа программы); переопределяется DSKIT_UPDATE_URL для проверки.
    /// Если в Info.plist есть DSUpdateFeeds (его пишет bin/build.sh: GitHub releases/latest, затем сайт) — берётся он.
    var updateFeed: String
    /// запасные адреса latest.json: спрашиваются по очереди, если основной не ответил
    var updateMirrors: [String] = []
    /// свои настройки программы — сверху раздела «Основное»
    var generalPane: (() -> AnyView)? = nil
    /// дополнительные разделы (после «Основное»)
    var extraPanes: [SettingsPane] = []
    /// последний шаг мастера: «как пользоваться» (без него — общий текст)
    var onboardingFinish: (() -> AnyView)? = nil
    /// перед удалением программы: убрать своё (правила sudo, файлы вне папки данных). false — отменить удаление
    var onUninstall: (() -> Bool)? = nil
    /// что добавить в `state` для проверок
    var stateDump: (() -> [String: Any])? = nil
    /// ключ словаря: строка-оговорка внизу «О программе» (например, «неофициальная, не связана с …»)
    var aboutNote: String? = nil
    /// включать ли пункт «Открывать при входе в систему» (программам строки меню — да)
    var offersLaunchAtLogin = true
}

@MainActor
final class Kit: ObservableObject {
    static var shared: Kit!

    let config: KitConfig
    /// название из Info.plist; на экране — L("app.name") на выбранном языке
    let baseName: String
    var name: String { let s = L("app.name"); return s == "app.name" ? baseName : s }
    let version: String
    let build: String
    let bundleID: String
    let defaults: UserDefaults
    let defaultsSuite: String?
    /// ~/Library/Application Support/<bundle id>/ (или <профиль>/Support при DSKIT_PROFILE)
    let supportDir: URL
    let isTest: Bool

    let theme: ThemeCenter
    let lang: LangCenter
    let permissions: PermissionCenter
    let components: ComponentManager
    let updater: Updater
    let hooks = Hooks()

    private var windows: [String: NSWindow] = [:]
    /// идёт удаление — ничего больше не записывать в настройки
    private(set) var uninstalling = false
    let settingsModel = SettingsModel()

    private init(_ c: KitConfig) {
        config = c
        let info = Bundle.main.infoDictionary ?? [:]
        baseName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? ProcessInfo.processInfo.processName
        version = (info["CFBundleShortVersionString"] as? String) ?? "0.0"
        build = (info["CFBundleVersion"] as? String) ?? "0"
        bundleID = Bundle.main.bundleIdentifier ?? "ua.dstudio.app"
        let env = ProcessInfo.processInfo.environment
        isTest = env["DSKIT_TEST"] == "1"
        if let p = env["DSKIT_PROFILE"], !p.isEmpty {
            let dir = URL(fileURLWithPath: p)
            let suite = bundleID + ".profile." + dir.lastPathComponent.replacingOccurrences(of: ".", with: "-")
            defaultsSuite = suite
            defaults = UserDefaults(suiteName: suite) ?? .standard
            supportDir = dir.appendingPathComponent("Support")
        } else {
            defaultsSuite = nil
            defaults = .standard
            supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(bundleID)
        }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        theme = ThemeCenter(defaults: defaults)
        lang = LangCenter(defaults: defaults)
        permissions = PermissionCenter(c.permissions)
        components = ComponentManager(specs: c.components, root: supportDir.appendingPathComponent("Components"))
        // DSKIT_UPDATE_URL — один адрес или несколько через запятую (проверка запасного пути)
        let feeds: [String]
        if let e = env["DSKIT_UPDATE_URL"], !e.isEmpty {
            feeds = e.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        } else if let p = info["DSUpdateFeeds"] as? [String], !p.isEmpty {
            feeds = p
        } else {
            feeds = [c.updateFeed] + c.updateMirrors
        }
        updater = Updater(feeds: feeds, current: version, defaults: defaults)
    }

    /// Запустить основу. Вызывать из applicationDidFinishLaunching.
    static func start(_ c: KitConfig) {
        let k = Kit(c)
        shared = k
        k.theme.apply()
        NotificationCenter.default.addObserver(forName: .kitLanguageChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { k.retitleWindows() }
        }
        // тестовые хуки слушаем ТОЛЬКО в режиме проверки: в выпущенной программе чужой процесс не должен
        // уметь её удалить, переключить или записать файл через DistributedNotification
        if k.isTest { k.hooks.install(k) }
        if !k.onboarded { k.showOnboarding() }
        if !k.isTest { k.updater.autoCheckIfDue() }
        k.updater.onAvailable = { [weak k] info in k?.showUpdate(info) }
    }

    /// заголовки окон на текущем языке (видны в Mission Control и меню «Окно»)
    func retitleWindows() {
        windows["settings"]?.title = L("win.settings", name)
        windows["update"]?.title = L("win.update", name)
        windows["onboarding"]?.title = name
    }

    // MARK: первый запуск

    var onboarded: Bool {
        get { defaults.bool(forKey: "kit.onboarded") }
        set { defaults.set(newValue, forKey: "kit.onboarded") }
    }

    // MARK: окна

    /// Окно с SwiftUI-содержимым. Повторный вызов с тем же id — то же окно.
    @discardableResult
    func window<V: View>(_ id: String, title: String, size: NSSize, resizable: Bool = false, @ViewBuilder content: () -> V) -> NSWindow {
        if let w = windows[id] { present(w); return w }
        let host = NSHostingController(rootView: KitRoot { content() }.environmentObject(self).environmentObject(theme).environmentObject(lang))
        host.sizingOptions = []          // размер окна задаём мы, а не «идеальный размер» SwiftUI
        var style: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]
        if resizable { style.insert(.resizable); style.insert(.miniaturizable) }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.contentViewController = host
        w.setContentSize(size)
        w.title = title
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.identifier = NSUserInterfaceItemIdentifier(id)
        w.center()
        windows[id] = w
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowClosed(id) }
        }
        present(w)
        return w
    }

    /// Показать окно: обычно — вперёд и активировать; при проверке — позади всех, без фокуса.
    func present(_ w: NSWindow) {
        if isTest {
            w.orderBack(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
        }
    }

    func close(_ id: String) { windows[id]?.close() }
    func closeAll() { for w in windows.values { w.close() } }
    var openWindowIDs: [String] { windows.filter { $0.value.isVisible }.map(\.key).sorted() }

    private func windowClosed(_ id: String) {
        windows[id] = nil
        if id == "onboarding" && !onboarded && !uninstalling { onboarded = true }   // закрыли крестиком — не показывать каждый запуск
        permissions.windowsChanged(anyOpen: !windows.isEmpty)
    }

    func showSettings(_ pane: String = "general") {
        settingsModel.pane = pane
        window("settings", title: L("win.settings", "\(name)"), size: NSSize(width: 780, height: 540)) { SettingsShell() }
        permissions.windowsChanged(anyOpen: true)
    }

    func showOnboarding(step: Int = 0) {
        let m = OnboardingModel.shared
        m.step = step
        window("onboarding", title: name, size: NSSize(width: 620, height: 560)) { OnboardingView(model: m) }
        permissions.windowsChanged(anyOpen: true)
    }

    func showUpdate(_ info: UpdateInfo) {
        close("update")
        window("update", title: L("win.update", "\(name)"), size: NSSize(width: 480, height: 450)) { UpdateWindow(info: info) }
    }

    // MARK: удаление программы

    /// Удалить программу и все её данные: компоненты, настройки, автозапуск, своё у программы (onUninstall).
    /// confirm: false — без вопроса (для проверки хуком).
    func uninstall(confirm: Bool = true) {
        if confirm {
            let a = NSAlert()
            a.messageText = L("uninstall.ask", "\(name)")
            a.informativeText = L("uninstall.text", "\(components.specs.isEmpty ? "" : ", \(fmtBytes(components.installedBytes))")")
            a.alertStyle = .warning
            a.addButton(withTitle: L("common.remove"))
            a.addButton(withTitle: L("common.cancel"))
            a.buttons.first?.hasDestructiveAction = true
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        uninstalling = true
        if let extra = config.onUninstall, !extra() { uninstalling = false; return }
        for w in windows.values { w.orderOut(nil) }
        LaunchAtLogin.set(false, test: isTest)
        try? FileManager.default.removeItem(at: supportDir)
        let domain = defaultsSuite ?? bundleID
        for k in defaults.dictionaryRepresentation().keys where k.hasPrefix("kit.") || defaults.persistentDomain(forName: domain)?[k] != nil {
            defaults.removeObject(forKey: k)
        }
        UserDefaults.standard.removePersistentDomain(forName: domain)
        defaults.synchronize()
        run("/usr/bin/defaults", ["delete", domain], timeout: 5)      // через cfprefsd — чтобы файл настроек точно исчез
        try? FileManager.default.removeItem(at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/\(domain).plist"))
        if defaultsSuite != nil, let p = ProcessInfo.processInfo.environment["DSKIT_PROFILE"] {
            try? FileManager.default.removeItem(atPath: p)
        }
        let fm = FileManager.default
        for dir in [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(bundleID),
                    fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/HTTPStorages/\(bundleID)")] {
            try? fm.removeItem(at: dir)
        }
        let app = Bundle.main.bundleURL
        if app.pathExtension == "app" {
            if isTest { try? fm.removeItem(at: app) } else { try? fm.trashItem(at: app, resultingItemURL: nil) }
        }
        NSApp.terminate(nil)
    }

    /// Состояние для проверок (команда `state <файл>`)
    func state() -> [String: Any] {
        var s: [String: Any] = [
            "name": name, "version": version, "build": build, "bundleID": bundleID,
            "theme": theme.mode.rawValue, "effectiveDark": theme.isDark,
            "onboarded": onboarded, "windows": openWindowIDs,
            "settingsPane": settingsModel.pane, "onboardingStep": OnboardingModel.shared.step,
            "permissions": permissions.granted,
            "components": components.stateSummary(),
            "update": updater.stateSummary(),
            "supportDir": supportDir.path,
            "defaultsSuite": defaultsSuite ?? bundleID,
            "launchAtLogin": LaunchAtLogin.isOn,
        ]
        s["lang"] = lang.lang.code; s["langChoice"] = lang.choice; s["languages"] = Lang.available.map(\.code); s["probe"] = L("menu.settings"); s["probeApp"] = L("app.name")
        if let extra = config.stateDump?() { for (k, v) in extra { s[k] = v } }
        return s
    }
}

/// Корень каждого окна: фон темы, тема (светлая/тёмная) и шрифты
struct KitRoot<Content: View>: View {
    @EnvironmentObject var theme: ThemeCenter
    @EnvironmentObject var lang: LangCenter
    let content: Content
    init(@ViewBuilder _ c: () -> Content) { content = c() }
    var body: some View {
        content
            .id(lang.lang.code)          // язык сменился — пересобрать всё дерево, все L() перечитаются
            .environment(\.locale, lang.lang.locale)
            .foregroundStyle(DS.text)
            .background(DS.bg)
            .tint(DS.accentInk)
            .preferredColorScheme(theme.mode.scheme)
    }
}

/// Размер файла на выбранном языке программы (ByteCountFormatter берёт язык системы, а не программы)
func fmtBytes(_ n: Int64) -> String {
    let v = Double(max(0, n))
    let (x, unit): (Double, String) = v >= 1e9 ? (v / 1e9, "unit.gb") : v >= 1e6 ? (v / 1e6, "unit.mb") : (v / 1e3, "unit.kb")
    let f = NumberFormatter()
    f.locale = currentLanguage.locale
    f.numberStyle = .decimal
    f.maximumFractionDigits = x < 100 && unit != "unit.kb" ? 1 : 0
    return L(unit, f.string(from: NSNumber(value: x)) ?? "\(Int(x))")
}
