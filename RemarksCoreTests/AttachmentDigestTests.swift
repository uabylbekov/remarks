import Foundation
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import RemarksCore

/// The editor redraws its attachments when this number changes, so it has to change for exactly the edits a reader can see.
@Suite("Note attachment digest")
@MainActor
struct AttachmentDigestTests {
    private func makeNote() throws -> (Note, AttachmentStore) {
        let context = ModelContext(try NotesStore.makeContainer(inMemory: true))
        return (Library(context: context).createNote(), AttachmentStore(context: context))
    }

    private func addFile(_ store: AttachmentStore, to note: Note, name: String, bytes: [UInt8] = [1, 2, 3]) throws -> RemarksCore.Attachment {
        try store.add(data: Data(bytes), fileName: name, typeIdentifier: UTType.data.identifier, to: note)
    }

    @Test("A note with no attachments has the same digest each time it is read")
    func digestIsStable() throws {
        let (note, _) = try makeNote()
        #expect(note.attachmentDigest == note.attachmentDigest)
    }

    @Test("Adding an attachment changes the digest")
    func addingChangesTheDigest() throws {
        let (note, store) = try makeNote()
        let before = note.attachmentDigest
        _ = try addFile(store, to: note, name: "a.bin")
        #expect(note.attachmentDigest != before)
    }

    @Test("Removing an attachment changes the digest")
    func removingChangesTheDigest() throws {
        let (note, store) = try makeNote()
        let attachment = try addFile(store, to: note, name: "a.bin")
        let before = note.attachmentDigest
        store.context.delete(attachment)
        try store.context.save()
        #expect(note.attachmentDigest != before)
    }

    @Test("Renaming an attachment changes the digest")
    func renamingChangesTheDigest() throws {
        let (note, store) = try makeNote()
        let attachment = try addFile(store, to: note, name: "a.bin")
        let before = note.attachmentDigest
        attachment.fileName = "b.bin"
        #expect(note.attachmentDigest != before)
    }

    @Test("An attachment whose file has not arrived yet gives a different digest than once it has")
    func dataArrivingChangesTheDigest() throws {
        let (note, store) = try makeNote()
        let attachment = try addFile(store, to: note, name: "a.bin")
        let withData = note.attachmentDigest
        attachment.data = nil
        #expect(note.attachmentDigest != withData)
    }

    @Test("A note that was deleted from its store has the digest zero")
    func deletedNoteHasDigestZero() throws {
        let (note, store) = try makeNote()
        _ = try addFile(store, to: note, name: "a.bin")
        store.context.delete(note)
        try store.context.save()
        #expect(note.attachmentDigest == 0)
    }

    @Test("A stored file may be twice the limit before it is read, because images shrink when they are added")
    func sourceLimitIsTwiceTheStoredLimit() {
        #expect(AttachmentLimits.maxSourceBytes == AttachmentLimits.maxFileBytes * 2)
    }
}
