import Foundation

// A local file the browser pane renders itself: CSV and TSV as an editable table, Markdown as a page.
struct Preview {
    let file: URL
    // What was on disk when shown, to notice changes made since.
    var data: Data
    var csv: CSV?
    // Only this page knows it, so only this page can save.
    let token = UUID().uuidString

    // Nil for other files, and for ones too big or not UTF-8; WebKit gets those as they are.
    init?(_ url: URL) {
        let kind = url.pathExtension.lowercased()
        guard url.isFileURL, ["csv", "tsv", "md", "markdown"].contains(kind),
              let data = try? Data(contentsOf: url), data.count <= 2_000_000,
              let text = String(data: data, encoding: .utf8) else { return nil }
        file = url
        self.data = data
        if kind == "csv" || kind == "tsv" { csv = CSV(text, delimiter: kind == "tsv" ? "\t" : ",") }
    }

    var html: String {
        guard let csv else {
            let text = String(decoding: data, as: UTF8.self)
            return page("<article>\(Markdown.html(text, folder: file.deletingLastPathComponent()))</article>", script: Self.article)
        }
        // `<` escaped so a cell can't close the script tag.
        let rows = String(decoding: (try? JSONEncoder().encode(csv.rows)) ?? Data("[]".utf8), as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c")
        return page("""
            <header><input id="filter" placeholder="Filter rows"><span id="status"></span>\
            <button id="overwrite" hidden>Overwrite</button><button id="save" disabled>Save ⌘⏎</button></header>
            <table><thead></thead><tbody></tbody></table>
            """, script: "const rows = \(rows), token = \"\(token)\";\n" + Self.table)
    }

    // The same page over what's on disk now; nil when that's what it shows.
    func changedOnDisk() -> Preview? {
        guard let new = try? Data(contentsOf: file), new != data, new.count <= 2_000_000, let text = String(data: new, encoding: .utf8) else { return nil }
        var fresh = self
        fresh.data = new
        if let csv { fresh.csv = CSV(text, delimiter: csv.delimiter) }
        return fresh
    }

    // For the page's `salttyUpdate`.
    var content: Any { csv?.rows ?? Markdown.html(String(decoding: data, as: UTF8.self), folder: file.deletingLastPathComponent()) }

    enum SaveError: Error { case changed }

    // Refuses, unless forced, when the file changed since it was shown or last saved.
    mutating func save(_ rows: [[String]], force: Bool) throws {
        guard var csv else { return }
        // A symlink stays a symlink.
        let target = file.resolvingSymlinksInPath()
        guard force || (try? Data(contentsOf: target)) == data else { throw SaveError.changed }
        csv.rows = rows
        let new = Data(csv.text.utf8)
        try new.write(to: target, options: .atomic)
        self.csv = csv
        data = new
    }

    private func page(_ body: String, script: String = "") -> String {
        Self.page(file.lastPathComponent, token: token, style: Self.style, body: body, script: script)
    }

    // Scripts in the file's content can't run: only the one with this nonce does.
    static func page(_ title: String, token: String, style: String, body: String, script: String) -> String {
        """
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: https:; \
        style-src 'unsafe-inline'; script-src 'nonce-\(token)'">
        <title>\(Markdown.escape(title))</title>
        <style>\(style)</style>
        \(body)
        <script nonce="\(token)">\(script)</script>
        """
    }

    // Colors from Theme.
    private static let style = """
        :root { color-scheme: dark; }
        body { margin: 0; background: #0C0C0D; color: #F4F4F5; font: 13px/1.6 -apple-system, sans-serif; }
        article { max-width: 760px; margin: 0 auto; padding: 24px; }
        .fresh { animation: fresh 2.2s cubic-bezier(.2,.8,.3,1) backwards; }
        @keyframes fresh { 0% { background: #C9B6E4AA; box-shadow: 0 0 18px #C9B6E466; color: #0C0C0D; } 25% { background: #E5B56766; color: inherit; } 100% { background: transparent; box-shadow: none; } }
        @media (prefers-reduced-motion: reduce) { .fresh { animation: none; outline: 1px solid #E5B567; } }
        a { color: #E5B567; }
        img { max-width: 100%; }
        pre, code { font-family: ui-monospace, monospace; background: #151517; border-radius: 4px; }
        pre { padding: 12px; overflow-x: auto; }
        blockquote { margin: 0; padding-left: 12px; border-left: 2px solid #4A4A50; color: #A1A1AA; }
        table { border-collapse: collapse; }
        td, th { border: 1px solid #222226; padding: 4px 8px; text-align: left; vertical-align: top; }
        header { position: sticky; top: 0; display: flex; gap: 8px; align-items: center; padding: 8px; background: #151517; height: 24px; }
        header + table { font-family: ui-monospace, monospace; font-size: 12px; }
        header + table td { white-space: pre-wrap; min-width: 40px; }
        thead th { position: sticky; top: 40px; background: #1A1A1D; cursor: pointer; white-space: nowrap; }
        input, button { font: inherit; color: inherit; background: #1A1A1D; border: 1px solid #2A2A2F; border-radius: 4px; padding: 1px 8px; }
        button:disabled { color: #82828A; }
        #status { flex: 1; color: #A1A1AA; }
        """

    // Blocks that weren't there before light up.
    private static let article = """
        window.salttyUpdate = html => {
          const article = document.querySelector("article"), next = document.createElement("article");
          article.querySelectorAll(".fresh").forEach(part => part.removeAttribute("class"));
          const old = new Set([...article.children].map(block => block.outerHTML));
          next.innerHTML = html;
          for (const block of next.children) {
            // Of a list or table, only the lines that changed.
            const parts = /^(UL|OL|TABLE)$/.test(block.tagName) ? [...block.querySelectorAll("li, tr")] : [block];
            const lines = new Set([...article.querySelectorAll("li, tr")].map(line => line.outerHTML));
            if (!old.has(block.outerHTML)) for (const part of parts.filter(part => part === block || !lines.has(part.outerHTML))) part.dataset.fresh = "";
          }
          for (const part of next.querySelectorAll("[data-fresh]")) { part.className = "fresh"; delete part.dataset.fresh; }
          article.replaceChildren(...next.childNodes);
          // The next update compares without the marks.
          setTimeout(() => article.querySelectorAll(".fresh").forEach(part => part.removeAttribute("class")), 2300);
          return true;
        };
        """

    // The first row is the header. Sorting and filtering change the view only, never `rows`.
    private static let table = """
        const limit = 2000;
        const find = (id) => document.getElementById(id);
        let head = rows[0] ?? [];
        let width = rows.reduce((most, row) => Math.max(most, row.length), 0);
        let sort = null, dirty = false;
        // Rows just changed on disk, with the columns to light up.
        let fresh = new Map();

        // Refused while there are unsaved edits or a cell is being edited.
        window.salttyUpdate = next => {
          if (dirty || document.activeElement?.isContentEditable) return false;
          const old = rows.slice(), before = new Set(old.map(row => JSON.stringify(row))), after = new Set(next.map(row => JSON.stringify(row)));
          // A column that is new by name, so the ones after it don't count as changed.
          const from = (next[0] ?? []).map((name, i) => old[0]?.[i] === name ? i : old[0]?.indexOf(name) ?? -1);
          const same = from.every((column, i) => column === i) && old[0]?.length === from.length;
          fresh = new Map();
          next.forEach((row, i) => {
            if (same && before.has(JSON.stringify(row))) return;
            // The row it replaced; none if that one only moved, so this one was put in.
            const was = same && after.has(JSON.stringify(old[i])) ? undefined : old[i];
            const cells = row.map((_, column) => column).filter(column => !was || was[from[column]] !== row[column]);
            if (cells.length) fresh.set(row, new Set(cells));
          });
          rows.splice(0, rows.length, ...next);
          head = rows[0] ?? [];
          width = rows.reduce((most, row) => Math.max(most, row.length), 0);
          draw();
          fresh = new Map();
          return true;
        };

        function status(text) {
          find("status").textContent = text;
        }

        function draw() {
          const wanted = find("filter").value.toLowerCase();
          let shown = rows.slice(1).filter(row => row.some(cell => cell.toLowerCase().includes(wanted)));
          if (sort) shown.sort((a, b) => sort.way * (a[sort.column] ?? "").localeCompare(b[sort.column] ?? "", undefined, { numeric: true }));
          const header = document.createElement("tr");
          for (let column = 0; column < width; column++) {
            const th = document.createElement("th");
            th.textContent = (head[column] ?? "") + (sort?.column === column ? (sort.way > 0 ? " ↑" : " ↓") : "");
            if (fresh.get(head)?.has(column)) th.className = "fresh";
            th.onclick = () => {
              sort = sort?.column !== column ? { column, way: 1 } : sort.way > 0 ? { column, way: -1 } : null;
              draw();
            };
            header.append(th);
          }
          document.querySelector("thead").replaceChildren(header);
          document.querySelector("tbody").replaceChildren(...shown.slice(0, limit).map(row => {
            const tr = document.createElement("tr");
            for (let column = 0; column < width; column++) {
              const td = document.createElement("td");
              td.textContent = row[column] ?? "";
              td.contentEditable = "plaintext-only";
              if (fresh.get(row)?.has(column)) {
                td.className = "fresh";
                td.style.animationDelay = Math.min(rows.indexOf(row) * 18, 500) + "ms";
              }
              td.oninput = () => {
                while (row.length <= column) row.push("");
                row[column] = td.textContent;
                dirty = true;
                find("save").disabled = false;
                status("unsaved");
              };
              tr.append(td);
            }
            return tr;
          }));
          if (!dirty) status(shown.length > limit ? `first ${limit} of ${shown.length} rows` : `${shown.length} rows`);
        }

        async function save(force) {
          if (!dirty) return;
          try {
            await webkit.messageHandlers.salttySave.postMessage({ token, rows, force });
            dirty = false;
            find("save").disabled = true;
            find("overwrite").hidden = true;
            status("saved");
          } catch (error) {
            const changed = error.message === "changed";
            find("overwrite").hidden = !changed;
            status(changed ? "not saved: the file changed on disk. Reload to see it, or overwrite." : "not saved: " + error.message);
          }
        }

        find("filter").oninput = draw;
        find("save").onclick = () => save(false);
        find("overwrite").onclick = () => save(true);
        document.addEventListener("keydown", (event) => {
          if (event.key !== "Enter") return;
          if (event.metaKey) {
            event.preventDefault();
            save(false);
          } else if (!event.shiftKey && event.target.isContentEditable) {
            event.preventDefault();
            event.target.blur();
          }
        });
        draw();
        """
}
