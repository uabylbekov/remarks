import SwiftUI

#if canImport(UIKit)
import UIKit
typealias OverlayContainer = UIView
#else
import AppKit
typealias OverlayContainer = NSView
#endif

/// TextKit supplies overlay geometry inside its native text view, so these SwiftUI controls need native hosts.
/// Keep the host while updating its root view to preserve table focus and control identity.
@MainActor
final class HostedViewRegistry<Content: View> {
    #if canImport(UIKit)
    typealias Host = UIHostingController<Content>
    private weak var parentViewController: UIViewController?

    init(parentViewController: UIViewController? = nil) {
        self.parentViewController = parentViewController
    }

    func makeHost(_ view: Content, in container: UIView) -> Host {
        let host = UIHostingController(rootView: view)
        host.sizingOptions = []
        host.view.backgroundColor = .clear
        var parent = parentViewController
        if parent == nil {
            var responder: UIResponder? = container
            while let next = responder?.next, !(responder is UIViewController) { responder = next }
            parent = responder as? UIViewController
        }
        if let parent { parent.addChild(host) }
        container.addSubview(host.view)
        parent.map { host.didMove(toParent: $0) }
        return host
    }

    func setFrame(_ frame: CGRect, of host: Host) { host.view.frame = frame }
    func setHidden(_ hidden: Bool, of host: Host) {
        if host.view.isHidden != hidden { host.view.isHidden = hidden }
    }

    func remove(_ host: Host) {
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }
    #else
    typealias Host = NSHostingView<Content>

    func makeHost(_ view: Content, in container: NSView) -> Host {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        container.addSubview(host)
        return host
    }

    func setFrame(_ frame: CGRect, of host: Host) { host.frame = frame }
    func setHidden(_ hidden: Bool, of host: Host) {
        if host.isHidden != hidden { host.isHidden = hidden }
    }
    func remove(_ host: Host) { host.removeFromSuperview() }
    #endif

    func setRootView(_ view: Content, of host: Host) { host.rootView = view }
}
