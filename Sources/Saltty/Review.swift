import CryptoKit
import Foundation

// Everything uncommitted in a repo, as a page of parts to keep or undo.
struct Review {
    static let scheme = "saltty-review"
    // The parts kept so far, by repo.
    @MainActor static var kept: [String: Set<String>] = [:]
    // One at a time, so an undo never races another.
    static let queue = DispatchQueue(label: "saltty.review")

    let repo: String
    // Only this page knows it, so only this page can undo.
    let token = UUID().uuidString
    // Where the patch of each undone part is saved.
    nonisolated(unsafe) static var folder = TabStore.root.appending(path: "undone")

    init?(_ url: URL) {
        guard url.scheme == Self.scheme, FileManager.default.fileExists(atPath: url.path) else { return nil }
        repo = url.path
    }

    static func url(for dir: String) -> URL? {
        guard let root = git(["rev-parse", "--show-toplevel"], in: dir)?.trimmingCharacters(in: .newlines) else { return nil }
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.path) = (scheme, "", root)
        return parts.url
    }

    struct Hunk: Encodable, Equatable {
        struct Line: Encodable, Equatable { let kind: String, number: Int, text: String }
        // The file and the changed text, not the line numbers: an edit above doesn't make it a new part.
        var id = ""
        // Which one it is of the parts just like it.
        var copy = 1
        let file: String, title: String
        var lines: [Line] = []
        // How many more lines it has than are shown.
        var more = 0
        // The whole patch for this part alone; nil when it can't be undone from here, like a binary file.
        var patch: Data?
        var oldStart = 0, newStart = 0
        // How many lines it adds, less those it takes.
        var growth = 0

        enum CodingKeys: CodingKey { case id, file, title, lines, more }
    }

    // Nil when git fails.
    func hunks() -> [Hunk]? {
        guard let path = Self.gitPath("index", in: repo) else { return nil }
        // New files are added to a copy of the index, so the diff has them and the real one is left alone.
        let copy = FileManager.default.temporaryDirectory.appending(path: "saltty-review-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try? FileManager.default.copyItem(at: path, to: copy)
        let index = ["GIT_INDEX_FILE": copy.path]
        _ = runGit(["add", "-N", "."], in: repo, environment: index)
        // Before the first commit, everything is new.
        let base = git(["rev-parse", "--verify", "-q", "HEAD"], in: repo) == nil ? "4b825dc642cb6eb9a060e54bf8d69288fbee4904" : "HEAD"
        let diff = runGit([
            "-c", "core.quotePath=false", "-c", "diff.suppressBlankEmpty=false", "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames",
            "--src-prefix=a/", "--dst-prefix=b/", "--ignore-submodules=all", "-U3", base, "--",
        ], in: repo, environment: index)
        return diff.ok ? Self.parse(diff.output) : nil
    }

    private static func gitPath(_ name: String, in repo: String) -> URL? {
        git(["rev-parse", "--git-path", name], in: repo).map {
            URL(filePath: $0.trimmingCharacters(in: .newlines), relativeTo: URL(filePath: repo, directoryHint: .isDirectory))
        }
    }

    static func parse(_ diff: Data) -> [Hunk] {
        var hunks: [Hunk] = []
        var header: [Data] = [], body: [Data] = []
        var seen: [String: Int] = [:]
        func finish() {
            guard !header.isEmpty else { return }
            var hunk = hunk(header: header, body: body)
            seen[hunk.id, default: 0] += 1
            hunk.copy = seen[hunk.id]!
            hunks.append(hunk)
            body = []
        }
        for line in diff.split(separator: 10, omittingEmptySubsequences: false) {
            if line.starts(with: Data("diff --git ".utf8)) {
                finish()
                header = [line]
            } else if line.starts(with: Data("@@ ".utf8)) {
                if !body.isEmpty { finish() }
                body = [line]
            } else if !header.isEmpty, !line.isEmpty {
                if body.isEmpty { header.append(line) } else { body.append(line) }
            }
        }
        finish()
        // With how many are the same: when that changes, it's no longer sure which one was kept.
        for i in hunks.indices { hunks[i].id += "-\(hunks[i].copy)of\(seen[hunks[i].id]!)" }
        return hunks
    }

    private static func hunk(header: [Data], body: [Data]) -> Hunk {
        let head = header.map { String(decoding: $0, as: UTF8.self) }
        // git ends a name that has a space with a tab.
        let name = { (mark: String) in
            head.first { $0.hasPrefix(mark) }.map { String($0.dropFirst(mark.count)).trimmingCharacters(in: ["\t", "\""]) }
        }
        let file = name("+++ b/") ?? name("+++ \"b/") ?? name("--- a/") ?? name("--- \"a/")
            ?? head[0].components(separatedBy: " b/").last ?? ""
        let state = head.contains { $0.hasPrefix("new file") } ? "new file" : head.contains { $0.hasPrefix("deleted file") } ? "deleted" : nil
        guard let first = body.first.map({ String(decoding: $0, as: UTF8.self) }) else {
            let binary = head.contains { $0.hasPrefix("Binary files") }
            return Hunk(id: digest(header), file: file, title: [state, binary ? "binary file" : "no lines changed"].compactMap { $0 }.joined(separator: ", "))
        }
        // @@ -old,count +new,count @@ where it is
        let words = first.split(separator: " ", maxSplits: 4)
        let start = { (word: Substring) in Int(word.dropFirst().split(separator: ",")[0]) ?? 0 }
        var old = start(words[1]), new = start(words[2])
        var hunk = Hunk(id: digest([Data(file.utf8)] + body.dropFirst()), file: file, title: state ?? (words.count > 4 ? String(words[4]) : ""))
        (hunk.oldStart, hunk.newStart) = (old, new)
        hunk.growth = body.dropFirst().reduce(0) { $0 + ($1.first == UInt8(ascii: "+") ? 1 : $1.first == UInt8(ascii: "-") ? -1 : 0) }
        hunk.more = max(0, body.count - 1 - 400)
        for line in body.dropFirst().prefix(400) {
            let text = String(decoding: line.dropFirst(), as: UTF8.self)
            switch line.first {
            case UInt8(ascii: "+"): hunk.lines.append(.init(kind: "add", number: new, text: text)); new += 1
            case UInt8(ascii: "-"): hunk.lines.append(.init(kind: "del", number: old, text: text)); old += 1
            case UInt8(ascii: "\\"): break
            default: hunk.lines.append(.init(kind: "", number: new, text: text)); old += 1; new += 1
            }
        }
        hunk.patch = Data((header + body).joined(separator: [10])) + [10]
        return hunk
    }

    private static func digest(_ lines: [Data]) -> String {
        SHA256.hash(data: Data(lines.joined(separator: [10]))).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    struct Failure: Error { let reason: String }

    // Saves the part's patch, takes it out of the working files, and returns the patch's name.
    func undo(_ id: String) throws -> String {
        guard let hunk = hunks()?.first(where: { $0.id == id }) else { throw Failure(reason: "This part changed since. Look at it again.") }
        // git writes a backslash in names it had to escape.
        guard let patch = hunk.patch, !hunk.file.contains("\\") else { throw Failure(reason: "This one can't be undone from here.") }
        let onDisk = { git(["hash-object"] + $0 + ["--", hunk.file], in: repo) }
        guard onDisk([]) == onDisk(["--no-filters"]) else {
            throw Failure(reason: "git stores this file differently from what's on disk, so undoing here could lose some of it.")
        }
        _ = runGit(["update-index", "-q", "--refresh"], in: repo)
        let same = { runGit(["--literal-pathspecs", "diff", "--quiet"] + $0 + ["--", hunk.file], in: repo).ok }
        let staged = !same(["--cached"])
        guard !staged || same([]) else { throw Failure(reason: "Only some of this file's changes are staged. Stage or unstage them all, then undo.") }
        let name = "\(Int(Date().timeIntervalSince1970))-\(id)\(staged ? Self.staged : "").patch"
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try patch.write(to: Self.folder.appending(path: name))
        try apply(name, at: hunk.newStart, ["-R"] + (staged ? ["--index"] : []))
        return name
    }

    // In the name of a patch that was taken out of the index too.
    private static let staged = "-staged"

    func takeBack(_ name: String) throws {
        guard !name.contains("/") else { throw Failure(reason: "not allowed") }
        guard let hunk = (try? Data(contentsOf: Self.folder.appending(path: name))).flatMap({ Self.parse($0).first }) else {
            throw Failure(reason: "The saved patch is gone.")
        }
        // Where its lines are now, after the changes above them.
        let above = (hunks() ?? []).filter { $0.file == hunk.file && $0.oldStart < hunk.oldStart }
        try apply(name, at: hunk.oldStart + above.reduce(0) { $0 + $1.growth }, name.hasSuffix(Self.staged + ".patch") ? ["--index"] : [])
    }

    // `line` is where the part is in the file now. git looks there first, so it can't take a block just like it.
    private func apply(_ name: String, at line: Int, _ options: [String]) throws {
        let file = Self.folder.appending(path: name)
        let copy = FileManager.default.temporaryDirectory.appending(path: "saltty-apply-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        try Self.placed(Data(contentsOf: file), at: line).write(to: copy)
        let result = runGit(["apply", "--whitespace=nowarn"] + options + [copy.path], in: repo)
        guard result.ok else { throw Failure(reason: "The file changed since, so nothing was touched. The patch is at \(file.path)") }
    }

    private static func placed(_ patch: Data, at line: Int) -> Data {
        var rows = patch.split(separator: 10, omittingEmptySubsequences: false).map { Data($0) }
        guard let i = rows.firstIndex(where: { $0.starts(with: Data("@@ ".utf8)) }) else { return patch }
        var words = String(decoding: rows[i], as: UTF8.self).components(separatedBy: " ")
        let starts = words[1...2].map { $0.dropFirst().components(separatedBy: ",") }
        // Line 0 is a file that isn't there, or is empty.
        guard starts.allSatisfy({ $0[0] != "0" }) else { return patch }
        for (word, sign) in [(1, "-"), (2, "+")] { words[word] = sign + ([String(line)] + starts[word - 1].dropFirst()).joined(separator: ",") }
        rows[i] = Data(words.joined(separator: " ").utf8)
        return Data(rows.joined(separator: [10]))
    }
}

extension Review {
    var html: String {
        Preview.page("review · " + URL(filePath: repo).lastPathComponent, token: token, style: Self.style, body: """
            <header><div id="bar"></div><span id="count"></span><span id="agent"></span></header>
            <main></main><div id="message"></div>
            <footer><span><kbd>j k</kbd>next / previous</span><span><kbd>y</kbd>keep</span><span><kbd>x</kbd>undo</span>\
            <span><kbd>c</kbd>note to agent</span><span><kbd>u</kbd>take back</span></footer>
            """, script: "const token = \"\(token)\";\n" + Self.script)
    }

    // Colors from Theme.
    private static let style = """
        :root { color-scheme: dark; }
        body { margin: 0; background: #0F0F11; color: #E4E4E7; font: 12px/1.65 ui-monospace, monospace; }
        header, footer { position: sticky; z-index: 1; display: flex; align-items: center; height: 30px; padding: 0 12px;
            background: #131315; color: #82828A; white-space: nowrap; overflow: hidden; }
        header { top: 0; } footer { bottom: 0; gap: 14px; }
        main { padding: 8px; min-height: calc(100vh - 76px); }
        #bar { position: absolute; left: 0; bottom: 0; height: 2px; width: 100%; transform: scaleX(0); transform-origin: left;
            background: linear-gradient(90deg, #A8C79A, #E5B567); transition: transform .45s cubic-bezier(.2,1.3,.4,1); }
        #agent { margin-left: auto; } #agent.running { color: #C9B6E4; animation: breathe 1.8s infinite; } #agent.done { color: #7FB685; }
        #agent.waiting { color: #E5B567; }
        @keyframes breathe { 50% { opacity: .5; } }
        kbd { font: inherit; font-size: 10.5px; background: #1A1A1D; border: 1px solid #2A2A2F; border-radius: 4px;
            padding: 0 5px; margin-right: 5px; color: #F4F4F5; }
        .part { display: grid; grid-template-rows: auto auto 1fr; margin-bottom: 8px; border: 1px solid #1E1E21; border-radius: 8px;
            overflow: hidden; scroll-margin: 38px; transition: grid-template-rows .3s cubic-bezier(.3,1,.4,1), opacity .25s, border-color .18s, box-shadow .18s, transform .25s; }
        .part.on { border-color: #E5B56799; box-shadow: 0 0 20px #E5B56718; }
        .part.kept, .part.undone { grid-template-rows: auto auto 0fr; opacity: .5; }
        .part.undone { transform: translateX(-4px); } .undone .file { text-decoration: line-through; }
        .top { display: flex; gap: 10px; padding: 3px 10px; background: #151517; color: #82828A; white-space: nowrap; }
        .file { color: #F4F4F5; } .title { overflow: hidden; text-overflow: ellipsis; } .state { margin-left: auto; }
        .kept .state { color: #7FB685; } .undone .state { color: #E39A9A; }
        .lines { overflow: auto hidden; min-height: 0; } .lines > div { min-width: max-content; }
        .line { white-space: pre; tab-size: 4; } .line i { display: inline-block; width: 44px; margin-right: 10px; text-align: right;
            color: #4A4A50; font-style: normal; user-select: none; -webkit-user-select: none; }
        .add { background: #A8C79A1A; } .add i { color: #A8C79A; } .del { background: #E39A9A17; color: #BB9999; } .del i { color: #E39A9A; }
        .fresh .line { animation: glow 1.7s ease-out; } @keyframes glow { from { background: #E5B56770; } }
        .more { padding: 2px 10px 4px 54px; color: #82828A; }
        .notes > * { margin: 6px 10px; padding: 4px 9px; background: #1A1A1D; border: 1px solid #E5B56766; border-radius: 7px; }
        .notes input { all: unset; box-sizing: border-box; display: block; width: calc(100% - 20px); margin: 6px 10px; padding: 4px 9px;
            background: #1A1A1D; border: 1px solid #E5B567; border-radius: 7px; }
        .notes small { color: #C9B6E4; }
        #message { position: fixed; left: 0; right: 0; bottom: 44px; text-align: center; pointer-events: none; }
        #message span { display: inline-block; max-width: 80%; padding: 8px 16px; background: #1D1C1F; border: 1px solid #E5B56766;
            border-radius: 9px; box-shadow: 0 14px 40px #000; }
        @media (prefers-reduced-motion: reduce) { * { animation: none !important; transition: none !important; } }
        """

    private static let script = """
        const main = document.querySelector("main"), $ = id => document.getElementById(id);
        // Each part: { id, file, title, lines, more, state, patch, after, notes, el }. An undone one keeps its place.
        let parts = [], current = null, last = "", busy = false, noting = false, error = "", broken = "", seen = null;

        const ask = message => webkit.messageHandlers.salttySave.postMessage({ token, ...message }).then(JSON.parse);
        const make = (tag, name, text = "") => Object.assign(document.createElement(tag), { className: name, textContent: text });

        function build(part) {
            const el = make("section", "part"), top = make("div", "top"), lines = make("div", "lines"), inner = make("div", "");
            top.append(make("span", "file", part.file), make("span", "title", part.title), make("span", "state"));
            for (const { kind, number, text } of part.lines) {
                const line = make("div", "line " + kind);
                line.append(make("i", "", number), text || " ");
                inner.append(line);
            }
            if (part.more) inner.append(make("div", "more", `… ${part.more} more lines`));
            lines.append(inner);
            el.append(top, make("div", "notes"), lines);
            el.onclick = () => { if (!noting && getSelection().isCollapsed) { current = part; draw(); } };
            return el;
        }

        async function refresh() {
            const text = await webkit.messageHandlers.salttySave.postMessage({ token, do: "list" });
            if (text === last || noting || busy) return;
            last = text;
            const reply = JSON.parse(text);
            broken = reply.error ?? "";
            $("agent").className = reply.agent ?? "";
            $("agent").textContent = { running: "agent is working", done: "agent is done", waiting: "agent is waiting for you" }[reply.agent] ?? "";
            if (reply.parts) merge(reply.parts, new Set(reply.kept));
            draw();
        }

        function merge(fresh, kept) {
            const old = new Map(parts.filter(p => p.state !== "undone").map(p => [p.id, p])), at = parts.indexOf(current);
            const next = fresh.map(part => {
                const had = old.get(part.id);
                const same = had && JSON.stringify(had.lines) === JSON.stringify(part.lines);
                Object.assign(part, { state: kept.has(part.id) ? "kept" : "", notes: had?.notes ?? [] });
                if (same) return Object.assign(had, { state: part.state });
                part.el = build(part);
                if (had?.notes.length) showNotes(part);
                if (seen && !seen.has(part.id)) part.el.classList.add("fresh");
                if (current === had) current = part;
                return part;
            });
            for (const part of parts.filter(p => p.state === "undone")) {
                let i = next.findIndex(p => p.id === part.after);
                if (i < 0) i = next.findIndex(p => p.file === part.file) - 1;
                next.splice(i < -1 ? next.length : i + 1, 0, part);
            }
            seen = new Set([...(seen ?? []), ...fresh.map(p => p.id)]);
            parts = next;
            if (!parts.includes(current)) current = parts[Math.max(0, Math.min(at, parts.length - 1))] ?? null;
            const els = parts.map(p => p.el);
            // Putting them back in place would restart their animations.
            if (els.length !== main.children.length || els.some((el, i) => el !== main.children[i])) main.replaceChildren(...els);
        }

        function draw(follow = false) {
            for (const part of parts) {
                part.el.classList.toggle("on", part === current);
                for (const state of ["kept", "undone"]) part.el.classList.toggle(state, part.state === state);
                part.el.querySelector(".state").textContent = { kept: "✓ kept", undone: "undone" }[part.state] ?? "";
            }
            const done = parts.filter(p => p.state).length;
            $("count").textContent = parts.length ? `${done} of ${parts.length} reviewed` : "";
            $("bar").style.transform = `scaleX(${parts.length ? done / parts.length : 0})`;
            const text = error || broken || (!seen ? "" : !parts.length ? "nothing uncommitted" : done === parts.length ? "all reviewed" : "");
            $("message").replaceChildren(...(text ? [make("span", "", text)] : []));
            if (follow && current) {
                const tall = current.el.offsetHeight > innerHeight - 76;
                current.el.scrollIntoView({ block: tall ? "start" : "nearest", behavior: "smooth" });
            }
        }

        const step = by => { current = parts[Math.max(0, Math.min(parts.length - 1, parts.indexOf(current) + by))] ?? null; };
        const advance = () => { current = parts.find((p, i) => i > parts.indexOf(current) && !p.state) ?? parts.find(p => !p.state) ?? current; };

        async function act(key) {
            const part = current;
            error = "";
            if (key === "j" || key === "k") step(key === "j" ? 1 : -1);
            else if (!part || busy) return;
            else if (key === "c") return note(part);
            else {
                busy = true;
                try {
                    if (key === "y" && !part.state) {
                        await ask({ do: "keep", id: part.id });
                        part.state = "kept";
                        advance();
                    } else if (key === "x" && part.state !== "undone") {
                        const reply = await ask({ do: "undo", id: part.id });
                        if (reply.error) error = reply.error;
                        else {
                            Object.assign(part, { state: "undone", patch: reply.patch, after: parts[parts.indexOf(part) - 1]?.id });
                            advance();
                        }
                    } else if (key === "u" && part.state === "undone") {
                        const reply = await ask({ do: "takeBack", patch: part.patch });
                        // The next refresh shows it as a part again.
                        if (reply.error) error = reply.error; else parts.splice(parts.indexOf(part), 1);
                    } else if (key === "u" && part.state === "kept") {
                        await ask({ do: "unkeep", id: part.id });
                        part.state = "";
                    }
                } finally { busy = false; }
                last = "";
                // An error stays up until the next key.
                if (!error) await refresh();
            }
            draw(true);
        }

        function showNotes(part) {
            part.el.querySelector(".notes").replaceChildren(...part.notes.map(text => {
                const el = make("div", "", text + " ");
                el.append(make("small", "", "→ in the agent's prompt"));
                return el;
            }));
        }

        function note(part) {
            const input = make("input", "");
            input.placeholder = "tell the agent about this part…";
            part.el.querySelector(".notes").append(input);
            noting = true;
            input.focus();
            const close = () => { noting = false; showNotes(part); draw(true); };
            input.onkeydown = async event => {
                event.stopPropagation();
                if (event.key === "Escape") close();
                if (event.key !== "Enter" || event.isComposing || !input.value.trim()) return;
                const text = input.value.trim(), line = part.lines.find(l => l.kind)?.number ?? 1;
                part.notes.push(text);
                close();
                await ask({ do: "note", text: `On ${part.file}:${line}: ${text}` });
            };
        }

        onkeydown = event => {
            if (event.metaKey || event.ctrlKey || event.altKey || noting || !"jkyxcu".includes(event.key)) return;
            event.preventDefault();
            act(event.key);
        };
        (async function poll() {
            if (!seen || !document.hidden) await refresh().catch(() => {});
            setTimeout(poll, 1500);
        })();
        """
}
