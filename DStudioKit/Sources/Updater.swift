// Обновления: раз в сутки (если включено) и по кнопке читаем latest.json по адресам программы — по очереди:
// основной (GitHub releases/latest/download/latest.json), затем запасной (сайт). Не ответил один — спрашиваем следующий,
// так программа узнаёт о новой версии, даже если сайт DStudio недоступен (или наоборот).
// Новее текущей — окно «Есть новая версия» с кнопкой «Скачать» (открывает .dmg в браузере) и «Пропустить эту версию».
//
// Формат latest.json (его же пишет bin/release.sh):
// { "name": "...", "version": "1.1", "build": "7", "released": "2026-12-06", "minimumSystemVersion": "14.0",
//   "notes": ["Что нового", "..."], "page": "https://dstudio.com.ua/...",
//   "dmg": {"url": "...", "sha256": "...", "size": 123}, "zip": {"url": "...", "sha256": "...", "size": 123} }
import AppKit
import SwiftUI

struct UpdateAsset: Codable, Equatable { var url: String; var sha256: String?; var size: Int64? }

struct UpdateInfo: Codable, Equatable {
    var name: String?
    var version: String
    var build: String?
    var released: String?
    var minimumSystemVersion: String?
    var notes: [String]?
    var page: String?
    var dmg: UpdateAsset?
    var zip: UpdateAsset?

    var downloadURL: URL? { (dmg?.url ?? zip?.url ?? page).flatMap(URL.init(string:)) }
    /// подходит ли этому Mac
    var fitsThisMac: Bool {
        guard let m = minimumSystemVersion else { return true }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return compareVersions("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", m) >= 0
    }
}

/// «1.10» > «1.9»; недостающие части — нули
func compareVersions(_ a: String, _ b: String) -> Int {
    let x = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    let y = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    for i in 0..<max(x.count, y.count) {
        let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
        if p != q { return p < q ? -1 : 1 }
    }
    return 0
}

@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable { case idle, checking, upToDate(Date), available(UpdateInfo), failed(String) }
    /// адреса latest.json по порядку (основной, запасные)
    let feeds: [String]
    var feed: String { feeds.first ?? "" }
    /// с какого адреса пришёл последний ответ
    @Published var usedFeed: String? = nil
    let current: String
    let defaults: UserDefaults
    @Published var status: Status = .idle
    var onAvailable: (UpdateInfo) -> Void = { _ in }

    @Published var autoCheck: Bool { didSet { defaults.set(autoCheck, forKey: "kit.update.auto") } }

    init(feeds: [String], current: String, defaults: UserDefaults) {
        self.feeds = feeds; self.current = current; self.defaults = defaults
        autoCheck = defaults.object(forKey: "kit.update.auto") as? Bool ?? true
        if let t = defaults.object(forKey: "kit.update.last") as? Double { status = .upToDate(Date(timeIntervalSince1970: t)) }
    }

    var lastCheck: Date? { (defaults.object(forKey: "kit.update.last") as? Double).map { Date(timeIntervalSince1970: $0) } }

    func autoCheckIfDue() {
        guard autoCheck else { return }
        if let l = lastCheck, Date().timeIntervalSince(l) < 86400 { return }
        check(manual: false)
    }

    func check(manual: Bool) {
        if status == .checking { return }
        let urls = feeds.compactMap(URL.init(string:))
        guard !urls.isEmpty else { status = .failed(L("upd.err.nofeed")); return }
        status = .checking
        Task { @MainActor in
            var firstError: String? = nil
            for url in urls {
                switch await fetch(url) {
                case .success(let info):
                    usedFeed = url.absoluteString
                    defaults.set(Date().timeIntervalSince1970, forKey: "kit.update.last")
                    handle(info, manual: manual)
                    return
                case .failure(let msg):
                    if firstError == nil { firstError = msg }
                }
            }
            usedFeed = nil
            status = .failed(firstError ?? L("upd.err.nofeed"))
        }
    }

    private enum FetchResult { case success(UpdateInfo), failure(String) }

    /// один адрес: ответ → UpdateInfo или понятная ошибка
    private func fetch(_ url: URL) async -> FetchResult {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("DStudioKit/\(current)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                return .failure(h.statusCode == 404 ? L("upd.err.404") : L("upd.err.http", "\(h.statusCode)"))
            }
            guard let info = try? JSONDecoder().decode(UpdateInfo.self, from: data) else { return .failure(L("upd.err.parse")) }
            return .success(info)
        } catch {
            return .failure(humanNetworkError(error as NSError))
        }
    }

    func handle(_ info: UpdateInfo, manual: Bool) {
        if compareVersions(info.version, current) > 0 && info.fitsThisMac {
            status = .available(info)
            let skipped = defaults.string(forKey: "kit.update.skip") == info.version
            if manual || !skipped { onAvailable(info) }
        } else {
            status = .upToDate(Date())
        }
    }

    func skip(_ v: String) { defaults.set(v, forKey: "kit.update.skip") }

    func stateSummary() -> [String: Any] {
        var d = baseSummary()
        d["feeds"] = feeds
        if let u = usedFeed { d["usedFeed"] = u }
        return d
    }

    private func baseSummary() -> [String: Any] {
        switch status {
        case .idle: return ["state": "idle", "feed": feed]
        case .checking: return ["state": "checking", "feed": feed]
        case .upToDate: return ["state": "upToDate", "feed": feed]
        case .available(let i): return ["state": "available", "version": i.version, "feed": feed]
        case .failed(let m): return ["state": "failed", "message": m, "feed": feed]
        }
    }
}

