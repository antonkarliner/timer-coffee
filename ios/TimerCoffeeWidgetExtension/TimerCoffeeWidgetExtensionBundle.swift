//
//  TimerCoffeeWidgetExtensionBundle.swift
//  TimerCoffeeWidgetExtension
//
//  Created by Anton Karliner on 11/02/2026.
//

import WidgetKit
import SwiftUI
import CoreText
import os

@main
struct TimerCoffeeWidgetExtensionBundle: WidgetBundle {
    /// os_log for the font registration, whose failure would otherwise
    /// leave every glyph drawing as a box with no trace.
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "timer.coffee.TimerCoffeeWidgetExtension",
        category: "font"
    )

    init() {
        registerCoffeicoFont()
    }

    var body: some Widget {
        if #available(iOS 16.1, *) {
            BrewingTimerLiveActivity()
        }
        LastRecipeWidget()
        BrewsTodayWidget()
        BrewWidget()
    }

    /// The extension does not inherit a Flutter package's font, so the
    /// Coffeico glyphs need the file registered before any view draws.
    private func registerCoffeicoFont() {
        // Coffeico.ttf copied from the coffeico_plus 1.1.0 package
        // (the version pubspec.lock pins).
        guard let url = Bundle.main.url(forResource: "Coffeico", withExtension: "ttf") else {
            Self.logger.error("Coffeico.ttf not found in the extension bundle; glyphs fall back to a system symbol")
            return
        }
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
            Coffeico.markFontRegistered()
            return
        }
        let code = error.map { CFErrorGetCode($0.takeRetainedValue()) }
        // An already-registered font reports a failure; that is not one.
        if code == CTFontManagerError.alreadyRegistered.rawValue {
            Coffeico.markFontRegistered()
        } else {
            Self.logger.error("Coffeico font registration failed with code \(code.map(String.init) ?? "unknown"); glyphs fall back to a system symbol")
        }
    }
}
