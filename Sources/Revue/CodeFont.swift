import AppKit
import RevueCore
import SwiftUI

/// The font for code, diffs and blame. Built from the settings here and nowhere else.
@MainActor
struct CodeFont: Equatable {
    let family: String?
    let size: Double

    var nsFont: NSFont {
        if let family, let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size) { return font }
        // Also the answer for a family that was uninstalled since it was chosen.
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var font: Font { Font(nsFont as CTFont) }

    /// Installed families in which every character has the same width.
    static let fixedPitchFamilies: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
        !family.hasPrefix(".") && NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12)?.isFixedPitch == true
    }
}

extension SettingsStore {
    var codeFont: CodeFont { CodeFont(family: settings.codeFontFamily, size: settings.codeFontSize) }
}
