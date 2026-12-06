import Foundation
import SwiftData
import Testing
@testable import RemarksCore

@Suite("Folder navigation")
struct FolderNavigationTests {
    @Test("Pushing a subfolder makes it the selected and saved location without replacing the stack root")
    func pushedFolderIsSelected() {
        let parent = UUID()
        let child = UUID()
        var navigation = FolderNavigation(root: .folder(parent))
        navigation.path.append(FolderLink(id: child))

        #expect(navigation.selection == .folder(child))
        #expect(navigation.selection?.storageKey == NoteScope.folder(child).storageKey)
        #expect(navigation.root == .folder(parent))
    }

    @Test("Pushing a folder keeps the split view's sidebar selection at the stack root")
    func pushingPreservesSplitViewSelection() {
        let parent = UUID()
        let child = UUID()
        var navigation = FolderNavigation(root: .folder(parent))
        let sidebarSelection = navigation.sidebarSelection

        navigation.path.append(FolderLink(id: child))

        #expect(navigation.sidebarSelection == sidebarSelection)
        #expect(navigation.selection == .folder(child))
    }

    @Test("Widening the window shows the visible folder as the column root without changing its saved location")
    func wideningShowsCurrentFolderAsRoot() {
        let parent = UUID()
        let child = UUID()
        var navigation = FolderNavigation(root: .folder(parent))
        navigation.path = [FolderLink(id: child)]
        let savedSelection = navigation.selection

        navigation.showCurrentFolderAsRoot()

        #expect(navigation.root == .folder(child))
        #expect(navigation.sidebarSelection == .folder(child))
        #expect(navigation.selection == savedSelection)
        #expect(navigation.path.isEmpty)
    }

    @Test("Going back selects the previous folder and finally the root")
    func poppingSelectsPreviousFolder() {
        let parent = UUID()
        let child = UUID()
        let grandchild = UUID()
        var navigation = FolderNavigation(root: .folder(parent))
        navigation.path = [FolderLink(id: child), FolderLink(id: grandchild)]

        navigation.path.removeLast()
        #expect(navigation.selection == .folder(child))
        navigation.path.removeLast()
        #expect(navigation.selection == .folder(parent))
    }

    @Test("Selecting a place in the sidebar replaces the root and clears pushed folders")
    func sidebarSelectionResetsPath() {
        var navigation = FolderNavigation(root: .folder(UUID()))
        navigation.path = [FolderLink(id: UUID())]

        navigation.sidebarSelection = .all

        #expect(navigation.root == .all)
        #expect(navigation.selection == .all)
        #expect(navigation.path.isEmpty)
    }

    @Test("Writing back the visible destination preserves the pushed folder and its Back path")
    func writingBackCurrentSelectionPreservesPath() {
        let parent = UUID()
        let child = UUID()
        var navigation = FolderNavigation(root: .folder(parent))
        navigation.path = [FolderLink(id: child)]

        navigation.selection = .folder(child)

        #expect(navigation.root == .folder(parent))
        #expect(navigation.path == [FolderLink(id: child)])
        #expect(navigation.selection == .folder(child))
    }

    @Test("Restoring a pushed folder's saved scope keeps its selected note in the restored list")
    @MainActor
    func restoringVisibleFolderKeepsItsNote() throws {
        let container = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: container.mainContext)
        let parent = try library.createFolder(named: "Parent")
        let child = try library.createFolder(named: "Child", in: parent)
        let note = library.createNote(body: "Child note", in: child)
        var navigation = FolderNavigation(root: .folder(parent.id))
        navigation.path = [FolderLink(id: child.id)]
        let savedKey = try #require(navigation.selection?.storageKey)

        let restored = FolderNavigation(root: NoteScope(storageKey: savedKey))

        #expect(restored.selection?.contains(note) == true)
        #expect(restored.root == .folder(child.id))
    }
}
