import AppKit

extension DropZone {
    func label(wholeTab: Bool) -> String {
        guard case .side(let direction) = self else { return "Swap" }
        let side = switch direction {
        case .left: "left"
        case .right: "right"
        case .up: "top"
        case .down: "bottom"
        }
        return wholeTab ? "Whole \(side) side" : "Split \(side)"
    }
}

// Where a pane dragged by its header can go.
extension WindowView {
    private enum PaneTarget {
        // Beside or in place of a pane that's on screen, or at an edge of its tab.
        case pane(PaneContainerView, PaneContainerView.DropTarget)
        // Into a browser pane's tabs.
        case merge(BrowserPane, at: Int)
        // Into a tab picked in a bar.
        case join(PaneContainerView)
        case newTab(WindowView, at: Int)
        case newWindow
    }

    // How long a drag rests on a tab before it opens.
    private static let springDelay = 0.5
    // The tab a drag is resting on.
    private static var spring: (tab: PaneContainerView, timer: Timer)?
    // Windows the drag switched tabs in, and what each showed before.
    private static var sprung: [(view: WindowView, from: PaneContainerView)] = []

    func dragPane(_ header: PaneHeaderView, in tab: PaneContainerView, _ drag: PaneDrag) {
        draggedHeader = header
        let pane = header.pane, page = header.draggedPage
        switch drag {
        case .moved(let point):
            let target = target(for: pane, page: page, from: tab, at: point)
            Self.clearPaneMarks(keeping: target)
            var action = "No change", mode = DragPreview.Mode.card
            let title = page?.label ?? header.title
            switch target {
            case .pane(let other, let drop):
                other.highlight(other.landing(of: page ?? pane, on: drop))
                action = drop.zone.label(wholeTab: drop.pane == nil)
            case .merge(let onto, let index):
                onto.header?.strip.openGap(at: index)
                (onto.superview as? PaneContainerView)?.highlight(onto.frame)
                action = "Add to browser tabs"
            case .join(let other):
                mode = .into
                for view in Self.all {
                    let opens = view.panes === other ? nil : Self.springDelay
                    view.bar.mark(view.tabs.firstIndex { $0 === other }.map { .tab($0) }, opens: opens)
                }
                if let view = Self.all.first(where: { $0.tabs.contains { $0 === other } }) { action = "Move into “\(view.name(of: other))”" }
            case .newTab(let view, let index):
                mode = .tab
                view.bar.mark(.newTab(index), width: DragPreview.tabWidth(title))
                action = "New tab"
            case .newWindow: action = "New window"
            case nil: break
            }
            DragPreview.show(title, of: page ?? pane, action: action, mode: mode, at: point) {
                let view: NSView = page ?? pane
                let frame = view.window.map { $0.convertToScreen(view.convert(view.bounds, to: nil)) } ?? .zero
                return (frame, view.bounds.size, [DragPreview.Tile(view)])
            }
            // A dragged tab leaves its pane usable as a target.
            tab.dragSource = page == nil ? pane : nil
            makeRoom(for: page ?? pane, of: tab, target)
            springLoad(at: point) { [weak self, weak header, weak tab] in
                guard let self, let header, let tab else { return }
                dragPane(header, in: tab, .moved(point))
            }
        case .dropped(let point):
            let target = target(for: pane, page: page, from: tab, at: point)
            guard let target else { return putBack(pane, page: page, in: tab) }
            // After the mouse event finishes: this removes the header it came from.
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab else { return DragPreview.hide() }
                let before = Self.all.filter { !$0.tabs.isEmpty }.map { ($0.panes, $0.panes.allPanes, $0.panes.paneLayers) }
                let card = DragPreview.cardFrame
                // A pane let go on a tab goes in there while you stay here.
                if case .join(let other) = target, !takesTab(pane, page: page, from: tab) {
                    endPaneDrag(from: tab, hiding: false)
                    drop(pane, page: page, from: tab, into: other)
                    before.forEach { $0.settle(from: $2) }
                    return
                }
                endPaneDrag(from: tab)
                let destination = move(pane, page: page, from: tab, to: target, at: point)
                Self.springBack(keeping: destination)
                before.forEach { $0.settle(from: $2) }
                guard let destination else { return }
                let old = before.first { $0.0 === destination }?.1 ?? []
                let new = destination.allPanes.filter { pane in !old.contains { $0 === pane } }
                // Into a browser pane's tabs there is no pane to land.
                if case .merge = target { return }
                destination.land(new.isEmpty || destination === tab || page == nil && new.contains { $0 === pane } ? [pane] : new, from: card)
            }
        case .cancelled:
            putBack(pane, page: page, in: tab)
        }
    }

    // The other panes close up or part, as if it had been dropped.
    private func makeRoom(for moved: NSView, of tab: PaneContainerView, _ target: PaneTarget?) {
        for other in Self.all.flatMap(\.tabs) {
            if case .pane(let onto, let drop) = target, onto === other {
                other.makeRoom(for: moved, on: drop)
            } else if other === tab, target != nil, tab.dragSource != nil, tab.paneCount > 1 {
                other.close(up: moved)
            } else {
                other.putBack()
            }
        }
        if target == nil, let source = tab.dragSource { tab.highlight(tab.slot(of: source)) }
    }

    private func putBack(_ pane: NSView, page: BrowserView?, in tab: PaneContainerView) {
        let card = DragPreview.cardFrame
        tab.putBack()
        endPaneDrag(from: tab)
        Self.springBack(keeping: nil)
        if page == nil { tab.land([pane], from: card) }
    }

    private func drop(_ pane: NSView, page: BrowserView?, from tab: PaneContainerView, into other: PaneContainerView) {
        _ = move(pane, page: page, from: tab, to: .join(other), at: nil, stay: true)
        Self.springBack(keeping: nil)
        guard let view = Self.all.first(where: { $0.tabs.contains { $0 === other } }),
              let index = view.tabs.firstIndex(where: { $0 === other }), let frame = view.bar.screenFrame(ofTab: index) else { return DragPreview.hide() }
        DragPreview.fly(into: frame)
        view.bar.bounce(tab: index)
    }

    private func endPaneDrag(from tab: PaneContainerView, hiding: Bool = true) {
        Self.spring?.timer.invalidate()
        Self.spring = nil
        if hiding { DragPreview.hide() }
        Self.clearPaneMarks(keeping: nil)
        Self.all.flatMap(\.tabs).forEach { $0.putBack(animated: false) }
        tab.dragSource = nil
    }

    // Resting on a tab in a bar opens it, so the drop can be placed inside.
    private func springLoad(at point: NSPoint, then again: @escaping @MainActor () -> Void) {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: DragPreview.windowNumber)
        let view = Self.all.first { $0.window?.windowNumber == number }
        var tab: PaneContainerView?
        if let view, case .tab(let index) = view.bar.spot(at: point), view.tabs[index] !== view.panes { tab = view.tabs[index] }
        guard tab !== Self.spring?.tab else { return }
        Self.spring?.timer.invalidate()
        Self.spring = nil
        guard let view, let tab else { return }
        let timer = Timer(timeInterval: Self.springDelay, repeats: false) { [weak view, weak tab] _ in
            MainActor.assumeIsolated {
                guard let view, let tab, let index = view.tabs.firstIndex(where: { $0 === tab }) else { return }
                if !Self.sprung.contains(where: { $0.view === view }) { Self.sprung.append((view, view.panes)) }
                view.show(index)
                again()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        Self.spring = (tab, timer)
    }

    // Returns each window to its own tab, except the one that got the drop.
    private static func springBack(keeping destination: PaneContainerView?) {
        for (view, from) in sprung {
            guard !view.tabs.contains(where: { $0 === destination }),
                  let index = view.tabs.firstIndex(where: { $0 === from }) else { continue }
            view.show(index)
        }
        sprung = []
    }

    // nil is a new window.
    func moveFocusedPane(toWindow number: Int?) {
        guard let pane = panes.focusedPane else { return }
        guard let number else { _ = move(pane, from: panes, to: .newWindow, at: nil); return }
        let all = Self.all
        guard all.indices.contains(number - 1), all[number - 1] !== self else { return }
        _ = move(pane, from: panes, to: .join(all[number - 1].panes), at: nil)
    }

    // A tab dragged into the panes of another takes its whole layout with it.
    func merge(_ tab: PaneContainerView, into other: PaneContainerView, on drop: PaneContainerView.DropTarget) {
        guard other !== tab, Self.all.contains(where: { $0.tabs.contains { $0 === other } }),
              drop.pane.map({ target in other.allPanes.contains { $0 === target } }) ?? true else { return }
        other.absorb(tab, on: drop)
        remove(tab)
        Self.reveal(other)
        Self.all.forEach { $0.refreshBar() }
    }

    // The target's own mark stays, so it can glide to its next place.
    private static func clearPaneMarks(keeping target: PaneTarget?) {
        var highlighted: PaneContainerView?
        var merging: BrowserPane?
        var marked: WindowView?
        if case .pane(let tab, _) = target { highlighted = tab }
        if case .merge(let pane, _) = target { (merging, highlighted) = (pane, pane.superview as? PaneContainerView) }
        if case .newTab(let view, _) = target { marked = view }
        for view in all {
            // An open gap stays too, or the bar would forget it was under the pointer.
            if view !== marked { view.bar.mark(nil) }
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
            switch spot {
            case .tab(let index): return view.tabs[index] === tab ? nil : .join(view.tabs[index])
            case .newTab(let index):
                let to = insertionIndex(index, pinned: false, among: view.tabs.map { $0.pinnedFile != nil })
                // A whole tab already sits on either side of itself.
                if view === self, takesTab(pane, page: page, from: tab), let from = tabs.firstIndex(where: { $0 === tab }),
                   to == from || to == from + 1 { return nil }
                return .newTab(view, at: to)
            }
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

    // A tab's only pane takes the tab with it, so no empty shell is left behind.
    private func takesTab(_ pane: NSView, page: BrowserView?, from tab: PaneContainerView) -> Bool {
        page == nil && tab.paneCount == 1 && tab.pinnedFile == nil
    }

    // Returns the tab it went to.
    private func move(_ pane: NSView, page: BrowserView? = nil, from tab: PaneContainerView, to target: PaneTarget, at point: NSPoint?, stay: Bool = false) -> PaneContainerView? {
        // It may have closed since it was let go.
        guard tab.allPanes.contains(where: { $0 === pane }) else { return nil }
        let browser = pane as? BrowserPane
        let taken = page.flatMap { page in browser?.pages.firstIndex { $0 === page } }
        guard page == nil || taken != nil && (browser?.pages.count ?? 0) > 1 else { return nil }
        let whole = takesTab(pane, page: page, from: tab)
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
            if let target = drop.pane, !other.allPanes.contains(where: { $0 === target }) { return nil }
            if page == nil, other === tab {
                tab.drop(pane, on: drop)
                return tab
            }
            guard case .side(let direction) = drop.zone else { return nil }
            if whole {
                merge(tab, into: other, on: drop)
                return other
            }
            moved = take()
            other.adopt(moved, beside: drop.pane, direction)
            destination = other
        case .merge(let onto, let index):
            guard let browser, let other = onto.superview as? PaneContainerView else { return nil }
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
            guard let last = other.allPanes.last else { return nil }
            if whole {
                merge(tab, into: other, on: (last, .side(.right)))
                return other
            }
            moved = take()
            other.adopt(moved, beside: last, .right)
            destination = other
        case .newTab(let view, let index):
            guard !view.tabs.isEmpty else { return nil }
            if whole {
                if view !== self {
                    move(tab, to: view, at: index)
                } else if let from = tabs.firstIndex(where: { $0 === tab }) {
                    moveTab(from, to: index > from ? index - 1 : index)
                    Self.reveal(tab)
                }
                return tab
            }
            moved = take()
            destination = PaneContainerView(app: app, pane: moved, cwd: cwd)
            view.insert(destination, at: min(index, view.tabs.count))
        case .newWindow:
            if whole {
                moveToNewWindow(tab, at: point)
                return tab
            }
            moved = take()
            let view = Self.open(app: app, beside: window)
            if let point { view.window?.setFrameTopLeftPoint(NSPoint(x: point.x - 120, y: point.y + 18)) }
            destination = PaneContainerView(app: app, pane: moved, cwd: cwd)
            view.insert(destination, at: 0)
            view.present()
        }
        if stay {
            Self.all.forEach { $0.refreshBar() }
            return nil
        }
        Self.reveal(destination)
        destination.focus(moved)
        Self.all.forEach { $0.refreshBar() }
        return destination
    }
}
