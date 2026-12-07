import SwiftUI
import SwiftData
import RemarksCore

/// Shared search state across the note list and pushed subfolder views so they share one query.
@Observable
@MainActor
final class NoteSearchState {
    var text = ""
    private(set) var appliedQuery = ""
    var searchEverywhere = true
    var isPresented = false
    private(set) var focusRequestID = 0
    private let debouncer: Debouncer

    init(delay: Duration = .milliseconds(200)) {
        self.debouncer = Debouncer(delay: delay)
    }

    var isSearching: Bool {
        !NoteSearch.words(in: appliedQuery).isEmpty
    }

    /// Typing updates the field immediately and updates `appliedQuery` after typing pauses; clearing applies at once.
    var searchField: Binding<String> {
        Binding(
            get: { self.text },
            set: { newValue in
                self.setText(newValue)
            }
        )
    }

    func setText(_ newValue: String) {
        text = newValue
        guard !newValue.isEmpty else {
            debouncer.cancel()
            appliedQuery = ""
            return
        }
        debouncer.schedule { [weak self] in
            self?.appliedQuery = newValue
        }
    }

    func present() {
        isPresented = true
        focusRequestID += 1
    }

    func dismiss() {
        isPresented = false
        clear()
    }

    func clear() {
        debouncer.cancel()
        text = ""
        appliedQuery = ""
    }
}

/// The middle column: the notes in the selected place, with search (Spec 04).
/// This view owns the shared folder/tag queries and reads the shared search state when provided.
/// The notes themselves are loaded by `NoteResultsList`, which builds its `@Query` descriptors when it is created.
///
/// The field shows what is typed at once, but the list follows a moment after typing stops (`appliedQuery`). This view
/// never reads `search.text` while it builds its body, so a keystroke does not rebuild the list or its queries, and a long
/// library is not searched for every letter.
struct NoteListView: View {
    let scope: NoteScope
    @Binding var selectedNoteID: UUID?
    /// Whether this list closes the open note when the note is not in it. Lists stacked under another one leave that to the
    /// one on top, which shows the place the note is opened from.
    var reconcilesSelection = true
    /// Whether the open folder's subfolders are listed above its notes. The window decides: one column wide, the list
    /// leads into them; wider, the sidebar tree beside it shows them. This view's own size class is not the window's.
    var listsSubfolders = false
    /// The content column owns folder pushes; note selection belongs to the split view.
    var folderPath: Binding<[FolderLink]>?
    var search: NoteSearchState? = nil
    var onWillCreateNote: () -> Void = {}
    var onCreatedNote: (UUID) -> Void = { _ in }

    @Query private var folders: [Folder]
    @Query(sort: \Tag.name) private var tags: [Tag]
    @State private var ownedSearch = NoteSearchState()

    private var activeSearch: NoteSearchState {
        search ?? ownedSearch
    }

    private var liveFolders: [Folder] {
        folders.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    private var liveTags: [Tag] {
        tags.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    /// The subfolders of the open folder, as plain values so a deleted folder never faults a row while it animates away.
    private var subfolderItems: [SubfolderItem] {
        Folder.subfolders(for: scope, in: liveFolders).map {
            SubfolderItem(id: $0.id, name: $0.displayName, noteCount: $0.activeNoteCount)
        }
    }

    private var title: Text {
        switch scope {
        case .all: Text("All Notes")
        case .unfiled: Text("Unfiled")
        case .folder(let id):
            if let folder = liveFolders.first(where: { $0.id == id }) {
                Text(verbatim: folder.displayName)
            } else {
                Text("Folder")
            }
        case .tag(let id):
            if let tag = liveTags.first(where: { $0.id == id }) {
                Text(verbatim: tag.name)
            } else {
                Text("Tag")
            }
        case .trash: Text("Recently Deleted")
        }
    }

    /// The scope switch only makes sense when the list is narrower than everything.
    private var showsSearchScopes: Bool {
        switch scope {
        case .unfiled, .folder, .tag: true
        case .all, .trash: false
        }
    }

    var body: some View {
        let currentSearch = activeSearch
        NoteResultsList(
            scope: scope,
            selectedNoteID: $selectedNoteID,
            reconcilesSelection: reconcilesSelection,
            listsSubfolders: listsSubfolders,
            title: title,
            hasDeletedFolders: liveFolders.contains { $0.deletedAt != nil },
            searchField: currentSearch.searchField,
            query: currentSearch.appliedQuery,
            clearSearch: { currentSearch.clear() },
            presentSearch: { currentSearch.present() },
            dismissSearch: { currentSearch.dismiss() },
            isSearchPresented: Bindable(currentSearch).isPresented,
            searchFocusRequestID: currentSearch.focusRequestID,
            isSearching: currentSearch.isSearching,
            searchEverywhere: Bindable(currentSearch).searchEverywhere,
            showsSearchScopes: showsSearchScopes,
            widenedToAllNotes: currentSearch.searchEverywhere && currentSearch.isSearching,
            onWillCreateNote: onWillCreateNote,
            onCreatedNote: onCreatedNote,
            subfolders: subfolderItems,
            folderPath: folderPath
        )
        .onChange(of: scope) {
            if search == nil {
                ownedSearch.dismiss()
            }
        }
    }

}

/// A subfolder listed above the notes of the folder that is open.
private struct SubfolderItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let noteCount: Int
}

/// One subfolder row: choosing it pushes that folder onto the content column's navigation stack.
private struct SubfolderRow: View {
    let item: SubfolderItem
    let folderPath: Binding<[FolderLink]>?

