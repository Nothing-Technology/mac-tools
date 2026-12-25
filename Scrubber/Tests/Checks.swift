import AppKit
import AVFoundation

private var failures = 0
private func check(_ name: String, _ ok: Bool, _ detail: String) {
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(name)  [\(detail)]")
}

func startTest(_ mode: String, folder: URL, delegate: AppDelegate) {
    setvbuf(stdout, nil, _IOLBF, 0)
    // Never hang: a stuck test fails by itself.
    DispatchQueue.global().asyncAfter(deadline: .now() + 45) { print("FAIL  timed out"); exit(2) }
    Task { @MainActor in
        try await Task.sleep(for: .milliseconds(500))
        do {
            switch mode {
            case "frames": try await testFrames(folder, delegate.model)
            case "record": try await testRecording(delegate)
            case "show":
                let file = folder.appendingPathComponent("show.mov")
                try await makeMovie(file, frames: 90, size: CGSize(width: 1512, height: 982), numbered: true)
                try await delegate.model.load(file)
                delegate.showPopover()
                try await Task.sleep(for: .milliseconds(800))
                delegate.model.go(to: 41)
                let window = delegate.popover.contentViewController!.view.window!
                func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws -> Int {
                    NSApp.postEvent(NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                        context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)!, atStart: false)
                    try await Task.sleep(for: .milliseconds(150))
                    return delegate.model.index
                }
                var got = [try await press(124), try await press(123), try await press(124, .shift), try await press(123, .shift)]
                got += [try await press(119), try await press(115)]
                check("drop-down stayed open", delegate.popover.isShown, "active: \(NSApp.isActive)")
                check("arrow, shift+arrow, Home and End keys", got == [42, 41, 51, 41, 89, 0], "\(got)")
                delegate.model.go(to: 41)
                let board = NSPasteboard(name: .init("scrubber.test"))
                let copied = await delegate.model.copyFrame(to: board)
                let image = NSImage(pasteboard: board)
                check("Copy Frame gives a full-size picture", copied && image?.size.width == 1512, "\(image?.size ?? .zero)")
                board.releaseGlobally()
                try await Task.sleep(for: .seconds(8))
            case "icon":
                func report(_ name: String) async throws {
                    let frame = delegate.iconFrame
                    let top = NSScreen.screens[0].frame.height
                    print("\(name) \(Int(frame.minX)),\(Int(top - frame.maxY)),\(Int(frame.width)),\(Int(frame.height))")
                    try await Task.sleep(for: .seconds(1.5))
                }
                try await report("idle")
                delegate.iconClicked()
                while delegate.phase != .recording { try await Task.sleep(for: .milliseconds(50)) }
                try await report("recording")
            case "quit":
                delegate.startRecording()
                try await Task.sleep(for: .seconds(3))
                check("recording before quit", delegate.phase == .recording, "\(delegate.phase)")
                // From the run loop, as a real click or a logout does.
                RunLoop.main.add(Timer(timeInterval: 0.1, repeats: false) { _ in NSApp.terminate(nil) }, forMode: .common)
                try await Task.sleep(for: .seconds(20))
                check("quits by itself", false, "still running")
            case "reopen":
                try await Task.sleep(for: .seconds(1.5))
                check("quitting mid-recording kept it, and it reloads", delegate.model.duration > 1.5 && !delegate.model.frames.isEmpty,
                      String(format: "%.2f s, %d frames", delegate.model.duration, delegate.model.frames.count))
            default: print("unknown mode")
            }
        } catch { check("no unexpected error", false, "\(error)") }
        exit(failures == 0 ? 0 : 1)
    }
}

/// Uneven gaps between frames, like a real screen recording.
private func testTime(_ i: Int) -> CMTime { CMTime(value: CMTimeValue(i * 20 + (i % 3) * 5), timescale: 600) }

/// Each frame carries its own number as 8 black or white bars, so it can be read back.
@MainActor
private func makeMovie(_ url: URL, frames: Int, size: CGSize, numbered: Bool = false) async throws {
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
        AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 15, AVVideoAllowFrameReorderingKey: false],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    for i in 0..<frames {
        while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        if numbered {
            context.setFillColor(NSColor(hue: CGFloat(i) / CGFloat(frames), saturation: 0.6, brightness: 0.8, alpha: 1).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("\(i + 1)" as NSString).draw(at: NSPoint(x: size.width * 0.35, y: size.height * 0.3), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 360), .foregroundColor: NSColor.white])
            NSGraphicsContext.restoreGraphicsState()
        } else {
            for bit in 0..<8 {
                context.setFillColor(gray: (i >> bit) & 1 == 1 ? 1 : 0, alpha: 1)
                context.fill(CGRect(x: size.width / 8 * CGFloat(bit), y: 0, width: size.width / 8, height: size.height))
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: testTime(i))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: testTime(frames))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error! }
}

