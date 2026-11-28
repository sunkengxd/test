import SwiftUI
import TributaryDesignSystem
import TributaryModel

public struct AuthView: View {
    @State private var model: AuthViewModel

    public init(model: AuthViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(spacing: 28) {
                    BrandMark()
                        .padding(.top, 48)
                    step
                        .id(stepID)
                        .transition(.asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        ))
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .animation(.gentle, value: stepID)
        .task { await model.observe() }
    }

    private var stepID: String {
        switch model.state {
        case .starting: "starting"
        case .waitingForPhoneNumber: "phone"
        case .waitingForCode: "code"
        case .waitingForPassword: "password"
        case .waitingForQRConfirmation: "qr"
        case .unsupported: "unsupported"
        case .ready, .loggingOut, .closed: "done"
        }
    }

    @ViewBuilder private var step: some View {
        switch model.state {
        case .starting, .ready, .loggingOut, .closed:
            ProgressView().controlSize(.large).padding(.top, 40)
        case .waitingForPhoneNumber:
            PhoneStep(model: model)
        case .waitingForCode(let info):
            CodeStep(model: model, info: info)
        case .waitingForPassword(let hint):
            PasswordStep(model: model, hint: hint)
        case .waitingForQRConfirmation(let link):
            QRStep(link: link)
        case .unsupported(let message):
            ContentUnavailableView("Continue in Telegram", systemImage: "paperplane", description: Text(message))
        }
    }
}

// MARK: - Steps

private struct StepHeader: View {
    let title: LocalizedStringKey
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.title.bold())
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

private struct ErrorText: View {
    let error: DisplayableError?

    var body: some View {
        if let error {
            Label(error.message, systemImage: "exclamationmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.red)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }
}

private struct PrimaryButton: View {
    let title: LocalizedStringKey
    let isWorking: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isWorking ? 0 : 1)
                if isWorking { ProgressView().tint(.white) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .disabled(!isEnabled || isWorking)
        .keyboardShortcut(.defaultAction)
    }
}

private struct PhoneStep: View {
    @Bindable var model: AuthViewModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(title: "Your Phone Number", message: "Sign in with your Telegram account to bring all your channels into one feed.")

            HStack(spacing: 6) {
                Text("+").font(.title2.weight(.medium)).foregroundStyle(.secondary)
                TextField("Phone number", text: $model.phoneNumber)
                    .font(.title2.weight(.medium))
                    .textContentType(.telephoneNumber)
                    #if os(iOS)
                    .keyboardType(.phonePad)
                    #endif
                    .focused($focused)
                    .onSubmit { if model.canSubmitPhone { model.submitPhone() } }
            }
            .padding(.horizontal, 18)
            .frame(height: 58)
            .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))

            ErrorText(error: model.error)

            PrimaryButton(title: "Continue", isWorking: model.isWorking, isEnabled: model.canSubmitPhone, action: model.submitPhone)

            Button("Log in with QR Code", systemImage: "qrcode", action: model.useQRCode)
                .buttonStyle(.borderless)
                .font(.callout.weight(.medium))
        }
        .animation(.gentle, value: model.error)
        .onAppear { focused = true }
    }
}

private struct CodeStep: View {
    @Bindable var model: AuthViewModel
    let info: AuthState.CodeInfo
    @FocusState private var focused: Bool
    @State private var shake = 0

    private var length: Int { info.length ?? 5 }

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(title: "Enter Code", message: "\(info.deliveryDescription)\n\(info.phoneNumber)")

