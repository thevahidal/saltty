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
- **Many at once.** Give an agent a task and it gets its own branch and tab. See every tab on one screen and answer from there. Review what they changed, keep it or undo it.
- **Browser pane.** A web page next to your terminal. The agent can click, type and take pictures. You can scribble on it and send it back to the chat.

## Keys

Hold ⌘ and type, or tap ⌘ alone and then type. Forget one? Tap and wait.

| Key | Does |
|---|---|
| `h j k l` | move between panes |
| `s` then `h j k l` | split that way |
| `m` then `h j k l` | move the pane that way |
| `m` then `⇧h ⇧l` | move the tab left or right |
| `w` | close the pane |
| `t` | new tab |
| `⌘⇧t` | reopen the last closed tab or pane |
| `1–9` | go to tab N |
| `[` | copy mode |
| `f` (tap only) | hints |
| `a` (tap only) | jump to the next agent waiting for you |
| `space` (tap only) | mission control: every tab at once |
| `c` (tap only) | new agent task |
| `v` (tap only) | review what's uncommitted |
| `⌘p` (held) | find anything |
| `u` (tap only) | rewind: step through this tab's saved moments |

All the keys: [shortcuts and tricks](https://thevahidal.github.io/saltty/shortcuts.html).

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

To work on saltty from inside saltty, run this in a pane. Your checkout runs live in a pane beside it, rebuilt on every change, with its own session in `~/.config/saltty-dev`. Moving past its last pane with `⌘h/j/k/l` leaves it, and so does `⌘esc`.

```
scripts/dev.sh
```

## Docs

[Agents, the browser pane, Neovim, config and more](https://thevahidal.github.io/saltty/docs.html). Run `saltty setup` once from a saltty pane to set up your agents.

## Status

It's early. Things may break. See [PLAN.md](PLAN.md).
