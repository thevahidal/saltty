import AppKit

// Where a pane dragged by its header can go.
extension WindowView {
    private enum PaneTarget {
        // Beside or in place of a pane that's on screen, or at an edge of its tab.
        case pane(PaneContainerView, PaneContainerView.DropTarget)
        // Into a browser pane's tabs.
        case merge(BrowserPane, at: Int)
        // Into a tab picked in a bar.
        case join(PaneContainerView)
        case newTab(WindowView)
        case newWindow
    }

    func dragPane(_ header: PaneHeaderView, in tab: PaneContainerView, _ drag: PaneDrag) {
        draggedHeader = header
        let pane = header.pane, page = header.draggedPage
        switch drag {
        case .moved(let point):
            let target = target(for: pane, page: page, from: tab, at: point)
            Self.clearPaneMarks(keeping: target)
            switch target {
            case .pane(let other, let drop): other.highlight(drop)
            case .merge(let onto, let index):
                onto.header?.strip.openGap(at: index)
                (onto.superview as? PaneContainerView)?.highlight((onto, .swap))
            case .join(let other):
                for view in Self.all { view.bar.mark(view.tabs.firstIndex { $0 === other }.map { .tab($0) }) }
            case .newTab(let view): view.bar.mark(.newTab)
            case .newWindow, nil: break
            }
            // A dragged tab leaves its pane usable as a target.
            tab.dragSource = page == nil ? pane : nil
            DragPreview.show(page?.label ?? header.title, at: point)
        case .dropped(let point):
            let target = target(for: pane, page: page, from: tab, at: point)
            endPaneDrag(from: tab)
            guard let target else { break }
            // After the mouse event finishes: this removes the header it came from.
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab else { return }
                let before = Self.all.filter { !$0.tabs.isEmpty }.map { ($0.panes, $0.panes.paneLayers) }
                self.move(pane, page: page, from: tab, to: target, at: point)
                before.forEach { $0.settle(from: $1) }
            }
        case .cancelled:
            endPaneDrag(from: tab)
        }
    }

    private func endPaneDrag(from tab: PaneContainerView) {
        DragPreview.hide()
        Self.clearPaneMarks(keeping: nil)
        tab.dragSource = nil
    }

    // nil is a new window.
    func moveFocusedPane(toWindow number: Int?) {
        guard let pane = panes.focusedPane else { return }
        guard let number else { return move(pane, from: panes, to: .newWindow, at: nil) }
        let all = Self.all
        guard all.indices.contains(number - 1), all[number - 1] !== self else { return }
        move(pane, from: panes, to: .join(all[number - 1].panes), at: nil)
    }

    // The target's own mark stays, so it can glide to its next place.
    private static func clearPaneMarks(keeping target: PaneTarget?) {
        var highlighted: PaneContainerView?
        var merging: BrowserPane?
        if case .pane(let tab, _) = target { highlighted = tab }
        if case .merge(let pane, _) = target { (merging, highlighted) = (pane, pane.superview as? PaneContainerView) }
        for view in all {
            view.bar.mark(nil)
            for tab in view.tabs {
                if tab !== highlighted { tab.highlight(nil) }
                for case let pane as BrowserPane in tab.allPanes where pane !== merging { pane.header?.strip.openGap(at: nil) }
            }
        }
    }

    // nil where a drop would do nothing. `page` is a single browser tab being dragged out of `pane`.
    private func target(for pane: NSView, page: BrowserView?, from tab: PaneContainerView, at point: NSPoint) -> PaneTarget? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: DragPreview.windowNumber)
        guard let view = Self.all.first(where: { $0.window?.windowNumber == number }), let window = view.window else {
            return .newWindow
        }
        if let spot = view.bar.spot(at: point) {
            guard case .tab(let index) = spot else { return .newTab(view) }
            return view.tabs[index] === tab ? nil : .join(view.tabs[index])
        }
        let shown = view.panes, inWindow = window.convertPoint(fromScreen: point)
        if let browser = pane as? BrowserPane {
            let others = shown.allPanes.compactMap { $0 as? BrowserPane }.filter { $0 !== browser && $0.profile == browser.profile }
            for onto in others {
                if let index = onto.header?.strip.index(at: inWindow) { return .merge(onto, at: index) }
            }
            // A single tab also merges when let go in the middle of a page.
            if page != nil, let onto = others.first(where: { $0.bounds.contains($0.convert(inWindow, from: nil)) }),
               DropZone(at: onto.convert(inWindow, from: nil), in: onto.bounds) == .swap {
                return .merge(onto, at: onto.pages.count)
            }
        }
        return shown.dropTarget(for: page ?? pane, at: inWindow).map { .pane(shown, $0) }
    }

    private func move(_ pane: NSView, page: BrowserView? = nil, from tab: PaneContainerView, to target: PaneTarget, at point: NSPoint?) {
        // It may have closed since it was let go.
        guard tab.allPanes.contains(where: { $0 === pane }) else { return }
        let browser = pane as? BrowserPane
        let taken = page.flatMap { page in browser?.pages.firstIndex { $0 === page } }
        guard page == nil || taken != nil && (browser?.pages.count ?? 0) > 1 else { return }
        // What moves: the pane, or a new one around the dragged tab.
        func take() -> NSView {
            if let browser, let taken, let page = browser.detach(taken) { return BrowserPane(page: page, profile: browser.profile) }
            tab.detach(pane)
            return pane
        }
        let cwd = tab.mainPane.pwd
        let destination: PaneContainerView
        let moved: NSView
        switch target {
        case .pane(let other, let drop):
            if let target = drop.pane, !other.allPanes.contains(where: { $0 === target }) { return }
            if page == nil, other === tab { return tab.drop(pane, on: drop) }
            guard case .side(let direction) = drop.zone else { return }
            moved = take()
            other.adopt(moved, beside: drop.pane, direction)
            destination = other
        case .merge(let onto, let index):
            guard let browser, let other = onto.superview as? PaneContainerView else { return }
            let shown = page ?? browser.page
            let pages: [BrowserView]
            if let taken {
                pages = browser.detach(taken).map { [$0] } ?? []
            } else {
                tab.detach(browser)
                pages = browser.pages
            }
            for (offset, page) in pages.enumerated() { onto.attach(page, at: index + offset) }
            if let current = onto.pages.firstIndex(where: { $0 === shown }) { onto.select(current) }
            moved = onto
            destination = other
        case .join(let other):
            guard let last = other.allPanes.last else { return }
            moved = take()
            other.adopt(moved, beside: last, .right)
            destination = other
        case .newTab(let view):
            guard !view.tabs.isEmpty else { return }
            moved = take()
            destination = PaneContainerView(app: app, pane: moved, cwd: cwd)
            view.insert(destination, at: view.tabs.count)
        case .newWindow:
            moved = take()
            let view = Self.open(app: app, beside: window)
            if let point { view.window?.setFrameTopLeftPoint(NSPoint(x: point.x - 120, y: point.y + 18)) }
            destination = PaneContainerView(app: app, pane: moved, cwd: cwd)
            view.insert(destination, at: 0)
            view.present()
        }
        Self.reveal(destination)
        destination.focus(moved)
        Self.all.forEach { $0.refreshBar() }
    }
}
