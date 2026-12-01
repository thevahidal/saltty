import AppKit
import GhosttyKit

@MainActor
final class GhosttyApp {
    static var shared: GhosttyApp!

    let app: ghostty_app_t

    init() {
        let config = ghostty_config_new()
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
            read_clipboard_cb: { _, _, _, _, _, _ in GHOSTTY_CLIPBOARD_READ_UNAVAILABLE },
            confirm_read_clipboard_cb: { _, _, _, _ in },
            write_clipboard_cb: { _, _, _, _, _ in },
            // One surface for now, so closing it quits.
            close_surface_cb: { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        )
    }

    nonisolated private static func perform(_ target: ghostty_target_s, _ action: ghostty_action_s) -> Bool {
        switch action.tag {
        case GHOSTTY_ACTION_QUIT:
            DispatchQueue.main.async { NSApp.terminate(nil) }
            return true
        case GHOSTTY_ACTION_SET_TITLE:
            guard let ptr = action.action.set_title.title else { return false }
            let title = String(cString: ptr)
            DispatchQueue.main.async { NSApp.windows.first?.title = title }
            return true
        default:
            return false
        }
    }
}
