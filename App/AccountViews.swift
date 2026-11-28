import SwiftUI

/// Account actions: log out (with confirmation).
struct AccountMenu: View {
    let appModel: AppModel
    @State private var confirmingLogOut = false

    var body: some View {
        Menu {
            Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                confirmingLogOut = true
            }
        } label: {
            Image(systemName: "person.crop.circle")
        }
        .confirmationDialog("Log out of Telegram on this device?", isPresented: $confirmingLogOut, titleVisibility: .visible) {
            Button("Log Out", role: .destructive) {
                Task { await appModel.logOut() }
            }
        }
    }
}

#if os(macOS)
struct AccountSettingsView: View {
    let appModel: AppModel
    @State private var confirmingLogOut = false

    var body: some View {
        Form {
            Section("Account") {
                LabeledContent("Status", value: appModel.phase == .signedIn ? "Signed in" : "Signed out")
                Button("Log Out…", role: .destructive) { confirmingLogOut = true }
                    .disabled(appModel.phase != .signedIn)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .padding()
        .confirmationDialog("Log out of Telegram on this Mac?", isPresented: $confirmingLogOut) {
            Button("Log Out", role: .destructive) { Task { await appModel.logOut() } }
        }
    }
}
#endif
