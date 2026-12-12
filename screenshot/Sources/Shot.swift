// DS PrintScreen («Снимок экрана»): выделить область, порисовать (перо, линия, стрелка, рамка, маркер, текст), «Готово» (Enter) —
// снимок в буфере обмена и во временной папке, а в правом нижнем углу появляется миниатюра, как у снимков macOS:
// её можно перетащить в Терминал, Telegram, Finder; щелчок — открыть в Просмотре.
//
// Код экрана выделения, рисования и миниатюры скопирован из «Помощника DStudio» (DStudioMenu/ScreenshotModule.swift, 06.12.2026);
// цвета — фирменные (лайм). Управление (сочетание, папка, миниатюра) — ShotController в App.swift.
// Экран «замораживается» снимком (ScreenCaptureKit) и показывается поверх всех окон — выделяешь уже неподвижную картинку.
import AppKit
import Carbon
import ScreenCaptureKit

/// снимки за сутки — во временной папке программы (старше суток удаляются)
var SHOTS_DIR: String { (NSTemporaryDirectory() as NSString).appendingPathComponent((Bundle.main.bundleIdentifier ?? "ua.dstudio.shot") + "-shots") }

// MARK: рисунки поверх снимка

enum ShotTool: Int, CaseIterable { case pen, line, arrow, rect, marker, text
    var symbol: String { ["scribble", "line.diagonal", "arrow.up.right", "rectangle", "highlighter", "textformat"][rawValue] }
    var hint: String { [L("tool.pen"), L("tool.line"), L("tool.arrow"), L("tool.rect"), L("tool.marker"),
                        L("tool.text")][rawValue] }
}

struct Mark {
    var tool: ShotTool
    var color: NSColor
    var points: [NSPoint] = []        // перо/маркер — все точки; линия/стрелка/рамка — начало и конец
    var text = ""

    func draw() {
        color.setStroke(); color.setFill()
        switch tool {
        case .pen, .marker:
            guard let first = points.first else { return }
            let p = NSBezierPath(); p.move(to: first)
            for q in points.dropFirst() { p.line(to: q) }
            p.lineCapStyle = .round; p.lineJoinStyle = .round
            if tool == .marker { p.lineWidth = 16; color.withAlphaComponent(0.38).setStroke() } else { p.lineWidth = 3 }
            p.stroke()
        case .line, .arrow:
            guard points.count == 2 else { return }
            let (a, b) = (points[0], points[1])
            let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = 3; p.lineCapStyle = .round; p.stroke()
            if tool == .arrow {
                let ang = atan2(b.y - a.y, b.x - a.x), len: CGFloat = 16, spread: CGFloat = 0.45
                let h = NSBezierPath(); h.move(to: b)
                h.line(to: NSPoint(x: b.x - len * cos(ang - spread), y: b.y - len * sin(ang - spread)))
                h.line(to: NSPoint(x: b.x - len * cos(ang + spread), y: b.y - len * sin(ang + spread)))
                h.close(); h.fill()
            }
        case .rect:
            guard points.count == 2 else { return }
            let r = NSRect(x: min(points[0].x, points[1].x), y: min(points[0].y, points[1].y),
                           width: abs(points[1].x - points[0].x), height: abs(points[1].y - points[0].y))
            let p = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2); p.lineWidth = 3; p.stroke()
        case .text:
            guard let o = points.first, !text.isEmpty else { return }
            let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.55); sh.shadowBlurRadius = 3; sh.shadowOffset = .init(width: 0, height: -1)
            (text as NSString).draw(at: o, withAttributes: [.font: NSFont.systemFont(ofSize: 20, weight: .bold), .foregroundColor: color, .shadow: sh])
        }
    }
}

let SHOT_COLORS: [(NSColor, String)] = [
    (NSColor(srgbRed: 0.96, green: 0.23, blue: 0.21, alpha: 1), "color.red"),
    (NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), "color.yellow"),
    (NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), "color.green"),
    (NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), "color.blue"),
    (.white, "color.white"),
    (.black, "color.black"),
]

// MARK: кнопки панелей

let SHOT_ACCENT = DSN.lime
/// текст на лаймовых плашках — тёмный (белый на лайме не читается)
let SHOT_ON_ACCENT = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.08, alpha: 1)
let SHOT_PANEL = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 0.94)

/// Кнопка-значок на тёмной панели: подсветка при наведении, лаймовая — выбранная
final class ShotButton: NSButton {
    var selectedState = false { didSet { refresh() } }
    var hovered = false { didSet { refresh() } }
    var swatch: NSColor?

