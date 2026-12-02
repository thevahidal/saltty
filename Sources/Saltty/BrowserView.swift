import AppKit
import WebKit

// A web page as a pane. Back and forward are trackpad swipes; there's no address bar.
final class BrowserView: NSView {
    let webView = FocusWebView()
    private var observers: [NSKeyValueObservation] = []

    init(url: URL) {
        super.init(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        webView.allowsBackForwardNavigationGestures = true
        webView.autoresizingMask = [.width, .height]
        webView.frame = bounds
        addSubview(webView)
        // Title and address show in the pane label and are saved with the tab.
        observers = [
            webView.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
            webView.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.changed() } },
        ]
        load(url)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    func load(_ url: URL) { webView.load(URLRequest(url: url)) }

    var url: URL? { webView.url }

    var label: String {
        let title = webView.title ?? ""
        return title.isEmpty ? webView.url?.host() ?? "browser" : title
    }

    private func changed() {
        superview?.needsLayout = true
        (superview as? PaneContainerView)?.onChange()
    }
}

// Tells the tab when it gains or loses focus, so the focus line moves. Also takes the edit keys,
// since saltty has no Edit menu to route them.
final class FocusWebView: WKWebView {
    override func becomeFirstResponder() -> Bool {
        defer { superview?.superview?.needsLayout = true }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { superview?.superview?.needsLayout = true }
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        let action: Selector? = switch event.charactersIgnoringModifiers {
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "a": #selector(NSText.selectAll(_:))
        default: nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
