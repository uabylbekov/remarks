import SwiftUI
import ImageIO
import SwiftData
import UniformTypeIdentifiers
import os
import RemarksCore

#if canImport(UIKit)
import UIKit

#elseif canImport(AppKit)
import AppKit
#endif

/// The animation for a change in the chrome around the editor (the Done button, the toolbar), or none when the person has asked
/// for reduced motion. The coordinators are not views, so they cannot read the environment value and read the setting instead.
@MainActor
private var chromeAnimation: Animation? {
    #if canImport(UIKit)
    UIAccessibility.isReduceMotionEnabled ? nil : .default
    #else
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .default
    #endif
}

/// The note editor: a TextKit 2 text view with live Markdown preview (Spec 03).
/// The stored text is always the real Markdown. Model updates are immediate; disk saves are debounced
/// and flushed when editing ends or the editor goes away.
struct NoteEditor: View {
    let note: Note
    /// Where to put the caret when the note first appears. Used by previews, to show a note while editing.
    var initialSelection: Int?
    /// Set by a toolbar that wants to format the text. Used on the Mac.
    var commands: EditorCommands?
    /// Called when an attachment is tapped or clicked. The screen around the editor shows it.
    var onOpenAttachment: ((RemarksCore.Attachment) -> Void)?

    var onSaveError: ((String) -> Void)?
    /// Source editing disables rendered controls while preserving native editing and saving.
    var rendersMarkdown = true
    @Environment(\.appearanceModel) private var appearance

    var body: some View {
        // Reading the body, deleted state, attachments, and appearance revision here registers SwiftUI observation so
        // external edits (CloudKit sync, Markdown source sheet, Siri, Trash/Restore) and appearance changes reach the native text view.
        let isLive = !note.isDeleted && note.modelContext != nil
        let noteBody = isLive ? note.body : ""
        let isEditable = isLive && note.deletedAt == nil
        let attachmentDigest = Self.attachmentDigest(for: note)
        NoteTextView(
            note: note,
            noteBody: noteBody,
            isEditable: isEditable,
            attachmentDigest: attachmentDigest,
            appearanceRevision: appearance.revision,
            rendersMarkdown: rendersMarkdown,
            onSaveError: onSaveError ?? { _ in },
            initialSelection: initialSelection,
            commands: commands,
            onOpenAttachment: onOpenAttachment
        )
    }

    private static func attachmentDigest(for note: Note) -> Int {
        guard !note.isDeleted, note.modelContext != nil else { return 0 }
        var hasher = Hasher()
        for attachment in (note.attachments ?? []).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hasher.combine(attachment.id)
            hasher.combine(attachment.data != nil)
            hasher.combine(attachment.byteCount)
            hasher.combine(attachment.fileName)
        }
        return hasher.finalize()
    }
}

#if canImport(UIKit)

// MARK: - iOS and iPadOS

/// Adds hardware-keyboard shortcuts for the formatting commands.
private final class MarkdownUITextView: UITextView {
    var onCommand: ((MarkdownCommand) -> Void)?
    /// Called on Shift+Tab to outdent list items on hardware keyboards.
    var onOutdent: (() -> Void)?
    /// Called with a pasted picture. Returns false when nothing took it, so the text view pastes normally.
    var onPaste: (([PastedFile]) -> Bool)?
    /// Called with pasted non-text item providers (such as files copied from the Files app).
    var onPasteProviders: (([NSItemProvider]) -> Bool)?
    /// Called after every layout, so the editor can notice a change of width (rotation, a resized window).
    var onLayout: (() -> Void)?
    /// Called when the text view gains or loses the keyboard.
    var onFocusChange: (() -> Void)?
    /// The bar above the keyboard. Only a window one column wide has it: wider, the navigation bar has the same buttons.
    var compactInputAccessory: UIView? {
        didSet { updateInputAccessory() }
    }
    /// UIKit sends nothing to the delegate for Backspace at the very start of the text, so the editor gets it here.
    /// Returns true when it handled the key.
    var onBackspaceAtStart: (() -> Bool)?
    private var previousViewportSize: CGSize = .zero
    private var needsCaretReveal = false
    private var traitRegistration: (any UITraitChangeRegistration)?

    func scheduleCaretReveal() {
        needsCaretReveal = true
        setNeedsLayout()
    }

    private func updateInputAccessory() {
        let accessory = traitCollection.horizontalSizeClass == .regular ? nil : compactInputAccessory
        guard inputAccessoryView !== accessory else { return }
        inputAccessoryView = accessory
        if isFirstResponder { reloadInputViews() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        updateInputAccessory()
        if traitRegistration == nil {
            // The window can become wide or narrow while the note is open (Split View, Stage Manager, rotation).
            traitRegistration = registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (view: MarkdownUITextView, _) in
                view.updateInputAccessory()
            }
        }
    }

    override func adjustedContentInsetDidChange() {
        super.adjustedContentInsetDidChange()
        scheduleCaretReveal()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
        if bounds.size != previousViewportSize || needsCaretReveal {
            previousViewportSize = bounds.size
            needsCaretReveal = false
            revealCaret()
        }
    }