    convenience init(symbol: String?, title: String = "", hint: String, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        isBordered = false; wantsLayer = true; layer?.cornerRadius = 7
        self.target = target; self.action = action; toolTip = hint
        if let s = symbol {
            image = NSImage(systemSymbolName: s, accessibilityDescription: hint)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        }
        self.title = title
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        font = .systemFont(ofSize: 13, weight: .semibold)
        contentTintColor = .white
        refresh()
    }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    func refresh() {
        let primary = !title.isEmpty && image != nil && title == L("shot.done")
        let bg: NSColor = primary ? (hovered ? SHOT_ACCENT.blended(withFraction: 0.15, of: .white)! : SHOT_ACCENT)
            : selectedState ? SHOT_ACCENT : hovered ? NSColor.white.withAlphaComponent(0.14) : .clear
        layer?.backgroundColor = bg.cgColor
        let ink: NSColor = primary || selectedState ? DSN.onAccent : .white
        contentTintColor = ink
        attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold), .foregroundColor: ink])
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        if let c = swatch {
            let d: CGFloat = selectedState ? 18 : 16
            let rr = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d)
            c.setFill(); NSBezierPath(ovalIn: rr).fill()
            NSColor.white.withAlphaComponent(selectedState ? 1 : 0.35).setStroke()
            let ring = NSBezierPath(ovalIn: rr.insetBy(dx: -2.5, dy: -2.5)); ring.lineWidth = selectedState ? 2 : 1; ring.stroke()
            return
        }
        super.draw(r)
    }
}

func shotPanel() -> NSView {
    let v = NSView(); v.wantsLayer = true
    v.layer?.backgroundColor = SHOT_PANEL.cgColor; v.layer?.cornerRadius = 10
    v.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor; v.layer?.borderWidth = 1
    v.shadow = NSShadow(); v.layer?.shadowOpacity = 0.4; v.layer?.shadowRadius = 10; v.layer?.shadowOffset = .init(width: 0, height: -3)
    return v
}

// MARK: экран выделения

final class ShotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Один на каждый монитор. Выделение возможно только на одном — на том, где начали.
final class ShotView: NSView, NSTextFieldDelegate {
    let image: CGImage                      // замороженный экран, в пикселях
    weak var session: ShotSession?
    var sel: NSRect?                        // выделение, в точках вида
    var marks: [Mark] = []
    var current: Mark?
    var tool: ShotTool?
    var color = SHOT_COLORS[0].0
    var mouse: NSPoint?
    enum Drag { case none, create(NSPoint), move(NSPoint, NSRect), resize(Int, NSRect), draw }
    var drag = Drag.none
    var textField: NSTextField?
    let tools = shotPanel(), actions = shotPanel()
    var toolButtons: [ShotButton] = [], colorButtons: [ShotButton] = []
    /// окно рисования готовой картинки (вся страница / окно): без затемнения и рамки выделения, панели — снаружи прокрутки
    var editor = false
    /// окно под мышью до нажатия: клик по нему — вся страница (браузер) или всё окно
    var hoverWin: PickWindow?
    var hadSel = false

