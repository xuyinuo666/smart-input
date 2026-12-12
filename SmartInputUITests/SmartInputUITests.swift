import XCTest

final class SmartInputUITests: XCTestCase {
  @MainActor
  func testCandidateChevronRoundTrips() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments.append("-candidate-touch-test")
    app.launch()
    let toggle = app.buttons["smartinput.candidates.toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 10))
    XCTAssertTrue(toggle.isHittable)
    let initial = toggle.frame
    XCTAssertGreaterThanOrEqual(initial.width, 64)
    // A coordinate tap goes through the simulator's event delivery and hit
    // testing, unlike sending a control action or calling the panel setter.
    let offsets: [CGFloat] = [32, 16, 48, 26, 40]
    for cycle in 0..<10 {
      let fromRight = offsets[cycle % offsets.count]
      let target = app.coordinate(withNormalizedOffset: .zero).withOffset(
        CGVector(dx: initial.maxX - fromRight, dy: initial.maxY - 26)
      )
      target.tap()
      XCTAssertEqual(toggle.label, "收起候选")
      XCTAssertTrue(app.buttons["全部"].exists)
      XCTAssertEqual(toggle.frame, initial)
      target.tap()
      XCTAssertEqual(toggle.label, "展开候选")
      XCTAssertFalse(app.buttons["全部"].exists)
      XCTAssertEqual(toggle.frame, initial)
    }
  }
}
