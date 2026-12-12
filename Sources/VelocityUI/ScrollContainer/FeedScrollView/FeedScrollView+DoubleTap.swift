// FeedScrollView+DoubleTap.swift

#if canImport(UIKit)
import UIKit
import CoreGraphics

/// Target and delegate of the double-tap recognizer. A separate object because `FeedScrollView`
/// is already the delegate of its own pan, and `@objc` members cannot live in an extension of a
/// generic class.
@MainActor
final class DoubleTapGate: NSObject, UIGestureRecognizerDelegate {
    var shouldReceive: ((UITouch) -> Bool)?
    var onFire: ((UITapGestureRecognizer) -> Void)?

    @objc func fire(_ gesture: UITapGestureRecognizer) { onFire?(gesture) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        shouldReceive?(touch) ?? true
    }
}

extension FeedScrollView {

    func installSingleTapRecognizer() {
        if let old = singleTapRecognizer { interactionOverlay.removeGestureRecognizer(old) }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
        interactionOverlay.addGestureRecognizer(tap)
        singleTapRecognizer = tap
    }

    /// Installs the double-tap recognizer while `onDoubleTap` is set and removes it otherwise.
    /// Only while it exists does the single tap wait for it to fail.
    func syncDoubleTapRecognizer() {
        if onDoubleTap != nil, doubleTapRecognizer == nil {
            doubleTapGate.shouldReceive = { [weak self] touch in
                guard let self else { return false }
                return doubleTapShouldReceive(at: touch.location(in: self))
            }
            doubleTapGate.onFire = { [weak self] gesture in
                guard let self else { return }
                handleDoubleTap(at: gesture.location(in: self))
            }
            let doubleTap = UITapGestureRecognizer(target: doubleTapGate, action: #selector(DoubleTapGate.fire(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = doubleTapGate
            interactionOverlay.addGestureRecognizer(doubleTap)
            singleTapRecognizer?.require(toFail: doubleTap)
            doubleTapRecognizer = doubleTap
        } else if onDoubleTap == nil, let doubleTap = doubleTapRecognizer {
            interactionOverlay.removeGestureRecognizer(doubleTap)
            doubleTapRecognizer = nil
            // A failure requirement cannot be undone, so the single tap is rebuilt without one.
            installSingleTapRecognizer()
        }
    }

    /// A touch on an `.action` node or a tappable text span (action run or live link) never starts
    /// a double tap, so they stay instant and two quick taps on one are two taps. Also refused
    /// during a text selection and off any item.
    func doubleTapShouldReceive(at contentPoint: CGPoint) -> Bool {
        if textSelection.isActive { return false }
        guard let index = resolveTappedIndex(at: contentPoint), index < items.count else { return false }
        return resolveTappedAction(at: contentPoint, in: index) == nil
            && resolveTappedTextSpan(at: contentPoint, in: index) == nil
    }

    /// Non-`@objc` body of the double-tap handler, so tests can drive it directly.
    func handleDoubleTap(at contentPoint: CGPoint) {
        guard doubleTapShouldReceive(at: contentPoint),
              let index = resolveTappedIndex(at: contentPoint),
              let contentFrame = frameMap[index] else { return }
        onDoubleTap?(items[index], convert(contentFrame, to: nil))
    }
}
#endif
