import FlowstayCore
import SwiftUI

public enum OverlayDisplayState: Equatable, Sendable {
    case recording
    case warming
    case processing
    case success
    case error
}

public enum OverlayLayoutMode: Equatable, Sendable {
    case splitAroundNotch
    case leftExtension
}

public struct OverlayNotchSafeMetrics: Equatable, Sendable {
    public let hasNotch: Bool
    public let centerGapWidth: CGFloat
    public let leftSegmentWidth: CGFloat
    public let rightSegmentWidth: CGFloat
    public let height: CGFloat
    public let iconSize: CGFloat
    public let bottomCornerRadius: CGFloat

    public var totalWidth: CGFloat {
        leftSegmentWidth + centerGapWidth + rightSegmentWidth
    }

    public init(
        hasNotch: Bool,
        centerGapWidth: CGFloat,
        leftSegmentWidth: CGFloat,
        rightSegmentWidth: CGFloat,
        height: CGFloat,
        iconSize: CGFloat,
        bottomCornerRadius: CGFloat
    ) {
        self.hasNotch = hasNotch
        self.centerGapWidth = centerGapWidth
        self.leftSegmentWidth = leftSegmentWidth
        self.rightSegmentWidth = rightSegmentWidth
        self.height = height
        self.iconSize = iconSize
        self.bottomCornerRadius = bottomCornerRadius
    }
}

public struct OverlayBubbleView: View {
    @ObservedObject var presentation: OverlayPresentationModel

    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion
    @State private var rightOutroProgress: CGFloat = 0
    @State private var rightOutroOpacity: CGFloat = 1

    public init(
        presentation: OverlayPresentationModel
    ) {
        self.presentation = presentation
    }

    public var body: some View {
        if metrics.hasNotch {
            notchBody
        } else {
            FloatingGlassOverlay(presentation: presentation, reduceMotion: reduceMotion)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(accessibilityLabel)
        }
    }