    /// Keep the caret clear of both viewport edges after keyboard, rotation, or preview-layout changes.
    func revealCaret() {
        guard isFirstResponder, selectedRange.length == 0, let selection = selectedTextRange else { return }
        let caret = caretRect(for: selection.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        scrollRectToVisible(caret.insetBy(dx: 0, dy: -max(textContainerInset.top, textContainerInset.bottom)), animated: false)
    }

    override func deleteBackward() {
        if selectedRange == NSRange(location: 0, length: 0), markedTextRange == nil, onBackspaceAtStart?() == true { return }
        super.deleteBackward()
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        onFocusChange?()
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        onFocusChange?()
        return result
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), isEditable {
            let board = UIPasteboard.general
            if onPaste != nil, board.hasImages { return true }
            if onPasteProviders != nil, board.itemProviders.contains(where: Self.isAttachableItemProvider) { return true }
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let board = UIPasteboard.general
        // Text wins when the clipboard holds both text and an image, as when copying from a web page.
        if !board.hasStrings, let files = Self.pastedPictures(), !files.isEmpty, onPaste?(files) == true { return }
        let providers = board.itemProviders.filter(Self.isAttachableItemProvider)
        if !providers.isEmpty,
           (!board.hasStrings || providers.contains { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }),
           onPasteProviders?(providers) == true {
            return
        }
        super.paste(sender)
    }

    nonisolated static func isAttachableItemProvider(_ provider: NSItemProvider) -> Bool {
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) { return true }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return true }
        if !provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
           !provider.hasItemConformingToTypeIdentifier(UTType.rtf.identifier),
           provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
            return true
        }
        return false
    }

    private static func pastedPictures() -> [PastedFile]? {
        let board = UIPasteboard.general
        var files: [PastedFile] = []
        let preferredTypes: [UTType] = [.png, .jpeg, .heic, .gif]
        for item in board.items {
            for type in preferredTypes {
                if let data = item[type.identifier] as? Data {
                    files.append(PastedFile(data: data, fileName: "Pasted Image.\(type.preferredFilenameExtension ?? "png")", type: type))
                    break
                } else if let image = item[type.identifier] as? UIImage, let data = image.pngData() {
                    files.append(PastedFile(data: data, fileName: "Pasted Image.png", type: .png))
                    break
                }
            }
        }
        if !files.isEmpty { return files }
        let images = board.images ?? (board.image.map { [$0] } ?? [])
        for image in images {
            if let data = image.pngData() {
                files.append(PastedFile(data: data, fileName: "Pasted Image.png", type: .png))
            }
        }
        return files.isEmpty ? nil : files
    }

    // The titles show in the shortcut list that appears when the Command key is held down.
    private static let shortcuts: [(title: LocalizedStringResource, input: String, flags: UIKeyModifierFlags, name: String)] = [
        ("Bold", "b", .command, "bold"),
        ("Italic", "i", .command, "italic"),
        ("Inline Code", "e", .command, "inlineCode"),
        ("Link", "k", .command, "link"),
        ("Code Block", "c", [.command, .alternate], "codeBlock"),
        ("Outdent List", "\t", .shift, "outdent"),
    ]

    override var keyCommands: [UIKeyCommand]? {
        guard isEditable else { return super.keyCommands }
        let own = Self.shortcuts.map { shortcut in
            let command = UIKeyCommand(
                title: String(localized: shortcut.title),
                action: #selector(handleShortcut(_:)),
                input: shortcut.input,
                modifierFlags: shortcut.flags,
                propertyList: shortcut.name
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + own
    }

    @objc private func handleShortcut(_ sender: UIKeyCommand) {
        guard isEditable else { return }
        switch sender.propertyList as? String {
        case "bold": onCommand?(.bold)
        case "italic": onCommand?(.italic)
        case "inlineCode": onCommand?(.inlineCode)
        case "link": onCommand?(.link)
        case "codeBlock": onCommand?(.codeBlock)
        case "outdent": onOutdent?()
        default: break
        }
    }
}

private struct NoteTextView: UIViewControllerRepresentable {
    let note: Note
    let noteBody: String
    let isEditable: Bool
    let attachmentDigest: Int
    let appearanceRevision: Int
    let rendersMarkdown: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    let onSaveError: (String) -> Void
    var initialSelection: Int?
    var commands: EditorCommands?
    var onOpenAttachment: ((RemarksCore.Attachment) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(note: note, commands: commands, rendersMarkdown: rendersMarkdown) }

    func makeUIViewController(context: Context) -> NativeEditorViewController {
        // `usingTextLayoutManager: true` selects TextKit 2.
        let textView = MarkdownUITextView(usingTextLayoutManager: true)
        let controller = NativeEditorViewController(textView: textView)
        // Install the native parent before table hosting controllers can be created during session setup.
        controller.loadViewIfNeeded()
        textView.font = EditorTheme.proseFont
        textView.textColor = EditorTheme.baseColor
        textView.backgroundColor = EditorTheme.editorBackground
        textView.typingAttributes = EditorTheme.bodyAttributes
        textView.isEditable = isEditable
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        textView.keyboardDismissMode = .interactive
        // Smart punctuation would turn typed quotes and dashes into characters that break Markdown and code.
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.delegate = context.coordinator
        textView.textDropDelegate = context.coordinator
        context.coordinator.session.onSaveError = onSaveError
        context.coordinator.attach(to: textView, parentViewController: controller)
        commands?.handler = { [weak coordinator = context.coordinator] in coordinator?.perform($0) }
        commands?.insert = { [weak coordinator = context.coordinator] in coordinator?.insertBlock($0) ?? false }
        if let initialSelection {
            textView.selectedRange = NSRange(location: min(initialSelection, textView.textStorage.length), length: 0)
        }
        return controller
    }

    func updateUIViewController(_ controller: NativeEditorViewController, context: Context) {
        context.coordinator.openURL = openURL
        let session = context.coordinator.session
        session.onSaveError = onSaveError
        session.setRendersMarkdown(rendersMarkdown)
        session.update(note: note)
        session.onOpenAttachment = onOpenAttachment
        session.applyAppearance(revision: appearanceRevision, colorScheme: colorScheme)
        session.refreshAttachmentsIfChanged()
        session.scenePhaseChanged(to: scenePhase)
        commands?.handler = { [weak coordinator = context.coordinator] in coordinator?.perform($0) }
        commands?.insert = { [weak coordinator = context.coordinator] in coordinator?.insertBlock($0) ?? false }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: NativeEditorViewController, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        // A scrolling editor fills its proposed viewport; its document never sets the column’s ideal height.
        return CGSize(width: width, height: height)
    }

    static func dismantleUIViewController(_ controller: NativeEditorViewController, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate, UITextDropDelegate {
        let session: EditorSession
        /// Opens a link that was tapped or clicked, the way the rest of the app does.
        var openURL: OpenURLAction?
        private weak var textView: MarkdownUITextView?
        private var tableViews: TableViewRegistry?
        private var codeCopyButtons: CodeCopyButtonRegistry?

        init(note: Note, commands: EditorCommands?, rendersMarkdown: Bool) {
            session = EditorSession(note: note, commands: commands, rendersMarkdown: rendersMarkdown)
        }

        func attach(to textView: MarkdownUITextView, parentViewController: NativeEditorViewController) {
            self.textView = textView
            textView.onCommand = { [weak self] in self?.perform($0) }
            textView.onOutdent = { [weak self, weak textView] in
                guard let self, let textView, textView.markedTextRange == nil,
                      let edit = MarkdownEditing.indentList(in: textView.text, selection: textView.selectedRange, outdent: true)
                else { return }
                self.apply(edit)
            }
            tableViews = TableViewRegistry(container: textView, parentViewController: parentViewController)
            tableViews?.onCellFocusChanged = { [weak commands = session.commands] focused in
                withAnimation(chromeAnimation) { commands?.isEditingTableCell = focused }
            }
            codeCopyButtons = CodeCopyButtonRegistry(container: textView, parentViewController: parentViewController)
            session.onPreviewChanged = { [weak self] preview in
                self?.connectPreview(preview)
            }
            textView.onFocusChange = { [weak self, weak textView] in
                self?.tableViews?.isOuterEditorFocused = textView?.isFirstResponder == true
                self?.tableViews?.scheduleUpdate()
                // Animated, so the navigation bar makes room for Done and takes it away in one motion.
                withAnimation(chromeAnimation) { self?.session.commands?.isEditorFocused = textView?.isFirstResponder == true }
            }
            textView.onBackspaceAtStart = { [weak self] in
                guard let self, let action = self.session.preview?.backspace(at: 0) else { return false }
                switch action {
                case .normal: return false
                case .ignore: return true
                case .edit(let edit): self.apply(edit); return true
                }
            }
            textView.onLayout = { [weak self] in
                self?.session.preview?.containerWidthMayHaveChanged()
                self?.tableViews?.layoutDidChange()
                self?.codeCopyButtons?.layoutDidChange()
            }
            textView.onPaste = { [weak self] files in self?.session.paste(files) ?? false }
            textView.onPasteProviders = { [weak self] providers in self?.attachItemProviders(providers, dropLocation: nil) ?? false }
            textView.compactInputAccessory = MarkdownAccessoryView(
                commands: session.commands,
                onCommand: { [weak self] in self?.perform($0) },
                onAttach: { [weak self] in self?.session.commands?.attach(from: $0) }
            )

            // A tap on a checkbox toggles it. The recognizer only begins when the tap lands on a box,
            // and the text view's own tap recognizers wait for it, so the caret does not jump to that line.
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.delegate = self
            textView.addGestureRecognizer(tap)
            for recognizer in textView.gestureRecognizers ?? [] where recognizer !== tap && recognizer is UITapGestureRecognizer {
                recognizer.require(toFail: tap)
            }

            session.attach(
                host: .init(
                    text: { [weak textView] in textView?.text ?? "" },
                    setText: { [weak textView] in textView?.text = $0 },
                    selection: { [weak textView] in textView?.selectedRange ?? NSRange(location: 0, length: 0) },
                    isComposing: { [weak textView] in textView?.markedTextRange != nil },
                    unmarkText: { [weak textView] in textView?.unmarkText() },
                    applyEdit: { [weak self] in self?.replaceText($0) ?? false },
                    undoManager: { [weak textView] in textView?.undoManager },
                    applyFont: { [weak textView] in
                        textView?.font = EditorTheme.proseFont
                        textView?.textColor = EditorTheme.baseColor
                        textView?.backgroundColor = EditorTheme.editorBackground
                    },
                    applyBodyStyle: { [weak self] in self?.applyBodyStyle() },
                    setEditable: { [weak self, weak textView] editable in
                        textView?.isEditable = editable
                        self?.tableViews?.isEditable = editable
                    },
                    focus: { [weak parentViewController] in parentViewController?.focusTextView() },
                    endEditing: { [weak textView] in textView?.endEditing(true) },
                    displayScale: { [weak textView] in
                        let scale = textView?.traitCollection.displayScale ?? 0
                        return scale > 0 ? scale : 2
                    }
                ),
                textLayoutManager: textView.textLayoutManager
            )
            connectPreview(session.preview)
        }

        private func connectPreview(_ preview: LivePreviewController?) {
            connectTableViews(to: preview)
            codeCopyButtons?.connect(to: preview)
            preview?.onNeedsDisplay = { [weak textView] in
                textView?.setNeedsDisplay()
            }
        }

        private func connectTableViews(to preview: LivePreviewController?) {
            tableViews?.connect(
                to: preview,
                apply: { [weak self] in self?.apply($0) },
                placeCaret: { [weak self, weak textView] range in
                    textView?.selectedRange = range
                    self?.session.preview?.selectionChanged(to: range)
                    _ = textView?.becomeFirstResponder()
                }
            )
        }

        func teardown() {
            tableViews?.teardown()
            tableViews = nil
            codeCopyButtons?.teardown()
            codeCopyButtons = nil
            session.detach()
        }

        // MARK: Taps

        /// Where a gesture is, in the text container's coordinates.
        private func containerPoint(for gesture: UIGestureRecognizer) -> CGPoint? {
            guard let textView else { return nil }
            let location = gesture.location(in: textView)
            let inset = textView.textContainerInset
            return CGPoint(x: location.x - inset.left, y: location.y - inset.top)
        }

        private func checklistLine(for gesture: UIGestureRecognizer) -> Int? {
            containerPoint(for: gesture).flatMap { session.preview?.checklistLine(at: $0) }
        }

        private func attachmentID(for gesture: UIGestureRecognizer) -> UUID? {
            containerPoint(for: gesture).flatMap { session.preview?.attachmentID(at: $0) }
        }

        private func linkURL(for gesture: UIGestureRecognizer) -> URL? {
            containerPoint(for: gesture).flatMap { session.preview?.linkURL(at: $0) }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            checklistLine(for: gestureRecognizer) != nil || attachmentID(for: gestureRecognizer) != nil
                || linkURL(for: gestureRecognizer) != nil
                || containerPoint(for: gestureRecognizer).flatMap { session.preview?.elementBoundary(at: $0) } != nil
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let textView else { return }
            if let point = containerPoint(for: gesture), let range = session.preview?.elementBoundary(at: point) {
                textView.selectedRange = range
                session.preview?.selectionChanged(to: range)
                _ = textView.becomeFirstResponder()
                return
            }
            if let url = linkURL(for: gesture) {
                openURL?(url)
                return
            }
            if let id = attachmentID(for: gesture), let attachment = session.catalog.attachment(with: id) {
                session.onOpenAttachment?(attachment)
                return
            }
            guard session.isEditable,
                  let line = checklistLine(for: gesture),
                  let edit = MarkdownEditing.toggleChecklist(in: textView.text, atLine: line, keepingSelection: textView.selectedRange)
            else { return }
            apply(edit)
        }

        // MARK: Formatting

        /// Gives ordinary text the full base font, label color, and line spacing, including what is typed next on an empty note.
        private func applyBodyStyle() {
            guard let textView else { return }
            let attributes = EditorTheme.bodyAttributes
            let length = textView.textStorage.length
            if length > 0 {
                textView.textStorage.beginEditing()
                textView.textStorage.addAttributes(attributes, range: NSRange(location: 0, length: length))
                textView.textStorage.endEditing()
            }
            textView.typingAttributes = attributes
        }

        @discardableResult
        func insertBlock(_ markdown: String) -> Bool {
            session.insertBlock(markdown)
        }

        // MARK: UITextDropDelegate

        func textDroppableView(_ textDroppableView: any UIView & UITextDroppable, proposalForDrop drop: any UITextDropRequest) -> UITextDropProposal {
            let providers = drop.dropSession.items.map(\.itemProvider)
            if session.isEditable, providers.contains(where: MarkdownUITextView.isAttachableItemProvider) {
                let proposal = UITextDropProposal(operation: .copy)
                proposal.dropPerformer = .delegate
                proposal.dropAction = .insert
                return proposal
            }
            return UITextDropProposal(operation: drop.isSameView ? .move : .copy)
        }

        func textDroppableView(_ textDroppableView: any UIView & UITextDroppable, willPerformDrop drop: any UITextDropRequest) {
            guard session.isEditable else { return }
            let providers = drop.dropSession.items.map(\.itemProvider).filter(MarkdownUITextView.isAttachableItemProvider)
            guard !providers.isEmpty else { return }
            let location = drop.dropSession.location(in: textDroppableView)
            _ = attachItemProviders(providers, dropLocation: location)
        }

        private func attachItemProviders(_ providers: [NSItemProvider], dropLocation: CGPoint?) -> Bool {
            guard session.isEditable, !providers.isEmpty else { return false }
            if let dropLocation, let textView {
                // Resign any nested table field so document-level attachment insertion can proceed.
                if session.commands?.isEditingTableCell == true, textView.becomeFirstResponder() {
                    session.commands?.isEditingTableCell = false
                }
                if let position = textView.closestPosition(to: dropLocation) {
                    let offset = textView.offset(from: textView.beginningOfDocument, to: position)
                    let raw = NSRange(location: min(max(offset, 0), (textView.text as NSString).length), length: 0)
                    let target = session.preview?.adjustedSelection(to: raw) ?? raw
                    textView.selectedRange = target
                }
            }
            let targetNoteID = session.note.id
            let descriptors = providers.map { provider -> (provider: NSItemProvider, type: UTType, suggestedName: String?) in
                let registered = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
                let type: UTType
                if let imageType = registered.first(where: { $0.conforms(to: .image) }) {
                    type = imageType
                } else if let dataType = registered.first(where: { $0 != .fileURL && $0.conforms(to: .data) }) {
                    type = dataType
                } else if let itemType = registered.first(where: { $0 != .fileURL }) {
                    type = itemType
                } else {
                    type = .data
                }
                return (provider, type, provider.suggestedName)
            }
            Task { @MainActor [weak self] in
                for item in descriptors {
                    let outcome = await Self.loadItemProvider(item.provider, preferredType: item.type, suggestedName: item.suggestedName)
                    guard let self, self.session.note.id == targetNoteID else { return }
                    switch outcome {
                    case .success(let file):
                        _ = self.session.paste([file])
                    case .failure(let error):
                        self.session.onSaveError?(error.localizedDescription)
                    }
                }
            }
            return true
        }

        private static func loadItemProvider(
            _ provider: NSItemProvider,
            preferredType: UTType,
            suggestedName: String?
        ) async -> Result<PastedFile, AttachmentError> {
            let fileOutcome: Result<PastedFile, AttachmentError> = await withCheckedContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: preferredType.identifier) { url, error in
                    guard error == nil, let url else {
                        continuation.resume(returning: .failure(.unreadable))
                        return
                    }
                    let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
                    if values?.isDirectory == true {
                        continuation.resume(returning: .failure(.unreadable))
                        return
                    }
                    if let size = values?.fileSize, size > AttachmentLimits.maxFileBytes * 2 {
                        continuation.resume(returning: .failure(.tooLarge))
                        return
                    }
                    // Copy bytes synchronously before returning, because the provider deletes `url` after this closure.
                    guard let data = try? Data(contentsOf: url) else {
                        continuation.resume(returning: .failure(.unreadable))
                        return
                    }
                    let resolvedType = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? preferredType
                    let fallbackExt = resolvedType.preferredFilenameExtension ?? "bin"
                    let baseName = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? url.lastPathComponent
                    let fileName = baseName.isEmpty ? "Attachment.\(fallbackExt)" : baseName
                    continuation.resume(returning: .success(PastedFile(data: data, fileName: fileName, type: resolvedType)))
                }
            }
            if case .success = fileOutcome { return fileOutcome }
            if case .failure(.tooLarge) = fileOutcome { return fileOutcome }

            return await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(forTypeIdentifier: preferredType.identifier) { data, error in
                    guard error == nil, let data else {
                        continuation.resume(returning: .failure(.unreadable))
                        return
                    }
                    if data.count > AttachmentLimits.maxFileBytes * 2 {
                        continuation.resume(returning: .failure(.tooLarge))
                        return
                    }
                    let ext = preferredType.preferredFilenameExtension ?? "bin"
                    let name: String
                    if let suggestedName, !suggestedName.isEmpty {
                        name = (suggestedName as NSString).pathExtension.isEmpty ? "\(suggestedName).\(ext)" : suggestedName
                    } else {
                        name = preferredType.conforms(to: .image) ? "Pasted Image.\(ext)" : "Attachment.\(ext)"
                    }
                    continuation.resume(returning: .success(PastedFile(data: data, fileName: name, type: preferredType)))
                }
            }
        }

        func perform(_ command: MarkdownCommand) {
            guard session.perform(command) else { return }
            _ = textView?.becomeFirstResponder()
        }

        private func apply(_ edit: TextEdit) { session.apply(edit) }

        /// Use native text input for undo registration, rather than replacing the whole document.
        private func replaceText(_ edit: TextEdit) -> Bool {
            guard let textView,
                  let start = textView.position(from: textView.beginningOfDocument, offset: edit.range.location),
                  let end = textView.position(from: start, offset: edit.range.length),
                  let range = textView.textRange(from: start, to: end) else { return false }
            let attributes = EditorTheme.bodyAttributes
            if textView.text(in: range) != edit.replacement {
                textView.typingAttributes = attributes
                textView.replace(range, withText: edit.replacement)
                let inserted = NSRange(location: edit.range.location, length: (edit.replacement as NSString).length)
                if inserted.length > 0, NSMaxRange(inserted) <= textView.textStorage.length {
                    textView.textStorage.beginEditing()
                    textView.textStorage.addAttributes(attributes, range: inserted)
                    textView.textStorage.endEditing()
                }
            }
            textView.selectedRange = edit.selection
            textView.typingAttributes = attributes
            return true
        }

        // MARK: UITextViewDelegate

        /// Return continues a list or checklist, and ends it on an empty item. Code blocks and text being
        /// composed (Japanese, Chinese, and so on) keep the default behavior.
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard !session.isApplyingEdit else { return true }
            if text == " ", let id = session.preview?.attachmentID(in: range),
               let attachment = session.catalog.attachment(with: id) {
                session.onOpenAttachment?(attachment)
                return false
            }
            if text == "\t", textView.markedTextRange == nil,
               let edit = MarkdownEditing.indentList(in: textView.text, selection: textView.selectedRange, outdent: false) {
                apply(edit)
                return false
            }
            // At the end of a table, typing goes on the line after the table.
            if range.length == 0, textView.markedTextRange == nil, let edit = session.preview?.redirectedInsert(text, at: range) {
                apply(edit)
                return false
            }
            // Only single composed-character deletions route through preview backspace/deleteForward so
            // word/line deletions (e.g. Option+Backspace) retain native UIKit behavior.
            if text.isEmpty, range.length > 0, textView.selectedRange.length == 0, textView.markedTextRange == nil {
                let source = textView.text as NSString
                let isSingleGrapheme = range.location < source.length
                    && range.length == source.rangeOfComposedCharacterSequence(at: range.location).length
                if isSingleGrapheme {
                    let isBackward = NSMaxRange(range) == textView.selectedRange.location
                    if let action = isBackward
                        ? session.preview?.backspace(at: NSMaxRange(range))
                        : session.preview?.deleteForward(at: range.location) {
                        switch action {
                        case .normal: break
                        case .ignore: return false
                        case .edit(let edit):
                            apply(edit)
                            return false
                        }
                    }
                }
            }
            guard text == "\n", range.length == 0, textView.markedTextRange == nil,
                  session.preview?.isInCodeBlock(range.location) != true,
                  let edit = MarkdownEditing.returnKeyEdit(in: textView.text, selection: range)
            else { return true }
            apply(edit)
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            session.textDidChange()
            (textView as? MarkdownUITextView)?.scheduleCaretReveal()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !session.isApplyingEdit, textView.markedTextRange == nil else { return }
            (textView as? MarkdownUITextView)?.scheduleCaretReveal()
            // The caret never rests inside Markdown that is drawn as a checkbox or a table.
            session.handleSelectionChange { textView.selectedRange = $0 }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            session.flushSave()
        }
    }
}

