import SwiftUI
import SwiftData
import RemarksCore

/// A question with a text field, such as a new folder name.
private struct NamePrompt {
    let title: LocalizedStringKey
    let confirmTitle: LocalizedStringKey
    let commit: (String) throws -> Void
}

private struct FolderHierarchyKey: Equatable {
    let id: UUID
    let parentID: UUID?
}

private struct FolderDeletionTarget: Identifiable {
    let id: UUID
    let name: String
    let hasSubfolders: Bool
}

private struct TagDeletionTarget: Identifiable {
    let id: UUID
    let name: String
}

/// Where notes live: All Notes, the folder tree, tags, and Recently Deleted (Spec 04).
struct SidebarView: View {
    @Binding var selection: NoteScope?
    /// Set to true to ask for a new top-level folder. The window shows the question, so the File menu and this
    /// button share it.
    @Binding var asksNewFolder: Bool
    /// Shows a note that was just created here. The window owns the selection.
    var openNote: (UUID) -> Void = { _ in }
    var onWillTrashFolder: (Folder) -> Void = { _ in }
    /// Whether the bottom bar has New Note. The window decides: one column wide the sidebar is the first screen and
    /// needs it, wider the note list beside it has the button. The sidebar's own size class is not the window's, so it
    /// cannot tell.
    var showsNewNote = true

    init(
        selection: Binding<NoteScope?>,
        asksNewFolder: Binding<Bool>,
        openNote: @escaping (UUID) -> Void = { _ in },
        onWillTrashFolder: @escaping (Folder) -> Void = { _ in },
        showsNewNote: Bool = true,
        initiallyExpandedFolders: [UUID] = []
    ) {
        self._selection = selection
        self.showsNewNote = showsNewNote
        self._asksNewFolder = asksNewFolder
        self.openNote = openNote
        self.onWillTrashFolder = onWillTrashFolder
        self._expandedFolderIDsStorage = SceneStorage(
            wrappedValue: initiallyExpandedFolders.map(\.uuidString).sorted().joined(separator: ","),
            "sidebar.expandedFolders"
        )
    }

