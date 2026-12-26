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

## 2. Splits and the leader key ✓

- Panes as a split tree.
- Every saltty key works two ways, with the same letters: hold ⌘ and type, or tap ⌘ alone and then type. Thumb on ⌘, fingers on the home row; no Ctrl, Option or pinky chords. Chosen after trying five schemes in a prototype.
- `h j k l` focus, `s` + `h j k l` split that way, `g` + number go to pane (numbers show once `g` is pressed), `w` close.
- Something on screen shows while a tap or `s` / `g` is waiting, so a stray tap is never invisible.
- The five schemes were tried in a throwaway app, `~/dev/personal/saltty-keys-prototype` (outside the repo).
- Later keys are tap-first. They get a held form only when it doesn't steal a macOS shortcut (`⌘a`, `⌘f`, `⌘o`…).
- Config file `~/.config/saltty/config` (Ghostty-style, read at launch). First setting: `pane-edge = stop | wrap | split`, for `h j k l` at the edge of the layout.

Done when: saltty is good enough to use daily. Keep a friction log from here.

## 3. Tabs ✓

- Slim top bar with tabs. Click switches, double-click renames, drag reorders. `+` makes a new one. ✓
- `t` new, `1–9` switch. Held, these are macOS's own tab keys (`⌘t`, `⌘1–9`).
- Tap ⌘, `,` rename.
- Tap ⌘, `m`, then `⇧h ⇧l` moves the tab (`h j k l` moves the pane). Pinned tabs stay on the left; their order is in `pinned-order.json`. ✓
- Drag a tab out to a new window or onto another window's bar; tap ⌘, `m`, then `⇧1–9` or `⇧n` by keyboard. `a`, `o`, `d` cover all windows. ✓
- `n` opens another window (one app, one socket, one `session.json` listing every window and its frame). ✓
- Closing a tab's last pane closes it; closing a window's last tab closes the window, and the last window quits.

## Look (from the design canvas)

Design canvas: https://claude.ai/artifact/MCadSBwm8C8cgLvyMjptQm (private to the owner; read it with the Artifact tool's `read` action, file `project/<board>.dc.html`). Boards: `Main` (main window), `Leader` (leader + which-key), `Projects` (project switcher), `CopyMode`, `Hints`, `Agents`. `Main`, `Leader` and `CopyMode` are built; the others are for later steps.

What those two show:
- Near-black window `#0C0C0D`, 12px radius. 36px top bar: window buttons, tabs, git branch on the right. We dropped the design's cwd there: the tab already shows the folder.
- Panes split by 1px `#1E1E21`. The focused pane has an amber (`#E5B567`) line that fades along its top and an amber number badge. Each pane has a 30px header: a terminal shows number, status dot, name, cwd and git branch; a browser shows back, forward, reload and an address bar. Split and close show on hover.
- 24px status bar: mode badge (`TERM`, or amber `LEADER`), tab name, pane count, key hints on the right.
- While the leader waits, panes fade to 35% and a which-key panel (3 columns of `key → action`) sits at the bottom.
- Chrome fonts are JetBrains Mono and Inter; AppKit uses SF Mono and SF.

Chrome colors are in `Sources/Saltty/Theme.swift`. Terminal colors are defaults in `Sources/Saltty/Resources/theme`; the user's Ghostty config overrides them.

1. Dark window and top bar ✓
2. Panes: 1px dividers, amber line on the focused pane (replacing the dim), a label per pane (`1 · zsh`) ✓
3. Status bar: mode badge (`TERM` / `LEADER` / `SPLIT` / `GO`), tab name, pane count, key hints. Panes fade while a key is awaited ✓
4. Default terminal colors from the design, in a theme file loaded before the user's Ghostty config. Red and cyan aren't in the design; picked to match ✓
5. Git branch in the top bar. Read from `.git` on cwd or focus change, so a `git checkout` shows on the next change ✓

## 4. Which-key popup ✓

- Tapping ⌘ and pausing (0.4s) shows the next keys, also after `s` / `g`. The list lives in `LeaderController.hints`.

