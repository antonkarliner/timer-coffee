//
//  Timer_CoffeeUITestsLaunchTests.swift
//  Timer.CoffeeUITests
//
//  Created by Anton Karliner on 18.12.2023.
//

import StoreKitTest
import XCTest

final class Timer_CoffeeUITestsLaunchTests: XCTestCase {

    override class var runsForEachTargetApplicationUIConfiguration: Bool {
        false
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLaunch() throws {
        let app = XCUIApplication()
        app.launch()

        // Insert steps here to perform after app launch but before taking a screenshot,
        // such as logging into a test account or navigating somewhere in the app

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Launch Screen"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// Verifies the customer-facing catalog and that StoreKit receives the correct
/// product type. StoreKit Test never charges an Apple Account.
final class SupportPurchaseTests: XCTestCase {
    @MainActor
    func testMonthlyAndOneTimeSupport() async throws {
        guard #available(iOS 16.4, *) else { throw XCTSkip("URL launch requires iOS 16.4") }
        continueAfterFailure = false
        let catalog = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Timer", withExtension: "storekit"))
        let store = try SKTestSession(contentsOf: catalog)
        store.locale = Locale(identifier: "en_US")
        store.storefront = "USA"
        store.disableDialogs = true
        XCTAssertTrue(store.disableDialogs, "Local StoreKit session was not configured")
        store.clearTransactions()
        defer { store.resetToDefaultState(); store.clearTransactions() }

        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["tabItem_2"].waitForExistence(timeout: 45))
        app.descendants(matching: .any)["tabItem_2"].firstMatch.tap()
        let support = app.descendants(matching: .any)["supportTimerCoffee"].firstMatch
        for _ in 0..<4 {
            if support.exists && support.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(support.isHittable, app.debugDescription)
        let hub = XCTAttachment(screenshot: app.screenshot())
        hub.name = "Hub support entry"
        hub.lifetime = .keepAlways
        add(hub)
        support.tap()
        let monthly = app.buttons["Aeropress Supporter · $2.99/month"]
        XCTAssertTrue(monthly.waitForExistence(timeout: 60), app.debugDescription)
        let pourOver = app.buttons["Pour-over Supporter · $4.99/month"]
        let chemex = app.buttons["Chemex Supporter · $9.99/month"]
        XCTAssertTrue(pourOver.exists && chemex.exists)
        XCTAssertLessThan(monthly.frame.midY, pourOver.frame.midY)
        XCTAssertLessThan(pourOver.frame.midY, chemex.frame.midY)
        let review = XCTAttachment(screenshot: app.screenshot())
        review.name = "Monthly support"
        review.lifetime = .keepAlways
        add(review)
        func checkRestore(_ message: String, _ screenshot: String) {
            let menu = app.buttons["Show menu"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 5), app.debugDescription)
            menu.tap()
            let restore = app.descendants(matching: .any)["Restore purchases"].firstMatch
            XCTAssertTrue(restore.waitForExistence(timeout: 5), app.debugDescription)
            restore.tap()
            let result = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", message)).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 12), app.debugDescription)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = screenshot
            shot.lifetime = .keepAlways
            add(shot)
            _ = result.waitForNonExistence(timeout: 6)
        }
        checkRestore("No active subscription found.", "Empty restore")
        monthly.tap()
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 20))
        XCTAssertTrue(store.allTransactions().contains { $0.productIdentifier == "support_aeropress_monthly" })
        let success = XCTAttachment(screenshot: app.screenshot())
        success.name = "Support success"
        success.lifetime = .keepAlways
        add(success)
        app.buttons["OK"].tap()
        checkRestore("Purchase history restored.", "Active restore")

        app.buttons["One-time coffee"].tap()
        let products = app.descendants(matching: .any)
        let coffee = products["productButton_tip_small_coffee"].firstMatch
        let medium = products["productButton_tip_medium_coffee"].firstMatch
        let large = products["productButton_tip_large_coffee"].firstMatch
        for tier in [coffee, medium, large] {
            XCTAssertTrue(tier.waitForExistence(timeout: 12), app.debugDescription)
        }
        XCTAssertLessThan(coffee.frame.midY, medium.frame.midY)
        XCTAssertLessThan(medium.frame.midY, large.frame.midY)
        let oneTime = XCTAttachment(screenshot: app.screenshot())
        oneTime.name = "One-time coffees"
        oneTime.lifetime = .keepAlways
        add(oneTime)
        coffee.tap()
        XCTAssertTrue(app.buttons["OK"].waitForExistence(timeout: 20))
        XCTAssertTrue(store.allTransactions().contains { $0.productIdentifier == "tip_small_coffee" })
        app.buttons["OK"].tap()

        if #available(iOS 17.0, *) {
            try await store.setSimulatedError(.generic(.unknown), forAPI: .purchase)
            coffee.tap()
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Couldn’t complete your payment")).firstMatch.waitForExistence(timeout: 20))
            let failure = XCTAttachment(screenshot: app.screenshot())
            failure.name = "Support failure"
            failure.lifetime = .keepAlways
            add(failure)
        }
    }
}
