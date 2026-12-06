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
    #if canImport(UIKit)
    @Test("Appearance settings preview sits on the editor's background, and the Standard dark code card stands out from it")
    func appearanceSettingsPreviewSitsOnTheEditorBackgroundAndContrastsWithStandardDarkCard() async throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var next = original
        next.codeThemeID = CodeTheme.standard.id
        AppearanceModel.shared.settings = next

        for dark in [false, true] {
            let host = UIHostingController(rootView: NavigationStack {
                AppearanceSettingsView()
            })
            host.overrideUserInterfaceStyle = dark ? .dark : .light
            let presenter = UIViewController()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = dark ? .dark : .light
            window.rootViewController = presenter
            window.isHidden = false
            defer {
                presenter.dismiss(animated: false)
                window.isHidden = true
                window.rootViewController = nil
            }

            presenter.present(host, animated: false)
            try await waitForUIState {
                window.layoutIfNeeded()
                host.view.layoutIfNeeded()
                return host.view.window != nil && host.view.bounds.width > 0 && host.view.bounds.height > 0
            }
            try await waitForLayoutAndAnimations(in: host.view)

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: host.view.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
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
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            let cardColor = resolvedRGB(EditorTheme.codeBackground, dark: dark)
            let cardX = snapshot.width - 50
            // The first unbroken run of card-colored rows is the Standard code card (in Dark Mode the cells of the sections
            // below have the same color, so only the first run counts; in Light Mode it starts at the top, as the card
            // matches the Form backdrop there, and still ends where the card ends).
            let matching = (0..<snapshot.height).filter { y in
                let p = snapshot.pixel(x: cardX, y: y)
                return max(abs(Int(p.0) - Int(cardColor.0)),
                           max(abs(Int(p.1) - Int(cardColor.1)),
                               abs(Int(p.2) - Int(cardColor.2)))) <= 4
            }
            var lastCardRow = try #require(matching.first, "dark=\(dark) Preview card row not found")
            for y in matching.dropFirst() {
                guard y == lastCardRow + 1 else { break }
                lastCardRow = y
            }

            // Below the code card, inside the row's own padding, the row shows the editor's background as it resolves in
            // the sheet (white in Light Mode; the sheet's own level in Dark Mode), not the grouped cell color.
            let editorBackground = host.traitCollection.resolvedRGB(EditorTheme.editorBackground)
            let rowBottomPadding = snapshot.pixel(x: snapshot.width / 2, y: lastCardRow + 6)
            expectPixel(rowBottomPadding, matches: editorBackground, "dark=\(dark) Preview row shows the editor background")

            if dark {
                let diff = max(abs(Int(editorBackground.0) - Int(cardColor.0)),
                               max(abs(Int(editorBackground.1) - Int(cardColor.1)),
                                   abs(Int(editorBackground.2) - Int(cardColor.2))))
                #expect(diff >= 12, "Preview background \(editorBackground) blends with Standard dark code card \(cardColor)")
            }
        }
    }

    @Test("A code theme is chosen through one system menu")
    func themeSelectionUsesSystemMenu() throws {
        let host = UIHostingController(rootView: Form {
            ThemePicker(selection: .constant(CodeTheme.standard.id))
        })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func menuButtons(in view: UIView) -> [UIButton] {
            let own = (view as? UIButton).map { $0.showsMenuAsPrimaryAction ? [$0] : [] } ?? []
            return own + view.subviews.flatMap { menuButtons(in: $0) }
        }
        #expect(menuButtons(in: host.view).count == 1)
    }

    @Test("Keyboard formatting controls remain legible in light, dark, and increased contrast")
    func keyboardFormattingBarActiveButtonContrastsAcrossAppearances() async throws {
        let commands = EditorCommands()
        commands.activeCommands = [.bold]

        struct Variant {
            let name: String
            let dark: Bool
            let highContrast: Bool
            let tint: UIColor?
        }

        let variants: [Variant] = [
            Variant(name: "light-default", dark: false, highContrast: false, tint: nil),
            Variant(name: "dark-default", dark: true, highContrast: false, tint: nil),
            Variant(name: "light-contrast", dark: false, highContrast: true, tint: nil),
            Variant(name: "dark-contrast", dark: true, highContrast: true, tint: nil),
        ]

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        for variant in variants {
            let bar = KeyboardFormattingBar(commands: commands, perform: { _ in }, attach: { _ in })
                .frame(width: 390, alignment: .leading)
                .background(variant.dark ? Color.black : Color.white)
                .tint(variant.tint.map(Color.init(uiColor:)))
            let host = UIHostingController(rootView: bar)
            host.safeAreaRegions = []
            host.sizingOptions = .intrinsicContentSize
            host.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            host.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal

            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 200, width: 390, height: 52)
            window.backgroundColor = variant.dark ? .black : .white
            window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            window.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }

            try await settleUI(in: window)
            host.view.layoutIfNeeded()

            let size = window.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = scene.screen.scale
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let scale = cgImage.width / Int(size.width)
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
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            // Layout horizontally: 8 (outer pad) + 6 (scroll pad) + 44 (heading) + 44 (bold) => bold center at x = 80pt.
            // Vertically centered in the 44pt bar above the 8pt bottom padding.
            // Sample fill in the lower ring of the 34pt button circle (y = 33pt), below the glass top highlight and glyph.
            let boldCenterX = 80 * scale
            let headingCenterX = 36 * scale
            let barMidY = 22 * scale
            let fillSampleY = barMidY + 11 * scale

            func rgb(_ p: (UInt8, UInt8, UInt8)) -> RGB {
                RGB(red: Double(p.0) / 255, green: Double(p.1) / 255, blue: Double(p.2) / 255)
            }

            let fillSample = snapshot.pixel(x: boldCenterX, y: fillSampleY)
            let capsuleSample = snapshot.pixel(x: headingCenterX, y: fillSampleY)
            var bestSymbolPixel = fillSample
            var bestContrast = 1.0
            for y in (barMidY - 8 * scale)...(barMidY + 8 * scale) {
                for x in (boldCenterX - 8 * scale)...(boldCenterX + 8 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(fillSample))
                    if c > bestContrast {
                        bestContrast = c
                        bestSymbolPixel = p
                    }
                }
            }
            #expect(bestContrast >= 3.0, "\(variant.name): active symbol \(bestSymbolPixel) lacks 3:1 contrast over fill \(fillSample) (ratio=\(bestContrast))")
            // Inactive heading button symbol contrasts against the capsule background and stays neutral primary ink.
            var bestInactivePixel = capsuleSample
            var bestInactiveContrast = 1.0
            for y in (barMidY - 8 * scale)...(barMidY + 8 * scale) {
                for x in (headingCenterX - 11 * scale)...(headingCenterX + 11 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(capsuleSample))
                    if c > bestInactiveContrast {
                        bestInactiveContrast = c
                        bestInactivePixel = p
                    }
                }
            }
            #expect(bestInactiveContrast >= 3.0, "\(variant.name): inactive symbol \(bestInactivePixel) lacks 3:1 contrast over capsule \(capsuleSample) (ratio=\(bestInactiveContrast))")
        }
    }

    @Test("A formatting control keeps native selection and its shared toolbar background", arguments: [false, true])
    func formattingSelectionKeepsSharedToolbarBackground(active: Bool) throws {
        let commands = EditorCommands()
        commands.activeCommands = active ? [.bold] : []
        let host = UIHostingController(rootView: NavigationStack {
            Color.white
                .toolbar { FormattingToolbarContent(commands: commands) }
                .toolbarRole(.editor)
        })
        host.traitOverrides.horizontalSizeClass = .regular
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1100, height: 300)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func controllers(in controller: UIViewController) -> [UIViewController] {
            [controller] + controller.children.flatMap { controllers(in: $0) }
        }
        let items = controllers(in: host).flatMap { controller in
            let item = controller.navigationItem
            return item.centerItemGroups.flatMap(\.barButtonItems)
                + (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? [])
        }
        let bold = try #require(items.first { $0.title == "Bold" || $0.accessibilityLabel == "Bold" })
        #expect(bold.isSelected == active)
        #expect(bold.sharesBackground)
        #expect(!bold.hidesSharedBackground)
    }

    @Test("Formatting controls inherit the same tint as a system toolbar toggle", arguments: [false, true])
    func formattingToolbarInheritsSystemTint(active: Bool) throws {
        let commands = EditorCommands()
        commands.activeCommands = active ? [.bold] : []
        let host = UIHostingController(rootView: NavigationStack {
            Color.clear
                .toolbar {
                    FormattingToolbarContent(commands: commands)
                    ToolbarItemGroup(placement: .secondaryAction) {
                        Toggle(isOn: .constant(active)) {
                            Label("Reference", systemImage: "bold")
                        }
                        .toggleStyle(.button)
                    }
                }
                .toolbarRole(.editor)
        }
        .tint(.yellow))
        host.traitOverrides.horizontalSizeClass = .regular
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1100, height: 300)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func items(in controller: UIViewController) -> [UIBarButtonItem] {
            let item = controller.navigationItem
            return item.centerItemGroups.flatMap(\.barButtonItems)
                + (item.leftBarButtonItems ?? []) + (item.rightBarButtonItems ?? [])
                + controller.children.flatMap { items(in: $0) }
        }
        let toolbarItems = items(in: host)
        let bold = try #require(toolbarItems.first { $0.title == "Bold" || $0.accessibilityLabel == "Bold" })
        let reference = try #require(toolbarItems.first { $0.title == "Reference" || $0.accessibilityLabel == "Reference" })
        #expect(bold.isSelected == reference.isSelected)
        #expect(bold.tintColor == reference.tintColor)
    }

    @Test("iPad formatting controls remain legible with the system tint in light, dark, and increased contrast")
    func ipadFormattingToolbarContrastsAcrossAppearances() async throws {
        let commands = EditorCommands()
        commands.activeCommands = [.bold]

        struct Variant {
            let name: String
            let dark: Bool
            let highContrast: Bool
            let tint: UIColor?
        }

        let variants: [Variant] = [
            Variant(name: "light-default", dark: false, highContrast: false, tint: nil),
            Variant(name: "dark-default", dark: true, highContrast: false, tint: nil),
            Variant(name: "light-contrast", dark: false, highContrast: true, tint: nil),
            Variant(name: "dark-contrast", dark: true, highContrast: true, tint: nil),
        ]

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        for variant in variants {
            let root = NavigationStack {
                Color(variant.dark ? .black : .white)
                    .toolbar {
                        FormattingToolbarContent(commands: commands, isEnabled: true)
                    }
                    .toolbarRole(.editor)
            }
            .tint(variant.tint.map(Color.init(uiColor:)))

            let host = UIHostingController(rootView: root)
            host.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            host.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            host.traitOverrides.horizontalSizeClass = .regular
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 900, height: 140)
            window.overrideUserInterfaceStyle = variant.dark ? .dark : .light
            window.traitOverrides.accessibilityContrast = variant.highContrast ? .high : .normal
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            try await settleUI(in: window)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let cgImage = try #require(image.cgImage)
            let scale = cgImage.width / Int(window.bounds.width)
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
            let snapshot = BitmapSnapshot(width: cgImage.width, height: cgImage.height, pixels: pixels)

            func rgb(_ p: (UInt8, UInt8, UInt8)) -> RGB {
                RGB(red: Double(p.0) / 255, green: Double(p.1) / 255, blue: Double(p.2) / 255)
            }

            @MainActor func barButtonFrames(in view: UIView) -> [CGRect] {
                let name = String(describing: type(of: view))
                let own = name.contains("_UIButtonBarButton") ? [view.convert(view.bounds, to: window)] : []
                return own + view.subviews.flatMap(barButtonFrames(in:))
            }
            let buttons = barButtonFrames(in: window).sorted { $0.minX < $1.minX }
            try #require(buttons.count >= 3, "\(variant.name): expected >= 3 toolbar buttons, got \(buttons.count)")
            let headingFrame = buttons[0]
            let boldFrame = buttons[1]
            let moreFrame = buttons[buttons.count - 1]
            let boldCenterX = Int(boldFrame.midX.rounded()) * scale
            let headingCenterX = Int(headingFrame.midX.rounded()) * scale
            let moreCenterX = Int(moreFrame.midX.rounded()) * scale
            let barCenterY = Int(boldFrame.midY.rounded()) * scale

            let fillSample = snapshot.pixel(x: boldCenterX, y: barCenterY + 11 * scale)
            let capsuleSample = snapshot.pixel(x: headingCenterX, y: barCenterY + 14 * scale)
            #expect(rgb(fillSample).contrast(with: rgb(capsuleSample)) > 1.2,
                    "\(variant.name): active fill \(fillSample) should stand out from toolbar capsule \(capsuleSample)")

            var bestSymbol = fillSample
            var bestContrast = 1.0
            for y in (barCenterY - 8 * scale)...(barCenterY + 8 * scale) {
                for x in (boldCenterX - 12 * scale)...(boldCenterX + 12 * scale) {
                    let p = snapshot.pixel(x: x, y: y)
                    let c = rgb(p).contrast(with: rgb(fillSample))
                    if c > bestContrast {
                        bestContrast = c
                        bestSymbol = p
                    }
                }
            }
            #expect(bestContrast >= 3.0, "\(variant.name): active symbol \(bestSymbol) lacks 3:1 contrast over fill \(fillSample) (ratio=\(bestContrast))")
            // The native toggle chooses symbol ink; contrast remains the contract.

            // Inactive Heading and More buttons keep neutral .primary ink >= 3:1 over toolbar background.
            for (label, cx) in [("Heading", headingCenterX), ("More", moreCenterX)] {
                var bestInactive = capsuleSample
                var inactiveContrast = 1.0
                for y in (barCenterY - 8 * scale)...(barCenterY + 8 * scale) {
                    for x in (cx - 16 * scale)...(cx + 16 * scale) {
                        let p = snapshot.pixel(x: x, y: y)
                        let c = rgb(p).contrast(with: rgb(capsuleSample))
                        if c > inactiveContrast {
                            inactiveContrast = c
                            bestInactive = p
                        }
                    }
                }
                    #expect(inactiveContrast >= 3.0, "\(variant.name) \(label): inactive icon \(bestInactive) lacks 3:1 contrast over \(capsuleSample)")
            }
        }
    }

    @Test(arguments: ["```", "```\n", "```\n\n```\n", "```swift\nlet value = 1\n```"])
    func firstCodeCaretIsInsideNativeFragment(source: String) throws {
        let view = UITextView(usingTextLayoutManager: true)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        view.font = EditorTheme.proseFont
        view.text = source
        view.textContainerInset = .zero
        let manager = try #require(view.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
        preview.reload()
        manager.ensureLayout(for: storage.documentRange)
        let fragment = try #require(manager.textLayoutFragment(for: storage.documentRange.location) as? CodeBlockFragment)
        let bounds = fragment.layoutFragmentFrame
        let caret = view.caretRect(for: view.beginningOfDocument)
        #expect(caret.minY >= bounds.minY)
        #expect(caret.maxY <= bounds.maxY)
        #expect(view.text == source)
    }

    @Test func keyboardInsetLetsTheLastLineScrollAboveTheKeyboard() throws {
        let textView = UITextView(usingTextLayoutManager: true)
        let controller = NativeEditorViewController(textView: textView)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let source = String(repeating: "A line of text\n", count: 70) + "Last line"
        textView.text = source
        controller.view.layoutIfNeeded()
        let manager = try #require(textView.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        textView.layoutIfNeeded()
        controller.updateKeyboardScrollSpace(overlap: 350)
        #expect(textView.adjustedContentInset.bottom >= 374)
        let lastLine = textView.caretRect(for: textView.endOfDocument)
        textView.scrollRectToVisible(lastLine.insetBy(dx: 0, dy: -12), animated: false)
        #expect(lastLine.maxY <= textView.bounds.maxY - textView.adjustedContentInset.bottom)
        #expect(textView.text == source)
        controller.updateKeyboardScrollSpace(overlap: 0)
        #expect(textView.contentInset.bottom == NativeEditorViewController.endOfNoteSpace)
    }

    @Test func surfaceReachesUnderNavigationAndKeepsTextBelowIt() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "Plain container fixture\n" + String(repeating: "line\n", count: 80))
        let host = UIHostingController(rootView: NavigationStack {
            EditorContainer(note: note, rendersMarkdown: false)
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func editor(in controller: UIViewController) -> NativeEditorViewController? {
            if let controller = controller as? NativeEditorViewController { return controller }
            return controller.children.lazy.compactMap { editor(in: $0) }.first
        }
        func navigationBar(in view: UIView) -> UINavigationBar? {
            if let bar = view as? UINavigationBar { return bar }
            return view.subviews.lazy.compactMap { navigationBar(in: $0) }.first
        }
        for size in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844)] {
            window.frame = CGRect(origin: .zero, size: size)
            window.layoutIfNeeded()
            await Task.yield()
            host.view.layoutIfNeeded()
            let native = try #require(editor(in: host))
            let bar = try #require(navigationBar(in: host.view))
            let textView = native.textView
            let editorFrame = textView.convert(textView.bounds, to: host.view)
            let barFrame = bar.convert(bar.bounds, to: host.view)
            // The scroll view fills the screen, so text can scroll under the bars...
            #expect(editorFrame.minY <= barFrame.minY)
            #expect(editorFrame.maxY == host.view.bounds.maxY)
            // ...and its inset keeps the first line clear of them, at rest.
            #expect(textView.adjustedContentInset.top >= barFrame.maxY)
            #expect(textView.contentOffset.y == -textView.adjustedContentInset.top)
        }
    }
    @Test func bridgeRespectsContainerWhenResized() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let note = Library(context: store.mainContext).createNote(body: "# Layout fixture\n" + String(repeating: "line\n", count: 80))
        let host = UIHostingController(rootView: EditorViewport { NoteEditor(note: note, rendersMarkdown: false) }.padding(.top, 64))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func editor(in controller: UIViewController) -> NativeEditorViewController? {
            if let controller = controller as? NativeEditorViewController { return controller }
            return controller.children.lazy.compactMap { editor(in: $0) }.first
        }
        for size in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 390, height: 844)] {
            window.frame = CGRect(origin: .zero, size: size)
            window.layoutIfNeeded()
            await Task.yield()
            host.view.layoutIfNeeded()
            let native = try #require(editor(in: host))
            let frame = native.textView.convert(native.textView.bounds, to: host.view)
            #expect(frame.minY >= 64)
            #expect(frame.maxY <= host.view.bounds.maxY)
            #expect(frame.height > 0)
        }
    }

    nonisolated static let longBlock = "```swift\n" + (0..<80).map { "    let value\($0) = \($0)\n" }.joined() + "```\nAfter"
    nonisolated static let longBlockCaret = (longBlock as NSString).range(of: "let value40 = 40").upperBound

    /// Frames of every layout fragment, in order. Equal frames mean equal layout, so nothing can jump or go missing.
    func fragmentFrames(of view: UITextView) throws -> [CGRect] {
        let manager = try #require(view.textLayoutManager)
        manager.ensureLayout(for: manager.documentRange)
        var frames: [CGRect] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            frames.append(fragment.layoutFragmentFrame)
            return true
        }
        return frames
    }

    func previewedView(_ text: String) throws -> (UITextView, LivePreviewController) {
        let view = UITextView(usingTextLayoutManager: true)
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 500)
        view.font = EditorTheme.proseFont
        view.textContainerInset = .zero
        view.text = text
        let manager = try #require(view.textLayoutManager)
        let storage = try #require(manager.textContentManager as? NSTextContentStorage)
        let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
        preview.reload()
        return (view, preview)
    }

    /// Typing in a code block lays out the same straight away as it does once everything has settled and as the
    /// final text does fresh. A difference is text that jumps or a card that is cut off.
    @Test(arguments: [
        ("```swift\nlet a = 1\n```\nAfter", 18, ["\n"]),
        ("```swift\nlet a = 1\n```\nAfter", 18, ["\n", "x", "\n", "y"]),
        ("Before\n\n```\nx\n```\n\nAfter", 13, ["\n", "\n"]),
        ("```\n\n```", 4, ["a", "\n", "b"]),
        // A long block: the edit restyles a few lines, and the rest of the block must still lay out as before.
        (EditorPresentationTests.longBlock, EditorPresentationTests.longBlockCaret, ["\n", "x", "\n", "y", "\n"]),
    ])
    func editingCodeLaysOutLikeFreshText(source: String, caret: Int, typed: [String]) async throws {
        let (view, preview) = try previewedView(source)
        defer { withExtendedLifetime(preview) {} }
        _ = try fragmentFrames(of: view)
        view.selectedRange = NSRange(location: caret, length: 0)
        for piece in typed {
            view.insertText(piece)
            let immediate = try fragmentFrames(of: view)
            await yieldToUI()
            let settled = try fragmentFrames(of: view)
            let (fresh, freshPreview) = try previewedView(view.text)
            defer { withExtendedLifetime(freshPreview) {} }
            let expected = try fragmentFrames(of: fresh)
            #expect(settled == expected, "settled layout differs from fresh after typing \(piece.debugDescription) in \(source.debugDescription)")
            #expect(immediate == settled, "layout straight after typing \(piece.debugDescription) was stale in \(source.debugDescription)")
        }
    }

    /// Deleting the open note forever must not touch the deleted model while the editor is still on screen.
    @Test func deletingTheOpenNoteForeverTearsDownTheEditor() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let note = library.createNote(body: "Doomed note")
        library.trash(note)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationStack { NoteDetailView(id: note.id) }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        await yieldToUI()
        // Typing leaves an unsaved edit that the editor flushes while it is dismantled.
        func textView(in view: UIView) -> UITextView? {
            if let view = view as? UITextView { return view }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        let typing = try #require(textView(in: host.view))
        typing.insertText(" typed")
        library.deleteForever(note)
        try store.mainContext.save()
        try await settleUI(in: window)
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    /// The Recently Deleted list stays on screen while its notes are deleted forever, one at a time and all at once.
    @Test func deletingForeverFromTheTrashListKeepsTheListAlive() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let notes = (1...4).map { library.createNote(body: "Trashed \($0)") }
        notes.forEach { library.trash($0) }
        try store.mainContext.save()
        let selected = notes[0].id
        let host = UIHostingController(rootView: NavigationStack {
            NoteListView(scope: .trash, selectedNoteID: .constant(selected))
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            try await settleUI(in: window)
        }
        try await settle()
        library.deleteForever(notes[0])
        try store.mainContext.save()
        try await settle()
        _ = try library.emptyTrash()
        try store.mainContext.save()
        try await settle()
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    /// Deleting trashed notes with folders and tags inside a live Sidebar + NoteList keeps both columns stable.
    @Test func deletingTrashedNotesWithFoldersAndTagsKeepsSidebarAndListAlive() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let folder = try library.createFolder(named: "Work")
        let note = library.createNote(body: "# Trashed Note\nSome content", in: folder)
        try library.addTag(named: "urgent", to: note)
        library.trash(note)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationStack {
            VStack {
                SidebarView(selection: .constant(.trash), asksNewFolder: .constant(false))
                NoteListView(scope: .trash, selectedNoteID: .constant(note.id))
            }
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func settle() async throws {
            try await settleUI(in: window)
        }
        try await settle()
        library.deleteForever(note)
        try store.mainContext.save()
        try await settle()
        #expect(try store.mainContext.fetch(FetchDescriptor<Note>()).isEmpty)
    }

    @Test(arguments: [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390), CGSize(width: 820, height: 1180)])
    func nativeSurfaceFillsItsAllocatedViewport(size: CGSize) throws {
        let controller = NativeEditorViewController(textView: UITextView(usingTextLayoutManager: true))
        // A parent stands in for the navigation bar and home indicator, whose safe area the controller must turn into insets.
        let parent = UIViewController()
        parent.addChild(controller)
        controller.view.frame = parent.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        parent.view.addSubview(controller.view)
        controller.didMove(toParent: parent)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = parent
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        parent.additionalSafeAreaInsets = UIEdgeInsets(top: 88, left: 0, bottom: 34, right: 0)
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        #expect(controller.textView.frame == controller.view.bounds)
        #expect(controller.textView.frame.height > 0)
        // The safe area becomes the scroll view's inset, even when the content is shorter than the view.
        #expect(controller.textView.contentInsetAdjustmentBehavior == .always)
        #expect(controller.textView.adjustedContentInset.top >= 88)
        #expect(controller.textView.adjustedContentInset.bottom >= 34)
    }

    @Test("The notes search field appears below the navigation title")
    func notesSearchAppearsBelowNavigationTitle() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let host = UIHostingController(rootView: NavigationSplitView(preferredCompactColumn: .constant(.content)) {
            SidebarView(selection: .constant(.all), asksNewFolder: .constant(false))
        } content: {
            NavigationStack {
                NoteListView(scope: .all, selectedNoteID: .constant(nil))
            }
        } detail: {
            Color.clear
        }.modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func controllers(in controller: UIViewController) -> [UIViewController] {
            [controller] + controller.children.flatMap { controllers(in: $0) }
        }
        let owner = try #require(controllers(in: host).first { $0.navigationItem.searchController != nil })
        #expect(owner.navigationItem.searchBarPlacement == .stacked)
        #expect(!owner.navigationItem.hidesSearchBarWhenScrolling)
    }

    @Test("Choosing a subfolder never selects its identifier as a note")
    func choosingSubfolderDoesNotSelectANote() throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let parent = try library.createFolder(named: "Parent")
        _ = try library.createFolder(named: "Child", in: parent)
        try store.mainContext.save()
        let host = UIHostingController(rootView: NavigationSplitView(preferredCompactColumn: .constant(.content)) {
            Text("Sidebar")
        } content: {
            NavigationStack {
                NoteListView(
                    scope: .folder(parent.id),
                    selectedNoteID: .constant(nil),
                    listsSubfolders: true,
                    folderPath: .constant([])
                )
                .navigationDestination(for: FolderLink.self) { _ in
                    Text("Child")
                }
            }
        } detail: {
            Color.clear
        }.modelContainer(store))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()

        func collectionView(in view: UIView) -> UICollectionView? {
            if let collection = view as? UICollectionView { return collection }
            return view.subviews.lazy.compactMap { collectionView(in: $0) }.first
        }
        let list = try #require(collectionView(in: host.view))
        #expect(list.numberOfSections > 0)
        #expect(list.numberOfItems(inSection: 0) == 1)
        let row = IndexPath(item: 0, section: 0)
        let canSelect = list.delegate?.collectionView?(list, shouldSelectItemAt: row) ?? true
        #expect(!canSelect, "Folder rows must not participate in the split view's note selection")
    }

    @Test("Returning from a note in a long list on iPhone keeps the scroll position, except from the very bottom, where the system bottom toolbar moves it")
    func returningFromLastNoteInLongListPreservesScrollOffset() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        let folder = try library.createFolder(named: "Work")
        var notes: [Note] = []
        let now = Date.now
        for index in 0..<50 {
            let date = now.addingTimeInterval(Double(-index) * 86_400 * 0.6)
            let note = library.createNote(
                body: "# Note \(index)\nPreview line for note \(index) with some extra text.",
                in: index.isMultiple(of: 3) ? folder : nil,
                now: date
            )
            notes.append(note)
        }
        try store.mainContext.save()

        let host = UIHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        func findViews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for subview in view.subviews {
                found.append(contentsOf: findViews(type, in: subview))
            }
            return found
        }
        func findNavControllers(in vc: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let nav = vc as? UINavigationController { found.append(nav) }
            for child in vc.children {
                found.append(contentsOf: findNavControllers(in: child))
            }
            return found
        }

        func settle() async throws {
            try await settleUI(in: window)
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findViews(UICollectionView.self, in: host.view).contains {
                $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) > 0
            }
        }
        // Enter "All Notes" from sidebar.
        let sidebarCollection = try #require(findViews(UICollectionView.self, in: host.view).first)
        sidebarCollection.delegate?.collectionView?(sidebarCollection, didSelectItemAt: IndexPath(item: 0, section: 0))
        try await waitForUIState {
            window.layoutIfNeeded()
            return findViews(UICollectionView.self, in: host.view).contains { $0.contentSize.height > 1500 }
        }

        let collections = findViews(UICollectionView.self, in: host.view)
        let listCollection = try #require(collections.max(by: { $0.contentSize.height < $1.contentSize.height }))
        #expect(listCollection.contentSize.height > 1500)

        // Scroll to the very bottom of the long notes list.
        let lastSection = listCollection.numberOfSections - 1
        let lastItem = listCollection.numberOfItems(inSection: lastSection) - 1
        let lastIndexPath = IndexPath(item: lastItem, section: lastSection)
        listCollection.scrollToItem(at: lastIndexPath, at: .bottom, animated: false)
        try await settle()
        let maxOffsetY = max(
            -listCollection.adjustedContentInset.top,
            listCollection.contentSize.height - listCollection.bounds.height + listCollection.adjustedContentInset.bottom
        )
        listCollection.setContentOffset(CGPoint(x: 0, y: maxOffsetY), animated: false)
        try await settle()
        let beforeOffsetY = listCollection.contentOffset.y

        // Select the last note, verify push, then pop back.
        listCollection.selectItem(at: lastIndexPath, animated: false, scrollPosition: [])
        listCollection.delegate?.collectionView?(listCollection, didSelectItemAt: lastIndexPath)
        try await waitForUIState { findNavControllers(in: host).contains { $0.viewControllers.count >= 3 } }
        try await settle()
        let nav = try #require(findNavControllers(in: host).first { $0.viewControllers.count >= 3 })
        #expect(nav.viewControllers.count == 3)
        nav.popViewController(animated: true)
        try await settle()

        // Known iOS 27.2 issue: the pushed note hides the bottom toolbar, the list briefly loses that inset, and UIKit clamps
        // the offset by the bar's height. It reproduces with a plain `ToolbarItem(placement: .bottomBar)`. When Apple fixes
        // it, this reports that the issue no longer occurs: remove the `withKnownIssue` then (specs/04-organization.md).
        withKnownIssue("The system bottom toolbar moves a list left at the very bottom") {
            #expect(abs(listCollection.contentOffset.y - beforeOffsetY) < 0.5)
        }

        // Returning from a note in the middle of the list also keeps its scroll offset.
        let midSection = listCollection.numberOfSections / 2
        let midPath = IndexPath(item: 0, section: midSection)
        listCollection.setContentOffset(CGPoint(x: 0, y: 1200), animated: false)
        try await settle()
        let midBefore = listCollection.contentOffset.y
        listCollection.selectItem(at: midPath, animated: false, scrollPosition: [])
        listCollection.delegate?.collectionView?(listCollection, didSelectItemAt: midPath)
        try await settle()
        nav.popViewController(animated: true)
        try await settle()
        #expect(abs(listCollection.contentOffset.y - midBefore) < 0.5)
    }

    @Test("Navigating back from an empty new draft on iPhone deletes it permanently without sending it to Recently Deleted")
    func emptyNewDraftIsDeletedForeverOnCompactBack() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let library = Library(context: store.mainContext)
        _ = library.createNote(body: "# Existing Note\nKeep me.")
        try store.mainContext.save()

        let host = UIHostingController(rootView: ContentView().modelContainer(store).environment(SyncMonitor()))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func findViews<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
            var found: [T] = []
            if let match = view as? T { found.append(match) }
            for subview in view.subviews {
                found.append(contentsOf: findViews(type, in: subview))
            }
            return found
        }
        func findNavControllers(in vc: UIViewController) -> [UINavigationController] {
            var found: [UINavigationController] = []
            if let nav = vc as? UINavigationController { found.append(nav) }
            for child in vc.children {
                found.append(contentsOf: findNavControllers(in: child))
            }
            return found
        }
        func settle() async throws {
            try await settleUI(in: window)
        }

        try await waitForUIState {
            window.layoutIfNeeded()
            return findViews(UICollectionView.self, in: host.view).contains {
                $0.numberOfSections > 0 && $0.numberOfItems(inSection: 0) > 0
            }
        }
        // Enter "All Notes" first, then trigger New Note via Sidebar or NoteList.
        let sidebarCollection = try #require(findViews(UICollectionView.self, in: host.view).first)
        sidebarCollection.delegate?.collectionView?(sidebarCollection, didSelectItemAt: IndexPath(item: 0, section: 0))
        try await settle()

        // Trigger the New Note UIBarButtonItem from the navigation controller's toolbar.
        try await waitForUIState { findNavControllers(in: host).contains { $0.viewControllers.count >= 2 } }
        let nav = try #require(findNavControllers(in: host).first { $0.viewControllers.count >= 2 })
        let newNoteItem = try #require(nav.viewControllers[1].toolbarItems?.last { $0.action != nil })
        if let target = newNoteItem.target, let action = newNoteItem.action {
            _ = (target as AnyObject).perform(action, with: newNoteItem)
        }
        try await waitForUIState { nav.viewControllers.count == 3 }
        try await settle()
        #expect(nav.viewControllers.count == 3)
        let notesWhileDraftOpen = try store.mainContext.fetch(FetchDescriptor<Note>())
        #expect(notesWhileDraftOpen.count == 2)

        // Type into the draft and clear back to empty, then tap Back (<).
        let textView = try #require(findViews(UITextView.self, in: host.view).first)
        textView.insertText("Transient text")
        try await settle()
        textView.selectedRange = NSRange(location: 0, length: (textView.text as NSString).length)
        textView.deleteBackward()
        try await settle()

        nav.popViewController(animated: true)
        try await settle()

        let remaining = try store.mainContext.fetch(FetchDescriptor<Note>())
        #expect(remaining.count == 1)
        #expect(remaining.first?.body == "# Existing Note\nKeep me.")
        #expect(remaining.allSatisfy { $0.deletedAt == nil })
    }

    @Test("Typing the first character on an empty prose line keeps the caret position and height unchanged")
    func emptyProseLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (UITextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let view = UITextView(usingTextLayoutManager: true)
            view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
            view.textContainerInset = .zero
            view.typingAttributes = EditorTheme.bodyAttributes
            view.attributedText = NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes)
            let manager = try #require(view.textLayoutManager)
            let storage = try #require(manager.textContentManager as? NSTextContentStorage)
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: storage.documentRange)
            view.layoutIfNeeded()
            return (view, manager, storage, preview)
        }

        // Middle empty line: `"Line one\n\nLine three"` -> type `'a'` at offset 9.
        let (emptyMidView, _, _, emptyMidPreview) = try makeView("Line one\n\nLine three")
        let (typedMidView, _, _, typedMidPreview) = try makeView("Line one\na\nLine three")
        defer { withExtendedLifetime((emptyMidPreview, typedMidPreview)) {} }

        let emptyPos = try #require(emptyMidView.position(from: emptyMidView.beginningOfDocument, offset: 9))
        let typedPos = try #require(typedMidView.position(from: typedMidView.beginningOfDocument, offset: 9))
        let emptyCaret = emptyMidView.caretRect(for: emptyPos)
        let typedCaret = typedMidView.caretRect(for: typedPos)
        #expect(abs(emptyCaret.minY - typedCaret.minY) < 0.5)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)

        let line3Before = emptyMidView.caretRect(for: try #require(emptyMidView.position(from: emptyMidView.beginningOfDocument, offset: 10)))
        let line3After = typedMidView.caretRect(for: try #require(typedMidView.position(from: typedMidView.beginningOfDocument, offset: 11)))
        #expect(abs(line3Before.minY - line3After.minY) < 0.5)

        // Trailing empty line at EOF: `"Line one\n"` -> `"Line one\na"`.
        let (emptyEOFView, _, _, emptyEOFPreview) = try makeView("Line one\n")
        let (typedEOFView, _, _, typedEOFPreview) = try makeView("Line one\na")
        defer { withExtendedLifetime((emptyEOFPreview, typedEOFPreview)) {} }

        let eofEmptyCaret = emptyEOFView.caretRect(for: emptyEOFView.endOfDocument)
        let eofTypedPos = try #require(typedEOFView.position(from: typedEOFView.beginningOfDocument, offset: 9))
        let eofTypedCaret = typedEOFView.caretRect(for: eofTypedPos)
        #expect(abs(eofEmptyCaret.minY - eofTypedCaret.minY) < 0.5)
        #expect(abs(eofEmptyCaret.height - eofTypedCaret.height) < 0.5)
    }

    @Test("Typing the first character on an empty line inside a code block keeps the caret height and line frame unchanged")
    func emptyCodeLineCaretDoesNotJumpWhenTypingFirstCharacter() throws {
        let original = AppearanceModel.shared.settings
        defer { AppearanceModel.shared.settings = original }
        var settings = original
        settings.lineHeight = 1.5
        AppearanceModel.shared.settings = settings

        func makeView(_ text: String) throws -> (UITextView, NSTextLayoutManager, NSTextContentStorage, LivePreviewController) {
            let view = UITextView(usingTextLayoutManager: true)
            view.frame = CGRect(x: 0, y: 0, width: 360, height: 500)
            view.textContainerInset = .zero
            view.typingAttributes = EditorTheme.bodyAttributes
            view.attributedText = NSAttributedString(string: text, attributes: EditorTheme.bodyAttributes)
            let manager = try #require(view.textLayoutManager)
            let storage = try #require(manager.textContentManager as? NSTextContentStorage)
            let preview = LivePreviewController(contentStorage: storage, layoutManager: manager)
            preview.reload()
            manager.ensureLayout(for: storage.documentRange)
            view.layoutIfNeeded()
            return (view, manager, storage, preview)
        }

        let (emptyView, _, _, emptyPreview) = try makeView("```swift\n\nlet x = 1\n```")
        let (typedView, _, _, typedPreview) = try makeView("```swift\na\nlet x = 1\n```")
        defer { withExtendedLifetime((emptyPreview, typedPreview)) {} }

        let emptyPos = try #require(emptyView.position(from: emptyView.beginningOfDocument, offset: 9))
        let typedPos = try #require(typedView.position(from: typedView.beginningOfDocument, offset: 9))
        let emptyCaret = emptyView.caretRect(for: emptyPos)
        let typedCaret = typedView.caretRect(for: typedPos)
        #expect(abs(emptyCaret.minY - typedCaret.minY) < 0.5)
        #expect(abs(emptyCaret.height - typedCaret.height) < 0.5)
    }

    @Test("Pressing Done at the end of a long note clears the accessory inset before the keyboard finishes hiding")
    func pressingDoneAtEndOfLongNoteSettlesWithoutPostKeyboardShift() async throws {
        let store = try NotesStore.makeContainer(inMemory: true)
        let longBody = (0..<70).map { "Line \($0): some text in the note" }.joined(separator: "\n")
        let longNote = Library(context: store.mainContext).createNote(body: longBody)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })

        func findNative(_ vc: UIViewController) -> NativeEditorViewController? {
            if let c = vc as? NativeEditorViewController { return c }
            return vc.children.lazy.compactMap { findNative($0) }.first
        }

        // Test both software-sized keyboard + accessory bar and accessory-only dismissal.
        for useSoftwareKeyboardHeight in [true, false] {
            var didShow = false
            var didHide = false
            let showObs = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { _ in
                didShow = true
            }
            let hideObs = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { _ in
                didHide = true
            }
            defer {
                NotificationCenter.default.removeObserver(showObs)
                NotificationCenter.default.removeObserver(hideObs)
            }

            let host = UIHostingController(rootView: NavigationStack {
                NoteDetailView(id: longNote.id)
            }.modelContainer(store).environment(SyncMonitor()))
            let window = UIWindow(windowScene: scene)
            window.frame = scene.effectiveGeometry.coordinateSpace.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }

            try await waitForUIState {
                window.layoutIfNeeded()
                return findNative(host) != nil
            }
            let native = try #require(findNative(host))
            let tv = native.textView
            if useSoftwareKeyboardHeight {
                tv.inputView = UIInputView(frame: CGRect(x: 0, y: 0, width: window.bounds.width, height: 300), inputViewStyle: .keyboard)
            }

            await yieldToUI()
            let end = tv.endOfDocument
            tv.selectedTextRange = tv.textRange(from: end, to: end)
            _ = tv.becomeFirstResponder()
            try await waitForUIState { didShow }
            await yieldToUI()

            #expect(tv.contentInset.bottom > NativeEditorViewController.endOfNoteSpace)

            _ = tv.endEditing(true)
            try await waitForUIState { didHide }
            #expect(didHide)

            let offsetAtDidHide = tv.contentOffset.y
            let insetAtDidHide = tv.contentInset.bottom
            let presAtDidHide = tv.layer.presentation()?.bounds.origin.y ?? offsetAtDidHide

            // Observe a completed layout transaction and any remaining keyboard/scroll animations before
            // checking that dismissal caused no later inset drop or scroll shift.
            try await waitForLayoutAndAnimations(in: window)

            #expect(insetAtDidHide == NativeEditorViewController.endOfNoteSpace)
            #expect(tv.contentInset.bottom == NativeEditorViewController.endOfNoteSpace)
            #expect(abs(presAtDidHide - offsetAtDidHide) < 1.0)
            #expect(abs(tv.contentOffset.y - offsetAtDidHide) < 0.5)
        }
    }
    #endif
}
#if canImport(UIKit)
extension UITraitCollection {
    /// A color as 8-bit sRGB for these traits, which carry the level a sheet gives (elevated), unlike a bare style.
    func resolvedRGB(_ color: UIColor) -> (UInt8, UInt8, UInt8) {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var components: [CGFloat] = [0, 0, 0, 1]
        if let converted = color.resolvedColor(with: self).cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil),
           let values = converted.components, values.count >= 3 {
            components = values
        }
        func byte(_ value: CGFloat) -> UInt8 { UInt8((max(0, min(1, value)) * 255).rounded()) }
        return (byte(components[0]), byte(components[1]), byte(components[2]))
    }
}
#endif
