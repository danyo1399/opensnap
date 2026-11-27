import Foundation
import XCTest
@testable import OpenSnapCore

final class ActiveScreenTrackerTests: XCTestCase {
    func testInitialDisplayPrefersPointerAndFallsBackToFocus() {
        let withPointer = ActiveScreenTracker(pointerDisplayID: 2, focusedDisplayID: 1)
        XCTAssertEqual(withPointer.activeDisplayID, 2)

        let focusOnly = ActiveScreenTracker<Int>(pointerDisplayID: nil, focusedDisplayID: 3)
        XCTAssertEqual(focusOnly.activeDisplayID, 3)

        let neither = ActiveScreenTracker<Int>(pointerDisplayID: nil, focusedDisplayID: nil)
        XCTAssertNil(neither.activeDisplayID)
    }

    func testPointerMoveBetweenDisplaysSwitchesActiveDisplay() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 1, focusedDisplayID: 1)

        XCTAssertNil(tracker.pointerDidUpdate(displayID: 1, isPointerDown: false))
        XCTAssertEqual(tracker.pointerDidUpdate(displayID: 2, isPointerDown: false), 2)
        XCTAssertEqual(tracker.activeDisplayID, 2)
        XCTAssertNil(tracker.pointerDidUpdate(displayID: 2, isPointerDown: false))
    }

    func testPointerDragSuppressesMoveUntilRelease() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 1, focusedDisplayID: 1)

        XCTAssertNil(tracker.pointerDidUpdate(displayID: 2, isPointerDown: true))
        XCTAssertEqual(tracker.activeDisplayID, 1)

        // Mouse released on display 2.
        XCTAssertEqual(tracker.pointerDidUpdate(displayID: 2, isPointerDown: false), 2)
        XCTAssertEqual(tracker.activeDisplayID, 2)
    }

    func testFocusSwitchMovesActiveDisplayWhenFocusedDisplayChanges() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 1, focusedDisplayID: 1)

        XCTAssertEqual(tracker.focusDidUpdate(focusedDisplayID: 2, isPointerDown: false), 2)
        XCTAssertEqual(tracker.activeDisplayID, 2)
    }

    func testFocusNotificationWithUnchangedDisplayDoesNotYankFromPointerDisplay() {
        // Simulates "Displays have separate Spaces" OFF where NSScreen.main remains display 1.
        var tracker = ActiveScreenTracker(pointerDisplayID: 2, focusedDisplayID: 1)

        XCTAssertNil(tracker.focusDidUpdate(focusedDisplayID: 1, isPointerDown: false))
        XCTAssertEqual(tracker.activeDisplayID, 2)
    }

    func testFocusNotificationFromNilEstablishesBaselineWithoutJumping() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 2, focusedDisplayID: nil)

        XCTAssertNil(tracker.focusDidUpdate(focusedDisplayID: 1, isPointerDown: false))
        XCTAssertEqual(tracker.activeDisplayID, 2)

        // Subsequent focus change to display 3 does move.
        XCTAssertEqual(tracker.focusDidUpdate(focusedDisplayID: 3, isPointerDown: false), 3)
        XCTAssertEqual(tracker.activeDisplayID, 3)
    }

    func testAfterKeyboardFocusSwitchSlightMoveDoesNotJumpBackButClickReclaims() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 1, focusedDisplayID: 1)

        // User ⌘-Tabs to an app on display 2 while mouse remains on display 1.
        XCTAssertEqual(tracker.focusDidUpdate(focusedDisplayID: 2, isPointerDown: false), 2)
        XCTAssertEqual(tracker.activeDisplayID, 2)

        // Accidental tiny mouse jitter on display 1 does not steal focus back.
        XCTAssertNil(tracker.pointerDidUpdate(displayID: 1, isPointerDown: false))
        XCTAssertEqual(tracker.activeDisplayID, 2)

        // Explicit click on display 1 reclaims it.
        XCTAssertEqual(tracker.pointerDidUpdate(displayID: 1, isPointerDown: false, forceIfDifferent: true), 1)
        XCTAssertEqual(tracker.activeDisplayID, 1)
    }

    func testScreensDidChangeKeepsConnectedDisplayAndFallsBackOnDisconnect() {
        var tracker = ActiveScreenTracker(pointerDisplayID: 2, focusedDisplayID: 1)

        // Display 2 still connected (e.g. Dock resized): keep 2 so caller repositions on updated visibleFrame.
        XCTAssertEqual(tracker.screensDidChange(availableDisplayIDs: [1, 2], pointerDisplayID: 2, focusedDisplayID: 1), 2)
        XCTAssertEqual(tracker.activeDisplayID, 2)

        // Display 2 disconnected: fall back to pointer -> focused -> first available.
        XCTAssertEqual(tracker.screensDidChange(availableDisplayIDs: [1, 3], pointerDisplayID: 3, focusedDisplayID: 1), 3)
        XCTAssertEqual(tracker.activeDisplayID, 3)

        XCTAssertEqual(tracker.screensDidChange(availableDisplayIDs: [1], pointerDisplayID: nil, focusedDisplayID: 1), 1)
        XCTAssertEqual(tracker.activeDisplayID, 1)

        XCTAssertEqual(tracker.screensDidChange(availableDisplayIDs: [4], pointerDisplayID: nil, focusedDisplayID: nil), 4)
        XCTAssertEqual(tracker.activeDisplayID, 4)
    }
}
