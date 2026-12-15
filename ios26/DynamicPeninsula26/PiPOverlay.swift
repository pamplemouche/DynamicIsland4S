import AVFoundation
import AVKit
import CoreMedia
import UIKit

/// A view whose backing layer is the sample-buffer display layer we
/// draw the peninsula into.
final class PiPSourceView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer {
        layer as! AVSampleBufferDisplayLayer
    }
}

/// The floating peninsula: a Picture-in-Picture window whose frames we
/// draw ourselves. Research-verified facts that shape this code:
///
/// - No public API can pin a PiP window or forbid moving/resizing it.
///   The system docks it to an edge/corner; the user can drag, pinch
///   between discrete sizes, and park it off-screen.
/// - Alpha does NOT composite through the PiP window: transparent
///   pixels become black. The canvas is therefore opaque black, as
///   wide as the screen, with the pill drawn centered — docked at the
///   top, the pill lands exactly on the notch.
/// - The video-call content source gives a FaceTime-style window with
///   no play/pause or scrubber, and `preferredContentSize` drives its
///   aspect: small at rest, wide when expanded (window morphing).
/// - `controlsStyle` (private, via KVC, guarded) hides remaining
///   chrome. Acceptable here: sideloaded IPA, no App Store review.
/// - A silent audio loop keeps the app executing in background so
///   events keep flowing into the overlay.
final class PiPOverlay: NSObject {
    static let shared = PiPOverlay()

    private var sourceView: PiPSourceView?
    private var callViewController: AVPictureInPictureVideoCallViewController?
    private var controller: AVPictureInPictureController?
    private var possibleObservation: NSKeyValueObservation?
    private var renderTimer: Timer?
    private var silentPlayer: AVAudioPlayer?
    private var geometry = NotchGeometry.current()
    private var event: PeninsulaEvent = .idle
    private var expanded = false
    private var progress: CGFloat = 0
    private var targetProgress: CGFloat = 0
    private var lastRenderedKey = ""
    private(set) var isActive = false

    /// Render canvas: full screen width, expanded-pill height, 2x.
    private var canvasSize: CGSize {
        CGSize(width: geometry.screenWidth * 2,
               height: geometry.expandedSize.height * 2)
    }

    private var restingWindowSize: CGSize {
        CGSize(width: geometry.restingSize.width + 72,
               height: geometry.restingSize.height + 14)
    }

    private var expandedWindowSize: CGSize {
        CGSize(width: geometry.screenWidth - 16,
               height: geometry.expandedSize.height)
    }

    func start(geometry: NotchGeometry) {
        self.geometry = geometry
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        stop()

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback,
                                 options: [.mixWithOthers])
        try? session.setActive(true)
        startSilentLoop()

        let source = PiPSourceView(frame: CGRect(
            x: (geometry.screenWidth - geometry.restingSize.width) / 2,
            y: geometry.cutoutTopY,
            width: geometry.restingSize.width,
            height: geometry.restingSize.height))
        source.backgroundColor = .black
        source.alpha = 0.02
        source.isUserInteractionEnabled = false
        source.displayLayer.videoGravity = .resizeAspect
        sourceView = source

        let callVC = AVPictureInPictureVideoCallViewController()
        callVC.view.backgroundColor = .black
        callVC.preferredContentSize = restingWindowSize
        callViewController = callVC

