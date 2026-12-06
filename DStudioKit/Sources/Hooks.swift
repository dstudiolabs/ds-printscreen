// Тестовые хуки: управление программой без мыши и клавиатуры — для снимков каждого экрана и проверок.
//
//   bin/hook <программа> "<команда>"   (= DistributedNotification «<bundle id>.kit», объект — строка команды)
//
// Команды основы:
//   show settings <general|permissions|components|updates|about|…>   show onboarding <шаг>   show panel
//   show update            — окно «Есть новая версия» с образцом (без сети)
//   close <id>|all         theme <system|light|dark>
//   perm <id> <granted|denied|clear>                       — подменить статус разрешения (для снимка)
//   component <install|cancel|remove> <id>                  update check
//   onboarded <0|1>        state <файл.json>               — записать состояние программы
//   uninstall              — удалить программу и её данные без вопроса   quit
// Программа добавляет свои: Kit.shared.hooks.on("shoot") { args in … }
import AppKit

@MainActor
final class Hooks {
    private var custom: [String: ([String]) -> Void] = [:]
    var notificationName = ""

    func on(_ cmd: String, _ f: @escaping ([String]) -> Void) { custom[cmd] = f }

    func install(_ kit: Kit) {
        notificationName = kit.bundleID + ".kit"
        DistributedNotificationCenter.default().addObserver(forName: .init(notificationName), object: nil, queue: .main) { n in
            let s = (n.object as? String) ?? ""
            MainActor.assumeIsolated { Kit.shared.hooks.handle(s) }
        }
    }

    func handle(_ line: String) {
        let parts = line.split(separator: " ").map(String.init)
        guard let cmd = parts.first else { return }
        let args = Array(parts.dropFirst())
        let kit = Kit.shared!
        switch cmd {
        case "show":
            switch args.first {
            case "settings": kit.showSettings(args.count > 1 ? args[1] : "general")
            case "onboarding": kit.showOnboarding(step: args.count > 1 ? Int(args[1]) ?? 0 : 0)
            case "update": kit.showUpdate(Self.sampleUpdate(kit))
            case "panel": (NSApp.delegate as? KitMenuBarOwner)?.menuBar?.show()
            default: break
            }
        case "close":
            if args.first == "all" || args.isEmpty { kit.closeAll(); (NSApp.delegate as? KitMenuBarOwner)?.menuBar?.hide() }
            else if args.first == "panel" { (NSApp.delegate as? KitMenuBarOwner)?.menuBar?.hide() }
            else { kit.close(args[0]) }
        case "theme": if let m = ThemeMode(rawValue: args.first ?? "") { kit.theme.mode = m }
        case "lang": kit.lang.choice = args.first ?? "system"
        case "perm":
            guard args.count >= 2 else { return }
            kit.permissions.setFake(args[0], args[1] == "granted" ? true : args[1] == "denied" ? false : nil)
        case "component":
            guard args.count >= 2 else { return }
            switch args[0] {
            case "install": kit.components.install(args[1])
            case "cancel": kit.components.cancel(args[1])
            case "remove": kit.components.remove(args[1])
            default: break
            }
        case "update": if args.first == "check" { kit.updater.check(manual: true) }
        case "onboarded": kit.onboarded = args.first == "1"
        case "state":
            guard let path = args.first else { return }
            let s = kit.state()
            if let d = try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: URL(fileURLWithPath: path))
            }
        case "uninstall": kit.uninstall(confirm: false)
        case "quit": NSApp.terminate(nil)
        default:
            custom[cmd]?(args)
        }
    }

    static func sampleUpdate(_ kit: Kit) -> UpdateInfo {
        UpdateInfo(name: kit.name, version: bumped(kit.version), build: nil, released: "2026-12-06", minimumSystemVersion: "14.0",
                   notes: [L("demo.update.n1"), L("demo.update.n2"),
                           L("demo.update.n3")],
                   page: "https://dstudio.com.ua", dmg: nil, zip: nil)
    }
    static func bumped(_ v: String) -> String {
        var p = v.split(separator: ".").map { Int($0) ?? 0 }
        while p.count < 2 { p.append(0) }
        p[1] += 1
        return p.map(String.init).joined(separator: ".")
    }
}

// MARK: служебные режимы запуска (без окон): вызываются из bin/build.sh

/// `--render-icon <файл.png>` и `--render-dmg <файл.png>` — нарисовать значок/фон .dmg и выйти.
/// Возвращает true, если программа запущена в служебном режиме (тогда main сам завершится).
@MainActor
func kitHandleCLI(symbol: String, name: String, tagline: String) -> Bool {
    let a = CommandLine.arguments
    func out(_ flag: String) -> String? { a.firstIndex(of: flag).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
    if let p = out("--render-icon") {
        let rep = LogoArt.appIcon(symbol: symbol)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: p))
        return true
    }
    if let p = out("--render-dmg") {
        let rep = LogoArt.dmgBackground(appName: L("app.name") == "app.name" ? name : L("app.name"), tagline: L(tagline))
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: p))
        return true
    }
    return false
}

// MARK: команды и уведомления

/// Запустить команду и дождаться. timeout — секунды (0 — без ограничения).
@discardableResult
func run(_ path: String, _ args: [String], stderr: Bool = true, timeout: Double = 0) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
    let out = Pipe()
    p.standardOutput = out
    p.standardError = stderr ? out : FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    // не waitUntilExit(): на главном потоке он крутит run loop и иногда «не замечает» завершения (Помощник, 15.11.2026)
    let exited = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in exited.signal() }
    do { try p.run() } catch { return (-1, "") }
    if timeout > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    exited.wait()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

/// Короткое уведомление (через osascript: не требует отдельного разрешения у программы без подписи Developer ID)
func notify(_ title: String, _ text: String) {
    if ProcessInfo.processInfo.environment["DSKIT_TEST"] == "1" { return }
    let t = text.replacingOccurrences(of: "\"", with: "'"), h = title.replacingOccurrences(of: "\"", with: "'")
    DispatchQueue.global().async { run("/usr/bin/osascript", ["-e", "display notification \"\(t)\" with title \"\(h)\""]) }
}
