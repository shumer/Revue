import Foundation
import Testing
@testable import RevueCore

@MainActor
struct AppSettingsTests {
    private let fileURL = FileManager.default.temporaryDirectory.appending(path: "revue-tests-\(UUID().uuidString)/settings.json")

    @Test func aFreshStartHasDefaultsAndChangesSurviveARestart() throws {
        let store = SettingsStore(archive: .init(fileURL: fileURL))
        #expect(store.settings == AppSettings() && store.error == nil)
        #expect(store.settings.appearance == .system && store.settings.codeFontFamily == nil && store.settings.codeFontSize == 12)
        #expect(store.settings.notifiesReviewRequests && store.settings.checksForUpdates)

        store.settings.appearance = .dark
        store.settings.codeFontFamily = "Menlo"
        store.settings.codeFontSize = 15
        store.settings.notifiesReviewRequests = false

        let reopened = SettingsStore(archive: .init(fileURL: fileURL))
        #expect(reopened.settings == store.settings)
        #expect(reopened.settings.appearance == .dark && reopened.settings.codeFontFamily == "Menlo" && reopened.settings.codeFontSize == 15)
    }

    @Test func aFileFromAnOlderBuildAndOutOfRangeSizesStillLoad() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"appearance": "light", "codeFontSize": 400}"#.utf8).write(to: fileURL)
        let store = SettingsStore(archive: .init(fileURL: fileURL))
        #expect(store.error == nil && store.settings.appearance == .light)
        #expect(store.settings.codeFontSize == 24 && store.settings.checksForUpdates)
        #expect(AppSettings.clamped(2) == 9 && AppSettings.clamped(12.4) == 12)
    }

    @Test func anUnreadableFileFallsBackToDefaultsAndSaysSo() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: fileURL)
        let store = SettingsStore(archive: .init(fileURL: fileURL))
        #expect(store.settings == AppSettings() && store.error != nil)
    }
}