    var body: some View {
        // A NavigationLink here also activates the split view's note selection with the folder's UUID.
        Button {
            folderPath?.wrappedValue.append(FolderLink(id: item.id))
        } label: {
            Label { Text(verbatim: item.name) } icon: { Image(systemName: "folder") }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .badge(item.noteCount)
        .selectionDisabled()
        .disabled(folderPath == nil)
    }
}

/// Captures a live note's plain `UUID` while the model is valid so SwiftUI `List` diffing
/// never faults a deleted SwiftData `@Model` attribute during row-removal animations.
private struct NoteRowItem: Identifiable {
    let id: UUID
    let note: Note
}

/// The list of notes. The database does the filtering and ordering: one query for the pinned notes and one for the
/// rest, each limited to the scope, newest first (or newest-deleted first in Recently Deleted). Without a search
/// nothing here scans the notes, and their bodies are not even loaded, so a save while typing does not cost more as the
/// library grows. A search loads the bodies and filters in memory.
private struct NoteResultsList: View {
    let scope: NoteScope
    @Binding var selectedNoteID: UUID?
    let reconcilesSelection: Bool
    let listsSubfolders: Bool
    let title: Text
    let hasDeletedFolders: Bool
    let searchField: Binding<String>
    /// The search the list shows, which follows the field a moment after typing stops.
    let searchText: String
    let clearSearch: () -> Void
    let presentSearch: () -> Void
    let dismissSearch: () -> Void
    @Binding var isSearchPresented: Bool
    let searchFocusRequestID: Int
    let isSearching: Bool
    @Binding var searchEverywhere: Bool
    let showsSearchScopes: Bool
    let onWillCreateNote: () -> Void
    let onCreatedNote: (UUID) -> Void
    let subfolders: [SubfolderItem]
    let folderPath: Binding<[FolderLink]>?

    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.windowHorizontalSizeClass) private var windowHorizontalSizeClass

    private var usesCompactBars: Bool {
        (windowHorizontalSizeClass ?? horizontalSizeClass) == .compact
    }

    private var searchFieldPlacement: SearchFieldPlacement {
        usesCompactBars ? .automatic : .navigationBarDrawer(displayMode: .always)
    }
    #endif
    @Query private var pinned: [Note]
    @Query private var unpinned: [Note]
    @Query private var untitled: [Note]
    @State private var tagTargetNoteID: UUID?
    @State private var exportRequest: NoteExportRequest?
    @State private var confirmsEmptyTrash = false
    @State private var errorMessage: String?
    @State private var now = Date.now
    #if os(macOS)
    @State private var deleteForeverNoteID: UUID?
    @FocusState private var isMacSearchFocused: Bool
    #endif

    private var library: Library { Library(context: context) }

