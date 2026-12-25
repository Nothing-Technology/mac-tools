import AppKit
import AVFoundation

/// Holds one recording and moves through it by real frame, not by estimated time.
final class PlayerModel: ObservableObject {
    static let thumbnailCount = 14

    @Published private(set) var url: URL?
    @Published private(set) var frames: [CMTime] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var thumbnails: [Int: CGImage] = [:]
    @Published private(set) var videoSize = CGSize(width: 16, height: 10)
    private(set) var duration = 0.0

    let player = AVPlayer()
    private var isSeeking = false
    private var pendingIndex: Int?

    init() {
        player.actionAtItemEnd = .pause
        player.isMuted = true
        player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            guard let self, self.isPlaying, !self.isSeeking else { return }
            self.index = self.frameIndex(at: time.seconds)
        }
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, note.object as? AVPlayerItem === self.player.currentItem else { return }
            self.isPlaying = false
            self.go(to: self.frames.count - 1)
        }
    }

    // MARK: Loading

    @MainActor
    func load(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw RecorderError.nothingCaptured
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        let frames = try await Self.frameTimes(asset: asset, track: track)
        guard !frames.isEmpty else { throw RecorderError.nothingCaptured }

        player.pause()
        isPlaying = false
        isSeeking = false
        pendingIndex = nil
        self.url = url
        self.videoSize = size
        self.duration = duration
        self.frames = frames
        thumbnails = [:]
        index = 0
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        go(to: 0)
        Task { await loadThumbnails(asset: asset, url: url) }
    }

    /// Reads the exact timestamp of every frame, without decoding any pictures.
    private static func frameTimes(asset: AVAsset, track: AVAssetTrack) async throws -> [CMTime] {
        try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? RecorderError.nothingCaptured }
            var times: [CMTime] = []
            while let sample = output.copyNextSampleBuffer() {
                guard sample.numSamples > 0 else { continue }
                times += try sample.sampleTimingInfos().map(\.presentationTimeStamp)
            }
            if reader.status == .failed { throw reader.error ?? RecorderError.nothingCaptured }
            return times.filter(\.isNumeric).sorted()
        }.value
    }

    @MainActor
    private func loadThumbnails(asset: AVAsset, url: URL) async {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 320, height: 160)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let count = Self.thumbnailCount
        for slot in 0..<count {
            let time = CMTime(seconds: duration * (Double(slot) + 0.5) / Double(count), preferredTimescale: 600)
            let image = try? await generator.image(at: time).image
            guard self.url == url else { return }
            if let image { thumbnails[slot] = image }
        }
    }

    // MARK: Moving around

    /// The frame on screen at a given time: the last one that starts at or before it.
    func frameIndex(at seconds: Double) -> Int {
        var low = 0, high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].seconds <= seconds { low = mid + 1 } else { high = mid }
        }
        return max(0, low - 1)
    }

    func go(to target: Int) {
        guard !frames.isEmpty else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        }
        index = min(max(target, 0), frames.count - 1)
        pendingIndex = index
        seekToPending()
    }

    func step(by count: Int) { go(to: index + count) }

    /// One seek at a time, always heading for the newest target, so dragging stays smooth.
    private func seekToPending() {
        guard !isSeeking, let target = pendingIndex, let item = player.currentItem else { return }
        pendingIndex = nil
        isSeeking = true
        player.seek(to: frames[target], toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.player.currentItem === item else { return }
                self.isSeeking = false
                self.seekToPending()
            }
        }
    }

    func togglePlay() {
        guard !frames.isEmpty else { return }
        if isPlaying {
            go(to: index)
        } else {
            if index == frames.count - 1 { go(to: 0) }
            isPlaying = true
            player.play()
        }
    }

    func pause() { if isPlaying { go(to: index) } }

    // MARK: Copying

    @MainActor
    func copyFrame(to pasteboard: NSPasteboard = .general) async -> Bool {
        guard let asset = player.currentItem?.asset, frames.indices.contains(index) else { return false }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        guard let image = try? await generator.image(at: frames[index]).image else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([NSImage(cgImage: image, size: .zero)])
    }
}
