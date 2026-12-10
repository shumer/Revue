import RevueCore
import SwiftUI

@main
struct RevueApp: App {
    @ViewState private var model: AppModel

    init() {
        let model = AppModel()
        // Before the first window: a click on a banner can be what launched the app.
        model.start()
        _model = ViewState(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 520)
                .onChange(of: model.settings.settings.appearance, initial: true) { model.applyAppearance() }
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesCommand(updates: model.updates)
            }
            CommandMenu("Go") {
                Button("Quick Open...") { model.commands.isQuickOpenShown = true }
                    .keyboardShortcut("k")
                Button("Back") { model.commands.backSignal += 1 }
                    .keyboardShortcut("[")
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