#else

// MARK: - macOS

/// A text view that passes clicks on a checklist box to the editor before it moves the caret.
final class MarkdownNSTextView: NSTextView {
    var onCheckboxClick: ((CGPoint) -> Bool)?
    /// Called with pasted or dropped pictures. Returns false when nothing took them, so the text view pastes normally.
    var onPaste: (([PastedFile]) -> Bool)?
    /// Called with local file URLs copied from Finder, read asynchronously off the main thread.
    var onPasteURLs: (([URL]) -> Bool)?
    /// Called with local file URLs dropped onto the editor.
    var onDropURLs: (([URL]) -> Bool)?
    /// Called with promised files dropped from apps like Photos.
    var onDropFilePromises: (([NSFilePromiseReceiver]) -> Bool)?
    /// Moves the caret to the drop character offset before inserting dropped attachments.
    var onDropAtLocation: ((Int) -> Void)?
    /// Called after every layout, so the editor can notice a change of width (a resized window).
    var onLayout: (() -> Void)?
    /// Called when the text view gains or loses the keyboard.
    var onFocusChange: (() -> Void)?
    private var isRepairingViewport = false

    static let imagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png,
        NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.heic.identifier),
        NSPasteboard.PasteboardType(UTType.gif.identifier),
        .tiff
    ]

    func registerAttachmentDragTypes() {
        let promiseTypes = NSFilePromiseReceiver.readableDraggedTypes.map(NSPasteboard.PasteboardType.init(_:))
        let existing = registeredDraggedTypes
        let combined = existing + ([.fileURL] + Self.imagePasteboardTypes + promiseTypes).filter { !existing.contains($0) }
        registerForDraggedTypes(combined)
    }

    override func layout() {
        super.layout()
        repairCollapsedViewportIfNeeded()
        onLayout?()
    }

    /// Workaround for AppKit. After a native Return, a plain TextKit 2 `NSTextView` leaves `viewportRange` empty until
    /// the next layout, and on the Mac the insertion indicator can stay hidden after Return at the end of a heading or
    /// code block. Laying out the viewport again and restarting the indicator brings it back.
    private func repairCollapsedViewportIfNeeded() {
        guard !isRepairingViewport,
              !visibleRect.isEmpty,
              let layoutManager = textLayoutManager,
              !layoutManager.documentRange.isEmpty,
              layoutManager.textViewportLayoutController.viewportRange?.isEmpty == true else { return }
        isRepairingViewport = true
        defer { isRepairingViewport = false }
        layoutManager.textViewportLayoutController.layoutViewport()
        updateInsertionPointStateAndRestartTimer(true)
    }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        onFocusChange?()
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        onFocusChange?()
        return result
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let board = NSPasteboard.general
        // Finder puts both file URLs and the filename string on the pasteboard; prefer file URLs so pasting a file
        // attaches it instead of inserting its filename as text, and read file bytes asynchronously off the main thread.
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty, onPasteURLs?(urls) == true {
            return
        }
        // Text wins when the clipboard holds both text and an image, as when copying from a web page.
        if board.string(forType: .string) == nil, let files = Self.pastedImages(), !files.isEmpty,
           onPaste?(files) == true { return }
        super.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)) {
            guard isEditable else { return false }
            let board = NSPasteboard.general
            if onPasteURLs != nil, board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
                return true
            }
            if onPaste != nil, board.string(forType: .string) == nil, board.availableType(from: Self.imagePasteboardTypes) != nil {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    private static func canAttachDrag(_ board: NSPasteboard) -> Bool {
        if board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) { return true }
        if board.canReadObject(forClasses: [NSFilePromiseReceiver.self], options: nil) { return true }
        if board.string(forType: .string) == nil, board.availableType(from: imagePasteboardTypes) != nil { return true }
        return false
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isEditable, Self.canAttachDrag(sender.draggingPasteboard) {
            _ = super.draggingEntered(sender)
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        if isEditable, Self.canAttachDrag(sender.draggingPasteboard) {
            _ = super.draggingUpdated(sender)
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if isEditable, Self.canAttachDrag(sender.draggingPasteboard) {
            return true
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isEditable else { return super.performDragOperation(sender) }
        let board = sender.draggingPasteboard
        guard Self.canAttachDrag(board) else { return super.performDragOperation(sender) }

        let dropPoint = convert(sender.draggingLocation, from: nil)
        let insertionIndex = characterIndexForInsertion(at: dropPoint)
        onDropAtLocation?(insertionIndex)

        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty, onDropURLs?(urls) == true {
            return true
        }
        if let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promises.isEmpty, onDropFilePromises?(promises) == true {
            return true
        }
        if board.string(forType: .string) == nil,
           let files = Self.pastedImages(from: board), !files.isEmpty,
           onPaste?(files) == true {
            return true
        }
        return super.performDragOperation(sender)
    }

    private static func pastedImages(from board: NSPasteboard = .general) -> [PastedFile]? {
        for type in imagePasteboardTypes {
            guard let data = board.data(forType: type) else { continue }
            if type == .png { return [PastedFile(data: data, fileName: "Pasted Image.png", type: .png)] }
            if type.rawValue == UTType.jpeg.identifier { return [PastedFile(data: data, fileName: "Pasted Image.jpg", type: .jpeg)] }
            if type.rawValue == UTType.heic.identifier { return [PastedFile(data: data, fileName: "Pasted Image.heic", type: .heic)] }
            if type.rawValue == UTType.gif.identifier { return [PastedFile(data: data, fileName: "Pasted Image.gif", type: .gif)] }
            // A screenshot or a copied picture often arrives as TIFF. PNG is smaller and understood everywhere.
            if let bitmap = NSBitmapImageRep(data: data), let png = bitmap.representation(using: .png, properties: [:]) {
                return [PastedFile(data: png, fileName: "Pasted Image.png", type: .png)]
            }
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        if onCheckboxClick?(convert(event.locationInWindow, from: nil)) == true { return }
        super.mouseDown(with: event)
    }
}

private struct NoteTextView: NSViewRepresentable {
    let note: Note
    let noteBody: String
    let isEditable: Bool
    let attachmentDigest: Int
    let appearanceRevision: Int
    let rendersMarkdown: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    let onSaveError: (String) -> Void
    var initialSelection: Int?
    var commands: EditorCommands?
    var onOpenAttachment: ((RemarksCore.Attachment) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(note: note, commands: commands, rendersMarkdown: rendersMarkdown) }

    func makeNSView(context: Context) -> NSScrollView {
        // The same setup `NSTextView.scrollableTextView()` does, but with our own subclass.
        let textView = MarkdownNSTextView(usingTextLayoutManager: true)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.documentView = textView
        textView.font = EditorTheme.proseFont
        textView.textColor = EditorTheme.baseColor
        textView.backgroundColor = EditorTheme.editorBackground
        textView.typingAttributes = EditorTheme.bodyAttributes
        textView.defaultParagraphStyle = EditorTheme.bodyParagraphStyle
        textView.isRichText = false
        textView.isEditable = isEditable
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 16, height: 12)
        // Smart punctuation would turn typed quotes and dashes into characters that break Markdown and code.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.delegate = context.coordinator
        textView.registerAttachmentDragTypes()
        context.coordinator.session.onSaveError = onSaveError
        context.coordinator.attach(to: textView, scrollView: scrollView)
        commands?.handler = { [weak coordinator = context.coordinator] in coordinator?.perform($0) }
        commands?.insert = { [weak coordinator = context.coordinator] in coordinator?.insertBlock($0) ?? false }
        if let initialSelection {
            textView.setSelectedRange(NSRange(location: min(initialSelection, textView.string.utf16.count), length: 0))
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.openURL = openURL
        let session = context.coordinator.session
        session.onSaveError = onSaveError
        session.setRendersMarkdown(rendersMarkdown)
        session.update(note: note)
        session.onOpenAttachment = onOpenAttachment
        session.applyAppearance(revision: appearanceRevision, colorScheme: colorScheme)
        session.refreshAttachmentsIfChanged()
        session.scenePhaseChanged(to: scenePhase)
        commands?.handler = { [weak coordinator = context.coordinator] in coordinator?.perform($0) }
        commands?.insert = { [weak coordinator = context.coordinator] in coordinator?.insertBlock($0) ?? false }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height, width.isFinite, height.isFinite else { return nil }
        // A scrolling editor fills its proposed viewport; its document never sets the column’s ideal height.
        return CGSize(width: width, height: height)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let session: EditorSession
        /// Opens a link that was tapped or clicked, the way the rest of the app does.
        var openURL: OpenURLAction?
        private weak var textView: MarkdownNSTextView?
        private var tableViews: TableViewRegistry?
        private var codeCopyButtons: CodeCopyButtonRegistry?
        private var scrollObserverTask: Task<Void, Never>?
        private let filePromiseQueue: OperationQueue = {
            let queue = OperationQueue()
            queue.name = "Remarks.FilePromiseQueue"
            queue.maxConcurrentOperationCount = 1
            return queue
        }()

        init(note: Note, commands: EditorCommands?, rendersMarkdown: Bool) {
            session = EditorSession(note: note, commands: commands, rendersMarkdown: rendersMarkdown)
        }

        deinit {
            scrollObserverTask?.cancel()
        }

        func attach(to textView: MarkdownNSTextView, scrollView: NSScrollView) {
            self.textView = textView
            tableViews = TableViewRegistry(container: textView)
            tableViews?.onCellFocusChanged = { [weak commands = session.commands] focused in
                commands?.isEditingTableCell = focused
            }
            codeCopyButtons = CodeCopyButtonRegistry(container: textView)
            session.onPreviewChanged = { [weak self] preview in
                self?.connectPreview(preview)
            }
            textView.onFocusChange = { [weak self, weak textView] in
                let isFocused = textView != nil && textView?.window?.firstResponder === textView
                self?.tableViews?.isOuterEditorFocused = isFocused
                self?.tableViews?.scheduleUpdate()
            }
            textView.onLayout = { [weak self] in
                self?.session.preview?.containerWidthMayHaveChanged()
                self?.tableViews?.layoutDidChange()
                self?.codeCopyButtons?.layoutDidChange()
            }
            textView.onPaste = { [weak self] files in self?.session.paste(files) ?? false }
            textView.onPasteURLs = { [weak self] urls in self?.session.paste(fileURLs: urls) ?? false }
            textView.onDropURLs = { [weak self] urls in self?.session.paste(fileURLs: urls) ?? false }
            textView.onDropFilePromises = { [weak self] promises in self?.receiveFilePromises(promises) ?? false }
            textView.onDropAtLocation = { [weak self, weak textView] rawLocation in
                guard let self, let textView else { return }
                if self.session.commands?.isEditingTableCell == true,
                   textView.window?.makeFirstResponder(textView) == true {
                    self.session.commands?.isEditingTableCell = false
                }
                let length = textView.string.utf16.count
                let clamped = rawLocation == NSNotFound
                    ? textView.selectedRange().location
                    : min(max(rawLocation, 0), length)
                let raw = NSRange(location: clamped, length: 0)
                let target = self.session.preview?.adjustedSelection(to: raw) ?? raw
                textView.setSelectedRange(target)
            }
            textView.onCheckboxClick = { [weak self] point in self?.handleClick(at: point) ?? false }

            // Observe clip-view scrolling so newly visible tables and code blocks are positioned as they scroll into view.
            let clipView = scrollView.contentView
            scrollObserverTask?.cancel()
            scrollObserverTask = Task { @MainActor [weak self, weak clipView] in
                guard let clipView else { return }
                for await _ in NotificationCenter.default.notifications(named: NSView.boundsDidChangeNotification, object: clipView) {
                    guard !Task.isCancelled else { return }
                    if self?.session.preview?.hasTables == true {
                        self?.tableViews?.scheduleUpdate()
                    }
                    if self?.session.preview?.hasCodeBlocks == true {
                        self?.codeCopyButtons?.scheduleUpdate()
                    }
                }
            }

            session.attach(
                host: .init(
                    text: { [weak textView] in textView?.string ?? "" },
                    setText: { [weak textView] in textView?.string = $0 },
                    selection: { [weak textView] in textView?.selectedRange() ?? NSRange(location: 0, length: 0) },
                    isComposing: { [weak textView] in textView?.hasMarkedText() ?? false },
                    unmarkText: { [weak textView] in textView?.unmarkText() },
                    applyEdit: { [weak self] in self?.replaceText($0) ?? false },
                    undoManager: { [weak textView] in textView?.undoManager },
                    applyFont: { [weak textView] in
                        textView?.font = EditorTheme.proseFont
                        textView?.textColor = EditorTheme.baseColor
                        textView?.backgroundColor = EditorTheme.editorBackground
                    },
                    applyBodyStyle: { [weak self] in self?.applyBodyStyle() },
                    setEditable: { [weak self, weak textView] editable in
                        textView?.isEditable = editable
                        self?.tableViews?.isEditable = editable
                    },
                    focus: { [weak textView] in Task { @MainActor in textView?.window?.makeFirstResponder(textView) } },
                    displayScale: { [weak textView] in
                        let scale = textView?.window?.backingScaleFactor ?? 0
                        return scale > 0 ? scale : 2
                    }
                ),
                textLayoutManager: textView.textLayoutManager
            )
            connectPreview(session.preview)
        }

        private func connectPreview(_ preview: LivePreviewController?) {
            connectTableViews(to: preview)
            codeCopyButtons?.connect(to: preview)
            preview?.onNeedsDisplay = { [weak textView] in
                guard let textView else { return }
                textView.setNeedsDisplay(textView.visibleRect)
            }
        }

        private func connectTableViews(to preview: LivePreviewController?) {
            tableViews?.connect(
                to: preview,
                apply: { [weak self] in self?.apply($0) },
                placeCaret: { [weak textView] range in
                    textView?.setSelectedRange(range)
                    textView?.window?.makeFirstResponder(textView)
                }
            )
        }

        func teardown() {
            scrollObserverTask?.cancel()
            scrollObserverTask = nil
            tableViews?.teardown()
            tableViews = nil
            codeCopyButtons?.teardown()
            codeCopyButtons = nil
            session.detach()
        }

        /// Gives ordinary text the full base font, label color, and line spacing, including what is typed next on an empty note.
        private func applyBodyStyle() {
            guard let textView else { return }
            let attributes = EditorTheme.bodyAttributes
            textView.defaultParagraphStyle = EditorTheme.bodyParagraphStyle
            if let storage = textView.textStorage, storage.length > 0 {
                storage.beginEditing()
                storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
                storage.endEditing()
            }
            textView.typingAttributes = attributes
        }

        // MARK: Clicks

        /// A click on a checkbox toggles it, and a click on a link or an attachment opens it. Returns true when the click was
        /// one of those, so the caret does not move to that line.
        private func handleClick(at location: CGPoint) -> Bool {
            guard let textView else { return false }
            let origin = textView.textContainerOrigin
            let point = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
            if let range = session.preview?.elementBoundary(at: point) {
                textView.setSelectedRange(range)
                session.preview?.selectionChanged(to: range)
                textView.window?.makeFirstResponder(textView)
                return true
            }
            if let url = session.preview?.linkURL(at: point) {
                openURL?(url)
                return true
            }
            if let id = session.preview?.attachmentID(at: point), let attachment = session.catalog.attachment(with: id) {
                session.onOpenAttachment?(attachment)
                return true
            }
            guard session.isEditable,
                  let line = session.preview?.checklistLine(at: point),
                  let edit = MarkdownEditing.toggleChecklist(in: textView.string, atLine: line, keepingSelection: textView.selectedRange())
            else { return false }
            apply(edit)
            return true
        }

        // MARK: Formatting

        func perform(_ command: MarkdownCommand) {
            guard session.perform(command) else { return }
            textView?.window?.makeFirstResponder(textView)
        }

        @discardableResult
        func insertBlock(_ markdown: String) -> Bool {
            session.insertBlock(markdown)
        }

        private func receiveFilePromises(_ promises: [NSFilePromiseReceiver]) -> Bool {
            guard session.isEditable, !promises.isEmpty else { return false }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("RemarksDrop-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                session.onSaveError?(error.localizedDescription)
                return false
            }
            let targetNoteID = session.note.id
            // The promised files arrive on `filePromiseQueue`, one callback each; the last one removes the folder.
            let remaining = OSAllocatedUnfairLock(initialState: promises.count)
            for promise in promises {
                promise.receivePromisedFiles(atDestination: directory, options: [:], operationQueue: filePromiseQueue) { [weak self] url, error in
                    let outcome: Result<PastedFile, AttachmentError>
                    if error != nil {
                        outcome = .failure(.unreadable)
                    } else {
                        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentTypeKey])
                        if values?.isDirectory == true {
                            outcome = .failure(.unreadable)
                        } else if let size = values?.fileSize, size > AttachmentLimits.maxFileBytes * 2 {
                            outcome = .failure(.tooLarge)
                        } else if let data = try? Data(contentsOf: url) {
                            let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
                            outcome = .success(PastedFile(data: data, fileName: url.lastPathComponent, type: type))
                        } else {
                            outcome = .failure(.unreadable)
                        }
                    }
                    try? FileManager.default.removeItem(at: url)
                    if remaining.withLock({ count -> Bool in count -= 1; return count == 0 }) {
                        try? FileManager.default.removeItem(at: directory)
                    }
                    Task { @MainActor [weak self] in
                        guard let self, self.session.note.id == targetNoteID else { return }
                        switch outcome {
                        case .success(let file):
                            _ = self.session.paste([file])
                        case .failure(let error):
                            self.session.onSaveError?(error.localizedDescription)
                        }
                    }
                }
            }
            return true
        }

        private func apply(_ edit: TextEdit) { session.apply(edit) }

        private func replaceText(_ edit: TextEdit) -> Bool {
            guard let textView, let storage = textView.textStorage else { return false }
            let attributes = EditorTheme.bodyAttributes
            if (textView.string as NSString).substring(with: edit.range) != edit.replacement {
                textView.breakUndoCoalescing()
                guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return false }
                let attributed = NSAttributedString(string: edit.replacement, attributes: attributes)
                storage.replaceCharacters(in: edit.range, with: attributed)
                textView.didChangeText()
                textView.breakUndoCoalescing()
            }
            textView.setSelectedRange(edit.selection)
            textView.typingAttributes = attributes
            return true
        }

        // MARK: NSTextViewDelegate

        /// Return continues a list or checklist, and ends it on an empty item. Code blocks and text being
        /// composed keep the default behavior.
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if !textView.hasMarkedText(),
               commandSelector == #selector(NSResponder.insertTab(_:)) || commandSelector == #selector(NSResponder.insertBacktab(_:)),
               let edit = MarkdownEditing.indentList(in: textView.string, selection: textView.selectedRange(),
                                                      outdent: commandSelector == #selector(NSResponder.insertBacktab(_:))) {
                apply(edit)
                return true
            }
            // At the end of a table, Return starts a line after the table.
            if commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText(),
               let edit = session.preview?.redirectedInsert("\n", at: textView.selectedRange()) {
                apply(edit)
                return true
            }
            let isBackward = commandSelector == #selector(NSResponder.deleteBackward(_:))
            if isBackward || commandSelector == #selector(NSResponder.deleteForward(_:)), !textView.hasMarkedText(),
               textView.selectedRange().length == 0,
               let action = isBackward
                ? session.preview?.backspace(at: textView.selectedRange().location)
                : session.preview?.deleteForward(at: textView.selectedRange().location) {
                switch action {
                case .normal: break
                case .ignore: return true
                case .edit(let edit):
                    apply(edit)
                    return true
                }
            }
            guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText() else { return false }
            let selection = textView.selectedRange()
            guard session.preview?.isInCodeBlock(selection.location) != true,
                  let edit = MarkdownEditing.returnKeyEdit(in: textView.string, selection: selection)
            else { return false }
            apply(edit)
            return true
        }

        /// At the end of a table, typing goes on the line after the table.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString text: String?) -> Bool {
            guard !session.isApplyingEdit else { return true }
            if text == " ", let id = session.preview?.attachmentID(in: range),
               let attachment = session.catalog.attachment(with: id) {
                session.onOpenAttachment?(attachment)
                return false
            }
            guard let text, range.length == 0, !textView.hasMarkedText(),
                  let edit = session.preview?.redirectedInsert(text, at: range) else { return true }
            apply(edit)
            return false
        }

        func textDidChange(_ notification: Notification) {
            session.textDidChange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // The caret never rests inside Markdown that is drawn as a checkbox or a table.
            session.handleSelectionChange { textView.setSelectedRange($0) }
        }

        func textDidEndEditing(_ notification: Notification) {
            session.flushSave()
        }
    }
}

