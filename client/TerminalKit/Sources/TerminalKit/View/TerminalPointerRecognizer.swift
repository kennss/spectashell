//
//  @file        TerminalPointerRecognizer.swift
//  @description A trackpad's or mouse's press on an iPad terminal, from press to release, as a gesture recognizer of the
//               terminal's own: it takes only the pointer's touches, recognizes alongside every other gesture and holds
//               back no touch, so the terminal sees the whole press whatever its window's gestures do with it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-21
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalPointerRecognizer.swift on 2026-10-23.
//
//  Why a recognizer and not the view's touches: in SiliconDesk a remote window brings itself to the front on any press
//  inside it (RemoteWindowView, a SwiftUI DragGesture of minimum distance 0), and SwiftUI's recognizer for it recognizes
//  at the press and cancels the touches in the views under it before they are delivered. A finger's tap was the
//  terminal's own tap recognizer's and survived; the pointer's touches went to touchesBegan and never arrived, so a
//  click gave a pane neither the keyboard nor a selection. Bug found on the iPad Pro (2nd generation) with the Magic
//  Keyboard, 2026-10-21: the window's watcher saw each click land on the terminal while the terminal's touch methods
//  heard nothing, and at the release SwiftUI's UIKitResponderGestureRecognizer on the root hosting view had recognized.
//  Gesture recognizers keep receiving a touch whatever another recognizer does to the view's delivery, as long as they
//  may recognize simultaneously, which this one always allows. Any SwiftUI gesture an app puts around a pane can do the
//  same, so the recognizer stays.
//
//  A mouse's touches are the same kind as a trackpad's (indirectPointer), so a connected mouse works the same way. Only
//  the primary button is taken: a secondary click is the edit menu's (UIEditMenuInteraction's own recognizer).
//

#if os(iOS)
import UIKit

final class TerminalPointerRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// The press began, with the modifier keys held and the click count (touch.tapCount).
    var began: ((UITouch, UIKeyModifierFlags) -> Void)?
    /// The pointer moved with the button held.
    var moved: ((UITouch) -> Void)?
    /// The button was let go.
    var ended: ((UITouch) -> Void)?
    /// The press was taken away (the system took the pointer): whatever it started is undone.
    var cancelled: ((UITouch) -> Void)?
    /// The touch of the press under way.
    private var tracked: UITouch?

    init() {
        super.init(target: nil, action: nil)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // Not a secondary click (a mouse's right button, two fingers on a trackpad): it opens the terminal's edit menu
        // and must not also select or press. Only a press with the secondary button and not the primary is left out,
        // so a press whose event names no button is still taken.
        let mask = event.buttonMask
        guard !mask.contains(.secondary) || mask.contains(.primary) else {
            if tracked == nil { state = .failed }
            return
        }
        guard tracked == nil, let touch = touches.first else { return }
        tracked = touch
        began?(touch, event.modifierFlags)
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        moved?(touch)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        tracked = nil
        ended?(touch)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracked, touches.contains(touch) else { return }
        tracked = nil
        cancelled?(touch)
        state = .cancelled
    }

    /// Reset while a press is under way (the recognizer was failed or cancelled from outside): the press ends there.
    override func reset() {
        if let touch = tracked {
            tracked = nil
            cancelled?(touch)
        }
        super.reset()
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
#endif
