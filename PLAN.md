# Plan

Small steps. Each one ends with something usable.

## 0. Setup

- Git repo with Ghostty as a submodule, pinned to one commit. The embedding API isn't stable, so upgrade on purpose.
- Build `GhosttyKit.xcframework` with Zig, the same way Ghostty's macOS app does.
- Empty Swift/AppKit app that links it. AppKit, not SwiftUI, for terminal views: keyboard focus has to be exact.

Done when: the app builds and links the framework.

## 1. One terminal ✓

- One window, one libghostty surface running the login shell with the user's Ghostty config.
- Keyboard, mouse, scroll and clipboard (text only).
- Dev-only: `main.swift` points `GHOSTTY_RESOURCES_DIR` at `vendor/ghostty/zig-out/share/ghostty`. A `.app` bundle replaces this.

Done when: Neovim with LazyVim runs in it and looks right.

## 2. Splits and the leader key

- Panes as a split tree.
- `LeaderController` with a key tree: `⌘; v` split right, `⌘; s` split down, `⌘; x` close, `⌘; hjkl` focus.

Done when: saltty is good enough to use daily. Keep a friction log from here.

## 3. Workspaces

- Slim top bar with workspace tabs.
- `⌘1–9` switch, `⌘; n` new, `⌘; r` rename.

## 4. Which-key popup

- Pressing the leader and pausing shows the next keys.

## 5. Copy mode

- `⌘; [` freezes the pane and moves through scrollback with Vim motions.
- `v` / `V` select, `y` yank, `/` search, `n` next, `esc` exit.

## 6. Control socket and CLI

- Unix socket, only usable by processes started inside saltty.
- Env vars in every pane: `TERM_PROGRAM=saltty`, `SALTTY_SOCKET`, `SALTTY_PANE_ID`.
- `saltty` CLI on top: `notify`, `set-status`, `split`, `send-keys`.

## 7. Agent state

- Claude Code hooks call `saltty set-status`: running, waiting for you, done.
- State dots on workspace tabs.
- `⌘; a` jumps to the next agent waiting for you, `⌘; o` jumps back.
- `saltty setup claude` installs the hooks after showing what it will write.

## 8. Hint mode

- `⌘; f` labels URLs, paths, `file:line` and git hashes across panes.
- Label opens, `⇧` + label copies.

## Later

- Project switcher (`⌘P`) with saved layouts and worktree-per-task.
- Browser pane (WKWebView) with web hints and `saltty browser …` commands.
- Agent teams as real panes, via a `tmux` shim that maps tmux commands to the socket.
- `ctrl+hjkl` across Neovim and saltty splits.

## Read first

- `include/ghostty.h`: the embedding API.
- `macos/Sources/Ghostty/` in Ghostty: how the macOS app creates surfaces, routes keys and handles callbacks.
- cmux, for how a third-party app embeds libghostty. Ideas only; check its license before copying.

## Risks

- Keyboard focus between AppKit and libghostty: Cmd keys must reach the leader, everything else the terminal. Step 2 tests this early.
- Ghostty API changes. The pinned submodule handles it.
