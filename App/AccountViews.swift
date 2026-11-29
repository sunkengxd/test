import FeatureSettings
import SwiftUI
import TributaryUI

/// Account actions: settings and log out (with confirmation).
struct AccountMenu: View {
    let appModel: AppModel
    @State private var confirmingLogOut = false
    @State private var showingSettings = false

    var body: some View {
        Menu {
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
            Divider()
            Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                confirmingLogOut = true
            }
        } label: {
            if let me = appModel.me, me.avatar.photo != nil {
                AvatarView(me.avatar, size: 28)
                    .accessibilityLabel("Account")
            } else {
                Image(systemName: "person.crop.circle")
                    .accessibilityLabel("Account")
            }
        }
        .confirmationDialog("Log out of Telegram on this device?", isPresented: $confirmingLogOut, titleVisibility: .visible) {
            Button("Log Out", role: .destructive) {
                Task { await appModel.logOut() }
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView(policy: appModel.playbackPolicy)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingSettings = false }
                        }
                    }
            }
        }
    }
}

#if os(macOS)
/// The macOS Settings window: playback, power saving and the account.
struct AccountSettingsView: View {
    let appModel: AppModel
    @State private var confirmingLogOut = false

    var body: some View {
        SettingsView(policy: appModel.playbackPolicy, accountSection: AnyView(account))
            .frame(width: 460)
            .frame(minHeight: 420)
            .confirmationDialog("Log out of Telegram on this Mac?", isPresented: $confirmingLogOut) {
                Button("Log Out", role: .destructive) { Task { await appModel.logOut() } }
            }
    }

    private var account: some View {
        Section("Account") {
            LabeledContent("Status", value: appModel.phase == .signedIn ? "Signed in" : "Signed out")
            Button("Log Out…", role: .destructive) { confirmingLogOut = true }
                .disabled(appModel.phase != .signedIn)
        }
    }
}
#endif
