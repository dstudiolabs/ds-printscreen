// Языки программ DStudio. Список языков НЕ зашит в код: язык = файл словаря.
//   DStudioKit/i18n/<код>.json — строки основы, <программа>/i18n/<код>.json — строки программы
//   (+ ключи "plist.*" → InfoPlist.strings: название и описания разрешений). "_name" — название языка на нём самом.
// bin/build.sh (tools/strings.py) сливает их в <код>.lproj/Localizable.strings и InfoPlist.strings, проверяет, что
// у каждого ключа есть перевод с теми же %@, и что каждый L("ключ") из кода есть в словаре. Добавить язык = положить
// <код>.json в DStudioKit/i18n и в i18n программы; код не трогать.
//
// По умолчанию — язык системы (первый из списка предпочтений macOS, который есть в программе), иначе English.
// Переключатель — «Основное → Язык», смена без перезапуска: окна пересобираются (KitRoot следит за LangCenter).
// DSKIT_LANG=<код> — принудительно (снимки на каждом языке, фон .dmg).
import Foundation
import SwiftUI

struct Lang: Identifiable, Hashable {
    let code: String
    var id: String { code }
    /// название языка на нём самом (из словаря, иначе от macOS)
    var native: String {
        if let n = langTable(code)["_name"] { return n }
        let l = Locale(identifier: code)
        return (l.localizedString(forIdentifier: code) ?? code).capitalized(with: l)
    }
    var locale: Locale { Locale(identifier: code) }

    /// языки, которые есть в программе (папки <код>.lproj с Localizable.strings)
    static var available: [Lang] {
        let codes = Bundle.main.localizations.filter { $0 != "Base" && Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: $0) != nil }
        let list = codes.isEmpty ? ["en"] : Array(Set(codes))
        return list.sorted { a, b in a == "en" ? true : (b == "en" ? false : a < b) }.map(Lang.init(code:))
    }

    /// язык системы из имеющихся, иначе English
    static var system: Lang {
        let have = Set(available.map(\.code))
        for p in Locale.preferredLanguages {
            // "pt-BR" → "pt-BR", "pt"; "zh-Hans-UA" → "zh-Hans-UA", "zh-Hans", "zh"
            let parts = p.split(separator: "-").map(String.init)
            for n in stride(from: parts.count, through: 1, by: -1) {
                let c = parts.prefix(n).joined(separator: "-")
                if have.contains(c) { return Lang(code: c) }
            }
        }
        return Lang(code: "en")
    }

    static func from(choice: String) -> Lang {
        if choice != "system", available.contains(where: { $0.code == choice }) { return Lang(code: choice) }
        return system
    }
}

nonisolated(unsafe) private var tables: [String: [String: String]] = [:]
nonisolated(unsafe) private var current: Lang?
private let tableLock = NSLock()

private func langTable(_ code: String) -> [String: String] {
    tableLock.lock(); defer { tableLock.unlock() }
    if let t = tables[code] { return t }
    var t: [String: String] = [:]
    if let p = Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: code) {
        t = (NSDictionary(contentsOfFile: p) as? [String: String]) ?? [:]
    }
    tables[code] = t
    return t
}

/// Текущий язык интерфейса
var currentLanguage: Lang {
    if let c = current { return c }
    let l = Lang.from(choice: LangCenter.storedChoice)
    current = l
    return l
}

/// Строка интерфейса по ключу на текущем языке (нет перевода — English, нет и его — сам ключ).
/// Аргументы — как у String(format:): %@ (строки и числа через "\(x)"), %1$@ …
func L(_ key: String, _ args: CVarArg...) -> String {
    let lang = currentLanguage
    let s = langTable(lang.code)[key] ?? langTable("en")[key] ?? key
    return args.isEmpty ? s : String(format: s, locale: lang.locale, arguments: args)
}

@MainActor
final class LangCenter: ObservableObject {
    /// "system" или код языка
    @Published var choice: String {
        didSet {
            Kit.shared?.defaults.set(choice, forKey: "kit.lang")
            apply()
        }
    }
    @Published private(set) var lang: Lang

    init(defaults: UserDefaults) {
        let c = ProcessInfo.processInfo.environment["DSKIT_LANG"] ?? defaults.string(forKey: "kit.lang") ?? "system"
        choice = c
        lang = Lang.from(choice: c)
        current = lang
    }

    func apply() {
        lang = Lang.from(choice: choice)
        current = lang
        NotificationCenter.default.post(name: .kitLanguageChanged, object: nil)
    }

    /// выбор до старта Kit (для самых первых вызовов L, например текст --render-dmg)
    nonisolated static var storedChoice: String {
        let env = ProcessInfo.processInfo.environment
        if let l = env["DSKIT_LANG"], !l.isEmpty { return l }
        var d = UserDefaults.standard
        if let p = env["DSKIT_PROFILE"], !p.isEmpty, let bid = Bundle.main.bundleIdentifier,
           let s = UserDefaults(suiteName: bid + ".profile." + URL(fileURLWithPath: p).lastPathComponent.replacingOccurrences(of: ".", with: "-")) { d = s }
        return d.string(forKey: "kit.lang") ?? "system"
    }
}

extension Notification.Name {
    /// язык интерфейса сменился (обновить то, что нарисовано не SwiftUI: меню, подсказки, заголовки окон)
    static let kitLanguageChanged = Notification.Name("kitLanguageChanged")
}
