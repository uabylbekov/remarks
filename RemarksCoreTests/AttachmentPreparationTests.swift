import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import RemarksCore

/// Downscaling and re-encoding a photo takes long enough to freeze the editor, so it is a step of its own that needs
/// no model context and can run off the main thread. Storing the result in a note is the quick step after it.
@Suite("Attachment preparation")
struct AttachmentPreparationTests {
    private static func pngData(width: Int, height: Int, opaque: Bool = true) throws -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @Test("A large photo is downscaled by preparing it, with no note or model context involved")
    func preparingDownscalesWithoutAContext() throws {
        let data = try Self.pngData(width: 4000, height: 1000)
        let prepared = try AttachmentStore.prepare(data: data, fileName: "Wide.png", typeIdentifier: UTType.png.identifier)
        #expect(prepared.pixelWidth == AttachmentLimits.maxImagePixels)
        #expect(prepared.pixelHeight == AttachmentLimits.maxImagePixels / 4)
        #expect(prepared.typeIdentifier == UTType.jpeg.identifier)
        #expect(prepared.data.count < data.count)
    }

    @Test("Preparing can run on a background thread")
    func preparingRunsOffTheMainThread() async throws {
        let data = try Self.pngData(width: 3000, height: 3000)
        let outcome = await Task.detached {
            (Thread.isMainThread, try? AttachmentStore.prepare(data: data, fileName: "Big.png", typeIdentifier: UTType.png.identifier))
        }.value
        #expect(outcome.0 == false)
        #expect(outcome.1?.pixelWidth == AttachmentLimits.maxImagePixels)
    }

    @Test("A file that is not an image is kept as it is")
    func aPlainFileIsKeptAsItIs() throws {
        let data = Data([1, 2, 3])
        let prepared = try AttachmentStore.prepare(data: data, fileName: "x.bin", typeIdentifier: UTType.data.identifier)
        #expect(prepared.data == data)
        #expect(prepared.pixelWidth == 0)
        #expect(prepared.pixelHeight == 0)
    }

    @Test("Empty data, unreadable images and files over the limit are refused when preparing")
    func preparingRefusesWhatCannotBeStored() {
        #expect(throws: AttachmentError.unreadable) {
            try AttachmentStore.prepare(data: Data(), fileName: "x", typeIdentifier: UTType.data.identifier)
        }
        #expect(throws: AttachmentError.unreadable) {
            try AttachmentStore.prepare(data: Data([1, 2, 3]), fileName: "x.png", typeIdentifier: UTType.png.identifier)
        }
        #expect(throws: AttachmentError.tooLarge) {
            try AttachmentStore.prepare(data: Data(count: AttachmentLimits.maxFileBytes + 1), fileName: "big", typeIdentifier: UTType.data.identifier)
        }
    }

    @MainActor
    @Test("Inserting a prepared attachment links it to the note")
    func insertingLinksTheNote() throws {
        let context = ModelContext(try NotesStore.makeContainer(inMemory: true))
        let note = Library(context: context).createNote()
        let prepared = try AttachmentStore.prepare(data: Data([1, 2, 3]), fileName: "Plan.pdf", typeIdentifier: UTType.pdf.identifier)
        let attachment = try AttachmentStore(context: context).insert(prepared, into: note)
        #expect(attachment.note === note)
        #expect(attachment.fileName == "Plan.pdf")
        #expect(attachment.data == Data([1, 2, 3]))
        #expect(note.attachments?.count == 1)
    }

    @MainActor
    @Test("Inserting into a note that already has twenty attachments is refused")
    func insertingRespectsThePerNoteLimit() throws {
        let context = ModelContext(try NotesStore.makeContainer(inMemory: true))
        let note = Library(context: context).createNote()
        let store = AttachmentStore(context: context)
        let prepared = try AttachmentStore.prepare(data: Data([1]), fileName: "f", typeIdentifier: UTType.data.identifier)
        for _ in 0..<AttachmentLimits.maxPerNote { try store.insert(prepared, into: note) }
        #expect(throws: AttachmentError.tooMany) { try store.insert(prepared, into: note) }
        #expect(note.attachments?.count == AttachmentLimits.maxPerNote)
    }
}