#endif

#Preview("Editor") {
    let container = previewContainer()
    let note = Note(body: """
    # Project notes

    Some prose with **bold**, _italic_, ~~strike~~, `inline code`, and a [link](https://example.com).

    ```swift
    // Fetch a note
    func note(id: Int) async throws -> Note {
        let (data, _) = try await URLSession.shared.data(from: url)

        return try JSONDecoder().decode(Note.self, from: data)
    }
    ```

    ## Next
    - [ ] try the keyboard bar
    - [x] write the spec
    - plain bullet

    > a quote
    """)
    container.mainContext.insert(note)
    return NoteEditor(note: note).modelContainer(container)
}

#Preview("Reading a code block") {
    codeBlockPreview(editing: false)
}

#Preview("Editing in a code block") {
    codeBlockPreview(editing: true)
}

/// The same note twice, so the card can be compared with the cursor outside and inside it.
@MainActor
private func codeBlockPreview(editing: Bool) -> some View {
    let container = previewContainer()
    let body = """
    # Project notes

    ```swift
    // Fetch a note
    func note(id: Int) async throws -> Note {
        let (data, _) = try await URLSession.shared.data(from: url)

        return try JSONDecoder().decode(Note.self, from: data)
    }
    ```

    After the code.
    """
    let note = Note(body: body)
    container.mainContext.insert(note)
    // Inside the block, so its fences show.
    let caret = (body as NSString).range(of: "func note").location
    return NoteEditor(note: note, initialSelection: editing ? caret : nil).modelContainer(container)
}

