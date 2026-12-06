// Тема DStudio: лайм на графите. Токены цветов/радиусов/отступов и общие элементы интерфейса.
// Светлая и тёмная — по системе или выбором в «Основное → Оформление». Все цвета динамические:
// один и тот же токен сам меняется со сменой темы.
import AppKit
import SwiftUI
import ServiceManagement

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { [L("theme.system"), L("theme.light"), L("theme.dark")][index] }
    var symbol: String { ["circle.lefthalf.filled", "sun.max", "moon"][index] }
    private var index: Int { Self.allCases.firstIndex(of: self)! }
    var scheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
    var appearance: NSAppearance? { self == .light ? NSAppearance(named: .aqua) : self == .dark ? NSAppearance(named: .darkAqua) : nil }
}

@MainActor
final class ThemeCenter: ObservableObject {
    let defaults: UserDefaults
    @Published var mode: ThemeMode { didSet { defaults.set(mode.rawValue, forKey: "kit.theme"); apply() } }
    init(defaults: UserDefaults) {
        self.defaults = defaults
        mode = ThemeMode(rawValue: defaults.string(forKey: "kit.theme") ?? "") ?? .system
    }
    func apply() { NSApp.appearance = mode.appearance }
    var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

// MARK: токены

private func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}
private func dyn(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { a in a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
}

/// Цвета для AppKit (панели, значки, рисование)
enum DSN {
    static let lime = rgb(0xC6F43F)
    static let graphite = rgb(0x0E0F12)
    static let bg = dyn(rgb(0xF3F4EF), rgb(0x0E0F12))
    static let panel = dyn(rgb(0xFFFFFF), rgb(0x16181E))
    static let sidebar = dyn(rgb(0xE9EBE3), rgb(0x121318))
    static let card = dyn(rgb(0xFFFFFF), rgb(0x1C1F26))
    static let cardHover = dyn(rgb(0xF7F8F3), rgb(0x232731))
    static let line = dyn(rgb(0x14161A, 0.10), rgb(0xFFFFFF, 0.08))
    static let text = dyn(rgb(0x14161A), rgb(0xFFFFFF, 0.94))
    static let dim = dyn(rgb(0x14161A, 0.66), rgb(0xFFFFFF, 0.64))
    static let faint = dyn(rgb(0x14161A, 0.46), rgb(0xFFFFFF, 0.42))
    /// заливка главной кнопки и отметок — лайм в обеих темах
    static let accent = rgb(0xC6F43F)
    /// лайм как ТЕКСТ/значок: на светлом фоне — тёмная олива (контраст), на тёмном — лайм
    static let accentInk = dyn(rgb(0x4A6600), rgb(0xC6F43F))
    static let onAccent = rgb(0x151A04)
    static let accentSoft = dyn(rgb(0xC6F43F, 0.30), rgb(0xC6F43F, 0.12))
    static let green = dyn(rgb(0x1E8E3E), rgb(0x4CD964))
    static let orange = dyn(rgb(0xB25E00), rgb(0xFFA940))
    static let red = dyn(rgb(0xC62828), rgb(0xFF6B66))
    static let blue = dyn(rgb(0x1565C0), rgb(0x64A8FF))
}

/// Токены для SwiftUI
enum DS {
    static let lime = Color(nsColor: DSN.lime)
    static let bg = Color(nsColor: DSN.bg)
    static let panel = Color(nsColor: DSN.panel)
    static let sidebar = Color(nsColor: DSN.sidebar)
    static let card = Color(nsColor: DSN.card)
    static let cardHover = Color(nsColor: DSN.cardHover)
    static let line = Color(nsColor: DSN.line)
    static let text = Color(nsColor: DSN.text)
    static let dim = Color(nsColor: DSN.dim)
    static let faint = Color(nsColor: DSN.faint)
    static let accent = Color(nsColor: DSN.accent)
    static let accentInk = Color(nsColor: DSN.accentInk)
    static let onAccent = Color(nsColor: DSN.onAccent)
    static let accentSoft = Color(nsColor: DSN.accentSoft)
    static let green = Color(nsColor: DSN.green)
    static let orange = Color(nsColor: DSN.orange)
    static let red = Color(nsColor: DSN.red)
    static let blue = Color(nsColor: DSN.blue)

    // радиусы
    static let r: CGFloat = 12
    static let rSmall: CGFloat = 8
    static let rLarge: CGFloat = 16
    // отступы: шаг 4/8
    static let s1: CGFloat = 4, s2: CGFloat = 8, s3: CGFloat = 12, s4: CGFloat = 16, s5: CGFloat = 20, s6: CGFloat = 24, s8: CGFloat = 32
    // шрифты
    static func title(_ size: CGFloat = 22) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    static let h2 = Font.system(size: 15, weight: .semibold)
    static let body = Font.system(size: 13)
    static let small = Font.system(size: 12)
    static let caption = Font.system(size: 11, weight: .medium)
}

// MARK: элементы

extension View {
    /// Карточка: фон, тонкая рамка, скругление
    func card(padding: CGFloat = DS.s4, selected: Bool = false) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: DS.r).fill(selected ? DS.accentSoft : DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(selected ? DS.accentInk : DS.line, lineWidth: selected ? 1.5 : 1))
    }
    func pointerOnHover() -> some View {
        onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}