    static var allNotesDescriptor: FetchDescriptor<Note> {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil })
        descriptor.propertiesToFetch = [\.id]
        return descriptor
    }

    static var unfiledNotesDescriptor: FetchDescriptor<Note> {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil && $0.folder == nil })
        descriptor.propertiesToFetch = [\.id]
        return descriptor
    }

    static var deletedNotesDescriptor: FetchDescriptor<Note> {
        var descriptor = FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt != nil })
        descriptor.propertiesToFetch = [\.id]
        return descriptor
    }

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Folder> { $0.deletedAt == nil }, sort: \Folder.sortIndex)
    private var activeFolders: [Folder]
    @Query(sort: \Tag.name) private var tags: [Tag]
    @Query(Self.allNotesDescriptor) private var allNotes: [Note]
    @Query(Self.unfiledNotesDescriptor) private var unfiledNotes: [Note]
    @Query(Self.deletedNotesDescriptor) private var deletedNotes: [Note]
    @State private var prompt: NamePrompt?
    @State private var promptText = ""
    #if os(macOS)
    @State private var folderToDelete: FolderDeletionTarget?
    @State private var tagToDelete: TagDeletionTarget?
    #endif
    @State private var errorMessage: String?
    @SceneStorage("sidebar.showsFolders") private var showsFoldersSection = true
    @SceneStorage("sidebar.showsTags") private var showsTagsSection = true
    @SceneStorage private var expandedFolderIDsStorage: String
    #if os(iOS)
    @Query(filter: #Predicate<Note> { $0.deletedAt == nil && $0.title == "" })
    private var untitledNotes: [Note]
    @State private var showsSettings = false
    #endif

    private var library: Library { Library(context: context) }

    private var liveFolders: [Folder] {
        activeFolders.filter { !$0.isDeleted && $0.modelContext != nil && $0.deletedAt == nil }
    }

    private var liveTags: [Tag] {
        tags.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    private var liveNoteCount: Int {
        allNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
    }

    private var unfiledNoteCount: Int {
        unfiledNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
    }

    private var deletedNoteCount: Int {
        deletedNotes.filter { !$0.isDeleted && $0.modelContext != nil }.count
    }

    private var rootFolders: [Folder] {
        liveFolders.filter(\.isTopLevel)
    }

    private var folderHierarchy: [FolderHierarchyKey] {
        liveFolders.map { FolderHierarchyKey(id: $0.id, parentID: $0.liveParent?.id) }
    }

    private var expandedFolderIDs: Set<UUID> {
        Set(expandedFolderIDsStorage.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    var body: some View {
        List(selection: $selection) {
            // The list selects by `tag`, so every selectable row is a plain label that carries its place as one. The window
            // columns follow the selection; there is nothing for a `NavigationLink` to push. (A `NavigationLink(value:)`
            // that is followed by `.badge` loses its implicit selection value, so choosing it selected nothing.)
            Section {
                Label("All Notes", systemImage: "square.stack")
                    .badge(liveNoteCount)
                    .sidebarRowMetrics()
                    .tag(NoteScope.all)

                Label("Unfiled", systemImage: "tray")
                    .badge(unfiledNoteCount)
                    .noteDropTarget { moveNotes($0, to: nil) }
                    .tag(NoteScope.unfiled)
            }

            if !rootFolders.isEmpty {
                Section("Folders", isExpanded: $showsFoldersSection) {
                    FolderTree(
                        folders: rootFolders,
                        expandedIDs: expandedFolderIDs,
                        onToggleExpanded: setFolderExpanded,
                        row: folderRow,
                        move: reorderFolders
                    )
                }
            }

            if !liveTags.isEmpty {
                Section("Tags", isExpanded: $showsTagsSection) {
                    ForEach(liveTags, id: \.persistentModelID) { tag in
                        TagRow(
                            tag: tag,
                            onRename: { askRename(tag) },
                            onDelete: deleteTag(withID:),
                            onDropNotes: { references in
                                tagNotes(references, with: tag)
                            }
                        )
                    }
                }
            }

            Section {
                Label("Recently Deleted", systemImage: "trash")
                    // A count of zero shows no badge.
                    .badge(deletedNoteCount)
                    .noteDropTarget { trashNotes($0) }
                    .tag(NoteScope.trash)
            }
        }
        .onChange(of: selection, initial: true) { revealSelection() }
        .onChange(of: folderHierarchy) { reconcileSelection() }
        .onChange(of: liveTags.map(\.id)) { reconcileSelection() }
        #if os(macOS)
        .onDeleteCommand {
            switch selection {
            case .folder(let id):
                if let folder = folder(withID: id) { confirmDelete(folder) }
            case .tag(let id):
                if let tag = liveTags.first(where: { $0.id == id }) { confirmDelete(tag) }
            case .all, .unfiled, .trash, nil:
                break
            }
        }
        // Fallback sheets for keyboard Delete when the selected row is collapsed or offscreen; pointer actions anchor on the row.
        .folderDeleteConfirmation(target: $folderToDelete, onDelete: deleteFolder(withID:))
        .tagDeleteConfirmation(target: $tagToDelete, onDelete: deleteTag(withID:))
        #endif
        .navigationTitle("Notes")
        #if os(iOS)
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                        }
                    }
            }
        }
        #endif
        #if os(macOS)
        .safeAreaBar(edge: .bottom, alignment: .leading) {
            Button {
                asksNewFolder = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .help("New Folder")
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        #else
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
                    .disabled(liveFolders.isEmpty)
            }
            // As in Apple Notes: New Folder on the left of the bottom bar and a new note on the right. One column wide, this
            // is the first screen, so a note can be started without opening a list first. Wider, the list beside it has
            // New Note, and a second one here would be a duplicate.
            ToolbarItem(placement: .bottomBar) {
                Button("New Folder", systemImage: "folder.badge.plus") { asksNewFolder = true }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if showsNewNote {
                ToolbarItem(placement: .bottomBar) {
                    Button("New Note", systemImage: "square.and.pencil", action: addNote)
                        .disabled(hasEmptyNote)
                }
            }
        }
        #endif
        .alert(prompt?.title ?? "", item: $prompt) { prompt in
            TextField("Name", text: $promptText)
            Button(prompt.confirmTitle) { _ = perform { try prompt.commit(promptText) } }
                .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Unable to Complete Action", item: $errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(verbatim: message)
        }
    }

    #if os(iOS)
    /// Where New Note puts a note: in the selected folder or tag, and otherwise among all notes. The same on every platform.
    private var newNoteTarget: NoteScope {
        switch selection {
        case .trash, nil: .all
        case let scope?: scope
        }
    }

    /// Whether the destination where New Note would create a note already has an empty note.
    private var hasEmptyNote: Bool {
        let target = newNoteTarget
        return untitledNotes.contains { !$0.isDeleted && $0.modelContext != nil && target.contains($0) && $0.isEmpty }
    }

    /// A new note in the folder or tag that is selected.
    private func addNote() {
        guard !hasEmptyNote else { return }
        var noteID: UUID?
        if perform({ noteID = try library.createNote(in: newNoteTarget).id }), let noteID {
            openNote(noteID)
        }
    }
    #endif

    // MARK: Rows

    private func folderRow(_ folder: Folder) -> some View {
        FolderRow(
            folder: folder,
            // Worked out when the menu opens, not for every row on every redraw.
            movableDestinations: { movableDestinations(for: folder) },
            onNewSubfolder: { askNewSubfolder(in: folder) },
            onRename: { askRename(folder) },
            onMoveToParent: { parent in
                moveFolders([folder.id], to: parent, before: nil)
            },
            onDelete: deleteFolder(withID:),
            onDropNotes: { references in
                moveNotes(references, to: folder)
            }
        )
    }

    private func movableDestinations(for folder: Folder) -> [Folder] {
        let currentParentID = folder.liveParent?.id
        return liveFolders
            .filter { $0.id != currentParentID && canMove(folder, to: $0) }
            // `path` walks up the tree, so it is read once per folder, not on every comparison.
            .map { (folder: $0, path: $0.path) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            .map(\.folder)
    }

    // MARK: Expanded State

    private func setFolderExpanded(_ id: UUID, isExpanded: Bool) {
        var ids = expandedFolderIDs
        if isExpanded {
            ids.insert(id)
        } else {
            ids.remove(id)
        }
        storeExpandedFolderIDs(ids)
    }

    private func expandFolderIDs(_ additions: [UUID]) {
        guard !additions.isEmpty else { return }
        var ids = expandedFolderIDs
        let previousCount = ids.count
        for id in additions { ids.insert(id) }
        if ids.count != previousCount {
            storeExpandedFolderIDs(ids)
        }
    }

    private func storeExpandedFolderIDs(_ ids: Set<UUID>) {
        let encoded = ids.map(\.uuidString).sorted().joined(separator: ",")
        if encoded != expandedFolderIDsStorage {
            expandedFolderIDsStorage = encoded
        }
    }

    // MARK: Changes

    private func folder(withID id: UUID) -> Folder? {
        liveFolders.first { $0.id == id }
    }

    #if os(macOS)
    private func confirmDelete(_ folder: Folder) {
        guard !folder.isDeleted, folder.modelContext != nil else { return }
        folderToDelete = FolderDeletionTarget(
            id: folder.id,
            name: folder.displayName,
            hasSubfolders: folder.hasActiveSubfolders
        )
    }

    private func confirmDelete(_ tag: Tag) {
        guard !tag.isDeleted, tag.modelContext != nil else { return }
        tagToDelete = TagDeletionTarget(id: tag.id, name: tag.name)
    }
    #endif

    private func deleteFolder(withID id: UUID) {
        guard let folder = folder(withID: id) else { return }
        onWillTrashFolder(folder)
        _ = perform { library.trash(folder) }
        reconcileSelection()
    }

    private func deleteTag(withID id: UUID) {
        if selection == .tag(id) {
            selection = .all
        }
        guard let tag = liveTags.first(where: { $0.id == id }) else { return }
        _ = perform { library.delete(tag) }
    }

    /// Deleted notes stay in Recently Deleted; moving is only for active notes.
    private func moveNotes(_ references: [NoteReference], to folder: Folder?) -> Bool {
        if let folder, folder.isDeleted || folder.modelContext == nil || folder.deletedAt != nil {
            return false
        }
        let ids = references.map(\.id)
        guard !ids.isEmpty else { return false }
        return perform {
            let notes = try context.fetch(FetchDescriptor<Note>(predicate: #Predicate {
                ids.contains($0.id) && $0.deletedAt == nil
            }))
            for note in notes { note.move(to: folder) }
        }
    }

    private func trashNotes(_ references: [NoteReference]) -> Bool {
        let ids = references.map(\.id)
        guard !ids.isEmpty else { return false }
        return perform {
            let notes = try context.fetch(FetchDescriptor<Note>(predicate: #Predicate {
                ids.contains($0.id) && $0.deletedAt == nil
            }))
            for note in notes { library.delete(note) }
        }
    }

    private func tagNotes(_ references: [NoteReference], with tag: Tag) -> Bool {
        guard !tag.isDeleted, tag.modelContext != nil else { return false }
        let ids = references.map(\.id)
        guard !ids.isEmpty else { return false }
        let tagName = tag.name
        return perform {
            let notes = try context.fetch(FetchDescriptor<Note>(predicate: #Predicate {
                ids.contains($0.id) && $0.deletedAt == nil
            }))
            for note in notes {
                try library.addTag(named: tagName, to: note)
            }
        }
    }

    private func canMove(_ folder: Folder, to parent: Folder?) -> Bool {
        guard !folder.isDeleted, folder.modelContext != nil, folder.deletedAt == nil else { return false }
        guard let parent else { return true }
        return !parent.isDeleted && parent.modelContext != nil && parent.deletedAt == nil
            && parent.id != folder.id
            && !Library.isDescendant(parent, of: folder)
    }

    private func reorderFolders(_ siblings: [Folder], from offsets: IndexSet, to destination: Int) {
        guard !offsets.isEmpty, offsets.allSatisfy({ siblings.indices.contains($0) }),
              (0...siblings.count).contains(destination) else { return }
        var ordered = siblings
        ordered.move(fromOffsets: offsets, toOffset: destination)
        let moved = offsets.map { siblings[$0] }
        let movedIDs = Set(moved.map(\.id))
        guard let lastMoved = ordered.lastIndex(where: { movedIDs.contains($0.id) }) else { return }
        let following = ordered.dropFirst(lastMoved + 1).first
        moveFolders(moved.map(\.id), to: moved.first?.liveParent, before: following)
    }

    private func moveFolders(_ ids: [UUID], to parent: Folder?, before sibling: Folder?) {
        let folders = ids.compactMap { folder(withID: $0) }
        guard folders.count == ids.count, !folders.isEmpty,
              folders.allSatisfy({ canMove($0, to: parent) }),
              !ids.contains(where: { $0 == sibling?.id }) else { return }
        guard perform({
            for folder in folders {
                try library.move(folder, to: parent, before: sibling)
            }
        }) else { return }
        if let parent {
            showsFoldersSection = true
            setFolderExpanded(parent.id, isExpanded: true)
        }
        revealSelection()
    }

    /// Preserve the system's selection behavior while keeping deleted scopes out of navigation.
    private func reconcileSelection() {
        switch selection {
        case .folder(let id):
            if folder(withID: id) == nil { selection = .all }
        case .tag(let id):
            if !liveTags.contains(where: { $0.id == id }) { selection = .all }
        default:
            break
        }
        revealSelection()
    }

    private func revealSelection() {
        switch selection {
        case .folder(let id):
            showsFoldersSection = true
            // The open folder opens too, so its subfolders show under it beside the list of them in the note list.
            let toExpand = folder(withID: id)?.idsToOpenInSidebar ?? []
            expandFolderIDs(toExpand)
        case .tag:
            showsTagsSection = true
        default:
            break
        }
    }

    @discardableResult
    private func perform(_ action: () throws -> Void) -> Bool {
        do {
            try withAnimation { try action() }
            try context.save()
            return true
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: Prompts

    private func ask(_ title: LocalizedStringKey, initial: String = "", confirm: LocalizedStringKey, commit: @escaping (String) throws -> Void) {
        promptText = initial
        prompt = NamePrompt(title: title, confirmTitle: confirm, commit: commit)
    }

    private func askNewSubfolder(in parent: Folder) {
        guard !parent.isDeleted, parent.modelContext != nil else { return }
        let parentID = parent.id
        ask("New Subfolder", confirm: "Create") { name in
            guard let target = folder(withID: parentID) else { return }
            let folder = try library.createFolder(named: name, in: target)
            showsFoldersSection = true
            setFolderExpanded(target.id, isExpanded: true)
            selection = .folder(folder.id)
        }
    }

    private func askRename(_ folder: Folder) {
        guard !folder.isDeleted, folder.modelContext != nil else { return }
        let folderID = folder.id
        ask("Rename Folder", initial: folder.name, confirm: "Rename") { name in
            guard let target = self.folder(withID: folderID) else { return }
            try library.rename(target, to: name)
        }
    }

    private func askRename(_ tag: Tag) {
        guard !tag.isDeleted, tag.modelContext != nil else { return }
        let previousID = tag.id
        ask("Rename Tag", initial: tag.name, confirm: "Rename") { name in
            guard let target = liveTags.first(where: { $0.id == previousID }) else { return }
            let result = try library.rename(target, to: name)
            if selection == .tag(previousID) {
                selection = .tag(result.id)
            }
        }
    }
}

// MARK: - Subviews

private struct FolderRow: View {
    let folder: Folder
    let movableDestinations: () -> [Folder]
    let onNewSubfolder: () -> Void
    let onRename: () -> Void
    let onMoveToParent: (Folder?) -> Void
    let onDelete: (UUID) -> Void
    let onDropNotes: ([NoteReference]) -> Bool

    @State private var folderToDelete: FolderDeletionTarget?

    var body: some View {
        if !folder.isDeleted, folder.modelContext != nil {
            Label {
                Text(verbatim: folder.displayName)
            } icon: {
                Image(systemName: "folder")
            }
            .badge(folder.activeNoteCount)
            .noteDropTarget(onDrop: onDropNotes)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Not `.destructive`: that makes the list remove the row at once, but the folder only goes after the
                // confirmation. The row would shrink and come back, and the rows below would move with it.
                Button("Delete", systemImage: "trash", action: confirmDelete)
                    .tint(.red)
                    .labelStyle(.iconOnly)
                Button("Rename", systemImage: "pencil", action: onRename)
                    .labelStyle(.iconOnly)
            }
            .contextMenu {
                FolderMenu(
                    folder: folder,
                    movableDestinations: movableDestinations(),
                    onNewSubfolder: onNewSubfolder,
                    onRename: onRename,
                    onMoveToParent: onMoveToParent,
                    onDelete: confirmDelete
                )
            }
            // On the row, not the list: the system anchors the popover to the view it is attached to.
            .folderDeleteConfirmation(target: $folderToDelete, onDelete: onDelete)
            .tag(folder.sidebarScope)
        }
    }

    private func confirmDelete() {
        guard !folder.isDeleted, folder.modelContext != nil else { return }
        folderToDelete = FolderDeletionTarget(
            id: folder.id,
            name: folder.displayName,
            hasSubfolders: folder.hasActiveSubfolders
        )
    }
}

