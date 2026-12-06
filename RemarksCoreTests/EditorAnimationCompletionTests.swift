import Testing
@testable import Remarks

#if canImport(UIKit)
import UIKit

extension EditorPresentationTests {
    @Test("Waiting for layout also waits for an animation already running in a child layer")
    func waitsForExistingAnimation() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let child = UIView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        controller.view.addSubview(child)
        window.layoutIfNeeded()

        var animationCompleted = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { animationCompleted = true }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0
        animation.duration = 0.1
        child.layer.add(animation, forKey: "completion-test")
        CATransaction.commit()

        try await waitForLayoutAndAnimations(in: controller.view)
        #expect(animationCompleted)
        #expect(child.layer.animationKeys()?.isEmpty != false)
    }
}
#endif
