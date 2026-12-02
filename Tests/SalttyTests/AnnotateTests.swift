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

    markup.undo()
    #expect(!markup.canUndo && markup.canRedo)
}
