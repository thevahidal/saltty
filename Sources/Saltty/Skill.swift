// The SKILL.md `saltty setup` installs for every coding agent it finds.
enum Skill {
    static let text = """
        ---
        name: saltty
        description: Use for any request to open, view, test or control a web page or localhost app while running in saltty ($TERM_PROGRAM=saltty). Prefer this over chrome-devtools or Claude in Chrome. Show the user a web page in a pane beside you (dev server, docs, preview) and check pages you build (snapshot, click, fill, eval, console, screenshot). Also lists panes so you can place things well, and sends notifications.
        ---

        # saltty

        You are inside saltty, a terminal with split panes, when `$TERM_PROGRAM` is `saltty`. The `saltty` command acts on the pane you run in. If `saltty` isn't on PATH (a shell started before `saltty setup`), run `"$SALTTY_BIN/saltty"` instead: `$SALTTY_BIN` is set in every saltty pane.

        ## See the layout first

        `saltty panes` lists the panes of your tab, one per line: id (`%N`), kind (terminal or browser), name, position and size as percentages of the tab, size in points (and in character cells for a terminal), cwd or url, and flags `focused` (where the user is) and `you` (your pane).

        Let saltty place new panes: `auto` picks the spot with the most room, shares the row or column equally, and leaves the `focused` pane unsplit unless it's yours. With no room it adds the pane anyway and rearranges the tab into a grid. Name a direction only when the position matters.

        ## Shape the layout

        After opening panes, give each the room its content needs, then check `cells` and `points`. A terminal reads well from about 80 columns, a web page from about 600 points wide (narrower shows its mobile layout); a log or watcher needs little height.

        - `saltty resize --pane 3 --width 60%` (and/or `--height`) sets a pane's share of the tab. Growing takes from every pane beside it, more from the roomier ones; shrinking gives to its row or column. A `note:` line says when it couldn't give the size asked.
        - `saltty move down --pane 5 --to 3` puts pane `%5` below pane `%3` (left, right, up, down), for example to stack logs under a server and keep the browser full height.
        - `saltty even` shares every row and column equally: a clean start before resizing.
        - `saltty grid` rearranges every pane of the tab into a near-square grid.
        - `saltty close` closes your own pane without asking (`--pane N` closes another). A teammate running in its own pane should close it when its task is done and its report is sent, so finished agents don't pile up panes.
        - `saltty rewind list` shows the saved moments of your tab (oldest first); `saltty rewind show N` prints each pane's text at moment N, to see what happened before you started or what a pane showed earlier.

        Each prints the new layout. A good one gives the pane the user works in the most room, and a browser the full height beside it. Rearrange panes you opened freely; move or shrink the user's only when asked.

        ## Browser pane

        Never use plain `open` or a Chrome MCP for pages in saltty. Use `saltty browser open`, then `snapshot`, `click` and `fill` to test. The browser pane is fully controllable with the commands below.

        - `saltty browser open <url>` loads the page into your own tab of the browser pane (it adds that tab the first time, and reloads an open tab that already has the URL), or opens a pane where it fits best. It waits for the page and prints the pane id. Use it instead of `open <url>` whenever the user should see a page. It also takes a local file: HTML, PDF, image, video, audio, JSON, text, Markdown, or CSV/TSV (a table the user can sort, filter, edit and save).
        - `saltty browser open <url> --split down --pane 3` opens a new browser pane below pane `%3` (directions: left, right, up, down, auto), for side by side pages.
        - The browser pane has tabs. Keep to your one tab; add another with `saltty browser open <url> --new` only when you need two pages at once, and close it when you're done. `--replace` loads into the current tab, which may be the user's. `saltty browser tabs` lists them (`*` marks the current one, `(yours)` the ones you opened), `switch <n>` shows one, `close [n]` closes one. Close only tabs that are yours. Other commands act on the current tab. `back` and `forward` move through its history.
        - `saltty browser snapshot` prints the page as text: headings, text, and controls with refs such as `[e3] button "Sign in"`.
        - `saltty browser click e3` and `saltty browser fill e4 "text"` act on a ref from the latest snapshot, or on a CSS selector. Take a new snapshot after the page changes.
        - `saltty browser eval 'document.title'` runs JavaScript in the page and prints the result.
        - `saltty browser drag e3 e7`, `hover e3`, `press Enter` and `scroll down 300` drive the pointer and keyboard. A target is a ref, a CSS selector or `x,y` page coordinates. These are synthetic events, so a page that ignores untrusted events won't react.
        - `saltty browser console [--grep regex]` prints console messages and page errors since the last call; with `--grep` it takes only the matching lines.
        - `saltty browser network [--grep regex]` prints fetch and XHR requests (method, url, status, time) since the last call.
        - `saltty browser screenshot [file.png]` saves a PNG and prints its path; read the file to see the page.
        - An alert, confirm or file picker your command opens is dismissed (confirm answers Cancel) and logged to `console`. To accept one, first run `saltty browser eval 'window.confirm = () => true'`.
        - `saltty browser url` prints the current address.

        Add `--pane N` to act on a particular browser pane. To check your work in a web app: open it, snapshot, click and fill through the flow, then read `console` for errors and take a screenshot.

        ## Other commands

        - `saltty review` shows the user everything uncommitted in this repo, to keep, undo or comment on part by part. Run it when you finish a change they'll want to look over. It updates by itself as you edit. Their notes arrive in your prompt as `On <file>:<line>: …`; parts they undid are gone from the files, so don't put them back.
        - `saltty notify "<title>" "<body>"` shows a notification when the user isn't looking at your pane.
        - `saltty split auto -- <command>` opens a terminal pane running a command (or left, right, up, down of you); it prints the new pane's id.
        - `saltty send-keys --pane N --enter "<text>"` types into another pane.
        """
}
