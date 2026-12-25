import AppKit
import AVFoundation
import SwiftUI

/// Filmstrip of the whole recording. Drag to scrub; swipe or scroll to go frame by frame.
final class TimelineNSView: NSView {
    var model: PlayerModel?
    private var scrollRemainder: CGFloat = 0

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 56) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var strip: NSRect { bounds.insetBy(dx: 2, dy: 4) }

    private func x(_ seconds: Double) -> CGFloat {
        guard let model, model.duration > 0 else { return strip.minX }
        return strip.minX + strip.width * CGFloat(min(max(seconds / model.duration, 0), 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let model, let context = NSGraphicsContext.current?.cgContext else { return }
        let outline = NSBezierPath(roundedRect: strip, xRadius: 6, yRadius: 6)

        context.saveGState()
        outline.addClip()
        NSColor.black.setFill()
        strip.fill()
        let slotWidth = strip.width / CGFloat(PlayerModel.thumbnailCount)
        for (slot, image) in model.thumbnails {
            let cell = NSRect(x: strip.minX + CGFloat(slot) * slotWidth, y: strip.minY, width: slotWidth, height: strip.height)
            let scale = max(cell.width / CGFloat(image.width), cell.height / CGFloat(image.height))
            let size = NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            context.saveGState()
            cell.clip()
            NSImage(cgImage: image, size: size).draw(
                in: NSRect(x: cell.midX - size.width / 2, y: cell.midY - size.height / 2, width: size.width, height: size.height),
                from: .zero, operation: .sourceOver, fraction: 0.85, respectFlipped: true, hints: nil)
            context.restoreGState()
        }
        // One tick per frame, when there is room to tell them apart.
        if strip.width / CGFloat(max(model.frames.count, 1)) >= 4 {
            NSColor.white.withAlphaComponent(0.7).setFill()
            for time in model.frames {
                NSRect(x: x(time.seconds), y: strip.maxY - 7, width: 1, height: 7).fill()
            }
        }
        context.restoreGState()

        NSColor.separatorColor.setStroke()
        outline.stroke()

        guard model.frames.indices.contains(model.index) else { return }
        let head = NSRect(x: x(model.frames[model.index].seconds) - 2, y: 0, width: 4, height: bounds.height)
        let path = NSBezierPath(roundedRect: head, xRadius: 2, yRadius: 2)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.6).cgColor)
        NSColor.systemRed.setFill()
        path.fill()
        context.restoreGState()
    }

    private func scrub(_ event: NSEvent) {
        guard let model, strip.width > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let fraction = min(max((point.x - strip.minX) / strip.width, 0), 1)
        model.go(to: model.frameIndex(at: Double(fraction) * model.duration))
    }

    override func mouseDown(with event: NSEvent) { scrub(event) }
    override func mouseDragged(with event: NSEvent) { scrub(event) }

    override func scrollWheel(with event: NSEvent) {
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
        let delta = -(horizontal ? event.scrollingDeltaX : event.scrollingDeltaY)
        if event.phase == .began { scrollRemainder = 0 }
        scrollRemainder += event.hasPreciseScrollingDeltas ? delta / 8 : delta
        let whole = scrollRemainder.rounded(.towardZero)
        guard whole != 0 else { return }
        scrollRemainder -= whole
        model?.step(by: Int(whole))
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { "Timeline" }
    override func accessibilityValue() -> Any? { model.map { "Frame \($0.index + 1) of \($0.frames.count)" } }
    override func accessibilityPerformIncrement() -> Bool { model?.step(by: 1); return true }
    override func accessibilityPerformDecrement() -> Bool { model?.step(by: -1); return true }
}

struct TimelineView: NSViewRepresentable {
    @ObservedObject var model: PlayerModel

    func makeNSView(context: Context) -> TimelineNSView {
        let view = TimelineNSView()
        view.model = model
        return view
    }

    func updateNSView(_ view: TimelineNSView, context: Context) { view.needsDisplay = true }
}

struct VideoView: NSViewRepresentable {
    let player: AVPlayer

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {}
}
