// «Компоненты»: дополнительные части программы, которые человек ставит и удаляет сам (модель Whisper и т. п.).
// Скачивание с прогрессом → проверка размера и SHA-256 → перенос в ~/Library/Application Support/<программа>/Components/<id>/.
// Отмена в любой момент, понятные ошибки (нет интернета, сервер не отвечает, не хватает места, файл повреждён).
// Программа получает файл так: Kit.shared.components.file(for: "whisper-base") — nil, если не установлен.
import AppKit
import CryptoKit
import SwiftUI

struct ComponentSpec: Identifiable {
    let id: String
    let title: String
    /// что даёт — одной фразой
    let detail: String
    var symbol = "shippingbox.fill"
    let url: URL
    /// SHA-256 в hex (строчными)
    let sha256: String
    /// размер в байтах (для проверки места и прогресса)
    let size: Int64
    /// имя файла после установки
    let fileName: String
    /// без него главная функция не работает (значок «нужно для …»)
    var recommended = false
}

enum ComponentState: Equatable {
    case absent
    case downloading(progress: Double, received: Int64)
    case verifying
    case installed
    case failed(String)

    var key: String {
        switch self {
        case .absent: return "absent"; case .downloading: return "downloading"; case .verifying: return "verifying"
        case .installed: return "installed"; case .failed: return "failed"
        }
    }
}

@MainActor
final class ComponentManager: NSObject, ObservableObject {
    let specs: [ComponentSpec]
    let root: URL
    @Published private(set) var states: [String: ComponentState] = [:]
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    init(specs: [ComponentSpec], root: URL) {
        self.specs = specs
        self.root = root
        super.init()
        for s in specs { states[s.id] = isInstalledOnDisk(s) ? .installed : .absent }
    }

    func spec(_ id: String) -> ComponentSpec? { specs.first { $0.id == id } }
    func state(_ id: String) -> ComponentState { states[id] ?? .absent }
    private func dir(_ s: ComponentSpec) -> URL { root.appendingPathComponent(s.id) }
    private func fileURL(_ s: ComponentSpec) -> URL { dir(s).appendingPathComponent(s.fileName) }
    private func marker(_ s: ComponentSpec) -> URL { dir(s).appendingPathComponent(".verified") }

    /// Путь к установленному файлу компонента или nil
    func file(for id: String) -> URL? {
        guard let s = spec(id), state(id) == .installed else { return nil }
        return fileURL(s)
    }

    private func isInstalledOnDisk(_ s: ComponentSpec) -> Bool {
        guard FileManager.default.fileExists(atPath: fileURL(s).path),
              let m = try? String(contentsOf: marker(s), encoding: .utf8) else { return false }
        return m.trimmingCharacters(in: .whitespacesAndNewlines) == s.sha256.lowercased()
    }