    private var livePinned: [Note] {
        pinned.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    private var liveUnpinned: [Note] {
        unpinned.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    private var liveUntitled: [Note] {
        untitled.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    init(
        scope: NoteScope,
        selectedNoteID: Binding<UUID?>,
        reconcilesSelection: Bool,
        listsSubfolders: Bool,
        title: Text,
        hasDeletedFolders: Bool,
        searchField: Binding<String>,
        query: String,
        clearSearch: @escaping () -> Void,
        presentSearch: @escaping () -> Void,
        dismissSearch: @escaping () -> Void,
        isSearchPresented: Binding<Bool>,
        searchFocusRequestID: Int,
        isSearching: Bool,
        searchEverywhere: Binding<Bool>,
        showsSearchScopes: Bool,
        widenedToAllNotes: Bool,
        onWillCreateNote: @escaping () -> Void,
        onCreatedNote: @escaping (UUID) -> Void,
        subfolders: [SubfolderItem],
        folderPath: Binding<[FolderLink]>?
    ) {
        self.scope = scope
        self._selectedNoteID = selectedNoteID
        self.reconcilesSelection = reconcilesSelection
        self.listsSubfolders = listsSubfolders
        self.title = title
        self.hasDeletedFolders = hasDeletedFolders
        self.searchField = searchField
        self.searchText = query
        self.clearSearch = clearSearch
        self.presentSearch = presentSearch
        self.dismissSearch = dismissSearch
        self._isSearchPresented = isSearchPresented
        self.searchFocusRequestID = searchFocusRequestID
        self.isSearching = isSearching
        self._searchEverywhere = searchEverywhere
        self.showsSearchScopes = showsSearchScopes
        self.onWillCreateNote = onWillCreateNote
        self.onCreatedNote = onCreatedNote
        self.subfolders = subfolders
        self.folderPath = folderPath
        // The rows only need titles, previews, and dates. A search also reads the bodies.
        _pinned = Query(scope.fetchDescriptor(isPinned: true, widenedToAllNotes: widenedToAllNotes, includesBody: isSearching))
        _unpinned = Query(scope.fetchDescriptor(isPinned: false, widenedToAllNotes: widenedToAllNotes, includesBody: isSearching))
        _untitled = Query(filter: scope.untitledPredicate)
    }

    private var showsSubfolders: Bool {
        SubfolderListing.isShown(
            isCompactWidth: listsSubfolders,
            isSearching: isSearching,
            hasSubfolders: !subfolders.isEmpty
        )
    }

    /// Whether this scope already has an empty note, disabling New Note as in Apple Notes.
    /// Checks the tiny untitled query plus the selected note so clearing an existing note disables New Note immediately.
    private var hasEmptyNote: Bool {
        guard scope != .trash else { return false }
        if liveUntitled.contains(where: \.isEmpty) { return true }
        if let selectedNoteID,
           let selected = livePinned.first(where: { $0.id == selectedNoteID })
               ?? liveUnpinned.first(where: { $0.id == selectedNoteID }),
           scope.contains(selected),
           selected.isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        let currentPinned = livePinned
        let currentUnpinned = liveUnpinned
        let loaded = currentPinned + currentUnpinned
        let currentResults: [Note] = isSearching
            ? NoteFilter.apply(to: loaded, scope: scope, query: searchText, searchEverywhere: searchEverywhere)
            : loaded
        // Whether the open note is still part of this place. A search narrows what the list shows, not what is open, so
        // this looks at the notes the scope loads, before the search filters them: only a note that was trashed or moved
        // away closes the editor.
        let isSelectedNotePresent = selectedNoteID.map { id in
            loaded.contains { $0.id == id }
        } ?? true

        noteList(results: currentResults, loaded: loaded, pinned: currentPinned, unpinned: currentUnpinned, now: now)
            // The headings and the dates in the rows are by calendar day, so the list only has to be rebuilt at midnight.
            // Rebuilding it on a timer has the table lay its rows out again while the notes are being edited.
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) { now = .now }
            }
            .onChange(of: isSelectedNotePresent || !reconcilesSelection, initial: true) {
                // A note that left the list (trashed, moved, no longer matching) cannot stay selected.
                if !isSelectedNotePresent && reconcilesSelection {
                    selectedNoteID = nil
                }
            }
    }

    private func listSelection(loaded: [Note]) -> Binding<UUID?> {
        Binding(
            get: { selectedNoteID },
            set: { newValue in
                #if os(macOS)
                if newValue == nil,
                   let current = selectedNoteID,
                   loaded.contains(where: { $0.id == current }) {
                    return
                }
                #endif
                selectedNoteID = newValue
            }
        )
    }

    private func noteList(results: [Note], loaded: [Note], pinned: [Note], unpinned: [Note], now: Date) -> some View {
        List(selection: listSelection(loaded: loaded)) {
            if scope == .trash && !results.isEmpty {
                Text("Notes are permanently deleted after \(Library.trashRetentionDays) days.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            }

            #if os(iOS)
            if showsSubfolders {
                headedSection(Label("Folders", systemImage: "folder")) {
                    ForEach(subfolders) { SubfolderRow(item: $0, folderPath: folderPath) }
                }
            }
            #endif

            if isSearching {
                // Ranked matches, not grouped: the order says how well each note matches.
                #if os(iOS)
                // A section with a heading like every other group in this list: the heading is what spaces the card below
                // the search scopes, and it says how many notes matched.
                headedSection(Text("^[\(results.count) note](inflect: true)")) {
                    ForEach(rowItems(for: results)) { row($0, now: now) }
                }
                #else
                ForEach(rowItems(for: results)) { row($0, now: now) }
                #endif
            } else {
                #if os(macOS)
                ForEach(groupedRows(pinned: pinned, unpinned: unpinned, now: now)) { entry in
                    switch entry {
                    case .heading(let heading):
                        heading.label(calendar: calendar)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                            .accessibilityAddTraits(.isHeader)
                    case .note(let item):
                        row(item, now: now)
                    }
                }
                #else
                if !pinned.isEmpty {
                    headedSection(Label("Pinned", systemImage: "pin.fill")) {
                        ForEach(rowItems(for: pinned)) { row($0, now: now) }
                    }
                }
                dateSections(for: unpinned, now: now)
                #endif
            }
        }
        #if os(macOS)
        // AppKit's SwiftUI-backed `NSTableView` can leave `ListTableRowView` frames permanently
        // out of sync with `table.rect(ofRow:)` when mixed-height grouped rows update inside an
        // animated transaction (including `withAnimation` around SwiftData edits).
        .transaction { transaction in
            transaction.disablesAnimations = true
            transaction.animation = nil
        }
        #else
        // Set, not left to the container: a list pushed onto a navigation stack resolves to the grouped style on its own,
        // so the list that opened the folder would differ from the ones pushed after it. Cards, like the sidebar.
        .listStyle(.insetGrouped)
        #endif
        .navigationTitle(title)
        #if os(macOS)
        // As in Apple Notes, the title carries the number of notes under it.
        .navigationSubtitle(Text("^[\(results.count) note](inflect: true)"))
        .safeAreaBar(edge: .top) {
            if isSearchPresented || isSearching {
                MacNoteSearchBar(
                    text: searchField,
                    searchEverywhere: $searchEverywhere,
                    showsSearchScopes: showsSearchScopes,
                    scopeTitle: title,
                    focus: $isMacSearchFocused,
                    onClear: clearSearch,
                    onClose: {
                        isMacSearchFocused = false
                        dismissSearch()
                    }
                )
            }
        }
        .focusedSceneValue(\.searchNotes, SearchNotesCommand(run: presentSearch))
        .onChange(of: searchFocusRequestID) {
            guard isSearchPresented else { return }
            Task { @MainActor in isMacSearchFocused = true }
        }
        .onChange(of: scope) {
            isMacSearchFocused = false
            isSearchPresented = false
        }
        #else
        .searchable(text: searchField, placement: searchFieldPlacement, prompt: "Search notes")
        .searchScopes($searchEverywhere) {
            if showsSearchScopes {
                Text("All Notes").tag(true)
                title.tag(false)
            }
        }
        .searchPresentationToolbarBehavior(usesCompactBars ? .automatic : .avoidHidingContent)
        #endif
        .toolbar {
            if scope == .trash {
                ToolbarItem(placement: .primaryAction) {
                    Button("Empty Recently Deleted", systemImage: "trash.slash") { confirmsEmptyTrash = true }
                        .disabled(pinned.isEmpty && unpinned.isEmpty && !hasDeletedFolders)
                        // On the button that asks, so the system anchors the dialog to it.
                        .confirmationDialog("Delete all notes and folders in Recently Deleted forever?", isPresented: $confirmsEmptyTrash, titleVisibility: .visible) {
                            Button("Delete Forever", role: .destructive) {
                                selectedNoteID = nil
                                do {
                                    try withAnimation(reduceMotion ? nil : .default) {
                                        _ = try library.emptyTrash()
                                        try context.save()
                                    }
                                } catch {
                                    context.rollback()
                                    errorMessage = error.localizedDescription
                                }
                            }
                        } message: {
                            Text("These items can’t be recovered.")
                        }
                }
            } else {
                #if os(macOS)
                // At the list column's leading edge, not the window's trailing edge, which is over the editor.
                // ⌘N lives in FileCommands so it works even when the list column is collapsed.
                ToolbarItem(placement: .navigation) {
                    Button("New Note", systemImage: "square.and.pencil", action: addNote)
                        .disabled(hasEmptyNote)
                }
                #endif
            }
            #if os(macOS)
            // Keep macOS search scoped inside the note-list column rather than expanding the trailing window toolbar.
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: Binding(
                    get: { isSearchPresented || isSearching },
                    set: { active in
                        if active {
                            presentSearch()
                        } else {
                            isMacSearchFocused = false
                            dismissSearch()
                        }
                    }
                )) {
                    Label("Search Notes", systemImage: "magnifyingglass")
                }
                .help("Search Notes")
            }
            #endif
            #if os(iOS)
            if usesCompactBars {
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
            }
            if usesCompactBars || scope != .trash {
                ToolbarSpacer(.flexible, placement: .bottomBar)
            }
            if scope != .trash {
                ToolbarItem(placement: .bottomBar) {
                    Button("New Note", systemImage: "square.and.pencil", action: addNote)
                        .keyboardShortcut("n")
                        .disabled(hasEmptyNote)
                }
            }
            #endif
        }
        .overlay { NoteListEmptyState(isEmpty: results.isEmpty && !showsSubfolders, isSearching: isSearching, searchText: searchText, scope: scope) }
        .newTagPrompt(for: $tagTargetNoteID)
        .noteExport(for: $exportRequest)
        .alert("Unable to Complete Action", item: $errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(verbatim: message)
        }
        #if os(macOS)
        .onDeleteCommand {
            if let note = results.first(where: { !$0.isDeleted && $0.modelContext != nil && $0.id == selectedNoteID }) {
                if note.deletedAt != nil {
                    deleteForeverNoteID = note.id
                } else {
                    trash(note)
                }
            }
        }
        // Fallback sheet for keyboard Delete when the selected row is offscreen; pointer actions anchor on the row itself.
        .deleteForeverConfirmation(for: $deleteForeverNoteID) { deletedID in
            if selectedNoteID == deletedID {
                selectedNoteID = nil
            }
        }
        #endif
    }

    /// Groups `unpinned` notes by calendar bucket while keeping every heading unique even if a transient
    /// SwiftData update briefly delivers rows out of date order.
    private func dateGroups(for unpinned: [Note], now: Date) -> [(group: NoteDateGroup, items: [NoteRowItem])] {
        var groups: [(group: NoteDateGroup, items: [NoteRowItem])] = []
        var indexByGroup: [NoteDateGroup: Int] = [:]
        for run in NoteDateGroup.runs(of: unpinned, date: { scope.sortDate(for: $0) }, now: now, calendar: calendar) {
            let items = rowItems(for: Array(unpinned[run.range]))
            guard !items.isEmpty else { continue }
            if let existingIndex = indexByGroup[run.group] {
                groups[existingIndex].items.append(contentsOf: items)
            } else {
                indexByGroup[run.group] = groups.count
                groups.append((run.group, items))
            }
        }
        return groups
    }

    #if os(macOS)
    /// A single collection gives List each heading and note its own stable row identity.
    private func groupedRows(pinned: [Note], unpinned: [Note], now: Date) -> [GroupedNoteRow] {
        var rows: [GroupedNoteRow] = []
        if !pinned.isEmpty {
            rows.append(.heading(.pinned))
            rows.append(contentsOf: rowItems(for: pinned).map(GroupedNoteRow.note))
        }
        for entry in dateGroups(for: unpinned, now: now) {
            rows.append(.heading(.date(entry.group)))
            rows.append(contentsOf: entry.items.map(GroupedNoteRow.note))
        }
        return rows
    }
    #endif

    #if !os(macOS)
    /// One section per date heading.
    @ViewBuilder
    private func dateSections(for unpinned: [Note], now: Date) -> some View {
        ForEach(dateGroups(for: unpinned, now: now), id: \.group) { entry in
            headedSection(entry.group.title(calendar: calendar)) {
                ForEach(entry.items) { row($0, now: now) }
            }
        }
    }

    #endif

    private func rowItems(for notes: [Note]) -> [NoteRowItem] {
        notes.compactMap { note in
            guard !note.isDeleted, note.modelContext != nil else { return nil }
            return NoteRowItem(id: note.id, note: note)
        }
    }

    #if !os(macOS)
    /// iOS uses native section headers for its grouped note list.
    private func headedSection<Heading: View, Rows: View>(_ heading: Heading, @ViewBuilder rows: () -> Rows) -> some View {
        Section {
            rows()
        } header: {
            heading
        }
        .headerProminence(.increased)
        .listSectionSeparator(.hidden)
    }
    #endif

    private func row(_ item: NoteRowItem, now: Date) -> some View {
        NoteListRow(
            item: item,
            now: now,
            query: searchText,
            showsFolder: scope == .all || isSearching,
            showsPin: isSearching && scope != .trash,
            showsDeletedDate: scope == .trash,
            onRestore: { note in perform { library.restore(note) } },
            onTogglePin: { note in perform { note.setPinned(!note.isPinned) } },
            onTrash: trash,
            onWillDeleteForever: { deletedID in
                if selectedNoteID == deletedID {
                    selectedNoteID = nil
                }
            },
            onNewTag: { note in
                guard !note.isDeleted, note.modelContext != nil else { return }
                tagTargetNoteID = note.id
            },
            onExport: { note, format in
                guard !note.isDeleted, note.modelContext != nil else { return }
                exportRequest = NoteExportRequest(noteID: note.id, format: format)
            },
            onError: { errorMessage = $0 }
        )
    }

    // MARK: Actions

    private func addNote() {
        guard !hasEmptyNote else { return }
        onWillCreateNote()
        do {
            let note = try withAnimation {
                try library.createNote(in: scope)
            }
            try context.save()
            onCreatedNote(note.id)
            // A new empty note cannot match an active text search.
            #if os(macOS)
            isMacSearchFocused = false
            #endif
            dismissSearch()
            selectedNoteID = note.id
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try withAnimation { try action() }
            try context.save()
        } catch {
            context.rollback()
            errorMessage = error.localizedDescription
        }
    }

    private func trash(_ note: Note) {
        guard !note.isDeleted, note.modelContext != nil else { return }
        perform {
            library.delete(note)
        }
    }
}

#if os(macOS)
private struct MacNoteSearchBar: View {
    @Binding var text: String
    @Binding var searchEverywhere: Bool
    let showsSearchScopes: Bool
    let scopeTitle: Text
    var focus: FocusState<Bool>.Binding
    let onClear: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search notes", text: $text)
                    .textFieldStyle(.plain)
                    .focused(focus)
                    .onAppear {
                        Task { @MainActor in focus.wrappedValue = true }
                    }
                    .onExitCommand(perform: onClose)
                if !text.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") {
                        onClear()
                        focus.wrappedValue = true
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.fill.tertiary, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(.quaternary)
            }

