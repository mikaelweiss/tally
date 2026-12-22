import SwiftUI
import TallyCore

/// Says what deleting an account will do, then does it.
@MainActor
@Observable
public final class AccountDeletion {
    fileprivate enum Step {
        case confirm(Account)
        case needsAdmin([String])
        case failed(String)
    }

    fileprivate var step: Step?
    public private(set) var isWorking = false
    private var client: TallyAPIClient?
    private var finish: ((Account) -> Void)?

    public init() {}

    /// `finish` runs once the server has deleted the account.
    public func ask(_ client: TallyAPIClient?, finish: @escaping (Account) -> Void) {
        guard let client else {
            step = .failed(String(localized: "This device isn’t signed in to that account."))
            return
        }
        self.client = client
        self.finish = finish
        work {
            let account = try await client.account()
            let teams = account.names(.needsAdmin)
            self.step = teams.isEmpty ? .confirm(account) : .needsAdmin(teams)
        }
    }

    fileprivate func delete(_ account: Account) {
        guard let client else { return }
        work {
            try await client.deleteAccount()
            self.finish?(account)
        }
    }

    private func work(_ operation: @escaping () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            do { try await operation() } catch { step = .failed(error.localizedDescription) }
            isWorking = false
        }
    }

    fileprivate var title: String {
        switch step {
        case let .confirm(account) where !account.email.isEmpty: String(localized: "Delete the account for \(account.email)?")
        case .confirm: String(localized: "Delete your account?")
        case .needsAdmin: String(localized: "Choose Another Admin First")
        case .failed, nil: String(localized: "Couldn’t Delete Account")
        }
    }

    fileprivate var message: String {
        switch step {
        case let .confirm(account):
            let deleted = account.names(.deleted), kept = account.names(.kept)
            return [
                deleted.isEmpty ? nil : String(localized: "\(list(deleted)) will be deleted, with all its time and invoices."),
                kept.isEmpty ? nil : String(localized: "Your hours stay in \(list(kept)), without your name."),
                String(localized: "You can’t undo this."),
            ].compactMap(\.self).joined(separator: " ")
        case let .needsAdmin(teams):
            return String(localized: "You’re the only admin of \(list(teams)). In Tally for Mac, make someone else an admin, then delete your account.")
        case let .failed(reason): return reason
        case nil: return ""
        }
    }

    private func list(_ names: [String]) -> String {
        names.map { "“\($0)”" }.formatted(.list(type: .and))
    }
}

public extension View {
    func deletesAccount(_ deletion: AccountDeletion) -> some View {
        alert(deletion.title, isPresented: Binding { deletion.step != nil } set: {
            if !$0 {
                deletion.step = nil
            }
        }, presenting: deletion.step) { step in
            if case let .confirm(account) = step {
                Button("Delete Account", role: .destructive) { deletion.delete(account) }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { _ in
            Text(deletion.message)
        }
    }
}
