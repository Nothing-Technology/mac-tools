import AppKit

/// Runs the real cleanup code on dummy folders and writes the results to results.txt.
func runChecks(root: URL) {
    let fm = FileManager.default
    let folder = root.appendingPathComponent("Desktop")
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        lines.append("\(ok ? "PASS" : "FAIL")  \(name)\(ok || detail.isEmpty ? "" : "  [\(detail)]")")
    }
    func exists(_ path: String) -> Bool { fm.fileExists(atPath: folder.appendingPathComponent(path).path) }

    do {
        let found = try Cleaner.looseFiles(in: folder)
        let names = Set(found.map(\.lastPathComponent))
        check("finds only loose files", names == ["tidy-a.txt", "tidy-b.png", "tidy-noext"], "\(names)")
        check("age limit skips new files", try Cleaner.looseFiles(in: folder, minimumAge: 3600).isEmpty)
        check("age limit includes older files",
              try Cleaner.looseFiles(in: folder, minimumAge: 3600, now: Date().addingTimeInterval(7200)).count == 3)

        let outcome = Cleaner.moveToTrash(found)
        check("moves all to Trash", outcome.moved.count == 3 && outcome.failed.isEmpty, "\(outcome.failed)")
        check("loose files are gone", !exists("tidy-a.txt") && !exists("tidy-b.png") && !exists("tidy-noext"))
        check("everything else is untouched",
              exists("Folder/inside.txt") && exists("Fake.app/file") && exists("movie.crdownload")
              && exists(".hidden") && exists("link"))
        check("files are in the Trash", outcome.moved.allSatisfy { $0.trashed.path.contains("/.Trash/") },
              "\(outcome.moved.map(\.trashed.path))")

        // Undo must not overwrite a new file that took the old name.
        try "new".write(to: folder.appendingPathComponent("tidy-a.txt"), atomically: true, encoding: .utf8)
        let blocked = Cleaner.restore(outcome.moved)
        check("undo restores the rest", exists("tidy-b.png") && exists("tidy-noext"), "\(blocked.count) blocked")
        try check("undo does not overwrite", blocked.count == 1
              && (String(contentsOf: folder.appendingPathComponent("tidy-a.txt"), encoding: .utf8)) == "new")
        try fm.removeItem(at: folder.appendingPathComponent("tidy-a.txt"))
        try check("undo works on retry", Cleaner.restore(blocked).isEmpty
              && (String(contentsOf: folder.appendingPathComponent("tidy-a.txt"), encoding: .utf8)) == "original")
        check("missing file is reported, not a crash",
              Cleaner.moveToTrash([folder.appendingPathComponent("nope")]).failed.count == 1)
    } catch {
        check("no unexpected error", false, "\(error)")
    }
    try? lines.joined(separator: "\n").write(to: root.appendingPathComponent("results.txt"), atomically: true, encoding: .utf8)
}

/// Drives the real menu actions: cancel, confirm, then undo. Logs the visible files after each.
func runClickCheck(root: URL, delegate: AppDelegate) {
    var log = ""
    func snapshot(_ step: String) {
        let names = ["Desktop", "Downloads"].flatMap {
            (try? Cleaner.looseFiles(in: root.appendingPathComponent($0)))?.map(\.lastPathComponent) ?? ["unreadable"]
        }
        log += "\(step): \(names)\n"
    }
    func pressButton(_ index: Int) {
        let timer = Timer(timeInterval: 1, repeats: false) { _ in
            func buttons(_ view: NSView) -> [NSButton] {
                view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons($0) }
            }
            let title = index == 0 ? "Move to Trash" : "Cancel"
            NSApp.modalWindow?.contentView.map(buttons)?.first { $0.title == title }?.performClick(nil)
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        snapshot("start")
        pressButton(1)
        delegate.perform(Selector(("cleanNow")))
        snapshot("after Cancel")
        pressButton(0)
        delegate.perform(Selector(("cleanNow")))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            snapshot("after Move to Trash")
            delegate.perform(Selector(("undoLast")))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                snapshot("after Undo")
                try? log.write(to: root.appendingPathComponent("clicks.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
        }
    }
}
