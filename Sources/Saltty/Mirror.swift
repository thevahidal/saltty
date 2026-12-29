import AppKit
import ScreenCaptureKit

// A MirrorPane runs another saltty and shows its window. JSON lines go to its stdin (MirrorInput) and come from its
// stdout (MirrorFrame); the pixels go through a file, in turns between a few slots.
struct MirrorInput: Codable {
    enum Kind: String, Codable { case size, mouse, scroll, key, quit }
    var kind: Kind
    // NSEvent.EventType
    var type: UInt = 0
    // A place in the window from its bottom left, a size, or how far to scroll.
    var x = 0.0, y = 0.0, dx = 0.0, dy = 0.0
    var mods: UInt = 0
    var clicks = 0
    var keyCode: UInt16 = 0
    var characters = "", plain = ""
    var isRepeat = false, precise = false
    var phase = 0, momentum = 0
}

struct MirrorFrame: Codable {
    static let slots = 3
    var slot: Int, width: Int, height: Int, rowBytes: Int
    var scale: Double

    var offset: off_t { off_t(slot * rowBytes * height) }

    func image(from file: Int32) -> CGImage? {
        let count = rowBytes * height
        var pixels = Data(count: count)
        guard pixels.withUnsafeMutableBytes({ pread(file, $0.baseAddress, count, offset) }) == count,
              let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// No pane further that way in the mirrored saltty: the one around it goes on.
struct MirrorLeave: Codable { var leave: Direction }

private func splitLines(_ buffer: inout Data) -> [Data] {
    var lines: [Data] = []
    while let newline = buffer.firstIndex(of: 10) {
        lines.append(Data(buffer[buffer.startIndex..<newline]))
        buffer.removeSubrange(buffer.startIndex...newline)
    }
    return lines
}

// MARK: The saltty being shown

@MainActor final class MirrorGuest {
    static let shared = ProcessInfo.processInfo.environment["SALTTY_MIRROR"].flatMap { MirrorGuest(path: $0) }
    private(set) weak var window: NSWindow?
    // In screen points: the real pointer is over the other saltty.
    private(set) var pointer = NSPoint.zero
    private(set) var isPressed = false
    private var size = NSSize(width: 900, height: 600)
    private var hovered: [NSView] = []
    private let agentCursor = AgentCursor()
    // ⌘ is down, or was tapped, with no key after it yet.
    private var agentHeldCommand = false
    private var stream: SCStream?
    private var attempt = 0
    private let writer: MirrorWriter
    // Ordering a window in moves it back on screen; moving it after sticks.
    private let hiddenOrigin = NSPoint(x: -20000, y: -20000)

    private init?(path: String) {
        let file = open(path, O_RDWR)
        guard file >= 0 else { return nil }
        writer = MirrorWriter(file: file)
        // Both sides have it open now, so it goes when they do.
        unlink(path)
        // Shells started here are not mirrors.
        unsetenv("SALTTY_MIRROR")
    }

    func start() {
        Thread.detachNewThread {
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = read(0, &chunk, chunk.count)
                buffer.append(contentsOf: chunk[0..<max(count, 0)])
                let inputs = splitLines(&buffer).compactMap { try? JSONDecoder().decode(MirrorInput.self, from: $0) }
                DispatchQueue.main.async { MainActor.assumeIsolated { inputs.forEach { MirrorGuest.shared?.handle($0) } } }
                // The other saltty is gone.
                if count <= 0 { return DispatchQueue.main.async { MainActor.assumeIsolated { MirrorGuest.shared?.quit() } } }
            }
        }
    }

    func show(_ window: NSWindow) {
        guard window !== self.window else { return }
        let last = self.window
        self.window = window
        window.alphaValue = 0
        // Under the desktop picture, for when macOS pulls it back on screen anyway.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        // Never made key: that takes the keyboard from the app in front.
        window.orderFrontRegardless()
        // Says which terminal has the live cursor.
        if let last { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: last) }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        place()
        window.alphaValue = 1
        capture(window)
    }

    // AppKit sends keys to the key window, and this one only says it is.
    func deliver(_ key: NSEvent) {
        if key.type == .keyDown, window?.performKeyEquivalent(with: key) == true { return }
        window?.sendEvent(key)
    }

