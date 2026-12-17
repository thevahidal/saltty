<p align="center">
  <img src="assets/icon.png" alt="saltty" width="128">
</p>

# saltty

Don't try.

A terminal for macOS. [libghostty](https://github.com/ghostty-org/ghostty) does the drawing, because it's good at it. I added keys you can reach without breaking your hand, and a few things for the agents, since they're here now.

## What's in it

- **Thumb on ⌘.** Hold it or tap it, then type. Your shell never sees ⌘, so nobody fights over keys.
- **Tabs and splits.** One tab for each job. Split it, resize it, move around. Leave the mouse alone.
- **Copy mode.** Vim motions over what already scrolled by: `hjkl`, `w` `b`, `v`, `y`, `/`.
- **Hints.** URLs, paths, `file:line` and git hashes get a letter. Type the letter. Open it or copy it.
- **Agents.** The tab shows who's working, who's done and who's waiting on you. One key takes you there. There's a `saltty` command so they can help themselves.
- **Browser pane.** A web page next to your terminal. The agent can click, type and take pictures. You can scribble on it and send it back to the chat.

## Rules

- No terminal keybinding without Cmd. Esc, Ctrl and plain keys belong to the program in the pane.
- ⌘ `h j k l` reaches the program only in panes that opt in with `saltty nav on`.
- Never edit an agent's config without showing the change first.
- macOS first. Keep saltty logic out of AppKit types, so it can move to a shared core later.

## Build

Needs Xcode (license accepted, Metal Toolchain installed) and Zig 0.17.0 at `~/.local/share/zig/0.17.0/` (or set `ZIG`).

```
git submodule update --init
scripts/build-ghostty.sh
swift run
```

To build `Saltty.app` and install it in `~/Applications` (so Spotlight finds it):

```
scripts/bundle.sh --install
```

## Keys

Also on the website: [shortcuts and tricks](https://thevahidal.github.io/saltty/shortcuts.html).

Hold ⌘ and type, or tap ⌘ alone and then type.

| Key | Does |
|---|---|
| `h j k l` | move between panes |
| `s` then `h j k l` | split that way |
| `⌘⇧t` | reopen the last closed tab or pane, most recent first (the last 10, until you quit). Shells start fresh in the same folders |
| `r` (tap only) then `h j k l` | move the pane's edge that way, repeat until `esc`; dragging a divider with the mouse works too |
| `e` (tap only) then `e g c r m u U` | lay out the panes: `e` even out, `g` grid, `c` columns side by side, `r` rows, `m` the focused pane large with the rest stacked beside it, `u` undo the last layout change and `⇧u` redo it (resizes, moves and layouts; a split starts the history over) |
| `g` then `1–9` | go to pane N (numbers show once `g` is pressed) |
| `w` | close the pane |
| `t` | new tab |
| `n` | new window |
| `1–9` | go to tab N |
| `,` (tap only) | rename the tab |
| `m` (tap only) then `h j k l` | swap the pane with its neighbor that way, repeat until `esc` |
| `m` (tap only) then `1–9` or `n` | send the pane to window N (the status bar shows the numbers), or to a new window |
| `m` (tap only) then `⇧h ⇧l` | move the tab left or right, repeat until `esc`; dragging a tab with the mouse works too. Pinned tabs stay on the left |
| `m` (tap only) then `⇧1–9` or `⇧n` | send the tab to window N, or to a new window |
| `[` | copy mode |
| `f` (tap only) | hints: label URLs, paths and git hashes |
| `a` (tap only) | jump to the next agent waiting for you |
| `o` (tap only) | jump back to where you were |
| `d` (tap only) | worktrees: `j k` move, `⏎` or `1–9` open its tab (or a new one), `x` remove |
| `u` (tap only) | rewind: step through this tab's saved moments with `h l` (`H L` ten at a time, `0 $` first and last), `b` branches the moment into a new tab, `esc` returns |
| `b` then a key | the tab's browser pane, from any pane: `r` reload, `h l` back and forward, `j k` next and previous tab, `t` new tab, `w` close tab, `o` type an address |
| `b p` then a key | its paint tools: `s` pick, `d` draw, `b` box, `t` text, `a` crop to an area, `c` color, `w` width, `u r` undo and redo, `x` clear, `⏎` add to chat, `h` hide |

In a focused browser pane, ⌘ `h` and `l` walk its tabs, then carry on to the neighbouring pane at either end. ⌘ `r` also reloads, `[` and `]` go back and forward, and `w` closes the browser tab (the last one closes the pane).

In Neovim, `h j k l` can move between splits first and on to the next pane at the edge. The program turns this on with `saltty nav on`, gets ⌘ `h j k l` as `<D-h>` and so on, and calls `saltty focus <direction>` when it has nowhere left to go. `saltty nav off` turns it off, as does the shell's next finished command.

For Neovim the repo is its own plugin. With lazy.nvim, put this in `lua/plugins/saltty.lua`:

```lua
-- submodules = false skips cloning Ghostty.
return { "thevahidal/saltty", lazy = false, submodules = false }
```

The `+` after the last tab opens a new one. Tabs in the top bar also take a click to switch, a double-click to rename and a drag to reorder. Tap ⌘ and pause to see the keys.

Drag a pane by its header: let go on the middle of another to swap them, or near an edge to put it on that side. Drop it on a tab to join that tab, on `+` for a new tab, on another window's pane to sit beside it, or outside every window for a new one; its shell keeps running. A tab left without a terminal gets a new one. `esc` cancels.

Each window has its own tabs, so put one on every screen. A dragged tab follows the pointer while the others slide aside; `esc` puts it back. Drag it off the bar and a preview follows you: let go over another window's bar, which opens a gap for it, to move it there, or anywhere else to give it a window; its shells keep running. `a`, `o` and `d` search every window. All of them, and where they sit, come back at launch; pinned tabs reopen in the first, wherever you moved them. The red button closes a window and its tabs, and on the last window quits.

### Agents: `saltty setup`

Run `Saltty setup` once from a saltty pane. It lists every file it would change, shows what it adds, and writes only after you say yes. Running it again only adds what's missing.

- **Every coding agent it finds** gets a `saltty` skill: Claude Code, Codex and others that read `~/.agents/skills`, Gemini CLI, opencode, Cursor, Copilot, Goose. The skill teaches the agent to check `saltty panes`, open pages in the browser pane, and test them.
- **zsh**: inside saltty only, saltty's commands go first on PATH (`saltty`, `open`, `tmux`, all links in `~/.local/share/saltty/bin`), and a `claude()` wrapper makes Claude Code think it's in tmux. saltty's `tmux` answers only when `$TMUX` is saltty's, which only that wrapper sets; anywhere else it runs your real tmux. Likewise `open` only sends pages to saltty inside saltty.
- **Claude Code**: hooks that put a dot on the tab (amber waiting, purple running, green done), and `"teammateMode": "auto"` (kept if you've set your own). If your settings set `env.PATH`, Claude uses that instead of your shell's PATH, so setup adds saltty's folder to the front of it.

With that, Claude Code's [agent teams](https://code.claude.com/docs/en/agent-teams) open teammates as saltty panes, named after the teammate. Each teammate goes where there is most room (the requested side when there is none) and shares that row or column equally; Claude's other tmux layout requests are ignored.

`saltty panes` lists the tab's panes (id, kind, name, position, size, cwd or url, which is focused, which is you), so an agent can choose where to put things. `saltty resize --pane N --width 60%` (or `--height`) sizes one, `saltty move down --pane N --to M` rearranges them, `saltty even` evens them all out, and `saltty grid` rearranges them into a near-square grid, and `saltty close` lets a finished teammate close its own pane. `saltty worktrees` lists the repo's worktrees (branch, clean or dirty, open tab and agent status).

The worktree list (`⌘ d`) tags a worktree `stale` when its remote branch is gone, or its branch is merged into main and has moved on from it. `x` removes one after a confirm, never the main worktree, one with a tab open, or one git refuses (uncommitted changes). A branch fast-forwarded into main looks like a fresh one, so it isn't tagged.

To do:

- Consider capital letters (⇧ + letter) for some keys, e.g. split with `S` then `h j k l` instead of `s` then `h j k l`.

### Copy mode

Plain keys, no ⌘, until you leave.

| Key | Does |
|---|---|
| `h j k l`, `w b e`, `0 ^ $` | move |
| `gg` / `G` | top / bottom of the scrollback |
| `u` / `d` | half a page up / down |
| `v` / `V` | select characters / lines |
| `y` | copy the selection and leave |
| `/` then `enter` | search (case-sensitive only with a capital letter) |
| `n` / `N` | next / previous match |
| `esc` | drop the selection, or leave |

### Hints

Tap ⌘, `f`: every URL, path, `file:line` and git hash in the tab's panes gets a label.

| Key | Does |
|---|---|
| label | open: a URL, image, PDF, HTML, media, CSV or Markdown file in the browser pane; text, code and any `file:line` in `$EDITOR` in a split; a folder in Finder; office documents and archives in their app; anything else, such as a program or an app, is only shown in Finder; a git hash is copied. With `open-in-pane = false`, or no room for a pane, what the pane would show opens in its default app |
| `⇧` + label | copy |
| `esc` | cancel |

### Browser pane

`saltty browser open <url or file>` opens a web page or local file in a new pane where it fits best (with no room it regrids the tab), or uses the tab's browser pane if there already is one. Each terminal pane gets one browser tab there, which its next `open` loads into, so agents don't pile up tabs; `--new` adds another, `--replace` loads into the current tab, and an open tab that already has the URL is reloaded; `--split <direction>` (with `--pane N`) opens a new one exactly there, and `--split auto` picks the spot with the most room (`saltty split auto` does the same for terminals). A new pane opened by a `saltty` command shares its row or column equally with its neighbours; your own splits stay halves. It doesn't take focus. Move into it with ⌘ `h j k l` like any pane; `w` closes its current tab. Swipe for back and forward. The pane has its own tabs above the address bar (＋ for a new one, ✕ to close; closing the last closes the pane), and a link that wants a new window opens in one. They are saved with the saltty tab. Closing a browser tab drops its unsaved CSV edits and marks.

The toolbar floating over the foot of the page marks it up for your agent. Its ✕ closes it, and the pencil at the end of the address bar opens it again. Pick an element with the pointer (its selector, HTML, styles and React component go along), draw, box or write on the page, drag an area to send only that part, then **Add to chat**: a PNG of the page with your marks and the element's details are pasted into the tab's agent terminal, without sending. `esc` puts the tool down and drops your marks; so does closing the toolbar or loading another page. Drawings scroll with the page, though not with a scrolling box inside it.

Agents (or you) can drive it:

| Command | Does |
|---|---|
| `saltty browser open <url> [--split <dir>] [--new] [--replace]` | open in your tab of the browser pane; `--split` for a new pane, `--new` for another tab, `--replace` for the current tab |
| `saltty browser tabs`, `switch <n>`, `close [n]` | list, show or close tabs |
| `saltty browser back`, `forward` | move through the tab's history |
| `saltty browser snapshot` | the page as text, controls labelled with refs like `[e3] button "Sign in"` |
| `saltty browser click <ref or css>` | click, then wait for any page it loads |
| `saltty browser fill <ref or css> <text>` | type into a field (works with React and friends) |
| `saltty browser eval <js>` | run JavaScript, print the result |
| `saltty browser console` | console output and page errors since the last call |
| `saltty browser screenshot [file.png]` | save a PNG, print its path |
| `saltty browser url` | the current address |

`open <url>` in a saltty shell opens it there too: saltty's own `open` comes first on PATH (after `saltty setup`). Web addresses and local HTML, PDF, image, video, audio, JSON, text, Markdown and CSV/TSV files go to the pane; anything else, or any flag like `open -a Safari …`, goes to macOS `open`. So agents that open a page by habit, like Claude Code checking a dev server, show it beside them without being told. Turn it off with `open-in-pane = false`.

`$BROWSER` in saltty panes points at it as well, so tools that honour it (`python -m webbrowser`, `gh browse`, many dev servers) open there too. A sign-in started through `open` or `$BROWSER` in a saltty shell opens in the pane, without your normal browser's cookies; use `open -a Safari <url>` (or `open-in-pane = false`) when you need them.

CSV and TSV files open as a table: click a header to sort, type to filter, click a cell to edit, then **Save** or ⌘⏎. The first row is the header. Saving keeps the delimiter and line endings but drops quotes a field doesn't need, and refuses if the file changed on disk since it was shown. Reloading or closing the pane drops unsaved edits. Markdown files open rendered; raw HTML in them shows as text. Files over 2 MB or not UTF-8 aren't rendered.

A tab always keeps a terminal: closing its last terminal closes the tab, browser pane and all.

## Config

Optional `~/.config/saltty/config`, read at launch, Ghostty-style:

```
pane-edge = stop    # what h/j/k/l do at the edge: stop (default), wrap, or split
open-in-pane = true # `open <url>` in saltty shells uses the browser pane (default), or false for your browser
browser-tabs-as-panes = true         # ⌘h/⌘l walk a browser pane's tabs first (default); false moves between panes only
browser-new-tab = true             # ⌘t in a browser pane opens a browser tab (default); false opens a saltty tab
search-engine = https://duckduckgo.com/?q=%s  # for text that is not an address; off to do nothing
browser-profile = personal             # logins for browser panes; unset shares one
profile = work ~/.claude-work          # panes opened from a shell with this CLAUDE_CONFIG_DIR use "work"
```

Each profile keeps its own cookies, so two Claude accounts can stay logged in side by side. `saltty browser open <url> --profile work` picks one by hand. Log in once per profile.

Terminal settings (fonts, colors, shell) stay in your Ghostty config. saltty ships default colors from its design; anything you set there wins.

## Status

It's early. Things may break. Splits, tabs, copy mode, hints, teammate panes, the browser pane and the keys above work. See [PLAN.md](PLAN.md).
