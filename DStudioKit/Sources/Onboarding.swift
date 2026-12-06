// Мастер первого запуска: «Здравствуйте» → «Разрешения» (если программе что-то нужно) → «Готово».
// Разрешения проверяются по-настоящему (раз в секунду), кнопка «Дальше» работает всегда, но без обязательного
// разрешения прямо сказано, что не будет работать и где включить потом.
import AppKit
import SwiftUI

@MainActor
final class OnboardingModel: ObservableObject {
    static let shared = OnboardingModel()
    @Published var step = 0
}

struct OnboardingView: View {
    @EnvironmentObject var kit: Kit
    @ObservedObject var model: OnboardingModel
    @ObservedObject var perms: PermissionCenter = Kit.shared.permissions

    enum Step { case welcome, permissions, finish }
    var steps: [Step] { kit.config.permissions.isEmpty ? [.welcome, .finish] : [.welcome, .permissions, .finish] }
    var current: Step { steps[min(max(0, model.step), steps.count - 1)] }
    var isLast: Bool { model.step >= steps.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            dots.padding(.top, 22)
            Group {
                switch current {
                case .welcome: welcome
                case .permissions: permissions
                case .finish: finish
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            .id(model.step)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.22), value: model.step)
    }

    var dots: some View {
        HStack(spacing: 6) {
            ForEach(steps.indices, id: \.self) { i in
                Capsule().fill(i == model.step ? DS.accentInk : DS.text.opacity(0.15)).frame(width: i == model.step ? 22 : 7, height: 7)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.step)
    }

    // MARK: шаги

    var welcome: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(RadialGradient(colors: [DS.lime.opacity(0.25), .clear], center: .center, startRadius: 4, endRadius: 110)).frame(width: 220, height: 220)
                AppBadge(symbol: kit.config.symbol, size: 112, animated: true)
            }
            .frame(height: 170)
            VStack(spacing: 8) {
                Text(L("onb.hello", "\(kit.name)")).font(DS.title(24)).multilineTextAlignment(.center).frame(maxWidth: 520)
                    .fixedSize(horizontal: false, vertical: true)   // длинное имя программы — в две строки, а не «…»
                Text(L(kit.config.tagline)).font(.system(size: 14)).foregroundStyle(DS.dim).multilineTextAlignment(.center).frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !kit.config.features.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(kit.config.features.enumerated()), id: \.offset) { _, f in
                        HStack(spacing: 12) {
                            IconTile(symbol: f.0, size: 28)
                            Text(L(f.1)).font(DS.body).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .card(padding: 16)
                .frame(maxWidth: 460)
            }
        }
        .padding(.top, 14).padding(.horizontal, 40)
    }

    var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("onb.perms.title")).font(DS.title(22))
                Text(L("onb.perms.text"))
                    .font(DS.body).foregroundStyle(DS.dim).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(perms.list) { p in PermissionCard(p: p, center: perms) }
            if !perms.allRequiredGranted && perms.list.contains(where: { perms.asked.contains($0.id) }) {
                Notice(text: L("onb.perms.skipnote", "\(kit.name)"),
                       symbol: "exclamationmark.triangle.fill", color: DS.orange)
            }
        }
        .padding(.top, 22).padding(.horizontal, 36)
    }

    var finish: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(DS.accentSoft).frame(width: 96, height: 96)
                Image(systemName: "checkmark").font(.system(size: 40, weight: .bold)).foregroundStyle(DS.accentInk)
            }
            .padding(.top, 26)
            Text(L("onb.done")).font(DS.title(24))
            if let f = kit.config.onboardingFinish {
                f().frame(maxWidth: 460)
            } else {
                Text(L("onb.menubar")).font(.system(size: 14)).foregroundStyle(DS.dim)
            }
            if !perms.allRequiredGranted {
                Notice(text: L("onb.missing", "\(perms.missingRequired.map { L($0.title) }.joined(separator: ", "))"),
                       symbol: "exclamationmark.triangle.fill", color: DS.orange)
                    .frame(maxWidth: 460)
            }
        }
        .padding(.horizontal, 40)
    }

    // MARK: низ

    var footer: some View {
        HStack(spacing: 10) {
            if model.step > 0 {
                SecondaryButton(title: L("onb.back"), symbol: "chevron.left") { model.step -= 1 }
            } else {
                HStack(spacing: 6) {
                    DLogo(size: 14, color: DS.accentInk)
                    Text(L("made.in")).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.faint)
                }
            }
            Spacer()
            if isLast {
                PrimaryButton(title: L("onb.start"), symbol: "arrow.right") { kit.onboarded = true; kit.close("onboarding") }
            } else if current == .permissions && !perms.allRequiredGranted {
                SecondaryButton(title: L("onb.skip"), symbol: "chevron.right") { model.step += 1 }
            } else {
                PrimaryButton(title: L("onb.next"), symbol: "arrow.right") { model.step += 1 }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 18)
        .background(DS.panel.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(DS.line).frame(height: 1) }
    }
}
