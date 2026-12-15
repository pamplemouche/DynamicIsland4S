import SwiftUI
import UIKit

/// Animated audio waveform in the Dynamic Island style: a handful of
/// vertical bars dancing while music plays, frozen at a low resting
/// height when paused. Pure SwiftUI `Canvas`, no dependencies, and the
/// levels are a deterministic sum of sines (a jailed app cannot tap the
/// system audio output, so this is a visual rhythm, not a meter).
///
/// Reduce Motion is respected: with it enabled the bars never animate,
/// playing or not, matching Apple's own island behaviour.
struct WaveformView: View {
    var isPlaying: Bool
    var accent: Color = .pink
    var barCount: Int = 5
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2.5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shouldAnimate: Bool {
        isPlaying && !reduceMotion
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !shouldAnimate)) { timeline in
            Canvas { context, size in
                // When paused (or Reduce Motion), draw one fixed frame:
                // bars at their resting heights, no motion at all.
                let time = shouldAnimate
                    ? timeline.date.timeIntervalSinceReferenceDate
                    : 0
                drawBars(in: &context, size: size, time: time)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawBars(in context: inout GraphicsContext,
                          size: CGSize, time: TimeInterval) {
        let count = max(1, barCount)
        let totalWidth = CGFloat(count) * barWidth +
            CGFloat(count - 1) * spacing
        var x = (size.width - totalWidth) / 2

        for index in 0..<count {
            let level = level(forBar: index, count: count, time: time)
            // Resting floor of 18% so paused bars stay visible as dots
            // of colour instead of vanishing.
            let height = max(barWidth, size.height * (0.18 + 0.82 * level))
            let rect = CGRect(x: x,
                              y: (size.height - height) / 2,
                              width: barWidth,
                              height: height)
            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
            context.fill(bar, with: .color(accent))
            x += barWidth + spacing
        }
    }

    /// Pseudo-level in 0...1 for one bar. Two detuned sines per bar give
    /// an organic, non-repetitive dance; the centre bars run taller,
    /// like Apple's island waveform.
    private func level(forBar index: Int, count: Int,
                       time: TimeInterval) -> CGFloat {
        guard shouldAnimate else {
            // Frozen resting shape, slightly varied per bar.
            let resting: [CGFloat] = [0.25, 0.45, 0.6, 0.45, 0.25]
            return resting[index % resting.count]
        }
        let phase = Double(index) * 1.37
        let wave = sin(time * 6.1 + phase) * 0.55 +
                   sin(time * 9.7 + phase * 2.3) * 0.45
        let normalized = (wave + 1) / 2  // 0...1

        let centre = Double(count - 1) / 2
        let distance = centre == 0 ? 0 : abs(Double(index) - centre) / centre
        let envelope = 1.0 - distance * 0.45
        return CGFloat(normalized * envelope)
    }
}

/// Tiny haptics helper. Generators are created once and kept prepared,
/// so feedback fires with no warm-up latency. Call `prepare()` when the
/// peninsula is about to appear (e.g. in `present(...)`) and the
/// matching feedback when it lands.
enum Haptics {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let notification = UINotificationFeedbackGenerator()

    /// Warm both generators up ahead of time.
    @MainActor
    static func prepare() {
        impact.prepare()
        notification.prepare()
    }

    /// Light tap: pill tapped, swipe recognised, play/pause toggled.
    @MainActor
    static func tap() {
        impact.impactOccurred()
        impact.prepare()
    }

    /// Success buzz: PiP overlay started, Live Activity started,
    /// timer finished.
    @MainActor
    static func success() {
        notification.notificationOccurred(.success)
        notification.prepare()
    }
}
