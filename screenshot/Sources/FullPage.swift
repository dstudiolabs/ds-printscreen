// Перенесено из «Помощника DStudio» (DStudioMenu/FullPage.swift) скриптом port-fullpage.py; строки — из словарей.
// «Снимок всей страницы» (11.12.2026): клик по окну на экране ⇧⌘9 или ⇧⌘8 — вся страница активной вкладки браузера
// с прокруткой (как GoFullPage), в других программах — всё окно.
//
// Как снимается страница: AppleScript → JavaScript в активной вкладке НУЖНОГО окна (Chrome/Arc: `execute`, Safari:
// `do JavaScript`). Скрипт находит, что прокручивается (документ или самый большой прокручиваемый блок — Gmail,
// Telegram Web), шагаем по высоте видимой области, после шага пауза (ленивые картинки), снимаем окно ScreenCaptureKit'ом
// (только это окно — другие окна поверх не мешают), режем область содержимого и склеиваем по реальной позиции прокрутки.
// После первого кадра fixed/sticky элементы скрываются (шапки не повторяются), в конце всё возвращается на место.
// Фокус не трогаем: ни activate браузера, ни set index, ни клавиш.
import AppKit
import Carbon
import ScreenCaptureKit

let PAGE_MAX_PX = 25_000            // предел высоты склейки в пикселях (Retina): дальше — обрезаем и говорим об этом
let PART_MAX_PT: CGFloat = 2_000    // части для Claude — не выше ~2 экранов (в точках)
/// проверка (хук fullpage): окно рисования создаётся позади всех, без фокуса
var EDITOR_BEHIND = false
let PAGE_STEP_PAUSE: UInt64 = 350   // мс после прокрутки: ленивые картинки, анимации появления

// MARK: окна на экране

enum Browser: Equatable {
    case chromium(String)            // bundle id: Google Chrome, Arc — словарь AppleScript как у Chrome
    case safari
    init?(bundle: String) {
        switch bundle {
        case "com.google.Chrome", "company.thebrowser.Browser": self = .chromium(bundle)
        case "com.apple.Safari": self = .safari
        default: return nil          // Chrome for Testing (агенты) и прочее — снимок окна
        }
    }
    var bundle: String { if case .chromium(let b) = self { return b }; return "com.apple.Safari" }
    var name: String { switch self { case .safari: return "Safari"; case .chromium(let b): return b == "company.thebrowser.Browser" ? "Arc" : "Chrome" } }
}

struct PickWindow {
    let id: CGWindowID
    let frame: CGRect            // глобальные координаты CG (начало — левый верхний угол главного экрана)
    let pid: pid_t
    let bundle: String
    let app: String
    let title: String
    var browser: Browser? { Browser(bundle: bundle) }
    /// рамка в координатах Cocoa (начало — левый нижний угол главного экрана)
    var cocoaFrame: NSRect {
        let ph = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: frame.minX, y: ph - frame.maxY, width: frame.width, height: frame.height)
    }
}

/// Обычные окна на экране сверху вниз (как их видит человек), без наших
func pickableWindows() -> [PickWindow] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
    let me = getpid()
    var out: [PickWindow] = []
    for w in list {
        guard (w[kCGWindowLayer as String] as? Int) == 0,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
              let num = w[kCGWindowNumber as String] as? CGWindowID,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let r = CGRect(dictionaryRepresentation: b), r.width >= 60, r.height >= 40,
              (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
        let app = NSRunningApplication(processIdentifier: pid)
        out.append(PickWindow(id: num, frame: r, pid: pid, bundle: app?.bundleIdentifier ?? "",
                              app: app?.localizedName ?? (w[kCGWindowOwnerName as String] as? String ?? ""),
                              title: w[kCGWindowName as String] as? String ?? ""))
    }
    return out
}

// MARK: AppleScript → JavaScript в нужном окне браузера

enum PageError: Error {
    case automationDenied(String)    // macOS не разрешила управлять браузером
    case jsOff(String)               // в браузере выключено «Разрешить JavaScript из Apple Events»
    case noWindow
    case notAPage                    // служебная страница (chrome://, пустая вкладка) — JS там не работает
    case other(String)

    /// Понятный текст уведомления
    @MainActor
    func advice(_ b: Browser) -> String {
        switch self {
        case .automationDenied(let app): return L("page.err.automation", Kit.shared.name, app)
        case .jsOff: return b == .safari ? L("page.err.jsoff.safari") : L("page.err.jsoff.chrome", b.name)
        case .noWindow: return L("page.err.nowindow")
        case .notAPage: return L("page.err.notpage")
        case .other(let m): return L("page.err.other", m)
        }
    }
}

final class BrowserScript {
    static let queue = DispatchQueue(label: "ua.dstudio.fullpage.applescript")
    let browser: Browser
    let winID: String                // id окна в AppleScript — сравниваем строкой (у Chrome id больше целого AppleScript)

    init(browser: Browser, winID: String) { self.browser = browser; self.winID = winID }

    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

