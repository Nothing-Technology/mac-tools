import AppKit
import ServiceManagement

struct WatchedFolder {
    let name: String
    let url: URL
    let defaultsKey: String

    var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
}

enum Schedule: String, CaseIterable {
    case off, hourly, daily

    var title: String {
        switch self {
        case .off: "Off"
        case .hourly: "Every Hour"
        case .daily: "Every Day"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .hourly: 3600
        case .daily: 86400
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Automatic cleanups leave files alone until they have been there this long.
    private let automaticMinimumAge: TimeInterval = 3600

    private let folders: [WatchedFolder]
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var isWorking = false
    private var lastMoved: [Cleaner.Moved] = []
    private var statusText: String?

    init(desktop: URL, downloads: URL) {
        folders = [
            WatchedFolder(name: "Desktop", url: desktop, defaultsKey: "cleanDesktop"),
            WatchedFolder(name: "Downloads", url: downloads, defaultsKey: "cleanDownloads"),
        ]
    }

    private var schedule: Schedule {
        get { Schedule(rawValue: UserDefaults.standard.string(forKey: "schedule") ?? "") ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "schedule") }
    }

    private var lastAutomaticRun: Date {
        get { UserDefaults.standard.object(forKey: "lastAutomaticRun") as? Date ?? Date() }
        set { UserDefaults.standard.set(newValue, forKey: "lastAutomaticRun") }
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Tidy")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "Tidy"

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu

        // Checking often against a stored date keeps the schedule right across sleep and restarts.
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.runAutomaticCleanupIfDue()
        }

        // Read both folders once now, so macOS asks for access at launch and not mid-click.
        let urls = folders.map(\.url)
        DispatchQueue.global(qos: .utility).async {
            for url in urls { _ = try? Cleaner.looseFiles(in: url) }
        }
    }

    func openMenu() { statusItem.button?.performClick(nil) }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        var total = 0
        var folderItems: [NSMenuItem] = []
        for (index, folder) in folders.enumerated() {
            let detail: String
            if let files = try? Cleaner.looseFiles(in: folder.url) {
                detail = Self.count(files.count)
                if folder.isEnabled { total += files.count }
            } else {
                detail = "no access"
            }
            let item = add("\(folder.name): \(detail)", #selector(toggleFolder(_:)))
            item.tag = index
            item.state = folder.isEnabled ? .on : .off
            folderItems.append(item)
        }

        let clean = add(isWorking ? "Working…" : "Move \(Self.count(total)) to Trash…", #selector(cleanNow))
        clean.isEnabled = total > 0 && !isWorking
        menu.addItem(clean)

        let undo = add("Undo Last Cleanup", #selector(undoLast))
        undo.isEnabled = !lastMoved.isEmpty && !isWorking
        menu.addItem(undo)

        if let statusText {
            let status = add(statusText, nil)
            status.isEnabled = false
            menu.addItem(status)
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Clean These Folders"))
        folderItems.forEach(menu.addItem)
        if folders.contains(where: { (try? Cleaner.looseFiles(in: $0.url)) == nil }) {
            menu.addItem(add("Allow Folder Access…", #selector(openPrivacySettings)))
        }

        menu.addItem(.separator())
        let automatic = add("Clean Automatically", nil)
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for option in Schedule.allCases {
            let item = add(option.title, #selector(chooseSchedule(_:)))
            item.representedObject = option.rawValue
            item.state = option == schedule ? .on : .off
            submenu.addItem(item)
        }
        automatic.submenu = submenu
        menu.addItem(automatic)

        let login = add("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Tidy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func add(_ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private static func count(_ n: Int) -> String { n == 1 ? "1 File" : "\(n) Files" }

    // MARK: Actions

    @objc private func toggleFolder(_ sender: NSMenuItem) {
        folders[sender.tag].isEnabled.toggle()
    }

    @objc private func cleanNow() {
        let enabled = folders.filter(\.isEnabled)
        let files = enabled.flatMap { (try? Cleaner.looseFiles(in: $0.url)) ?? [] }
        guard !files.isEmpty else { return }

        var names = files.prefix(8).map { "• \($0.lastPathComponent)" }
        if files.count > 8 { names.append("…and \(files.count - 8) more") }

        let confirmed = ask(
            title: "Move \(Self.count(files.count).lowercased()) to the Trash?",
            text: "From \(enabled.map(\.name).joined(separator: " and ")). Folders and what's inside them stay put.\n\n"
                + names.joined(separator: "\n"),
            button: "Move to Trash")
        // Only the files counted in the question are moved, even if more arrive meanwhile.
        if confirmed { trash(files) }
    }

    @objc private func undoLast() {
        guard !isWorking else { return }
        let items = lastMoved
        isWorking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let failed = Cleaner.restore(items)
            DispatchQueue.main.async {
                self.isWorking = false
                self.lastMoved = failed
                self.statusText = "Put back \(Self.count(items.count - failed.count).lowercased())"
                if !failed.isEmpty {
                    self.tell(
                        title: "\(Self.count(failed.count)) could not be put back",
                        text: "They may have been removed from the Trash, or a file with the same name is already there. "
                            + "If they are still in the Trash, right-click them there and choose Put Back.")
                }
            }
        }
    }

    @objc private func chooseSchedule(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let choice = Schedule(rawValue: raw), choice != schedule else { return }
        if choice != .off {
            let confirmed = ask(
                title: "Clean automatically \(choice.title.lowercased())?",
                text: "Tidy will move loose files to the Trash without asking first. "
                    + "Files that arrived in the last hour are left until the next cleanup.",
                button: "Turn On")
            guard confirmed else { return }
        }
        lastAutomaticRun = Date()
        schedule = choice
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            tell(title: "Could not change Open at Login", text: error.localizedDescription)
        }
    }

    @objc private func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }

    // MARK: Cleaning

    private func runAutomaticCleanupIfDue() {
        guard !isWorking, let interval = schedule.interval,
              Date().timeIntervalSince(lastAutomaticRun) >= interval else { return }
        lastAutomaticRun = Date()
        let files = folders.filter(\.isEnabled).flatMap {
            (try? Cleaner.looseFiles(in: $0.url, minimumAge: automaticMinimumAge)) ?? []
        }
        if !files.isEmpty { trash(files) }
    }

    private func trash(_ files: [URL]) {
        guard !isWorking else { return }
        isWorking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Cleaner.moveToTrash(files)
            DispatchQueue.main.async {
                self.isWorking = false
                if !outcome.moved.isEmpty { self.lastMoved = outcome.moved }
                let time = Date().formatted(date: .omitted, time: .shortened)
                self.statusText = "Moved \(Self.count(outcome.moved.count).lowercased()) at \(time)"
                    + (outcome.failed.isEmpty ? "" : ", \(outcome.failed.count) failed")
            }
        }
    }

    // MARK: Alerts

    private func ask(title: String, text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func tell(title: String, text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