    func leave(_ direction: Direction) {
        guard var line = try? JSONEncoder().encode(MirrorLeave(leave: direction)) else { return }
        line.append(10)
        _ = line.withUnsafeBytes { write(1, $0.baseAddress, $0.count) }
    }

    private func place() { window?.setFrame(NSRect(origin: hiddenOrigin, size: size), display: true) }

    private func quit() {
        WindowView.saveAndStop()
        control.stop()
        exit(0)
    }

    private func configuration(for window: NSWindow) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        let scale = window.backingScaleFactor
        writer.scale = scale
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return configuration
    }

    // An app may capture its own windows without the Screen Recording permission.
    private func capture(_ window: NSWindow) {
        guard #available(macOS 14.4, *) else { return note("a mirror needs macOS 14.4") }
        stream?.stopCapture()
        stream = nil
        attempt += 1
        let attempt = attempt
        writer.hasFrame = false
        // Or it hangs, with no error.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak window] in
            guard let self, let window, self.attempt == attempt, !self.writer.hasFrame else { return }
            self.retry(window, "no picture")
        }
        let number = CGWindowID(window.windowNumber)
        SCShareableContent.getCurrentProcessShareableContent { [weak self] content, error in
            let target = content?.windows.first { $0.windowID == number }
            nonisolated(unsafe) let found = target.map { SCContentFilter(desktopIndependentWindow: $0) }
            let problem = error?.localizedDescription ?? "window not found"
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.window === window, self.attempt == attempt else { return }
                    guard let found else { return self.retry(window, problem) }
                    let stream = SCStream(filter: found, configuration: self.configuration(for: window), delegate: self.writer)
                    try? stream.addStreamOutput(self.writer, type: .screen, sampleHandlerQueue: self.writer.queue)
                    self.writer.onStop = { [weak self] problem in self?.retry(window, problem) }
                    stream.startCapture { [writer = self.writer] in if let error = $0 { writer.stopped(error) } }
                    self.stream = stream
                }
            }
        }
    }

    // Capture fails when two start at once, so not all wait the same time. It can also stop by itself.
    private func retry(_ window: NSWindow, _ problem: String) {
        note("can't capture, trying again: \(problem)")
        let attempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 0.2...2)) { [weak self, weak window] in
            guard let self, let window, self.window === window, self.attempt == attempt else { return }
            self.capture(window)
        }
    }

    private func note(_ text: String) { FileHandle.standardError.write(Data("saltty: \(text)\n".utf8)) }

    // MARK: Input

    // What the user sees, as a PNG.
    func screenshot() -> Data? { writer.picture.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) } }

    // From an agent, so the user sees where it points.
    func act(_ input: MirrorInput) {
        if let content = window?.contentView {
            // Adding it again would cut its glide short.
            if agentCursor.superview !== content { content.addSubview(agentCursor) }
            agentCursor.frame = content.bounds
            agentCursor.layer?.zPosition = 100
        }
        let type = NSEvent.EventType(rawValue: input.type), mods = NSEvent.ModifierFlags(rawValue: input.mods)
        if input.kind == .mouse {
            agentCursor.glide(to: agentCursor.convert(NSPoint(x: input.x, y: input.y), from: nil))
            if type == .leftMouseDown { agentCursor.ripple() }
        } else if input.kind == .key, type == .flagsChanged, mods.contains(.command) {
            agentHeldCommand = true
            agentCursor.press(["⌘"])
        } else if input.kind == .key, type == .keyDown {
            // Typing isn't a shortcut.
            let name = [36: "⏎", 48: "tab", 49: "space", 51: "⌫", 53: "esc", 123: "←", 124: "→", 125: "↓", 126: "↑"][Int(input.keyCode)]
            let held = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { mods.contains($0.0) }.map(\.1)
            if agentHeldCommand || name != nil && name != "space" || held.contains(where: { $0 != "⇧" }) {
                agentCursor.press((held.isEmpty && agentHeldCommand ? ["⌘"] : held) + [name ?? input.plain])
            }
            agentHeldCommand = false
        }
        handle(input)
    }

    private func handle(_ input: MirrorInput) {
        if input.kind == .quit { return quit() }
        if input.kind == .size {
            size = NSSize(width: input.x, height: input.y)
            place()
            if let window { stream?.updateConfiguration(configuration(for: window)) }
            return
        }
        guard let window else { return }
        let point = NSPoint(x: input.x, y: input.y)
        let mods = NSEvent.ModifierFlags(rawValue: input.mods)
        let now = ProcessInfo.processInfo.systemUptime
        switch input.kind {
        case .key:
            guard let type = NSEvent.EventType(rawValue: input.type), let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: mods, timestamp: now, windowNumber: window.windowNumber, context: nil,
                characters: input.characters, charactersIgnoringModifiers: input.plain, isARepeat: input.isRepeat, keyCode: input.keyCode)
            else { return }
            guard let dialog else { return NSApp.postEvent(event, atStart: false) }
            // Only a key window answers ⏎ by itself.
            if type == .keyDown, input.keyCode == 36, let button = dialog.defaultButtonCell { return button.performClick(nil) }
            if type != .keyDown || !dialog.performKeyEquivalent(with: event) { dialog.sendEvent(event) }
        case .mouse:
            let target = dialog ?? window
            let place = target.convertPoint(fromScreen: window.convertPoint(toScreen: point))
            guard let type = NSEvent.EventType(rawValue: input.type), let event = NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: mods, timestamp: now, windowNumber: target.windowNumber, context: nil,
                eventNumber: 0, clickCount: input.clicks, pressure: 1) else { return }
            pointer = window.convertPoint(toScreen: point)
            if type == .leftMouseDown { isPressed = true } else if type == .leftMouseUp { isPressed = false }
            if dialog == nil, type == .mouseMoved || type == .leftMouseDown || type == .rightMouseDown { hover(event) }
            // Queued, so buttons and drags that wait for the next event get it.
            if type != .mouseMoved { NSApp.postEvent(event, atStart: false) }
        case .scroll:
            guard dialog == nil, let scroll = CGEvent(
                scrollWheelEvent2Source: nil, units: input.precise ? .pixel : .line, wheelCount: 2,
                wheel1: Int32(input.dy.rounded()), wheel2: Int32(input.dx.rounded()), wheel3: 0) else { return }
            scroll.flags = CGEventFlags(rawValue: UInt64(input.mods))
            scroll.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(input.phase))
            scroll.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(input.momentum))
            guard let event = NSEvent(cgEvent: scroll) else { return }
            view(at: point)?.scrollWheel(with: event)
        case .size, .quit: break
        }
    }

    // It takes the input while it's up.
    private var dialog: NSWindow? { NSApp.modalWindow ?? window?.attachedSheet }

    private func view(at point: NSPoint) -> NSView? { window?.contentView?.superview?.hitTest(point) }

    // The window server only tracks the real pointer, so views hear about this one from here.
    private func hover(_ event: NSEvent) {
        let hit = view(at: event.locationInWindow)
        // AppKit doesn't ask for these off screen.
        sequence(first: hit, next: { $0?.superview }).compactMap { $0 as? PaneHeaderView }.filter(\.trackingAreas.isEmpty).forEach { $0.updateTrackingAreas() }
        let under = sequence(first: hit, next: { $0?.superview }).compactMap { $0 }.filter { !$0.trackingAreas.isEmpty }
        func crossing(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.enterExitEvent(with: type, location: event.locationInWindow, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                                   windowNumber: event.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
        }
        for view in hovered where !under.contains(view) { crossing(.mouseExited).map(view.mouseExited) }
        for view in under where !hovered.contains(view) { crossing(.mouseEntered).map(view.mouseEntered) }
        hovered = under
        hit?.mouseMoved(with: event)
    }
}