    var installedBytes: Int64 {
        specs.filter { state($0.id) == .installed }.reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: fileURL($1).path))?[.size] as? Int64) ?? $1.size) }
    }

    // MARK: действия

    func install(_ id: String) {
        guard let s = spec(id) else { return }
        if case .downloading = state(id) { return }
        if state(id) == .verifying { return }
        // место на диске
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let free = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage,
           free < Int64(Double(s.size) * 1.1) + 50_000_000 {
            states[id] = .failed(L("comp.err.disk", "\(fmtBytes(s.size))", "\(fmtBytes(free))"))
            return
        }
        states[id] = .downloading(progress: 0, received: 0)
        let t = session.downloadTask(with: s.url)
        t.taskDescription = id
        tasks[id] = t
        t.resume()
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
        tasks[id] = nil
        states[id] = .absent
    }

    func remove(_ id: String) {
        guard let s = spec(id) else { return }
        cancel(id)
        try? FileManager.default.removeItem(at: dir(s))
        states[id] = .absent
    }

    func stateSummary() -> [String: Any] {
        var out: [String: Any] = [:]
        for s in specs {
            switch state(s.id) {
            case .downloading(let p, let r): out[s.id] = ["state": "downloading", "progress": p, "received": r]
            case .failed(let m): out[s.id] = ["state": "failed", "message": m]
            default: out[s.id] = ["state": state(s.id).key]
            }
        }
        return out
    }

    // MARK: после скачивания

    fileprivate func downloaded(_ id: String, staged: URL?, error: String?) {
        tasks[id] = nil
        guard let s = spec(id), case .downloading = state(id) else {   // успели отменить
            if let t = staged { try? FileManager.default.removeItem(at: t) }
            return
        }
        if let e = error { states[id] = .failed(e); return }
        guard let tmp = staged else { states[id] = .failed(L("comp.err.nofile")); return }
        states[id] = .verifying
        let expected = s.sha256.lowercased(), size = s.size, dest = fileURL(s), dirURL = dir(s), mark = marker(s)
        DispatchQueue.global(qos: .userInitiated).async {
            let result: String? = {
                let real = ((try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.size] as? Int64) ?? -1
                if size > 0 && real != size {
                    return L("comp.err.partial", "\(fmtBytes(max(0, real)))", "\(fmtBytes(size))")
                }
                guard let got = sha256(of: tmp) else { return L("comp.err.read") }
                if got != expected { return L("comp.err.checksum") }
                do {
                    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    try expected.write(to: mark, atomically: true, encoding: .utf8)
                    return nil
                } catch {
                    return L("comp.err.save", "\(error.localizedDescription)")
                }
            }()
            try? FileManager.default.removeItem(at: tmp)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.state(id) == .verifying else { return }   // успели отменить
                    self.states[id] = result.map { .failed($0) } ?? .installed
                }
            }
        }
    }

    fileprivate func progress(_ id: String, _ got: Int64, _ total: Int64) {
        guard case .downloading = state(id), let s = spec(id) else { return }
        let all = total > 0 ? total : s.size
        states[id] = .downloading(progress: all > 0 ? Double(got) / Double(all) : 0, received: got)
    }
}

extension ComponentManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten got: Int64, totalBytesExpectedToWrite total: Int64) {
        guard let id = t.taskDescription else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.progress(id, got, total) } }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = t.taskDescription else { return }
        var err: String? = nil
        var staged: URL? = nil
        if let h = t.response as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            err = h.statusCode == 404 ? L("comp.err.404")
                : L("comp.err.http", "\(h.statusCode)")
        } else {
            // временный файл URLSession удаляется сразу после возврата — переносим к себе
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dskit-\(id)-\(UUID().uuidString)")
            do { try FileManager.default.moveItem(at: location, to: tmp); staged = tmp } catch { err = L("comp.err.savedl", "\(error.localizedDescription)") }
        }
        let e = err, st = staged
        DispatchQueue.main.async { MainActor.assumeIsolated { self.downloaded(id, staged: st, error: e) } }
    }

    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = t.taskDescription, let error else { return }
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { return }
        let msg = humanNetworkError(ns)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.downloaded(id, staged: nil, error: msg) } }
    }
}

/// Сетевые ошибки — словами человека
func humanNetworkError(_ e: NSError) -> String {
    switch e.code {
    case NSURLErrorNotConnectedToInternet: return L("net.offline")
    case NSURLErrorTimedOut: return L("net.timeout")
    case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
        return L("net.cantconnect")
    case NSURLErrorNetworkConnectionLost: return L("net.lost")
    case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate:
        return L("net.tls")
    case NSURLErrorFileDoesNotExist: return L("net.nofile")
    default: return L("net.other", "\(e.localizedDescription)")
    }
}

