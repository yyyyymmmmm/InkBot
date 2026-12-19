import XCTest

extension ComposerUITests {
    @MainActor func testContextSheetShowsActionsAndPreservesDraft() throws {
        let (_, app) = try start()
        let field = app.textViews["composer.text"]
        field.typeText("draft stays here")
        app.buttons["composer.plus"].tap()
        XCTAssertTrue(app.staticTexts["Add"].waitForExistence(timeout: 8))
        let photos = app.buttons["composer.plus.photos"]
        XCTAssertTrue(photos.exists)
        XCTAssertFalse(app.buttons["composer.plus.prompts"].exists)
        let camera = app.buttons["composer.plus.camera"], files = app.buttons["composer.plus.files"]
        XCTAssertTrue(camera.exists && files.exists)
        XCTAssertEqual(camera.frame.width, camera.frame.height, accuracy: 1)
        XCTAssertLessThan(camera.frame.maxY, photos.frame.minY)
        XCTAssertEqual(photos.label, "All Photos")
        XCTAssertEqual(photos.frame.midX, files.frame.midX, accuracy: 1)
        XCTAssertEqual(photos.frame.width, files.frame.width, accuracy: 1)
        let paste = app.buttons["composer.plus.paste"]
        if paste.exists { XCTAssertGreaterThan(paste.frame.midY, files.frame.midY) }
        XCTAssertLessThan(photos.frame.midY, files.frame.midY)
        XCTAssertFalse(app.buttons["composer.plus.dictate"].exists, "dictation is not an entry in the Add panel")
        XCTAssertFalse(app.buttons["composer.plus.link"].exists)
        XCTAssertFalse(app.buttons["composer.plus.commands"].exists)
        XCTAssertFalse(app.buttons["chat.more.browser"].exists)
        XCTAssertTrue(app.buttons["Close"].exists)
        // The out-of-process Photos picker loads asynchronously on a freshly booted simulator.
        Thread.sleep(forTimeInterval: 8)
        let privacyOK = app.buttons["OK"]
        if privacyOK.exists {
            privacyOK.tap()
            Thread.sleep(forTimeInterval: 2) // let the Photos privacy notice finish dismissing
        }
        IPad.shot(app, "composer-add-context", in: self)
        app.buttons["Close"].tap()
        XCTAssertTrue(IPad.waitUntil(timeout: 5) { !app.staticTexts["Add"].exists })
        XCTAssertEqual(field.value as? String, "draft stays here")
    }

