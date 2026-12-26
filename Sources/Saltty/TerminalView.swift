import AppKit
import GhosttyKit

final class TerminalView: NSView, @preconcurrency NSTextInputClient {
    let id: Int
    private(set) var surface: ghostty_surface_t?
    // Set through the control socket, shown in the pane label.
    var status: PaneStatus? {
        didSet {
            superview?.needsLayout = true
            (superview as? PaneContainerView)?.onChange()
        }
    }
    // Claude's session in this pane, for `claude --resume` after a restart.
    var agentSession: String?
    // Not one that died without a word: what's typed there would run as a command.
    var hasAgent: Bool { (status != nil || agentSession != nil) && !isAtShell }
    // ⌘h/j/k/l go to the program, which calls `saltty focus` at its own edge.
    var takesNavKeys = false

    // Written as CSI u, so Ghostty's own ⌘K and ⌘J bindings can't take it.
    func sendNavKey(_ direction: Direction) {
        let letter: Character = switch direction {
        case .left: "h"
        case .down: "j"
        case .up: "k"
        case .right: "l"
        }
        perform("csi:\(letter.asciiValue!);9u")
    }
    // Set through the control socket (a teammate's name); shown in the label instead of the program.
    var title: String? {
        didSet { superview?.needsLayout = true }
    }
    // Reported by the shell (OSC 7); nil until it first reports.
    var pwd: String? {
        didSet { if pwd != oldValue { superview?.needsLayout = true } }
    }
    // Typed into the shell on start, and again whenever the tab is restored.
    var command: String?
    private var markedText = NSMutableAttributedString()
    // Non-nil only during keyDown, so insertText knows to collect instead of send.
    private var keyTextAccumulator: [String]?

    // `command` is typed into the shell, so the shell survives when it exits. `replay` is a file shown first; `resume` is typed after, without Enter.
    init(app: ghostty_app_t, parent: ghostty_surface_t? = nil, cwd: String? = nil, command: String? = nil, replay: String? = nil, resume: String? = nil) {
        id = PaneID.next()
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        pwd = cwd
        self.command = command
        let me = Unmanaged.passUnretained(self).toOpaque()
        // Inherits cwd and font size. Ghostty's app also never frees the copied working_directory.
        var config = parent.map { ghostty_surface_inherited_config($0, GHOSTTY_SURFACE_CONTEXT_SPLIT) }
            ?? ghostty_surface_config_new()
        config.userdata = me
        config.platform_tag = GHOSTTY_PLATFORM_MACOS
        config.platform = ghostty_platform_u(macos: ghostty_platform_macos_s(nsview: me))
        config.scale_factor = Double(NSScreen.main?.backingScaleFactor ?? 2)
        let env = [
            ("TERM_PROGRAM", "saltty"),
            ("SALTTY_PANE_ID", String(id)),
            ("SALTTY_SOCKET", ControlSocket.path),
            ("SALTTY_BIN", ControlSocket.bin),
            ("BROWSER", ControlSocket.bin + "/saltty-browser"),
        ].map { ghostty_env_var_s(key: UnsafePointer(strdup($0.0)), value: UnsafePointer(strdup($0.1))) }
        defer { env.forEach { free(UnsafeMutableRawPointer(mutating: $0.key)); free(UnsafeMutableRawPointer(mutating: $0.value)) } }
        surface = withCString(cwd) { cwdPtr in
            withCString(([replay.map { " clear; cat '\($0)'; rm -f '\($0)'" }, command].compactMap { $0 }).map { $0 + "\n" }.joined().appending(resume ?? "").nilIfEmpty) { inputPtr in
                env.withUnsafeBufferPointer { envPtr in
                    if let cwdPtr { config.working_directory = cwdPtr }
                    if let inputPtr { config.initial_input = inputPtr }
                    config.env_vars = UnsafeMutablePointer(mutating: envPtr.baseAddress)
                    config.env_var_count = envPtr.count
                    return ghostty_surface_new(app, &config)
                }
            }
        }
        // Surfaces start focused; only becomeFirstResponder should focus one, or every pane blinks.
        if let surface { ghostty_surface_set_focus(surface, false) }
    }