/// SHA-256 файла потоком (большие модели не грузим в память целиком)
func sha256(of url: URL) -> String? {
    guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? h.close() }
    var hasher = SHA256()
    while true {
        let chunk = (try? h.read(upToCount: 4 << 20)) ?? nil
        guard let c = chunk, !c.isEmpty else { break }
        hasher.update(data: c)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

// MARK: раздел «Компоненты»

struct ComponentsPane: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var mgr: ComponentManager
    var body: some View {
        VStack(alignment: .leading, spacing: DS.s5) {
            PaneHeader(title: L("comp.title"), subtitle: L("comp.subtitle"))
            if mgr.specs.isEmpty {
                EmptyState(symbol: "shippingbox", title: L("comp.empty.title"), text: L("comp.empty.text"))
            } else {
                ForEach(mgr.specs) { s in ComponentCard(spec: s, mgr: mgr) }
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(DS.faint)
                    Text(L("comp.stored", "\(fmtBytes(mgr.installedBytes))")).font(DS.small).foregroundStyle(DS.faint)
                    LinkText(title: L("comp.reveal")) {
                        try? FileManager.default.createDirectory(at: mgr.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([mgr.root])
                    }
                }
            }
        }
    }
}

struct ComponentCard: View {
    let spec: ComponentSpec
    @ObservedObject var mgr: ComponentManager
    @State private var confirmRemove = false
    var body: some View {
        let st = mgr.state(spec.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: spec.symbol, size: 40, color: st == .installed ? DS.green : DS.accentInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L(spec.title)).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Text(L(spec.detail)).font(DS.small).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(L("comp.size", "\(fmtBytes(spec.size))")).font(DS.caption).foregroundStyle(DS.faint)
                        if spec.recommended && st != .installed { StatusPill(text: L("comp.recommended"), symbol: "star.fill", kind: .info) }
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                statusPill(st)
            }
            switch st {
            case .downloading(let p, let got):
                VStack(alignment: .leading, spacing: 6) {
                    KitProgress(value: p)
                    HStack {
                        Text(L("comp.progress", "\(fmtBytes(got))", "\(fmtBytes(spec.size))", "\(Int(p * 100))")).font(DS.small).foregroundStyle(DS.dim).monospacedDigit()
                        Spacer()
                        SecondaryButton(title: L("comp.cancel"), symbol: "xmark") { mgr.cancel(spec.id) }
                    }
                }
            case .verifying:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("comp.verifying")).font(DS.small).foregroundStyle(DS.dim)
                }
            case .failed(let msg):
                Notice(text: msg, symbol: "exclamationmark.triangle.fill", color: DS.red)
                HStack { Spacer(); PrimaryButton(title: L("comp.retry"), symbol: "arrow.clockwise") { mgr.install(spec.id) } }
            case .installed:
                HStack {
                    Spacer()
                    if confirmRemove {
                        Text(L("comp.remove.ask", "\(fmtBytes(spec.size))")).font(DS.small).foregroundStyle(DS.dim)
                        SecondaryButton(title: L("common.cancel")) { confirmRemove = false }
                        SecondaryButton(title: L("common.remove"), symbol: "trash", destructive: true) { confirmRemove = false; mgr.remove(spec.id) }
                    } else {
                        SecondaryButton(title: L("common.remove"), symbol: "trash", destructive: true) { confirmRemove = true }
                    }
                }
            case .absent:
                HStack { Spacer(); PrimaryButton(title: L("comp.install"), symbol: "arrow.down.circle.fill") { mgr.install(spec.id) } }
            }
        }
        .card(padding: 16)
        .animation(.easeOut(duration: 0.2), value: st.key)
    }

    @ViewBuilder func statusPill(_ st: ComponentState) -> some View {
        switch st {
        case .installed: StatusPill(text: L("comp.st.installed"), symbol: "checkmark", kind: .ok)
        case .downloading: StatusPill(text: L("comp.st.downloading"), symbol: "arrow.down", kind: .info)
        case .verifying: StatusPill(text: L("comp.st.verifying"), symbol: "checkmark.shield", kind: .info)
        case .failed: StatusPill(text: L("comp.st.failed"), symbol: "exclamationmark.triangle.fill", kind: .bad)
        case .absent: StatusPill(text: L("comp.st.absent"), symbol: "circle.dashed", kind: .neutral)
        }
    }
}

/// Пустое состояние: значок, одна фраза, (кнопка)
struct EmptyState: View {
    var symbol: String, title: String, text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(DS.faint)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(text).font(DS.small).foregroundStyle(DS.dim)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
        .card(padding: 0)
    }
}
