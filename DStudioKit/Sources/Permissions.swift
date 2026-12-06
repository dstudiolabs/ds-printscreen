// Разрешения macOS: что нужно программе, зачем, дано ли на самом деле.
// Проверка — каждую секунду, пока открыто окно мастера или настроек (человек включает тумблер в Системных
// настройках — карточка сама становится зелёной). Запись экрана macOS иногда засчитывает только после
// перезапуска программы — тогда карточка предлагает «Перезапустить».
import AppKit
import AVFoundation
import ApplicationServices
import SwiftUI

struct Permission: Identifiable {
    let id: String
    let title: String
    /// зачем — словами человека
    let why: String
    let symbol: String
    var required = true
    /// пункт Системных настроек, если запрос сам не показывает окно
    var settingsURL: String? = nil
    /// изменение засчитывается только после перезапуска программы
    var needsRelaunch = false
    let check: () -> Bool
    let request: () -> Void

    static func microphone(why: String) -> Permission {
        Permission(id: "microphone", title: "perm.mic", why: why, symbol: "mic.fill",
                   settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
                   check: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized },
                   request: {
                       if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                           AVCaptureDevice.requestAccess(for: .audio) { _ in }
                       } else {
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                       }
                   })
    }

    static func accessibility(why: String) -> Permission {
        Permission(id: "accessibility", title: "perm.ax", why: why, symbol: "accessibility",
                   settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
                   check: { AXIsProcessTrusted() },
                   request: {
                       let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                       if !AXIsProcessTrustedWithOptions(opts) {
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                       }
                   })
    }

    static func screenRecording(why: String) -> Permission {
        Permission(id: "screen", title: "perm.screen", why: why, symbol: "rectangle.dashed.badge.record",
                   settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                   needsRelaunch: true,
                   check: { CGPreflightScreenCaptureAccess() },
                   request: {
                       if !CGRequestScreenCaptureAccess() {
                           NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                       }
                   })
    }
}

@MainActor
final class PermissionCenter: ObservableObject {
    let list: [Permission]
    @Published private(set) var granted: [String: Bool] = [:]
    /// нажимали «Разрешить» — чтобы подсказать про перезапуск
    @Published private(set) var asked: Set<String> = []
    /// для снимков: подменить состояние (хук `perm <id> granted|denied|clear`)
    private var fake: [String: Bool] = [:]
    private var timer: Timer?

    init(_ list: [Permission]) {
        self.list = list
        refresh()
    }

    func refresh() {
        var g: [String: Bool] = [:]
        for p in list { g[p.id] = fake[p.id] ?? p.check() }
        if g != granted { granted = g }
    }

    func isGranted(_ id: String) -> Bool { granted[id] ?? false }
    var allRequiredGranted: Bool { list.filter(\.required).allSatisfy { isGranted($0.id) } }
    var missingRequired: [Permission] { list.filter { $0.required && !isGranted($0.id) } }

    func request(_ p: Permission) {
        asked.insert(p.id)
        if Kit.shared?.isTest == true { return }      // при проверке системных окон не показываем
        p.request()
        refresh()
    }

    func openSettings(_ p: Permission) {
        guard Kit.shared?.isTest != true, let u = p.settingsURL.flatMap(URL.init(string:)) else { return }
        NSWorkspace.shared.open(u)
    }

    func setFake(_ id: String, _ v: Bool?) { fake[id] = v; if v == nil { asked.remove(id) } else if v == false { asked.insert(id) }; refresh() }

    /// пока есть окна — проверяем раз в секунду, без окон — не тратим
    func windowsChanged(anyOpen: Bool) {
        if anyOpen && !list.isEmpty {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        } else {
            timer?.invalidate(); timer = nil
        }
    }
}

/// Перезапустить программу (после выдачи «Записи экрана»)
@MainActor
func relaunchApp() {
    let path = Bundle.main.bundlePath
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", path]
    try? p.run()
    NSApp.terminate(nil)
}

/// Карточка одного разрешения: значок, название, зачем, статус и одна кнопка
struct PermissionCard: View {
    let p: Permission
    @EnvironmentObject var kit: Kit
    @ObservedObject var center: PermissionCenter
    var body: some View {
        let ok = center.isGranted(p.id)
        let asked = center.asked.contains(p.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: p.symbol, size: 36, color: ok ? DS.green : DS.accentInk)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L(p.title)).font(.system(size: 14, weight: .semibold))
                        if !p.required { Text(L("perm.optional")).font(DS.caption).foregroundStyle(DS.faint) }
                    }
                    Text(L(p.why)).font(DS.small).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if ok {
                    StatusPill(text: L("perm.granted"), symbol: "checkmark", kind: .ok)
                } else {
                    VStack(alignment: .trailing, spacing: 8) {
                        StatusPill(text: asked ? L("perm.waiting") : L("perm.denied"), symbol: asked ? "hourglass" : "xmark", kind: asked ? .warn : .bad)
                        if !asked { PrimaryButton(title: L("perm.allow"), symbol: "lock.open.fill") { center.request(p) } }
                    }
                }
            }
            if !ok && asked {
                HStack(spacing: 8) {
                    Spacer()
                    if asked && p.needsRelaunch {
                        SecondaryButton(title: L("perm.relaunch"), symbol: "arrow.clockwise") { relaunchApp() }
                    }
                    SecondaryButton(title: L("perm.opensettings"), symbol: "gearshape") { center.openSettings(p) }
                }
                if true {
                    Text(L("perm.hint", "\(kit.name)"))
                        .font(DS.small).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .card(padding: 14, selected: false)
        .animation(.easeOut(duration: 0.2), value: ok)
    }
}