        let contentSource = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: source,
            contentViewController: callVC)
        let pip = AVPictureInPictureController(contentSource: contentSource)
        pip.delegate = self
        pip.requiresLinearPlayback = true
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        // Private chrome control, guarded: 2 hides every control.
        if pip.responds(to: Selector(("setControlsStyle:"))) {
            pip.setValue(2, forKey: "controlsStyle")
        }
        controller = pip

        // The source view must be in the visible hierarchy, at the
        // notch, so the PiP animation starts from the hardware.
        if let window = Self.keyWindow() {
            window.addSubview(source)
        }

        renderFrame(force: true)
        possibleObservation = pip.observe(\.isPictureInPicturePossible,
                                          options: [.initial, .new]) { [weak self] pip, _ in
            if pip.isPictureInPicturePossible, !pip.isPictureInPictureActive {
                pip.startPictureInPicture()
                self?.possibleObservation?.invalidate()
                self?.possibleObservation = nil
            }
        }
        startRenderLoop()
    }

    func stop() {
        possibleObservation?.invalidate()
        possibleObservation = nil
        controller?.stopPictureInPicture()
        renderTimer?.invalidate()
        renderTimer = nil
        silentPlayer?.stop()
        silentPlayer = nil
        sourceView?.removeFromSuperview()
        sourceView = nil
        callViewController = nil
        controller = nil
        isActive = false
        lastRenderedKey = ""
    }

    func update(event: PeninsulaEvent, expanded: Bool) {
        self.event = event
        self.expanded = expanded
        targetProgress = expanded ? 1 : 0
        // Morph the window itself: small at rest, wide when expanded.
        callViewController?.preferredContentSize =
            expanded ? expandedWindowSize : restingWindowSize
        if isActive || controller != nil { startRenderLoop() }
    }

    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    // MARK: - Keep-alive

    private func startSilentLoop() {
        // One second of digital silence, looped at volume 0. This is
        // what keeps event detection alive in the background.
        let sampleRate = 8000
        var data = Data()
        func appendLE32(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        func appendLE16(_ value: UInt16) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
        }
        let samples = sampleRate
        data.append("RIFF".data(using: .ascii)!)
        appendLE32(UInt32(36 + samples * 2))
        data.append("WAVEfmt ".data(using: .ascii)!)
        appendLE32(16)
        appendLE16(1)                 // PCM
        appendLE16(1)                 // mono
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(sampleRate * 2))
        appendLE16(2)
        appendLE16(16)
        data.append("data".data(using: .ascii)!)
        appendLE32(UInt32(samples * 2))
        data.append(Data(count: samples * 2))

        silentPlayer = try? AVAudioPlayer(data: data)
        silentPlayer?.numberOfLoops = -1
        silentPlayer?.volume = 0
        silentPlayer?.play()
    }

    // MARK: - Rendering

    private func startRenderLoop() {
        renderTimer?.invalidate()
        renderTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0,
                                           repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let delta = self.targetProgress - self.progress
            if abs(delta) > 0.01 {
                self.progress += delta * 0.22
                self.renderFrame()
            } else {
                if self.progress != self.targetProgress {
                    self.progress = self.targetProgress
                    self.renderFrame()
                }
                timer.invalidate()
                // Heartbeat only while a timer event is on screen;
                // otherwise zero frames when nothing changes.
                if case .timer = self.event, self.expanded {
                    self.renderTimer = Timer.scheduledTimer(
                        withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                        self?.renderFrame()
                    }
                }
            }
        }
    }

    private func renderFrame(force: Bool = false) {
        guard let layer = sourceView?.displayLayer else { return }
        let key = "\(event.title)|\(event.subtitle)|\(progress)"
        if !force, key == lastRenderedKey { return }
        lastRenderedKey = key

        let size = canvasSize
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            let rest = CGSize(width: geometry.restingSize.width * 2,
                              height: geometry.restingSize.height * 2)
            let full = CGSize(width: geometry.expandedSize.width * 2,
                              height: geometry.expandedSize.height * 2)
            let width = rest.width + (full.width - rest.width) * progress
            let height = rest.height + (full.height - rest.height) * progress
            let topY = geometry.cutoutTopY * 2 * (1 - progress)
            let rect = CGRect(x: (size.width - width) / 2, y: topY,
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
            // Hairline so the pill reads against the black canvas.
            UIColor.white.withAlphaComponent(0.14 * progress).setStroke()
            path.lineWidth = 2
            path.stroke()

            guard progress > 0.55 else { return }
            drawContent(in: rect, alpha: (progress - 0.55) / 0.45)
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
            let renderer = layer.sampleBufferRenderer
            if renderer.status == .failed { renderer.flush() }
            renderer.enqueue(sampleBuffer)
        }
    }
}

extension PiPOverlay: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        isActive = true
        renderFrame(force: true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController) {
        isActive = false
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
        completionHandler: @escaping (Bool) -> Void) {
        // The system brings the app forward; confirm once visible.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            completionHandler(true)
        }
    }
}
