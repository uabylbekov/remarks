import SwiftUI
import RemarksCore

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Places a SwiftUI `CodeCopyButton` in the top-right corner of each visible fenced code block card
/// and keeps its frame synchronized with TextKit 2 layout without altering the Markdown storage.
@MainActor
final class CodeCopyButtonRegistry {
    #if canImport(UIKit)
    private typealias Host = UIHostingController<CodeCopyButton>
    #else
    private typealias Host = NSHostingView<CodeCopyButton>
    #endif

    private struct Placed {
        let host: Host
        var frame: CGRect
        var isEmpty: Bool
        var side: CGFloat
        var isCopied: Bool
        var resetTask: Task<Void, Never>?
    }

    private weak var container: OverlayContainer?
    #if canImport(UIKit)
    private weak var parentViewController: UIViewController?
    #endif
    private weak var preview: LivePreviewController?
    private let origin: () -> CGPoint
    private let copyToPasteboard: (String) -> Void
    private var placed: [UUID: Placed] = [:]
    private var updateScheduled = false

    #if canImport(UIKit)
    init(
        container: OverlayContainer,
        parentViewController: UIViewController? = nil,
        copyToPasteboard: @escaping (String) -> Void = { UIPasteboard.general.string = $0 }
    ) {
        self.container = container
        self.parentViewController = parentViewController
        self.copyToPasteboard = copyToPasteboard
        self.origin = { [weak container] in
            guard let view = container as? UITextView else { return .zero }
            return CGPoint(x: view.textContainerInset.left, y: view.textContainerInset.top)
        }
    }
    #else
    init(
        container: OverlayContainer,
        copyToPasteboard: @escaping (String) -> Void = { text in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
    ) {
        self.container = container
        self.copyToPasteboard = copyToPasteboard
        self.origin = { [weak container] in
            (container as? NSTextView)?.textContainerOrigin ?? .zero
        }
    }
    #endif

    func teardown() {
        resetButtons()
        preview = nil
    }

    func connect(to preview: LivePreviewController?) {
        resetButtons()
        self.preview = preview
        preview?.onCodeBlocksChanged = { [weak self] in self?.scheduleUpdate() }
        scheduleUpdate()
    }

    func layoutDidChange() {
        guard !placed.isEmpty || preview?.hasCodeBlocks == true else { return }
        update()
    }

    func scheduleUpdate() {
        guard !updateScheduled else { return }
        updateScheduled = true
        Task { @MainActor [weak self] in
            self?.updateScheduled = false
            self?.preview?.ensureViewportLayoutForOverlays()
            self?.update()
        }
    }

    private func resetButtons() {
        for entry in placed.values {
            entry.resetTask?.cancel()
            remove(entry.host)
        }
        placed.removeAll()
    }

    private func makeButton(id: UUID, side: CGFloat, isEmpty: Bool, isCopied: Bool) -> CodeCopyButton {
        CodeCopyButton(
            side: side,
            isEnabled: !isEmpty,
            isCopied: isCopied,
            onCopy: { [weak self] in
                self?.copyBlock(id: id)
            }
        )
    }

    private func update() {
        guard let container, let preview else { return }
        let origin = origin()
        var laidOut: Set<UUID> = []

        for item in preview.copyButtonPlacements() {
            let id = item.id
            let frame = hostFrame(for: item.frame.offsetBy(dx: origin.x, dy: origin.y))
            laidOut.insert(id)

            if var current = placed[id] {
                if current.frame != frame {
                    setFrame(frame, of: current.host)
                    current.frame = frame
                }
                if current.isEmpty != item.isEmpty || current.side != item.frame.width {
                    current.isEmpty = item.isEmpty
                    current.side = item.frame.width
                    if item.isEmpty, current.isCopied {
                        current.resetTask?.cancel()
                        current.resetTask = nil
                        current.isCopied = false
                    }
                    setRootView(
                        makeButton(id: id, side: item.frame.width, isEmpty: item.isEmpty, isCopied: current.isCopied),
                        of: current.host
                    )
                }
                setHidden(false, of: current.host)
                placed[id] = current
            } else {
                let view = makeButton(id: id, side: item.frame.width, isEmpty: item.isEmpty, isCopied: false)
                let host = makeHost(view, in: container)
                setFrame(frame, of: host)
                placed[id] = Placed(
                    host: host,
                    frame: frame,
                    isEmpty: item.isEmpty,
                    side: item.frame.width,
                    isCopied: false,
                    resetTask: nil
                )
            }
        }

        for (id, entry) in placed where !laidOut.contains(id) && preview.codeBlockIndex(for: id) != nil {
            setHidden(true, of: entry.host)
        }

        for (id, entry) in placed where preview.codeBlockIndex(for: id) == nil {
            entry.resetTask?.cancel()
            remove(entry.host)
            placed[id] = nil
        }
    }

    private func copyBlock(id: UUID) {
        guard let body = preview?.codeBody(forBlockID: id), !body.isEmpty, var entry = placed[id] else { return }
        copyToPasteboard(body)
        entry.resetTask?.cancel()
        entry.isCopied = true
        setRootView(
            makeButton(id: id, side: entry.side, isEmpty: entry.isEmpty, isCopied: true),
            of: entry.host
        )
        entry.resetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.clearCopiedState(for: id)
        }
        placed[id] = entry
    }

    private func clearCopiedState(for id: UUID) {
        guard var entry = placed[id] else { return }
        entry.resetTask = nil
        entry.isCopied = false
        setRootView(
            makeButton(id: id, side: entry.side, isEmpty: entry.isEmpty, isCopied: false),
            of: entry.host
        )
        placed[id] = entry
    }

    // MARK: Platform

    #if canImport(UIKit)
    private func hostFrame(for placementFrame: CGRect) -> CGRect {
        let outset = (EditorTheme.copyButtonHitSide(circle: placementFrame.width) - placementFrame.width) / 2
        return placementFrame.insetBy(dx: -outset, dy: -outset)
    }

    private func makeHost(_ view: CodeCopyButton, in container: UIView) -> Host {
        let host = UIHostingController(rootView: view)
        host.sizingOptions = []
        host.view.backgroundColor = .clear
        var parent = parentViewController
        if parent == nil {
            var responder: UIResponder? = container
            while let next = responder?.next, !(responder is UIViewController) { responder = next }
            parent = responder as? UIViewController
        }
        if let parent { parent.addChild(host) }
        container.addSubview(host.view)
        parent.map { host.didMove(toParent: $0) }
        return host
    }

    private func setRootView(_ view: CodeCopyButton, of host: Host) { host.rootView = view }
    private func setFrame(_ frame: CGRect, of host: Host) { host.view.frame = frame }
    private func setHidden(_ hidden: Bool, of host: Host) { if host.view.isHidden != hidden { host.view.isHidden = hidden } }

    private func remove(_ host: Host) {
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }
    #else
    private func hostFrame(for placementFrame: CGRect) -> CGRect { placementFrame }

    private func makeHost(_ view: CodeCopyButton, in container: NSView) -> Host {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        container.addSubview(host)
        return host
    }

    private func setRootView(_ view: CodeCopyButton, of host: Host) { host.rootView = view }
    private func setFrame(_ frame: CGRect, of host: Host) { host.frame = frame }
    private func setHidden(_ hidden: Bool, of host: Host) { if host.isHidden != hidden { host.isHidden = hidden } }
    private func remove(_ host: Host) { host.removeFromSuperview() }
    #endif
}
