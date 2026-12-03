import Foundation
import XCTest

@MainActor
final class AnalyzerUITests: XCTestCase {
    func testWelcomeShowsFolderChoice() {
        let app = launch()
        XCTAssertTrue(app.buttons["Choose Folder…"].waitForExistence(timeout: 10))
    }

    func testPartialReportShowsPermissionReason() {
        let app = launch(arguments: ["--qa-partial-report"])
        let incomplete = NSPredicate(
            format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Some items could not be counted",
            "Some items could not be counted")
        XCTAssertTrue(app.descendants(matching: .any).containing(incomplete).firstMatch.waitForExistence(timeout: 10))
        app.buttons["Skipped: 1"].click()
        XCTAssertTrue(app.staticTexts["Skipped Items"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Access Denied"].firstMatch.exists)
        app.buttons["Close"].click()
        XCTAssertFalse(app.staticTexts["Skipped Items"].exists)
    }

    func testCleanupDemoConfirmationCanBeCancelled() {
        let app = launch()
        XCTAssertTrue(app.buttons["Choose Folder…"].waitForExistence(timeout: 10))
        app.menuBars.menuBarItems["Help"].click()
        app.menuBars.menuItems["Open Cleanup Demo…"].click()
        let demo = app.windows["Cleanup Demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 8))
        let review = demo.buttons["Review Selection"]
        XCTAssertFalse(review.isEnabled)
        demo.checkBoxes["Atlas / Build"].click()
        review.click()
        let move = app.buttons["Move to Trash"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        let warning = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "next build", "next build")
        XCTAssertTrue(app.descendants(matching: .any).containing(warning).firstMatch.exists)
        app.buttons["Back"].firstMatch.click()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertFalse(move.exists)
    }

    func testDiagnosticReportCanBeInspectedBeforeCopying() {
        let app = launch()
        XCTAssertTrue(app.buttons["Choose Folder…"].waitForExistence(timeout: 10))
        app.menuBars.menuBarItems["Help"].click()
        app.menuBars.menuItems["Preview Diagnostic Report…"].click()
        let report = app.descendants(matching: .any)["diagnostic-report"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 5))
        let content = "\(report.label) \(report.value as? String ?? "")"
        XCTAssertTrue(content.contains("Diagnostic code: none"), report.debugDescription)
        XCTAssertFalse(content.contains("/Users/"))
        XCTAssertTrue(app.buttons["Copy Report"].exists)
    }

    private func launch(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments =
            ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-NSQuitAlwaysKeepsWindows", "NO"] + arguments
        app.launch()
        return app
    }
}