## 5. Copy mode ✓

- Tap ⌘, `[` freezes the pane and moves through scrollback with Vim motions.
- `v` / `V` select, `y` yank, `/` search, `n` next, `esc` exit.
- Ghostty has no copy mode, and its API can't place a cursor or selection. So saltty reads the scrollback once on entry (`CopyMode.swift`; libghostty joins soft-wrapped rows, so saltty cuts them back to the pane's width), draws the cursor, selection and matches over the pane (`CopyModeView.swift`), and scrolls Ghostty with `scroll_to_row`.
- Not yet: wide characters (CJK, some emoji) put the cursor in the wrong column; a yanked soft-wrapped line gets a newline where it wrapped; output or a resize during copy mode isn't seen.

## 6. Control socket and CLI ✓

- Unix socket, only usable by processes started inside saltty.
- Env vars in every pane: `TERM_PROGRAM=saltty`, `SALTTY_SOCKET`, `SALTTY_PANE_ID`.
- CLI on top, as subcommands of the app binary (`Saltty <cmd>`; a separate `saltty` can't share a name with it on macOS): `notify`, `set-status`, `split`, `send-keys`.
- `notify` uses `osascript` until saltty is a `.app` bundle.

## 7. Agent state ✓

- Claude Code hooks call `saltty set-status`: running, waiting for you, done.
- State dots on tabs.
- Tap ⌘, `a` jumps to the next agent waiting for you; tap ⌘, `o` jumps back.
- `saltty setup claude` installs the hooks after showing what it will write.

## 8. Hint mode ✓

- Tap ⌘, `f` labels URLs, paths, `file:line` and git hashes across panes. ✓
- Label opens, `⇧` + label copies. URLs open in the browser pane, hashes copy ✓
- Text files and `file:line` open in a split running `$EDITOR +line file`, resolved from the pane's folder; images, PDFs, CSV, Markdown and the like open in the browser pane, documents and archives in their app, anything else is shown in Finder ✓
- Only visible rows are read (`Hints.swift`, `HintView.swift`). Labels sit over a target's first cells. A URL or path soft-wrapped onto the next row is only found up to the wrap.

## 9. Agent teammates as panes ✓

- Claude Code's agent teams put teammates in tmux panes when `$TMUX` is set. saltty answers as `tmux` instead (`Tmux.swift`), so teammates open as saltty panes beside the lead. ✓
- `tmux` is a link to the Saltty binary in `~/.local/share/saltty/bin` (`$SALTTY_BIN`). It answers only when `$TMUX` is saltty's; otherwise it runs the real tmux. Only the calls Claude makes are mapped; layout and style calls do nothing, anything else fails loudly. ✓
- The `claude()` zsh wrapper sets `TMUX`, `TMUX_PANE` and the agent-teams flag for claude alone, so nothing else thinks it's in tmux. ✓
- The links live at a fixed path because Claude Code's `env.PATH` setting replaces the shell's PATH; setup adds the folder there. ✓

## 10. Browser pane ✓

- WKWebView pane in the split tree, saved with the tab. `Saltty browser open <url>` reuses the tab's browser pane or splits one beside the caller. ✓
- `$BROWSER` in saltty panes points at it (`saltty-browser` link in `$SALTTY_BIN`). ✓
- A tab always has a terminal; its last terminal closing closes the tab. Copy mode and hints skip browser panes. No address bar yet.
- Annotate: pick an element, pen, box, text, color, width, undo; Add to chat pastes a marked-up PNG and the element into the agent's terminal. Drawing is a native overlay; picking is page JS. ✓

## 11. Agent tools for every agent ✓

- `saltty setup`: one command, shown before written. A `saltty` skill for every agent found (`~/.claude`, `~/.agents`, `~/.gemini`, opencode, Cursor, Copilot, Goose), Claude Code hooks and `teammateMode: auto`, and a zsh block that puts `saltty` on PATH inside saltty and wraps `claude`. ✓
- Hooks call `$SALTTY_BIN/saltty`, so they survive rebuilds and moves; older hooks are replaced. ✓
- `saltty panes`: the tab's layout for agents to place things. Terminals and browser panes share pane ids. ✓
- Layout tools for agents: `split auto`, `resize`, `move`, `even`. Panes opened by a command share their row or column. ✓
- Browser automation: `snapshot` (text with refs), `click`, `fill`, `eval`, `console`, `screenshot`, `url`; `open --split`. The socket can answer after a page loads. ✓

## 12. Clickable links

- URLs, paths and `file:line` in terminal output are clickable (⌘-click), underline and show the target on hover, and open: URLs in the browser, paths in the default app or editor.
- Shares its detection with hint mode (step 8).

## Worktrees ✓

- `saltty worktrees`: the repo's worktrees with branch, clean or dirty, the open tab and its agent status. ✓
- Tap ⌘, `d`: a list with agent dots. Return or `1–9` jumps to the worktree's tab, or opens a tab in its folder. ✓
- Stale tag (remote branch gone, or merged into main and moved on) and `x` to remove one with a confirm. Refuses the main worktree, one with a tab open, and a dirty one. ✓
- Git runs off the main thread for the list, but `saltty worktrees` still runs it on the main thread.

## Review ✓

- Tap ⌘, `v`, or `saltty review`: everything uncommitted, part by part, updating as the agent edits. ✓
- `y` keep, `x` undo (patch saved first, refused if the part changed), `c` a note into the agent's prompt, `u` take back. ✓
- Binary files and submodules can't be undone here.

## Many agents at once ✓

- Mission control: tap ⌘, space. Every tab as a live card, waiting agents first, `i` answers from the card. ✓
- One task, one key: tap ⌘, `c`. Worktree, branch, tab, agent and `git config saltty.dev`; `m` in the worktree list merges. ✓
- `⌘p` finds tabs, panes, commands, folders and pages. ✓
- Command blocks in copy mode: `⇧j ⇧k`, `o`, `a`; red edge on failed ones. No folding: libghostty can't hide rows. ✓
- Peek by holding a hint, a timeline to drag in rewind, Vim keys in pages, previews that light up as files change. ✓

## Previews

Panes that show what agents make, next to them. Each is a pane kind like the browser pane, opened by `saltty` commands and by `open`.

- Browser ✓ (step 10–11).
- Markdown: render a `.md` file and follow changes as an agent writes it; `open notes.md` could land here.
- Images and PDFs, so a screenshot or a generated chart shows beside the agent.
- Diffs: what an agent changed, before you commit.

## Goal: what Claude desktop offers, in a terminal

Cover most of what the Claude desktop app gives an agent session, with saltty panes instead of app panels. Done so far: notifications, agent state, a browser preview the agent can drive, teammates side by side. Plan the rest feature by feature: diff and file review panes, plan and task views, artifact/markdown preview, permission prompts, session list and switching.

## Later

- Project switcher (`⌘P`) with saved layouts and worktree-per-task.
- Keyboard navigation in browser panes, Vimium-style: hint labels on links (like hint mode), `j k` scroll, `H L` back and forward. Find (`⌘f`), the address bar and its key (`⌘o`) are done.
- Relayout panes: preset layouts are on tap ⌘, `e` ✓. Next, the tmux shim can honour Claude's `select-layout` and `resize-pane`.
- `ctrl+hjkl` across Neovim and saltty splits.
- An optional top bar on each pane, similar to the tab bar.

## Read first

- `include/ghostty.h`: the embedding API.
- `macos/Sources/Ghostty/` in Ghostty: how the macOS app creates surfaces, routes keys and handles callbacks.
- cmux, for how a third-party app embeds libghostty. Ideas only; check its license before copying.

## Risks

- Keyboard focus between AppKit and libghostty: ⌘ keys and ⌘ taps must reach saltty, everything else the terminal. Step 2 tests this early.
- Ghostty API changes. The pinned submodule handles it.
