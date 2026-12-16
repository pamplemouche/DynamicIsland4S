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
    private var frameCounter: Int64 = 0
    private var lastCanvasSize: CGSize = .zero
    private(set) var isActive = false

    /// Window sizes stay inside the video-like aspect range the
    /// system actually grants (measured on iPhone 13: a 4.5:1
    /// request is clamped to a full-width ~110pt block that never
    /// shrinks). Resting is a compact peninsula around the notch;
    /// expanded is the wide bar.
    // Measured on iPhone 13: only the large PiP tier docks
    // top-center under the notch; smaller tiers dock to corners
    // and preferredContentSize does not morph an active window.
    // So the window stays large and top-docked permanently, and
    // the resting state is drawn as a useful mini-peninsula
    // inside the bar instead of an empty black block.
    private var restingWindowSize: CGSize {
        expandedWindowSize
    }

    private var expandedWindowSize: CGSize {
        CGSize(width: geometry.screenWidth - 16, height: 92)
    }

    /// Canvas matches the requested window aspect at 3x, morphing
    /// with progress, so no letterbox bars are added by the system.
    private var canvasSize: CGSize {
        let w = restingWindowSize.width +
            (expandedWindowSize.width - restingWindowSize.width) * progress
        let h = restingWindowSize.height +
            (expandedWindowSize.height - restingWindowSize.height) * progress
        return CGSize(width: w * 3, height: h * 3)
    }

    var onWindowSize: ((CGSize) -> Void)?
    private var dotView: UIView?
    private var clockLabel: UILabel?
    private var titleLabel: UILabel?
    private var subtitleLabel: UILabel?
    private var iconView: UIImageView?
    private var iconCircle: UIView?
    private var frameObservation: NSKeyValueObservation?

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
        installCallContent(in: callVC.view)

        frameObservation = callVC.view.observe(\.frame, options: [.new]) { [weak self] view, _ in
            self?.onWindowSize?(view.frame.size)
        }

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
        frameObservation?.invalidate()
        frameObservation = nil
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
        refreshCallContent()
        targetProgress = expanded ? 1 : 0
        // Morph the window itself: small at rest, wide when expanded.
        callViewController?.preferredContentSize =
            expanded ? expandedWindowSize : restingWindowSize
        if isActive || controller != nil { startRenderLoop() }
    }

    // Content as real UIKit views inside the PiP view controller:
    // sample-buffer frames proved unreliable for the resting state
    // on device (black bar), views always composite.
    private func installCallContent(in host: UIView) {
        let dot = UIView()
        dot.layer.cornerRadius = 7
        dot.translatesAutoresizingMaskIntoConstraints = false
        let clock = UILabel()
        clock.font = .systemFont(ofSize: 30, weight: .semibold)
        clock.textColor = .white
        clock.translatesAutoresizingMaskIntoConstraints = false
        let title = UILabel()
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        title.textColor = .white
        title.translatesAutoresizingMaskIntoConstraints = false
        let subtitle = UILabel()
        subtitle.font = .systemFont(ofSize: 18)
        subtitle.textColor = UIColor.white.withAlphaComponent(0.65)
        subtitle.translatesAutoresizingMaskIntoConstraints = false
        let circle = UIView()
        circle.layer.cornerRadius = 22
        circle.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView()
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(circle)
        host.addSubview(icon)
        host.addSubview(dot)
        host.addSubview(clock)
        host.addSubview(title)
        host.addSubview(subtitle)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 14),
            dot.heightAnchor.constraint(equalToConstant: 14),
            dot.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: 10),
            dot.trailingAnchor.constraint(equalTo: clock.leadingAnchor, constant: -12),
            clock.centerXAnchor.constraint(equalTo: host.centerXAnchor, constant: 13),
            clock.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: 10),
            title.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 80),
            title.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -20),
            title.centerYAnchor.constraint(equalTo: host.centerYAnchor, constant: -2),
            circle.widthAnchor.constraint(equalToConstant: 44),
            circle.heightAnchor.constraint(equalToConstant: 44),
            circle.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 20),
            circle.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            icon.centerXAnchor.constraint(equalTo: circle.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: circle.centerYAnchor),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
        ])
        iconView = icon
        iconCircle = circle
        dotView = dot
        clockLabel = clock
        titleLabel = title
        subtitleLabel = subtitle
        refreshCallContent()
    }

    private func refreshCallContent() {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        clockLabel?.text = formatter.string(from: Date())
        dotView?.backgroundColor = UIColor(event.accent)
        titleLabel?.text = event.title
        subtitleLabel?.text = event.subtitle
        let resting = !expanded
        // 4S language: resting is a mini bubble centered under the
        // notch; on action it unfolds into the full pill.
        clockLabel?.isHidden = true
        dotView?.isHidden = true
        titleLabel?.isHidden = resting
        subtitleLabel?.isHidden = resting || event.subtitle.isEmpty
        iconView?.isHidden = false
        iconCircle?.isHidden = false
        if let circle = iconCircle, let host = circle.superview {
            circle.translatesAutoresizingMaskIntoConstraints = true
            let bubble: CGFloat = resting ? 40 : 44
            circle.frame = resting
                ? CGRect(x: host.bounds.midX - bubble / 2, y: 6,
                         width: bubble, height: bubble)
                : CGRect(x: 20, y: host.bounds.midY - bubble / 2,
                         width: bubble, height: bubble)
            circle.layer.cornerRadius = bubble / 2
            if let icon = iconView {
                icon.translatesAutoresizingMaskIntoConstraints = true
                icon.frame = CGRect(x: circle.frame.midX - 11,
                                    y: circle.frame.midY - 11,
                                    width: 22, height: 22)
            }
        }
        iconCircle?.backgroundColor = UIColor(event.accent).withAlphaComponent(0.18)
        iconView?.image = UIImage(systemName: event.symbolName)
        iconView?.tintColor = UIColor(event.accent)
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
                if true { // heartbeat: timer seconds, resting clock
                    self.renderTimer = Timer.scheduledTimer(
                        withTimeInterval: self.expanded ? 1.0 : 5.0, repeats: true) { [weak self] _ in
                        self?.refreshCallContent()
                        self?.renderFrame(force: true)
                    }
                }
            }
        }
    }

    private func renderFrame(force: Bool = false) {
        guard let layer = sourceView?.displayLayer else { return }
        let key = "\(event.title)|\(event.subtitle)|\(progress)|\(Int(Date().timeIntervalSince1970 / 60))"
        if !force, key == lastRenderedKey { return }
        lastRenderedKey = key

        let size = canvasSize
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.black.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            let rect = CGRect(origin: .zero, size: size)
            let radius = (24 + 14 * progress) * 3
            let path = UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: geometry.kind == .notch
                    ? [.bottomLeft, .bottomRight]
                    : [.allCorners],
                cornerRadii: CGSize(width: radius, height: radius))
            UIColor.black.setFill()
            path.fill()
            UIColor.white.withAlphaComponent(0.10).setStroke()
            path.lineWidth = 2
            path.stroke()

            if progress < 0.45 {
                drawResting(in: rect, alpha: 1 - progress / 0.45)
            }
            guard progress > 0.45 else { return }
            drawContent(in: rect, alpha: (progress - 0.45) / 0.55)
        }
        enqueue(image: image, on: layer)
    }

    private func drawResting(in rect: CGRect, alpha: CGFloat) {
        // Mini-peninsula: status dot + clock, centered under the
        // notch. The bar is permanent, so it must earn its place.
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let clock = formatter.string(from: Date()) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 44, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(alpha),
        ]
        let clockSize = clock.size(withAttributes: attributes)
        let dotRadius: CGFloat = 13
        let totalWidth = dotRadius * 2 + 24 + clockSize.width
        let startX = rect.midX - totalWidth / 2
        let centerY = rect.height * 0.58
        let dot = UIBezierPath(
            arcCenter: CGPoint(x: startX + dotRadius, y: centerY),
            radius: dotRadius, startAngle: 0, endAngle: .pi * 2,
            clockwise: true)
        UIColor(event.accent).withAlphaComponent(alpha).setFill()
        dot.fill()
        clock.draw(at: CGPoint(x: startX + dotRadius * 2 + 24,
                               y: centerY - clockSize.height / 2),
                   withAttributes: attributes)
    }

    private func drawContent(in rect: CGRect, alpha: CGFloat) {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 52, weight: .semibold)
        if let symbol = UIImage(systemName: event.symbolName,
                                withConfiguration: symbolConfig)?
            .withTintColor(UIColor(event.accent).withAlphaComponent(alpha),
                           renderingMode: .alwaysOriginal) {
            symbol.draw(at: CGPoint(x: rect.minX + 48,
                                    y: rect.midY - symbol.size.height / 2))
        }
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 46, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(alpha),
        ]
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 36),
            .foregroundColor: UIColor.white.withAlphaComponent(alpha * 0.65),
        ]
        let textX = rect.minX + 150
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

        frameCounter += 1
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(value: frameCounter, timescale: 30),
            decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: buffer,
            formatDescription: format, sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer)
        if let sampleBuffer {
            let renderer = layer.sampleBufferRenderer
            let sizeChanged = lastCanvasSize != CGSize(width: width, height: height)
            lastCanvasSize = CGSize(width: width, height: height)
            if renderer.status == .failed || sizeChanged { renderer.flush() }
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
