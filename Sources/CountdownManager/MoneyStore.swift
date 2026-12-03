import Combine
import CountdownCore
import Foundation

@MainActor
package final class MoneyStore: ObservableObject {
    private enum LoadState {
        case unloaded, loading, ready, unavailable
    }

    private let repository: MoneyRepository
    private let now: () -> Date

    @Published private var loadState = LoadState.unloaded
    @Published package private(set) var operations: [MoneyOperation] = []
    @Published package private(set) var isSaving = false
    @Published package private(set) var error: String?

    package var isLoading: Bool { loadState == .unloaded || loadState == .loading }
    package var isUnavailable: Bool { loadState == .unavailable }
    package var canMutate: Bool { loadState == .ready && !isSaving }

    package init(fileURL: URL, now: @escaping () -> Date = Date.init) {
        self.repository = MoneyRepository(fileURL: fileURL)
        self.now = now
    }

    package func load() async {
        guard loadState != .loading, !isSaving else { return }
        loadState = .loading
        do {
            operations = try await repository.load()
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
        return startWrite([operation] + operations)
    }

    package func update(_ operation: MoneyOperation, replacing expected: MoneyOperation) -> Task<Bool, Never>? {
        guard canMutate, validateDate(operation) else { return nil }
        guard operation.id == expected.id, let index = operations.firstIndex(of: expected) else {
            return rejectChangedOperation()
        }
        var candidate = operations
        candidate[index] = operation
        return startWrite(candidate)
    }

    package func remove(_ expected: MoneyOperation) -> Task<Bool, Never>? {
        guard canMutate else { return nil }
        guard let index = operations.firstIndex(of: expected) else { return rejectChangedOperation() }
        var candidate = operations
        candidate.remove(at: index)
        return startWrite(candidate)
    }

    private func validateDate(_ operation: MoneyOperation) -> Bool {
        guard operation.day <= Day(now()) else {
            error = AppText.string("money.error.futureDate")
            return false
        }
        return true
    }

    private func rejectChangedOperation() -> Task<Bool, Never>? {
        error = AppText.string("money.error.operationChanged")
        return nil
    }

    private func startWrite(_ candidate: [MoneyOperation]) -> Task<Bool, Never> {
        // The window's Quit handler can run as soon as the accepting action returns.
        // Reserve the write before scheduling its task and publish rows after commit.
        isSaving = true
        return Task { await persist(candidate) }
    }

    private func persist(_ candidate: [MoneyOperation]) async -> Bool {
        defer { isSaving = false }
        do {
            try await repository.save(candidate)
            operations = candidate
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