/// Статус: цвет + значок + слово (не «голое» слово)
struct StatusPill: View {
    enum Kind { case ok, warn, bad, info, neutral }
    var text: String
    var symbol: String
    var kind: Kind = .neutral
    var color: Color {
        switch kind { case .ok: return DS.green; case .warn: return DS.orange; case .bad: return DS.red; case .info: return DS.blue; case .neutral: return DS.dim }
    }
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(text).font(.system(size: 11, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.35), lineWidth: 1))
        .fixedSize()
    }
}

/// Главная кнопка: лайм, тёмный текст, своя крутилка; повторно не нажмёшь, пока занята
struct PrimaryButton: View {
    var title: String
    var symbol: String? = nil
    var busy = false
    var wide = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if busy { ProgressView().controlSize(.small).tint(DS.onAccent) } else if let s = symbol { Image(systemName: s).font(.system(size: 13, weight: .bold)) }
                Text(title).font(.system(size: 13, weight: .bold)).lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 34)
            .foregroundStyle(DS.onAccent)
            .background(RoundedRectangle(cornerRadius: DS.rSmall).fill(DS.accent.opacity(!enabled || busy ? 0.5 : hover ? 1 : 0.92)))
            .overlay(RoundedRectangle(cornerRadius: DS.rSmall).strokeBorder(Color.black.opacity(0.08), lineWidth: 1))
            .shadow(color: DS.lime.opacity(hover && enabled ? 0.35 : 0), radius: 8, y: 2)
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .onHover { hover = $0 }
    }
}