    /// Выполнить AppleScript на своей очереди (не на главном потоке)
    static func run(_ src: String) async -> Result<String, PageError> {
        await withCheckedContinuation { cont in
            queue.async {
                var err: NSDictionary?
                let r = NSAppleScript(source: src)?.executeAndReturnError(&err)
                if let e = err {
                    let code = e[NSAppleScript.errorNumber] as? Int ?? 0
                    let msg = e[NSAppleScript.errorMessage] as? String ?? "AppleScript \(code)"
                    if code == -1743 || code == -10004 { cont.resume(returning: .failure(.automationDenied(""))); return }
                    let low = msg.lowercased()
                    if low.contains("javascript") || low.contains("apple event") || low.contains("applescript") {
                        cont.resume(returning: .failure(.jsOff(msg))); return
                    }
                    cont.resume(returning: .failure(.other(msg))); return
                }
                cont.resume(returning: .success(r?.stringValue ?? ""))
            }
        }
    }

    /// Найти окно браузера по рамке окна на экране; не нашли — переднее окно
    static func find(_ b: Browser, frame: CGRect?) async -> Result<BrowserScript, PageError> {
        let src = """
        tell application id "\(b.bundle)"
          set out to ""
          repeat with w in windows
            try
              set b to bounds of w
              set out to out & (id of w as string) & "|" & (item 1 of b) & "," & (item 2 of b) & "," & (item 3 of b) & "," & (item 4 of b) & linefeed
            on error
              try
                set out to out & (id of w as string) & "|" & linefeed
              end try
            end try
          end repeat
          return out
        end tell
        """
        switch await run(src) {
        case .failure(.automationDenied): return .failure(.automationDenied(b.name))
        case .failure(let e): return .failure(e)
        case .success(let s):
            var best: (String, CGFloat)?
            for line in s.split(separator: "\n") {
                let parts = line.split(separator: "|", omittingEmptySubsequences: false)
                guard let id = parts.first.map(String.init), !id.isEmpty else { continue }
                if best == nil { best = (id, .greatestFiniteMagnitude) }       // первое окно = переднее
                guard let f = frame, parts.count > 1 else { continue }
                let n = parts[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard n.count == 4 else { continue }
                let d = abs(CGFloat(n[0]) - f.minX) + abs(CGFloat(n[1]) - f.minY) + abs(CGFloat(n[2]) - f.maxX) + abs(CGFloat(n[3]) - f.maxY)
                if d < best!.1 { best = (id, d) }
            }
            guard let w = best else { return .failure(.noWindow) }
            return .success(BrowserScript(browser: b, winID: w.0))
        }
    }

    func js(_ code: String) async -> Result<String, PageError> {
        let c = BrowserScript.esc(code)
        let call: String
        switch browser {
        case .chromium: call = "return (execute active tab of w javascript \"\(c)\")"
        case .safari: call = "return (do JavaScript \"\(c)\" in current tab of w)"
        }
        let src = """
        tell application id "\(browser.bundle)"
          repeat with w in windows
            if (id of w as string) is "\(winID)" then
              \(call)
            end if
          end repeat
          return "DSFP-NOWINDOW"
        end tell
        """
        let r = await BrowserScript.run(src)
        if case .failure(.automationDenied) = r { return .failure(.automationDenied(browser.name)) }
        if case .success("DSFP-NOWINDOW") = r { return .failure(.noWindow) }
        return r
    }
}

/// Скрипт страницы: init / to(y) / hide(first) / restore. Без комментариев // — уходит одной строкой.
let FULLPAGE_JS = """
(function(){
if(window.__dsfp&&window.__dsfp.v===2){return 'ok';}
var S={v:2,hidden:[],el:null,saved:null};
var SE=function(){return document.scrollingElement||document.documentElement;};
function canScroll(e){var o=getComputedStyle(e).overflowY;return o==='auto'||o==='scroll'||o==='overlay';}
function big(){var best=null,area=0,all=document.querySelectorAll('*'),se=SE();
for(var i=0;i<all.length;i++){var e=all[i];if(e===se||e===document.documentElement)continue;
if(e.scrollHeight<=e.clientHeight+40||e.clientHeight<innerHeight*0.3||e.clientWidth<innerWidth*0.3)continue;if(!canScroll(e))continue;
var a=e.clientWidth*e.clientHeight;if(a>area){area=a;best=e;}}return best;}
function region(){if(!S.el){var de=document.documentElement;
return {x:0,y:0,w:Math.min(innerWidth,de.clientWidth||innerWidth),h:Math.min(innerHeight,de.clientHeight||innerHeight)};}
var r=S.el.getBoundingClientRect(),x=Math.max(0,r.left+S.el.clientLeft),y=Math.max(0,r.top+S.el.clientTop);
return {x:x,y:y,w:Math.min(S.el.clientWidth,innerWidth-x),h:Math.min(S.el.clientHeight,innerHeight-y)};}
S.pos=function(){var se=SE();return JSON.stringify({pos:S.el?S.el.scrollTop:(scrollY||se.scrollTop),total:S.el?S.el.scrollHeight:se.scrollHeight});};
S.init=function(){var se=SE(),hs=getComputedStyle(document.documentElement).overflowY,bs=document.body?getComputedStyle(document.body).overflowY:'';
var docOk=se.scrollHeight>innerHeight+4&&hs!=='hidden'&&!(bs==='hidden'&&se===document.body);
S.el=docOk?null:big();
var de=document.documentElement,bd=document.body;
if(!S.saved)S.saved={x:scrollX,y:scrollY,et:S.el?S.el.scrollTop:0,
hb:[de.style.getPropertyValue('scroll-behavior'),de.style.getPropertyPriority('scroll-behavior')],
bb:bd?[bd.style.getPropertyValue('scroll-behavior'),bd.style.getPropertyPriority('scroll-behavior')]:null,
eb:S.el?[S.el.style.getPropertyValue('scroll-behavior'),S.el.style.getPropertyPriority('scroll-behavior')]:null};
de.style.setProperty('scroll-behavior','auto','important');if(bd)bd.style.setProperty('scroll-behavior','auto','important');
if(S.el)S.el.style.setProperty('scroll-behavior','auto','important');
var st=document.getElementById('__dsfp_sb')||document.createElement('style');st.id='__dsfp_sb';st.textContent='html,body{scrollbar-width:none!important}html::-webkit-scrollbar,body::-webkit-scrollbar{display:none!important}'+(S.el?'':'');
if(S.el){S.el.setAttribute('data-dsfp','1');st.textContent+='[data-dsfp]{scrollbar-width:none!important}[data-dsfp]::-webkit-scrollbar{display:none!important}';}
(document.head||document.documentElement).appendChild(st);
var g=region();
return JSON.stringify({mode:S.el?'el':'doc',x:g.x,y:g.y,w:g.w,h:g.h,iw:innerWidth,ih:innerHeight,dpr:devicePixelRatio,
total:S.el?S.el.scrollHeight:se.scrollHeight,pos:S.el?S.el.scrollTop:scrollY});};
S.to=function(y){if(S.el){S.el.scrollTop=y;}else{window.scrollTo(0,y);}return S.pos();};
var PP=['position','top','bottom','left','right','visibility','opacity'];
function keep(e){var o=[e];for(var j=0;j<PP.length;j++)o.push([e.style.getPropertyValue(PP[j]),e.style.getPropertyPriority(PP[j])]);e.__dsfpH=1;S.hidden.push(o);}
S.tall=[];
function opaque(x){var cs=getComputedStyle(x);if(cs.backgroundImage&&cs.backgroundImage!=='none')return true;var b=cs.backgroundColor;if(b.indexOf('rgb')<0)return false;var v=b.split(/[^0-9.]+/).filter(Boolean);return v.length<4||parseFloat(v[3])>0.5;}
function bgHost(e,h){if(opaque(e))return e;var d=e.querySelectorAll('*');for(var i=0;i<d.length&&i<400;i++){var x=d[i];if(x.getBoundingClientRect().height>=h*0.8&&opaque(x))return x;}return null;}
S.hide=function(first){var g=region(),all=document.querySelectorAll('body *');
for(var i=0;i<all.length;i++){var e=all[i];if(e.__dsfpH)continue;var cs=getComputedStyle(e),p=cs.position;
var op=e.offsetParent;var over=S.el&&p==='absolute'&&!e.contains(S.el)&&!(op&&(op===S.el||S.el.contains(op)));
if(p!=='fixed'&&p!=='sticky'&&!over)continue;if(cs.display==='none')continue;
if(S.el&&e.contains(S.el))continue;
var r=e.getBoundingClientRect();if(r.width<1||r.height<1)continue;
if(r.height>=innerHeight*0.8){if(r.width>=innerWidth*0.9||first)continue;
e.__dsfpH=1;S.tall.push(e);var host=bgHost(e,r.height)||e;if(host){for(var c=0;c<host.children.length;c++){var ch=host.children[c];if(ch.__dsfpH)continue;keep(ch);ch.style.setProperty('visibility','hidden','important');ch.style.setProperty('opacity','0','important');}}continue;}
if(p==='sticky'&&!(S.el&&!S.el.contains(e))){keep(e);e.style.setProperty('position','relative','important');
for(var k=1;k<5;k++)e.style.setProperty(PP[k],'auto','important');continue;}
if(cs.visibility==='hidden')continue;
if(r.right<g.x||r.left>g.x+g.w||r.bottom<g.y||r.top>g.y+g.h)continue;
if(first&&r.top<g.y+g.h*0.5)continue;
keep(e);e.style.setProperty('visibility','hidden','important');e.style.setProperty('opacity','0','important');}
return S.pos();};
S.mark=function(on){var ids=['__dsfp_m1','__dsfp_m2'];for(var i=0;i<2;i++){var o=document.getElementById(ids[i]);if(o)o.remove();}
if(!on)return 'ok';var g=region();for(var i=0;i<2;i++){var m=document.createElement('div');m.id=ids[i];
m.style.cssText='position:fixed!important;z-index:2147483647!important;pointer-events:none!important;margin:0!important;border:0!important;padding:0!important;background:#ff00fe!important;height:4px!important;left:'+g.x+'px!important;width:'+g.w+'px!important;top:'+(i?g.y+g.h-4:g.y)+'px!important';
document.documentElement.appendChild(m);}return 'ok';};
S.restore=function(){S.mark(false);for(var i=0;i<S.hidden.length;i++){var h=S.hidden[i];for(var j=0;j<PP.length;j++)h[0].style.setProperty(PP[j],h[j+1][0],h[j+1][1]);try{delete h[0].__dsfpH;}catch(x){h[0].__dsfpH=0;}}
S.hidden=[];for(var t=0;t<S.tall.length;t++){try{delete S.tall[t].__dsfpH;}catch(x){S.tall[t].__dsfpH=0;}}S.tall=[];var de=document.documentElement,bd=document.body,sv=S.saved;
if(sv){if(S.el){S.el.scrollTop=sv.et;}else{window.scrollTo(sv.x,sv.y);}
de.style.setProperty('scroll-behavior',sv.hb[0],sv.hb[1]);if(bd&&sv.bb)bd.style.setProperty('scroll-behavior',sv.bb[0],sv.bb[1]);
if(S.el&&sv.eb)S.el.style.setProperty('scroll-behavior',sv.eb[0],sv.eb[1]);}
var sb=document.getElementById('__dsfp_sb');if(sb)sb.remove();if(S.el)S.el.removeAttribute('data-dsfp');
delete window.__dsfp;return 'ok';};
window.__dsfp=S;return 'ok';
})()
""".replacingOccurrences(of: "\n", with: "")

// MARK: снимок окна ScreenCaptureKit'ом (окно целиком, без тени; другие окна поверх не мешают)

@MainActor
func scWindow(_ id: CGWindowID) async throws -> SCWindow {
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    guard let w = content.windows.first(where: { $0.windowID == id }) else { throw PageError.noWindow }
    return w
}

@MainActor
func grabWindow(_ w: SCWindow) async throws -> CGImage {
    let f = SCContentFilter(desktopIndependentWindow: w)
    let s = CGFloat(f.pointPixelScale)
    let cfg = SCStreamConfiguration()
    cfg.width = Int((f.contentRect.width * s).rounded()); cfg.height = Int((f.contentRect.height * s).rounded())
    cfg.ignoreShadowsSingleWindow = true
    cfg.showsCursor = false
    cfg.captureResolution = .best
    return try await SCScreenshotManager.captureImage(contentFilter: f, configuration: cfg)
}

// MARK: вся страница

struct PageShot {
    let image: CGImage
    let size: NSSize          // в точках
    let truncated: Bool       // упёрлись в PAGE_MAX_PX
    let stopped: Bool         // Esc — сохранено снятое
    let frames: Int
    let inner: Bool           // прокручивался блок внутри страницы, а не документ
    var seams: [Double] = []  // проверка швов: средняя разница пикселей в нахлёсте соседних кадров (0 — совпали)
}

private struct PageInfo: Decodable { let mode: String; let x, y, w, h, iw, ih, dpr, total, pos: Double }
private struct PagePos: Decodable { let pos, total: Double }

final class FullPageCapture {
    let window: PickWindow
    let browser: Browser
    var cancelled = false
    var progress: (Int, Int) -> Void = { _, _ in }

