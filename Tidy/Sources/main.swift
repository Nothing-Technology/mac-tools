import AppKit

let home = FileManager.default.homeDirectoryForCurrentUser
var desktop = home.appendingPathComponent("Desktop")
var downloads = home.appendingPathComponent("Downloads")

#if TESTING
// Test builds only ever see the dummy folders passed on the command line.
let testRoot = URL(fileURLWithPath: CommandLine.arguments[1])
desktop = testRoot.appendingPathComponent("Desktop")
downloads = testRoot.appendingPathComponent("Downloads")
if CommandLine.arguments.contains("--checks") {
    runChecks(root: testRoot)
    exit(0)
}
#endif

let delegate = AppDelegate(desktop: desktop, downloads: downloads)
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
#if TESTING
if CommandLine.arguments.contains("--clicks") {
    runClickCheck(root: testRoot, delegate: delegate)
} else {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { delegate.openMenu() }
}
#endif
NSApplication.shared.run()
