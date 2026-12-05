import Foundation
import XCTest
@testable import OpenSnapCore

final class PreferencesStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "OpenSnapTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testLoadWithoutStoredValueReturnsDefaults() {
        XCTAssertEqual(PreferencesStore(defaults: defaults).load(), Preferences())
    }

    func testRoundTrip() {
        let store = PreferencesStore(defaults: defaults)
        var prefs = Preferences()
        prefs.imageFormat = .jpeg
        prefs.saveDirectory = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        prefs.afterCapture.opensAnnotator = true
        prefs.quickAccess.autoCloseAfter = 0
        prefs.recording.framesPerSecond = 60
        prefs.annotation.colorInspectorFormat = .rgb
        prefs.annotation.setStyle(ToolStylePreset(color: .blue, lineWidth: 6, isFilled: false, fontSize: 24, arrowStyle: .open), for: "arrow")
        prefs.annotation.setStyle(ToolStylePreset(color: .green, lineWidth: 3, isFilled: false, fontSize: 32, arrowStyle: .filled), for: "text")
        store.save(prefs)
        XCTAssertEqual(store.load(), prefs)
    }

    func testOlderPreferencesMissingKeysStillDecode() throws {
        // Simulates JSON written by a build that predates most settings.
        let legacy = #"{"imageFormat":"heic","afterCapture":{"copiesToClipboard":false},"removedSetting":42}"#
        defaults.set(Data(legacy.utf8), forKey: PreferencesStore.storageKey)

        let prefs = PreferencesStore(defaults: defaults).load()
        XCTAssertEqual(prefs.imageFormat, .heic)
        XCTAssertFalse(prefs.afterCapture.copiesToClipboard)
        XCTAssertTrue(prefs.afterCapture.savesToDisk, "missing nested key keeps its default")
        XCTAssertTrue(prefs.afterCapture.clipboardIncludesFilePath, "settings added later default on for existing users")
        XCTAssertEqual(prefs.recording, RecordingConfiguration())
        XCTAssertEqual(prefs.annotation, AnnotationPreferences())
    }

    func testMinimumFrameRateRoundTrip() {
        let store = PreferencesStore(defaults: defaults)
        var prefs = Preferences()
        prefs.recording.framesPerSecond = 5
        prefs.recording.gifFramesPerSecond = 5
        store.save(prefs)
        let loaded = store.load()
        XCTAssertEqual(loaded.recording.framesPerSecond, 5)
        XCTAssertEqual(loaded.recording.gifFramesPerSecond, 5)
    }

    func testCorruptDataFallsBackToDefaults() {
        defaults.set(Data("not json".utf8), forKey: PreferencesStore.storageKey)
        XCTAssertEqual(PreferencesStore(defaults: defaults).load(), Preferences())
    }
}
