// Окно настроек: слева разделы, справа содержимое. Разделы: Основное (+свои разделы программы), Разрешения
// (если программе что-то нужно), Компоненты (если есть), Обновления, О программе.
import AppKit
import SwiftUI

@MainActor
final class SettingsModel: ObservableObject {
    @Published var pane = "general"
}

struct SettingsShell: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var model: SettingsModel = Kit.shared.settingsModel

    var panes: [SettingsPane] {
        var p: [SettingsPane] = [SettingsPane(id: "general", title: L("pane.general"), symbol: "slider.horizontal.3") { AnyView(GeneralPane()) }]
        // название своего раздела — ключ словаря: переводится при каждой отрисовке (смена языка без перезапуска)
        p += kit.config.extraPanes.map { x in SettingsPane(id: x.id, title: L(x.title), symbol: x.symbol, view: x.view) }
        if !kit.config.permissions.isEmpty {
            p.append(SettingsPane(id: "permissions", title: L("pane.permissions"), symbol: "lock.shield") { AnyView(PermissionsPane(center: Kit.shared.permissions)) })
        }
        if !kit.config.components.isEmpty {
            p.append(SettingsPane(id: "components", title: L("comp.title"), symbol: "shippingbox") { AnyView(ComponentsPane(mgr: Kit.shared.components)) })
        }
        p.append(SettingsPane(id: "updates", title: L("pane.updates"), symbol: "arrow.triangle.2.circlepath") { AnyView(UpdatesPane(up: Kit.shared.updater)) })
        p.append(SettingsPane(id: "about", title: L("menu.about"), symbol: "info.circle") { AnyView(AboutPane()) })
        return p
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(DS.line).frame(width: 1)
            GeometryReader { g in
                ScrollView {
                    // ширина раздела жёстко по окну: что-то не влезло — переносится внутри, а не раздвигает окно
                    (panes.first { $0.id == model.pane } ?? panes[0]).view()
                        .frame(width: max(320, g.size.width - 64), alignment: .leading)
                        .padding(.horizontal, 32).padding(.top, 40).padding(.bottom, 28)
                }
            }
            .background(DS.bg)
            .id(model.pane)
        }
        .ignoresSafeArea()
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                AppBadge(symbol: kit.config.symbol, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kit.name).font(.system(size: 13, weight: .bold)).lineLimit(1)
                    Text(L("about.version", "\(kit.version)")).font(DS.caption).foregroundStyle(DS.faint)
                }
            }
            .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 18)
            ForEach(panes) { p in SidebarItem(pane: p, selected: model.pane == p.id) { model.pane = p.id } }
            Spacer()
            Button { if !kit.isTest { NSWorkspace.shared.open(URL(string: "https://dstudio.com.ua")!) } } label: {
                HStack(spacing: 7) {
                    DLogo(size: 16, color: DS.accentInk)
                    Text(L("made.in")).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.dim)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 10)
        .frame(width: 210)
        .frame(maxHeight: .infinity)
        .background(DS.sidebar)
    }
}

struct SidebarItem: View {
    let pane: SettingsPane
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: pane.symbol).font(.system(size: 13, weight: .semibold)).frame(width: 18)
                    .foregroundStyle(selected ? DS.accentInk : DS.dim)
                Text(pane.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? DS.text : DS.text.opacity(0.82))
                Spacer()
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? DS.accentSoft : (hover ? DS.text.opacity(0.06) : .clear)))
            .overlay(alignment: .leading) {
                if selected { Capsule().fill(DS.accentInk).frame(width: 3, height: 16).offset(x: -1) }
            }
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: Основное

struct GeneralPane: View {
    @EnvironmentObject var kit: Kit
    @EnvironmentObject var theme: ThemeCenter
    @EnvironmentObject var lang: LangCenter
    @State private var login = LaunchAtLogin.isOn
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.s6) {
            PaneHeader(title: L("pane.general"), subtitle: L(kit.config.tagline))
            if let own = kit.config.generalPane { own() }
            SettingsGroup(L("gen.appearance")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        ForEach(ThemeMode.allCases) { m in ThemeCard(mode: m, selected: theme.mode == m) { theme.mode = m } }
                    }
                    Text(L("gen.theme.note"))
                        .font(DS.small).foregroundStyle(DS.faint)
                }
                .padding(14)
            }
            SettingsGroup(L("gen.language")) {
                SettingsRow("globe", L("gen.language"), detail: L("gen.language.detail"), divider: false) {
                    LanguagePicker(center: lang)
                }
            }
            if kit.config.offersLaunchAtLogin {
                SettingsGroup(L("gen.launch"), footer: loginError) {
                    SettingsRow("power", L("gen.login"), detail: L("gen.login.detail"), divider: false) {
                        KitToggle(isOn: Binding(get: { login }, set: { v in
                            loginError = LaunchAtLogin.set(v, test: kit.isTest)
                            login = kit.isTest ? v : LaunchAtLogin.isOn
                        }))
                    }
                }
            }
            SettingsGroup(L("gen.uninstall.group")) {
                SettingsRow("trash", L("gen.uninstall"), detail: L("gen.uninstall.detail"), divider: false) {
                    SecondaryButton(title: L("gen.uninstall.button"), destructive: true) { kit.uninstall() }
                }
            }
        }
    }
}

