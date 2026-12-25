import AppKit

#if TESTING
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
#else
// Not the Desktop or Downloads, so Tidy never sweeps recordings away.
let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Scrubber")
#endif

let delegate = AppDelegate(folder: folder)
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
#if TESTING
startTest(CommandLine.arguments[2], folder: folder, delegate: delegate)
#endif
NSApplication.shared.run()
