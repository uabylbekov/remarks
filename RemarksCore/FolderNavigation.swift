import Foundation

/// The content column's root and pushed folders. Scene storage follows the visible destination; the sidebar selects the column root.
public struct FolderNavigation: Equatable, Sendable {
    public private(set) var root: NoteScope?
    public var path: [FolderLink] = []

    public init(root: NoteScope? = nil) {
        self.root = root
    }

    public var sidebarSelection: NoteScope? {
        get { root }
        set { selection = newValue }
    }

    /// Expanded columns navigate through the sidebar rather than the compact folder stack.
    public mutating func showCurrentFolderAsRoot() {
        root = selection
        path = []
    }

    public var selection: NoteScope? {
        get { path.last.map { .folder($0.id) } ?? root }
        set {
            guard newValue != selection else { return }
            root = newValue
            path = []
        }
    }
}

/// A folder destination in the content column's navigation stack.
public struct FolderLink: Hashable, Sendable {
    public let id: UUID

    public init(id: UUID) {
        self.id = id
    }
}
