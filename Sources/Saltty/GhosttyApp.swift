import AppKit
import GhosttyKit

@MainActor
final class GhosttyApp {
    static var shared: GhosttyApp!

    let app: ghostty_app_t

    init() {
        let config = ghostty_config_new()
        if let theme = Bundle.module.path(forResource: "theme", ofType: nil) {
            ghostty_config_load_file(config, theme)
        }
        ghostty_config_load_default_files(config)
        ghostty_config_load_recursive_files(config)
        ghostty_config_finalize(config)
        for i in 0..<ghostty_config_diagnostics_count(config) {
            print("config: \(String(cString: ghostty_config_get_diagnostic(config, i).message))")
        }

        var runtime = Self.runtimeConfig()
        guard let app = ghostty_app_new(&runtime, config) else { fatalError("ghostty_app_new failed") }
        ghostty_config_free(config)
        self.app = app
        ghostty_app_set_focus(app, true)
    }

    func tick() {
        ghostty_app_tick(app)
    }

    // Nonisolated so the callbacks don't inherit MainActor: libghostty calls them from any thread.
    nonisolated private static func runtimeConfig() -> ghostty_runtime_config_s {
        ghostty_runtime_config_s(
            userdata: nil,
            supports_selection_clipboard: false,
            wakeup_cb: { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { GhosttyApp.shared.tick() } }
            },
            action_cb: { _, target, action in GhosttyApp.perform(target, action) },
            read_clipboard_cb: { userdata, location, state, mimes, mimesLen, list in
                GhosttyApp.readClipboard(userdata, location, state, mimes, mimesLen, list)
            },
            confirm_read_clipboard_cb: { userdata, confirm, state, _ in
                GhosttyApp.confirmReadClipboard(userdata, confirm, state)
            },
            write_clipboard_cb: { _, location, content, len, confirm in
                GhosttyApp.writeClipboard(location, content, len, confirm)
            },
            close_surface_cb: { userdata, processAlive in
                nonisolated(unsafe) let userdata = userdata
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let pane = Unmanaged<TerminalView>.fromOpaque(userdata!).takeUnretainedValue()
                        (pane.superview as? PaneContainerView)?.close(pane, confirm: processAlive)
                    }
                }
            }
        )
    }

    // MARK: Clipboard (text only)

    nonisolated private static func readClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ location: ghostty_clipboard_e,
        _ state: UnsafeMutableRawPointer?,
        _ mimes: UnsafePointer<UnsafePointer<CChar>?>?,
        _ mimesLen: Int,
        _ list: Bool
    ) -> ghostty_clipboard_read_result_e {
        guard location == GHOSTTY_CLIPBOARD_STANDARD else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }
        let wantsText = (0..<mimesLen).contains { i in mimes?[i].map { String(cString: $0) } == "text/plain" }
        guard wantsText || list, let text = NSPasteboard.general.string(forType: .string) else {
            return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
        }
        nonisolated(unsafe) let userdata = userdata
        nonisolated(unsafe) let state = state
        return MainActor.assumeIsolated {
            guard let surface = Unmanaged<TerminalView>.fromOpaque(userdata!).takeUnretainedValue().surface else {
                return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
            }
            completeClipboard(surface, text: wantsText ? text : nil, list: list, state: state)
            return GHOSTTY_CLIPBOARD_READ_STARTED
        }
    }

    // Unsafe pastes and OSC 52 reads land here. The alert runs after this callback returns,
    // so the modal run loop can't re-enter ghostty_app_tick.
    nonisolated private static func confirmReadClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ confirm: UnsafePointer<ghostty_clipboard_confirm_s>?,
        _ state: UnsafeMutableRawPointer?
    ) {
        nonisolated(unsafe) let userdata = userdata
        nonisolated(unsafe) let state = state
        let request = confirm?.pointee
        let text = request.flatMap { c in
            (0..<c.contents_len).lazy
                .map { c.contents![$0] }
                .first { String(cString: $0.mime) == "text/plain" }
                .map { String(decoding: UnsafeRawBufferPointer(start: $0.data, count: $0.len), as: UTF8.self) }
        }
        let list = (request?.available_len ?? 0) > 0

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let surface = Unmanaged<TerminalView>.fromOpaque(userdata!).takeUnretainedValue().surface else { return }
                let alert = NSAlert()
                alert.messageText = "Allow paste?"
                alert.informativeText = text ?? "A program wants to read the clipboard."
                alert.addButton(withTitle: "Paste")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    completeClipboard(surface, text: text, list: list, state: state, confirmed: true)
                } else {
                    ghostty_surface_deny_clipboard_request(surface, state)
                }
            }
        }
    }

    private static func completeClipboard(
        _ surface: ghostty_surface_t,
        text: String?,
        list: Bool,
        state: UnsafeMutableRawPointer?,
        confirmed: Bool = false
    ) {
        "text/plain".withCString { mime in
            (text ?? "").withCString { data in
                var content = ghostty_clipboard_content_s(mime: mime, data: data, len: text?.utf8.count ?? 0)
                let available: [UnsafePointer<CChar>?] = list ? [mime] : []
                withUnsafePointer(to: &content) { contentPtr in
                    available.withUnsafeBufferPointer { availableBuf in
                        var complete = ghostty_clipboard_complete_s(
                            contents: text == nil ? nil : contentPtr,
                            contents_len: text == nil ? 0 : 1,
                            available: availableBuf.baseAddress,
                            available_len: availableBuf.count,
                            confirmed: confirmed,
                            remember: false
                        )
                        ghostty_surface_complete_clipboard_request(surface, &complete, state)
                    }
                }
            }
        }
    }

    // Writes that need confirmation (clipboard-write = ask) are dropped for now.
    nonisolated private static func writeClipboard(
        _ location: ghostty_clipboard_e,
        _ content: UnsafePointer<ghostty_clipboard_content_s>?,
        _ len: Int,
        _ confirm: Bool
    ) {
        guard location == GHOSTTY_CLIPBOARD_STANDARD, !confirm, let content else { return }
        guard let entry = (0..<len).map({ content[$0] }).first(where: { String(cString: $0.mime) == "text/plain" }) else { return }
        let text = String(decoding: UnsafeRawBufferPointer(start: entry.data, count: entry.len), as: UTF8.self)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    nonisolated private static func perform(_ target: ghostty_target_s, _ action: ghostty_action_s) -> Bool {
        switch action.tag {
        case GHOSTTY_ACTION_QUIT:
            DispatchQueue.main.async {
                if let view = NSApp.windows.first?.contentView as? WindowView { view.requestQuit() } else { NSApp.terminate(nil) }
            }
            return true
        case GHOSTTY_ACTION_SET_TITLE:
            guard let ptr = action.action.set_title.title else { return false }
            let title = String(cString: ptr)
            DispatchQueue.main.async { NSApp.windows.first?.title = title }
            // Refresh the pane's label. Shells set the title just before the command starts, so look a moment later.
            if target.tag == GHOSTTY_TARGET_SURFACE, let userdata = ghostty_surface_userdata(target.target.surface) {
                nonisolated(unsafe) let pane = userdata
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    MainActor.assumeIsolated {
                        Unmanaged<TerminalView>.fromOpaque(pane).takeUnretainedValue().superview?.needsLayout = true
                    }
                }
            }
            return true
        case GHOSTTY_ACTION_PWD:
            guard target.tag == GHOSTTY_TARGET_SURFACE,
                  let ptr = action.action.pwd.pwd,
                  let userdata = ghostty_surface_userdata(target.target.surface) else { return false }
            let pwd = String(cString: ptr)
            nonisolated(unsafe) let pane = userdata
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let view = Unmanaged<TerminalView>.fromOpaque(pane).takeUnretainedValue()
                    view.pwd = pwd
                    (view.superview as? PaneContainerView)?.onChange()
                }
            }
            return true
        case GHOSTTY_ACTION_TOGGLE_FULLSCREEN:
            DispatchQueue.main.async { NSApp.windows.first?.toggleFullScreen(nil) }
            return true
        case GHOSTTY_ACTION_SCROLLBAR:
            guard target.tag == GHOSTTY_TARGET_SURFACE,
                  let userdata = ghostty_surface_userdata(target.target.surface) else { return false }
            let scrollbar = action.action.scrollbar
            nonisolated(unsafe) let pane = userdata
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Unmanaged<TerminalView>.fromOpaque(pane).takeUnretainedValue().scrollbar = scrollbar
                }
            }
            return true
        default:
            return false
        }
    }
}
