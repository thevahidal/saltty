import AppKit

// Where a pane dragged by its header can go.
extension WindowView {
    func dragPane(_ header: PaneHeaderView, in tab: PaneContainerView, _ drag: PaneDrag) {
        draggedHeader = header
        tab.highlight(nil)
        switch drag {
        case .moved(let point):
            tab.highlight(target(for: header.pane, in: tab, at: point))
            DragPreview.show(header.title, at: point)
        case .dropped(let point):
            DragPreview.hide()
            if let target = target(for: header.pane, in: tab, at: point) { tab.drop(header.pane, on: target) }
        case .cancelled:
            DragPreview.hide()
        }
    }

    private func target(for pane: NSView, in tab: PaneContainerView, at point: NSPoint) -> PaneContainerView.DropTarget? {
        guard let window, window.frame.contains(point), !tab.isHidden else { return nil }
        return tab.dropTarget(for: pane, at: window.convertPoint(fromScreen: point))
    }
}
