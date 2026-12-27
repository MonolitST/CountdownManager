import Combine
import CountdownCore
import Foundation

@MainActor
package final class MoneyStore: ObservableObject {
    private enum LoadState {
        case unloaded, loading, ready, unavailable
    }

    private enum Write {
        case operations([MoneyOperation])
        case balance(Int64, day: Day)
    }

    private let repository: MoneyRepository
    private let now: () -> Date
    package let noteLimit: Int

    @Published private var loadState = LoadState.unloaded
    @Published private var journal = MoneyJournal()
    @Published package private(set) var isSaving = false
    @Published package private(set) var error: String?

    package var isLoading: Bool { loadState == .unloaded || loadState == .loading }
    package var isUnavailable: Bool { loadState == .unavailable }
    @Published var archiveInProgress = false
    package var canMutate: Bool { loadState == .ready && !isSaving && !archiveInProgress }
    package var operations: [MoneyOperation] { journal.operations }
    package var currentBalance: Decimal? { journal.currentBalance }

    package init(fileURL: URL, now: @escaping () -> Date = Date.init,
                 noteLimit: Int = ContentLimits.standard.moneyOperationNoteCharacters) {
        self.repository = MoneyRepository(fileURL: fileURL)
        self.now = now
        self.noteLimit = noteLimit
    }

    package func load() async {
        guard loadState != .loading, !isSaving, !archiveInProgress else { return }
        loadState = .loading
        do {
            journal = try await repository.loadJournal()
            error = nil
            loadState = .ready
        } catch {
            loadState = .unavailable
            self.error = AppText.string("money.error.read")
        }
    }

    package func clearError() {
        if !isUnavailable { error = nil }
    }

    package func insert(_ operation: MoneyOperation) -> Task<Bool, Never>? {
        guard canMutate, validateDate(operation) else { return nil }
        guard !operations.contains(where: { $0.id == operation.id }) else { return rejectChangedOperation() }
        guard validateNote(operation, replacing: nil) else { return nil }
        return startWrite(.operations([operation] + operations))
    }

    package func update(_ operation: MoneyOperation, replacing expected: MoneyOperation) -> Task<Bool, Never>? {
        guard canMutate, validateDate(operation) else { return nil }
        guard operation.id == expected.id, let index = operations.firstIndex(of: expected) else {
            return rejectChangedOperation()
        }
        guard validateNote(operation, replacing: expected) else { return nil }
        var candidate = operations
        candidate[index] = operation
        return startWrite(.operations(candidate))
    }

    package func remove(_ expected: MoneyOperation) -> Task<Bool, Never>? {
        guard canMutate else { return nil }
        guard let index = operations.firstIndex(of: expected) else { return rejectChangedOperation() }
        var candidate = operations
        candidate.remove(at: index)
        return startWrite(.operations(candidate))
    }

    package func setBalance(_ amount: Int64) -> Task<Bool, Never>? {
        guard canMutate else { return nil }
        return startWrite(.balance(amount, day: Day(now())))
    }

    private func validateDate(_ operation: MoneyOperation) -> Bool {
        guard operation.day <= Day(now()) else {
            error = AppText.string("money.error.futureDate")
            return false
        }
        return true
    }

    private func validateNote(_ operation: MoneyOperation, replacing existing: MoneyOperation?) -> Bool {
        guard operation.note.count <= max(noteLimit, existing?.note.count ?? 0) else {
            error = AppText.string("money.noteTooLong", String(noteLimit))
            return false
        }
        return true
    }

    private func rejectChangedOperation() -> Task<Bool, Never>? {
        error = AppText.string("money.error.operationChanged")
        return nil
    }

    private func startWrite(_ change: Write) -> Task<Bool, Never> {
        // The window's Quit handler can run as soon as the accepting action returns.
        // Reserve the write before scheduling its task and publish the journal after commit.
        isSaving = true
        return Task { await persist(change) }
    }

    private func persist(_ change: Write) async -> Bool {
        defer { isSaving = false }
        do {
            switch change {
            case .operations(let operations):
                let currentBalance = try await repository.save(operations)
                journal = MoneyJournal(operations: operations, currentBalance: currentBalance)
            case .balance(let amount, let day):
                try await repository.saveBalance(amount, on: day)
                journal = MoneyJournal(operations: operations, currentBalance: Decimal(amount))
            }
            error = nil
            return true
        } catch MoneyLedgerError.snapshotChanged {
            loadState = .unavailable
            error = AppText.string("money.error.changed")
            return false
        } catch MoneyLedgerError.unavailable {
            loadState = .unavailable
            error = AppText.string("money.error.read")
            return false
        } catch {
            self.error = AppText.string("money.error.write")
            return false
        }
    }
}
