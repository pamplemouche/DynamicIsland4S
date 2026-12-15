import SwiftUI

/// The pill itself. At rest it is exactly the cutout's size and sits
/// flush with the top edge, so it reads as part of the hardware.
/// Expanded, it grows downward and outward from the cutout, like the
/// notch itself stretching — the Peninsula effect, drawn cleanly.
struct PeninsulaView: View {
    let geometry: NotchGeometry
    let event: PeninsulaEvent
    let isExpanded: Bool
    var onTap: () -> Void

    private var size: CGSize {
        isExpanded ? geometry.expandedSize : geometry.restingSize
    }

    private var cornerRadius: CGFloat {
        isExpanded ? geometry.expandedCornerRadius : geometry.cutoutCornerRadius
    }

    var body: some View {
        ZStack {
            // The silhouette: top corners square against the screen
            // edge for a notch, fully rounded for a Dynamic Island.
            UnevenRoundedRectangle(
                topLeadingRadius: geometry.kind == .notch ? 0 : cornerRadius,
                bottomLeadingRadius: cornerRadius,
                bottomTrailingRadius: cornerRadius,
                topTrailingRadius: geometry.kind == .notch ? 0 : cornerRadius,
                style: .continuous
            )
            .fill(Color.black)
            .shadow(color: .black.opacity(isExpanded ? 0.35 : 0), radius: 12, y: 4)

            if isExpanded {
                HStack(spacing: 12) {
                    if case .music(_, _, let playing) = event {
                        WaveformView(isPlaying: playing, accent: event.accent)
                            .frame(width: 40, height: 40)
                            .background(event.accent.opacity(0.18), in: Circle())
                    } else {
                        ZStack {
                            Circle()
                                .fill(event.accent.opacity(0.18))
                                .frame(width: 40, height: 40)
                            Image(systemName: event.symbolName)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(event.accent)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if !event.subtitle.isEmpty {
                            Text(event.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if case .charging(let percent) = event {
                        BatteryRing(percent: percent)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, geometry.kind == .notch ? 10 : 0)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .gesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    if value.translation.height < -18, isExpanded {
                        onTap()
                    } else if value.translation.height > 18, !isExpanded {
                        onTap()
                    }
                }
        )
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: isExpanded)
    }
}

struct BatteryRing: View {
    let percent: Int

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.15), lineWidth: 4)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(100, percent))) / 100)
                .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "bolt.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.green)
        }
        .frame(width: 40, height: 40)
    }
}
