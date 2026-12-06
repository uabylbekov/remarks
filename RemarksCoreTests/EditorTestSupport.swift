import Foundation
import Testing
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Yield to queued UI work without waiting for the run loop to become idle.
@MainActor
func yieldToUI() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async {
            continuation.resume()
        }
    }
}

#if canImport(UIKit)
@MainActor
func waitForLayoutAndAnimations(in view: UIView) async throws {
    func hasAnimations(_ layer: CALayer) -> Bool {
        layer.animationKeys()?.isEmpty == false || (layer.sublayers ?? []).contains(where: hasAnimations)
    }

    var layoutCompleted = false
    CATransaction.begin()
    CATransaction.setCompletionBlock { layoutCompleted = true }
    view.setNeedsLayout()
    view.layoutIfNeeded()
    CATransaction.commit()

    // The completion covers this layout transaction; existing keyboard and scroll animations may belong to
    // earlier transactions, so also wait until the native view's layer tree has finished animating.
    try await waitForUIState {
        layoutCompleted && !hasAnimations(view.layer)
    }
    await yieldToUI()
}

@MainActor
func settleUI(in window: UIWindow) async throws {
    await yieldToUI()
    window.layoutIfNeeded()
    func controllers(_ controller: UIViewController) -> [UIViewController] {
        [controller] + controller.children.flatMap(controllers)
    }
    try await waitForUIState {
        guard let root = window.rootViewController else { return true }
        return controllers(root).allSatisfy {
            $0.transitionCoordinator == nil
        }
    }
    window.layoutIfNeeded()
    await yieldToUI()
}
#else
@MainActor
func settleUI(in window: NSWindow) async throws {
    await yieldToUI()
    window.contentView?.layoutSubtreeIfNeeded()
    window.layoutIfNeeded()
    window.displayIfNeeded()
    await yieldToUI()
}
#endif

/// Wait for the state under test, with a deadline only to report a missing event rather than hang the suite.
@MainActor
func waitForUIState(
    timeout: Duration = .seconds(5),
    _ condition: () throws -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while try !condition() {
        try Task.checkCancellation()
        try #require(ContinuousClock.now < deadline, "The expected UI state did not arrive")
        await yieldToUI()
    }
}
