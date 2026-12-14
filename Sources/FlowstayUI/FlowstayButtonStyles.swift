import AppKit
import FlowstayCore
import SwiftUI

/// Solid brand-coloured capsule for a surface's main action. Unlike `.borderedProminent` and
/// `.glassProminent`, it keeps its colour when the window isn't key (the menu bar popover of a
/// background app), and it isn't glass, so it reads clearly on top of glass surfaces.
public struct FlowstayProminentButtonStyle: ButtonStyle {
    var tint: Color

    public init(tint: Color = .flowstayBlue) {
        self.tint = tint
    }

    public func makeBody(configuration: Configuration) -> some View {
        FlowstayProminentButton(configuration: configuration, tint: tint)
    }
}

private struct FlowstayProminentButton: View {
    let configuration: ButtonStyle.Configuration
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(tint.gradient, in: .capsule)
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .brightness(configuration.isPressed ? -0.06 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == FlowstayProminentButtonStyle {
    static var flowstayProminent: FlowstayProminentButtonStyle {
        FlowstayProminentButtonStyle()
    }

    static func flowstayProminent(tint: Color) -> FlowstayProminentButtonStyle {
        FlowstayProminentButtonStyle(tint: tint)
    }
}

/// The Flowstay app icon, as the system renders it (including the macOS 26 Liquid Glass icon).
public struct FlowstayAppIcon: View {
    let size: CGFloat

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
