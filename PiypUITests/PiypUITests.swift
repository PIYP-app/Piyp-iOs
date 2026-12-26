import XCTest

/// Walks through the app on the photos made by `Scripts/make-sample-photos.swift`.
@MainActor
final class PiypUITests: XCTestCase {
    private let app = XCUIApplication()
    private var access: XCUIElement { app.buttons["Afficher les photos de cet iPhone"] }

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        app.launch()
        // The prompt shows up the first time, unless access was already granted from the command line.
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        let photo = app.cells["photo"].firstMatch
        let deadline = Date.now.addingTimeInterval(90)
        while !photo.exists, Date.now < deadline {
            if prompt.exists {
                prompt.buttons["Allow Full Access"].tap()
            } else if access.exists {
                access.tap()
            }
            try await Task.sleep(for: .milliseconds(500))
        }
    }

    func testBrowsesPhotos() {
        let photo = app.cells["photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30))
        capture("1-photos")

        photo.tap()
        let close = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(app.buttons["Partager"].waitForExistence(timeout: 10))
        capture("2-photo")

        app.buttons["Informations"].tap()
        XCTAssertTrue(app.staticTexts["Dimensions"].waitForExistence(timeout: 10))
        capture("3-informations")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)

        if close.waitForExistence(timeout: 5), app.buttons["Partager"].exists { close.tap() }
        XCTAssertTrue(app.tabBars.buttons["Lieux"].waitForExistence(timeout: 10))
    }

    func testShowsPlaces() {
        app.tabBars.buttons["Lieux"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["map"].firstMatch.waitForExistence(timeout: 20))
        // Leaves the thumbnails time to appear on the map.
        _ = app.staticTexts["never"].waitForExistence(timeout: 5)
        capture("4-lieux")
    }

    func testRefusesAnUnsafeServer() {
        app.tabBars.buttons["Sauvegarde"].tap()
        capture("5-sauvegarde")
        app.buttons["Connecter un stockage"].tap()

        let address = app.textFields["ID kDrive ou adresse https://"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText("http://nas.local")
        app.textFields["E-mail ou identifiant"].tap()
        app.textFields["E-mail ou identifiant"].typeText("alex")
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText("secret")
        app.buttons["Continuer"].tap()
        XCTAssertTrue(
            app.staticTexts["Entre l'ID de ton kDrive, ou une adresse qui commence par https://."]
                .waitForExistence(timeout: 5))
        capture("6-connexion")
    }

    /// The app must be usable with a server alone, so it only asks for the photos on request.
    func testWaitsBeforeAskingForPhotos() {
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
        XCTAssertTrue(access.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Connecter un stockage"].exists)
        app.tabBars.buttons["Lieux"].tap()
        app.tabBars.buttons["Photos"].tap()
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertFalse(prompt.waitForExistence(timeout: 5))
        capture("7-sans-acces")

        // Gives the access back, for the tests that come next.
        access.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 20))
        prompt.buttons["Allow Full Access"].tap()
        XCTAssertTrue(app.cells["photo"].firstMatch.waitForExistence(timeout: 30))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
