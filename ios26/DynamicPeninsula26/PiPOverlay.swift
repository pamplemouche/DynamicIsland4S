import AVFoundation
import AVKit
import CoreMedia
import UIKit

/// The floating peninsula: a Picture-in-Picture window whose frames we
/// draw ourselves. iOS gives no API to pin a PiP window in place or
/// forbid resizing, so we stack every software strategy that exists:
///
/// - `requiresLinearPlayback` removes seek/skip controls and the
///   scrubber, leaving the smallest possible chrome.
/// - The source aspect ratio is exactly the expanded pill's ratio, so
///   any resize the user forces keeps the pill's proportions.
/// - `didTransitionToRenderSize` re-renders instantly at the new size,
///   anchored top-center, so the pill never stretches or letterboxes.
/// - Tapping the PiP expand button restores this app instead of
///   letting the window wander (restoreUserInterface delegate).
/// - Frames carry alpha, so at rest only the black cutout silhouette
///   is visible; expanded, the pill grows out of it.
final class PiPOverlay: NSObject {
    static let shared = PiPOverlay()

    private var displayLayer: AVSampleBufferDisplayLayer?
    private var controller: AVPictureInPictureController?
    private var renderTimer: Timer?
    private var geometry = NotchGeometry.current()
    private var event: PeninsulaEvent = .idle
    private var expanded = false
    private var progress: CGFloat = 0
    private var targetProgress: CGFloat = 0
    private(set) var isActive = false

    /// Render canvas: 2x the expanded pill, for retina sharpness.
    private var canvasSize: CGSize {
        CGSize(width: geometry.expandedSize.width * 2,
               height: geometry.expandedSize.height * 2)
    }

    func start(geometry: NotchGeometry) {
        self.geometry = geometry
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }

        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default,
                                                         options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)

        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.clear.cgColor
        layer.isOpaque = false
        layer.frame = CGRect(origin: .zero, size: canvasSize)
        displayLayer = layer

        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let pip = AVPictureInPictureController(contentSource: source)
        pip.delegate = self
        pip.requiresLinearPlayback = true
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        controller = pip

        // The layer must live in a visible hierarchy to start PiP;
        // park it invisibly at the top of the key window.
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            layer.position = CGPoint(x: window.bounds.width / 2, y: -canvasSize.height)
            window.layer.addSublayer(layer)
        }

        renderFrame()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.controller?.startPictureInPicture()
        }
        startRenderLoop()
    }

    func stop() {
        controller?.stopPictureInPicture()
        renderTimer?.invalidate()
        renderTimer = nil
        displayLayer?.removeFromSuperlayer()
        displayLayer = nil
        controller = nil
        isActive = false
    }

    func update(event: PeninsulaEvent, expanded: Bool) {
        self.event = event
        self.expanded = expanded
        targetProgress = expanded ? 1 : 0
        if isActive { startRenderLoop() }
    }

    private func startRenderLoop() {
        renderTimer?.invalidate()
        // 30 fps while animating, then drop to a 1 fps heartbeat so a
        // timer countdown stays honest without burning battery.
        renderTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0,
                                           repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let delta = self.targetProgress - self.progress
            if abs(delta) > 0.01 {
                self.progress += delta * 0.22
                self.renderFrame()
            } else if self.progress != self.targetProgress {
                self.progress = self.targetProgress
                self.renderFrame()
                timer.invalidate()
                self.renderTimer = Timer.scheduledTimer(
                    withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    self?.renderFrame()
                }
            }
        }
    }

    // MARK: - Frame rendering

    private func renderFrame() {
        guard let layer = displayLayer else { return }
        let size = canvasSize
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let cg = context.cgContext
            cg.clear(CGRect(origin: .zero, size: size))

            // Interpolate between the resting cutout and the expanded
            // pill, anchored top-center: the notch stretches.
            let rest = CGSize(width: geometry.restingSize.width * 2,
                              height: geometry.restingSize.height * 2)
            let full = size
            let width = rest.width + (full.width - rest.width) * progress
            let height = rest.height + (full.height - rest.height) * progress
            let rect = CGRect(x: (size.width - width) / 2, y: 0,
                              width: width, height: height)
            let radius = (geometry.cutoutCornerRadius +
                          (geometry.expandedCornerRadius -
                           geometry.cutoutCornerRadius) * progress) * 2

            let path = UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: geometry.kind == .notch
                    ? [.bottomLeft, .bottomRight]
                    : [.allCorners],
                cornerRadii: CGSize(width: radius, height: radius))
            UIColor.black.setFill()
            path.fill()

            guard progress > 0.55 else { return }
            let alpha = (progress - 0.55) / 0.45
            drawContent(in: rect, alpha: alpha)
        }
        enqueue(image: image, on: layer)
    }

    private func drawContent(in rect: CGRect, alpha: CGFloat) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        if let symbol = UIImage(systemName: event.symbolName,
                                withConfiguration: symbolConfig)?
            .withTintColor(UIColor(event.accent).withAlphaComponent(alpha),
                           renderingMode: .alwaysOriginal) {
            symbol.draw(at: CGPoint(x: rect.minX + 32,
                                    y: rect.midY - symbol.size.height / 2))
        }

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(alpha),
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 24),
            .foregroundColor: UIColor.white.withAlphaComponent(alpha * 0.65),
        ]
        let textX = rect.minX + 96
        let title = event.title as NSString
        let subtitle = event.subtitle as NSString
        let titleSize = title.size(withAttributes: titleAttributes)
        let totalHeight = titleSize.height +
            (subtitle.length > 0 ? subtitle.size(withAttributes: subtitleAttributes).height : 0)
        var y = rect.midY - totalHeight / 2
        title.draw(at: CGPoint(x: textX, y: y), withAttributes: titleAttributes)
        y += titleSize.height
        if subtitle.length > 0 {
            subtitle.draw(at: CGPoint(x: textX, y: y), withAttributes: subtitleAttributes)
        }
    }

    private func enqueue(image: UIImage, on layer: AVSampleBufferDisplayLayer) {
        guard let cgImage = image.cgImage else { return }
        let width = cgImage.width
        let height = cgImage.height
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height,
                                  kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary,
                                  &pixelBuffer) == kCVReturnSuccess,
              let buffer = pixelBuffer else { return }

        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                CGBitmapInfo.byteOrder32Little.rawValue) {
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        var formatDescription: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescriptionOut: &formatDescription)
        guard let format = formatDescription else { return }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer)
        if let sampleBuffer {
            if layer.status == .failed { layer.flush() }
            layer.enqueue(sampleBuffer)
        }
    }
}

extension PiPOverlay: AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        // The user resized the window: re-render immediately. The pill
        // is anchored top-center in a fixed-ratio canvas, so it keeps
        // its shape at any size instead of stretching.
        renderFrame()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        setPlaying playing: Bool) {
        // Linear playback: there is nothing to pause. Keep frames flowing.
        renderFrame()
    }
}

extension PiPOverlay: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        isActive = true
        renderFrame()
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        isActive = false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
        completionHandler: @escaping (Bool) -> Void) {
        // Tapping the PiP window brings the app back instead of
        // leaving a stray floating window behind.
        completionHandler(true)
    }
}
