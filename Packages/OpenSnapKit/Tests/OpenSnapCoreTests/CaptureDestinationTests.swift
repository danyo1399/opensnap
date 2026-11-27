import Foundation
import XCTest
@testable import OpenSnapCore

final class CaptureDestinationTests: XCTestCase {
    private var everythingOn: AfterCaptureActions {
        var actions = AfterCaptureActions()
        actions.showsQuickAccess = true
        actions.copiesToClipboard = true
        actions.savesToDisk = true
        actions.opensAnnotator = true
        return actions
    }

    func testAfterCaptureSettingsFollowPreferences() {
        let steps = CaptureDestination.afterCaptureSettings.steps(using: AfterCaptureActions())
        XCTAssertEqual(steps, PostCaptureSteps(savesToDisk: true, copiesToClipboard: true, showsQuickAccess: true))
    }

    func testAnnotatorPreferenceReplacesQuickAccess() {
        let steps = CaptureDestination.afterCaptureSettings.steps(using: everythingOn)
        XCTAssertTrue(steps.opensAnnotator)
        XCTAssertFalse(steps.showsQuickAccess)
        XCTAssertTrue(steps.savesToDisk)
        XCTAssertTrue(steps.copiesToClipboard)
        XCTAssertFalse(steps.pinsToScreen)
    }

    func testDedicatedDestinationsIgnorePreferences() {
        for preferences in [AfterCaptureActions(), everythingOn] {
            XCTAssertEqual(CaptureDestination.clipboard.steps(using: preferences), PostCaptureSteps(copiesToClipboard: true))
            XCTAssertEqual(CaptureDestination.file.steps(using: preferences), PostCaptureSteps(savesToDisk: true))
            XCTAssertEqual(CaptureDestination.annotator.steps(using: preferences), PostCaptureSteps(opensAnnotator: true))
            XCTAssertEqual(CaptureDestination.pin.steps(using: preferences), PostCaptureSteps(pinsToScreen: true))
        }
    }

    func testSelfTimerDelay() {
        XCTAssertTrue(SelfTimer.supportedDelays.contains(SelfTimer.defaultDelay))
        XCTAssertEqual(Preferences().selfTimerSeconds, SelfTimer.defaultDelay)
        XCTAssertEqual(SelfTimer.delay(forStoredValue: 10), 10)
        XCTAssertEqual(SelfTimer.delay(forStoredValue: 0), SelfTimer.defaultDelay)
        XCTAssertEqual(SelfTimer.delay(forStoredValue: -3), SelfTimer.defaultDelay)
        XCTAssertEqual(SelfTimer.delay(forStoredValue: 3600), SelfTimer.defaultDelay)
    }
}
