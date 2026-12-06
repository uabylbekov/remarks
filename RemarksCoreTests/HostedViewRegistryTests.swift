import Testing
import SwiftUI
@testable import Remarks

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

@Suite("Hosted editor views")
@MainActor
struct HostedViewRegistryTests {
    @Test("A hosted view attaches, updates in place, and detaches from its native container")
    func hostLifecycle() {
        #if canImport(UIKit)
        let parent = UIViewController()
        let container = parent.view!
        let registry = HostedViewRegistry<Text>(parentViewController: parent)
        #else
        let container = NSView()
        let registry = HostedViewRegistry<Text>()
        #endif
        let host = registry.makeHost(Text("First"), in: container)
        #if canImport(UIKit)
        let view = host.view!
        #expect(host.parent === parent)
        #else
        let view = host
        #endif
        #expect(view.superview === container)
        let identity = ObjectIdentifier(view)
        registry.setRootView(Text("Second"), of: host)
        registry.setFrame(CGRect(x: 5, y: 10, width: 120, height: 40), of: host)
        registry.setHidden(true, of: host)
        #expect(ObjectIdentifier(view) == identity)
        #expect(view.frame == CGRect(x: 5, y: 10, width: 120, height: 40))
        #expect(view.isHidden)
        registry.setHidden(false, of: host)
        #expect(!view.isHidden)
        registry.remove(host)
        #expect(view.superview == nil)
        #if canImport(UIKit)
        #expect(host.parent == nil)
        #expect(parent.children.isEmpty)
        #endif
    }
}
