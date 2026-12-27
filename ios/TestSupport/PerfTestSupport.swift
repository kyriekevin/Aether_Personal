import UIKit
import CryptoKit

/// Rendered-UI fingerprint shared by Release performance tests: the mounted hosting controller
/// must be attached to a visible, sized window and rendering the real UIWindow to pixels must
/// produce a non-blank image.
@MainActor
func renderedImageFingerprint(
    image: UIImage,
    window: UIWindow,
    hostingController: UIViewController
) -> (ok: Bool, digest: SHA256.Digest?) {
    guard !window.isHidden,
          window.rootViewController === hostingController,
          hostingController.view.window === window,
          hostingController.view.bounds.width > 0,
          hostingController.view.bounds.height > 0,
          !hostingController.view.subviews.isEmpty,
          let cgImage = image.cgImage,
          let data = cgImage.dataProvider?.data as Data?,
          !data.isEmpty else {
        return (false, nil)
    }
    let bytes = [UInt8](data)
    let isBlank = bytes.allSatisfy { $0 == bytes[0] }
    let digest = SHA256.hash(data: data)
    return (isBlank ? false : true, digest)
}

@MainActor
func findVerticalScrollView(in view: UIView) -> UIScrollView? {
    if let scrollView = view as? UIScrollView, scrollView.contentSize.height > scrollView.bounds.height {
        return scrollView
    }
    for subview in view.subviews {
        if let found = findVerticalScrollView(in: subview) {
            return found
        }
    }
    return nil
}

func durationMilliseconds(_ duration: Duration) -> Double {
    let components = duration.components
    return Double(components.seconds) * 1000.0 + Double(components.attoseconds) / 1e15
}