/// An empty in-memory store for the previews above.
@MainActor
private func previewContainer() -> ModelContainer {
    do {
        return try NotesStore.makeContainer(inMemory: true)
    } catch {
        fatalError("in-memory container failed: \(error)")
    }
}

/// A code block with blank lines at its start, middle (two in a row), and end, to check spacing in both states.
@MainActor
private func blankLinesPreview(editing: Bool) -> some View {
    let container = previewContainer()
    let body = "Before\n\n```swift\n\nlet a = 1\n\n\nlet b = 2\n\n```\n\nAfter"
    let note = Note(body: body)
    container.mainContext.insert(note)
    let caret = (body as NSString).range(of: "let a").location
    return NoteEditor(note: note, initialSelection: editing ? caret : nil).modelContainer(container)
}

#Preview("Blank lines, reading") { blankLinesPreview(editing: false) }
#Preview("Blank lines, editing") { blankLinesPreview(editing: true) }

/// Typing a block: the fence is open and the caret sits on a new empty last line.
@MainActor
private func typingBlockPreview(body: String) -> some View {
    let container = previewContainer()
    let note = Note(body: body)
    container.mainContext.insert(note)
    return NoteEditor(note: note, initialSelection: (body as NSString).length).modelContainer(container)
}

#Preview("Typing: open fence + Return") { typingBlockPreview(body: "Before\n\n```swift\n") }
#Preview("Typing: code line + Return") { typingBlockPreview(body: "Before\n\n```swift\nlet a = 1\n") }
#Preview("Typing: second line has a character") { typingBlockPreview(body: "Before\n\n```swift\nlet a = 1\nx") }

