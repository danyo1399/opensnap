import AudioToolbox
import Foundation
import XCTest
@testable import OpenSnapPlatform

final class SystemSoundTests: XCTestCase {
    @MainActor
    func testPlayCaptureDoesNotBlockMainThread() {
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<3 {
            SystemSound.playCapture()
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 0.5, "SystemSound.playCapture() should return immediately on the main thread")
    }

    func testResolveSoundIDPrefersFirstValidURL() {
        let missing = URL(fileURLWithPath: "/nonexistent/opensnap-missing-sound.aif")
        let tink = URL(fileURLWithPath: "/System/Library/Sounds/Tink.aiff")

        let soundID = SystemSound.resolveSoundID(from: [missing, tink])
        XCTAssertNotEqual(soundID, kSystemSoundID_UserPreferredAlert)
        AudioServicesDisposeSystemSoundID(soundID)
    }

    func testResolveSoundIDFallsBackToUserPreferredAlert() {
        let missing = URL(fileURLWithPath: "/nonexistent/opensnap-missing-sound.aif")

        let soundID = SystemSound.resolveSoundID(from: [missing])
        XCTAssertEqual(soundID, kSystemSoundID_UserPreferredAlert)
    }
}