    private func withCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
        guard let string else { return body(nil) }
        return string.withCString { body($0) }
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // The program in the foreground, e.g. zsh or nvim.
    var processName: String? {
        guard let surface else { return nil }
        let pid = ghostty_surface_foreground_pid(surface)
        guard pid > 0 else { return nil }
        var name = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid_t(pid), &name, UInt32(name.count))
        guard length > 0 else { return nil }
        return String(decoding: name.prefix(Int(length)), as: UTF8.self)
    }

    // No program is running, so what's typed is a command.
    var isAtShell: Bool { processName.map(Self.shells.contains) ?? false }
    static let shells: Set = ["zsh", "bash", "fish", "sh", "dash", "nu", "login"]

    func close() {
        if let surface { ghostty_surface_free(surface) }
        surface = nil
    }

    // MARK: Copy mode

    // Total rows, first visible row and visible rows. Zero until libghostty first reports it.
    var scrollbar = ghostty_action_scrollbar_s() {
        didSet {
            // Cleared or rewrapped, so rows have moved.
            if scrollbar.total < oldValue.total || columns != commandColumns { findCommands() }
            failureMarks?.needsDisplay = true
        }
    }
    var commands: [CommandBlock] = []
    // The running command, as it was when ⏎ was pressed.
    var entered: CommandBlock?
    // How wide the rows were when the commands were last found.
    var commandColumns = 0
    var isFinding = false
    var lastEntry = Date.distantPast
    weak var failureMarks: NSView?

    struct Grid {
        let origin: CGPoint
        let cell: CGSize
        let rows: Int
        // The terminal cursor, counted from the top of the screen's active area.
        let cursorRow: Int
        let cursorCol: Int
    }

    var grid: Grid? {
        guard let surface else { return nil }
        let size = ghostty_surface_size(surface)
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        guard height > 0, size.cell_width_px > 0, size.cell_height_px > 0 else { return nil }
        let cellW = Double(size.cell_width_px), cellH = Double(size.cell_height_px)
        let scale = cellH / height
        // The IME point is the cursor cell's middle and bottom edge. Padding is what's left over.
        let left = (x * scale - cellW / 2).rounded(), top = (y * scale - cellH).rounded()
        let padX = left.truncatingRemainder(dividingBy: cellW), padY = top.truncatingRemainder(dividingBy: cellH)
        return Grid(
            origin: CGPoint(x: padX / scale, y: padY / scale),
            cell: CGSize(width: cellW / scale, height: cellH / scale),
            rows: Int(size.rows),
            cursorRow: Int((top - padY) / cellH),
            cursorCol: Int((left - padX) / cellW)
        )
    }

    var columns: Int { surface.map { max(1, Int(ghostty_surface_size($0).columns)) } ?? 1 }

    var gridSize: (columns: Int, rows: Int)? {
        surface.map { surface in
            let size = ghostty_surface_size(surface)
            return (Int(size.columns), Int(size.rows))
        }
    }

    // Every row of the screen, scrollback included, one string per row.
    func readScreen(visibleOnly: Bool = false) -> [String] {
        guard let surface else { return [] }
        let corner = { (coord: ghostty_point_coord_e) in
            ghostty_point_s(tag: visibleOnly ? GHOSTTY_POINT_VIEWPORT : GHOSTTY_POINT_SCREEN, coord: coord, x: 0, y: 0)
        }
        let all = ghostty_selection_s(
            top_left: corner(GHOSTTY_POINT_COORD_TOP_LEFT),
            bottom_right: corner(GHOSTTY_POINT_COORD_BOTTOM_RIGHT),
            rectangle: false
        )
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(surface, all, &text) else { return [] }
        defer { ghostty_surface_free_text(surface, &text) }
        let string = String(decoding: UnsafeRawBufferPointer(start: text.text, count: Int(text.text_len)), as: UTF8.self)
        // libghostty joins soft-wrapped rows, so cut them back to the screen's width.
        let cols = columns
        return string.components(separatedBy: "\n").flatMap { line in
            let chars = Array(line)
            return stride(from: 0, to: max(chars.count, 1), by: cols).map {
                String(chars[min($0, chars.count)..<min($0 + cols, chars.count)])
            }
        }.map {
            String($0.reversed().drop { $0 == " " }.reversed())
        }
    }

    // `readScreen` padded to the scrollbar's row count, and the first visible row.
    func readScrollback() -> (lines: [String], top: Int)? {
        guard let grid else { return nil }
        var lines = readScreen()
        let total = Int(scrollbar.total)
        if total > 0 {
            lines = Array(lines.prefix(total)) + Array(repeating: "", count: max(0, total - lines.count))
        }
        let top = total > 0 ? Int(scrollbar.offset) : max(0, lines.count - grid.rows)
        return (lines, top)
    }

    func perform(_ action: String) {
        guard let surface else { return }
        _ = ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
    }

    // MARK: Size, scale, focus

    override var acceptsFirstResponder: Bool { true }

    // The container redraws focus dimming in layout.
    override func becomeFirstResponder() -> Bool {
        if let surface { ghostty_surface_set_focus(surface, window?.isKeyWindow == true) }
        superview?.needsLayout = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        if let surface { ghostty_surface_set_focus(surface, false) }
        superview?.needsLayout = true
        return true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSurfaceSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contentsScale = window.backingScaleFactor
            CATransaction.commit()
        }
        guard let surface else { return }
        let backing = convertToBacking(bounds)
        ghostty_surface_set_content_scale(surface, backing.width / bounds.width, backing.height / bounds.height)
        updateSurfaceSize()
    }

    private func updateSurfaceSize() {
        guard let surface else { return }
        let px = convertToBacking(bounds.size)
        ghostty_surface_set_size(surface, UInt32(px.width), UInt32(px.height))
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways],
            owner: self,
            userInfo: nil
        ))
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        guard let surface else { return }
        let pos = convert(event.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, pos.x, bounds.height - pos.y, ghosttyMods(event.modifierFlags))
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func rightMouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func otherMouseDragged(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseExited(with event: NSEvent) {
        // Drags keep reporting outside the view.
        guard let surface, NSEvent.pressedMouseButtons == 0 else { return }
        ghostty_surface_mouse_pos(surface, -1, -1, ghosttyMods(event.modifierFlags))
    }

    override func mouseDown(with event: NSEvent) { sendButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, event) }
    override func mouseUp(with event: NSEvent) { sendButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, event) }
    override func rightMouseDown(with event: NSEvent) { sendButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT, event) }
    override func rightMouseUp(with event: NSEvent) { sendButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT, event) }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { sendButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_MIDDLE, event) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { sendButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_MIDDLE, event) }
    }

    private func sendButton(_ state: ghostty_input_mouse_state_e, _ button: ghostty_input_mouse_button_e, _ event: NSEvent) {
        guard let surface else { return }
        _ = ghostty_surface_mouse_button(surface, state, button, ghosttyMods(event.modifierFlags))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let surface else { return }
        var x = event.scrollingDeltaX
        var y = event.scrollingDeltaY
        var mods: Int32 = 0
        if event.hasPreciseScrollingDeltas {
            x *= 2
            y *= 2
            mods |= 1
        }
        let momentum: ghostty_input_mouse_momentum_e = switch event.momentumPhase {
        case .began: GHOSTTY_MOUSE_MOMENTUM_BEGAN
        case .stationary: GHOSTTY_MOUSE_MOMENTUM_STATIONARY
        case .changed: GHOSTTY_MOUSE_MOMENTUM_CHANGED
        case .ended: GHOSTTY_MOUSE_MOMENTUM_ENDED
        case .cancelled: GHOSTTY_MOUSE_MOMENTUM_CANCELLED
        case .mayBegin: GHOSTTY_MOUSE_MOMENTUM_MAY_BEGIN
        default: GHOSTTY_MOUSE_MOMENTUM_NONE
        }
        mods |= Int32(momentum.rawValue) << 1
        ghostty_surface_mouse_scroll(surface, x, y, mods)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        guard let surface else { return }
        if event.keyCode == 36 || event.keyCode == 76 { commandEntered() }

        // Lets config such as macos-option-as-alt change which mods make text.
        let wanted = eventModifierFlags(ghostty_surface_key_translation_mods(surface, ghosttyMods(event.modifierFlags)))
        var translationMods = event.modifierFlags
        for flag in [NSEvent.ModifierFlags.shift, .control, .option, .command] {
            if wanted.contains(flag) { translationMods.insert(flag) } else { translationMods.remove(flag) }
        }
        // IMEs need the original event object when nothing changed.
        let translationEvent = translationMods == event.modifierFlags ? event : NSEvent.keyEvent(
            with: event.type,
            location: event.locationInWindow,
            modifierFlags: translationMods,
            timestamp: event.timestamp,
            windowNumber: event.windowNumber,
            context: nil,
            characters: event.characters(byApplyingModifiers: translationMods) ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            isARepeat: event.isARepeat,
            keyCode: event.keyCode
        ) ?? event

        let action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        let hadMarkedText = markedText.length > 0

        keyTextAccumulator = []
        defer { keyTextAccumulator = nil }
        interpretKeyEvents([translationEvent])
        syncPreedit()

        if let texts = keyTextAccumulator, !texts.isEmpty {
            for text in texts {
                sendKey(action, event, translationMods: translationMods, text: text)
            }
        } else {
            let composing = markedText.length > 0 || hadMarkedText
            sendKey(action, event, translationMods: translationMods,
                    text: translationEvent.ghosttyCharacters, composing: composing)
        }
    }

    override func keyUp(with event: NSEvent) {
        sendKey(GHOSTTY_ACTION_RELEASE, event)
    }

    override func flagsChanged(with event: NSEvent) {
        let mod: UInt32
        switch event.keyCode {
        case 0x39: mod = GHOSTTY_MODS_CAPS.rawValue
        case 0x38, 0x3C: mod = GHOSTTY_MODS_SHIFT.rawValue
        case 0x3B, 0x3E: mod = GHOSTTY_MODS_CTRL.rawValue
        case 0x3A, 0x3D: mod = GHOSTTY_MODS_ALT.rawValue
        case 0x37, 0x36: mod = GHOSTTY_MODS_SUPER.rawValue
        default: return
        }
        guard !hasMarkedText() else { return }
        let pressed = ghosttyMods(event.modifierFlags).rawValue & mod != 0
        sendKey(pressed ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE, event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, let surface, window?.firstResponder === self else { return false }

        var key = event.ghosttyKeyEvent(GHOSTTY_ACTION_PRESS)
        let isBinding = (event.characters ?? "").withCString { ptr in
            key.text = ptr
            return ghostty_surface_key_is_binding(surface, key, nil)
        }
        if isBinding {
            keyDown(with: event)
            return true
        }

        // macOS beeps on ctrl+/ and ctrl+return instead of delivering them.
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        let chars: String
        switch (event.charactersIgnoringModifiers, flags) {
        case ("/", .control): chars = "_"
        case ("\r", _) where flags.contains(.control): chars = "\r"
        default: return false
        }
        guard let fixed = NSEvent.keyEvent(
            with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: event.isARepeat, keyCode: event.keyCode
        ) else { return false }
        keyDown(with: fixed)
        return true
    }

    private func sendKey(
        _ action: ghostty_input_action_e,
        _ event: NSEvent,
        translationMods: NSEvent.ModifierFlags? = nil,
        text: String? = nil,
        composing: Bool = false
    ) {
        guard let surface else { return }
        var key = event.ghosttyKeyEvent(action, translationMods: translationMods)
        key.composing = composing
        // A lone control character is encoded by libghostty, not sent as text.
        if let text, let first = text.utf8.first, first >= 0x20, first != 0x7F {
            text.withCString { ptr in
                key.text = ptr
                _ = ghostty_surface_key(surface, key)
            }
        } else {
            _ = ghostty_surface_key(surface, key)
        }
    }

    func sendText(_ text: String) {
        guard let surface else { return }
        if text.hasSuffix("\r") { commandEntered() }
        var key = ghostty_input_key_s()
        key.action = GHOSTTY_ACTION_PRESS
        text.withCString { ptr in
            key.text = ptr
            _ = ghostty_surface_key(surface, key)
        }
    }

    // Typed and sent. False when the agent wants a pick from a list and this isn't a number: ⏎ would take the marked choice.
    func answer(_ text: String) -> Bool {
        guard hasAgent else { return false }
        let isDigit = text.count == 1 && text.first?.isNumber == true
        let choosing = Self.showsChoices(readScreen(visibleOnly: true))
        // Lists take a digit without ⏎.
        if isDigit, choosing || status == .waiting {
            sendText(text)
            return true
        }
        guard !choosing else { return false }
        paste(text)
        submit(text, tries: 10)
        return true
    }

    static func showsChoices(_ lines: [String]) -> Bool {
        lines.contains { $0.range(of: #"[❯›●]\s*\d+[.)]\s"#, options: .regularExpression) != nil }
    }

    // ⏎ only once the text is in the agent's prompt. A question that ignored it would take ⏎ as a yes.
    private func submit(_ text: String, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.hasAgent else { return NSSound.beep() }
                let start = String(text.prefix(12)).trimmingCharacters(in: .whitespaces)
                if self.readScreen(visibleOnly: true).contains(where: { $0.contains(start) }) { self.sendText("\r") }
                else if tries > 0 { self.submit(text, tries: tries - 1) }
                else { NSSound.beep() }
            }
        }
    }

    // As a bracketed paste, so newlines don't submit an agent's prompt.
    func paste(_ text: String) {
        guard let surface else { return }
        text.withCString { ghostty_surface_text(surface, $0, UInt(text.utf8.count)) }
    }

    private func syncPreedit() {
        guard let surface else { return }
        let text = markedText.string
        if text.isEmpty {
            ghostty_surface_preedit(surface, nil, 0)
        } else {
            text.withCString { ghostty_surface_preedit(surface, $0, UInt(text.utf8.count)) }
        }
    }

    // MARK: NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        unmarkText()
        if keyTextAccumulator != nil {
            keyTextAccumulator?.append(text)
        } else if !text.isEmpty {
            sendText(text)
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        markedText = NSMutableAttributedString(string: text)
        if keyTextAccumulator == nil { syncPreedit() }
    }

    func unmarkText() {
        guard markedText.length > 0 else { return }
        markedText = NSMutableAttributedString()
        if keyTextAccumulator == nil { syncPreedit() }
    }

    func hasMarkedText() -> Bool { markedText.length > 0 }

    func markedRange() -> NSRange {
        markedText.length > 0 ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
    }

    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface, let window else { return .zero }
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        // libghostty's origin is top-left; AppKit's is bottom-left.
        let rect = NSRect(x: x, y: bounds.height - y, width: width, height: height)
        return window.convertToScreen(convert(rect, to: nil))
    }

    // Swallows unhandled editing commands so AppKit doesn't beep.
    override func doCommand(by selector: Selector) {}
}

// Terminals and browser panes share one id space, so `%N` names either.
@MainActor enum PaneID {
    private static var last = 0

    static func next() -> Int {
        last += 1
        return last
    }
}