    /// Confirming a recent photo closes the sheet and adds it to the tray (the simulator's library has
    /// photos: `xcrun simctl addmedia` before the run).
    @MainActor func testContextSheetRecentPhotoAttaches() throws {
        let (_, app) = try start()
        app.buttons["composer.plus"].tap()
        XCTAssertTrue(app.staticTexts["Add"].waitForExistence(timeout: 8))
        let privacyOK = app.buttons["OK"]
        if privacyOK.waitForExistence(timeout: 6) { privacyOK.tap(); Thread.sleep(forTimeInterval: 2) }
        let strip = app.descendants(matching: .any)["composer.plus.recentPhotos"]
        XCTAssertTrue(strip.waitForExistence(timeout: 8), "the recent photos row")
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        if !photo.waitForExistence(timeout: 15) { print(app.debugDescription) }
        XCTAssertTrue(photo.exists, "a recent photo shows in the row")
        let camera = app.buttons["composer.plus.camera"].frame
        XCTAssertEqual(camera.midY, photo.frame.midY, accuracy: 2)
        XCTAssertEqual(camera.width, photo.frame.width, accuracy: 2)
        XCTAssertEqual(camera.height, photo.frame.height, accuracy: 2)
        IPad.shot(app, "composer-add-context-photos", in: self)
        photo.tap()
        let confirm = app.buttons["composer.plus.attachPhotos"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(IPad.waitUntil(timeout: 8) { !app.staticTexts["Add"].exists }, "the sheet closes on a pick")
        XCTAssertTrue(app.buttons["composer.tray.tile.0"].waitForExistence(timeout: 20), "the photo is in the tray")
        IPad.shot(app, "composer-recent-photo-in-tray", in: self)
    }

    /// Owner 2026-11-18: in Dark the sheet "looks awful: the buttons are black and the pop up is light". Then
    /// 2026-11-19, of + / the model sheet / Commands side by side in Dark: every pop-up is "lighter grey glass, like
    /// Commands". So the sheet is Commands' own glass, its tiles Commands' frosted cards (no black buttons on a light
    /// sheet), over a plain chat and over a white picture at Dim 0 (the worst case), in Dark and Light.
    @MainActor func testContextSheetIsCommandsGlassOverABrightPicture() throws {
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("context-sheet-background.png")
        let white = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 120)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 120))
        }
        try XCTUnwrap(white.pngData()).write(to: picture)
        for (mode, pictured) in [("dark", true), ("light", true), ("dark", false)] {
            let background = pictured ? ["-InkBotDebugChatBackground", picture.path, "-InkBotDebugChatBackgroundDim", "0"] : []
            let (_, app) = try start(arguments: background + ["-InkBotDebugAppearance", mode])
            app.buttons["composer.plus"].tap()
            let title = app.staticTexts["Add"]
            XCTAssertTrue(title.waitForExistence(timeout: 8))
            let privacyOK = app.buttons["OK"]
            if privacyOK.waitForExistence(timeout: 5) { privacyOK.tap() }
            Thread.sleep(forTimeInterval: 2)
            let name = "\(mode)\(pictured ? " over a white picture" : "")"
            let plusClose = app.buttons["Close"].frame
            let shot = app.screenshot()
            IPad.shot(app, "composer-add-context-\(pictured ? "white-picture" : "no-picture")-\(mode)", in: self)
            let plus = Self.medianLuminance(shot, in: Self.besideClose(plusClose))
            // The Camera card lifted off the sheet's glass (the glass darkens down the sheet, so the header beside ✕).
            let camera = app.buttons["composer.plus.camera"].frame
            let tile = Self.medianLuminance(shot, in: CGRect(x: camera.minX + 8, y: camera.minY + 6, width: camera.width - 16, height: 12))
            let gap = plus
            app.buttons["Close"].tap()
            XCTAssertTrue(IPad.waitUntil(timeout: 5) { !title.exists })
            Thread.sleep(forTimeInterval: 0.8)

            app.buttons["composer.commands"].tap()
            let commandsClose = app.buttons["Close"]
            XCTAssertTrue(commandsClose.waitForExistence(timeout: 8), "the Commands sheet")
            Thread.sleep(forTimeInterval: 1.5)
            let commands = Self.medianLuminance(app.screenshot(), in: Self.besideClose(commandsClose.frame))
            XCTAssertEqual(plus, commands, accuracy: 0.04, "\(name): + is Commands' glass (+ \(plus), Commands \(commands))")
            if mode == "dark" {
                XCTAssertGreaterThan(tile, gap, "\(name): the tiles are frosted cards lifted off the glass, not black buttons (tile \(tile), glass beside it \(gap))")
            }
            app.terminate()
        }
    }

    @MainActor func testPlusSheetExcludesModelControlsAndScreen() throws {
        let (_, app) = try start(arguments: ["-InkBotDebugModelPanelSample", "YES"])
        app.buttons["composer.plus"].tap()
        XCTAssertTrue(app.staticTexts["Add"].waitForExistence(timeout: 8), "the Compact + sheet opens")
        let privacyOK = app.buttons["OK"]
        if privacyOK.waitForExistence(timeout: 3) { privacyOK.tap() }

        XCTAssertTrue(app.buttons["composer.plus.files"].waitForExistence(timeout: 8))
        for id in ["composer.plus.model", "composer.plus.allModels", "composer.plus.thinking", "chat.more.screen"] {
            XCTAssertFalse(app.descendants(matching: .any)[id].exists, id)
        }
    }

    /// A strip of the sheet right of its ✕, left of every title: the sheet's own surface.
    private static func besideClose(_ close: CGRect) -> CGRect {
        CGRect(x: close.maxX + 8, y: close.midY - 5, width: 20, height: 10)
    }

    /// The median relative luminance (0…1) of the screenshot inside `rect` (points): the words on it don't move it.
    private static func medianLuminance(_ shot: XCUIScreenshot, in rect: CGRect) -> Double {
        let image = shot.image
        guard let cg = image.cgImage, rect.width > 4, rect.height > 4 else { return -1 }
        let scale = image.scale
        let box = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        guard let crop = cg.cropping(to: box) else { return -1 }
        let w = crop.width, h = crop.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        func linear(_ v: UInt8) -> Double { let c = Double(v) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        var values: [Double] = []
        for i in stride(from: 0, to: bytes.count, by: 16) {
            values.append(0.2126 * linear(bytes[i]) + 0.7152 * linear(bytes[i + 1]) + 0.0722 * linear(bytes[i + 2]))
        }
        values.sort()
        return values.isEmpty ? -1 : values[values.count / 2]
    }
}
