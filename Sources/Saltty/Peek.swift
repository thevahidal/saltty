import AppKit
import WebKit

// A look at a file or link while a key is held.
final class PeekView: NSView {
    private let web: WKWebView

    // Nil for what can't be shown, such as a folder or an archive.
    init?(_ target: Target, in folder: String?, profile: String?) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Profile.store(profile)
        web = WKWebView(frame: .zero, configuration: config)
        switch target.kind {
        case .hash: return nil
        case .url:
            guard let url = URL(string: target.text) else { return nil }
            web.load(URLRequest(url: url))
        case .path(let line):
            guard let path = Hints.resolve(target.text, in: folder) else { return nil }
            let url = URL(filePath: path).resolvingSymlinksInPath()
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { return nil }
            switch Hints.opener(for: url.path, line: line, isFolder: isFolder.boolValue) {
            case .pane:
                if let preview = Preview(url) { web.loadHTMLString(preview.html, baseURL: url) } else { web.loadFileURL(url, allowingReadAccessTo: url) }
            case .editor:
                guard let file = FileHandle(forReadingAtPath: url.path) else { return nil }
                defer { try? file.close() }
                // Enough to look at, whatever the file's size.
                guard let data = try? file.read(upToCount: 500_000) else { return nil }
                web.loadHTMLString(Self.page(String(decoding: data, as: UTF8.self), title: url.lastPathComponent, line: line), baseURL: nil)
            case .finder, .app, .reveal: return nil
            }
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Theme.card.cgColor
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderColor = Theme.accent.withAlphaComponent(0.65).cgColor
        layer?.borderWidth = 1
        web.underPageBackgroundColor = Theme.card
        web.autoresizingMask = [.width, .height]
        web.frame = bounds.insetBy(dx: 1, dy: 1)
        addSubview(web)
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    static func page(_ text: String, title: String, line: Int?) -> String {
        let rows = text.components(separatedBy: "\n").enumerated().map { i, row in
            "<div\(i + 1 == line ? " id=\"here\"" : "")><i>\(i + 1)</i>\(Markdown.escape(row))</div>"
        }
        return Preview.page(title, token: UUID().uuidString, style: """
            :root { color-scheme: dark; }
            body { margin: 0; padding: 12px 0; background: #0F0F11; color: #E4E4E7; font: 12px/1.6 ui-monospace, monospace; }
            div { white-space: pre; tab-size: 4; } i { display: inline-block; width: 48px; margin-right: 14px; text-align: right; color: #4A4A50; font-style: normal; }
            #here { background: #E5B56733; }
            """, body: rows.joined(), script: "document.getElementById('here')?.scrollIntoView({ block: 'center' });")
    }
}

// The last key of a hint, down but not yet up: a tap opens the target, holding it peeks.
struct HeldHint {
    let keyCode: UInt16
    let target: Target
    let pane: TerminalView
}

extension WindowView {
    func hold(_ target: Target, from pane: TerminalView, key: UInt16) {
        held = HeldHint(keyCode: key, target: target, pane: pane)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let held = self.held, held.target == target, self.peek == nil else { return }
                guard let view = PeekView(target, in: pane.pwd, profile: self.settings.browserProfile) else { return NSSound.beep() }
                self.addSubview(view)
                self.peek = view
                self.needsLayout = true
                self.layoutSubtreeIfNeeded()
                view.spring(from: view.frame.insetBy(dx: view.frame.width * 0.06, dy: view.frame.height * 0.06))
            }
        }
    }

    // Returns the hint to open: one let go before it peeked.
    func letGo(_ keyCode: UInt16? = nil) -> HeldHint? {
        guard let held, keyCode == nil || keyCode == held.keyCode else { return nil }
        self.held = nil
        defer {
            peek?.removeFromSuperview()
            peek = nil
        }
        return peek == nil && keyCode != nil ? held : nil
    }
}