    init(window: PickWindow, browser: Browser) { self.window = window; self.browser = browser }

    private func decode<T: Decodable>(_ r: Result<String, PageError>, _ t: T.Type) throws -> T {
        switch r {
        case .failure(let e): throw e
        case .success(let s):
            guard let d = s.data(using: .utf8), let v = try? JSONDecoder().decode(T.self, from: d) else { throw PageError.notAPage }
            return v
        }
    }
    private func sleep(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }

    @MainActor
    func run() async throws -> PageShot {
        let script: BrowserScript
        switch await BrowserScript.find(browser, frame: window.frame) {
        case .failure(let e): throw e
        case .success(let s): script = s
        }
        let installed = await script.js(FULLPAGE_JS)
        if case .failure(let e) = installed { throw e }
        if case .success(let s) = installed, s != "ok" { throw PageError.notAPage }
        // окно только что было закрыто нашим экраном выбора: дать Chrome показать вкладку (до 1,2 с)
        for _ in 0..<6 {
            if case .success("visible") = await script.js("document.visibilityState") { break }
            await sleep(200)
        }
        var info = try decode(await script.js("window.__dsfp.init()"), PageInfo.self)
        let sw = try await scWindow(window.id)
        var restored = false
        func restore() async { if !restored { restored = true; _ = await script.js("window.__dsfp&&window.__dsfp.restore()") } }

        do {
            // область содержимого в точках окна: вьюпорт прижат к низу окна (над ним — вкладки и адрес)
            let screenScale = NSScreen.screens.first(where: { $0.frame.intersects(window.cocoaFrame) })?.backingScaleFactor ?? 2
            // где на самом деле область страницы в кадре окна: две лиловые полоски (верх и низ вьюпорта), ищем их по пикселям.
            // 11.12: Chrome сразу после того, как окно было закрыто экраном выбора, отдавал innerHeight = высоте ВСЕГО окна —
            // в склейку попадала шапка браузера. Поэтому метки обязаны совпасть с innerHeight, иначе ждём и спрашиваем заново.
            var probe: CGImage
            var cropPx = CGRect.zero
            var how = "computed"
            var computedPt = CGRect.zero
            var attempt = 0
            while true {
                let zoom = CGFloat(info.dpr) / screenScale                 // масштаб страницы (⌘+ / ⌘−)
                let contentTop = window.frame.height - CGFloat(info.ih) * zoom
                computedPt = CGRect(x: CGFloat(info.x) * zoom, y: contentTop + CGFloat(info.y) * zoom,
                                    width: CGFloat(info.w) * zoom, height: CGFloat(info.h) * zoom)
                _ = await script.js("window.__dsfp.mark(true)")
                await sleep(180)
                probe = try await grabWindow(sw)
                _ = await script.js("window.__dsfp.mark(false)")
                let k = CGFloat(probe.width) / window.frame.width
                cropPx = computedPt.applying(CGAffineTransform(scaleX: k, y: k)).integral
                how = "computed"
                if let m = findMarkers(probe) {
                    let pxPerCss = m.width / CGFloat(info.w)
                    let agree = abs(m.height / pxPerCss - CGFloat(info.h)) <= 3 && contentTop >= -1
                    if agree { cropPx = m; how = "markers"; break }
                    how = "markers disagree (\(Int(m.height / pxPerCss)) vs \(Int(info.h)))"
                    if attempt >= 4 { cropPx = m; break }
                } else {
                    how = "no markers"
                    if attempt >= 4 { break }
                }
                fullPageLog("attempt \(attempt + 1): \(how), viewport \(Int(info.iw))x\(Int(info.ih)), window h \(Int(window.frame.height))")
                attempt += 1
                await sleep(300)
                info = try decode(await script.js("window.__dsfp.init()"), PageInfo.self)
            }
            let kProbe = CGFloat(probe.width) / window.frame.width
            cropPx = cropPx.intersection(CGRect(x: 0, y: 0, width: probe.width, height: probe.height))
            fullPageLog("window \(window.bundle) \(Int(window.frame.width))x\(Int(window.frame.height)) · viewport \(Int(info.iw))x\(Int(info.ih)) dpr \(info.dpr) screen x\(screenScale) · computed \(computedPt.integral) · frame \(probe.width)x\(probe.height) · region \(cropPx) by \(how) · mode \(info.mode) · total \(Int(info.total))")
            await sleep(120)                                            // полоски исчезли с экрана
            // высота шага в CSS-пикселях — по найденной области (ширина вьюпорта в JS надёжна, высота — не всегда)
            let pxPerCssW = Double(cropPx.width) / max(info.w, 1)
            let view = how == "markers" ? info.h : Double(cropPx.height) / pxPerCssW
            let zoom = pxPerCssW / Double(kProbe)
            // низ окна скруглён (углы прозрачные): шагаем с нахлёстом — следующий кадр закрывает углы предыдущего
            let cut = min(28 / zoom, view / 4)
            let step = view - cut
            var total = info.total
            var frames: [(pos: Double, img: CGImage)] = []
            var truncated = false

            func shoot(_ pos: Double) async throws {
                let img = try await grabWindow(sw)
                guard img.width == probe.width, img.height == probe.height, let part = img.cropping(to: cropPx) else { throw PageError.other("crop") }
                frames.append((pos, part))
            }
            let estimate = { max(1, Int(ceil((min(total, Double(PAGE_MAX_PX) / info.dpr) - cut) / max(step, 1)))) }

            if total <= view + 2 {
                try await shoot(info.pos)                               // не прокручивается — видимая часть
            } else {
                // разогрев: быстро проехать страницу — анимации появления доиграют, ленивые блоки подгрузятся, вёрстка устоится
                // (11.12: на dstudio.com.ua карточки у нижнего края кадра оставались полупрозрачными, а сдвиг вёрстки съедал кусок)
                var y = 0.0, warm = 0
                let limit = min(total, Double(PAGE_MAX_PX) / max(info.dpr, 1) + view)
                while y < limit && !cancelled && warm < 80 {
                    y += view * 0.9; warm += 1
                    if let q = try? decode(await script.js("window.__dsfp.to(\(Int(y)))"), PagePos.self) { total = max(total, q.total) }
                    await sleep(110)
                }
                _ = await script.js("window.__dsfp.to(0)")
                await sleep(PAGE_STEP_PAUSE + 250)
                var p = try decode(await script.js("window.__dsfp.hide(true)"), PagePos.self)   // плавающие внизу — сразу
                await sleep(120)
                progress(1, estimate())
                try await shoot(p.pos)
                p = try decode(await script.js("window.__dsfp.hide(false)"), PagePos.self)      // шапки и прочее — после 1-го кадра
                total = p.total
                var last = frames[0].pos
                while !cancelled {
                    if last + view >= total - 1 { break }
                    if (last + view - frames[0].pos) * info.dpr >= Double(PAGE_MAX_PX) { truncated = true; break }
                    let target = min(last + step, total - view)
                    _ = await script.js("window.__dsfp.to(\(Int(target.rounded())))")
                    await sleep(PAGE_STEP_PAUSE)
                    if cancelled { break }
                    let q = try decode(await script.js("window.__dsfp.hide(false)"), PagePos.self)
                    await sleep(80)
                    if q.pos <= last + 0.5 { break }                     // дальше не едет
                    total = max(total, q.total)                          // ленивая подгрузка удлинила страницу
                    progress(frames.count + 1, max(estimate(), frames.count + 1))
                    try await shoot(q.pos)
                    last = q.pos
                }
            }
            await restore()

            // склейка: каждый кадр на своё место по реальной прокрутке; поздний кадр перекрывает ранний
            let base = frames[0].pos
            let fh = frames[0].img.height, fw = frames[0].img.width
            let pxPerCss = Double(fh) / view
            let covered = Int(((frames.last!.pos - base) * pxPerCss).rounded()) + fh
            let H = min(covered, PAGE_MAX_PX)
            if covered > PAGE_MAX_PX { truncated = true }
            guard let ctx = CGContext(data: nil, width: fw, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: frames[0].img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw PageError.other("memory") }
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: fw, height: H))
            for (i, f) in frames.enumerated() {
                let off = Int(((f.pos - base) * pxPerCss).rounded())
                if i == frames.count - 1 {
                    // у последнего кадра углы закрыть нечем — подкладываем растянутую строку пикселей над ними
                    let cutPx = Int((cut * pxPerCss).rounded()) + 1
                    if let row = f.img.cropping(to: CGRect(x: 0, y: max(0, f.img.height - cutPx - 1), width: f.img.width, height: 1)) {
                        ctx.draw(row, in: CGRect(x: 0, y: H - off - f.img.height, width: f.img.width, height: cutPx))
                    }
                }
                ctx.draw(f.img, in: CGRect(x: 0, y: H - off - f.img.height, width: f.img.width, height: f.img.height))
            }
            guard let out = ctx.makeImage() else { throw PageError.other("stitch") }
            let k = kProbe                                              // пикселей на точку
            var shot = PageShot(image: out, size: NSSize(width: CGFloat(fw) / k, height: CGFloat(H) / k),
                                truncated: truncated, stopped: cancelled, frames: frames.count, inner: info.mode == "el")
            for i in 1..<max(1, frames.count) {
                // весь нахлёст (углы окна — по краям, а сравниваем середину 80% ширины); 1 px с краёв — на округление
                let ov = min(Int(((frames[i - 1].pos + view - frames[i].pos) * pxPerCss).rounded()), frames[i].img.height)
                if ov > 8 { shot.seams.append(seamDiff(frames[i - 1].img, frames[i].img, overlap: ov, skipBottom: 0)) }
            }
            if !shot.seams.isEmpty { fullPageLog("seams " + shot.seams.map { String(format: "%.1f", $0) }.joined(separator: " ")) }
            return shot
        } catch {
            await restore()
            throw error
        }
    }
}