/// Вторичная кнопка
struct SecondaryButton: View {
    var title: String
    var symbol: String? = nil
    var tint: Color = DS.text
    var destructive = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let s = symbol { Image(systemName: s).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(destructive ? DS.red : tint)
            .padding(.horizontal, 12).frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: DS.rSmall).fill(destructive ? DS.red.opacity(hover ? 0.16 : 0.08) : DS.text.opacity(hover ? 0.10 : 0.055)))
            .overlay(RoundedRectangle(cornerRadius: DS.rSmall).strokeBorder(destructive ? DS.red.opacity(0.3) : DS.line, lineWidth: 1))
            .animation(.easeOut(duration: 0.15), value: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Ссылка-текст
struct LinkText: View {
    var title: String
    var symbol: String? = nil
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let s = symbol { Image(systemName: s).font(.system(size: 11, weight: .semibold)) }
                Text(title).font(.system(size: 12, weight: .semibold)).underline(hover)
            }.foregroundStyle(DS.accentInk)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Заголовок раздела настроек
struct PaneHeader: View {
    var title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(DS.title(22))
            if let s = subtitle { Text(s).font(DS.body).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Группа строк настроек: подпись сверху, строки в карточке
struct SettingsGroup<Content: View>: View {
    var title: String
    var footer: String? = nil
    let content: Content
    init(_ title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title; self.footer = footer; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(DS.faint)
            VStack(alignment: .leading, spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: DS.r).fill(DS.card))
                .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(DS.line, lineWidth: 1))
            if let f = footer { Text(f).font(DS.small).foregroundStyle(DS.faint).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Строка внутри SettingsGroup: значок, название, пояснение, справа — элемент управления
struct SettingsRow<Trailing: View>: View {
    var symbol: String
    var title: String
    var detail: String? = nil
    var divider = true
    let trailing: Trailing
    init(_ symbol: String, _ title: String, detail: String? = nil, divider: Bool = true, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol; self.title = title; self.detail = detail; self.divider = divider; self.trailing = trailing()
    }
    var body: some View {
        VStack(spacing: 0) {
            // не помещается в строку — элемент управления уходит под текст (ничего не обрезается и не вылезает)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    IconTile(symbol: symbol)
                    texts.frame(minWidth: 200, alignment: .leading).layoutPriority(1)
                    Spacer(minLength: 12)
                    trailing
                }
                HStack(alignment: .top, spacing: 12) {
                    IconTile(symbol: symbol)
                    VStack(alignment: .leading, spacing: 10) {
                        texts
                        HStack { Spacer(minLength: 0); trailing }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            if divider { Rectangle().fill(DS.line).frame(height: 1).padding(.leading, 56) }
        }
    }
    var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let d = detail { Text(d).font(DS.small).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// Квадратик со значком (строки настроек, карточки)
struct IconTile: View {
    var symbol: String
    var size: CGFloat = 30
    var color: Color = DS.accentInk
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27).fill(color.opacity(0.13)))
    }
}

/// Выбор из нескольких вариантов кнопками (не выпадающий список)
struct ChoiceButtons<T: Hashable>: View {
    var options: [(T, String, String)]   // значение, подпись, SF Symbol
    @Binding var selection: T
    /// растянуть на всю ширину (кнопки поровну)
    var fill = false
    var body: some View {
        // в одну строку, если влезает; на длинных языках (de, pt, fr…) — по две кнопки в ряд, ничего не обрезается
        ViewThatFits(in: .horizontal) {
            if fill { row.frame(maxWidth: .infinity) } else { row.fixedSize() }
            grid
        }
    }
    func button(_ i: Int) -> some View {
        let (v, t, s) = options[i]
        let on = v == selection
        return Button { withAnimation(.easeOut(duration: 0.15)) { selection = v } } label: {
            HStack(spacing: 5) {
                if !s.isEmpty { Image(systemName: s).font(.system(size: 11, weight: .semibold)) }
                Text(t).font(.system(size: 12, weight: on ? .bold : .medium)).lineLimit(1)
            }
            .padding(.horizontal, 10).frame(minHeight: 26)
            .foregroundStyle(on ? DS.onAccent : DS.dim)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? DS.accent : Color.clear))
            .contentShape(Rectangle())
            .fixedSize()
        }.buttonStyle(.plain)
    }
    func framed<V: View>(_ v: V) -> some View {
        v.padding(3)
            .background(RoundedRectangle(cornerRadius: 9).fill(DS.text.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DS.line, lineWidth: 1))
    }
    var row: some View {
        framed(HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                button(i)
                // растянуто — промежутки между кнопками, сами кнопки по тексту (ничего не обрезается)
                if fill && i < options.count - 1 { Spacer(minLength: 0) }
            }
        })
    }
    var grid: some View {
        framed(Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(Array(stride(from: 0, to: options.count, by: 2)), id: \.self) { i in
                GridRow {
                    button(i).frame(maxWidth: .infinity)
                    if i + 1 < options.count { button(i + 1).frame(maxWidth: .infinity) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }.frame(maxWidth: fill ? .infinity : nil))
    }
}

/// Переключатель в фирменном цвете
struct KitToggle: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(DS.lime).controlSize(.small)
    }
}

/// Полоса прогресса в цвет темы
struct KitProgress: View {
    var value: Double   // 0…1
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.text.opacity(0.08))
                Capsule().fill(DS.accent).frame(width: max(6, g.size.width * min(1, max(0, value))))
                    .animation(.easeOut(duration: 0.2), value: value)
            }
        }.frame(height: 6)
    }
}

/// Плашка-предупреждение/подсказка
struct Notice: View {
    var text: String
    var symbol = "info.circle.fill"
    var color: Color = DS.blue
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).font(.system(size: 13, weight: .semibold))
            Text(text).font(DS.small).foregroundStyle(DS.text.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DS.rSmall).fill(color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: DS.rSmall).strokeBorder(color.opacity(0.25), lineWidth: 1))
    }
}

/// Отображение сочетания клавиш «колпачками»
struct KeyCaps: View {
    var text: String
    /// одной плашкой (узкие места: панель строки меню)
    var compact = false
    var body: some View {
        if compact {
            Text(text).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(DS.dim)
                .padding(.horizontal, 7).frame(minHeight: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(DS.text.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.line, lineWidth: 1))
                .fixedSize()
        } else {
            caps
        }
    }
    var caps: some View {
        HStack(spacing: 3) {
            ForEach(Array(text.map(String.init).enumerated()), id: \.offset) { _, ch in
                Text(ch).font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(minWidth: 20, minHeight: 22).padding(.horizontal, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(DS.text.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(DS.line, lineWidth: 1))
            }
        }
    }
}

// MARK: автозапуск

enum LaunchAtLogin {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    /// при проверке (test) — ничего не трогаем: не добавлять в автозапуск Мака сборки из папки
    @discardableResult
    static func set(_ on: Bool, test: Bool) -> String? {
        guard !test else { return nil }
        do {
            if on { try SMAppService.mainApp.register() } else if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return L("login.err", "\(error.localizedDescription)")
        }
    }
}
