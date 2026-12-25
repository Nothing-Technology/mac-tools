import AVFoundation
import ScreenCaptureKit

enum RecorderError: LocalizedError {
    case noDisplay, nothingCaptured

    var errorDescription: String? {
        switch self {
        case .noDisplay: "Scrubber could not find that screen."
        case .nothingCaptured: "Nothing was captured. Try recording for a little longer."
        }
    }
}

/// Records one display to a movie file. macOS only sends a frame when something on
/// screen changes, so every frame in the file is a real change, at up to 60 per second.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    /// Called on the main queue if macOS ends the capture (e.g. "Stop Sharing" in the menu bar).
    var onInterrupted: (() -> Void)?

    private let queue = DispatchQueue(label: "scrubber.recorder")
    private var stream: SCStream?
    // Everything below is only touched on `queue` once capture has started.
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var lastTime: CMTime?

    func start(displayID: CGDirectDisplayID, to url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first
        else { throw RecorderError.noDisplay }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * scale) & ~1
        config.height = Int(filter.contentRect.height * scale) & ~1
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        config.colorSpaceName = CGColorSpace.sRGB
        config.queueDepth = 8
        config.showsCursor = true

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: config.width,
            AVVideoHeightKey: config.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            // Frequent keyframes and no reordering keep jumping to any frame quick.
            AVVideoCompressionPropertiesKey: [
                AVVideoMaxKeyFrameIntervalKey: 15,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoExpectedSourceFrameRateKey: 60,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? RecorderError.nothingCaptured }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        queue.sync {
            self.writer = writer
            self.input = input
            self.lastTime = nil
        }
        do {
            try await stream.startCapture()
        } catch {
            writer.cancelWriting()
            throw error
        }
        self.stream = stream
    }

    func stop() async throws {
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        try? await stream?.stopCapture()
        stream = nil
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let writer = self.writer, let input = self.input else {
                    return done.resume(throwing: RecorderError.nothingCaptured)
                }
                self.writer = nil
                self.input = nil
                guard writer.status == .writing, let last = self.lastTime else {
                    let error = writer.error ?? RecorderError.nothingCaptured
                    writer.cancelWriting()
                    return done.resume(throwing: error)
                }
                input.markAsFinished()
                // Hold the last frame until the moment recording stopped.
                writer.endSession(atSourceTime: max(end, last + CMTime(value: 1, timescale: 60)))
                writer.finishWriting {
                    if writer.status == .completed {
                        done.resume()
                    } else {
                        done.resume(throwing: writer.error ?? RecorderError.nothingCaptured)
                    }
                }
            }
        }
    }

    // MARK: Capture callbacks

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, let writer, let input, writer.status == .writing,
              let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete
        else { return }
        let time = buffer.presentationTimeStamp
        if let lastTime {
            guard time > lastTime else { return }
        } else {
            writer.startSession(atSourceTime: time)
        }
        if input.isReadyForMoreMediaData, input.append(buffer) { lastTime = time }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onInterrupted?() }
    }
}
