# saltty

Ghostty, with salt.

A keyboard-first macOS terminal built on [libghostty](https://github.com/ghostty-org/ghostty). It keeps Ghostty's rendering and speed, and adds a LazyVim-style way to drive the terminal itself, plus good tools for working with coding agents.

## Ideas

- **Leader key, like LazyVim.** Everything is reachable from `⌘;` with a which-key popup. Cmd is never seen by the shell or Neovim, so saltty can't clash with LazyVim or zsh vi mode.
- **Workspaces.** One per project or task, switched with `⌘1–9` or a fuzzy project switcher (`⌘P`).
- **Copy mode.** Vim motions over scrollback: `hjkl`, `w`/`b`, `v`, `y`, `/`.
- **Hint mode.** Labels on URLs, paths, `file:line` and git hashes. Type the label to open or copy.
- **Agent tools on top, not instead.** Agent state on workspace tabs, a key to jump to the next agent waiting for you, and a `saltty` CLI over a local socket that agents and hooks can call.

## Rules

- No terminal keybinding without Cmd. Esc, Ctrl and plain keys belong to the program in the pane.
- `ctrl+hjkl` pane navigation only in panes that opt in (Neovim sets a flag).
- Never edit an agent's config without showing the change first.
- macOS first. Keep saltty logic out of AppKit types, so it can move to a shared core later.

## Build

Needs Xcode (license accepted, Metal Toolchain installed) and Zig 0.17.0 at `~/.local/share/zig/0.17.0/` (or set `ZIG`).

```
git submodule update --init
scripts/build-ghostty.sh
swift run
```

## Status

Planning. See [PLAN.md](PLAN.md).
