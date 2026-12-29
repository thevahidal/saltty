import AppKit
import Testing
@testable import Saltty

// A page that is white on top and black below, with a box drawn near the top left.
@MainActor @Test func marksLandWhereTheyWereDrawn() throws {
    let markup = MarkupView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    markup.tool = .box
    markup.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    markup.width = 4
    let window = NSWindow(contentRect: markup.frame, styleMask: [], backing: .buffered, defer: false)
    window.contentView = markup
    let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 10, y: 90), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    let drag = try #require(NSEvent.mouseEvent(with: .leftMouseDragged, location: NSPoint(x: 30, y: 70), modifierFlags: [],
        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    markup.mouseDown(with: down)
    markup.mouseDragged(with: drag)
    markup.mouseUp(with: drag)
    #expect(markup.canUndo)

    let page = NSImage(size: NSSize(width: 100, height: 100), flipped: true) { _ in
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 100, height: 50).fill()
        NSColor.black.setFill()
        NSRect(x: 0, y: 50, width: 100, height: 50).fill()
        return true
    }
    let png = try #require(markup.png(over: page))
    let rep = try #require(NSBitmapImageRep(data: png))
    let scale = CGFloat(rep.pixelsWide) / 100
    let color = { (x: CGFloat, y: CGFloat) in rep.colorAt(x: Int(x * scale), y: Int(y * scale))!.usingColorSpace(.sRGB)! }
    // Box edge at the top left (y counted from the top), page white above and black below.
    #expect(color(10, 20).redComponent > 0.9 && color(10, 20).greenComponent < 0.2)
    #expect(color(60, 20).greenComponent > 0.9)
    #expect(color(60, 80).greenComponent < 0.1)

    // After scrolling down 10, the box sits 10 higher on screen.
    markup.setBoundsOrigin(NSPoint(x: 0, y: 10))
    let later = try #require(markup.png(over: page))
    let scrolled = try #require(NSBitmapImageRep(data: later))
    let pixel = scrolled.colorAt(x: Int(20 * scale), y: Int(0 * scale))!.usingColorSpace(.sRGB)!
    #expect(pixel.redComponent > 0.9 && pixel.greenComponent < 0.2)

    markup.undo()
    #expect(!markup.canUndo && markup.canRedo)
}

@MainActor @Test func noToolLetsClicksReachThePage() {
    let markup = MarkupView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    #expect(markup.tool == nil)
    #expect(markup.hitTest(NSPoint(x: 5, y: 5)) == nil)
    markup.tool = .pick
    #expect(markup.hitTest(NSPoint(x: 5, y: 5)) == nil)
    markup.tool = .pen
    #expect(markup.hitTest(NSPoint(x: 5, y: 5)) === markup)
}

@MainActor @Test func narrowBarKeepsSendAndClose() {
    let markup = MarkupView(frame: .zero)
    let bar = AnnotateBar(markup: markup)
    markup.tool = .pen
    bar.picked = "<div class=\"a rather long class name\">"
    // 72 is what the smallest pane leaves.
    for width: CGFloat in [500, 280, 200, 72] {
        bar.maxWidth = width
        bar.setFrameSize(bar.fittingSize)
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        #expect(bar.frame.width <= width)
        let shown = bar.subviews.filter { !$0.isHidden }
        let titles = shown.compactMap { view in (view as? NSButton).map(\.attributedTitle.string) }
        #expect(titles.contains("Add to chat"))
        #expect(shown.allSatisfy { $0.frame.maxX <= width })
    }
}

@MainActor @Test func escWhileDrawingPutsTheToolDown() throws {
    let markup = MarkupView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    var escaped = false
    markup.onEscape = { escaped = true }
    let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    markup.keyDown(with: esc)
    #expect(escaped)
}

@Test func hashRoutesAreNewPagesAndAnchorsAreNot() {
    let key = { (text: String) in pageKey(URL(string: text)!) }
    #expect(key("https://a.org/x#top") == key("https://a.org/x"))
    #expect(key("https://a.org/#/users") != key("https://a.org/#/settings"))
    #expect(key("https://a.org/#!users") != key("https://a.org/"))
}

@MainActor @Test func pngIsCroppedToTheArea() throws {
    let markup = MarkupView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    markup.tool = .area
    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    markup.mouseDown(with: try mouse(.leftMouseDown, 10, 10))
    markup.mouseDragged(with: try mouse(.leftMouseDragged, 60, 40))
    markup.mouseUp(with: try mouse(.leftMouseUp, 60, 40))
    let area = try #require(markup.area)
    #expect(area.size == CGSize(width: 50, height: 30))
    let data = try #require(markup.png(over: NSImage(size: markup.bounds.size)))
    let image = try #require(NSBitmapImageRep(data: data))
    #expect(image.pixelsWide == 100 && image.pixelsHigh == 60)
    markup.clear()
    #expect(markup.area == nil)
}

private final class CursorMarkup: MarkupView {
    var rects: [CGRect] = []
    override func addCursorRect(_ rect: NSRect, cursor: NSCursor) { rects.append(rect) }
}

@MainActor @Test func drawingCursorStaysOffTheToolbar() {
    let page = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    let markup = CursorMarkup(frame: page.bounds)
    let bar = NSView(frame: NSRect(x: 50, y: 10, width: 100, height: 36))
    page.addSubview(markup)
    page.addSubview(bar)
    markup.bar = bar
    markup.tool = .area
    markup.setBoundsOrigin(NSPoint(x: 0, y: 30))
    markup.resetCursorRects()
    let covered = { (x: CGFloat, y: CGFloat) in
        markup.rects.contains { $0.contains(markup.convert(NSPoint(x: x, y: y), from: page)) }
    }
    #expect(!covered(100, 20) && !covered(52, 44))
    #expect(covered(20, 20) && covered(180, 20) && covered(100, 5) && covered(100, 80))
}