/// Карточка выбора темы с миниатюрой окна
struct ThemeCard: View {
    let mode: ThemeMode
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                preview.frame(height: 62)
                HStack(spacing: 5) {
                    Image(systemName: mode.symbol).font(.system(size: 11, weight: .semibold))
                    Text(mode.title).font(.system(size: 12, weight: selected ? .bold : .medium))
                }
                .foregroundStyle(selected ? DS.accentInk : DS.dim)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? DS.accentSoft : (hover ? DS.text.opacity(0.04) : .clear)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? DS.accentInk : DS.line, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    @ViewBuilder var preview: some View {
        switch mode {
        case .light: mini(dark: false)
        case .dark: mini(dark: true)
        case .system:
            HStack(spacing: 0) { mini(dark: false, corners: [.topLeft, .bottomLeft]); mini(dark: true, corners: [.topRight, .bottomRight]) }
        }
    }

    func mini(dark: Bool, corners: RectCorner = .all) -> some View {
        let bg = dark ? Color(nsColor: DSN.graphite) : Color(white: 0.96)
        let card = dark ? Color(white: 0.16) : Color.white
        return ZStack(alignment: .topLeading) {
            bg
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(dark ? Color.white.opacity(0.25) : Color.black.opacity(0.18)).frame(width: 4, height: 4) } }
                RoundedRectangle(cornerRadius: 3).fill(card).frame(height: 16)
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(DS.lime).frame(width: 18, height: 6).padding(.leading, 5) }
                RoundedRectangle(cornerRadius: 3).fill(card).frame(width: 40, height: 10)
            }
            .padding(7)
        }
        .clipShape(PartRounded(radius: 7, corners: corners))
        .overlay(PartRounded(radius: 7, corners: corners).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }
}

struct RectCorner: OptionSet {
    let rawValue: Int
    static let topLeft = RectCorner(rawValue: 1), topRight = RectCorner(rawValue: 2), bottomLeft = RectCorner(rawValue: 4), bottomRight = RectCorner(rawValue: 8)
    static let all: RectCorner = [.topLeft, .topRight, .bottomLeft, .bottomRight]
}

struct PartRounded: Shape {
    var radius: CGFloat
    var corners: RectCorner
    func path(in r: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: corners.contains(.topLeft) ? radius : 0,
                               bottomLeadingRadius: corners.contains(.bottomLeft) ? radius : 0,
                               bottomTrailingRadius: corners.contains(.bottomRight) ? radius : 0,
                               topTrailingRadius: corners.contains(.topRight) ? radius : 0).path(in: r)
    }
}

// MARK: Разрешения

struct PermissionsPane: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var center: PermissionCenter
    var body: some View {
        VStack(alignment: .leading, spacing: DS.s4) {
            PaneHeader(title: L("pane.permissions"), subtitle: L("perms.subtitle"))
            if center.allRequiredGranted {
                Notice(text: L("perms.allok"), symbol: "checkmark.seal.fill", color: DS.green)
            }
            ForEach(center.list) { p in PermissionCard(p: p, center: center) }
        }
    }
}

// MARK: О программе

struct AboutPane: View {
    @EnvironmentObject var kit: Kit
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [DS.lime.opacity(0.22), .clear], center: .center, startRadius: 4, endRadius: 90)).frame(width: 180, height: 180)
                    AppBadge(symbol: kit.config.symbol, size: 104, animated: true)
                }
                .frame(height: 150)
                VStack(spacing: 6) {
                    Text(kit.name).font(DS.title(26))
                    Text(L("about.versionbuild", "\(kit.version)", "\(kit.build)")).font(.system(size: 12, weight: .medium)).foregroundStyle(DS.faint).textSelection(.enabled)
                }
                Text(L(kit.config.tagline)).font(DS.body).foregroundStyle(DS.dim).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
            .padding(.top, 8)
            VStack(spacing: 10) {
                MadeInDStudio()
                HStack(spacing: 14) {
                    LinkText(title: L("about.tour"), symbol: "sparkles") { kit.showOnboarding() }
                    Text("·").foregroundStyle(DS.faint)
                    LinkText(title: L("about.datafolder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([kit.supportDir]) }
                }
            }
            .padding(.top, 28)
            Text(L("about.privacy", "\(Calendar.current.component(.year, from: Date()))"))
                .font(DS.caption).foregroundStyle(DS.faint).multilineTextAlignment(.center).padding(.top, 26)
            if let note = kit.config.aboutNote {
                Text(L(note)).font(DS.caption).foregroundStyle(DS.faint).multilineTextAlignment(.center)
                    .frame(maxWidth: 440).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Фирменная плашка «Сделано в DStudio» → dstudio.com.ua
struct MadeInDStudio: View {
    @EnvironmentObject var kit: Kit
    @State private var hover = false
    var body: some View {
        Button { if !kit.isTest { NSWorkspace.shared.open(URL(string: "https://dstudio.com.ua")!) } } label: {
            HStack(spacing: 10) {
                DLogo(size: 22, animated: hover, color: DS.accentInk, energy: 0.9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("made.in")).font(.system(size: 13, weight: .bold))
                    Text("dstudio.com.ua").font(DS.caption).foregroundStyle(DS.dim)
                }
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold)).foregroundStyle(DS.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: DS.r).fill(hover ? DS.cardHover : DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.r).strokeBorder(hover ? DS.accentInk.opacity(0.6) : DS.line, lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Выбор языка: «Как в системе (…)» и все языки, что лежат в программе (каждый — на нём самом)
struct LanguagePicker: View {
    @ObservedObject var center: LangCenter
    var body: some View {
        Picker("", selection: $center.choice) {
            Text(L("gen.language.system", Lang.system.native)).tag("system")
            Divider()
            ForEach(Lang.available) { l in Text(l.native).tag(l.code) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }
}