    /// On notched displays the overlay grows out of the notch, so it stays black to match the hardware.
    private var notchBody: some View {
        ZStack(alignment: .leading) {
            content
                .frame(width: contentWidth, height: metrics.height, alignment: .leading)
                .background(
                    BottomRoundedRect(radius: metrics.bottomCornerRadius)
                        .fill(.black)
                )
                .clipShape(BottomRoundedRect(radius: metrics.bottomCornerRadius))
        }
        .frame(maxWidth: .infinity, minHeight: metrics.height, maxHeight: metrics.height, alignment: .leading)
        .onAppear {
            resetRightOutroState()
        }
        .onChange(of: presentation.rightSegmentMode) { _, newValue in
            if newValue == .outro {
                startRightOutro()
            } else if newValue == .liveWave || newValue == .loading {
                resetRightOutroState()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var metrics: OverlayNotchSafeMetrics {
        presentation.metrics
    }

    private var reduceMotion: Bool {
        presentation.reduceMotion || environmentReduceMotion
    }

    private var content: some View {
        HStack(spacing: 0) {
            OverlayStateIcon(
                displayState: presentation.displayState,
                iconSize: metrics.iconSize,
                reduceMotion: reduceMotion,
                color: .white
            )
            .frame(width: metrics.leftSegmentWidth, height: metrics.height)

            if presentation.layoutMode == .splitAroundNotch {
                Color.clear
                    .frame(width: metrics.centerGapWidth, height: metrics.height)

                rightSegment
                    .frame(width: metrics.rightSegmentWidth, height: metrics.height)
                    .clipped()
            } else {
                Color.clear
                    .frame(width: metrics.centerGapWidth, height: metrics.height)
            }
        }
    }

    @ViewBuilder
    private var rightSegment: some View {
        switch presentation.rightSegmentMode {
        case .hidden:
            Color.clear

        case .loading:
            LoadingPulseIcon(
                reduceMotion: reduceMotion,
                containerHeight: max(14, min(24, metrics.height - 6)),
                containerWidth: max(14, min(20, metrics.rightSegmentWidth - 10))
            )
            .opacity(0.95)

        case .liveWave, .outro:
            MiniWaveformIcon(
                level: presentation.audioLevel,
                waveformSamples: presentation.waveformSamples,
                isActive: presentation.isRecording || presentation.displayState == .recording,
                reduceMotion: reduceMotion,
                collapseProgress: rightOutroProgress,
                outroOpacity: rightOutroOpacity,
                barContainerHeight: max(14, min(24, metrics.height - 6)),
                barContainerWidth: max(14, min(20, metrics.rightSegmentWidth - 10)),
                color: .white
            )
        }
    }

    private var contentWidth: CGFloat {
        let widths = OverlayContainerWidthPolicy.resolve(
            OverlayContainerWidthInput(
                leftSegmentWidth: metrics.leftSegmentWidth,
                centerGapWidth: metrics.centerGapWidth,
                rightSegmentWidth: metrics.rightSegmentWidth
            )
        )
        return switch presentation.layoutMode {
        case .splitAroundNotch:
            widths.expandedWidth
        case .leftExtension:
            widths.collapsedWidth
        }
    }

    private var accessibilityLabel: String {
        switch presentation.displayState {
        case .recording:
            "Transcribing"
        case .warming:
            "Warming up"
        case .processing:
            "Processing transcription"
        case .success:
            "Transcription complete"
        case .error:
            "Transcription failed"
        }
    }

    private func startRightOutro() {
        guard !reduceMotion else {
            rightOutroProgress = 1
            rightOutroOpacity = 0
            return
        }

        rightOutroProgress = 0
        rightOutroOpacity = 1

        withAnimation(.easeInOut(duration: OverlayAnimationTiming.rightOutroDuration)) {
            rightOutroProgress = 1
        }
        withAnimation(.easeOut(duration: OverlayAnimationTiming.rightOutroDuration)) {
            rightOutroOpacity = 0
        }
    }

    private func resetRightOutroState() {
        rightOutroProgress = 0
        rightOutroOpacity = 1
    }
}

/// On displays without a notch the overlay floats below the menu bar as a Liquid Glass capsule.
/// It holds the state icon and, while recording, the live waveform; otherwise it shrinks to a circle.
private struct FloatingGlassOverlay: View {
    @ObservedObject var presentation: OverlayPresentationModel
    let reduceMotion: Bool

    static let height: CGFloat = 32

    private var showsWaveform: Bool {
        presentation.layoutMode == .splitAroundNotch && presentation.rightSegmentMode == .liveWave
    }

    var body: some View {
        HStack(spacing: 4) {
            OverlayStateIcon(
                displayState: presentation.displayState,
                iconSize: 13,
                reduceMotion: reduceMotion,
                color: iconColor
            )
            .frame(width: 22, height: 22)

            if showsWaveform {
                MiniWaveformIcon(
                    level: presentation.audioLevel,
                    waveformSamples: presentation.waveformSamples,
                    isActive: presentation.isRecording || presentation.displayState == .recording,
                    reduceMotion: reduceMotion,
                    collapseProgress: 0,
                    outroOpacity: 1,
                    barContainerHeight: 16,
                    barContainerWidth: 22,
                    color: .primary
                )
                .transition(.opacity.combined(with: .scale(scale: 0.4, anchor: .leading)))
            }
        }
        .padding(.horizontal, showsWaveform ? 9 : 5)
        .frame(height: Self.height)
        .glassEffect(glass, in: .capsule)
        .animation(stateAnimation, value: showsWaveform)
        .animation(stateAnimation, value: presentation.displayState)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var iconColor: Color {
        switch presentation.displayState {
        case .recording: .flowstayBlue
        case .success: .green
        case .error: .red
        case .warming, .processing: .primary
        }
    }

    private var glass: Glass {
        switch presentation.displayState {
        case .success: .regular.tint(.green.opacity(0.18))
        case .error: .regular.tint(.red.opacity(0.18))
        default: .regular
        }
    }

    private var stateAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.78)
    }
}

/// The state glyph, using SF Symbol effects so transitions and animations follow the system
/// (including Reduce Motion) instead of hand-rolled timing.
private struct OverlayStateIcon: View {
    let displayState: OverlayDisplayState
    let iconSize: CGFloat
    let reduceMotion: Bool
    let color: Color

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(color)
            .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp.byLayer)))
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, isActive: displayState == .processing)
            .symbolEffect(.pulse, isActive: displayState == .warming)
            .symbolEffect(.bounce, value: displayState == .success || displayState == .error)
            .frame(width: iconSize + 8, height: iconSize + 8)
    }

    private var symbolName: String {
        switch displayState {
        case .recording: "mic.fill"
        case .warming: "mic"
        case .processing: "waveform"
        case .success: "checkmark"
        case .error: "xmark"
        }
    }
}