    init(frame: NSRect, image: CGImage) {
        self.image = image
        super.init(frame: frame)
        for t in ShotTool.allCases {
            let b = ShotButton(symbol: t.symbol, hint: t.hint, target: self, action: #selector(pickTool(_:))); b.tag = t.rawValue
            toolButtons.append(b); tools.addSubview(b)
        }
        let undo = ShotButton(symbol: "arrow.uturn.backward", hint: L("shot.undo"), target: self, action: #selector(undoMark))
        tools.addSubview(undo); toolButtons.append(undo)
        for (n, c) in SHOT_COLORS.enumerated() {
            let b = ShotButton(symbol: nil, hint: L("shot.color", L(c.1)), target: self, action: #selector(pickColor(_:)))
            b.swatch = c.0; b.tag = n; b.selectedState = n == 0
            b.layer?.backgroundColor = .clear
            colorButtons.append(b); actions.addSubview(b)
        }
        for b in [ShotButton(symbol: "xmark", hint: L("shot.close"), target: self, action: #selector(cancel)),
                  ShotButton(symbol: "square.and.arrow.down", hint: L("shot.saveas"), target: self, action: #selector(saveAs)),
                  ShotButton(symbol: "checkmark", title: L("shot.done"), hint: L("shot.done.hint"), target: self, action: #selector(done))] {
            actions.addSubview(b)
        }
        addSubview(tools); addSubview(actions)
        layoutPanels()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        mouse = convert(e.locationInWindow, from: nil); updateCursor()
        if !editor, sel == nil, let w = window { session?.hover(at: w.convertPoint(toScreen: e.locationInWindow)) }
        if !editor { needsDisplay = true }
    }
    /// рамка окна под мышью в координатах этого вида
    var hoverRect: NSRect? {
        guard let h = hoverWin else { return nil }
        let o = window?.frame.origin ?? .zero
        let r = h.cocoaFrame.offsetBy(dx: -o.x, dy: -o.y).intersection(bounds)
        return r.isEmpty ? nil : r
    }
    override func cursorUpdate(with e: NSEvent) { updateCursor() }

    // MARK: раскладка панелей: инструменты — справа от выделения, действия и цвета — под ним (не влезает — с другой стороны)
    func layoutPanels() {
        let b: CGFloat = 32, pad: CGFloat = 5
        for (i, btn) in toolButtons.enumerated() { btn.frame = NSRect(x: pad, y: pad + CGFloat(toolButtons.count - 1 - i) * (b + 2), width: b, height: b) }
        tools.frame.size = NSSize(width: b + pad * 2, height: CGFloat(toolButtons.count) * (b + 2) - 2 + pad * 2)
        var x = pad
        for btn in actions.subviews.compactMap({ $0 as? ShotButton }) {
            let w: CGFloat = btn.swatch != nil ? 26 : btn.title.isEmpty ? b : 96
            if btn.swatch == nil && btn === actions.subviews.compactMap({ $0 as? ShotButton }).first(where: { $0.swatch == nil }) { x += 8 }
            btn.frame = NSRect(x: x, y: pad, width: w, height: b); x += w + 2
        }
        actions.frame.size = NSSize(width: x - 2 + pad, height: b + pad * 2)
        for btn in toolButtons where btn.tag < ShotTool.allCases.count && btn.action == #selector(pickTool(_:)) {
            btn.selectedState = tool?.rawValue == btn.tag
        }
        if editor { tools.isHidden = false; actions.isHidden = false; return }     // места панелей задаёт окно рисования
        guard let s = sel, s.width > 4, s.height > 4, dragIsIdle else { tools.isHidden = true; actions.isHidden = true; return }
        tools.isHidden = false; actions.isHidden = false
        let g: CGFloat = 8
        var tx = s.maxX + g
        if tx + tools.frame.width > bounds.maxX - 4 { tx = s.minX - g - tools.frame.width }
        if tx < 4 { tx = s.maxX - tools.frame.width - g }
        var ty = s.maxY - tools.frame.height
        ty = max(4, min(ty, bounds.maxY - tools.frame.height - 4))
        tools.frame.origin = NSPoint(x: tx, y: ty)
        var ay = s.minY - g - actions.frame.height
        if ay < 4 { ay = s.maxY + g }
        if ay + actions.frame.height > bounds.maxY - 4 { ay = s.minY + g }
        var ax = s.maxX - actions.frame.width
        ax = max(4, min(ax, bounds.maxX - actions.frame.width - 4))
        actions.frame.origin = NSPoint(x: ax, y: ay)
    }
    var dragIsIdle: Bool { if case .none = drag { return true }; if case .draw = drag { return true }; return false }

    // MARK: рисование экрана
    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        if editor {
            // длинная картинка: рисуем только видимый кусок
            let sc = CGFloat(image.width) / bounds.width
            let d = dirty.intersection(bounds)
            let crop = CGRect(x: d.minX * sc, y: (bounds.height - d.maxY) * sc, width: d.width * sc, height: d.height * sc).integral
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            if let part = image.cropping(to: crop) {
                ctx.draw(part, in: CGRect(x: crop.minX / sc, y: bounds.height - crop.maxY / sc, width: crop.width / sc, height: crop.height / sc))
            }
            NSGraphicsContext.saveGraphicsState()
            for m in marks { m.draw() }
            current?.draw()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        ctx.draw(image, in: bounds)
        NSColor.black.withAlphaComponent(0.45).setFill()
        if let s = sel {
            let p = NSBezierPath(rect: bounds); p.append(NSBezierPath(rect: s)); p.windingRule = .evenOdd; p.fill()
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: s).addClip()
            for m in marks { m.draw() }
            current?.draw()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(0.9).setStroke()
            let border = NSBezierPath(rect: s.insetBy(dx: -0.5, dy: -0.5)); border.lineWidth = 1; border.stroke()
            if dragIsIdle && tool == nil { for h in handles(s) { drawHandle(h) } }
            sizeLabel(s)
        } else if let h = hoverRect, case .none = drag {
            // окно под мышью — светлое, в рамке, над ним — что будет по клику
            let p = NSBezierPath(rect: bounds); p.append(NSBezierPath(rect: h)); p.windingRule = .evenOdd; p.fill()
            SHOT_ACCENT.setStroke()
            let border = NSBezierPath(rect: h.insetBy(dx: 1.5, dy: 1.5)); border.lineWidth = 3; border.stroke()
            let label = hoverWin?.browser != nil ? L("shot.hover.page") : L("shot.hover.window")
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]
            let lw = (label as NSString).size(withAttributes: a).width + 16
            var o = NSPoint(x: h.midX - lw / 2, y: h.maxY + 8)
            if o.y + 26 > bounds.maxY - 30 { o.y = h.maxY - 36 }
            o.x = max(bounds.minX + 6, min(o.x, bounds.maxX - lw - 6))
            accentPill(label, at: o)
            if session?.active == nil || session?.active === self { hint() }
        } else {
            bounds.fill()
            if session?.active == nil || session?.active === self { hint() }
        }
    }

    func handles(_ s: NSRect) -> [NSPoint] {
        [NSPoint(x: s.minX, y: s.minY), NSPoint(x: s.midX, y: s.minY), NSPoint(x: s.maxX, y: s.minY), NSPoint(x: s.maxX, y: s.midY),
         NSPoint(x: s.maxX, y: s.maxY), NSPoint(x: s.midX, y: s.maxY), NSPoint(x: s.minX, y: s.maxY), NSPoint(x: s.minX, y: s.midY)]
    }
    func drawHandle(_ p: NSPoint) {
        let r = NSRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
        NSColor.white.setFill(); NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
        SHOT_ACCENT.setStroke(); let b = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2); b.lineWidth = 1.5; b.stroke()
    }
    func pill(_ text: String, at o: NSPoint, size: CGFloat = 12, bold: Bool = false) -> NSRect {
        let a: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.systemFont(ofSize: size, weight: .semibold) : NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
                                                .foregroundColor: NSColor.white]
        let sz = (text as NSString).size(withAttributes: a)
        let r = NSRect(x: o.x, y: o.y, width: sz.width + 16, height: sz.height + 8)
        SHOT_PANEL.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: r.minX + 8, y: r.minY + 4), withAttributes: a)
        return r
    }
    func sizeLabel(_ s: NSRect) {
        let sc = CGFloat(image.width) / bounds.width
        let t = "\(Int((s.width * sc).rounded())) × \(Int((s.height * sc).rounded()))"
        var o = NSPoint(x: s.minX, y: s.maxY + 6)
        let box = NSRect(x: o.x, y: o.y, width: 110, height: 24)
        if o.y + 24 > bounds.maxY || (!actions.isHidden && actions.frame.intersects(box)) { o = NSPoint(x: s.minX + 6, y: s.maxY - 30) }
        _ = pill(t, at: o)
    }
    func hint() {
        if let w = window, !(w.frame.contains(NSEvent.mouseLocation) || (session?.windows.count ?? 1) <= 1) { return }
        let w = window
        let t = L("shot.select.hint")
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold)]
        let tw = (t as NSString).size(withAttributes: a).width + 16
        let top = (w?.screen.map { $0.visibleFrame.maxY - $0.frame.minY } ?? bounds.maxY - 25) - 44
        _ = pill(t, at: NSPoint(x: bounds.midX - tw / 2, y: top), size: 15, bold: true)
    }
    /// лаймовая плашка над окном под мышью
    func accentPill(_ text: String, at o: NSPoint) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: SHOT_ON_ACCENT]
        let sz = (text as NSString).size(withAttributes: a)
        let r = NSRect(x: o.x, y: o.y, width: sz.width + 16, height: sz.height + 8)
        SHOT_ACCENT.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: r.minX + 8, y: r.minY + 4), withAttributes: a)
    }

    func updateCursor() {
        guard let m = mouse else { NSCursor.crosshair.set(); return }
        if editor { if tool == .text { NSCursor.iBeam.set() } else if tool == nil { NSCursor.arrow.set() } else { NSCursor.crosshair.set() }; return }
        if tools.frame.contains(m) && !tools.isHidden || actions.frame.contains(m) && !actions.isHidden { NSCursor.arrow.set(); return }
        if let s = sel, tool == nil {
            if handleIndex(m, s) != nil { NSCursor.crosshair.set(); return }
            if s.contains(m) { NSCursor.openHand.set(); return }
        }
        if tool == .text, let s = sel, s.contains(m) { NSCursor.iBeam.set(); return }
        NSCursor.crosshair.set()
    }
    func handleIndex(_ p: NSPoint, _ s: NSRect) -> Int? {
        handles(s).firstIndex { hypot($0.x - p.x, $0.y - p.y) < 9 }
    }

    // MARK: мышь
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        commitText()
        if let a = session?.active, a !== self { return }     // выделение уже на другом мониторе
        session?.active = self
        hadSel = sel != nil
        if editor && tool == nil { return }                     // в окне рисования без инструмента — только прокрутка
        if let s = sel, let t = tool, s.contains(p) {
            if t == .text { startText(at: p); return }
            current = Mark(tool: t, color: color, points: t == .pen || t == .marker ? [p] : [p, p])
            drag = .draw
        } else if let s = sel, tool == nil, let h = handleIndex(p, s) {
            drag = .resize(h, s)
        } else if let s = sel, tool == nil, s.contains(p) {
            drag = .move(p, s); NSCursor.closedHand.set()
        } else if sel == nil || marks.isEmpty {
            drag = .create(p); sel = nil; marks = []          // выделение появится, когда мышь сдвинется дальше 4 pt
        } else { return }               // есть рисунки — случайный щелчок мимо не сбрасывает работу
        layoutPanels(); needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let q = NSPoint(x: min(max(p.x, 0), bounds.maxX), y: min(max(p.y, 0), bounds.maxY))
        mouse = q
        switch drag {
        case .create(let o):
            if sel == nil && hypot(q.x - o.x, q.y - o.y) <= 4 { break }        // ещё не тянут — может быть клик по окну
            sel = NSRect(x: min(o.x, q.x), y: min(o.y, q.y), width: abs(q.x - o.x), height: abs(q.y - o.y))
        case .move(let o, let s):
            var r = s.offsetBy(dx: q.x - o.x, dy: q.y - o.y)
            r.origin.x = min(max(r.origin.x, 0), bounds.maxX - r.width); r.origin.y = min(max(r.origin.y, 0), bounds.maxY - r.height)
            let d = NSPoint(x: r.minX - (sel?.minX ?? r.minX), y: r.minY - (sel?.minY ?? r.minY))
            for i in marks.indices { marks[i].points = marks[i].points.map { NSPoint(x: $0.x + d.x, y: $0.y + d.y) } }
            sel = r
        case .resize(let h, let s):
            var (x0, y0, x1, y1) = (s.minX, s.minY, s.maxX, s.maxY)
            if [0, 6, 7].contains(h) { x0 = q.x }; if [2, 3, 4].contains(h) { x1 = q.x }
            if [0, 1, 2].contains(h) { y0 = q.y }; if [4, 5, 6].contains(h) { y1 = q.y }
            sel = NSRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
        case .draw:
            if editor { autoscroll(with: e) }
            guard var c = current else { break }
            if c.tool == .pen || c.tool == .marker { c.points.append(p) } else { c.points[1] = p }
            current = c
        case .none: break
        }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        if case .draw = drag, let c = current {
            let moved = c.points.count > 1 && hypot(c.points.last!.x - c.points[0].x, c.points.last!.y - c.points[0].y) > 2
            if moved || c.tool == .pen { marks.append(c) }
            current = nil
        }
        if case .create = drag, sel == nil {
            // простой клик без выделения раньше — снимок окна под мышью
            drag = .none; session?.active = nil
            if !hadSel, let w = window, let pw = session?.windowAt(w.convertPoint(toScreen: e.locationInWindow)) { session?.pick(pw); return }
        }
        if case .create = drag, let s = sel, s.width < 4 || s.height < 4 { sel = nil; session?.active = nil }
        drag = .none
        layoutPanels(); updateCursor(); needsDisplay = true
    }

    // MARK: текст
    func startText(at p: NSPoint) {
        let f = NSTextField(frame: NSRect(x: p.x, y: p.y - 4, width: max(120, (sel?.maxX ?? p.x) - p.x), height: 30))
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = .systemFont(ofSize: 20, weight: .bold); f.textColor = color
        f.placeholderString = L("shot.text.placeholder"); f.delegate = self
        addSubview(f); window?.makeFirstResponder(f); textField = f
    }
    func commitText() {
        guard let f = textField else { return }
        textField = nil
        let t = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { marks.append(Mark(tool: .text, color: f.textColor ?? color, points: [NSPoint(x: f.frame.minX + 2, y: f.frame.minY + 4)], text: t)) }
        f.removeFromSuperview(); window?.makeFirstResponder(self); needsDisplay = true
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(insertNewline(_:)) || sel == #selector(cancelOperation(_:)) { commitText(); return true }
        return false
    }

    // MARK: клавиши и кнопки
    override func keyDown(with e: NSEvent) {
        let cmd = e.modifierFlags.contains(.command)
        switch (e.keyCode, cmd) {
        case (53, _): cancel()                                  // Esc
        case (36, _), (76, _): done()                           // Enter
        case (8, true): done()                                  // ⌘C
        case (6, true): undoMark()                              // ⌘Z
        case (1, true): saveAs()                                // ⌘S
        default: super.keyDown(with: e)
        }
    }
    @objc func pickTool(_ b: ShotButton) {
        commitText()
        let t = ShotTool(rawValue: b.tag)
        tool = tool == t ? nil : t
        layoutPanels(); updateCursor(); needsDisplay = true
    }
    @objc func pickColor(_ b: ShotButton) {
        color = SHOT_COLORS[b.tag].0
        for c in colorButtons { c.selectedState = c.tag == b.tag }
        textField?.textColor = color
    }
    @objc func undoMark() { if textField != nil { textField?.removeFromSuperview(); textField = nil } else if !marks.isEmpty { marks.removeLast() }; needsDisplay = true }
    @objc func cancel() { session?.finish(nil, saveAs: false) }
    @objc func done() { commitText(); guard sel != nil else { return }; session?.finish(self, saveAs: false) }
    @objc func saveAs() { commitText(); guard sel != nil else { return }; session?.finish(self, saveAs: true) }

    /// Готовая картинка: выделенный кусок в полном разрешении экрана + рисунки
    func render() -> NSBitmapImageRep? {
        guard let s = sel?.integral, s.width >= 1, s.height >= 1 else { return nil }
        let sc = CGFloat(image.width) / bounds.width
        let crop = CGRect(x: s.minX * sc, y: (bounds.height - s.maxY) * sc, width: s.width * sc, height: s.height * sc).integral
        guard let part = image.cropping(to: crop),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: part.width, pixelsHigh: part.height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = s.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.interpolationQuality = .high
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: s.width, height: s.height))
        ctx.translateBy(x: -s.minX, y: -s.minY)
        for m in marks { m.draw() }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