/// A block written right against its neighboring text, with no blank lines, to check the spacing around the card.
@MainActor
private func tightBlockPreview(editing: Bool) -> some View {
    let container = previewContainer()
    let body = "First line of text\n```swift\nlet a = 1\n```\nLast line of text"
    let note = Note(body: body)
    container.mainContext.insert(note)
    let caret = (body as NSString).range(of: "let a").location
    return NoteEditor(note: note, initialSelection: editing ? caret : nil).modelContainer(container)
}

#Preview("Tight block, reading") { tightBlockPreview(editing: false) }
#Preview("Tight block, editing") { tightBlockPreview(editing: true) }

// Typing comparisons: each pair differs by one typed character, with the caret at the end.
#Preview("Shift A1: below a block, empty line") { typingBlockPreview(body: "First\n```swift\nlet a = 1\n```\n") }
#Preview("Shift A2: below a block, typed x") { typingBlockPreview(body: "First\n```swift\nlet a = 1\n```\nx") }
#Preview("Shift B1: unclosed, last line") { typingBlockPreview(body: "First\n```swift\nlet a = 1") }
#Preview("Shift B2: unclosed, after Return") { typingBlockPreview(body: "First\n```swift\nlet a = 1\n") }

#Preview("Attachments") {
    let container = previewContainer()
    let context = container.mainContext
    let note = Library(context: context).createNote()

    // A generated picture and a file, added the same way the app adds them.
    let store = AttachmentStore(context: context)
    let pictureData = previewPicture(width: 800, height: 500)
    let picture = try? store.add(data: pictureData, fileName: "Beach.png", typeIdentifier: "public.png", to: note)
    let file = try? store.add(data: Data(count: 2_400_000), fileName: "Quarterly plan.pdf", typeIdentifier: "com.adobe.pdf", to: note)

    note.setBody("""
    # Trip notes

    Photos from the first day:
    \(picture.map { AttachmentStore.markdown(for: $0) } ?? "")
    The plan is attached:
    \(file.map { AttachmentStore.markdown(for: $0) } ?? "")
    [Gone.pdf](attachment://\(UUID().uuidString))

    Back to normal text.
    """)
    return NoteEditor(note: note).modelContainer(container)
}

