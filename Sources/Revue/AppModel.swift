import AppKit
import RevueCore
import SwiftUI

/// Everything that lives as long as the app, and the two things it does without being asked:
/// looking for a newer release and looking for new review requests.
/// What the menu bar asks the window to do. The window watches it.
@MainActor
@Observable
final class AppCommands {
    var isQuickOpenShown = false
    /// Bumped by "Back".
    var backSignal = 0
}

@MainActor
final class AppModel {
    let commands = AppCommands()
    let accounts = AccountStore()
    let settings = SettingsStore()
    let updates = UpdateStore(currentVersion: Updater.currentVersion, installer: Updater.install)
    let watcher = ReviewRequestWatcher()
    let notifier = ReviewRequestNotifier()
    let claudeReview = ClaudeReviewStore()

    private var started = false

    /// Safe to call more than once: every window calls it, the work starts with the first.
    func start() {
        guard !started else { return }
        started = true
        notifier.start()
        // Both loops run until the app quits. Sleep only throws on cancellation, and nothing cancels them.
        Task {
            try? await Task.sleep(for: UpdateCheck.firstCheckDelay)
            while true {
                if settings.settings.checksForUpdates { await updates.check() }
                try? await Task.sleep(for: UpdateCheck.interval)
            }
        }
        Task {
            while true {
                // The queue is read either way, because the sidebar shows how long it is; the setting decides
                // about the banners only. What was read counts as seen, so turning banners on later announces nothing old.
                let news = await watcher.check(accounts: accounts.accounts, client: accounts.client(for:))
                if settings.settings.notifiesReviewRequests { await notifier.post(news) }
                try? await Task.sleep(for: ReviewRequests.interval)
            }
        }
    }

    /// Through AppKit rather than `preferredColorScheme`, which does not return to the system setting reliably.
    func applyAppearance() {
        NSApp.appearance = switch settings.settings.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

extension View {
    /// Every store the screens read from the environment.
    func environment(_ model: AppModel) -> some View {
        environment(model.accounts)
            .environment(model.settings)
            .environment(model.updates)
            .environment(model.watcher)
            .environment(model.notifier)
            .environment(model.commands)
            .environment(model.claudeReview)
    }
}
