import SwiftUI

/// A compact circular Copy button shown in the top-right corner of a fenced code block card.
struct CodeCopyButton: View {
    /// Diameter of the circle, from `EditorTheme.copyButtonSide`.
    let side: CGFloat
    var isEnabled: Bool
    var isCopied: Bool
    let onCopy: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accessibilityTitle: String {
        isCopied ? String(localized: "Copied") : String(localized: "Copy code")
    }

    private var symbolName: String {
        isCopied ? "checkmark" : "doc.on.doc"
    }

    var body: some View {
        Button(action: onCopy) {
            Label(accessibilityTitle, systemImage: symbolName)
                .labelStyle(.iconOnly)
                .contentTransition(reduceMotion ? ContentTransition.identity : .symbolEffect(.replace))
        }
        .buttonStyle(CodeCopyButtonStyle(side: side, isCopied: isCopied))
        .disabled(!isEnabled)
        .help(accessibilityTitle)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: isCopied)
    }
}

private struct CodeCopyButtonStyle: ButtonStyle {
    let side: CGFloat
    let isCopied: Bool

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // The symbol is sized from the circle, which already follows Dynamic Type, so the two stay in proportion.
            .font(.system(size: side * 0.55, weight: isCopied ? .semibold : .medium))
            .foregroundStyle(foregroundStyle(isPressed: configuration.isPressed))
            .frame(width: side, height: side)
            .background(backgroundStyle(isPressed: configuration.isPressed), in: .circle)
            .overlay {
                if contrast == .increased, isEnabled {
                    Circle()
                        .strokeBorder(
                            isCopied ? AnyShapeStyle(.tint.opacity(0.6)) : AnyShapeStyle(.secondary.opacity(0.45)),
                            lineWidth: 1
                        )
                }
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
            .onHover { isHovered = $0 }
            #if os(iOS)
            .frame(
                width: EditorTheme.copyButtonHitSide(circle: side),
                height: EditorTheme.copyButtonHitSide(circle: side)
            )
            .contentShape(.rect)
            #else
            .contentShape(.circle)
            .pointerStyle(.default)
            #endif
    }

    private func foregroundStyle(isPressed: Bool) -> AnyShapeStyle {
        if !isEnabled {
            return AnyShapeStyle(.tertiary)
        }
        if isCopied {
            return AnyShapeStyle(.tint)
        }
        if isPressed || isHovered {
            return AnyShapeStyle(.primary)
        }
        return AnyShapeStyle(.secondary)
    }

    private func backgroundStyle(isPressed: Bool) -> AnyShapeStyle {
        if !isEnabled {
            return AnyShapeStyle(.clear)
        }
        if isCopied {
            return AnyShapeStyle(.tint.opacity(0.16))
        }
        if isPressed || isHovered {
            return AnyShapeStyle(.fill)
        }
        return AnyShapeStyle(.fill.secondary)
    }
}

#Preview("Idle & Copied") {
    @Previewable @State var copied = false
    HStack(spacing: 16) {
        CodeCopyButton(side: 20, isEnabled: true, isCopied: copied) {
            copied.toggle()
        }
        CodeCopyButton(side: 20, isEnabled: true, isCopied: true) {}
        CodeCopyButton(side: 20, isEnabled: false, isCopied: false) {}
    }
    .padding(24)
    .background(Color(EditorTheme.codeBackground), in: .rect(cornerRadius: 10))
    .padding()
}
