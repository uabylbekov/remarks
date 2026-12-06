import Testing
import Foundation
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import SwiftData
import RemarksCore
@testable import Remarks
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

extension EditorPresentationTests {
    @Test("Appearance settings preview draws the active code theme card behind its code block")
    func appearancePreviewDrawsCodeThemeCardBackground() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }

        for theme in CodeTheme.builtIn {
            var next = original
            next.codeThemeID = theme.id
            AppearanceModel.shared.settings = next

            for dark in [false, true] {
                let snapshot = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 340, dark: dark)
                let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
                let canvasColor = resolvedRGB(EditorTheme.editorBackground, dark: dark)
                #expect(cardColor != canvasColor)

                // At x = width - 14 (inside the flat top/bottom edges of the 10pt-rounded card and clear of short sample lines),
                // every row from topCardRow to bottomCardRow must have the active code theme card background.
                let edgeInsetX = snapshot.width - 14
                let cardRows = (0..<snapshot.height).filter { y in
                    let p = snapshot.pixel(x: edgeInsetX, y: y)
                    return max(abs(Int(p.0) - Int(cardColor.0)),
                               max(abs(Int(p.1) - Int(cardColor.1)),
                                   abs(Int(p.2) - Int(cardColor.2)))) <= 4
                }
                let topCardRow = try #require(cardRows.first, "\(theme.id) dark=\(dark) missing code theme card background in preview")
                let bottomCardRow = try #require(cardRows.last)
                let midCardRow = (topCardRow + bottomCardRow) / 2

                expectPixel(snapshot.pixel(x: 6, y: midCardRow), matches: cardColor, "\(theme.id) dark=\(dark) preview leading inset")
                expectPixel(snapshot.pixel(x: snapshot.width - 7, y: midCardRow), matches: cardColor, "\(theme.id) dark=\(dark) preview trailing inset")
                expectPixel(snapshot.pixel(x: edgeInsetX, y: max(0, topCardRow - 2)), matches: canvasColor, "\(theme.id) dark=\(dark) prose above card")
                expectPixel(snapshot.pixel(x: 0, y: topCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview top-left corner")
                expectPixel(snapshot.pixel(x: snapshot.width - 1, y: topCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview top-right corner")
                expectPixel(snapshot.pixel(x: 0, y: bottomCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview bottom-left corner")
                expectPixel(snapshot.pixel(x: snapshot.width - 1, y: bottomCardRow), matches: canvasColor, "\(theme.id) dark=\(dark) preview bottom-right corner")
            }
        }
    }

    @Test("Selecting a code theme keeps the theme row dimensions unchanged")
    func themeSelectionKeepsRowDimensions() throws {
        for width: CGFloat in [280, 340, 400, 600] {
            var baseline: CGSize?
            for theme in CodeTheme.builtIn {
                let renderer = ImageRenderer(content: ThemePicker(selection: .constant(theme.id)).frame(width: width))
                renderer.proposedSize = ProposedViewSize(width: width, height: nil)
                let image = try #require(renderer.cgImage)
                let size = CGSize(width: image.width, height: image.height)
                if let baseline {
                    #expect(size == baseline, "Selecting \(theme.id) changes the row size at width \(String(describing: width))")
                } else {
                    baseline = size
                }
            }
        }
    }

    @Test("The Synthwave settings preview renders visible glow in both appearances")
    func synthwavePreviewShowsGlow() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.codeThemeID = "synthwave"
        AppearanceModel.shared.settings = settings
        for dark in [false, true] {
            let normal = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 400, dark: dark)
            let increased = try renderAppearancePreview(revision: AppearanceModel.shared.revision, width: 400, dark: dark, glowEnabled: false)
            #expect(normal.width == increased.width && normal.height == increased.height)
            let changed = zip(normal.pixels, increased.pixels).filter { abs(Int($0) - Int($1)) > 4 }.count
            #expect(changed > 30)
        }
    }

    func renderAppearancePreview(revision: Int, width: CGFloat, dark: Bool, glowEnabled: Bool = true) throws -> BitmapSnapshot {
        let view = AppearancePreview(revision: revision, glowEnabled: glowEnabled)
            .frame(width: width)
            .background(Color(EditorTheme.editorBackground))
            .environment(\.colorScheme, dark ? .dark : .light)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1

        var rendered: CGImage?
        #if canImport(UIKit)
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            rendered = renderer.cgImage
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            rendered = renderer.cgImage
        }
        #endif

        let cgImage = try #require(rendered)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: cgImage.width,
            height: cgImage.height,
            bitsPerComponent: 8,
            bytesPerRow: cgImage.width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        return BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)
    }

    struct BitmapSnapshot {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func pixel(x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
            let cx = min(max(x, 0), width - 1)
            let cy = min(max(y, 0), height - 1)
            let offset = (cy * width + cx) * 4
            return (pixels[offset], pixels[offset + 1], pixels[offset + 2])
        }
    }

    func renderFragments(_ fragments: [NSTextLayoutFragment], width: Int, height: Int, dark: Bool) throws -> BitmapSnapshot {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        func drawAll() {
            context.setFillColor(EditorTheme.editorBackground.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for fragment in fragments {
                fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context)
            }
        }

        #if canImport(UIKit)
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            UIGraphicsPushContext(context)
            drawAll()
            UIGraphicsPopContext()
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            drawAll()
            NSGraphicsContext.restoreGraphicsState()
        }
        #endif
        return BitmapSnapshot(width: width, height: height, pixels: pixels)
    }

    func resolvedRGB(_ color: EditorColor, dark: Bool) -> (UInt8, UInt8, UInt8) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var components: [CGFloat] = [0, 0, 0, 1]
        #if canImport(UIKit)
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        if let converted = resolved.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
           let values = converted.components, values.count >= 3 {
            components = values
        }
        #else
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let converted = color.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
               let values = converted.components, values.count >= 3 {
                components = values
            }
        }
        #endif
        return (
            UInt8((min(max(components[0], 0), 1) * 255).rounded()),
            UInt8((min(max(components[1], 0), 1) * 255).rounded()),
            UInt8((min(max(components[2], 0), 1) * 255).rounded())
        )
    }

    func expectPixel(_ actual: (UInt8, UInt8, UInt8), matches expected: (UInt8, UInt8, UInt8),
                             _ context: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let diff = max(abs(Int(actual.0) - Int(expected.0)),
                       max(abs(Int(actual.1) - Int(expected.1)),
                           abs(Int(actual.2) - Int(expected.2))))
        #expect(diff <= 4, "\(context): expected \(expected), got \(actual)", sourceLocation: sourceLocation)
    }

}
