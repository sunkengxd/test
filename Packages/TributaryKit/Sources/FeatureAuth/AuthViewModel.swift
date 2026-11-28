import Foundation
import Observation
import TributaryData
import TributaryModel

@MainActor
@Observable
public final class AuthViewModel {
    public private(set) var state: AuthState = .starting
    public private(set) var isWorking = false
    public private(set) var error: DisplayableError?

    public var phoneNumber = ""
    public var code = ""
    public var password = ""

    private let repository: any AuthRepository

    public init(repository: any AuthRepository) {
        self.repository = repository
    }

    /// Mirrors TDLib's authorization state for as long as the view lives.
    func observe() async {
        for await state in repository.states() {
            if state != self.state {
                code = ""
                error = nil
            }
            self.state = state
        }
    }

    var canSubmitPhone: Bool { phoneNumber.filter(\.isNumber).count >= 7 }

    func submitPhone() {
        let number = "+" + phoneNumber.filter(\.isNumber)
        perform { try await self.repository.submitPhoneNumber(number) }
    }

    func submitCode() {
        perform { try await self.repository.submitCode(self.code) }
    }

    func submitPassword() {
        perform { try await self.repository.submitPassword(self.password) }
    }

    func useQRCode() {
        perform { try await self.repository.requestQRCode() }
    }

    func clearError() { error = nil }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        Task {
            defer { isWorking = false }
            do { try await operation() } catch {
                self.error = error as? DisplayableError ?? DisplayableError(error.localizedDescription)
            }
        }
    }
}
