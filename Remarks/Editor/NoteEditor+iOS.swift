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

#if canImport(UIKit)


// MARK: - iOS and iPadOS

/// Adds hardware-keyboard shortcuts for the formatting commands.
final class MarkdownUITextView: UITextView {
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

    private enum ShortcutAction {
        case format(MarkdownCommand)
        case outdent
    }

    // The titles show in the shortcut list that appears when the Command key is held down.
    private static let shortcuts: [(title: LocalizedStringResource, input: String, flags: UIKeyModifierFlags, action: ShortcutAction)] = [
        ("Bold", "b", .command, .format(.bold)),
        ("Italic", "i", .command, .format(.italic)),
        ("Inline Code", "e", .command, .format(.inlineCode)),
        ("Link", "k", .command, .format(.link)),
        ("Code Block", "c", [.command, .alternate], .format(.codeBlock)),
        ("Outdent List", "\t", .shift, .outdent),
    ]

    override var keyCommands: [UIKeyCommand]? {
        guard isEditable else { return super.keyCommands }
        let own = Self.shortcuts.map { shortcut in
            let command = UIKeyCommand(
                title: String(localized: shortcut.title),
                action: #selector(handleShortcut(_:)),
                input: shortcut.input,
                modifierFlags: shortcut.flags
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + own
    }

    @objc private func handleShortcut(_ sender: UIKeyCommand) {
        guard isEditable else { return }
        guard let shortcut = Self.shortcuts.first(where: {
            $0.input == sender.input && $0.flags == sender.modifierFlags
        }) else { return }
        switch shortcut.action {
        case .format(let command): onCommand?(command)
        case .outdent: onOutdent?()
        }
    }
}

struct NoteTextView: UIViewControllerRepresentable {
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
                    if let size = values?.fileSize, size > AttachmentLimits.maxSourceBytes {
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
                    if data.count > AttachmentLimits.maxSourceBytes {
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


#endif
