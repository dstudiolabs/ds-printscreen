// Глобальные сочетания клавиш: Carbon RegisterEventHotKey — не требует «Универсального доступа».
// Сочетание хранится в настройках программы; поле записи (HotKeyRecorder) проверяет, что сочетание
// с ⌘/⌃/⌥ (или F-клавиша) и не занято другой программой, иначе оставляет прежнее и говорит почему.
import AppKit
import Carbon
import SwiftUI

struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// модификаторы Carbon (cmdKey, shiftKey, optionKey, controlKey)
    var mods: UInt32

    var display: String {
        var s = ""
        if mods & UInt32(controlKey) != 0 { s += "⌃" }
        if mods & UInt32(optionKey) != 0 { s += "⌥" }
        if mods & UInt32(shiftKey) != 0 { s += "⇧" }
        if mods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyCombo.keyName(keyCode)
    }

    var hasStrongModifier: Bool { mods & UInt32(cmdKey | controlKey | optionKey) != 0 }
    var isFunctionKey: Bool { KeyCombo.fKeys.keys.contains(keyCode) }

    static func from(event e: NSEvent) -> KeyCombo {
        var m: UInt32 = 0
        let f = e.modifierFlags
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return KeyCombo(keyCode: UInt32(e.keyCode), mods: m)
    }

    static let fKeys: [UInt32: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
                                          109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
                                          79: "F18", 80: "F19", 90: "F20"]
    static var names: [UInt32: String] { [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K", 37: "L", 46: "M", 45: "N", 31: "O", 35: "P",
        12: "Q", 15: "R", 1: "S", 17: "T", 32: "U", 9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        49: L("key.space"), 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
        27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 42: "\\", 50: "`",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ] }
    static func keyName(_ c: UInt32) -> String { fKeys[c] ?? names[c] ?? L("key.code", "\(c)") }
}

/// Все глобальные сочетания программы
@MainActor
final class HotKeys {
    static let shared = HotKeys()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var installed = false

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.shared.fire(id) } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    /// true — сочетание наше; false — занято другой программой (или системой)
    @discardableResult
    func register(_ id: UInt32, _ combo: KeyCombo, handler: @escaping () -> Void) -> Bool {
        installHandler()
        unregister(id)
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(combo.keyCode, combo.mods, EventHotKeyID(signature: OSType(0x4453_4B54), id: id), GetApplicationEventTarget(), 0, &ref)
        guard st == noErr, let r = ref else { return false }
        refs[id] = r
        handlers[id] = handler
        return true
    }

    func unregister(_ id: UInt32) {
        if let r = refs[id] { UnregisterEventHotKey(r) }
        refs[id] = nil
        handlers[id] = nil
    }

    func isRegistered(_ id: UInt32) -> Bool { refs[id] != nil }
}

/// Сочетание, сохраняемое в настройках, с действием. Программа создаёт один объект на одно действие.
@MainActor
final class HotKeySetting: ObservableObject {
    let id: UInt32
    let key: String
    let defaultCombo: KeyCombo
    let action: () -> Void
    @Published private(set) var combo: KeyCombo
    /// зарегистрировано ли сейчас (false — занято другой программой)
    @Published private(set) var active = false
    /// пробовали включить (без попытки «Занято» не показываем)
    @Published private(set) var attempted = false

    init(id: UInt32, key: String, default def: KeyCombo, action: @escaping () -> Void) {
        self.id = id; self.key = key; defaultCombo = def; self.action = action
        if let d = Kit.shared.defaults.data(forKey: key), let c = try? JSONDecoder().decode(KeyCombo.self, from: d) { combo = c } else { combo = def }
    }

    /// Включить сохранённое сочетание
    @discardableResult
    func activate() -> Bool {
        attempted = true
        active = HotKeys.shared.register(id, combo, handler: action)
        return active
    }

    func suspend() { HotKeys.shared.unregister(id); active = false }

    /// Попробовать новое сочетание: nil — получилось, иначе причина (прежнее остаётся)
    func trySet(_ c: KeyCombo) -> String? {
        if !c.hasStrongModifier && !c.isFunctionKey { return L("hk.err.modifier") }
        if c.keyCode == 53 { return L("hk.err.esc") }
        let old = combo
        attempted = true
        if HotKeys.shared.register(id, c, handler: action) {
            combo = c; active = true
            if let d = try? JSONEncoder().encode(c) { Kit.shared.defaults.set(d, forKey: key) }
            return nil
        }
        active = HotKeys.shared.register(id, old, handler: action)
        return L("hk.err.taken", "\(c.display)")
    }

    func reset() -> String? { trySet(defaultCombo) }
}

/// Поле «Сочетание клавиш»: колпачки + «Изменить» → «Нажмите сочетание…»
struct HotKeyRecorder: View {
    @ObservedObject var setting: HotKeySetting
    @State private var recording = false
    @State private var error: String?
    @State private var monitor: Any?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                if recording {
                    Text(L("hk.recording")).font(.system(size: 12, weight: .semibold)).foregroundStyle(DS.accentInk)
                        .padding(.horizontal, 10).frame(minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(DS.accentSoft))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DS.accentInk, lineWidth: 1.5))
                } else {
                    KeyCaps(text: setting.combo.display)
                    if setting.attempted && !setting.active { StatusPill(text: L("hk.taken"), symbol: "exclamationmark.triangle.fill", kind: .warn) }
                }
                SecondaryButton(title: recording ? L("common.cancel") : L("hk.change"), symbol: recording ? "xmark" : "keyboard") {
                    recording ? stop() : start()
                }
                if !recording && setting.combo != setting.defaultCombo {
                    LinkText(title: L("hk.reset")) { error = setting.reset() }
                }
            }
            if let e = error { Text(e).font(DS.small).foregroundStyle(DS.red).multilineTextAlignment(.trailing).frame(maxWidth: 320, alignment: .trailing) }
        }
        .onDisappear { stop() }
    }

    func start() {
        error = nil
        recording = true
        setting.suspend()   // чтобы старое сочетание не сработало во время записи
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            error = setting.trySet(KeyCombo.from(event: e))
            if error == nil { stop(restore: false) }
            return nil
        }
    }

    func stop(restore: Bool = true) {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        if recording && restore && !setting.active { setting.activate() }
        recording = false
    }
}