private final class MirrorWriter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "saltty.mirror")
    private let file: Int32
    private var slot = 0
    private var last: MirrorFrame?
    var picture: CGImage? { queue.sync { last.flatMap { $0.image(from: file) } } }
    var scale = 2.0
    var hasFrame = false
    @MainActor var onStop: (String) -> Void = { _ in }

    init(file: Int32) { self.file = file }

    func stream(_ stream: SCStream, didStopWithError error: Error) { stopped(error) }

    func stopped(_ error: Error) {
        let problem = error.localizedDescription
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onStop(problem) } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        // Nothing changed: no picture.
        guard let picture = sample.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddress(picture) else { return }
        slot = (slot + 1) % MirrorFrame.slots
        let frame = MirrorFrame(slot: slot, width: CVPixelBufferGetWidth(picture), height: CVPixelBufferGetHeight(picture),
                                rowBytes: CVPixelBufferGetBytesPerRow(picture), scale: scale)
        let count = frame.rowBytes * frame.height
        guard pwrite(file, pixels, count, frame.offset) == count, var line = try? JSONEncoder().encode(frame) else { return }
        line.append(10)
        last = frame
        hasFrame = true
        _ = line.withUnsafeBytes { write(1, $0.baseAddress, $0.count) }
    }
}

// MARK: The pane showing it

