import AppKit
import GhosttyKit

// One tab: a split tree of terminals and browser panes. Always has a terminal. Knows nothing about keys.
final class PaneContainerView: NSView {
    private static var nextID = 1
    let id: Int
    let key: String
    private let app: ghostty_app_t
    private var tree: SplitTree<NSView> {
        didSet { recordHistory(from: oldValue) }
    }
    private var history: [SplitTree<NSView>] = []
    private var future: [SplitTree<NSView>] = []
    private var isUndoing = false
    private var isDraggingDivider = false
    private var overlays: [NSView] = []
    private var headers: [PaneHeaderView] = []
    private var dividers: [DividerView] = []
    private let minPaneSize: CGFloat = 80
    // Commands leave more than dragging does: about 30 columns.
    private let minCommandSize = CGSize(width: 240, height: 120)
    private let resizeStep: CGFloat = 30
    private let bigResizeStep: CGFloat = 150
    private let gap: CGFloat = Theme.look == .floating ? 8 : 1
    // Where the panes go: floating ones keep off the window's edges.
    private var area: CGRect { Theme.look == .floating && bounds.width > 40 && bounds.height > 40 ? bounds.insetBy(dx: 8, dy: 4) : bounds }
    // One behind each pane: its outline, and what shows where a preview is bigger than the pane.
    private var cards: [(pane: NSView, view: NSView)] = []
    private let glow = PassThroughView()
    private weak var glowing: NSView?
    // How the panes would sit after the drop under way.
    private var preview: SplitTree<NSView>?
    // Dropping a pane this near the tab's edge gives it that half of the tab.
    private let edgeDropWidth: CGFloat = 24
    // About 20 columns. The user's own splits stop here.
    private let minSplitSize = CGSize(width: 160, height: 100)
    private let comfortableSize = CGSize(width: 480, height: 360)
    // About 50 columns.
    private let minAutoSize = CGSize(width: 400, height: 180)
    private var lastFocused: NSView?
    // The pane filling the tab for now; the tree keeps everyone's place.
    private(set) weak var maximized: NSView?
    // Pictures of the others under it.
    private var dockHeight: CGFloat {
        guard maximized != nil, preview == nil else { return 0 }
        let height = PaneDock.height(for: paneCount - 1, in: area.width)
        return area.height - height < minCommandSize.height ? 0 : height
    }
    private lazy var dock: PaneDock = {
        let dock = PaneDock()
        dock.onPick = { [weak self] pane in
            // They belong to the pane being left.
            self?.copyMode = nil
            self?.hintViews = []
            self?.focus(pane)
        }
        addSubview(dock)
        return dock
    }()
    private var lastTerminal: TerminalView?
    // Set by renaming; nil means "use the folder name".
    var customName: String?
    // Focus or a pane's cwd changed.
    var onChange: () -> Void = {}
    // The most urgent status among the panes.
    var status: PaneStatus? { panes.compactMap(\.status).max { $0.urgency < $1.urgency } }
    // The last pane closed.
    var onEmpty: () -> Void = {}
    // A pane or the whole tab was closed on purpose.
    var onClosed: (Closed) -> Void = { _ in }
    // Set while closing every pane, so the tab is reported once, whole.
    private var closingSpec: TabSpec?
    private var reported = false
    // A pane is being dragged by its header.
    var onPaneDrag: (PaneHeaderView, PaneDrag) -> Void = { _, _ in }
    var dragSource: NSView? {
        didSet {
            guard dragSource !== oldValue else { return }
            // A drop needs to see where the panes are.
            if dragSource != nil { maximized = nil }
            needsLayout = true
        }
    }
    var showNumbers = false {
        didSet { if showNumbers != oldValue { needsLayout = true } }
    }
    // While saltty waits for a key.
    var faded = false {
        didSet { if faded != oldValue { needsLayout = true } }
    }
    var copyMode: CopyModeView? {
        didSet {
            oldValue?.pane.perform("scroll_to_bottom")
            oldValue?.removeFromSuperview()
            if let copyMode { addSubview(copyMode) }
            needsLayout = true
        }
    }
    // One per pane while hint mode is up, in pane order.
    var hintViews: [HintView] = [] {
        didSet {
            oldValue.forEach { $0.removeFromSuperview() }
            hintViews.forEach { addSubview($0) }
            needsLayout = true
        }
    }

    // Set while the tab is pinned: the file name under ~/.config/saltty/tabs.
    var pinnedFile: String?

