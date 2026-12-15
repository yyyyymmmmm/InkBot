import Foundation
import Testing
@testable import HermesHQNative

@MainActor @Suite("Browser add-on update", .serialized) struct BrowserAddOnUpdateTests {
    private static func health(_ object: [String: Any]) throws -> JSONValue {
        try JSONValue.parse(JSONSerialization.data(withJSONObject: object))
    }

    @Test func readFromHealth() throws {
        let old = try Self.health(["installed": true, "protocol": 3, "version": "3.7.0"])
        let drift = try Self.health(["installed": false, "protocol": 3, "version": "3.7.0", "drift": ["browser tools unavailable"]])
        let current = try Self.health(["installed": true, "protocol": 3, "version": BrowserAddOn.wantedVersion])
        #expect(BrowserAddOn.need(old) == .outdated)
        #expect(BrowserAddOn.need(drift) == .off)
        #expect(BrowserAddOn.isOn(current))
        #expect(BrowserAddOn.need(current) == nil)
        #expect(try BrowserAddOn.need(Self.health(["installed": false, "protocol": 2])) == nil)
    }

    // MARK: The reminder

    @Test func reminderCountsTheBrowserAddOn() throws {
        let defaults = try #require(UserDefaults(suiteName: "browser-reminder-\(UUID().uuidString)"))
        let reminder = AddOnReminder(defaults: defaults)
        reminder.report(account: "A", state: .ready, without: [])
        #expect(!reminder.badged && reminder.title == nil)
        reminder.reportBrowser(account: "A", need: .off)
        #expect(reminder.badged && reminder.title == "Add-on Update Available" && reminder.spoken == "Add-on update available")
        #expect(reminder.footer == "Hermes’s browser add-on switched itself off after Hermes updated, so you can’t watch a bot’s browser. Add-on 3.13.1 turns it back on.")
        reminder.reportBrowser(account: "A", need: .outdated)
        #expect(reminder.footer == "Hermes’s browser add-on is out of date, so watching a bot’s browser may not work.")

        let later = AddOnReminder(defaults: defaults)
        later.use(account: "A")
        #expect(later.browser == .outdated, "kept for the next launch")
        later.use(account: "B")
        #expect(later.browser == nil, "another gateway has its own")
        later.use(account: "A")

        // Both: one row, both sentences.
        later.report(account: "A", state: .outdated, without: [])
        #expect(later.title == "Add-on Update Available")
        #expect(later.footer == "Hermes’s add-on for \(AppIdentity.current.displayName) is out of date, so some alerts and features don’t work. The browser add-on needs an update too.")
        later.reportBrowser(account: "A", need: .off)
        #expect(later.footer?.hasSuffix("The browser add-on is off until it’s updated too.") == true)
        // The notification add-on not out yet: the browser's update still counts and leads.
        later.noteNotOut(account: "A", want: PushSetupOffer.neededVersion(main: true))
        #expect(later.badged && later.title == "Add-on Update Available")
        #expect(later.footer?.hasPrefix("Hermes’s browser add-on switched itself off") == true)
        // A missing notification add-on with it (the notification add-on came out and went in first: no "not out yet").
        later.report(account: "A", state: .ready, without: [])
        #expect(later.notOut == nil && later.footer?.hasPrefix("Hermes’s browser add-on switched itself off") == true)
        later.report(account: "A", state: .missing, without: [])
        #expect(later.title == "Add-on Needed" && later.spoken == "Add-on update available")

        // Updated: the browser's part goes; push-only words are back.
        later.reportBrowser(account: "A", need: nil)
        #expect(later.browser == nil && defaults.string(forKey: "push.addOnReminder.browser.A") == nil)
        #expect(later.title == "Add-on Needed" && later.spoken == "Add-on needed")
        later.reportBrowser(account: "A", need: .outdated)
        later.signOut(account: "A")
        #expect(later.browser == nil && defaults.string(forKey: "push.addOnReminder.browser.A") == nil)
    }

    // MARK: The sheet

    @Test func browserAloneWalksTheSameSteps() throws {
        let update = AddOnUpdate()
        update.found(setUp: false, why: AddOnUpdate.why(nil, browser: .off), bot: "Hermes", both: false, browserOnly: true)
        #expect(update.addOns == .browser && !update.both)
        #expect(update.steps.map(\.title) == ["Check Hermes", "Install the browser update", "Restart Hermes", "Check it’s on"])
        #expect(AddOnUpdate.why(nil, browser: .off) == "The browser add-on in Hermes switched itself off after Hermes updated, so you can’t watch a bot’s browser. Add-on 3.13.1 turns it back on.")
        #expect(AddOnUpdate.why(nil, browser: .outdated).hasSuffix("This version of the app needs a newer one, or watching may not work."))
        #expect(AddOnUpdate.why(nil, browser: .off).count <= 160 && AddOnUpdate.why(nil, browser: .outdated).count <= 160)
        #expect(update.rowLabel == "Updating Browser Add-on…")

        update.work()
        update.step(.install, .active, detail: AddOnUpdate.installing(AddOnUpdate.browserCopy("Hermes"), 1, of: 1))
        #expect(update.rowStatus == "Install the browser update: Hermes’s browser add-on")
        update.step(.install, .done)
        update.step(.restart, .active, detail: AddOnUpdate.botRestarts("Hermes"))
        update.complete([.restart])
        update.step(.verify, .active, detail: AddOnUpdate.browserCheck)
        #expect(update.headline == "Almost Done…")
        update.installed(browser: "3.10.0")
        update.end(.on(version: update.browserVersion))
        #expect(update.headline == "Browser Add-on 3.10.0 Is On")
        #expect(update.line == "Hermes has the browser add-on \(AppIdentity.current.displayName) needs, so you can watch your bots’ browsers.")

        // Not out yet, and still off after the restart.
        #expect(AddOnUpdate.headline(.notOut(have: "3.7.0", want: "3.10.0", browser: true), setUp: false, addOns: .browser) == "Browser Add-on 3.10.0 Isn’t Out Yet")
        #expect(AddOnUpdate.line(.notOut(have: "3.7.0", want: "3.10.0", browser: true), bot: "Hermes", addOns: .browser).contains("needs browser add-on 3.10.0, but the newest one out is 3.7.0"))
        let drifted = try Self.health(["installed": false, "protocol": 3, "version": "3.10.0", "drift": ["tools moved"]])
        #expect(AddOnUpdate.browserStillOffReason(drifted, bot: "Hermes") == "Hermes restarted, but the browser add-on says: tools moved. Try again, or ask Hermes in its chat.")
        let old = try Self.health(["installed": true, "protocol": 3, "version": "3.7.0"])
        #expect(AddOnUpdate.browserStillOffReason(old, bot: "Hermes") == "Hermes restarted, but its browser add-on is still 3.7.0. Try again, or ask Hermes in its chat.")
        #expect(AddOnUpdate.browserStillOffReason(nil, bot: "Hermes").hasPrefix("Hermes restarted, but its browser add-on didn’t come up."))
    }