final class MirrorPane: NSView {
    let id = PaneID.next()
    let binary: URL
    private let home: URL
    private let pixels = FileManager.default.temporaryDirectory.appending(path: "saltty-mirror-\(UUID().uuidString)")
    private var process: Process?
    private var input: Int32 = -1
    private var built: Date?
    private var watch: Timer?
    // In the other window's points.
    private var shownSize = CGSize.zero
    private(set) var stopped = false
    private let note = NSTextField.mono("starting…", color: Theme.muted)

    // Runs `binary` again each time it changes. Each has a home of its own for its session.
    init(binary: URL) {
        self.binary = binary
        home = URL(filePath: TabStore.root.path + "-dev").appending(path: binary.path.replacingOccurrences(of: "/", with: "-"))
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = Theme.window.cgColor
        layer?.contentsGravity = .resizeAspect
        addSubview(note)
        launch()
        watch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    private var modified: Date? {
        (try? FileManager.default.attributesOfItem(atPath: binary.path))?[.modificationDate] as? Date
    }

    private func check() {
        guard let modified, modified != built else { return }
        if let process, process.isRunning {
            built = modified
            stopped = false
            send(MirrorInput(kind: .quit))
            // Its termination launches the new one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if process.isRunning { process.terminate() } }
        } else {
            launch()
        }
    }

    private func launch() {
        stopped = false
        built = modified
        FileManager.default.createFile(atPath: pixels.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = binary
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["SALTTY_HOME": home.path, "SALTTY_MIRROR": pixels.path]) { $1 }
        process.standardInput = stdin
        process.standardOutput = stdout
        let reader = MirrorReader(path: pixels.path, show: { [weak self] image, size in self?.show(image, size) }, leave: { [weak self] in self?.leave($0) })
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { reader.read(data) }
        }
        let launched = built
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(launched) } }
        }
        do { try process.run() } catch {
            stopped = true
            return say("can't start: \(error.localizedDescription)")
        }
        self.process = process
        input = stdin.fileHandleForWriting.fileDescriptor
        // A stuck or dead saltty must not take this one with it.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        _ = fcntl(input, F_SETFL, fcntl(input, F_GETFL) | O_NONBLOCK)
        sendSize()
    }

    private func ended(_ launched: Date?) {
        guard watch != nil else { return }
        input = -1
        process = nil
        if launched != built { return launch() }
        stopped = true
        say("stopped; click or press a key to start it again")
    }

    func stop() {
        watch?.invalidate()
        watch = nil
        send(MirrorInput(kind: .quit))
        input = -1
        let process = process
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if process?.isRunning == true { process?.terminate() } }
        try? FileManager.default.removeItem(at: pixels)
    }

    private func leave(_ direction: Direction) {
        guard let tab = superview as? PaneContainerView, tab.focusedPane === self else { return }
        tab.focus(direction, atEdge: Settings.load().paneEdge)
    }

    private func say(_ text: String) {
        note.stringValue = text
        note.isHidden = false
        layer?.contents = nil
        needsLayout = true
    }

    private func show(_ image: CGImage, _ size: CGSize) {
        guard process != nil else { return }
        note.isHidden = true
        shownSize = size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = image
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        note.sizeToFit()
        note.setFrameOrigin(NSPoint(x: bounds.midX - note.frame.width / 2, y: bounds.midY))
    }

    // MARK: Input

    private func send(_ message: MirrorInput) {
        guard input >= 0, let json = try? JSONEncoder().encode(message) else { return }
        // Starts a line of its own, in case the last one was cut short.
        let line = Data([10]) + json + Data([10])
        _ = line.withUnsafeBytes { write(input, $0.baseAddress, $0.count) }
    }

    private func sendSize() {
        // Smaller than this it is scaled down.
        send(MirrorInput(kind: .size, x: max(bounds.width, 480), y: max(bounds.height, 320)))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { sendSize() }
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        superview?.needsLayout = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        // Its ⌘ would otherwise stay down. With ⇧ first, letting go isn't a ⌘ tap.
        send(MirrorInput(kind: .key, type: NSEvent.EventType.flagsChanged.rawValue, mods: NSEvent.ModifierFlags([.command, .shift]).rawValue))
        send(MirrorInput(kind: .key, type: NSEvent.EventType.flagsChanged.rawValue))
        superview?.needsLayout = true
        return true
    }

    // From the window, ahead of saltty's own keys.
    func key(_ event: NSEvent) {
        if stopped { return event.type == .keyDown ? launch() : () }
        var message = MirrorInput(kind: .key, type: event.type.rawValue, mods: event.modifierFlags.rawValue, keyCode: event.keyCode)
        if event.type != .flagsChanged {
            message.characters = event.characters ?? ""
            message.plain = event.charactersIgnoringModifiers ?? ""
            message.isRepeat = event.isARepeat
        }
        send(message)
    }

    private func place(_ event: NSEvent) -> NSPoint {
        guard shownSize.width > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let point = convert(event.locationInWindow, from: nil)
        let scale = min(bounds.width / shownSize.width, bounds.height / shownSize.height)
        return NSPoint(x: (point.x - (bounds.width - shownSize.width * scale) / 2) / scale,
                       y: (point.y - (bounds.height - shownSize.height * scale) / 2) / scale)
    }

    private func mouse(_ event: NSEvent) {
        let point = place(event)
        send(MirrorInput(kind: .mouse, type: event.type.rawValue, x: point.x, y: point.y, mods: event.modifierFlags.rawValue,
                         clicks: event.type == .mouseMoved ? 0 : event.clickCount))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if stopped { launch() } else { mouse(event) }
    }
    override func mouseMoved(with event: NSEvent) { mouse(event) }
    // Somewhere outside its window, so nothing there stays highlighted.
    override func mouseExited(with event: NSEvent) { send(MirrorInput(kind: .mouse, type: NSEvent.EventType.mouseMoved.rawValue, x: -1, y: -1)) }
    override func mouseDragged(with event: NSEvent) { mouse(event) }
    override func mouseUp(with event: NSEvent) { mouse(event) }
    override func rightMouseDown(with event: NSEvent) { mouse(event) }
    override func rightMouseDragged(with event: NSEvent) { mouse(event) }
    override func rightMouseUp(with event: NSEvent) { mouse(event) }

    override func scrollWheel(with event: NSEvent) {
        let point = place(event)
        send(MirrorInput(
            kind: .scroll, x: point.x, y: point.y, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, mods: event.modifierFlags.rawValue,
            precise: event.hasPreciseScrollingDeltas,
            phase: Int(event.cgEvent?.getIntegerValueField(.scrollWheelEventScrollPhase) ?? 0),
            momentum: Int(event.cgEvent?.getIntegerValueField(.scrollWheelEventMomentumPhase) ?? 0)))
    }
}

// Off the main thread; only the newest picture of each read is shown.
private final class MirrorReader: @unchecked Sendable {
    private let file: Int32
    private var buffer = Data()
    private let show: @MainActor (CGImage, CGSize) -> Void
    private let leave: @MainActor (Direction) -> Void

    init(path: String, show: @escaping @MainActor (CGImage, CGSize) -> Void, leave: @escaping @MainActor (Direction) -> Void) {
        file = open(path, O_RDONLY)
        self.show = show
        self.leave = leave
    }

    deinit { close(file) }

    func read(_ data: Data) {
        buffer.append(data)
        let lines = splitLines(&buffer), leave = leave
        for line in lines {
            guard let left = try? JSONDecoder().decode(MirrorLeave.self, from: line) else { continue }
            DispatchQueue.main.async { MainActor.assumeIsolated { leave(left.leave) } }
        }
        guard let frame = lines.compactMap({ try? JSONDecoder().decode(MirrorFrame.self, from: $0) }).last else { return }
        guard let image = frame.image(from: file) else { return }
        let size = CGSize(width: Double(frame.width) / frame.scale, height: Double(frame.height) / frame.scale)
        let show = show
        DispatchQueue.main.async { MainActor.assumeIsolated { show(image, size) } }
    }
}
