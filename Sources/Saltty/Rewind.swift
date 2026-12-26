import Foundation

struct RewindCursor {
    let count: Int
    private(set) var index: Int

    // Starts on the newest snapshot.
    init(count: Int) {
        self.count = count
        index = max(0, count - 1)
    }

    mutating func step(_ delta: Int) { index = min(max(index + delta, 0), count - 1) }
    mutating func first() { index = 0 }
    // The moment nearest a place on the timeline, from 0 to 1.
    mutating func scrub(to place: Double) { index = Int((min(max(place, 0), 1) * Double(count - 1)).rounded()) }
    mutating func last() { index = max(0, count - 1) }
}

// Each pane's place in a saved layout, in layout order. Saved layouts have no split ratios: halves.
func paneFrames(_ layout: LayoutSpec, in rect: CGRect, gap: CGFloat) -> [CGRect] {
    guard case .split(let axis, let first, let second) = layout else { return [rect] }
    let (a, b): (CGRect, CGRect)
    switch axis {
    case .horizontal:
        let w = (rect.width - gap) / 2
        (a, b) = (CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height),
                  CGRect(x: rect.minX + w + gap, y: rect.minY, width: w, height: rect.height))
    case .vertical:
        let h = (rect.height - gap) / 2
        (a, b) = (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h),
                  CGRect(x: rect.minX, y: rect.minY + h + gap, width: rect.width, height: h))
    }
    return paneFrames(first, in: a, gap: gap) + paneFrames(second, in: b, gap: gap)
}

func rewindLabel(_ snapshot: Snapshot, index: Int, count: Int) -> String {
    let time = snapshot.time.formatted(.dateTime.hour().minute().second())
    return "\(time) · \(snapshot.reason) · \(index + 1) of \(count)"
}

// One line per moment, numbered from 1 (the oldest).
func describeMoments(_ snapshots: [Snapshot]) -> String {
    snapshots.isEmpty ? "no moments yet" : snapshots.enumerated().map { n, snapshot in
        "\(n + 1)  \(snapshot.time.formatted(.dateTime.hour().minute().second()))  \(snapshot.reason)  \(snapshot.texts.count) \(snapshot.texts.count == 1 ? "pane" : "panes")"
    }.joined(separator: "\n")
}

func describeMoment(_ snapshot: Snapshot) -> String {
    snapshot.texts.enumerated().map { n, text in "--- pane \(n + 1) ---\n\(text)" }.joined(separator: "\n")
}