/// A teal-to-indigo gradient as PNG data, for the preview above.
private func previewPicture(width: Int, height: Int) -> Data {
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return Data() }
    let colors = [CGColor(red: 0.2, green: 0.7, blue: 0.7, alpha: 1), CGColor(red: 0.3, green: 0.2, blue: 0.8, alpha: 1)] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
    }
    let output = NSMutableData()
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(output as CFMutableData, "public.png" as CFString, 1, nil)
    else { return Data() }
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

#Preview("Table, and a caret below an attachment") {
    let container = previewContainer()
    let context = container.mainContext
    let note = Library(context: context).createNote()
    let file = try? AttachmentStore(context: context).add(data: Data(count: 5_000), fileName: "CV.pdf", typeIdentifier: "com.adobe.pdf", to: note)

    let body = """
    # Groceries

    | Item   | Qty | Note      |
    | ------ | --- | --------- |
    | Apples | 3   | **fresh** |
    | Milk   | 1   |           |

    \(file.map { AttachmentStore.markdown(for: $0) } ?? "")

    """
    note.setBody(body)
    // The caret is on the empty line after the attachment, so the attachment line must show as a chip.
    return NoteEditor(note: note, initialSelection: (body as NSString).length).modelContainer(container)
}

#Preview("Bullets, quote, rule, link, wide table") {
    let container = previewContainer()
    let note = Note(body: """
    # Polish

    - First bullet
    - Second bullet with a [link](https://example.com)
    * Star bullet

    > A quote that
    > runs over two lines

    ---

    | Name | Quantity | Price per unit | Where it is stored | Notes |
    | ---- | -------- | -------------- | ------------------ | ----- |
    | Apples | 3 | 1.20 | Fridge, top shelf | fresh |

    Back to text.
    """)
    container.mainContext.insert(note)
    return NoteEditor(note: note).modelContainer(container)
}
