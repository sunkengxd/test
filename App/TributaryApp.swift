import SwiftUI

@main
struct TributaryApp: App {
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(appModel: appModel)
        }
        #if os(macOS)
        .defaultSize(width: 1200, height: 840)
        .windowToolbarStyle(.unified)
        #endif

        #if os(macOS)
        Settings {
            AccountSettingsView(appModel: appModel)
        }
        #endif
    }
}