// MARK: индикатор «Снимаю страницу… Esc — стоп» (не активирует нас, в снимок не попадает — снимаем только окно браузера)

final class PageIndicator {
    let panel: ThumbPanel
    let label = NSTextField(labelWithString: "")
    var onStop: () -> Void = {}

    init(near w: PickWindow) {
        let size = NSSize(width: 400, height: 44)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(w.cocoaFrame) }) ?? NSScreen.main!
        let vf = screen.visibleFrame
        let r = NSRect(x: vf.maxX - size.width - 20, y: vf.minY + 20, width: size.width, height: size.height)
        panel = ThumbPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.contentView = makeView(size)
        set(1, 1)
    }
    func makeView(_ size: NSSize) -> NSView {
        let v = shotPanel(); v.frame = NSRect(origin: .zero, size: size); v.layer?.cornerRadius = size.height / 2
        let spin = NSProgressIndicator(frame: NSRect(x: 14, y: (size.height - 16) / 2, width: 16, height: 16))
        spin.style = .spinning; spin.controlSize = .small; spin.appearance = NSAppearance(named: .darkAqua); spin.startAnimation(nil)
        v.addSubview(spin)
        label.frame = NSRect(x: 38, y: (size.height - 18) / 2, width: size.width - 38 - 84, height: 18)
        label.font = .systemFont(ofSize: 13, weight: .semibold); label.textColor = .white; label.lineBreakMode = .byTruncatingTail
        v.addSubview(label)
        let stop = ShotButton(symbol: "stop.fill", title: L("page.stop"), hint: L("page.stop.hint"), target: self, action: #selector(stopNow))
        stop.frame = NSRect(x: size.width - 80, y: (size.height - 30) / 2, width: 72, height: 30)
        stop.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        v.addSubview(stop)
        return v
    }
    func set(_ n: Int, _ of: Int) {
        label.stringValue = of > 1 ? L("page.progress", "\(n)", "\(of)") : L("page.progress.start")
        label.toolTip = L("page.stop.hint")
    }
    func show() { panel.orderFrontRegardless() }
    func close() { panel.orderOut(nil) }
    @objc func stopNow() { label.stringValue = L("page.stopping"); onStop() }
}

