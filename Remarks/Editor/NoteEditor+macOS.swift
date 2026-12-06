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

#if os(macOS)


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

struct NoteTextView: NSViewRepresentable {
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
                        } else if let size = values?.fileSize, size > AttachmentLimits.maxSourceBytes {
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