    // `pane` is one dragged out of another tab; a browser gets a new terminal in `cwd` beside it.
    init(app: ghostty_app_t, parent: ghostty_surface_t? = nil, spec: TabSpec? = nil, pane: NSView? = nil, cwd: String? = nil, replay: Snapshot? = nil, fork: Bool = false) {
        self.app = app
        id = Self.nextID
        Self.nextID += 1
        key = spec?.key ?? UUID().uuidString
        if let spec {
            let last = replay.flatMap { $0.tab.layout == spec.layout ? $0 : nil }
            var index = 0
            tree = SplitTree(spec.layout) { leaf in
                defer { index += 1 }
                let file = last.flatMap { index < $0.texts.count ? TabStore.replayFile($0.texts[index]) : nil }
                let session = last.flatMap { index < $0.sessions.count ? $0.sessions[index] : nil }
                return Self.pane(for: leaf, app: app, replay: file, resume: session.map { "claude --resume \($0)" + (fork ? " --fork-session" : "") })
            }
            customName = spec.name
        } else {
            tree = .leaf(pane ?? TerminalView(app: app, parent: parent))
        }
        // A saved tab of browser panes alone would have no folder or shell.
        if !tree.panes.contains(where: { $0 is TerminalView }) {
            tree = tree.splitting(tree.panes[0], .left, with: TerminalView(app: app, cwd: cwd))
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        wantsLayer = true
        layer?.backgroundColor = (Theme.look == .floating ? Theme.window : Theme.line).cgColor
        glow.wantsLayer = true
        glow.layer?.backgroundColor = Theme.card.cgColor
        glow.layer?.cornerRadius = Theme.cardRadius + 1
        glow.layer?.borderWidth = 1
        glow.layer?.borderColor = Theme.accent.withAlphaComponent(0.65).cgColor
        glow.layer?.shadowColor = Theme.accent.cgColor
        glow.layer?.shadowOpacity = 0.3
        glow.layer?.shadowRadius = 11
        glow.layer?.shadowOffset = .zero
        glow.isHidden = true
        addSubview(glow)
        tree.panes.forEach(addSubview)
    }

    private static func pane(for leaf: LayoutSpec, app: ghostty_app_t, replay: String? = nil, resume: String? = nil) -> NSView {
        if case .browser(let address, let tabs, let current, let profile) = leaf {
            let urls = (tabs ?? [address]).compactMap(URL.init(string:))
            if !urls.isEmpty { return BrowserPane(urls: urls, current: current ?? 0, profile: profile) }
        }
        if case .pane(let cwd, let command) = leaf {
            return TerminalView(app: app, cwd: cwd, command: command, replay: replay, resume: command == nil ? resume : nil)
        }
        return TerminalView(app: app)
    }

    private func leafSpec(_ pane: NSView) -> LayoutSpec {
        if let saved = (pane as? BrowserPane)?.saved { return saved }
        let terminal = pane as? TerminalView
        return .pane(cwd: terminal?.pwd, command: terminal?.command)
    }

    var spec: TabSpec {
        TabSpec(name: customName, layout: tree.spec(leafSpec), key: key)
    }

    // Splits a closed pane back in beside the focused one.
    func reopen(_ leaf: LayoutSpec) {
        guard let target = focusedPane ?? tree.panes.first else { return }
        insert(Self.pane(for: leaf, app: app), beside: target, .right, focus: true, even: true)
    }

    func snapshot(reason: String) -> Snapshot {
        var texts: [String] = []
        var sessions: [String?] = []
        let layout = tree.spec { pane in
            texts.append((pane as? TerminalView).map { $0.readScreen().suffix(Recorder.maxLines).joined(separator: "\n") } ?? "")
            sessions.append((pane as? TerminalView)?.agentSession)
            return leafSpec(pane)
        }
        return Snapshot(time: Date(), reason: reason, tab: TabSpec(name: customName, layout: layout, key: key), texts: texts, sessions: sessions)
    }

    // Terminals only; `allPanes` has browser panes too.
    var panes: [TerminalView] { tree.panes.compactMap { $0 as? TerminalView } }

    var allPanes: [NSView] { tree.panes }

    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { true }

    var paneCount: Int { tree.panes.count }

    // Each pane's place as fractions of the tab, for a drag preview.
    var outline: [CGRect] {
        tree.frames(in: CGRect(x: 0, y: 0, width: 1, height: 1), gap: 0).map(\.1)
    }

    // Only a terminal of this tab; another tab's focus doesn't count.
    var focused: TerminalView? { focusedPane as? TerminalView }

    // A terminal or browser pane of this tab.
    var focusedPane: NSView? {
        guard let view = window?.firstResponder as? NSView else { return nil }
        // A browser's address bar sits in its header, not in the pane.
        return tree.panes.first { pane in
            view.isDescendant(of: pane) || headers.contains { $0.pane === pane && view.isDescendant(of: $0) }
        }
    }

    // The terminal that names this tab and gives its folder.
    var mainPane: TerminalView { lastTerminal ?? panes[0] }
    // Where notes for an agent go.
    var agentPane: TerminalView { panes.first(where: \.hasAgent) ?? mainPane }
    var hasAgent: Bool { panes.contains(where: \.hasAgent) }
    // The one an answer is for.
    var askingPane: TerminalView? { panes.first { $0.hasAgent && $0.status == .waiting } ?? panes.first(where: \.hasAgent) }

    func restoreFocus() {
        focus(lastFocused ?? mainPane)
    }

    func focus(_ pane: NSView) {
        if let browser = pane as? BrowserPane { browser.page.webView.takeFocus() } else { window?.makeFirstResponder(pane) }
    }

    func toggleMaximized() {
        let before = paneLayers
        let pane = maximized ?? focusedPane
        maximized = maximized == nil && paneCount > 1 ? focusedPane : nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        let moving = [pane, headers.first { $0.pane === pane }, cards.first { $0.pane === pane }?.view, glow]
        settle(from: before.filter { old in moving.contains { $0 === old.view } })
    }

    func restoreMaximized() {
        if maximized != nil { toggleMaximized() }
    }

    func isShown(_ pane: NSView) -> Bool { maximized == nil || maximized === pane }

    override func layout() {
        super.layout()
        if paneCount == 1 || !tree.panes.contains(where: { $0 === maximized }) { maximized = nil }
        // Going to another pane shows that one instead.
        if maximized != nil, let focusedPane { maximized = focusedPane }
        var full = area
        full.size.height -= dockHeight
        let real = tree.frames(in: area, gap: gap).map { pane, slot in
            // The rest wait out of sight at their size: hiding them would pause web pages, and resizing redraws shells.
            (pane, maximized == nil ? slot : maximized === pane ? full : slot.offsetBy(dx: bounds.width * 2, dy: 0))
        }
        // A preview may hold panes of another tab.
        for (pane, slot) in preview?.frames(in: area, gap: gap) ?? real where pane.superview === self {
            let header = PaneHeaderView.height(of: pane, paneCount: paneCount)
            let headerView = headerView(for: pane)
            // A lone terminal has a grip to drag it by, over its top edge.
            headerView.isGrip = header == 0 && pane is TerminalView
            headerView.isHidden = header == 0 && !headerView.isGrip
            headerView.frame = headerView.isGrip
                ? NSRect(x: slot.midX - 30, y: slot.minY, width: 60, height: 14)
                : NSRect(x: slot.minX, y: slot.minY, width: slot.width, height: header)
            let frame = NSRect(x: slot.minX, y: slot.minY + header, width: slot.width, height: max(0, slot.height - header))
            // While previewing, a pane keeps its size and is cut to fit, so no shell redraws until the drop.
            let size = preview == nil ? nil : real.first { $0.0 === pane }.map { NSSize(width: $0.1.width, height: max(0, $0.1.height - header)) }
            pane.frame = NSRect(origin: frame.origin, size: size ?? frame.size)
            pane.roundCorners(Theme.cardRadius, top: header == 0)
            headerView.roundCorners(headerView.isGrip ? 0 : Theme.cardRadius, bottom: false)
            pane.layer?.mask = size.map { cut($0, to: frame.size) }
            let card = cardView(for: pane)
            card.frame = Theme.look == .floating ? slot.insetBy(dx: -1, dy: -1) : slot
        }
        for overlay in [copyMode].compactMap({ $0 }) + hintViews { overlay.roundCorners(Theme.cardRadius, top: paneCount == 1) }
        copyMode?.frame = copyMode?.pane.frame ?? .zero
        for view in hintViews { view.frame = view.pane.frame }
        updateDividers()
        updateOverlays()
        onChange()
    }

    private func cut(_ size: NSSize, to shown: NSSize) -> CALayer {
        let mask = CALayer()
        mask.backgroundColor = .black
        // Panes aren't flipped, so what's kept hangs from the top.
        mask.frame = CGRect(x: 0, y: size.height - shown.height, width: min(size.width, shown.width), height: shown.height + Theme.cardRadius)
        mask.cornerRadius = Theme.cardRadius
        return mask
    }

    private func cardView(for pane: NSView) -> NSView {
        if let card = cards.first(where: { $0.pane === pane }) { return card.view }
        let view = PassThroughView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.card.cgColor
        view.layer?.cornerRadius = Theme.cardRadius + 1
        view.layer?.borderColor = Theme.line.cgColor
        view.layer?.borderWidth = Theme.look == .floating ? 1 : 0
        addSubview(view, positioned: .below, relativeTo: glow)
        cards.append((pane, view))
        return view
    }

    // Glides to the pane that takes focus.
    private func updateGlow(on focused: NSView?) {
        guard Theme.look == .floating, paneCount > 1, let focused, focused !== dragSource,
              let card = cards.first(where: { $0.pane === focused })?.view else {
            glow.isHidden = true
            return
        }
        let old = glow.shownFrame
        let glides = !glow.isHidden && glowing !== focused
        glow.frame = card.frame
        glow.alphaValue = faded ? 0.35 : 1
        if glides { glow.spring(from: old) }
        glowing = focused
        glow.isHidden = false
    }

    // One per split, kept across layouts so a drag in progress survives.
    private func updateDividers() {
        let lines = tree.dividers(in: area, gap: gap)
        while dividers.count > lines.count {
            dividers.removeLast().removeFromSuperview()
            isDraggingDivider = false
        }
        while dividers.count < lines.count {
            let divider = DividerView()
            divider.onDrag = { [weak self, unowned divider] point in self?.drag(divider, to: point) }
            divider.onRelease = { [weak self] in self?.isDraggingDivider = false }
            addSubview(divider)
            dividers.append(divider)
        }
        for (divider, line) in zip(dividers, lines) {
            divider.path = line.path
            divider.axis = line.axis
            divider.isHidden = maximized != nil
            // A thin line is too hard to hit; a floating gap is wide enough.
            let grab: CGFloat = gap < 4 ? -3 : 0
            divider.frame = line.frame.insetBy(dx: line.axis == .horizontal ? grab : 0, dy: line.axis == .vertical ? grab : 0)
        }
    }

    private func drag(_ divider: DividerView, to point: CGPoint) {
        resize(divider.path) { rect, axis, _ in
            axis == .horizontal ? point.x - rect.minX - gap / 2 : point.y - rect.minY - gap / 2
        }
        isDraggingDivider = true
    }

    func resize(_ direction: Direction, big: Bool) {
        guard let pane = focusedPane, let path = tree.divider(of: pane, direction) else { return }
        let step = big ? bigResizeStep : resizeStep
        resize(path) { _, _, size in size + (direction.isForward ? step : -step) }
    }

    private func resize(_ path: SplitTree<NSView>.Path, firstSize: (CGRect, Axis, CGFloat) -> CGFloat) {
        tree = tree.resizing(path, in: area, gap: gap, minSize: minPaneSize, firstSize: firstSize)
        needsLayout = true
    }

    // The first of `axes` along which `pane` already spans the tab.
    func fullAxis(of pane: NSView, among axes: [Axis]) -> Axis? {
        axes.first { tree.sizing(pane, $0, to: 0, in: area, gap: gap, minSize: 0) == nil }
    }

    // Percentages of the whole tab, like the sizes in `describe`. All or nothing: returns what the pane
    // got for each, or nil when it already spans one of the axes.
    func resize(_ pane: NSView, to wanted: [(axis: Axis, percent: Int)]) -> [Int]? {
        var sized = tree
        for (axis, percent) in wanted {
            let size = axis.length(of: area) * CGFloat(percent) / 100
            let minimum = axis.length(of: minCommandSize)
            guard let next = sized.sizing(pane, axis, to: size, in: area, gap: gap, minSize: minimum) else { return nil }
            sized = next
        }
        arrange(sized)
        guard let frame = tree.frames(in: area, gap: gap).first(where: { $0.0 === pane })?.1 else { return nil }
        return wanted.map { percent($0.axis.length(of: frame), of: $0.axis.length(of: area)) }
    }

    func move(_ pane: NSView, _ direction: Direction, of target: NSView) {
        arrange(tree.moving(pane, direction, of: target, in: area, gap: gap))
    }

    // Layout changes are undoable. A split starts the history over; a closed pane leaves the older layouts.
    private func recordHistory(from old: SplitTree<NSView>) {
        guard !isUndoing else { return }
        let before = old.panes, now = tree.panes
        let gone = before.filter { pane in !now.contains { $0 === pane } }
        if now.contains(where: { pane in !before.contains { $0 === pane } }) {
            history = []
            future = []
        } else if !gone.isEmpty {
            history = compacted(history.compactMap { gone.reduce($0 as SplitTree<NSView>?) { $0?.removing($1) } })
            future = compacted(future.compactMap { gone.reduce($0 as SplitTree<NSView>?) { $0?.removing($1) } })
        } else if !isDraggingDivider, !Self.same(old, tree) {
            history.append(old)
            future = []
        }
    }

    // Drops snapshots that match their neighbour toward the current layout.
    private func compacted(_ list: [SplitTree<NSView>]) -> [SplitTree<NSView>] {
        var kept: [SplitTree<NSView>] = []
        var previous = tree
        for snapshot in list.reversed() where !Self.same(snapshot, previous) {
            kept.append(snapshot)
            previous = snapshot
        }
        return kept.reversed()
    }

    private static func same(_ a: SplitTree<NSView>, _ b: SplitTree<NSView>) -> Bool {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let (x, y) = (a.frames(in: unit, gap: 0), b.frames(in: unit, gap: 0))
        return x.count == y.count && zip(x, y).allSatisfy { $0.0 === $1.0 && $0.1 == $1.1 }
    }

    func undoLayout() {
        guard let previous = history.popLast() else { return }
        future.append(tree)
        restore(previous)
    }

    func redoLayout() {
        guard let next = future.popLast() else { return }
        history.append(tree)
        restore(next)
    }

    private func restore(_ layout: SplitTree<NSView>) {
        isUndoing = true
        arrange(layout)
        isUndoing = false
    }

    func evenOut() {
        arrange(tree.evened(in: area, gap: gap))
    }

    func apply(_ layout: PaneLayout) {
        arrange(tree.arranged(layout, main: focusedPane, in: area, gap: gap))
    }

    // MARK: Dragging

    // A nil pane is the whole tab.
    typealias DropTarget = (pane: NSView?, zone: DropZone)

    // What dropping `pane` at this window point would do; nil over itself or off the tab.
    func dropTarget(for pane: NSView, at point: NSPoint) -> DropTarget? {
        let local = convert(point, from: nil)
        if tree.panes.contains(where: { $0 !== pane }), let edge = DropZone.edge(at: local, in: bounds, width: edgeDropWidth) {
            return (nil, .side(edge))
        }
        guard let (other, frame) = tree.frames(in: area, gap: gap).first(where: { $0.1.insetBy(dx: -gap / 2, dy: -gap / 2).contains(local) }),
              other !== pane else { return nil }
        // Panes of different tabs don't trade places.
        return (other, DropZone(at: local, in: frame, canSwap: tree.panes.contains { $0 === pane }))
    }

    // The tree after `moved`, from here or elsewhere, is dropped on `target`.
    private func dropping(_ moved: SplitTree<NSView>, on target: DropTarget) -> SplitTree<NSView>? {
        let panes = moved.panes
        if panes.count == 1, tree.panes.contains(where: { $0 === panes[0] }) {
            switch (target.pane, target.zone) {
            case (let other?, .swap): return tree.swapping(panes[0], other)
            case (let other?, .side(let direction)): return tree.moving(panes[0], direction, of: other, in: area, gap: gap)
            case (nil, .side(let direction)): return tree.moving(panes[0], toEdge: direction)
            case (nil, .swap): return nil
            }
        }
        guard case .side(let direction) = target.zone else { return nil }
        return joining(moved, beside: target.pane, direction, even: true)
    }

    private func joining(_ new: SplitTree<NSView>, beside target: NSView?, _ direction: Direction, even: Bool) -> SplitTree<NSView> {
        guard let target else { return tree.adding(new, direction) }
        let joined = tree.splitting(target, direction, with: new)
        // A whole tab's panes keep their own shape.
        guard even, new.panes.count == 1 else { return joined }
        return joined.evening(direction.axis, around: new.panes[0], in: area, gap: gap)
    }

    // Where what's dropped would end up.
    func landing(of moved: SplitTree<NSView>, on target: DropTarget) -> CGRect? {
        guard let new = dropping(moved, on: target) else { return nil }
        let panes = moved.panes
        let frames = new.frames(in: area, gap: gap).filter { frame in panes.contains { $0 === frame.0 } }.map(\.1)
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    func landing(of pane: NSView, on target: DropTarget) -> CGRect? { landing(of: .leaf(pane), on: target) }

    func slot(of pane: NSView) -> CGRect? { tree.frames(in: area, gap: gap).first { $0.0 === pane }?.1 }

    // The panes make room for what's being dragged; nil puts them back.
    func makeRoom(for pane: NSView, on target: DropTarget) { show(preview: dropping(.leaf(pane), on: target)) }
    func makeRoom(for other: PaneContainerView, on target: DropTarget) { show(preview: dropping(other.tree, on: target)) }
    func close(up pane: NSView) { show(preview: tree.removing(pane)) }
    func putBack(animated: Bool = true) { show(preview: nil, animated: animated) }

    private func show(preview new: SplitTree<NSView>?, animated: Bool = true) {
        switch (preview, new) {
        case (nil, nil): return
        case (let old?, let new?) where Self.same(old, new): return
        default: break
        }
        let before = paneLayers
        preview = new
        needsLayout = true
        layoutSubtreeIfNeeded()
        if animated { settle(from: before, scaling: false) }
    }

    func landing(of other: PaneContainerView, on target: DropTarget) -> CGRect? { landing(of: other.tree, on: target) }

    func highlight(_ frame: CGRect?) {
        guard let frame else { return dropHighlight.removeFromSuperview() }
        if dropHighlight.superview == nil {
            dropHighlight.frame = frame
            addSubview(dropHighlight)
        } else if frame != highlighted {
            let old = dropHighlight.shownFrame
            dropHighlight.frame = frame
            dropHighlight.spring(from: old)
        }
        highlighted = frame
    }

    var paneLayers: [(view: NSView, frame: CGRect)] {
        tree.panes.map { pane in
            let shown = pane.shownFrame
            // Cut to fit a preview: only that part is seen.
            return (pane, pane.layer?.mask.map { CGRect(origin: shown.origin, size: $0.bounds.size) } ?? shown)
        } + headers.map { ($0, $0.shownFrame) } + cards.map { ($0.view, $0.view.shownFrame) } + [(glow, glow.shownFrame)]
    }

    func settle(from old: [(view: NSView, frame: CGRect)], scaling: Bool = true) {
        layoutSubtreeIfNeeded()
        for (view, from) in old where view.superview === self && view.layer?.frame != from { view.spring(from: from, scaling: scaling) }
    }

    // `panes` take over from the drag's card, at this place on screen.
    func land(_ panes: [NSView], from card: CGRect?) {
        guard let card, let window, !isHidden else { return }
        layoutSubtreeIfNeeded()
        let slots = panes.compactMap(slot(of:))
        guard let first = slots.first else { return }
        let to = slots.reduce(first) { $0.union($1) }
        fly(panes, from: convert(window.convertFromScreen(card), from: nil), to: to)
    }

    private func fly(_ panes: [NSView], from: CGRect, to: CGRect) {
        let (x, y) = (from.width / to.width, from.height / to.height)
        let views = panes + headers.filter { header in panes.contains { $0 === header.pane } } as [NSView]
            + cards.filter { card in panes.contains { $0 === card.pane } }.map(\.view) + (panes.contains { $0 === glowing } ? [glow] : [])
        for view in views {
            let f = view.frame
            view.spring(from: CGRect(x: from.minX + (f.minX - to.minX) * x, y: from.minY + (f.minY - to.minY) * y, width: f.width * x, height: f.height * y))
            // Over its neighbours until it's home.
            view.layer?.zPosition = 5
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { MainActor.assumeIsolated { views.forEach { $0.layer?.zPosition = 0 } } }
    }

    func drop(_ pane: NSView, on target: DropTarget) {
        guard tree.panes.contains(where: { $0 === pane }), let new = dropping(.leaf(pane), on: target) else { return }
        arrange(new)
        focus(pane)
    }

    // Takes in another tab's panes, shells and all; the caller removes that tab.
    func absorb(_ other: PaneContainerView, on target: DropTarget) {
        guard let new = dropping(other.tree, on: target) else { return }
        other.copyMode = nil
        other.hintViews = []
        for pane in other.tree.panes {
            pane.removeFromSuperview()
            pane.layer?.mask = nil
            pane.alphaValue = 1
            addSubview(pane, positioned: .above, relativeTo: glow)
        }
        arrange(new)
        focus(other.tree.panes[0])
    }

    // Takes `pane` out without ending it. A tab left with no terminal gets a new one in its place.
    func detach(_ pane: NSView) {
        let cwd = (pane as? TerminalView)?.pwd ?? mainPane.pwd
        let wasFocused = focusedPane === pane
        copyMode = nil
        hintViews = []
        if lastFocused === pane { lastFocused = nil }
        if lastTerminal === pane { lastTerminal = nil }
        if let rest = tree.removing(pane), rest.panes.contains(where: { $0 is TerminalView }) {
            tree = rest
        } else {
            let terminal = TerminalView(app: app, cwd: cwd)
            addSubview(terminal, positioned: .above, relativeTo: glow)
            tree = tree.swapping(pane, terminal)
        }
        pane.removeFromSuperview()
        pane.layer?.mask = nil
        pane.alphaValue = 1
        needsLayout = true
        layoutSubtreeIfNeeded()
        if wasFocused { restoreFocus() }
    }

    // A nil target is the whole tab.
    func adopt(_ pane: NSView, beside target: NSView?, _ direction: Direction) {
        insert(pane, beside: target, direction, focus: false, even: true)
    }

    private var highlighted = CGRect.zero
    private lazy var dropHighlight: NSView = {
        let view = PassThroughView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.2).cgColor
        view.layer?.borderColor = Theme.accent.cgColor
        view.layer?.borderWidth = 1
        view.layer?.cornerRadius = Theme.cardRadius
        return view
    }()

    private func arrange(_ new: SplitTree<NSView>) {
        tree = new
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func updateOverlays() {
        overlays.forEach { $0.removeFromSuperview() }
        overlays = []
        headers.filter { header in !tree.panes.contains { $0 === header.pane } }.forEach { $0.removeFromSuperview() }
        headers.removeAll { $0.superview == nil }
        cards.removeAll { card in
            guard !tree.panes.contains(where: { $0 === card.pane }) else { return false }
            card.view.removeFromSuperview()
            return true
        }
        let focused = focusedPane
        if let focused { lastFocused = focused }
        if let terminal = focused as? TerminalView { lastTerminal = terminal }
        let alpha: CGFloat = faded ? 0.35 : 1
        for (i, pane) in tree.panes.enumerated() {
            // The dragged pane is on the pointer; the edge to edge look dims the terminals you aren't in.
            let lifted = pane === dragSource
            let dims = Theme.look == .refined && focused != nil && pane !== focused && pane is TerminalView
            pane.alphaValue = lifted ? 0 : dims ? min(alpha, 0.75) : alpha
            cardView(for: pane).alphaValue = lifted ? 0 : 1
            let header = headerView(for: pane)
            header.alphaValue = lifted ? 0 : alpha
            header.update(index: i + 1, focused: pane === focused, of: pane === maximized ? paneCount : nil)
            if showNumbers, i < 9 {
                add(numberBadge(i + 1, at: pane.frame.origin), above: pane)
            }
        }
        for pane in panes where pane !== dragSource && pane.commands.contains(where: { $0.exitCode > 0 }) {
            let marks = FailureMarks(pane: pane)
            pane.failureMarks = marks
            add(marks, above: pane)
        }
        updateGlow(on: focused)
        updateDock()
    }

    private func updateDock() {
        // Those coming back grow out of their pictures.
        let back = tree.panes.filter(isShown).compactMap { pane in dock.thumb(of: pane).map { (pane, $0.shownFrame) } }
        let others = dockHeight == 0 ? [] : tree.panes.enumerated().filter { !isShown($1) }.map { (header: headerView(for: $1), number: $0 + 1) }
        // On screen they are still where they were.
        dock.show(others, in: area) { cardView(for: $0).shownFrame }
        dock.frame = bounds
        dock.alphaValue = faded ? 0.35 : 1
        for (pane, from) in back { slot(of: pane).map { fly([pane], from: from, to: maximized == nil ? $0 : cardView(for: pane).frame) } }
    }

    private func add(_ overlay: NSView, above pane: NSView) {
        addSubview(overlay, positioned: .above, relativeTo: pane)
        overlays.append(overlay)
    }

    private func headerView(for pane: NSView) -> PaneHeaderView {
        if let header = headers.first(where: { $0.pane === pane }) { return header }
        let header = PaneHeaderView(pane: pane)
        header.onDrag = { [weak self, unowned header] drag in self?.onPaneDrag(header, drag) }
        addSubview(header)
        headers.append(header)
        return header
    }

    private func numberBadge(_ n: Int, at origin: CGPoint) -> NSView {
        let size: CGFloat = 36
        let label = NSTextField(labelWithString: "\(n)")
        label.font = .monospacedSystemFont(ofSize: 20, weight: .bold)
        label.textColor = Theme.window
        label.alignment = .center
        label.sizeToFit()
        label.frame = NSRect(x: 0, y: (size - label.frame.height) / 2, width: size, height: label.frame.height)
        let badge = PassThroughView(frame: NSRect(x: origin.x + 8, y: origin.y + 8, width: size, height: size))
        badge.wantsLayer = true
        badge.layer?.backgroundColor = Theme.accent.cgColor
        badge.layer?.cornerRadius = 8
        badge.addSubview(label)
        return badge
    }

    // MARK: Panes

    func split(_ direction: Direction) {
        guard let target = focusedPane, let slot = slot(of: target) else { return }
        let axis = direction.axis
        guard (axis.length(of: slot) - gap) / 2 >= axis.length(of: minSplitSize) else { return bounce(target) }
        restoreMaximized()
        split(target, direction)
    }

    // No room to split it.
    private func bounce(_ pane: NSView) {
        let frame = cardView(for: pane).frame
        fly([pane], from: frame.insetBy(dx: min(8, frame.width / 10), dy: min(8, frame.height / 10)), to: frame)
    }

    // Where a command's new pane fits best. The user's focused pane is only split by its own command.
    func roomiestSplit(for caller: NSView) -> (pane: NSView, direction: Direction)? {
        let focused = focusedPane ?? lastFocused
        let others = tree.panes.filter { $0 !== caller && $0 !== focused }
        return tree.roomiestSplit(of: [caller] + others, adding: NSView(), in: area, gap: gap, comfortable: comfortableSize, minimum: minAutoSize)
    }

    // Beside a browser pane, the new terminal starts in the tab's folder.
    // `source` is the pane whose folder and settings the new one takes, by default `target`.
    @discardableResult
    func split(
        _ target: NSView, _ direction: Direction, cwd: String? = nil, command: String? = nil, focus: Bool = true, even: Bool = false,
        from source: NSView? = nil
    ) -> TerminalView? {
        let parent = ((source ?? target) as? TerminalView)?.surface
        let pane = TerminalView(app: app, parent: parent, cwd: cwd ?? (parent == nil ? mainPane.pwd : nil), command: command)
        insert(pane, beside: target, direction, focus: focus, even: even)
        return pane
    }

    // Reuses `pane`, else this tab's first browser pane, unless `split` asks for a new one; never takes focus.
    @discardableResult
    func openBrowser(
        _ url: URL, beside target: NSView, split: Direction? = nil, in pane: BrowserPane? = nil,
        replace: Bool = false, owner: Int? = nil, new: Bool = false, profile: String? = nil
    ) -> BrowserPane {
        let match = pane.flatMap { $0.profile == profile ? $0 : nil }
            ?? tree.panes.lazy.compactMap({ $0 as? BrowserPane }).first { $0.profile == profile }
        if split == nil, let browser = match {
            browser.show(url, replace: replace, owner: owner, new: new)
            return browser
        }
        let browser = BrowserPane(url: url, profile: profile)
        browser.page.owner = owner
        insert(browser, beside: target, split ?? .right, focus: false, even: true)
        return browser
    }

    // The one already open, else a new browser tab; never takes focus.
    @discardableResult
    func openReview(_ url: URL, beside target: NSView, split: Direction? = nil) -> BrowserPane {
        let browsers = tree.panes.compactMap { $0 as? BrowserPane }
        for browser in browsers {
            guard let index = browser.pages.firstIndex(where: { $0.url == url }) else { continue }
            browser.select(index)
            return browser
        }
        return openBrowser(url, beside: target, split: split, in: browsers.first, new: true, profile: browsers.first?.profile)
    }

    // The one already showing `binary` in any tab, else a new pane; never takes focus.
    func openMirror(_ binary: URL, beside target: NSView, _ direction: Direction) -> MirrorPane {
        if let open = WindowView.all.flatMap(\.tabs).flatMap(\.allPanes).lazy.compactMap({ $0 as? MirrorPane }).first(where: { $0.binary == binary }) { return open }
        let mirror = MirrorPane(binary: binary)
        insert(mirror, beside: target, direction, focus: false, even: true)
        return mirror
    }

    static func id(of pane: NSView) -> Int? {
        (pane as? TerminalView)?.id ?? (pane as? BrowserPane)?.id ?? (pane as? MirrorPane)?.id
    }

    private func percent(_ value: CGFloat, of total: CGFloat) -> Int { Int((value / max(total, 1) * 100).rounded()) }

    // For `saltty panes`: one line per pane in `g`+number order, so an agent can pick where to put things.
    func describe(caller: NSView?) -> String {
        let focused = focusedPane
        let size = area.size
        let lines = tree.frames(in: area, gap: gap).map { pane, frame in
            var parts = ["%\(Self.id(of: pane) ?? 0)"]
            if let terminal = pane as? TerminalView {
                parts += ["terminal", "\"\(terminal.title ?? terminal.processName ?? "")\""]
            } else if let browser = pane as? BrowserPane {
                parts += ["browser", "\"\(browser.page.label)\""]
                if let profile = browser.profile { parts.append("profile=\(profile)") }
                if browser.pages.count > 1 { parts.append("tabs=\(browser.pages.count)") }
            } else if let mirror = pane as? MirrorPane {
                parts += ["mirror", "\"\(mirror.binary.path)\""]
            }
            parts += [
                "x=\(percent(frame.minX - area.minX, of: size.width))%", "y=\(percent(frame.minY - area.minY, of: size.height))%",
                "w=\(percent(frame.width, of: size.width))%", "h=\(percent(frame.height, of: size.height))%",
                "points=\(Int(frame.width))x\(Int(frame.height))",
            ]
            if let grid = (pane as? TerminalView)?.gridSize { parts.append("cells=\(grid.columns)x\(grid.rows)") }
            if let terminal = pane as? TerminalView {
                if let pwd = terminal.pwd { parts.append("cwd=\(pwd)") }
                if let status = terminal.status { parts.append("status=\(status.rawValue)") }
            }
            if let url = (pane as? BrowserPane)?.page.url { parts.append("url=\(url.absoluteString)") }
            if pane === focused { parts.append("focused") }
            if pane === maximized { parts.append("maximized") }
            if pane === caller { parts.append("you") }
            return parts.joined(separator: " ")
        }
        let name = customName ?? mainPane.pwd.map { ($0 as NSString).lastPathComponent } ?? "~"
        return (["tab @\(id) \"\(name)\" points=\(Int(size.width))x\(Int(size.height))"] + lines).joined(separator: "\n")
    }

    private func insert(_ pane: NSView, beside target: NSView?, _ direction: Direction, focus: Bool, even: Bool) {
        tree = joining(.leaf(pane), beside: target, direction, even: even)
        history = []
        future = []
        addSubview(pane, positioned: .above, relativeTo: glow)
        needsLayout = true
        layoutSubtreeIfNeeded()
        if focus { self.focus(pane) }
        onChange()
    }

    // Maximized, the split is out of sight, so directions follow the pictures' order.
    private func neighbor(of pane: NSView, _ direction: Direction) -> NSView? {
        maximized == nil ? tree.neighbor(of: pane, direction, in: area, gap: gap) : tree.adjacent(to: pane, direction)
    }

    func focus(_ direction: Direction, atEdge edge: PaneEdge) {
        guard let from = focusedPane else { return }
        if let to = neighbor(of: from, direction) {
            focus(to)
            return
        }
        if let guest = MirrorGuest.shared { return guest.leave(direction) }
        switch edge {
        case .stop: break
        case .wrap:
            let to = maximized == nil ? tree.wrapped(from: from, direction, in: area, gap: gap) : tree.adjacent(to: from, direction, wrap: true)
            if let to { focus(to) }
        case .split: split(direction)
        }
    }

    func movePane(_ direction: Direction) {
        guard let from = focusedPane, let to = neighbor(of: from, direction) else { return }
        drop(from, on: (to, .swap))
    }

    // Numbers follow the tree: left before right, top before bottom.
    func focus(number: Int) {
        let panes = tree.panes
        guard (1...panes.count).contains(number) else { return }
        focus(panes[number - 1])
    }

    // A terminal asks Ghostty first, which confirms if a process is running; a browser pane just closes.
    func closeFocused() {
        if let surface = focused?.surface {
            ghostty_surface_request_close(surface)
        } else if let browser = focusedPane {
            close(browser, confirm: false)
        }
    }

    func closeAll() {
        let busy = tree.panes.contains { ($0 as? TerminalView)?.surface.map(ghostty_surface_needs_confirm_quit) ?? false }
        if busy {
            let alert = NSAlert()
            alert.messageText = "Close tab?"
            alert.informativeText = "A process is still running in this tab."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        closingSpec = spec
        tree.panes.forEach { close($0, confirm: false) }
        closingSpec = nil
    }

    // `record` is false for closes that aren't the user's, so Reopen skips them.
    func close(_ pane: NSView, confirm: Bool, record: Bool = true) {
        guard tree.panes.contains(where: { $0 === pane }) else { return }
        if confirm {
            let alert = NSAlert()
            alert.messageText = "Close pane?"
            alert.informativeText = "A process is still running in this pane."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        // While the others can still be put back in place.
        headerView(for: pane).cancelDrag()
        let wasFocused = focusedPane === pane
        let closed = closingSpec ?? spec
        let leaf = leafSpec(pane)
        if copyMode?.pane === pane { copyMode = nil }
        hintViews = []
        pane.removeFromSuperview()
        (pane as? TerminalView)?.close()
        (pane as? MirrorPane)?.stop()
        if lastFocused === pane { lastFocused = nil }
        if lastTerminal === pane { lastTerminal = nil }
        // The last terminal takes the tab with it, browser panes and all.
        guard let rest = tree.removing(pane), rest.panes.contains(where: { $0 is TerminalView }) else {
            if record, !reported { onClosed(.tab(closed, pinnedFile: pinnedFile)) }
            reported = true
            tree.panes.forEach { ($0 as? MirrorPane)?.stop() }
            onEmpty()
            return
        }
        if record, closingSpec == nil { onClosed(.pane(leaf)) }
        tree = rest
        needsLayout = true
        if wasFocused { restoreFocus() }
    }
}

// Lets clicks through to the pane underneath.
class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// A strip over a split's line, above the panes so they can't take the drag.
private final class DividerView: NSView {
    var path: SplitTree<NSView>.Path = []
    var axis = Axis.horizontal
    var onDrag: (CGPoint) -> Void = { _ in }
    var onRelease: () -> Void = {}

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: axis == .horizontal ? .resizeLeftRight : .resizeUpDown)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) { onRelease() }

    override func mouseDragged(with event: NSEvent) {
        onDrag(superview?.convert(event.locationInWindow, from: nil) ?? .zero)
    }
}
