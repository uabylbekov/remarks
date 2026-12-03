import Testing
import Foundation
import CoreGraphics
import ImageIO
import SwiftData
import RemarksCore
@testable import Remarks

@MainActor
struct AttachmentPreviewTests {
    @Test("A photo is cached at the pixel size it is drawn at, so drawing it needs no scaling",
          arguments: [
              // A landscape photo fills the column: 363 points at 3x.
              (CGSize(width: 4000, height: 3000), CGFloat(363), CGFloat(3), 1089),
              // A portrait photo is limited by the maximum picture height: 280 points at 3x.
              (CGSize(width: 3000, height: 4000), CGFloat(363), CGFloat(3), 840),
              // A small photo is never cached above its own size.
              (CGSize(width: 300, height: 200), CGFloat(363), CGFloat(3), 300),
              // A wide picture in a very wide column is limited to the largest cached size.
              (CGSize(width: 8000, height: 2000), CGFloat(900), CGFloat(3), 1600),
              // An unspecified scale (0 before a view joins a window) falls back to 2x instead of caching 1px.
              (CGSize(width: 4000, height: 3000), CGFloat(363), CGFloat(0), 726),
          ])
    func thumbnailSizeMatchesTheDrawnSize(photo: CGSize, columnWidth: CGFloat, scale: CGFloat, expected: Int) {
        #expect(AttachmentCatalog.thumbnailPixels(for: photo, columnWidth: columnWidth, scale: scale) == expected)
    }

    @Test("A decoded photo is cached as 8-bit Display P3 at its thumbnail size, so drawing it needs no color conversion")
    func decodedPhotoIsCachedInTheDrawingFormat() throws {
        // A 16-bit Adobe RGB photo: neither its depth nor its color space is what the text layer draws in.
        let space = try #require(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        let context = try #require(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 16,
                                            bytesPerRow: 0, space: space, bitmapInfo: info))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        let photo = try #require(context.makeImage())
        let encoded = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, photo, nil)
        #expect(CGImageDestinationFinalize(destination))

        let cached = try #require(AttachmentCatalog.decode(encoded as Data, maxPixels: 40))

        #expect(cached.width == 40)
        #expect(cached.height == 20)
        #expect(cached.bitsPerComponent == 8)
        #expect(cached.colorSpace?.name == CGColorSpace.displayP3)
    }

    @Test func aPDFGetsASmallDocumentPreview() async throws {
        let output = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: output))
        var page = CGRect(x: 0, y: 0, width: 300, height: 400)
        let pdf = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
        pdf.beginPDFPage(nil)
        pdf.setFillColor(CGColor(gray: 1, alpha: 1))
        pdf.fill(page)
        pdf.setFillColor(CGColor(gray: 0.2, alpha: 1))
        pdf.fill(CGRect(x: 30, y: 300, width: 240, height: 30))
        pdf.endPDFPage()
        pdf.closePDF()

        let id = UUID()
        defer {
            try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory
                .appendingPathComponent(id.uuidString, isDirectory: true))
        }
        let preview = try #require(await DocumentThumbnails.generate(id: id, fileName: "Preview.pdf", data: output as Data))
        #expect(preview.width > 0 && preview.height > 0)
        #expect(preview.width <= 168 && preview.height <= 192)
    }

    @Test func archivesKeepTheirIconWithoutRequestingAPreview() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote()
        let archive = try AttachmentStore(context: store.mainContext).add(
            data: Data([1, 2, 3]), fileName: "Archive.zip", typeIdentifier: "public.zip-archive", to: note
        )
        let catalog = AttachmentCatalog(note: { note })
        catalog.refreshSnapshot()
        let display = try #require(catalog.display(for: archive.id))
        #expect(display.hasData)
        #expect(display.image == nil)
        #expect(!display.isImage)
        catalog.reset()
    }
}