            if showsSearchScopes {
                Picker("Search Scope", selection: $searchEverywhere) {
                    Text("All Notes")
                        .lineLimit(1)
                        .tag(true)
                    scopeTitle
                        .lineLimit(1)
                        .tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minWidth: 0, maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

private enum NoteListHeading: Hashable {
    case pinned
    case date(NoteDateGroup)

    @ViewBuilder func label(calendar: Calendar) -> some View {
        switch self {
        case .pinned: Label("Pinned", systemImage: "pin.fill")
        case .date(let group): group.title(calendar: calendar)
        }
    }
}

private enum GroupedNoteRow: Identifiable {
    enum ID: Hashable {
        case heading(NoteListHeading)
        case note(UUID)
    }

    case heading(NoteListHeading)
    case note(NoteRowItem)

    var id: ID {
        switch self {
        case .heading(let heading): .heading(heading)
        case .note(let item): .note(item.id)
        }
    }
}
#endif

// MARK: - Subviews

private struct NoteListRow: View {
    let item: NoteRowItem
    let now: Date
    let query: String
    let showsFolder: Bool
    let showsPin: Bool
    let showsDeletedDate: Bool
    let onRestore: (Note) -> Void
    let onTogglePin: (Note) -> Void
    let onTrash: (Note) -> Void
    let onWillDeleteForever: (UUID) -> Void
    let onNewTag: (Note) -> Void
    let onExport: (Note, NoteExportFormat) -> Void
    let onError: (String) -> Void

    @State private var deleteForeverNoteID: UUID?

    var body: some View {
        let note = item.note
        let isLive = !note.isDeleted && note.modelContext != nil
        let isTrashed = isLive && note.deletedAt != nil
        NavigationLink(value: item.id) {
            NoteRow(
                note: note,
                now: now,
                query: query,
                showsFolder: showsFolder,
                showsPin: showsPin,
                showsDeletedDate: showsDeletedDate
            )
        }
        // Dragged onto a folder, tag, or Recently Deleted in the sidebar. A deleted note cannot be filed, so it is not dragged.
        .modifier(DragsNote(id: item.id, title: isLive ? note.title : "", isEnabled: isLive && !isTrashed))
        .swipeActions(edge: .leading) {
            if isTrashed {
                Button("Restore", systemImage: "arrow.up.bin") { onRestore(note) }
                    .labelStyle(.iconOnly)
            } else if isLive {
                Button(note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin") {
                    onTogglePin(note)
                }
                .labelStyle(.iconOnly)
            }
        }
        // Permanent deletion opens a confirmation dialog, so disallow full-swipe to prevent UIKit from
        // dismissing the row before confirmation.
        .swipeActions(edge: .trailing, allowsFullSwipe: isLive && !isTrashed) {
            if isTrashed {
                // Not `.destructive`: that makes the list remove the row at once, but the note only goes after the
                // confirmation, so the row count would be wrong when the deletion lands.
                Button("Delete", systemImage: "trash") { deleteForeverNoteID = item.id }
                    .tint(.red)
                    .labelStyle(.iconOnly)
            } else if isLive {
                Button("Delete", systemImage: "trash", role: .destructive) { onTrash(note) }
                    .labelStyle(.iconOnly)
            }
        }
        .contextMenu {
            if isLive {
                NoteActionsMenu(
                    note: note,
                    onNewTag: { onNewTag(note) },
                    onExport: { onExport(note, $0) },
                    onDeleteForever: { deleteForeverNoteID = item.id },
                    onError: onError
                )
            }
        }
        // On the row, not the list: the system anchors the popover to the view it is attached to.
        .deleteForeverConfirmation(for: $deleteForeverNoteID, onWillDelete: onWillDeleteForever)
    }
}

/// Makes a row draggable as a note reference, unless it is switched off.
private struct DragsNote: ViewModifier {
    let id: UUID
    let title: String
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.draggable(NoteReference(id: id)) {
                NoteDragPreview(title: title)
            }
        } else {
            content
        }
    }
}

/// A compact drag badge so dragging a note over the sidebar does not obscure neighboring folders.
struct NoteDragPreview: View {
    let title: String