private func readNumber(_ buffer: CVPixelBuffer) -> Int {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(buffer) * (CVPixelBufferGetHeight(buffer) / 2)
    let bar = CVPixelBufferGetWidth(buffer) / 8
    return (0..<8).reduce(0) { $0 | (base[row + (bar * $1 + bar / 2) * 4] > 127 ? 1 << $1 : 0) }
}

/// Goes to frames in the real player and reads back which picture it actually shows.
@MainActor
private func testFrames(_ folder: URL, _ model: PlayerModel) async throws {
    let file = folder.appendingPathComponent("frames.mov")
    try await makeMovie(file, frames: 200, size: CGSize(width: 640, height: 400))
    try await model.load(file)
    check("counts every frame", model.frames.count == 200, "\(model.frames.count)")

    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    model.player.currentItem!.add(output)
    func shown(expecting want: Int) async throws -> Int {
        var got = -1
        for _ in 0..<100 {
            if let buffer = output.copyPixelBuffer(forItemTime: model.player.currentTime(), itemTimeForDisplay: nil) {
                got = readNumber(buffer)
                if got == want { return got }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return got
    }

    model.go(to: 0)
    var wrong: [String] = []
    for i in 1..<200 {
        model.step(by: 1)
        let got = try await shown(expecting: i)
        if got != i { wrong.append("\(i)→\(got)") }
    }
    check("→ shows each next frame, none skipped", wrong.isEmpty, wrong.isEmpty ? "199 steps" : wrong.joined(separator: " "))
    wrong = []
    for i in stride(from: 198, through: 150, by: -1) {
        model.step(by: -1)
        let got = try await shown(expecting: i)
        if got != i { wrong.append("\(i)→\(got)") }
    }
    check("← shows each previous frame", wrong.isEmpty, wrong.isEmpty ? "49 steps" : wrong.joined(separator: " "))

    for i in stride(from: 0, to: 200, by: 7) { model.go(to: i) }
    let landed = try await shown(expecting: 196)
    check("fast drag lands on the last target", landed == 196 && model.index == 196, "\(landed)")
    model.go(to: 999); let high = model.index
    model.go(to: -5); let low = model.index
    check("stops at both ends", high == 199 && low == 0, "\(low), \(high)")
    let lookup = (0..<200).allSatisfy { model.frameIndex(at: model.frames[$0].seconds + 0.001) == $0 }
    check("timeline position maps to the right frame", lookup, "200 positions")

    model.go(to: 180)
    _ = try await shown(expecting: 180)
    model.togglePlay()
    try await Task.sleep(for: .seconds(2))
    check("playback runs to the end and stops", !model.isPlaying && model.index == 199, "frame \(model.index)")
}

/// Full path with a real capture: record, click the icon to stop, drop-down appears.
@MainActor
private func testRecording(_ delegate: AppDelegate) async throws {
    guard CGPreflightScreenCaptureAccess() else { return check("screen recording permission", false, "not granted here") }
    // Something that changes constantly, so there are frames to capture.
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 200, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.level = .floating
    window.orderFrontRegardless()
    var tick = 0
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
        tick += 1
        window.backgroundColor = NSColor(hue: CGFloat(tick % 60) / 60, saturation: 1, brightness: 1, alpha: 1)
    }
    RunLoop.main.add(timer, forMode: .common)

    delegate.iconClicked()
    for _ in 0..<100 where delegate.phase != .recording { try await Task.sleep(for: .milliseconds(50)) }
    check("recording starts", delegate.phase == .recording, "\(delegate.phase) \(delegate.state.message ?? "")")
    try await Task.sleep(for: .seconds(4))
    let clicked = Date()
    delegate.iconClicked()
    while !delegate.popover.isShown, Date().timeIntervalSince(clicked) < 10 { try await Task.sleep(for: .milliseconds(10)) }
    let wait = Date().timeIntervalSince(clicked)
    timer.invalidate()
    window.close()

    let model = delegate.model
    check("drop-down opens after stopping", delegate.popover.isShown && wait < 2, String(format: "%.2f s", wait))
    check("length is right", abs(model.duration - 4) < 0.7, String(format: "%.2f s", model.duration))
    check("captures a smooth frame rate", Double(model.frames.count) / max(model.duration, 0.1) > 40, "\(model.frames.count) frames")
    let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
    let wanted = screen.convertRectToBacking(screen.frame).size
    check("full resolution", abs(model.videoSize.width - wanted.width) <= 2, "\(model.videoSize) vs \(wanted)")
    try await Task.sleep(for: .seconds(1))
    check("timeline pictures load", model.thumbnails.count == PlayerModel.thumbnailCount, "\(model.thumbnails.count)")
}