    @Test func bothInOneSheet() {
        let update = AddOnUpdate()
        update.found(setUp: false, why: AddOnUpdate.why(.outdated, browser: .outdated), bot: "Hermes", both: true,
                     installNote: AddOnUpdate.installPlan(bots: [], all: 12, browser: true))
        #expect(update.addOns == .both)
        // One install step and one restart for both.
        #expect(update.steps.map(\.title) == ["Check Hermes", "Install both updates", "Restart Hermes", "Check they’re on"])
        #expect(update.steps.filter { $0.id == .restart }.count == 1)
        #expect(AddOnUpdate.installPlan(bots: ["Finance", "Gym"], all: 12, browser: true) == "For Finance and Gym, and the browser add-on for all")
        #expect(AddOnUpdate.installPlan(bots: [], all: 12, browser: true) == "For all 12 bots")
        #expect(AddOnUpdate.why(.outdated, browser: .outdated).contains("both need updating"))
        #expect(AddOnUpdate.why(.bots(["Gym"]), browser: .off).hasSuffix("and the browser add-on needs an update."))
        #expect(update.rowLabel == "Updating Add-ons…")

        // "n of N" runs on into the browser add-on's copy.
        let count = 4
        update.work()
        update.step(.install, .active, detail: AddOnUpdate.installing(AddOnUpdate.browserCopy("Hermes"), count, of: count))
        #expect(update.rowStatus == "Install both updates: Hermes’s browser add-on · 4 of 4")

        update.installed(version: "0.9.40")
        update.installed(browser: "3.10.0")
        update.complete([.install, .restart, .verify])
        update.end(.on(version: update.version))
        #expect(update.headline == "Both Add-ons Are On")
        #expect(update.line == "Hermes has notification add-on 0.9.40 and browser add-on 3.10.0, and every bot has its own copy.")
        #expect(AddOnUpdate.headline(.upToDate, setUp: false, addOns: .both) == "Add-ons Are Up to Date")
        #expect(AddOnUpdate.line(.upToDate, bot: "Hermes", addOns: .both).hasPrefix("Hermes and every bot have the add-ons"))

        // The browser's part didn't go in: the sheet follows the notification add-on alone.
        let narrowed = AddOnUpdate()
        narrowed.found(setUp: false, why: "", bot: "Hermes", both: true)
        narrowed.only(.push)
        #expect(narrowed.addOns == .push && narrowed.steps.map(\.title) == ["Check Hermes", "Install the update", "Restart Hermes", "Check it’s on"])
        let browserOnly = AddOnUpdate()
        browserOnly.found(setUp: false, why: "", bot: "Hermes", both: true)
        browserOnly.only(.browser)
        #expect(browserOnly.addOns == .browser && browserOnly.steps[1].title == "Install the browser update")
    }

    /// Push-only words are exactly what they were.
    @Test func pushOnlyIsUnchanged() {
        let update = AddOnUpdate()
        update.found(setUp: false, why: "", bot: "Hermes", both: false)
        #expect(update.addOns == .push && update.rowLabel == AddOnUpdate.rowTitle && update.rowLabel == "Updating Add-on…")
        #expect(update.steps.map(\.title) == ["Check Hermes", "Install the update", "Restart Hermes", "Check it’s on"])
        #expect(AddOnUpdate.headline(.on(version: "0.9.32"), setUp: false) == "Add-on 0.9.32 Is On")
        #expect(AddOnUpdate.headline(.upToDate, setUp: false) == "Add-on Is Up to Date")
        #expect(AddOnUpdate.line(.on(version: nil), bot: "Hermes") == "Hermes has the newest add-on for \(AppIdentity.current.displayName), and every bot has its own copy.")
        #expect(AddOnUpdate.installTitle(setUp: true, both: true) == "Install the add-ons")
        #expect(AddOnUpdate.verifyTitle(both: false) == "Check it’s on")
        #expect(AddOnUpdate.installPlan(bots: ["Gym"], all: 12) == "For Gym")
    }
}
