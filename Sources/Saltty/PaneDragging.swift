import AppKit

// Where a pane dragged by its header can go.
extension WindowView {
    private enum PaneTarget {
        // Beside or in place of a pane that's on screen, or at an edge of its tab.
        case pane(PaneContainerView, PaneContainerView.DropTarget)
        // Into a tab picked in a bar.
        case join(PaneContainerView)
        case newTab(WindowView)
        case newWindow
    }

    func dragPane(_ header: PaneHeaderView, in tab: PaneContainerView, _ drag: PaneDrag) {
        draggedHeader = header
        Self.clearPaneMarks()
        switch drag {
        case .moved(let point):
            switch target(for: header.pane, from: tab, at: point) {
            case .pane(let other, let drop): other.highlight(drop)
            case .join(let other):
                for view in Self.all { view.bar.mark(view.tabs.firstIndex { $0 === other }.map { .tab($0) }) }
            case .newTab(let view): view.bar.mark(.newTab)
            case .newWindow, nil: break
            }
            DragPreview.show(header.title, at: point)
        case .dropped(let point):
            DragPreview.hide()
            guard let target = target(for: header.pane, from: tab, at: point) else { break }
            let pane = header.pane
            // After the mouse event finishes: this removes the header it came from.
            DispatchQueue.main.async { [weak self, weak tab] in
                guard let self, let tab else { return }
                self.move(pane, from: tab, to: target, at: point)
            }
        case .cancelled:
            DragPreview.hide()
        }
    }

    // nil is a new window.
    func moveFocusedPane(toWindow number: Int?) {
        guard let pane = panes.focusedPane else { return }
        guard let number else { return move(pane, from: panes, to: .newWindow, at: nil) }
        let all = Self.all
        guard all.indices.contains(number - 1), all[number - 1] !== self else { return }
        move(pane, from: panes, to: .join(all[number - 1].panes), at: nil)
    }

    private static func clearPaneMarks() {
        for view in all {
            view.bar.mark(nil)
            view.tabs.forEach { $0.highlight(nil) }
        }
    }

    // nil where a drop would do nothing.
    private func target(for pane: NSView, from tab: PaneContainerView, at point: NSPoint) -> PaneTarget? {
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: DragPreview.windowNumber)
        guard let view = Self.all.first(where: { $0.window?.windowNumber == number }), let window = view.window else {
            return .newWindow
        }
        if let spot = view.bar.spot(at: point) {
            guard case .tab(let index) = spot else { return .newTab(view) }
            return view.tabs[index] === tab ? nil : .join(view.tabs[index])
        }
        let shown = view.panes
        return shown.dropTarget(for: pane, at: window.convertPoint(fromScreen: point)).map { .pane(shown, $0) }
    }

    private func move(_ pane: NSView, from tab: PaneContainerView, to target: PaneTarget, at point: NSPoint?) {
        // It may have closed since it was let go.
        guard tab.allPanes.contains(where: { $0 === pane }) else { return }
        let cwd = tab.mainPane.pwd
        let destination: PaneContainerView
        switch target {
        case .pane(let other, let drop):
            if let target = drop.pane, !other.allPanes.contains(where: { $0 === target }) { return }
            if other === tab { return tab.drop(pane, on: drop) }
            guard case .side(let direction) = drop.zone else { return }
            tab.detach(pane)
            other.adopt(pane, beside: drop.pane, direction)
            destination = other
        case .join(let other):
            guard let last = other.allPanes.last else { return }
            tab.detach(pane)
            other.adopt(pane, beside: last, .right)
            destination = other
        case .newTab(let view):
            guard !view.tabs.isEmpty else { return }
            tab.detach(pane)
            destination = PaneContainerView(app: app, pane: pane, cwd: cwd)
            view.insert(destination, at: view.tabs.count)
        case .newWindow:
            tab.detach(pane)
            let view = Self.open(app: app, beside: window)
            if let point { view.window?.setFrameTopLeftPoint(NSPoint(x: point.x - 120, y: point.y + 18)) }
            destination = PaneContainerView(app: app, pane: pane, cwd: cwd)
            view.insert(destination, at: 0)
            view.present()
        }
        Self.reveal(destination)
        destination.focus(pane)
        Self.all.forEach { $0.refreshBar() }
    }
}
