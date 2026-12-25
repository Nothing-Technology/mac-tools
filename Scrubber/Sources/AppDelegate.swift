import AppKit
import ServiceManagement
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    enum Phase { case idle, starting, recording, finishing }

    let model = PlayerModel()
    let state = AppState()
    let popover = NSPopover()
    private(set) var phase = Phase.idle { didSet { updateIcon() } }

    private let folder: URL
    private let recorder = Recorder()
    private var statusItem: NSStatusItem!
    private var currentFile: URL?
    private let redDot = CALayer()
    private var keyMonitor: Any?
    private var quitWhenDone = false

    init(folder: URL) { self.folder = folder }

    // MARK: Launch and quit

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(iconClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // The red dot sits on top of the icon's own dot, so the ring keeps the menu bar's color.
            button.wantsLayer = true
            redDot.backgroundColor = NSColor.systemRed.cgColor
            redDot.zPosition = 1
            button.layer?.addSublayer(redDot)
        }
        updateIcon()

        let host = NSHostingController(rootView: ContentView(state: state, model: model))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = false

        recorder.onInterrupted = { [weak self] in self?.stopRecording() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        if let latest = latestRecording() { Task { try? await model.load(latest) } }
    }

    /// Finishes saving a recording in progress before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch phase {
        case .idle: return .terminateNow
        case .starting: return .terminateCancel
        case .recording, .finishing:
            quitWhenDone = true
            stopRecording()
            return .terminateLater
        }
    }

    private func latestRecording() -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "mov" && $0.lastPathComponent.hasPrefix("Recording ") }
            .max { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: Menu bar icon

    #if TESTING
    var iconFrame: NSRect { statusItem.button!.window!.frame }
    #endif

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let recording = phase == .recording
        let size: CGFloat = 9
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        redDot.frame = CGRect(x: button.bounds.midX - size / 2, y: button.bounds.midY - size / 2, width: size, height: size)
        redDot.cornerRadius = size / 2
        redDot.isHidden = !recording
        CATransaction.commit()
        button.toolTip = recording ? "Stop recording" : "Record screen"
        button.setAccessibilityLabel(recording ? "Stop recording" : "Record screen")
    }

    /// Click: record, click again: stop. Right-click: menu.
    @objc func iconClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true) {
            return showMenu()
        }
        switch phase {
        case .idle: startRecording()
        case .recording: stopRecording()
        case .starting, .finishing: break
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
            return item
        }
        let hasVideo = model.url != nil && phase == .idle
        _ = add("Show Last Recording", #selector(showLast), enabled: hasVideo)
        _ = add("Show in Finder", #selector(showInFinder), enabled: hasVideo)
        menu.addItem(.separator())
        add("Open at Login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        _ = add("Quit Scrubber", #selector(quit))
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func showLast() { showPopover() }

    @objc private func showInFinder() {
        if let url = model.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func showPopover() {
        guard let button = statusItem.button else { return }
        if let visible = (button.window?.screen ?? NSScreen.main)?.visibleFrame {
            // Leave room for the timeline, the controls and the screen edges.
            state.available = CGSize(width: min(visible.width - 80, 1100), height: visible.height - 190)
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    // MARK: Recording

    func startRecording() {
        guard phase == .idle else { return }
        guard CGPreflightScreenCaptureAccess() else {
            // macOS requires this once. Asking adds Scrubber to the list that then opens.
            CGRequestScreenCaptureAccess()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            return
        }
        state.message = nil
        model.pause()
        phase = .starting

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = (screen?.deviceDescription[key] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        popover.performClose(nil)

        Task { @MainActor [self] in
            // If the drop-down was open, keep it out of the first frames.
            try? await Task.sleep(for: .milliseconds(100))
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stamp = DateFormatter()
                stamp.locale = Locale(identifier: "en_US_POSIX")
                stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                let file = folder.appendingPathComponent("Recording \(stamp.string(from: Date())).mov")
                try await recorder.start(displayID: displayID, to: file)
                currentFile = file
                phase = .recording
            } catch {
                phase = .idle
                state.message = "Could not start recording: \(error.localizedDescription)"
                showPopover()
            }
        }
    }

    func stopRecording() {
        guard phase == .recording, let file = currentFile else { return }
        phase = .finishing
        Task { @MainActor in
            do {
                try await recorder.stop()
                try await model.load(file)
            } catch {
                state.message = "Could not save the recording: \(error.localizedDescription)"
            }
            currentFile = nil
            phase = .idle
            if quitWhenDone {
                NSApp.reply(toApplicationShouldTerminate: true)
            } else {
                showPopover()
            }
        }
    }

    // MARK: Keys and settings

    private func handleKey(_ event: NSEvent) -> Bool {
        guard popover.isShown, event.window === popover.contentViewController?.view.window,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        let amount = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: model.step(by: -amount)
        case 124: model.step(by: amount)
        case 115: model.go(to: 0)
        case 119: model.go(to: model.frames.count - 1)
        case 49: model.togglePlay()
        default: return false
        }
        return true
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            state.message = "Could not change Open at Login: \(error.localizedDescription)"
            showPopover()
        }
    }
}
