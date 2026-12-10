import RevueCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            AccountsSettingsView()
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
        }
    }
}

private extension Appearance {
    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

struct GeneralSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(ReviewRequestWatcher.self) private var watcher
    @Environment(ReviewRequestNotifier.self) private var notifier

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $store.settings.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Code") {
                Picker("Font", selection: $store.settings.codeFontFamily) {
                    Text("System monospaced").tag(String?.none)
                    Divider()
                    ForEach(fontFamilies, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                LabeledContent("Size") {
                    Text("\(Int(store.settings.codeFontSize)) pt").monospacedDigit()
                    Stepper("Size", value: $store.settings.codeFontSize, in: AppSettings.codeFontSizes, step: 1)
                        .labelsHidden()
                }
                // Short enough to fit the form at the largest size.
                Text(verbatim: "let merged = pull.merge()")
                    .font(store.codeFont.font)
                    .lineLimit(1)
                    .accessibilityLabel("Sample of the code font")
            }
            Section("Notifications") {
                Toggle("Notify when a pull request starts waiting for my review", isOn: $store.settings.notifiesReviewRequests)
                Text("Every account is checked every 5 minutes while Revue is running. A click on the notification opens the pull request.")
                    .font(.callout).foregroundStyle(.secondary)
                if notifier.isDenied {
                    Text("Notifications for Revue are turned off in System Settings, Notifications.")
                        .font(.callout).foregroundStyle(.red)
                }
                if let error = watcher.error ?? notifier.error {
                    Text("The last check failed. \(ErrorText.describe(error))").font(.callout).foregroundStyle(.red)
                }
            }
            ClaudeReviewSettingsSection()
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $store.settings.checksForUpdates)
                UpdateStatusView()
            }
            if let error = store.error {
                Text("The settings could not be saved. \(ErrorText.describe(error))").font(.callout).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 600)
    }

    /// The installed fixed-pitch families, plus the chosen one when it is no longer installed.
    private var fontFamilies: [String] {
        let families = CodeFont.fixedPitchFamilies
        guard let chosen = store.settings.codeFontFamily, !families.contains(chosen) else { return families }
        return families + [chosen]
    }
}

/// The state of the update check, with the one button that fits it. Installing waits for that click.
struct UpdateStatusView: View {
    @Environment(UpdateStore.self) private var updates

    var body: some View {
        if let version = updates.currentVersion {
            LabeledContent("Installed version", value: version)
            status
            if let error = updates.error {
                Text(ErrorText.describe(error)).font(.callout).foregroundStyle(.red)
            }
        } else {
            Text("This copy runs without an app bundle, so it cannot check for updates or install them.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch updates.state {
        case .idle, .upToDate:
            LabeledContent(updates.state == .upToDate ? "Revue is up to date" : "Not checked yet") {
                Button("Check now") { Task { await updates.check() } }
            }
        case .checking:
            LabeledContent("Checking for updates") { ProgressView().controlSize(.small) }
        case .available(let update):
            LabeledContent("Version \(update.version.description) is available") {
                Link("What's new", destination: update.pageURL)
                Button("Install and relaunch") { Task { await updates.install() } }
                    .buttonStyle(.borderedProminent)
            }
        case .downloading(let update, let fraction):
            ProgressView("Downloading version \(update.version.description)", value: fraction)
        case .installing(let update):
            LabeledContent("Installing version \(update.version.description)") { ProgressView().controlSize(.small) }
        }
    }
}

/// The application menu item. It opens the settings, because that is where the answer is shown.
struct CheckForUpdatesCommand: View {
    let updates: UpdateStore
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Check for Updates...") {
            openSettings()
            Task { await updates.check() }
        }
        .disabled(updates.currentVersion == nil || updates.isBusy)
    }
}
