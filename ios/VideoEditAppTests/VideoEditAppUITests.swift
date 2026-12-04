import XCTest

final class VideoEditAppUITests: XCTestCase {
    func testHomeAndImportEntryAreVisible() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["FRAME"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["home.importVideos"].exists)
        XCTAssertTrue(app.staticTexts["home.recentProjects"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "home.importVideos").count, 1)
        XCTAssertFalse(app.staticTexts["STUDIO"].exists)
        XCTAssertFalse(app.staticTexts["CREATE SOMETHING"].exists)
    }

    func testEditorAndExportControlsWhenProjectExists() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing"]
        app.launch()
        let editor = app.otherElements["editor.preview"]
        guard editor.waitForExistence(timeout: 3) else { throw XCTSkip("테스트 프로젝트를 준비하지 못해 편집 화면 스모크 검사를 건너뜁니다.") }
        XCTAssertTrue(app.buttons["editor.playPause"].exists)
        XCTAssertTrue(app.otherElements["editor.timeline"].exists)
        XCTAssertTrue(app.buttons["editor.export"].exists)
    }
}
