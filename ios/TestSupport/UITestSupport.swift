import XCTest

enum UITestScrollDirection {
    case up
    case down
}

@MainActor
func scrollToElement(
    _ element: XCUIElement,
    in app: XCUIApplication,
    direction: UITestScrollDirection = .up,
    maxSwipes: Int = 12
) {
    for _ in 0..<maxSwipes {
        if element.exists && element.isHittable {
            return
        }
        switch direction {
        case .up:
            app.swipeUp()
        case .down:
            app.swipeDown()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
    }
}

@MainActor
func staticTextLabel(_ identifier: String, in app: XCUIApplication) -> String {
    let element = app.staticTexts.matching(identifier: identifier).firstMatch
    return element.exists ? element.label : ""
}

@MainActor
func enterText(_ text: String, into element: XCUIElement, in app: XCUIApplication) {
    XCTAssertTrue(element.waitForExistence(timeout: 5))
    element.tap()
    UIPasteboard.general.string = text
    element.press(forDuration: 0.8)
    let pasteItem = app.menuItems["Paste"].firstMatch
    let pasteZh = app.menuItems["粘贴"].firstMatch
    if pasteItem.waitForExistence(timeout: 2) {
        pasteItem.tap()
    } else if pasteZh.waitForExistence(timeout: 2) {
        pasteZh.tap()
    } else {
        element.typeText(text)
    }
}
