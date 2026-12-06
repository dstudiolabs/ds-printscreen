// Знак DStudio: «D» с тремя полосками (поле 64×64, линия 4) — как на сайте:
//   <path d="M12 8h20c13.3 0 24 10.7 24 24S45.3 56 32 56H12V8z"/><path d="M12 22h20M12 32h26M12 42h20"/>
// Геометрия и «живые полоски» взяты из DStudioMenu/DictationHUD.swift (DMark): контур дорисовывается,
// полоски дышат волной. Здесь — SwiftUI-вид (статичный и анимированный) и картинки AppKit:
// значок строки меню (шаблон), значок программы 1024 px, фон окна .dmg.
import AppKit
import SwiftUI

enum DMark {
    static let k: CGFloat = 13.255
    /// контур «D» в поле 64×64 (ось Y вниз, как в SVG; знак симметричен — в AppKit годится и так)
    static func outline(in side: CGFloat, origin: CGPoint = .zero) -> CGPath {
        let s = side / 64
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * s, y: origin.y + y * s) }
        let path = CGMutablePath()
        path.move(to: p(12, 8)); path.addLine(to: p(32, 8))
        path.addCurve(to: p(56, 32), control1: p(32 + k, 8), control2: p(56, 32 - k))
        path.addCurve(to: p(32, 56), control1: p(56, 32 + k), control2: p(32 + k, 56))
        path.addLine(to: p(12, 56)); path.closeSubpath()
        return path
    }
    /// полоски: высота, обычный конец, самый длинный конец
    static let bars: [(y: CGFloat, end: CGFloat, max: CGFloat)] = [(22, 32, 43), (32, 38, 48), (42, 32, 43)]
    static let lineWidth: CGFloat = 4.4
}

/// Знак в SwiftUI. animated — контур дорисовывается при появлении, полоски «дышат» (как в диктовке).
struct DLogo: View {
    var size: CGFloat = 64
    var animated = false
    var color: Color = DS.accentInk
    /// 0…1 — насколько сильно двигаются полоски (1 — как «слушаю»)
    var energy: CGFloat = 0.55
    @State private var born = Date()
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        if animated && !reduce {
            TimelineView(.animation) { tl in canvas(t: tl.date.timeIntervalSince(born)) }
                .onAppear { born = Date() }
        } else {
            canvas(t: 100)
        }
    }

    private func canvas(t: Double) -> some View {
        Canvas { ctx, sz in
            let side = min(sz.width, sz.height)
            let o = CGPoint(x: (sz.width - side) / 2, y: (sz.height - side) / 2)
            let s = side / 64
            let style = StrokeStyle(lineWidth: DMark.lineWidth * s, lineCap: .round, lineJoin: .round)
            let open = animated ? easeInOut(min(1, t / 0.7)) : 1
            let outline = Path(DMark.outline(in: side, origin: o)).trimmedPath(from: 0, to: open)
            ctx.stroke(outline, with: .color(color), style: style)
            for (i, b) in DMark.bars.enumerated() {
                var len = b.end
                if animated {
                    let appear = min(1, max(0, (t - 0.35 - Double(i) * 0.08) / 0.3))
                    let wave = 0.5 + 0.5 * sin(t * (3.1 + Double(i) * 0.9) + Double(i) * 1.9)
                    let live = b.end + (b.max - b.end) * energy * CGFloat(wave) - 4 * energy * CGFloat(1 - wave)
                    len = 12 + (live - 12) * CGFloat(easeOut(appear))
                    if appear <= 0 { continue }
                }
                var p = Path()
                p.move(to: CGPoint(x: o.x + 12 * s, y: o.y + b.y * s))
                p.addLine(to: CGPoint(x: o.x + max(12.1, len) * s, y: o.y + b.y * s))
                ctx.stroke(p, with: .color(color), style: style)
            }
        }
        .frame(width: size, height: size)
    }
}

private func easeInOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
private func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }

/// Плашка программы: графитовый квадрат со знаком и значком программы в углу (как значок .app)
struct AppBadge: View {
    var symbol: String
    var size: CGFloat = 72
    var animated = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
                .fill(LinearGradient(colors: [Color(nsColor: NSColor(srgbRed: 0.15, green: 0.16, blue: 0.19, alpha: 1)), Color(nsColor: DSN.graphite)],
                                     startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: size * 0.235, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            DLogo(size: size * 0.66, animated: animated, color: DS.lime).offset(x: -size * 0.02)
            Image(systemName: symbol)
                .font(.system(size: size * 0.2, weight: .bold))
                .foregroundStyle(DS.onAccent)
                .frame(width: size * 0.36, height: size * 0.36)
                .background(Circle().fill(DS.lime))
                .overlay(Circle().strokeBorder(Color(nsColor: DSN.graphite), lineWidth: size * 0.035))
                .offset(x: size * 0.33, y: size * 0.33)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
    }
}

// MARK: картинки AppKit

enum LogoArt {
    /// Значок строки меню: шаблон (macOS сама красит под светлую/тёмную строку). symbol — свой значок вместо «D».
    static func menuIcon(symbol: String? = nil, size: CGFloat = 18) -> NSImage {
        if let s = symbol, let img = NSImage(systemSymbolName: s, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) {
            img.isTemplate = true
            return img
        }
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { r in
            drawMark(in: r.insetBy(dx: 1, dy: 1), color: .black, lineScale: 1.15)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Нарисовать знак в прямоугольнике (координаты с Y вниз — flipped-контекст)
    static func drawMark(in r: NSRect, color: NSColor, lineScale: CGFloat = 1) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let side = min(r.width, r.height)
        let o = CGPoint(x: r.midX - side / 2, y: r.midY - side / 2)
        let s = side / 64
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(DMark.lineWidth * s * lineScale)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.addPath(DMark.outline(in: side, origin: o)); ctx.strokePath()
        for b in DMark.bars {
            ctx.move(to: CGPoint(x: o.x + 12 * s, y: o.y + b.y * s))
            ctx.addLine(to: CGPoint(x: o.x + b.end * s, y: o.y + b.y * s))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Значок программы (квадрат 1024 по сетке macOS: тело 824 с полями 100)
    static func appIcon(symbol: String, px: Int = 1024) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 1024, height: 1024)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
        let ctx = g.cgContext
        ctx.translateBy(x: 0, y: 1024); ctx.scaleBy(x: 1, y: -1)
        let body = NSRect(x: 100, y: 100, width: 824, height: 824)
        // тень
        let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.35); sh.shadowBlurRadius = 24; sh.shadowOffset = NSSize(width: 0, height: -10)
        NSGraphicsContext.saveGraphicsState(); sh.set()
        let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
        NSColor(srgbRed: 0.08, green: 0.085, blue: 0.10, alpha: 1).setFill(); squircle.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState(); squircle.addClip()
        NSGradient(colors: [NSColor(srgbRed: 0.17, green: 0.18, blue: 0.21, alpha: 1), DSN.graphite])!.draw(in: body, angle: 90)
        // мягкое лаймовое свечение за знаком
        let glow = NSGradient(colors: [DSN.lime.withAlphaComponent(0.20), DSN.lime.withAlphaComponent(0)])!
        glow.draw(fromCenter: NSPoint(x: 470, y: 470), radius: 0, toCenter: NSPoint(x: 470, y: 470), radius: 420, options: [])
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.10).setStroke()
        let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183); rim.lineWidth = 4; rim.stroke()
        // знак
        drawMark(in: NSRect(x: 196, y: 196, width: 560, height: 560), color: DSN.lime, lineScale: 1.05)
        // кружок со значком программы
        let c = NSRect(x: 600, y: 600, width: 270, height: 270)
        DSN.graphite.setFill(); NSBezierPath(ovalIn: c.insetBy(dx: -18, dy: -18)).fill()
        DSN.lime.setFill(); NSBezierPath(ovalIn: c).fill()
        if let sym = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 128, weight: .bold).applying(.init(paletteColors: [DSN.onAccent]))) {
            let sz = sym.size
            let k = min(150 / sz.width, 150 / sz.height)
            let w = sz.width * k, h = sz.height * k
            sym.draw(in: NSRect(x: c.midX - w / 2, y: c.midY - h / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1,
                     respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Фон окна .dmg (660×400 точек, @2x): знак, название, стрелка «перетащите в Программы»
    static func dmgBackground(appName: String, tagline: String, scale: Int = 2) -> NSBitmapImageRep {
        let W = 660, H = 400
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W * scale, pixelsHigh: H * scale, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        let ctx = g.cgContext
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let all = NSRect(x: 0, y: 0, width: W, height: H)
        NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 1), DSN.graphite])!.draw(in: all, angle: -90)
        let glow = NSGradient(colors: [DSN.lime.withAlphaComponent(0.10), DSN.lime.withAlphaComponent(0)])!
        glow.draw(fromCenter: NSPoint(x: 330, y: 230), radius: 0, toCenter: NSPoint(x: 330, y: 230), radius: 300, options: [])
        // тонкая сетка точек
        NSColor.white.withAlphaComponent(0.04).setFill()
        for x in stride(from: 10, to: W, by: 22) { for y in stride(from: 10, to: H, by: 22) { NSBezierPath(ovalIn: NSRect(x: CGFloat(x), y: CGFloat(y), width: 1.6, height: 1.6)).fill() } }
        // шапка
        drawMark(in: NSRect(x: 32, y: 26, width: 30, height: 30), color: DSN.lime)
        let head: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 17, weight: .bold), .foregroundColor: NSColor.white]
        (appName as NSString).draw(at: NSPoint(x: 72, y: 26), withAttributes: head)
        let sub: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.white.withAlphaComponent(0.6)]
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byWordWrapping
        var sub2 = sub; sub2[.paragraphStyle] = ps
        (tagline as NSString).draw(with: NSRect(x: 72, y: 48, width: 540, height: 34), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: sub2)
        // стрелка между значками (значки ставит Finder: программа x=170, Программы x=490, y=210)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 262, y: 210)); arrow.curve(to: NSPoint(x: 396, y: 210), controlPoint1: NSPoint(x: 300, y: 184), controlPoint2: NSPoint(x: 358, y: 184))
        arrow.lineWidth = 4; arrow.lineCapStyle = .round
        let dash: [CGFloat] = [2, 10]; arrow.setLineDash(dash, count: 2, phase: 0)
        DSN.lime.withAlphaComponent(0.9).setStroke(); arrow.stroke()
        let head2 = NSBezierPath()
        head2.move(to: NSPoint(x: 384, y: 198)); head2.line(to: NSPoint(x: 400, y: 211)); head2.line(to: NSPoint(x: 383, y: 222))
        head2.lineWidth = 4; head2.lineCapStyle = .round; head2.lineJoinStyle = .round; head2.stroke()
        // подпись
        let hint = L("dmg.hint")
        let ha: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white.withAlphaComponent(0.85)]
        let hs = (hint as NSString).size(withAttributes: ha)
        (hint as NSString).draw(at: NSPoint(x: (CGFloat(W) - hs.width) / 2, y: 318), withAttributes: ha)
        let foot = L("dmg.foot")
        let fa: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: DSN.lime.withAlphaComponent(0.75)]
        let fs = (foot as NSString).size(withAttributes: fa)
        (foot as NSString).draw(at: NSPoint(x: (CGFloat(W) - fs.width) / 2, y: 362), withAttributes: fa)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
