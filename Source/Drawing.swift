import Cocoa

typealias R = NSRect
typealias P = NSPoint
typealias Color = NSColor
func rgb(_ h: Int, _ alpha: CGFloat = 1) -> Color {
    Color(
        srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255,
        alpha: alpha)
}
var dark: Bool { NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
var ink: Color { dark ? rgb(0xF5F5F7) : rgb(0x202023) }
var pale: Color { dark ? rgb(0xB5B5BD) : rgb(0x6D6D75) }
// Keep navigation labels neutral. Only the glyphs carry the blue accent.
var accent: Color { .systemBlue }
var buttonFill: Color { dark ? rgb(0x096ACC) : rgb(0x006BDB) }
var linkBlue: Color { dark ? rgb(0x64B2FF) : rgb(0x0063C8) }
var selectionFill: Color { dark ? rgb(0xFFFFFF, 0.135) : rgb(0x000000, 0.085) }
var sidebarBase: Color { dark ? rgb(0x28282A) : rgb(0xEFEFF0) }
var sidebarGlyph: Color { dark ? rgb(0x44A2FF) : rgb(0x0071DE) }
var sidebarLabel: Color { dark ? rgb(0xF6F6F6) : rgb(0x151515) }
var sidebarHeading: Color { dark ? rgb(0xABABAF) : rgb(0x78787D) }
var soft: Color { ink.withAlphaComponent(0.06) }
var edge: Color { ink.withAlphaComponent(0.14) }
var paper: Color { dark ? rgb(0x202023) : .white }
func box(_ r: R, _ radius: CGFloat, _ color: Color, _ stroke: Color? = nil, shadow: CGFloat = 0) {
    guard r.width > 0 && r.height > 0 else { return }
    let b = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    if shadow > 0 {
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = rgb(0, dark ? 0.46 : 0.16)
        s.shadowBlurRadius = shadow
        s.shadowOffset = NSSize(width: 0, height: -shadow / 4)
        s.set()
    }
    color.setFill()
    b.fill()
    if shadow > 0 { NSGraphicsContext.restoreGraphicsState() }
    if let stroke {
        stroke.setStroke()
        b.lineWidth = 0.75
        b.stroke()
    }
}
func grad(_ r: R, _ colors: [Color], _ angle: CGFloat = 90, _ radius: CGFloat = 0) {
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).addClip()
    NSGradient(colors: colors)?.draw(in: r, angle: angle)
    NSGraphicsContext.restoreGraphicsState()
}
func width(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
    ceil((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
}
func label(
    _ s: String, _ r: R, _ size: CGFloat, _ color: Color = ink, _ weight: NSFont.Weight = .regular,
    _ align: NSTextAlignment = .left, _ mono: Bool = false
) {
    if r.width <= 0 { return }
    let p = NSMutableParagraphStyle()
    p.alignment = align
    p.lineBreakMode = .byTruncatingTail
    let f =
        mono
        ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    let h = ceil(f.ascender - f.descender + f.leading) + 3
    (s as NSString).draw(
        in: R(x: r.minX, y: floor(r.midY - h / 2) + 1, width: r.width, height: h + 2),
        withAttributes: [.font: f, .foregroundColor: color, .paragraphStyle: p])
}
func pic(_ image: NSImage, _ r: R, _ corner: CGFloat = 0, shadow: CGFloat = 0) {
    if shadow > 0 { box(r, corner, rgb(0x55555A), shadow: shadow) }
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: r, xRadius: corner, yRadius: corner).addClip()
    let m = min(image.size.width, image.size.height)
    image.draw(
        in: r, from: R(x: (image.size.width - m) / 2, y: (image.size.height - m) / 2, width: m, height: m),
        operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    NSGraphicsContext.restoreGraphicsState()
    if corner > 1 { box(r.insetBy(dx: 0.35, dy: 0.35), corner, .clear, rgb(0x808080, 0.16)) }
}
func icon(_ name: String, _ r: R, _ size: CGFloat = 15, _ color: Color = ink, _ weight: NSFont.Weight = .medium) {
    let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
    guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
        return
    }
    let f = min(1, r.width / i.size.width, r.height / i.size.height)
    let w = i.size.width * f
    let h = i.size.height * f
    i.draw(
        in: R(x: (r.midX - w / 2).rounded(), y: (r.midY - h / 2).rounded(), width: w, height: h), from: .zero,
        operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
}
func clock(_ sec: Double) -> String {
    let i = Int(min(36_000_000, max(0, sec.isFinite ? sec : 0)))
    return i >= 3600
        ? String(format: "%d:%02d:%02d", i / 3600, i / 60 % 60, i % 60) : String(format: "%d:%02d", i / 60, i % 60)
}
func hz(_ d: Double) -> String { d > 0 ? "\(String(format:"%g",d/1000)) kHz" : "—" }
extension Track {
    var pretty: String {
        format + "   " + (bits > 1 ? "\(bits) bit / " : "") + (rate >= 1e6 ? String(format: "%g MHz", rate / 1e6) : hz(rate))
    }
}
class MenuAction: NSMenuItem {
    var run: () -> Void = {}
    @objc func activate() { run() }
}
extension NSMenu {
    @discardableResult func option(_ title: String, _ mark: Bool = false, _ key: String = "", _ action: (() -> Void)? = nil)
        -> NSMenuItem
    {
        autoenablesItems = false
        let i = MenuAction(title: title, action: #selector(MenuAction.activate), keyEquivalent: key)
        i.target = i
        i.isEnabled = action != nil
        i.state = mark ? .on : .off
        i.run = action ?? {}
        addItem(i)
        return i
    }
    func sub(_ title: String, _ child: NSMenu) {
        let i = option(title)
        i.isEnabled = true
        i.submenu = child
    }
    func sep() { addItem(.separator()) }
    func show() {
        guard let view = NSApp.keyWindow?.contentView else { return }
        let pt = view.convert(view.window!.mouseLocationOutsideOfEventStream, from: nil)
        popUp(positioning: nil, at: pt, in: view)
    }
}

final class Surface: NSView {
    override var isFlipped: Bool { true }
    var paint: ((Surface) -> Void)?
    var dropFiles: (([URL]) -> Void)?
    var dragWindow = false
    var hits: [(r: R, click: () -> Void, menu: (() -> Void)?, drag: ((CGFloat, Bool) -> Void)?, tip: String)] = []
    var sliding: ((P, Bool) -> Void)?
    var insertion: CGFloat?
    var hover: Int?
    var activeArea: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let activeArea { removeTrackingArea(activeArea) }
        let a = NSTrackingArea(
            rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self,
            userInfo: nil)
        activeArea = a
        addTrackingArea(a)
    }
    override func draw(_ dirtyRect: R) {
        hits.removeAll(keepingCapacity: true)
        paint?(self)
        if let insertion { box(R(x: 0,y: insertion - 1,width: bounds.width,height: 3),1,accent) }
    }
    func tap(
        _ r: R, _ tip: String = "", menu: (() -> Void)? = nil, drag: ((CGFloat, Bool) -> Void)? = nil,
        _ click: @escaping () -> Void
    ) {
        hits.append((r, click, menu, drag, tip))
    }
    func button(_ symbol: String, _ r: R, _ size: CGFloat, _ tint: Color = ink, _ tip: String, _ click: @escaping () -> Void)
    {
        if hover == hits.count { box(r, min(9, r.height / 2), tint.withAlphaComponent(0.10)) }
        icon(symbol, r, size, tint)
        tap(r, tip, click)
    }
    func pill(_ text: String, _ sym: String, _ r: R, primary: Bool = false, _ click: @escaping () -> Void) {
        let c = primary ? Color.white : ink
        box(r, r.height / 2, primary ? buttonFill : soft, primary ? nil : ink.withAlphaComponent(0.085))
        if hover == hits.count { box(r, r.height / 2, c.withAlphaComponent(0.08)) }
        let w = width(text, 13, .medium)
        let x = r.midX - (w + (sym.isEmpty ? 0 : 23)) / 2
        if !sym.isEmpty { icon(sym, R(x: x, y: r.minY, width: 17, height: r.height), 12, c) }
        label(text, R(x: x + (sym.isEmpty ? 0 : 23), y: r.minY, width: w + 3, height: r.height), 13, c, .medium)
        tap(r, text, click)
    }
    func slider(_ r: R, _ value: Double, _ c: Color, _ tip: String, _ change: @escaping (CGFloat, Bool) -> Void) {
        let line = R(x: r.minX, y: r.midY - 2, width: r.width, height: 4)
        let w = line.width * max(0, min(1, value))
        box(line, 2, c.withAlphaComponent(0.23))
        box(R(x: line.minX, y: line.minY, width: w, height: 4), 2, c)
        let s: CGFloat = hover == hits.count || sliding != nil ? 11 : 7
        box(R(x: line.minX + w - s / 2, y: r.midY - s / 2, width: s, height: s), s / 2, c)
        tap(r, tip, drag: change) {}
    }
    func point(_ e: NSEvent) -> P { convert(e.locationInWindow, from: nil) }
    func hit(_ p: P) -> Int? { hits.lastIndex { $0.r.contains(p) } }
    override func mouseMoved(with e: NSEvent) {
        let n = hit(point(e))
        if n != hover {
            hover = n
            needsDisplay = true
            toolTip = n.map { hits[$0].tip }
        }
        if n != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
    }
    override func mouseExited(with e: NSEvent) {
        if hover != nil {
            hover = nil
            needsDisplay = true
            toolTip = nil
        }
        NSCursor.arrow.set()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.control) {
            rightMouseDown(with: e)
            return
        }
        window?.makeFirstResponder(nil)
        let p = point(e)
        guard let n = hit(p) else {
            if dragWindow { window?.performDrag(with: e) }
            return
        }
        let h = hits[n]
        if let drag = h.drag {
            sliding = { p, end in drag(max(0, min(1, (p.x - h.r.minX) / h.r.width)), end) }
            sliding?(p, false)
        } else {
            h.click()
        }
    }
    override func mouseDragged(with e: NSEvent) { sliding?(point(e), false) }
    override func mouseUp(with e: NSEvent) {
        sliding?(point(e), true)
        sliding = nil
        needsDisplay = true
    }
    override func rightMouseDown(with e: NSEvent) {
        let p = point(e)
        hits.last(where: { $0.r.contains(p) && $0.menu != nil })?.menu?()
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard
            let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty
        else { return false }
        dropFiles?(urls)
        return true
    }
}
func scrollArea(_ doc: Surface) -> NSScrollView {
    let v = NSScrollView()
    v.drawsBackground = false
    v.scrollerStyle = .overlay
    v.hasVerticalScroller = true
    v.autohidesScrollers = true
    v.documentView = doc
    v.contentView.postsBoundsChangedNotifications = true
    _ = NotificationCenter.default.addObserver(
        forName: NSView.boundsDidChangeNotification, object: v.contentView, queue: .main
    ) { [weak doc] _ in doc?.needsDisplay = true }
    return v
}
func rows(_ d: Surface, _ start: CGFloat, _ height: CGFloat, _ count: Int) -> Range<Int> {
    let a = max(0, Int((d.visibleRect.minY - start) / height))
    return a..<max(a, min(count, Int((d.visibleRect.maxY - start) / height) + 1))
}

// Show a navigation-style search row while idle. During editing the field keeps
// AppKit text input, Chinese IME, accessibility, cancel button and shortcuts.
final class LibrarySearchField: NSSearchField {
    private var resting: Bool { stringValue.isEmpty && currentEditor() == nil }
    override func draw(_ dirtyRect: NSRect) {
        guard resting else {
            super.draw(dirtyRect)
            return
        }
        let active = window?.isVisible != true || window?.isMainWindow == true
        icon(
            "magnifyingglass", R(x: 16, y: 0, width: 24, height: bounds.height), 16,
            active ? sidebarGlyph : pale, .regular)
        label(
            "搜索", R(x: 45, y: 0, width: 114, height: bounds.height), 13,
            active ? sidebarLabel : pale)
    }
    override func mouseDown(with event: NSEvent) {
        if resting {
            window?.makeFirstResponder(self)
            selectText(nil)
            needsDisplay = true
        } else {
            super.mouseDown(with: event)
        }
    }
    override func textDidBeginEditing(_ notification: Notification) {
        super.textDidBeginEditing(notification)
        needsDisplay = true
    }
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        needsDisplay = true
    }
}
