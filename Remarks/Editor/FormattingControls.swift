import SwiftUI
import RemarksCore

#if canImport(UIKit)
import UIKit
#endif

/// One title and symbol per formatting command, shared by the Mac toolbar and the iPhone keyboard bar.
extension MarkdownCommand {
    var title: String {
        switch self {
        case .heading: String(localized: "Heading")
        case .bold: String(localized: "Bold")
        case .italic: String(localized: "Italic")
        case .strikethrough: String(localized: "Strikethrough")
        case .checklist: String(localized: "Checklist")
        case .table: String(localized: "Table")
        case .bulletList: String(localized: "Bulleted List")
        case .numberedList: String(localized: "Numbered List")
        case .quote: String(localized: "Quote")
        case .inlineCode: String(localized: "Inline Code")
        case .codeBlock: String(localized: "Code Block")
        case .link: String(localized: "Link")
        case .math: String(localized: "Equation")
        case .diagram: String(localized: "Diagram")
        }
    }

    var systemImage: String {
        switch self {
        case .heading: "textformat"
        case .bold: "bold"
        case .italic: "italic"
        case .strikethrough: "strikethrough"
        case .checklist: "checklist"
        case .table: "tablecells"
        case .bulletList: "list.bullet"
        case .numberedList: "list.number"
        case .quote: "text.quote"
        case .inlineCode: "chevron.left.forwardslash.chevron.right"
        case .codeBlock: "curlybraces"
        case .link: "link"
        case .math: "function"
        case .diagram: "point.3.connected.trianglepath.dotted"
        }
    }
}

/// One list of formatting controls for every surface that offers formatting: the Mac and iPad toolbars and the iPhone
/// keyboard bar. Add a command here so one surface cannot silently lose an editing capability.
enum EditorCommandCatalog {
    /// A control on a formatting surface: a command, or the menu of places to attach from.
    enum Item: Hashable {
        case command(MarkdownCommand)
        case attach
    }

    /// The controls a toolbar shows in the open, the most used first, because the last ones are folded into the » menu
    /// when the window is narrow, or scrolled out of sight on the keyboard bar.
    static let primary: [Item] = [
        .command(.heading), .command(.bold), .command(.italic), .command(.checklist), .command(.table),
        .attach, .command(.bulletList), .command(.numberedList),
    ]

    /// The rest. A toolbar keeps them in its More menu; the keyboard bar has room to scroll on through them.
    static let more: [MarkdownCommand] = [
        .strikethrough, .quote, .inlineCode, .codeBlock, .math, .diagram, .link,
    ]

    /// Every control in order.
    static var all: [Item] { primary + more.map(Item.command) }
}

extension AttachmentSource {
    var title: String {
        switch self {
        case .photoLibrary: String(localized: "Photo Library…")
        case .camera: String(localized: "Take Photo")
        case .file: String(localized: "Choose File…")
        }
    }

    var systemImage: String {
        switch self {
        case .photoLibrary: "photo.on.rectangle"
        case .camera: "camera"
        case .file: "doc"
        }
    }

    /// The places this device can add an attachment from. The camera is offered only where there is one.
    static var available: [AttachmentSource] {
        #if os(iOS)
        let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
        return [.photoLibrary] + (hasCamera ? [.camera] : []) + [.file]
        #else
        return [.photoLibrary, .file]
        #endif
    }
}

/// A button that runs one formatting command and reflects whether that formatting is active at the caret.
struct CommandButton: View {
    let command: MarkdownCommand
    var isActive: Bool = false
    let perform: (MarkdownCommand) -> Void

    init(_ command: MarkdownCommand, isActive: Bool = false, perform: @escaping (MarkdownCommand) -> Void) {
        self.command = command
        self.isActive = isActive
        self.perform = perform
    }

    var body: some View {
        // A command that can be on or off is a toggle: the system fills the button with the tint, in a toolbar and with a
        // checkmark in a menu, and reports the selected state to VoiceOver. The editor owns the state, so the setter only
        // runs the command.
        Toggle(isOn: Binding(get: { isActive }, set: { _ in perform(command) })) {
            Label(command.title, systemImage: command.systemImage)
        }
        .toggleStyle(.button)
    }
}

/// The paperclip menu of places to add an attachment from.
struct AttachMenu: View {
    let attach: (AttachmentSource) -> Void