private struct FolderMenu: View {
    let folder: Folder
    let movableDestinations: [Folder]
    let onNewSubfolder: () -> Void
    let onRename: () -> Void
    let onMoveToParent: (Folder?) -> Void
    let onDelete: () -> Void

    private var parentFolder: Folder? {
        folder.liveParent
    }

    private var canMoveAnywhere: Bool {
        parentFolder != nil || !movableDestinations.isEmpty
    }

    var body: some View {
        if !folder.isDeleted, folder.modelContext != nil {
            Button("New Subfolder", systemImage: "folder.badge.plus", action: onNewSubfolder)
            Button("Rename", systemImage: "pencil", action: onRename)
            if canMoveAnywhere {
                Menu("Move to", systemImage: "folder") {
                    if parentFolder != nil {
                        Button("Top Level", systemImage: "arrow.up.to.line") {
                            onMoveToParent(nil)
                        }
                        if !movableDestinations.isEmpty {
                            Divider()
                        }
                    }
                    ForEach(movableDestinations, id: \.persistentModelID) { destination in
                        Button {
                            onMoveToParent(destination)
                        } label: {
                            Text(verbatim: destination.path)
                        }
                    }
                }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

private struct TagRow: View {
    let tag: Tag
    let onRename: () -> Void
    let onDelete: (UUID) -> Void
    let onDropNotes: ([NoteReference]) -> Bool

    @State private var tagToDelete: TagDeletionTarget?

    var body: some View {
        if !tag.isDeleted, tag.modelContext != nil {
            Label {
                Text(verbatim: tag.name)
            } icon: {
                Image(systemName: "tag")
            }
            .badge(tag.activeNoteCount)
            .noteDropTarget(onDrop: onDropNotes)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                // Not `.destructive`: that makes the list remove the row at once, but the tag only goes after the
                // confirmation. The row would shrink and come back, and the rows below would move with it.
                Button("Delete", systemImage: "trash", action: confirmDelete)
                    .tint(.red)
                    .labelStyle(.iconOnly)
                Button("Rename", systemImage: "pencil", action: onRename)
                    .labelStyle(.iconOnly)
            }
            .contextMenu {
                TagMenu(onRename: onRename, onDelete: confirmDelete)
            }
            // On the row, not the list: the system anchors the popover to the view it is attached to.
            .tagDeleteConfirmation(target: $tagToDelete, onDelete: onDelete)
            .tag(NoteScope.tag(tag.id))
        }
    }

    private func confirmDelete() {
        guard !tag.isDeleted, tag.modelContext != nil else { return }
        tagToDelete = TagDeletionTarget(id: tag.id, name: tag.name)
    }
}

private struct NoteDropTarget: ViewModifier {
    let onDrop: ([NoteReference]) -> Bool
    @State private var isTargeted = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .sidebarRowPadding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(.rect)
            .dropDestination(for: NoteReference.self) { references, _ in
                onDrop(references)
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .sidebarRowInsets()
            .listRowBackground(isTargeted ? Color.accentColor.opacity(contrast == .increased ? 0.30 : 0.18) : nil)
    }
}

private extension View {
    func sidebarRowPadding() -> some View {
        #if os(macOS)
        padding(.vertical, 4)
        #else
        self
        #endif
    }

    func sidebarRowInsets() -> some View {
        #if os(macOS)
        listRowInsets(.vertical, 0)
        #else
        self
        #endif
    }

    func sidebarRowMetrics() -> some View {
        sidebarRowPadding().sidebarRowInsets()
    }

    func noteDropTarget(onDrop: @escaping ([NoteReference]) -> Bool) -> some View {
        modifier(NoteDropTarget(onDrop: onDrop))
    }

    func folderDeleteConfirmation(
        target: Binding<FolderDeletionTarget?>,
        onDelete: @escaping (UUID) -> Void
    ) -> some View {
        confirmationDialog(
            target.wrappedValue.map { Text("Delete “\($0.name)”?") } ?? Text("Delete this folder?"),
            item: target,
            titleVisibility: .visible
        ) { item in
            Button("Delete", role: .destructive) { onDelete(item.id) }
        } message: { item in
            if item.hasSubfolders {
                Text("The folder, its subfolders, and the notes inside move to Recently Deleted.")
            } else {
                Text("The folder and the notes in it move to Recently Deleted.")
            }
        }
    }

    func tagDeleteConfirmation(
        target: Binding<TagDeletionTarget?>,
        onDelete: @escaping (UUID) -> Void
    ) -> some View {
        confirmationDialog(
            target.wrappedValue.map { Text("Delete “\($0.name)”?") } ?? Text("Delete this tag?"),
            item: target,
            titleVisibility: .visible
        ) { item in
            Button("Delete", role: .destructive) { onDelete(item.id) }
        } message: { _ in
            Text("This tag will be removed from all notes. Your notes won’t be deleted.")
        }
    }
}

private struct TagMenu: View {
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button("Rename", systemImage: "pencil", action: onRename)
        Button("Delete Tag", systemImage: "trash", role: .destructive, action: onDelete)
    }
}

/// A native disclosure tree. List's onMove preserves separate child rows;
/// reorderable currently combines expanded subtrees into a single selectable cell.
private struct FolderTree<Row: View>: View {
    let folders: [Folder]
    let expandedIDs: Set<UUID>
    let onToggleExpanded: (UUID, Bool) -> Void
    let row: (Folder) -> Row
    let move: ([Folder], IndexSet, Int) -> Void

    var body: some View {
        ForEach(folders, id: \.sidebarScope) { folder in
            if let subfolders = folder.childNodes {
                let folderID = folder.id
                DisclosureGroup(isExpanded: Binding(
                    get: { expandedIDs.contains(folderID) },
                    set: { onToggleExpanded(folderID, $0) }
                )) {
                    FolderTree(
                        folders: subfolders,
                        expandedIDs: expandedIDs,
                        onToggleExpanded: onToggleExpanded,
                        row: row,
                        move: move
                    )
                } label: {
                    row(folder)
                }
            } else {
                row(folder)
            }
        }
        .onMove { offsets, destination in
            move(folders, offsets, destination)
        }
    }
}

#Preview("Sidebar") {
    let container: ModelContainer
    do { container = try NotesStore.makeContainer(inMemory: true) } catch { fatalError("\(error)") }
    let library = Library(context: container.mainContext)
    _ = try? library.createFolder(named: "Work")
    return NavigationStack {
        SidebarView(selection: .constant(.all), asksNewFolder: .constant(false))
    }
    .modelContainer(container)
}
