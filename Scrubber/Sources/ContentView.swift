import SwiftUI

/// What the menu bar controller shares with the drop-down.
final class AppState: ObservableObject {
    @Published var message: String?
    @Published var available = CGSize(width: 960, height: 620)
}

struct ContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: PlayerModel
    @State private var copied = false

    private var hasVideo: Bool { !model.frames.isEmpty }

    private var videoSize: CGSize {
        let size = model.videoSize
        let scale = min(state.available.width / size.width, state.available.height / size.height)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    var body: some View {
        VStack(spacing: 10) {
            if let message = state.message {
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if hasVideo {
                VideoView(player: model.player)
                    .frame(width: videoSize.width, height: videoSize.height)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                TimelineView(model: model).frame(height: 56)
                controls
            }
        }
        .padding(12)
        .frame(width: hasVideo ? max(videoSize.width, 460) + 24 : 340)
    }

    private var controls: some View {
        ZStack {
            HStack(spacing: 14) {
                icon("backward.frame.fill", "Previous frame (←)") { model.step(by: -1) }
                icon(model.isPlaying ? "pause.fill" : "play.fill", "Play or pause (space)") { model.togglePlay() }
                    .frame(width: 22)
                icon("forward.frame.fill", "Next frame (→)") { model.step(by: 1) }
            }
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Frame \(model.index + 1) of \(model.frames.count)")
                    Text(Self.time(model.frames[min(model.index, model.frames.count - 1)].seconds))
                        .foregroundStyle(.secondary)
                }
                .font(.callout.monospacedDigit())
                Spacer()
                Button(copied ? "Copied" : "Copy Frame") {
                    Task {
                        copied = await model.copyFrame()
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
            }
        }
    }

    private func icon(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.title3) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }

    static func time(_ seconds: Double) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%d:%02d.%03d", ms / 60000, ms / 1000 % 60, ms % 1000)
    }
}
