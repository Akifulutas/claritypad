import AppKit
import SwiftUI

// MARK: - ClarityPad Liquid Glass Palette & View Modifiers (design.md tokens)

/// Resolved Liquid Glass design palette matching `design.md` tokens for macOS 13+.
struct ClarityGlassPalette: Equatable, Sendable {
    let isDark: Bool

    let canvas: Color
    let glassSurface: Color
    let glassSurfaceRaised: Color
    let glassPanel: Color
    let glassInput: Color
    let border: Color
    let borderSpecular: Color
    let borderStrong: Color

    let accent: Color
    let accentHover: Color
    let accentText: Color
    let accentProminentFill: Color
    let accentProminentHover: Color
    let accentSurface: Color
    let accentBorder: Color

    let textPrimary: Color
    let textSecondary: Color
    let textMuted: Color
    let destructive: Color

    static let light = ClarityGlassPalette(
        isDark: false,
        canvas: Color(hex: "#FFFFFF"),
        glassSurface: Color.white.opacity(0.86),
        glassSurfaceRaised: Color(hex: "#F0F0F3").opacity(0.96),
        glassPanel: Color(hex: "#F3F3F5"),
        glassInput: Color(hex: "#E8E8EC").opacity(0.92),
        border: Color.black.opacity(0.08),
        borderSpecular: Color.white.opacity(0.85),
        borderStrong: Color.black.opacity(0.15),
        accent: Color(hex: "#3584F2"),
        accentHover: Color(hex: "#2B7EF0"),
        accentText: Color(hex: "#1D64D8"),
        accentProminentFill: Color(hex: "#1D64D8"),
        accentProminentHover: Color(hex: "#1853B8"),
        accentSurface: Color(hex: "#3584F2").opacity(0.12),
        accentBorder: Color(hex: "#3584F2").opacity(0.32),
        textPrimary: Color(hex: "#1C1C1E"),
        textSecondary: Color(hex: "#52525B"),
        textMuted: Color(hex: "#71717A"),
        destructive: Color(hex: "#C81E1E")
    )

    static let dark = ClarityGlassPalette(
        isDark: true,
        canvas: Color(hex: "#1E1E1E"),
        glassSurface: Color(hex: "#2C2C30").opacity(0.84),
        glassSurfaceRaised: Color(hex: "#323236").opacity(0.94),
        glassPanel: Color(hex: "#222225"),
        glassInput: Color(hex: "#2C2C2F").opacity(0.92),
        border: Color.white.opacity(0.09),
        borderSpecular: Color.white.opacity(0.18),
        borderStrong: Color.white.opacity(0.20),
        accent: Color(hex: "#60A5FA"),
        accentHover: Color(hex: "#7DB8FC"),
        accentText: Color(hex: "#93C5FD"),
        accentProminentFill: Color(hex: "#2563EB"),
        accentProminentHover: Color(hex: "#1D4ED8"),
        accentSurface: Color(hex: "#60A5FA").opacity(0.20),
        accentBorder: Color(hex: "#60A5FA").opacity(0.42),
        textPrimary: Color(hex: "#F4F4F6"),
        textSecondary: Color(hex: "#A1A1AA"),
        textMuted: Color(hex: "#8E8E93"),
        destructive: Color(hex: "#F87171")
    )

    static func resolve(colorScheme: ColorScheme, theme: MarkdownTheme? = nil) -> ClarityGlassPalette {
        if let theme {
            return theme.isDark ? .dark : .light
        }
        return colorScheme == .dark ? .dark : .light
    }

    var sidebarTint: Color {
        (isDark ? Color(hex: "#1C1C1E") : Color(hex: "#ECECEE")).opacity(0.86)
    }

    var folderBlue: Color {
        isDark ? Color(hex: "#60A5FA") : Color(hex: "#3584F2")
    }

    var neutralSelectionFill: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }
}

/// Native `NSVisualEffectView` wrapper supplying true macOS frosted glass behind sidebars,
/// floating toolbars, and command palettes without WebKit/GPU blur overhead.
struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let isDark: Bool

    init(
        material: NSVisualEffectView.Material = .sidebar,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        isDark: Bool
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.isDark = isDark
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .followsWindowActiveState
        view.material = material
        view.blendingMode = blendingMode
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
}