// MARK: части для Claude

/// Режем высокий снимок на куски ≤ PART_MAX_PT точек (поровну); короткий — пусто
func shotParts(_ rep: NSBitmapImageRep) -> [NSBitmapImageRep] {
    let h = rep.size.height
    guard h > PART_MAX_PT * 1.05, let cg = rep.cgImage else { return [] }
    let n = Int(ceil(h / PART_MAX_PT))
    let pxPerPt = CGFloat(rep.pixelsHigh) / h
    let partPx = Int(ceil(CGFloat(rep.pixelsHigh) / CGFloat(n)))
    var out: [NSBitmapImageRep] = []
    for i in 0..<n {
        let y0 = i * partPx, hh = min(partPx, rep.pixelsHigh - y0)
        guard hh > 0, let c = cg.cropping(to: CGRect(x: 0, y: y0, width: rep.pixelsWide, height: hh)) else { continue }
        let r = NSBitmapImageRep(cgImage: c)
        r.size = NSSize(width: rep.size.width, height: CGFloat(hh) / pxPerPt)
        out.append(r)
    }
    return out
}

// MARK: окно рисования для готовой картинки (вся страница или окно): прокрутка, щипок — масштаб

extension ShotSession {
    func showEditor(image: CGImage, size: NSSize, note: String, near: NSRect?) {
        previous = NSWorkspace.shared.frontmostApplication
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { near.map($0.frame.intersects) ?? false })
            ?? NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main!
        let w = ShotWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isOpaque = false; w.backgroundColor = NSColor.black.withAlphaComponent(0.82); w.hasShadow = false; w.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        w.contentView = root
        let v = editorLayout(root: root, screen: screen, image: image, size: size, note: note)
        w.setFrame(screen.frame, display: false)
        windows.append(w)
        if EDITOR_BEHIND { w.level = .normal; w.orderBack(nil); active = v; return }   // проверка: обычный уровень и позади всех (уровень screenSaver + orderBack всё равно ВЫШЕ всех окон)    // проверка: окно позади, без фокуса
        w.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(v)
        active = v
    }

    /// Раскладка окна рисования; возвращает вид с картинкой
    @discardableResult
    func editorLayout(root: NSView, screen: NSScreen, image: CGImage, size: NSSize, note: String) -> ShotView {
        let v = ShotView(frame: NSRect(origin: .zero, size: size), image: image)
        v.session = self
        v.editor = true
        v.sel = v.bounds
        v.tools.removeFromSuperview(); v.actions.removeFromSuperview()
        v.layoutPanels()

        var vf = screen.visibleFrame; vf.origin.x -= screen.frame.minX; vf.origin.y -= screen.frame.minY
        let topPad: CGFloat = 60, bottomPad: CGFloat = 16 + v.actions.frame.height + 14, side: CGFloat = 24 + v.tools.frame.width + 12
        let avail = NSRect(x: vf.minX + side, y: vf.minY + bottomPad, width: vf.width - side * 2, height: vf.height - topPad - bottomPad)
        let mag = min(1, avail.width / size.width)
        let svSize = NSSize(width: min(size.width * mag, avail.width), height: min(size.height * mag, avail.height))
        let sv = NSScrollView(frame: NSRect(x: avail.midX - svSize.width / 2, y: avail.maxY - svSize.height, width: svSize.width, height: svSize.height))
        sv.hasVerticalScroller = size.height * mag > svSize.height + 1
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = false
        sv.scrollerStyle = .overlay
        sv.drawsBackground = true; sv.backgroundColor = NSColor(white: 0.12, alpha: 1)
        sv.allowsMagnification = true
        sv.minMagnification = min(0.1, mag); sv.maxMagnification = 4
        sv.documentView = v
        sv.magnification = mag
        sv.wantsLayer = true; sv.layer?.cornerRadius = 6; sv.layer?.masksToBounds = true
        root.addSubview(sv)
        // к началу страницы (вид не перевёрнут — верх это максимальный y)
        let clip = sv.contentView
        clip.scroll(to: NSPoint(x: 0, y: max(0, v.bounds.height - clip.bounds.height)))
        sv.reflectScrolledClipView(clip)

        root.addSubview(v.tools); root.addSubview(v.actions)
        v.tools.frame.origin = NSPoint(x: sv.frame.maxX + 12, y: sv.frame.maxY - v.tools.frame.height)
        v.actions.frame.origin = NSPoint(x: max(vf.minX + 8, sv.frame.maxX - v.actions.frame.width), y: sv.frame.minY - 14 - v.actions.frame.height)

        // плашка сверху: что это и как пользоваться
        let pill = shotPanel()
        let t = NSTextField(labelWithString: note)
        t.font = .systemFont(ofSize: 13, weight: .semibold); t.textColor = .white; t.lineBreakMode = .byTruncatingTail
        t.sizeToFit()
        let pw = min(t.frame.width + 28, vf.width - 40)
        pill.frame = NSRect(x: sv.frame.midX - pw / 2, y: sv.frame.maxY + 14, width: pw, height: 30)
        pill.layer?.cornerRadius = 15
        t.frame = NSRect(x: 14, y: (30 - t.frame.height) / 2, width: pw - 28, height: t.frame.height)
        pill.addSubview(t)
        root.addSubview(pill)
        return v
    }
}

