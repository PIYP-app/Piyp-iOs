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
        let deadline = Date.now.addingTimeInterval(240)
        var hasAsked = false
        while !photo.exists, Date.now < deadline {
            if !hasAsked, access.exists {
                // Only once: a tap on the app while the prompt is up makes XCTest refuse the access.
                hasAsked = true
                access.tap()
                XCTAssertTrue(prompt.waitForExistence(timeout: 180))
            }
            if prompt.exists { prompt.buttons["Allow Full Access"].tap() }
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
        let photo = app.buttons["map-photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 60))
        // Leaves the thumbnails time to appear on the map.
        try await Task.sleep(for: .seconds(8))
        capture("4-lieux")
    }

    func testSearches() async throws {
        app.tabBars.buttons["Rechercher"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Lyon, France")).firstMatch
            .waitForExistence(timeout: 60))
        capture("21-recherche")
        tap(field, until: app.keyboards.firstMatch)
        field.typeText("photos de novembre 2026")
        try await waitForPhotos(6)
        capture("22-resultats")
        field.typeText(" lyon")
        try await waitForPhotos(1)
        field.typeText(" zblorg")
        XCTAssertTrue(text(containing: "Piyp ne connaît pas").waitForExistence(timeout: 30))
        capture("23-mot-inconnu")
    }

    /// The sample photos hold no animal, so this only goes as far as saying so.
    func testLooksForAnimals() {
        app.tabBars.buttons["Collections"].tap()
        let link = app.buttons["Animaux"]
        scroll(to: link)
        link.tap()
        XCTAssertTrue(app.navigationBars["Animaux"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Aucun animal"].waitForExistence(timeout: 180))
        capture("24-animaux")
    }

    /// iOS may hide the title, which gives their number, while the person types.
    private func waitForPhotos(_ count: Int) async throws {
        let photos = app.cells.matching(identifier: "photo")
        let deadline = Date.now.addingTimeInterval(30)
        while photos.count != count, Date.now < deadline { try await Task.sleep(for: .milliseconds(500)) }
        XCTAssertEqual(photos.count, count, app.debugDescription)
    }

    /// Makes an album, fills it, marks a favourite, then leaves everything as it was.
    func testMakesAnAlbum() {
        app.tabBars.buttons["Collections"].tap()
        let new = app.buttons["Nouvel album"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 30))
        new.tap()
        let alert = app.alerts["Nouvel album"]
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        alert.textFields.firstMatch.tap()
        alert.textFields.firstMatch.typeText("Vacances")
        alert.buttons["Créer"].tap()
        XCTAssertTrue(app.navigationBars["Vacances"].waitForExistence(timeout: 15))

        app.buttons["Ajouter des photos"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sélectionne des photos"].waitForExistence(timeout: 15))
        let photos = app.cells.matching(identifier: "photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 30))
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        let picker = app.navigationBars["2 sélectionnées"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15))
        capture("17-choisir-des-photos")
        picker.buttons["Ajouter"].tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 15))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 2)
        capture("18-album")

        photos.firstMatch.tap()
        let favorite = app.buttons["Ajouter aux favoris"], undo = app.buttons["Retirer des favoris"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 15))
        favorite.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        app.buttons["Ajouter à un album"].tap()
        let sheet = app.navigationBars["Ajouter à un album"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        capture("19-ajouter-a-un-album")
        sheet.buttons["Terminé"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()

        let album = app.navigationBars["Vacances"]
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        XCTAssertTrue(favorite.waitForNonExistence(timeout: 15))
        album.buttons.firstMatch.tap()
        let favorites = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Favoris")).firstMatch
        XCTAssertTrue(favorites.waitForExistence(timeout: 15))
        capture("20-collections")
        let trip = app.buttons["trip"].firstMatch
        XCTAssertTrue(trip.waitForExistence(timeout: 15))
        favorites.tap()
        XCTAssertTrue(app.navigationBars["Favoris"].waitForExistence(timeout: 15))
        photos.firstMatch.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        undo.tap()
        XCTAssertTrue(favorite.waitForExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(favorite.waitForNonExistence(timeout: 15))
        app.navigationBars["Favoris"].buttons.firstMatch.tap()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Vacances")).firstMatch.tap()
        XCTAssertTrue(album.waitForExistence(timeout: 15))
        app.buttons["Options de l'album"].tap()
        app.buttons["Supprimer l'album"].firstMatch.tap()
        let confirmation = app.alerts.buttons["Supprimer l'album"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        confirmation.tap()
        XCTAssertTrue(app.navigationBars["Collections"].waitForExistence(timeout: 15))
        XCTAssertFalse(favorites.exists)
    }

    /// From the first connection to moving the working folder, on a server that holds two photos. One
    /// of them is not on the iPhone: it goes to the trash and back.
    func testConnectsToAServer() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["PIYP_WEBDAV_URL"] else { throw XCTSkip("Needs a WebDAV server over HTTPS") }
        app.tabBars.buttons["Sauvegarde"].tap()
        app.buttons["Connecter un stockage"].tap()
        signIn(to: url, as: "piyp")

        // The photos first, then the folder of Piyp, which is not created among them.
        XCTAssertTrue(app.navigationBars["Choisir un dossier"].waitForExistence(timeout: 30))
        capture("8-dossiers")
        let folder = app.cells.buttons["Private"]
        XCTAssertTrue(folder.waitForExistence(timeout: 15))
        dismissPasswordPrompt()
        folder.tap()
        XCTAssertTrue(app.navigationBars["Private"].waitForExistence(timeout: 15))
        capture("8-photos-en-ligne")
        // On a slow simulator, iOS may only offer to save the password now, on top of the list.
        let photos = app.cells.buttons["Photos"], refusal = app.buttons["Not Now"]
        for _ in 0..<30 where !photos.isHittable {
            if refusal.exists, refusal.isHittable { refusal.tap() } else { RunLoop.current.run(until: .now + 1) }
        }
        photos.tap()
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
        deleteAndRestoreAPhoto()
        verifyCopiesButKeepThePhotos()
        scroll(to: move)
        move.tap()
        let name = app.textFields["Nom"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        tap(name, until: app.keyboards.firstMatch)
        capture("11-renommer")
        // The tap may put the cursor on either side of the name.
        name.typeText("Mes")
        let renamed = try XCTUnwrap(name.value as? String)
        XCTAssertNotEqual(renamed, "Piyp")
        form.buttons["Déplacer"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 30))
        XCTAssertTrue(text(containing: "Private/\(renamed)").waitForExistence(timeout: 15))

        // Leaves the app as it was, for the tests that come next.
        let disconnect = app.buttons["Déconnecter"]
        scroll(to: disconnect)
        disconnect.tap()
        let confirmation = app.buttons.matching(identifier: "Déconnecter")
        XCTAssertTrue(app.staticTexts["Déconnecter ce stockage ?"].waitForExistence(timeout: 10))
        // The one behind the confirmation cannot be tapped.
        try XCTUnwrap(confirmation.allElementsBoundByIndex.first(where: \.isHittable)).tap()
        XCTAssertTrue(app.buttons["Connecter un stockage"].waitForExistence(timeout: 15))
    }

    private func deleteAndRestoreAPhoto() {
        app.tabBars.buttons["Photos"].tap()
        let photo = app.cells.matching(NSPredicate(format: "value == %@", "Sur le stockage uniquement")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30))
        photo.tap()
        let delete = app.buttons["Supprimer"]
        XCTAssertTrue(delete.waitForExistence(timeout: 15))
        delete.tap()
        let confirmation = app.buttons["Supprimer du stockage"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        capture("12-supprimer")
        confirmation.tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()

        let backup = app.tabBars.buttons["Sauvegarde"]
        XCTAssertTrue(backup.waitForExistence(timeout: 15))
        backup.tap()
        let trash = app.buttons["Corbeille"]
        scroll(to: trash)
        trash.tap()
        let trashed = app.buttons["trashed-photo"].firstMatch
        XCTAssertTrue(trashed.waitForExistence(timeout: 60))
        capture("13-corbeille")
        trashed.tap()
        let restore = app.buttons["Restaurer"]
        XCTAssertTrue(restore.waitForExistence(timeout: 15))
        restore.tap()
        XCTAssertTrue(app.staticTexts["Corbeille vide"].waitForExistence(timeout: 60))
        app.navigationBars["Corbeille"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sauvegarde"].waitForExistence(timeout: 15))
    }

    /// Goes as far as the confirmation of iOS, and refuses: the next tests need the photos.
    private func verifyCopiesButKeepThePhotos() {
        for _ in 0..<6 { app.swipeDown() }
        app.buttons["Sauvegarder maintenant"].tap()
        XCTAssertTrue(app.staticTexts["Tout est sauvegardé"].waitForExistence(timeout: 240))
        capture("16-sauvegarde-complete")
        let link = app.buttons["Libérer de l'espace sur l'iPhone"]
        scroll(to: link)
        link.tap()
        let verify = app.buttons["Vérifier les copies"]
        XCTAssertTrue(verify.waitForExistence(timeout: 30))
        verify.tap()
        let delete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Effacer de l'iPhone")).firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 240))
        capture("14-liberer")
        delete.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let refusal = NSPredicate(format: "NOT label IN %@", ["Delete", "Supprimer"])
        let buttons = [app.alerts, springboard.alerts].map { $0.buttons.matching(refusal).firstMatch }
        let deadline = Date.now.addingTimeInterval(60)
        while !buttons.contains(where: \.exists), Date.now < deadline { RunLoop.current.run(until: .now + 0.5) }
        capture("15-confirmation")
        guard let button = buttons.first(where: \.exists) else { return XCTFail("iOS did not ask") }
        button.tap()
        XCTAssertTrue(button.waitForNonExistence(timeout: 15))
        XCTAssertTrue(delete.waitForExistence(timeout: 15))
        app.navigationBars["Libérer de l'espace"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Sauvegarde"].waitForExistence(timeout: 15))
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

    /// iOS offers to save the password, on top of the app, some time after the connection.
    private func dismissPasswordPrompt() {
        let refusal = app.buttons["Not Now"]
        if refusal.waitForExistence(timeout: 45) { refusal.tap() }
        XCTAssertTrue(refusal.waitForNonExistence(timeout: 15))
    }

    /// A slow simulator loses some taps, for example while a sheet is still moving.
    private func tap(_ element: XCUIElement, until result: XCUIElement) {
        for _ in 0..<4 {
            element.tap()
            if result.waitForExistence(timeout: 15) { return }
        }
        XCTFail("\(element) had no effect")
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
        tap(app.tabBars.buttons["Photos"], until: access)
        let prompt = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertFalse(prompt.waitForExistence(timeout: 5))
        capture("7-sans-acces")

        // Gives the access back, for the tests that come next.
        access.tap()
        XCTAssertTrue(prompt.waitForExistence(timeout: 180))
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
