import RevueCore
import SwiftUI

@main
struct RevueApp: App {
    @ViewState private var store = AccountStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 760)

        Settings {
            AccountsSettingsView()
                .environment(store)
        }
    }
}
