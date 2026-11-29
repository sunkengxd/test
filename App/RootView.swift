import FeatureAuth
import SwiftUI
import TributaryDesignSystem
import TributaryUI

struct RootView: View {
    let appModel: AppModel

    var body: some View {
        Group {
            switch appModel.phase {
            case .missingConfiguration:
                ContentUnavailableView {
                    Label("Telegram API Keys Needed", systemImage: "key.horizontal")
                } description: {
                    Text("Create an app at my.telegram.org, then copy Config/Secrets.example.xcconfig to Config/Secrets.xcconfig and fill in TELEGRAM_API_ID and TELEGRAM_API_HASH.")
                }
            case .launching:
                Color.feedBackground.ignoresSafeArea()
            case .signedOut:
                if let container = appModel.container {
                    AuthView(model: AuthViewModel(repository: container.auth))
                        .id(ObjectIdentifier(container))
                        .transition(.opacity)
                }
            case .signedIn:
                if let container = appModel.container {
                    MainView(container: container, appModel: appModel)
                        .id(ObjectIdentifier(container))
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
        }
        .animation(.gentle, value: appModel.phase)
        .environment(\.mediaLoader, appModel.mediaLoader)
        .environment(\.playbackPolicy, appModel.playbackPolicy)
        .environment(\.audioPlayback, appModel.audioPlayback)
    }
}
