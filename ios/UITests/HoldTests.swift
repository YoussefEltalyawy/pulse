import XCTest

/// Holds single songs on Home, as a finger does, and checks that the menu belongs to that song alone.
@MainActor
final class HoldTests: XCTestCase {
    private func home() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-pulse-demo", "-hideTaste", "YES", "-homeHide", "made"]
        app.launch()
        return app
    }
    private func item(_ id: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Written to a folder on the Mac when the workflow names one.
    private func picture(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// Clear of the mini player, which would take the touch instead.
    private func scrollToCards(_ app: XCUIApplication) {
        for _ in 0..<4 where item("more-demo2", in: app).frame.maxY > app.frame.height * 0.8 { app.swipeUp(velocity: .slow); sleep(1) }
    }

    private func hold(_ id: String, in app: XCUIApplication) {
        let e = item(id, in: app)
        XCTAssertTrue(e.waitForExistence(timeout: 60), "\(id) is not on Home")
        e.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 10), "no menu for \(id)")
        sleep(1)
        picture("hold-" + id)
    }

    /// A card in a shelf such as "Picked for you" or "Listen again".
    func testHoldingOneCardPlaysThatSong() {
        let app = home()
        XCTAssertTrue(item("pick-demo2", in: app).waitForExistence(timeout: 60))
        picture("home")
        scrollToCards(app)
        hold("card-demo2", in: app)
        app.buttons["Play next"].tap()                     // with nothing playing yet, this song starts
        let title = item("playing-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Song 2")
    }

    /// Tapping a card plays that card's song, and its ⋯ opens the menu of that song.
    func testTappingOneCardAndItsMoreButton() {
        let app = home()
        XCTAssertTrue(item("pick-demo2", in: app).waitForExistence(timeout: 60))
        scrollToCards(app)
        item("card-demo2", in: app).tap()
        let title = item("playing-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Song 2")
        sleep(4)
        XCTAssertTrue(item("card-demo2", in: app).isSelected, "the song being played must stay marked")
        XCTAssertFalse(item("card-demo1", in: app).isSelected)
        item("more-demo1", in: app).tap()
        XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 10), "no menu behind the dots")
        sleep(1)
        picture("more-demo1")
        app.buttons["Like"].tap()
        sleep(1)
        item("more-demo2", in: app).tap()
        XCTAssertTrue(app.buttons["Like"].waitForExistence(timeout: 10), "liking song 1 must not like song 2")
    }

    func testEachQuickPickHasItsOwnMenu() {
        let app = home()
        hold("pick-demo2", in: app)
        app.buttons["Like"].tap()
        sleep(1)
        hold("pick-demo3", in: app)
        XCTAssertTrue(app.buttons["Like"].exists, "liking song 2 must not like song 3")
        app.buttons["Add to queue"].tap()
        sleep(1)
        hold("pick-demo2", in: app)
        XCTAssertTrue(app.buttons["Remove from liked"].exists, "song 2 was liked")
    }
}