    var body: some View {
        Label {
            if title.isEmpty {
                Text("New Note")
            } else {
                Text(verbatim: title)
            }
        } icon: {
            Image(systemName: "note.text")
                .foregroundStyle(.secondary)
        }
        .font(.callout.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.background, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(.separator)
        }
        .frame(maxWidth: 180)
    }
}

private struct NoteListEmptyState: View {
    let isEmpty: Bool
    let isSearching: Bool
    let searchText: String
    let scope: NoteScope

    var body: some View {
        if isEmpty {
            if isSearching {
                ContentUnavailableView.search(text: searchText)
            } else {
                switch scope {
                case .trash:
                    ContentUnavailableView("Nothing Deleted", systemImage: "trash", description: Text("Deleted notes stay here for \(Library.trashRetentionDays) days."))
                case .all, .unfiled, .folder, .tag:
                    Text("No Notes")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

#Preview("With a selected note") {
    let container: ModelContainer
    do { container = try NotesStore.makeContainer(inMemory: true) } catch { fatalError("\(error)") }
    let library = Library(context: container.mainContext)
    let work = try? library.createFolder(named: "Work")
    let plan = library.createNote(body: "# Launch plan\nShip the editor and the sidebar.", in: work)
    plan.setPinned(true)
    library.createNote(body: "# Ideas\nA notes app with code blocks.")
    library.createNote(body: "# Groceries\nmilk eggs")
    return NavigationStack {
        NoteListView(scope: .all, selectedNoteID: .constant(plan.id))
    }
    .modelContainer(container)
}
