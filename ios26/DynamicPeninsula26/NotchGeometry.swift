import UIKit

/// The shape of the hardware cutout, measured — not guessed from a
/// marketing name. Sources, in order of trust:
/// 1. The window safe area (top inset = notch / Dynamic Island depth).
/// 2. The device model identifier, for the cutout width, which iOS
///    does not expose directly.
/// 3. Screen width ratios as a fallback for unknown models.
struct NotchGeometry {
    enum Kind {
        case dynamicIsland
        case notch
        case none
    }

    var kind: Kind
    /// Width of the hardware cutout in points.
    var cutoutWidth: CGFloat
    /// Depth of the hardware cutout in points.
    var cutoutHeight: CGFloat
    /// Bottom corner radius of the cutout, so the pill can continue
    /// its silhouette exactly.
    var cutoutCornerRadius: CGFloat
    var screenWidth: CGFloat
    /// Vertical offset of the cutout from the top edge (Dynamic Island
    /// floats ~11.33pt below it; a notch is flush).
    var cutoutTopY: CGFloat = 0

    /// The pill at rest: exactly the cutout, so it disappears behind
    /// the hardware. On a Dynamic Island device it matches the island;
    /// with no cutout it becomes a small floating bubble.
    var restingSize: CGSize {
        switch kind {
        case .dynamicIsland, .notch:
            return CGSize(width: cutoutWidth, height: cutoutHeight)
        case .none:
            return CGSize(width: 52, height: 26)
        }
    }

    /// The pill when something happens: it grows out of the cutout,
    /// wider and deeper, keeping the cutout's corner language.
    var expandedSize: CGSize {
        let width = min(screenWidth - 22, 380)
        let height = max(84, cutoutHeight + 48)
        return CGSize(width: width, height: height)
    }

    var expandedCornerRadius: CGFloat {
        36
    }

    static func current() -> NotchGeometry {
        let screen = UIScreen.main
        let width = screen.bounds.width
        let topInset = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?.safeAreaInsets.top ?? 0

        let model = deviceModelIdentifier()
        let known = knownCutouts[model]

        if let known {
            return NotchGeometry(kind: known.kind,
                                 cutoutWidth: known.width,
                                 cutoutHeight: known.height,
                                 cutoutCornerRadius: known.radius,
                                 screenWidth: width,
                                 cutoutTopY: known.kind == .dynamicIsland ? 11.33 : 0)
        }

        // Unknown model: infer from the safe area. A top inset around
        // 59pt is a Dynamic Island, 44-50pt a notch, 20pt or less none.
        if topInset >= 54 {
            return NotchGeometry(kind: .dynamicIsland,
                                 cutoutWidth: 126, cutoutHeight: 37.33,
                                 cutoutCornerRadius: 18.67, screenWidth: width,
                                 cutoutTopY: 11.33)
        } else if topInset >= 40 {
            // Notch width scales roughly with screen width.
            return NotchGeometry(kind: .notch,
                                 cutoutWidth: width * 0.44,
                                 cutoutHeight: 32,
                                 cutoutCornerRadius: 20, screenWidth: width)
        } else {
            return NotchGeometry(kind: .none,
                                 cutoutWidth: 0,
                                 cutoutHeight: max(topInset, 20),
                                 cutoutCornerRadius: 13, screenWidth: width)
        }
    }

    static func deviceModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let mirror = Mirror(reflecting: systemInfo.machine)
        return mirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
    }

    private struct KnownCutout {
        var kind: Kind
        var width: CGFloat
        var height: CGFloat
        var radius: CGFloat
    }

    /// Measured cutout geometry per model (points). Notch widths are
    /// the black hardware area; Dynamic Island sizes are Apple's
    /// resting pill.
    private static let knownCutouts: [String: KnownCutout] = [
        // iPhone X / XS / 11 Pro
        "iPhone10,3": .init(kind: .notch, width: 209, height: 30, radius: 24),
        "iPhone10,6": .init(kind: .notch, width: 209, height: 30, radius: 24),
        "iPhone11,2": .init(kind: .notch, width: 209, height: 30, radius: 24),
        "iPhone12,3": .init(kind: .notch, width: 209, height: 30, radius: 24),
        // iPhone XS Max / 11 Pro Max
        "iPhone11,4": .init(kind: .notch, width: 209, height: 30, radius: 24),
        "iPhone11,6": .init(kind: .notch, width: 209, height: 30, radius: 24),
        "iPhone12,5": .init(kind: .notch, width: 209, height: 30, radius: 24),
        // iPhone XR / 11
        "iPhone11,8": .init(kind: .notch, width: 230, height: 33, radius: 24),
        "iPhone12,1": .init(kind: .notch, width: 230, height: 33, radius: 24),
        // iPhone 12 / 12 Pro / 13 / 13 Pro / 14
        "iPhone13,2": .init(kind: .notch, width: 215, height: 32, radius: 24),
        "iPhone13,3": .init(kind: .notch, width: 215, height: 32, radius: 24),
        "iPhone14,5": .init(kind: .notch, width: 161, height: 32, radius: 20),
        "iPhone14,2": .init(kind: .notch, width: 161, height: 32, radius: 20),
        "iPhone14,7": .init(kind: .notch, width: 161, height: 32, radius: 20),
        // iPhone 12 mini / 13 mini
        "iPhone13,1": .init(kind: .notch, width: 215, height: 32, radius: 24),
        "iPhone14,4": .init(kind: .notch, width: 161, height: 32, radius: 20),
        // iPhone 12 Pro Max / 13 Pro Max / 14 Plus
        "iPhone13,4": .init(kind: .notch, width: 215, height: 32, radius: 24),
        "iPhone14,3": .init(kind: .notch, width: 161, height: 32, radius: 20),
        "iPhone14,8": .init(kind: .notch, width: 161, height: 32, radius: 20),
        // Dynamic Island models (14 Pro and later, incl. 16e-less line)
        "iPhone15,2": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone15,3": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone15,4": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone15,5": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone16,1": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone16,2": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone17,1": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone17,2": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone17,3": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone17,4": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone17,5": .init(kind: .notch, width: 161, height: 32, radius: 20),
        // iPhone 17 line / Air / 17e
        "iPhone18,1": .init(kind: .dynamicIsland, width: 128, height: 37.33, radius: 18.67),
        "iPhone18,2": .init(kind: .dynamicIsland, width: 130, height: 38, radius: 19),
        "iPhone18,3": .init(kind: .dynamicIsland, width: 128, height: 37.33, radius: 18.67),
        "iPhone18,4": .init(kind: .dynamicIsland, width: 126, height: 37.33, radius: 18.67),
        "iPhone18,5": .init(kind: .notch, width: 161, height: 32, radius: 20),
        // iPhone SE 2 / 3: no cutout, still iOS 26 capable
        "iPhone12,8": .init(kind: .none, width: 0, height: 20, radius: 13),
        "iPhone14,6": .init(kind: .none, width: 0, height: 20, radius: 13),
    ]
}
