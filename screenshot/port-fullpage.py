#!/usr/bin/env python3
"""Перенос FullPage.swift из «Помощника DStudio» в DS PrintScreen (11.12.2026).
Запуск: python3 port-fullpage.py  → перезаписывает Sources/FullPage.swift.
Строки интерфейса → L("…") (ключи page.* в i18n), демо по аргументу → хук fullpage, журнал → ~/Library/Logs/<bundle id>-fullpage.log."""
import os
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', '..', 'DStudioMenu', 'FullPage.swift')
s = open(SRC, encoding='utf-8').read()
def rep(a, b):
    global s
    assert s.count(a) == 1, (a[:90], s.count(a))
    s = s.replace(a, b)
rep('// «Снимок всей страницы» (11.12.2026)', '// Перенесено из «Помощника DStudio» (DStudioMenu/FullPage.swift) скриптом port-fullpage.py; строки — из словарей.\n// «Снимок всей страницы» (11.12.2026)')
i = s.index('        case .automationDenied(let app):\n            return'); j = s.index('        case .other(let m): return', i); j = s.index('\n', j) + 1
s = s[:i] + '''        case .automationDenied(let app): return L("page.err.automation", Kit.shared.name, app)
        case .jsOff: return b == .safari ? L("page.err.jsoff.safari") : L("page.err.jsoff.chrome", b.name)
        case .noWindow: return L("page.err.nowindow")
        case .notAPage: return L("page.err.notpage")
        case .other(let m): return L("page.err.other", m)
''' + s[j:]
rep('    func advice(_ b: Browser) -> String {', '    @MainActor\n    func advice(_ b: Browser) -> String {')
rep('?? "ошибка \\(code)"', '?? "AppleScript \\(code)"')
rep('PageError.other("кадр не вырезается")', 'PageError.other("crop")')
rep('PageError.other("нет памяти на склейку")', 'PageError.other("memory")')
rep('PageError.other("склейка не собралась")', 'PageError.other("stitch")')
rep('title: "Стоп", hint: "Остановить и сохранить снятое (Esc)"', 'title: L("page.stop"), hint: L("page.stop.hint")')
rep('label.stringValue = of > 1 ? "Снимаю страницу… \\(n) из \\(of) · Esc — стоп" : "Снимаю страницу… Esc — стоп"',
    'label.stringValue = of > 1 ? L("page.progress", "\\(n)", "\\(of)") : L("page.progress.start")')
rep('label.toolTip = "Esc — остановить и сохранить то, что уже снято"', 'label.toolTip = L("page.stop.hint")')
rep('label.stringValue = "Останавливаю…"', 'label.stringValue = L("page.stopping")')
rep('if CommandLine.arguments.contains("--fullpage-demo") {', 'if EDITOR_BEHIND {')
rep('let PAGE_STEP_PAUSE: UInt64 = 350', '/// проверка (хук fullpage): окно рисования создаётся позади всех, без фокуса\nvar EDITOR_BEHIND = false\nlet PAGE_STEP_PAUSE: UInt64 = 350')
rep('"Library/Logs/DStudioMenu-fullpage.log"', '"Library/Logs/" + (Bundle.main.bundleIdentifier ?? "ua.dstudio.screenshot") + "-fullpage.log"')
# демо по аргументу → хук
i = s.index('// MARK: проверка без экрана'); j = s.index('/// Лиловые полоски-метки')
s = s[:i] + open(os.path.join(HERE, 'port-fullpage-demo.swift.txt'), encoding='utf-8').read() + '\n' + s[j:]
open(os.path.join(HERE, 'Sources', 'FullPage.swift'), 'w', encoding='utf-8').write(s)
print('ok')