    var body: some View {
        Menu("Attach", systemImage: "paperclip") {
            ForEach(AttachmentSource.available, id: \.self) { source in
                Button(source.title, systemImage: source.systemImage) { attach(source) }
            }
        }
    }
}

/// The Mac has no keyboard bar, so the formatting commands live in the window toolbar. The iPad, with room in the navigation
/// bar, has them there too.
struct FormattingToolbarContent: ToolbarContent {
    let commands: EditorCommands?
    /// Off while no note is open or a note is in Recently Deleted, so the toolbar is there but inactive, as in Apple Notes.
    var isEnabled = true

    private var isDisabled: Bool {
        !isEnabled || commands == nil || commands?.isEditingTableCell == true || commands?.isReadOnly == true
    }

    private func isActive(_ command: MarkdownCommand) -> Bool {
        !isDisabled && commands?.activeCommands.contains(command) == true
    }

    var body: some ToolbarContent {
        // The catalog's order: the system folds the last buttons into the » menu when the window is narrow.
        ToolbarItemGroup(placement: .secondaryAction) {
            Group {
                ForEach(EditorCommandCatalog.primary, id: \.self) { item in
                    switch item {
                    case .command(let command):
                        #if os(iOS)
                        ToolbarCommandButton(command: command, isActive: isActive(command)) { commands?.perform($0) }
                        #else
                        CommandButton(command, isActive: isActive(command)) { commands?.perform($0) }
                        #endif
                    case .attach:
                        AttachMenu { commands?.attach(from: $0) }
                            #if os(iOS)
                            .tint(.primary)
                            #endif
                    }
                }
                Menu("More", systemImage: "ellipsis") {
                    // macOS 27 hides SF Symbols in menus by default unless explicitly opted in.
                    Group {
                        ForEach(EditorCommandCatalog.more, id: \.self) { command in
                            CommandButton(command, isActive: isActive(command)) { commands?.perform($0) }
                        }
                    }
                    .labelStyle(.titleAndIcon)
                }
                #if os(iOS)
                .tint(.primary)
                #endif
            }
            .disabled(isDisabled)
        }
    }
}

#if os(iOS)
private extension View {
    /// A square the size of the smallest comfortable tap, as the Human Interface Guidelines ask.
    func touchTarget() -> some View {
        frame(width: 44, height: 44).contentShape(.rect)
    }
}

/// Resolves inherited tint and appearance for the native toolbar and the custom keyboard accessory.
private struct ActiveTintForegroundProbe: UIViewRepresentable {
    var tint: Binding<Color>? = nil
    var foreground: Binding<Color>? = nil

    final class ProbeView: UIView {
        var onResolve: ((UIColor, UITraitCollection) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: ProbeView, _) in
                view.onResolve?(view.tintColor, view.traitCollection)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func tintColorDidChange() {
            super.tintColorDidChange()
            onResolve?(tintColor, traitCollection)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onResolve?(tintColor, traitCollection)
        }
    }

    final class Coordinator {
        var lastTintKey: String?
        var lastIsDark: Bool?
        var lastAppearance: UIUserInterfaceStyle?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        let coordinator = context.coordinator
        view.onResolve = { tintColor, traits in
            let resolvedTint = tintColor.resolvedColor(with: traits)
            var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
            resolvedTint.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
            let tintKey = "\(Int((tr * 255).rounded()))-\(Int((tg * 255).rounded()))-\(Int((tb * 255).rounded()))"

            var resolvedFg: UIColor = .white
            traits.performAsCurrent {
                resolvedFg = EditorTheme.contrastingForeground(over: resolvedTint)
            }
            var fr: CGFloat = 0, fg: CGFloat = 0, fb: CGFloat = 0, fa: CGFloat = 0
            resolvedFg.getRed(&fr, green: &fg, blue: &fb, alpha: &fa)
            let isDark = (fr + fg + fb) < 1.5

            guard coordinator.lastTintKey != tintKey || coordinator.lastIsDark != isDark || coordinator.lastAppearance != traits.userInterfaceStyle else { return }
            coordinator.lastTintKey = tintKey
            coordinator.lastIsDark = isDark
            coordinator.lastAppearance = traits.userInterfaceStyle
            // Native toolbar toggles choose their own ink. Use a semantic tint when the inherited color
            // cannot contrast with that ink; foreground overrides aren't honored by the native item.
            let nativeInk = traits.userInterfaceStyle == .dark
                ? RGB(red: 0, green: 0, blue: 0)
                : RGB(red: 1, green: 1, blue: 1)
            let tintRGB = RGB(red: Double(tr), green: Double(tg), blue: Double(tb))
            let toolbarTint = nativeInk.contrast(with: tintRGB) >= 4.5
                ? resolvedTint : UIColor.label.resolvedColor(with: traits)
            let nextTint = Color(uiColor: toolbarTint)
            let nextForeground = Color(uiColor: resolvedFg)
            DispatchQueue.main.async {
                tint?.wrappedValue = nextTint
                foreground?.wrappedValue = nextForeground
            }
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.onResolve?(uiView.tintColor, uiView.traitCollection)
    }
}

/// A native toolbar toggle keeps its shared background and identity as formatting changes at the caret.
private struct ToolbarCommandButton: View {
    let command: MarkdownCommand
    let isActive: Bool
    let perform: (MarkdownCommand) -> Void
    @State private var activeTint = Color(uiColor: .tintColor)