            ZStack {
                // A hidden field drives the boxes so paste and one-time-code autofill keep working.
                TextField("", text: $model.code)
                    .textContentType(.oneTimeCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .focused($focused)
                    .opacity(0.02)
                    .onChange(of: model.code) { _, newValue in
                        let digits = String(newValue.filter(\.isNumber).prefix(length))
                        if digits != newValue { model.code = digits }
                        if digits.count == length { model.submitCode() }
                    }

                HStack(spacing: 10) {
                    ForEach(0..<length, id: \.self) { index in
                        CodeBox(character: character(at: index), isActive: focused && index == model.code.count)
                    }
                }
                .contentShape(.rect)
                .onTapGesture { focused = true }
            }
            .keyframeAnimator(initialValue: 0.0, trigger: shake) { content, x in
                content.offset(x: x)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(-14, duration: 0.07)
                    SpringKeyframe(12, duration: 0.07)
                    SpringKeyframe(-8, duration: 0.07)
                    SpringKeyframe(0, duration: 0.1)
                }
            }

            ErrorText(error: model.error)
            if model.isWorking { ProgressView() }
        }
        .animation(.gentle, value: model.error)
        .sensoryFeedback(.error, trigger: model.error) { _, new in new != nil }
        .onChange(of: model.error) { _, error in
            if error != nil {
                shake += 1
                model.code = ""
            }
        }
        .onAppear { focused = true }
    }

    private func character(at index: Int) -> String? {
        let characters = Array(model.code)
        return index < characters.count ? String(characters[index]) : nil
    }
}

private struct CodeBox: View {
    let character: String?
    let isActive: Bool

    var body: some View {
        Text(character ?? " ")
            .font(.title.weight(.semibold).monospacedDigit())
            .frame(width: 48, height: 58)
            .glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: isActive ? 2 : 0)
            }
            .scaleEffect(character == nil ? 1 : 1.04)
            .animation(.snappyBounce, value: character)
            .animation(.snappy, value: isActive)
    }
}

private struct PasswordStep: View {
    @Bindable var model: AuthViewModel
    let hint: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(title: "Two-Step Verification", message: hint.isEmpty
                ? "Your account is protected with an additional password."
                : "Your account is protected with an additional password.\nHint: \(hint)")

            SecureField("Password", text: $model.password)
                .textContentType(.password)
                .font(.title3)
                .focused($focused)
                .onSubmit(model.submitPassword)
                .padding(.horizontal, 18)
                .frame(height: 58)
                .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))

            ErrorText(error: model.error)

            PrimaryButton(title: "Sign In", isWorking: model.isWorking, isEnabled: !model.password.isEmpty, action: model.submitPassword)
        }
        .animation(.gentle, value: model.error)
        .onAppear { focused = true }
    }
}

private struct QRStep: View {
    let link: String

    var body: some View {
        VStack(spacing: 22) {
            StepHeader(title: "Scan to Log In", message: "Open Telegram on your phone, go to Settings → Devices → Link Desktop Device, and scan this code.")
            QRCodeView(content: link)
                .frame(width: 240, height: 240)
                .padding(18)
                .background(.white, in: .rect(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 24, y: 10)
                .contentTransition(.opacity)
                .animation(.gentle, value: link)
        }
    }
}

// MARK: - Decoration

private struct BrandMark: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.66, blue: 1), Color(red: 0.16, green: 0.42, blue: 0.94)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 96, height: 96)
                .shadow(color: Color.accentColor.opacity(0.35), radius: 22, y: 10)
            Image(systemName: "square.stack.3d.down.forward.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.white)
                .symbolEffect(.bounce, value: animate)
        }
        .onAppear { animate = true }
        .accessibilityHidden(true)
    }
}

/// Slow-moving soft color field behind the sign-in flow.
private struct AuroraBackground: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate / 8
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [Float(0.5 + 0.18 * sin(t)), Float(0.5 + 0.12 * cos(t * 1.3))], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .accentColor.opacity(0.35), .cyan.opacity(0.18), .indigo.opacity(0.28),
                    .clear, .accentColor.opacity(0.12), .clear,
                    .clear, .clear, .clear,
                ]
            )
        }
        .background(Color.feedBackground)
        .ignoresSafeArea()
    }
}