// MARK: один снимок от ⇧⌘9 до миниатюры

final class ShotSession {
    var windows: [ShotWindow] = []
    weak var active: ShotView?
    var previous: NSRunningApplication?
    let onFinish: (NSBitmapImageRep?, Bool) -> Void
    /// окна на экране в момент снимка (сверху вниз) и что делать по клику на окно
    var pickables: [PickWindow] = []
    var onPick: ((PickWindow) -> Void)?

    func windowAt(_ p: NSPoint) -> PickWindow? { pickables.first { $0.cocoaFrame.contains(p) } }
    func hover(at p: NSPoint) {
        let h = windowAt(p)
        for w in windows { if let v = w.contentView as? ShotView, v.hoverWin?.id != h?.id { v.hoverWin = h; v.needsDisplay = true } }
    }
    func pick(_ w: PickWindow) {
        for win in windows { win.orderOut(nil) }
        windows = []
        previous?.activate()
        onPick?(w)
    }

    init(onFinish: @escaping (NSBitmapImageRep?, Bool) -> Void) { self.onFinish = onFinish }

    func show(_ shots: [(NSScreen, CGImage)]) {
        previous = NSWorkspace.shared.frontmostApplication
        for (screen, img) in shots {
            let w = ShotWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isOpaque = true; w.hasShadow = false; w.isReleasedWhenClosed = false
            let v = ShotView(frame: NSRect(origin: .zero, size: screen.frame.size), image: img)
            v.session = self
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            w.orderFrontRegardless()
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        // ключевым делаем окно того монитора, где мышь
        let m = NSEvent.mouseLocation
        let key = windows.first { $0.frame.contains(m) } ?? windows.first
        key?.makeKeyAndOrderFront(nil)
        key?.makeFirstResponder(key?.contentView)
        NSCursor.crosshair.set()
        hover(at: m)
    }

    func finish(_ v: ShotView?, saveAs: Bool) {
        let rep = v?.render()
        for w in windows { w.orderOut(nil) }
        windows = []
        if !saveAs { previous?.activate() }       // вернуть фокус туда, где был (Терминал) — чтобы сразу тянуть миниатюру
        onFinish(rep, saveAs)
    }
}

// MARK: миниатюра в правом нижнем углу

final class ThumbView: NSView, NSDraggingSource {
    let file: URL
    let image: NSImage
    /// что отдаём при перетаскивании: части длинного снимка или сам файл
    var dragFiles: [URL] = []
    /// плашка на миниатюре длинного снимка
    var badge: String?
    var onGone: (Bool) -> Void = { _ in }
    var hovered = false { didSet { closeBtn.isHidden = !hovered; onHover(hovered); needsDisplay = true } }
    var onHover: (Bool) -> Void = { _ in }
    var downAt: NSPoint?
    lazy var closeBtn: NSButton = {
        let b = NSButton(frame: NSRect(x: 6, y: bounds.height - 30, width: 24, height: 24))
        b.isBordered = false; b.wantsLayer = true; b.layer?.cornerRadius = 12
        b.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        b.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("shot.thumb.close"))?.withSymbolConfiguration(.init(pointSize: 10, weight: .bold))
        b.contentTintColor = .white; b.target = self; b.action = #selector(closeNow); b.toolTip = L("shot.thumb.close.hint")
        b.isHidden = true
        return b
    }()