// MARK: проверка без экрана (хук `fullpage <папка> [id окна Chrome в AppleScript]`, только в тестовой сборке)

@MainActor
func fullPageDemo(_ dir: String, winID: String?) async {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let d = URL(fileURLWithPath: dir)
    func savePNG(_ rep: NSBitmapImageRep?, _ name: String) { try? rep?.representation(using: .png, properties: [:])?.write(to: d.appendingPathComponent(name)) }
    func saveView(_ v: NSView, _ name: String) {
        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r); savePNG(r, name)
    }
    var log: [String] = []
    defer { try? log.joined(separator: "\n").write(to: d.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8) }
    let b = Browser.chromium("com.google.Chrome")
    var frame: CGRect?
    if let id = winID {
        let src = """
        tell application id "com.google.Chrome"
          repeat with w in windows
            if (id of w as string) is "\(id)" then
              set b to bounds of w
              return ((item 1 of b) as string) & "," & (item 2 of b) & "," & (item 3 of b) & "," & (item 4 of b)
            end if
          end repeat
        end tell
        return ""
        """
        if case .success(let s) = await BrowserScript.run(src) {
            let n = s.split(separator: ",").compactMap { Double($0) }
            if n.count == 4 { frame = CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]) }
        }
    }
    let all = pickableWindows().filter { $0.bundle == "com.google.Chrome" }
    guard let w = frame.flatMap({ f in all.first { abs($0.frame.minX - f.minX) + abs($0.frame.minY - f.minY) + abs($0.frame.width - f.width) < 4 } }) ?? all.first else {
        log.append("no chrome window"); return
    }
    let ind = PageIndicator(near: w); ind.set(3, 9)
    saveView(ind.panel.contentView!, "indicator.png")
    let cap = FullPageCapture(window: w, browser: b)
    do {
        let shot = try await cap.run()
        log.append("stitched \(shot.image.width)x\(shot.image.height) frames \(shot.frames) truncated \(shot.truncated) inner \(shot.inner)")
        let rep = NSBitmapImageRep(cgImage: shot.image); rep.size = shot.size
        savePNG(rep, "page.png")
        let parts = shotParts(rep)
        for (i, p) in parts.enumerated() { savePNG(p, "page-\(i + 1).png") }
        log.append("parts \(parts.count)")
        EDITOR_BEHIND = true
        let s = ShotSession { _, _ in }
        s.showEditor(image: shot.image, size: shot.size, note: pageNote(shot), near: w.cocoaFrame)
        if let root = s.windows.first?.contentView {
            root.wantsLayer = true; root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
            saveView(root, "editor.png")
        }
        s.windows.forEach { $0.orderOut(nil) }
        EDITOR_BEHIND = false
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        let (ti, ts) = thumbImage(img)
        let tv = ThumbView(frame: NSRect(origin: .zero, size: ts), file: d.appendingPathComponent("page.png"), image: ti)
        if parts.count > 1 { tv.dragFiles = parts.indices.map { d.appendingPathComponent("page-\($0 + 1).png") }; tv.badge = L("shot.thumb.badge", "\(parts.count)") }
        saveView(tv, "thumb.png"); tv.hovered = true; saveView(tv, "thumb-hover.png")
    } catch let e as PageError {
        log.append("error \(e) → \(e.advice(b))")
    } catch { log.append("error \(error)") }
}

