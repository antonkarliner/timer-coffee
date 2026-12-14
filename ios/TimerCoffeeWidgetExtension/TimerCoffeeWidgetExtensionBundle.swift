//
//  TimerCoffeeWidgetExtensionBundle.swift
//  TimerCoffeeWidgetExtension
//
//  Created by Anton Karliner on 11/02/2026.
//

import WidgetKit
import SwiftUI
import CoreText

@main
struct TimerCoffeeWidgetExtensionBundle: WidgetBundle {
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
            return
        }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