    init(frame: NSRect, file: URL, image: NSImage) {
        self.file = file; self.image = image
        super.init(frame: frame)
        wantsLayer = true
        addSubview(closeBtn)
        toolTip = L("shot.thumb.hint")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    var imageRect: NSRect { bounds.insetBy(dx: 0, dy: 0) }
    override func draw(_ r: NSRect) {
        let path = NSBezierPath(roundedRect: imageRect, xRadius: 10, yRadius: 10)
        NSGraphicsContext.saveGraphicsState(); path.addClip()
        image.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        if hovered {
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 26).fill()
            let t = dragFiles.count > 1 ? L("shot.thumb.drag.n", "\(dragFiles.count)") : L("shot.thumb.drag")
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
            let sz = (t as NSString).size(withAttributes: a)
            (t as NSString).draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (26 - sz.height) / 2), withAttributes: a)
        }
        if let b = badge, !hovered {
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: SHOT_ON_ACCENT]
            let sz = (b as NSString).size(withAttributes: a)
            let r = NSRect(x: 8, y: 8, width: sz.width + 14, height: sz.height + 6)
            SHOT_ACCENT.setFill(); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
            (b as NSString).draw(at: NSPoint(x: r.minX + 7, y: r.minY + 3), withAttributes: a)
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let b = NSBezierPath(roundedRect: imageRect.insetBy(dx: 1.5, dy: 1.5), xRadius: 9, yRadius: 9); b.lineWidth = 3; b.stroke()
    }

    override func mouseDown(with e: NSEvent) { downAt = e.locationInWindow }
    override func mouseDragged(with e: NSEvent) {
        guard let d = downAt, hypot(e.locationInWindow.x - d.x, e.locationInWindow.y - d.y) > 3 else { return }
        downAt = nil
        let files = dragFiles.isEmpty ? [file] : dragFiles
        let items = files.enumerated().map { i, f -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: f as NSURL)
            item.setDraggingFrame(bounds.offsetBy(dx: CGFloat(i) * 4, dy: CGFloat(-i) * 4), contents: image)
            return item
        }
        beginDraggingSession(with: items, event: e, source: self)
    }
    override func mouseUp(with e: NSEvent) {
        guard downAt != nil else { return }
        downAt = nil
        NSWorkspace.shared.open(file)
        onGone(false)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor ctx: NSDraggingContext) -> NSDragOperation { ctx == .outsideApplication ? .copy : [] }
    func draggingSession(_ s: NSDraggingSession, willBeginAt p: NSPoint) { window?.alphaValue = 0.35 }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        if operation.isEmpty { window?.alphaValue = 1; onGone(true) } else { onGone(false) }
    }
    @objc func closeNow() { onGone(false) }
}