private struct LoadingPulseIcon: View {
    let reduceMotion: Bool
    let containerHeight: CGFloat
    let containerWidth: CGFloat

    var body: some View {
        bars()
    }

    private func bars() -> some View {
        HStack(spacing: 1.6) {
            ForEach(0 ..< 4, id: \.self) { index in
                let wave = reduceMotion ? 0.35 : (0.4 + (0.15 * Double(index)))
                let height = max(3.0, 4.0 + wave * Double(containerHeight - 6))

                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.6 + 0.3 * wave))
                    .frame(width: 2.2, height: height)
            }
        }
        .frame(width: containerWidth, height: containerHeight, alignment: .center)
    }
}

private struct MiniWaveformIcon: View {
    let level: Float
    let waveformSamples: [Float]
    let isActive: Bool
    let reduceMotion: Bool
    let collapseProgress: CGFloat
    let outroOpacity: CGFloat
    let barContainerHeight: CGFloat
    let barContainerWidth: CGFloat
    let color: Color

    var body: some View {
        waveformBars()
            .opacity((isActive ? 0.96 : 0.18) * outroOpacity)
            .animation(.easeOut(duration: 0.08), value: waveformSamples)
            .animation(.easeOut(duration: 0.08), value: level)
    }

    private func waveformBars() -> some View {
        let raw = max(0.0, Double(level))
        let clampedLevel = min(1.0, raw * 6.0)
        let levelNorm = min(1.0, max(0.0, pow(clampedLevel, 1.20)))

        let sampleBuckets = bucketedSamples(count: 6)
        let centerIndex = Double(sampleBuckets.count - 1) * 0.5
        let collapse = Double(max(0, min(1, collapseProgress)))
        let bounce = sin(collapse * .pi) * 0.14
        let maxHeight = Double(max(10, barContainerHeight))
        let dotHeight = 2.1
        let amplitudeRange = max(0, maxHeight - dotHeight)

        return HStack(spacing: 1.3) {
            ForEach(0 ..< sampleBuckets.count, id: \.self) { index in
                let sample = Double(sampleBuckets[index])
                let bucketNorm = min(1.0, max(0.0, sample * 2.0))
                let combined = min(1.0, max(0.0, (0.65 * bucketNorm) + (0.35 * levelNorm)))
                let shapeBias = 0.84 + (0.06 * Double(index % 3))
                let height = max(dotHeight, dotHeight + (amplitudeRange * combined * shapeBias))
                let centered = Double(index) - centerIndex
                let direction = centered < 0 ? 1.0 : (centered > 0 ? -1.0 : 0.0)
                let travel = (abs(centered) + 0.5) * 2.3
                let inwardOffset = direction * travel * (collapse + bounce * collapse)
                let fill: Color = color.opacity(0.72 + (0.22 * combined))
                let scaleX = CGFloat(max(0.58, 1 - (collapse * 0.5)))
                let scaleY = CGFloat(max(0.62, 1 - (collapse * 0.32)))
                let alpha: Double = max(0, 1 - (collapse * 0.88))

                Capsule(style: .continuous)
                    .fill(fill)
                    .frame(width: 2.1, height: CGFloat(height))
                    .offset(x: CGFloat(inwardOffset))
                    .scaleEffect(x: scaleX, y: scaleY)
                    .opacity(alpha)
            }
        }
        .frame(width: barContainerWidth, height: barContainerHeight, alignment: .center)
    }

    private func bucketedSamples(count: Int) -> [Float] {
        let samples = waveformSamples
        if samples.isEmpty {
            return Array(repeating: 0, count: count)
        }

        let bucketSize = max(1, samples.count / count)
        var buckets: [Float] = []
        buckets.reserveCapacity(count)

        var index = 0
        while index < samples.count, buckets.count < count {
            let end = min(samples.count, index + bucketSize)
            var peak: Float = 0
            var i = index
            while i < end {
                peak = max(peak, abs(samples[i]))
                i += 1
            }
            buckets.append(min(1, peak))
            index = end
        }

        while buckets.count < count {
            buckets.append(0)
        }

        return buckets
    }
}

private struct BottomRoundedRect: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let clampedRadius = min(radius, rect.width * 0.5, rect.height)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - clampedRadius))
        path.addArc(
            center: CGPoint(x: rect.maxX - clampedRadius, y: rect.maxY - clampedRadius),
            radius: clampedRadius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + clampedRadius, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + clampedRadius, y: rect.maxY - clampedRadius),
            radius: clampedRadius,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
