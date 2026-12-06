// Значок в строке меню и панель под ним (вместо голого меню): шапка со знаком и названием, содержимое программы,
// низ — «Настройки» и «Выйти». Правый клик по значку — короткое системное меню.
import AppKit
import SwiftUI

final class KitPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class MenuBarController: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: KitPanel?
    private var content: () -> AnyView
    private var outsideMonitor: Any?
    var width: CGFloat = 320

    /// подсказка значка — выражение, а не готовая строка: пересчитывается при смене языка
    private var tooltip: () -> String

    init<V: View>(icon: NSImage, tooltip: @autoclosure @escaping () -> String, @ViewBuilder content: @escaping () -> V) {
        self.content = { AnyView(content()) }
        self.tooltip = tooltip
        super.init()
        item.button?.image = icon
        item.button?.toolTip = tooltip()
        NotificationCenter.default.addObserver(forName: .kitLanguageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.item.button?.toolTip = self.tooltip() }
        }
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    func setIcon(_ img: NSImage, tooltip: String? = nil) {
        item.button?.image = img
        item.button?.toolTip = tooltip ?? self.tooltip()
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu(); return }
        isShown ? hide() : show()
    }

    var isShown: Bool { panel?.isVisible ?? false }

    private func makePanel() -> KitPanel {
        let host = NSHostingView(rootView: KitRoot { PanelChrome(content: self.content) }
            .environmentObject(Kit.shared).environmentObject(Kit.shared.theme).environmentObject(Kit.shared.lang))
        let size = host.fittingSize
        let p = KitPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: max(120, size.height)),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = host
        host.wantsLayer = true
        host.layer?.cornerRadius = 14
        host.layer?.masksToBounds = true
        return p
    }

    /// Показать панель под значком. В режиме проверки — позади всех окон, по центру экрана.
    func show() {
        let p = panel ?? makePanel()
        panel = p
        if let host = p.contentView { let h = max(120, host.fittingSize.height); p.setContentSize(NSSize(width: width, height: h)) }
        if Kit.shared.isTest {
            p.level = .normal
            p.center()
            p.orderBack(nil)
            return
        }
        if let b = item.button, let w = b.window {
            let r = w.convertToScreen(b.convert(b.bounds, to: nil))
            let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            var x = r.midX - p.frame.width / 2
            x = min(max(vf.minX + 8, x), vf.maxX - p.frame.width - 8)
            p.setFrameTopLeftPoint(NSPoint(x: x, y: r.minY - 6))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        p.makeKey()
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.14; p.animator().alphaValue = 1 }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    func hide() {
        if let m = outsideMonitor { NSEvent.removeMonitor(m) }
        outsideMonitor = nil
        panel?.orderOut(nil)
        panel = nil        // каждый показ — свежая панель: верная высота и актуальное содержимое
    }

    /// Пересобрать содержимое (например, после смены состояния, если оно не ObservableObject)
    func reload() {
        let wasShown = isShown
        panel?.orderOut(nil)
        panel = nil
        if wasShown { show() }
    }

    private func showMenu() {
        hide()
        let m = NSMenu()
        let s = NSMenuItem(title: L("menu.settings.dots"), action: #selector(openSettings), keyEquivalent: ","); s.target = self; m.addItem(s)
        let a = NSMenuItem(title: L("menu.about"), action: #selector(openAbout), keyEquivalent: ""); a.target = self; m.addItem(a)
        m.addItem(.separator())
        let q = NSMenuItem(title: L("menu.quit.app", "\(Kit.shared.name)"), action: #selector(quit), keyEquivalent: "q"); q.target = self; m.addItem(q)
        item.menu = m
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc func openSettings() { hide(); Kit.shared.showSettings() }
    @objc func openAbout() { hide(); Kit.shared.showSettings("about") }
    @objc func quit() { NSApp.terminate(nil) }
}

/// Рамка панели: шапка, содержимое, низ
struct PanelChrome: View {
    @EnvironmentObject var kit: Kit
    let content: () -> AnyView
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                AppBadge(symbol: kit.config.symbol, size: 26)
                Text(kit.name).font(.system(size: 13, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            content()
                .padding(.horizontal, 12).padding(.bottom, 12)
            Rectangle().fill(DS.line).frame(height: 1)
            HStack(spacing: 4) {
                PanelFooterButton(title: L("menu.settings"), symbol: "gearshape") { (NSApp.delegate as? KitMenuBarOwner)?.menuBar?.hide(); kit.showSettings() }
                Spacer()
                PanelFooterButton(title: L("menu.quit"), symbol: "power") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .frame(width: 320)
        .background(DS.panel)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(DS.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// Делегат программы, у которого есть значок строки меню (чтобы панель могла закрыться сама)
@MainActor
protocol KitMenuBarOwner: AnyObject {
    var menuBar: MenuBarController? { get }
}

struct PanelFooterButton: View {
    var title: String, symbol: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(hover ? DS.text : DS.dim)
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? DS.text.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Большая кнопка-действие в панели (главное действие программы)
struct PanelActionButton: View {
    var title: String
    var subtitle: String? = nil
    var symbol: String
    var trailing: String? = nil
    var prominent = true
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(prominent ? DS.onAccent : DS.accentInk)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9).fill(prominent ? DS.accent : DS.accentSoft))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if let s = subtitle { Text(s).font(DS.small).foregroundStyle(DS.dim).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                .layoutPriority(1)
                Spacer(minLength: 6)
                if let t = trailing { KeyCaps(text: t, compact: true) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: DS.r).fill(hover ? DS.cardHover : DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(hover ? DS.accentInk.opacity(0.5) : DS.line, lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
