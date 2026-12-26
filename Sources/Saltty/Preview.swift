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
            return page("<article>\(Markdown.html(text, folder: file.deletingLastPathComponent()))</article>")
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

    // The first row is the header. Sorting and filtering change the view only, never `rows`.
    private static let table = """
        const limit = 2000;
        const find = (id) => document.getElementById(id);
        const head = rows[0] ?? [];
        const width = rows.reduce((most, row) => Math.max(most, row.length), 0);
        let sort = null, dirty = false;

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
