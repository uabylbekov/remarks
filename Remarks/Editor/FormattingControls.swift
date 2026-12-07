import SwiftUI
import RemarksCore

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
        // The editor owns selection; the toggle sends the command through the text input system.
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
                        CommandButton(command, isActive: isActive(command)) { commands?.perform($0) }
                    case .attach:
                        AttachMenu { commands?.attach(from: $0) }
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
            }
            .disabled(isDisabled)
        }
        .visibilityPriority(.low)
    }
}

#if os(iOS)
/// The bar above the keyboard: every control of the catalog, in its order, in a scrolling glass capsule. It floats with a
/// gap above the keyboard, like the system's own bars. Done is in the navigation bar.
struct KeyboardFormattingBar: View {
    let commands: EditorCommands?
    let perform: (MarkdownCommand) -> Void
    let attach: (AttachmentSource) -> Void
    @Environment(\.colorScheme) private var colorScheme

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
                                // As in the navigation toolbar: the active command is filled with the tint, the rest are primary.
                                Group {
                                    if active {
                                        CommandButton(command, isActive: true, perform: perform)
                                            .buttonStyle(.borderedProminent)
                                            // The tint is lighter in Dark Mode, so the symbol takes black in Dark Mode
                                            // and white in Light Mode.
                                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                    } else {
                                        CommandButton(command, isActive: false, perform: perform)
                                            .tint(.primary)
                                    }
                                }
                                .frame(minWidth: 44, minHeight: 44)
                            case .attach:
                                AttachMenu(attach: attach)
                                    .tint(.primary)
                                    .frame(minWidth: 44, minHeight: 44)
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
        .labelStyle(.iconOnly)
        .buttonBorderShape(.circle)
        .menuStyle(.button)
        .font(.title3)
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