final class ThumbPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Замороженные снимки всех мониторов (в полном разрешении)
@MainActor
func captureScreens() async throws -> [(NSScreen, CGImage)] {
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    var out: [(NSScreen, CGImage)] = []
    for s in NSScreen.screens {
        guard let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let d = content.displays.first(where: { $0.displayID == id }) else { continue }
        let mine = content.windows.filter { $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: d, excludingWindows: mine)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(s.frame.width * s.backingScaleFactor); cfg.height = Int(s.frame.height * s.backingScaleFactor)
        cfg.showsCursor = false
        cfg.captureResolution = .best
        out.append((s, try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)))
    }
    return out
}

// MARK: проверка без экрана: хук `demo <папка>` — рисует экран выделения и миниатюру в PNG

func shotDemo(_ dir: String) {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    // искусственный «экран» 1440×900 @2x: окно редактора с текстом
    let W = 1440, H = 900, sc = 2
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * sc, pixelsHigh: H * sc, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: NSColor(srgbRed: 0.35, green: 0.45, blue: 0.75, alpha: 1), ending: NSColor(srgbRed: 0.75, green: 0.45, blue: 0.6, alpha: 1))!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 30)
    NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 220, y: 140, width: 900, height: 600), xRadius: 12, yRadius: 12).fill()
    for i in 0..<14 {
        ("Строка кода номер \(i + 1): let value = compute(\(i))" as NSString)  // i18n-ignore: тестовая картинка
            .draw(at: NSPoint(x: 260, y: 690 - i * 36), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 16, weight: .regular), .foregroundColor: NSColor.darkGray])
    }
    NSGraphicsContext.restoreGraphicsState()
    let screen = rep.cgImage!

    func save(_ v: NSView, _ name: String) {
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }
    let v = ShotView(frame: NSRect(x: 0, y: 0, width: W, height: H), image: screen)
    save(v, "1-start.png")
    v.sel = NSRect(x: 240, y: 380, width: 620, height: 300)
    v.layoutPanels(); save(v, "2-selected.png")
    v.tool = .arrow
    v.marks = [Mark(tool: .arrow, color: SHOT_COLORS[0].0, points: [NSPoint(x: 700, y: 430), NSPoint(x: 560, y: 560)]),
               Mark(tool: .rect, color: SHOT_COLORS[0].0, points: [NSPoint(x: 255, y: 540), NSPoint(x: 640, y: 590)]),
               Mark(tool: .marker, color: SHOT_COLORS[1].0, points: (0..<20).map { NSPoint(x: 260 + CGFloat($0) * 18, y: 476) }),
               Mark(tool: .text, color: SHOT_COLORS[0].0, points: [NSPoint(x: 690, y: 400)], text: "Вот тут ошибка")]  // i18n-ignore: тестовая картинка
    v.layoutPanels(); save(v, "3-drawn.png")
    v.sel = NSRect(x: 1000, y: 30, width: 420, height: 160)     // у правого нижнего края — панели должны уйти внутрь экрана
    v.marks = []; v.tool = nil
    v.layoutPanels(); save(v, "4-edge.png")
    v.sel = NSRect(x: 240, y: 380, width: 620, height: 300)
    v.marks = [Mark(tool: .arrow, color: SHOT_COLORS[0].0, points: [NSPoint(x: 700, y: 430), NSPoint(x: 560, y: 560)]),
               Mark(tool: .text, color: SHOT_COLORS[0].0, points: [NSPoint(x: 690, y: 400)], text: "Вот тут ошибка")]  // i18n-ignore: тестовая картинка
    if let out = v.render() {
        try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("5-result.png"))
        print("результат:", out.pixelsWide, "×", out.pixelsHigh, "px")  // i18n-ignore
        let img = NSImage(size: out.size); img.addRepresentation(out)
        let k = min(240 / img.size.width, 170 / img.size.height, 1)
        let t = ThumbView(frame: NSRect(x: 0, y: 0, width: (img.size.width * k).rounded(), height: (img.size.height * k).rounded()), file: URL(fileURLWithPath: "/tmp/x.png"), image: img)
        save(t, "6-thumb.png")
        t.hovered = true; save(t, "7-thumb-hover.png")
    }
}

/// Картинка и размер миниатюры: длинный снимок — его верх в рамке 240×170, а не узкая полоска
func thumbImage(_ img: NSImage) -> (NSImage, NSSize) {
    let maxW: CGFloat = 240, maxH: CGFloat = 170
    if img.size.height > img.size.width * 1.6, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        let k = maxW / img.size.width
        let hPt = min(img.size.height, maxH / k)
        let px = CGFloat(cg.height) / img.size.height
        if let top = cg.cropping(to: CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: hPt * px)) {
            let size = NSSize(width: maxW, height: (hPt * k).rounded())
            return (NSImage(cgImage: top, size: size), size)
        }
    }
    let k = min(maxW / img.size.width, maxH / img.size.height, 1)
    return (img, NSSize(width: max(90, (img.size.width * k).rounded()), height: max(60, (img.size.height * k).rounded())))
}
