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

    func testShowsPlaces() async throws {
        app.tabBars.buttons["Lieux"].tap()
        let photo = app.descendants(matching: .any)["map-photo"].firstMatch
        if !photo.waitForExistence(timeout: 60) {
            print(app.debugDescription)
            XCTFail("No photo on the map")
        }
        // Leaves the thumbnails time to appear on the map.
        try await Task.sleep(for: .seconds(8))
        capture("4-lieux")
    }

    /// From the first connection to moving the working folder, on a server that holds one photo.
    func testConnectsToAServer() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["PIYP_WEBDAV_URL"] else { throw XCTSkip("Needs a WebDAV server over HTTPS") }
        app.tabBars.buttons["Sauvegarde"].tap()
        app.buttons["Connecter un stockage"].tap()
        signIn(to: url, as: "piyp")

        // The photos first, then the folder of Piyp, which is not created among them.
        XCTAssertTrue(app.navigationBars["Choisir un dossier"].waitForExistence(timeout: 30))
        dismissPasswordPrompt()
        capture("8-dossiers")
        let folder = app.cells.buttons["Private"]
        XCTAssertTrue(folder.waitForExistence(timeout: 15))
        if !folder.isHittable { print(app.debugDescription) }
        folder.tap()
        XCTAssertTrue(app.navigationBars["Private"].waitForExistence(timeout: 15))
        capture("8-photos-en-ligne")
        app.cells.buttons["Photos"].tap()
        app.navigationBars["Photos"].buttons["Choisir"].tap()
        let form = app.navigationBars["Dossier de travail"]
        XCTAssertTrue(form.waitForExistence(timeout: 15))
        XCTAssertTrue(text(containing: "Dossier : Private/Piyp").exists)
        capture("9-dossier-de-travail")
        form.buttons["Terminer"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 30))

        let move = app.buttons["Renommer ou déplacer ce dossier"]
        scroll(to: move)
        XCTAssertTrue(text(containing: "Private/Piyp").exists)
        capture("10-connecte")
        move.tap()
        let name = app.textFields["Nom"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.tap()
        name.typeText(" 2")
        form.buttons["Déplacer"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 30))
        XCTAssertTrue(text(containing: "Private/Piyp 2").waitForExistence(timeout: 15))

        // Leaves the app as it was, for the tests that come next.
        let disconnect = app.buttons["Déconnecter"]
        scroll(to: disconnect)
        disconnect.tap()
        let confirmation = app.buttons.matching(identifier: "Déconnecter")
        XCTAssertTrue(app.staticTexts["Déconnecter ce stockage ?"].waitForExistence(timeout: 10))
        confirmation.element(boundBy: confirmation.count - 1).tap()
        XCTAssertTrue(app.buttons["Connecter un stockage"].waitForExistence(timeout: 15))
    }

    private func signIn(to address: String, as username: String) {
        let field = app.textFields["ID kDrive ou adresse https://"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(address)
        app.textFields["E-mail ou identifiant"].tap()
        app.textFields["E-mail ou identifiant"].typeText(username)
        app.secureTextFields.firstMatch.tap()
        app.secureTextFields.firstMatch.typeText("secret")
        app.buttons["Continuer"].tap()
    }

    /// iOS may offer to save the password, on top of the app.
    private func dismissPasswordPrompt() {
        let refusal = NSPredicate(format: "label IN %@", ["Not Now", "Plus tard", "Pas maintenant"])
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date.now.addingTimeInterval(15)
        while Date.now < deadline {
            for owner in [app, springboard] {
                let button = owner.buttons.matching(refusal).firstMatch
                if button.exists {
                    button.tap()
                    return
                }
            }
        }
    }

    private func text(containing part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func scroll(to element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    func testRefusesAnUnsafeServer() {
        app.tabBars.buttons["Sauvegarde"].tap()
        capture("5-sauvegarde")
        app.buttons["Connecter un stockage"].tap()

        signIn(to: "http://nas.local", as: "alex")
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