// MARK: раздел «Обновления»

struct UpdatesPane: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var up: Updater
    var body: some View {
        VStack(alignment: .leading, spacing: DS.s5) {
            PaneHeader(title: L("pane.updates"), subtitle: L("upd.subtitle"))
            HStack(alignment: .center, spacing: 14) {
                AppBadge(symbol: kit.config.symbol, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(kit.name) \(kit.version)").font(.system(size: 15, weight: .semibold))
                    statusLine
                }
                Spacer()
                PrimaryButton(title: up.status == .checking ? L("upd.checking") : L("upd.checknow"), symbol: "arrow.triangle.2.circlepath",
                              busy: up.status == .checking) { up.check(manual: true) }
            }
            .card(padding: 16)
            if case .available(let info) = up.status {
                HStack(spacing: 12) {
                    IconTile(symbol: "sparkles", size: 34, color: DS.accentInk)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("upd.has", "\(info.version)")).font(.system(size: 14, weight: .semibold))
                        Text(info.notes?.first ?? L("upd.defaultnote")).font(DS.small).foregroundStyle(DS.dim).lineLimit(2)
                    }
                    Spacer()
                    SecondaryButton(title: L("upd.more"), symbol: "doc.text") { kit.showUpdate(info) }
                }
                .card(padding: 14, selected: true)
            }
            if case .failed(let m) = up.status {
                Notice(text: m + L("upd.keepsworking"), symbol: "wifi.exclamationmark", color: DS.orange)
            }
            SettingsGroup(L("upd.how")) {
                SettingsRow("clock.arrow.circlepath", L("upd.auto"), detail: L("upd.auto.detail"), divider: false) {
                    KitToggle(isOn: $up.autoCheck)
                }
            }
        }
    }

    @ViewBuilder var statusLine: some View {
        switch up.status {
        case .idle: StatusPill(text: L("upd.st.idle"), symbol: "questionmark", kind: .neutral)
        case .checking: StatusPill(text: L("upd.checking"), symbol: "arrow.triangle.2.circlepath", kind: .info)
        case .upToDate(let d): StatusPill(text: L("upd.st.uptodate", "\(d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(currentLanguage.locale)))"), symbol: "checkmark", kind: .ok)
        case .available(let i): StatusPill(text: L("upd.st.available", "\(i.version)"), symbol: "arrow.down.circle.fill", kind: .info)
        case .failed: StatusPill(text: L("upd.st.failed"), symbol: "exclamationmark.triangle.fill", kind: .warn)
        }
    }
}

/// Окно «Есть новая версия»
struct UpdateWindow: View {
    let info: UpdateInfo
    @EnvironmentObject var kit: Kit
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                AppBadge(symbol: kit.config.symbol, size: 76, animated: true)
                Text(L("upd.new")).font(DS.title(22))
                HStack(spacing: 8) {
                    Text(kit.version).font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.dim)
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(DS.faint)
                    Text(info.version).font(.system(size: 13, weight: .bold)).foregroundStyle(DS.accentInk)
                    if let r = info.released { Text("· \(fmtReleaseDate(r))").font(DS.small).foregroundStyle(DS.faint) }
                }
            }
            .padding(.top, 34)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("upd.whatsnew")).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(DS.faint)
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array((info.notes ?? [L("upd.defaultnote")]).enumerated()), id: \.offset) { _, n in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(DS.accentInk).frame(width: 5, height: 5).padding(.top, 6)
                                Text(n).font(DS.body).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 136)
            }
            .card(padding: 14)
            .padding(.horizontal, 28).padding(.top, 20)
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                LinkText(title: L("upd.skip")) { kit.updater.skip(info.version); kit.close("update") }
                Spacer()
                SecondaryButton(title: L("upd.later")) { kit.close("update") }
                PrimaryButton(title: L("upd.download"), symbol: "arrow.down.circle.fill") {
                    if let u = info.downloadURL, !kit.isTest { NSWorkspace.shared.open(u) }
                    kit.close("update")
                }
            }
            .padding(.horizontal, 28).padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "2026-12-06" из latest.json → «6 декабря 2026» / «December 6, 2026» на языке программы
func fmtReleaseDate(_ s: String) -> String {
    let p = DateFormatter(); p.locale = Locale(identifier: "en_US_POSIX"); p.dateFormat = "yyyy-MM-dd"
    guard let d = p.date(from: s) else { return s }
    return d.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(currentLanguage.locale))
}