/// Плашка над окном рисования для снимка страницы
func pageNote(_ shot: PageShot) -> String {
    let what = shot.frames == 1 ? L("page.note.single") : shot.inner ? L("page.note.feed") : L("page.note.page")
    var note = "\(what) · \(shot.image.width) × \(shot.image.height)"
    if shot.size.height > PART_MAX_PT * 1.05 { note += " · " + L("page.note.parts", "\(Int(ceil(shot.size.height / PART_MAX_PT)))") }
    note += " · " + (shot.size.height > 900 ? L("page.note.scroll") : L("page.note.enter"))
    return note
}

/// Лиловые полоски-метки в кадре окна → прямоугольник области страницы в пикселях кадра (верх первой — низ последней)
func findMarkers(_ img: CGImage) -> CGRect? {
    let w = img.width, h = img.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let buf = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))      // строка 0 буфера = верх картинки
    func mag(_ x: Int, _ y: Int) -> Bool {
        let i = (y * w + x) * 4
        return buf[i] > 200 && buf[i + 1] < 90 && buf[i + 2] > 200
    }
    var rows: [Int] = []
    for y in 0..<h {
        var n = 0
        var x = 0
        while x < w { if mag(x, y) { n += 1 }; x += 6 }
        if n >= max(8, w / 6 / 5) { rows.append(y) }                     // хотя бы ~20% ширины
    }
    // две отдельные полосы: верхняя и нижняя (каждая — несколько строк подряд)
    guard let top = rows.first, let bottom = rows.last, bottom - top > 40 else { return nil }
    let topBand = rows.prefix { $0 - top < 24 }.count, bottomBand = rows.reversed().prefix { bottom - $0 < 24 }.count
    guard topBand >= 3, bottomBand >= 3, topBand + bottomBand <= rows.count + 1 else { return nil }
    let y = top + 2
    var x0 = -1, x1 = -1
    for x in 0..<w where mag(x, y) { if x0 < 0 { x0 = x }; x1 = x }
    guard x0 >= 0, x1 > x0 else { return nil }
    return CGRect(x: x0, y: top, width: x1 - x0 + 1, height: bottom - top + 1)
}