/// Capsule button modifier matching `design.md`'s H/2 capsule pill chrome & specular top bevel.
struct ClarityCapsuleButtonStyle: ButtonStyle {
    let palette: ClarityGlassPalette
    var isProminent: Bool = false
    var isActive: Bool = false
    var height: CGFloat = 28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 11)
            .frame(height: height)
            .background(backgroundColor(pressed: configuration.isPressed), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(borderColor, lineWidth: 0.75)
            }
            .overlay(alignment: .top) {
                Capsule()
                    .inset(by: 1)
                    .strokeBorder(palette.borderSpecular.opacity(isProminent ? 0.35 : 0.45), lineWidth: 0.5)
                    .mask(
                        LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .center)
                    )
            }
            .scaleEffect((configuration.isPressed && !reduceMotion) ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        if isProminent { return .white }
        if isActive { return palette.accentText }
        return palette.textPrimary
    }

    private func backgroundColor(pressed: Bool) -> Color {
        if isProminent {
            return pressed ? palette.accentProminentHover : palette.accentProminentFill
        }
        if isActive {
            return palette.accentSurface
        }
        return pressed ? palette.glassSurfaceRaised : palette.glassPanel
    }

    private var borderColor: Color {
        if isProminent { return palette.accentProminentFill }
        if isActive { return palette.accentBorder }
        return palette.border
    }
}

/// Compact circular/capsule icon chrome button matching top bar height constraints.
struct ClarityIconButtonStyle: ButtonStyle {
    let palette: ClarityGlassPalette
    var isActive: Bool = false
    var size: CGFloat = 36

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isActive ? palette.accentText : palette.textPrimary)
            .frame(width: size, height: size)
            .clarityTahoeCircleGlass(palette: palette, isActive: isActive, isPressed: configuration.isPressed)
            .contentShape(Circle())
            .scaleEffect((configuration.isPressed && !reduceMotion) ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension View {
    @ViewBuilder
    func clarityTahoeCircleGlass(palette: ClarityGlassPalette, isActive: Bool = false, isPressed: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self
                .background(isActive ? palette.accentSurface.opacity(0.55) : Color.clear, in: Circle())
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            self
                .background(
                    isActive ? palette.accentSurface : (isPressed ? palette.glassSurfaceRaised : palette.glassSurface),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(isActive ? palette.accentBorder : palette.borderStrong.opacity(0.65), lineWidth: 0.75)
                }
        }
    }

    @ViewBuilder
    func clarityTahoeCapsuleGlass(palette: ClarityGlassPalette, isActive: Bool = false, isPressed: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self
                .background(isActive ? palette.accentSurface.opacity(0.60) : Color.clear, in: Capsule())
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self
                .background(
                    isActive ? palette.accentSurface : (isPressed ? palette.glassSurfaceRaised : palette.glassSurface),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(isActive ? palette.accentBorder : palette.borderStrong.opacity(0.65), lineWidth: 0.75)
                }
        }
    }
}

/// Invisible top-bar drag surface that moves or zooms the borderless window on click-drag / double-click
/// without interfering with child controls or editor text selection below.
struct LibraryWindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleNSView {
        DragHandleNSView()
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {}

    final class DragHandleNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// Non-observed 2px reading progress hairline driven directly from `PreviewScrollBridge`
/// so 120Hz scrolling triggers zero SwiftUI `body` evaluations.
struct ReadingProgressHairline: NSViewRepresentable {
    let bridge: PreviewScrollBridge
    let accentColor: NSColor

    func makeNSView(context: Context) -> ProgressTrackView {
        let view = ProgressTrackView()
        view.accentColor = accentColor
        bridge.onFractionChange = { [weak view] fraction in
            DispatchQueue.main.async {
                view?.setFraction(fraction)
            }
        }
        return view
    }

    func updateNSView(_ nsView: ProgressTrackView, context: Context) {
        nsView.accentColor = accentColor
    }

    final class ProgressTrackView: NSView {
        private let fillLayer = CALayer()
        private var fraction: Double = 0
        var accentColor: NSColor = .controlAccentColor {
            didSet {
                fillLayer.backgroundColor = accentColor.cgColor
            }
        }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.clear.cgColor
            fillLayer.backgroundColor = accentColor.cgColor
            fillLayer.anchorPoint = CGPoint(x: 0, y: 0)
            layer?.addSublayer(fillLayer)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func setFraction(_ value: Double) {
            let clamped = min(max(value, 0), 1)
            guard abs(clamped - fraction) > 0.002 else { return }
            fraction = clamped
            updateFillFrame()
        }

        override func layout() {
            super.layout()
            updateFillFrame()
        }

        private func updateFillFrame() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            fillLayer.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(fraction), height: bounds.height)
            CATransaction.commit()
        }
    }
}