    var body: some View {
        Toggle(isOn: Binding(get: { isActive }, set: { _ in perform(command) })) {
            Label {
                Text(command.title)
            } icon: {
                Image(systemName: command.systemImage)
            }
        }
        .toggleStyle(.button)
        .tint(isActive ? activeTint : Color.primary)
        .background {
            ActiveTintForegroundProbe(tint: $activeTint)
                .frame(width: 0, height: 0)
        }
    }
}

/// A formatting command in the keyboard bar. An active command is filled with the tint, as the selected button of a
/// toolbar is, so the bar and the navigation bar mark formatting the same way. The default style would only wash the
/// button with a pale tint.
private struct KeyboardCommandButton: View {
    let command: MarkdownCommand
    let isActive: Bool
    let activeForeground: Color
    let perform: (MarkdownCommand) -> Void

    var body: some View {
        if isActive {
            CommandButton(command, isActive: true, perform: perform)
                .buttonStyle(.borderedProminent)
                .foregroundStyle(activeForeground)
        } else {
            CommandButton(command, isActive: false, perform: perform)
                .foregroundStyle(.primary)
        }
    }
}

/// The bar above the keyboard: every control of the catalog, in its order, in a scrolling glass capsule. It floats with a
/// gap above the keyboard, like the system's own bars. Done is in the navigation bar.
struct KeyboardFormattingBar: View {
    let commands: EditorCommands?
    let perform: (MarkdownCommand) -> Void
    let attach: (AttachmentSource) -> Void
    @State private var activeForeground = Color(uiColor: EditorTheme.contrastingForeground(over: .tintColor))

    private var formattingDisabled: Bool {
        commands?.isEditingTableCell == true || commands?.isReadOnly == true
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(EditorCommandCatalog.all, id: \.self) { item in
                            switch item {
                            case .command(let command):
                                let active = !formattingDisabled && commands?.activeCommands.contains(command) == true
                                KeyboardCommandButton(
                                    command: command,
                                    isActive: active,
                                    activeForeground: activeForeground,
                                    perform: perform
                                )
                                .touchTarget()
                            case .attach:
                                AttachMenu(attach: attach)
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.primary)
                                    .touchTarget()
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .scrollIndicators(.hidden)
                // Keep automatic ScrollView edge blur off the 44pt capsule so buttons stay crisp at every contrast setting.
                .scrollEdgeEffectHidden(true, for: .all)
                .glassEffect(.regular, in: .capsule)
                // While a table cell owns input or a note is read-only, formatting is off.
                .disabled(formattingDisabled)
            }
        }
        .background {
            ActiveTintForegroundProbe(foreground: $activeForeground)
                .frame(width: 0, height: 0)
        }
        .labelStyle(.iconOnly)
        .menuStyle(.button)
        // Round, like the buttons of a toolbar, so an active command is a circle of tint and not a rounded square.
        .buttonBorderShape(.circle)
        .font(.title3)
        // Keep accessory icons within the 44pt bar targets even when AX1–AX5 text sizes are active.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

#Preview("Keyboard bar, Bold and bullet list active") {
    let commands = EditorCommands()
    commands.activeCommands = [.bold, .bulletList]
    return KeyboardFormattingBar(commands: commands, perform: { _ in }, attach: { _ in })
}
#endif