/// Журнал снимков страниц (без адресов и заголовков): ~/Library/Logs/DStudioMenu-fullpage.log
func fullPageLog(_ s: String) {
    if ProcessInfo.processInfo.environment["DSFP_DEBUG"] != nil { print(s) }
    let p = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/" + (Bundle.main.bundleIdentifier ?? "ua.dstudio.screenshot") + "-fullpage.log")
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = f.string(from: Date()) + " " + s + "\n"
    if let h = FileHandle(forWritingAtPath: p) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(toFile: p, atomically: true, encoding: .utf8) }
}

/// Средняя разница (0…255) между низом кадра a (над срезанными углами) и тем же местом в начале кадра b — проверка швов
func seamDiff(_ a: CGImage, _ b: CGImage, overlap: Int, skipBottom: Int) -> Double {
    let w = min(a.width, b.width), h = min(overlap, 400)
    func rows(_ img: CGImage, from y0: Int) -> [UInt8]? {
        guard y0 >= 0, y0 + h <= img.height, let part = img.cropping(to: CGRect(x: 0, y: y0, width: w, height: h)),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let d = ctx.data else { return nil }
        return Array(UnsafeBufferPointer(start: d.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
    }
    // a: строки [fh - skip - h, fh - skip); b: те же строки страницы = [overlap - h, overlap) от верха b
    guard let ra = rows(a, from: a.height - skipBottom - h), let rb = rows(b, from: overlap - h) else { return -1 }
    var sum = 0, n = 0
    let x0 = w / 10, x1 = w - w / 10
    for y in stride(from: 0, to: h, by: 2) { for x in stride(from: x0, to: x1, by: 3) {
        let i = (y * w + x) * 4
        sum += abs(Int(ra[i]) - Int(rb[i])) + abs(Int(ra[i + 1]) - Int(rb[i + 1])) + abs(Int(ra[i + 2]) - Int(rb[i + 2])); n += 3
    } }
    return n > 0 ? Double(sum) / Double(n) : -1
}
