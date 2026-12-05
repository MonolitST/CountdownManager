import CountdownCore
import CountdownManagerUI
import Foundation

@MainActor
func testMoneyStorePersistenceAndRecovery(in directory: URL) async throws {
    let files = FileManager.default
    let url = directory.appendingPathComponent("money.json")
    let now = Date()
    let today = Day(now)
    let store = MoneyStore(fileURL: url, now: { now })
    precondition(store.isLoading && !store.canMutate && store.operations.isEmpty)
    await store.load()
    precondition(!store.isLoading && !store.isUnavailable && store.canMutate)
    precondition(!files.fileExists(atPath: url.path), "Loading a new ledger must not create the file")

    let expense = try MoneyOperation(kind: .expense, day: today, amount: 1_550, note: "Кофе")
    let income = try MoneyOperation(kind: .income, day: today, amount: 3_000, note: "Возврат")
    let tomorrow = MoneyLedger.adjacentDay(today, by: 1)!
    let future = try MoneyOperation(kind: .income, day: tomorrow, amount: 3_000)
    let rejectedFuture = await store.insert(future)?.value ?? false
    precondition(!rejectedFuture && store.operations.isEmpty && store.error == AppText.string("money.error.futureDate"))
    store.clearError()
    precondition(store.error == nil)
    let insert = store.insert(expense)
    precondition(insert != nil && store.isSaving && !store.canMutate && store.operations.isEmpty,
                 "Insert must reserve its write before the accepting interaction returns")
    precondition(store.insert(income) == nil, "A second write must not overtake admission")
    let inserted = await insert?.value ?? false
    let rejectedDuplicate = await store.insert(expense)?.value ?? false
    precondition(inserted && !rejectedDuplicate && store.operations == [expense])
    let rejectedMissing = await store.update(income, replacing: income)?.value ?? false
    precondition(!rejectedMissing && store.operations == [expense], "An edit must never create a deleted or missing identity")
    let savedIncome = await store.insert(income)?.value ?? false
    precondition(savedIncome && store.operations == [income, expense])

    let changed = try MoneyOperation(id: expense.id, kind: .expense, day: today, amount: 1_555, note: "Чай")
    let edit = store.update(changed, replacing: expense)
    precondition(edit != nil && store.isSaving && store.operations == [income, expense],
                 "Edit must be pending immediately, with the last committed rows still visible")
    let didEdit = await edit?.value ?? false
    precondition(didEdit && store.operations == [income, changed])
    let snapshot = MoneyRepository(fileURL: url)
    let durableOperations = try await snapshot.load()
    precondition(durableOperations == [income, changed])

    let externalEdit = try MoneyOperation(id: changed.id, kind: changed.kind, day: changed.day,
                                          amount: 1_650, note: "Другой редактор")
    try await snapshot.save([income, externalEdit])
    let staleDraft = try MoneyOperation(id: changed.id, kind: changed.kind, day: changed.day,
                                        amount: 1_750, note: "Старый черновик")
    let rejectedSave = await store.update(staleDraft, replacing: changed)?.value ?? false
    precondition(!rejectedSave && store.operations == [income, changed])
    precondition(store.isUnavailable && !store.canMutate && store.error == AppText.string("money.error.changed"))
    store.clearError()
    precondition(store.error != nil, "Dismissal must not hide the unavailability warning")
    await store.load()
    precondition(store.canMutate && store.operations == [income, externalEdit] && store.error == nil)
    let rejectedRetry = await store.update(staleDraft, replacing: changed)?.value ?? false
    let rejectedStaleDeletion = await store.remove(changed)?.value ?? false
    let rejectedDifferentID = await store.update(income, replacing: externalEdit)?.value ?? false
    precondition(!rejectedRetry && !rejectedStaleDeletion && !rejectedDifferentID)
    precondition(store.operations == [income, externalEdit] && store.error == AppText.string("money.error.operationChanged"))
    let unchangedExternalSnapshot = try await snapshot.load()
    precondition(unchangedExternalSnapshot == [income, externalEdit])

    let movedSnapshot = directory.appendingPathComponent("money.original.json")
    try files.moveItem(at: url, to: movedSnapshot)
    try files.createDirectory(at: url, withIntermediateDirectories: false)
    let witness = url.appendingPathComponent("original.txt")
    let witnessBytes = Data("Existing directory contents".utf8)
    try witnessBytes.write(to: witness)
    let rejectedDirectory = await store.remove(externalEdit)?.value ?? false
    precondition(!rejectedDirectory && store.operations == [income, externalEdit])
    precondition(store.isUnavailable && !store.canMutate && store.error == AppText.string("money.error.read"))
    let retainedWitness = try Data(contentsOf: witness)
    precondition(retainedWitness == witnessBytes, "A failed inspection must preserve all contents of the replacement")
    try files.moveItem(at: url, to: directory.appendingPathComponent("replacement"))
    try files.moveItem(at: movedSnapshot, to: url)
    await store.load()
    precondition(store.canMutate && store.operations == [income, externalEdit] && store.error == nil)

    let corruptBytes = Data("broken money file".utf8)
    try corruptBytes.write(to: url, options: .atomic)
    await store.load()
    precondition(store.isUnavailable && store.error == AppText.string("money.error.read"))
    let rejectedUnreadable = await store.insert(expense)?.value ?? false
    let retainedBytes = try Data(contentsOf: url)
    precondition(!rejectedUnreadable && retainedBytes == corruptBytes && store.operations == [income, externalEdit])

    let restoredBytes = try JSONEncoder().encode([externalEdit])
    try restoredBytes.write(to: url, options: .atomic)
    await store.load()
    let deletion = store.remove(externalEdit)
    precondition(deletion != nil && store.isSaving && !store.canMutate && store.operations == [externalEdit],
                 "Quit must see a confirmed deletion before its write task runs")
    let removed = await deletion?.value ?? false
    precondition(removed && store.operations.isEmpty && !store.isSaving)

    try await testMoneyWriteFailureCanRetry(in: directory.appendingPathComponent("retry"), operation: expense, now: now)
    print("PASS money store: committed state, exact identities, future-date guard, read safety and write retry")
    try await testMoneyBalanceLifecycle(in: directory.appendingPathComponent("balance"), at: now)
    try await testMoneyBalanceFailureCanRetry(in: directory.appendingPathComponent("balance-retry"), at: now)
}

@MainActor
private func testMoneyWriteFailureCanRetry(in directory: URL, operation: MoneyOperation, now: Date) async throws {
    let files = FileManager.default
    let path = directory.appendingPathComponent("money.json")
    let store = MoneyStore(fileURL: path, now: { now })
    await store.load()
    try Data("Blocks the ledger directory".utf8).write(to: directory)
    let rejected = await store.insert(operation)?.value ?? false
    precondition(!rejected && store.operations.isEmpty && store.canMutate && !store.isSaving)
    precondition(store.error == AppText.string("money.error.write"))
    try files.removeItem(at: directory)
    let committed = await store.insert(operation)?.value ?? false
    precondition(committed && store.operations == [operation] && store.error == nil)
}

@MainActor
private func testMoneyBalanceLifecycle(in directory: URL, at initialTime: Date) async throws {
    var now = initialTime
    let today = Day(now)
    let yesterday = MoneyLedger.adjacentDay(today, by: -1)!
    let tomorrow = MoneyLedger.adjacentDay(today, by: 1)!
    let journal = directory.appendingPathComponent("money.json")
    let store = MoneyStore(fileURL: journal, now: { now })
    await store.load()
    precondition(store.currentBalance == nil && store.canMutate)
    let existingIncome = try MoneyOperation(kind: .income, day: today, amount: 18_900)
    let existingExpense = try MoneyOperation(kind: .expense, day: yesterday, amount: 2_500)
    let insertedIncome = await store.insert(existingIncome)?.value ?? false
    let insertedExpense = await store.insert(existingExpense)?.value ?? false
    precondition(insertedIncome && insertedExpense && store.currentBalance == nil)

    let accepted = store.setBalance(0)
    precondition(accepted != nil && store.isSaving && store.currentBalance == nil)
    precondition(store.setBalance(222) == nil && store.remove(existingExpense) == nil,
                 "Balance saves reserve the same write slot as operations before returning")
    let didSetBalance = await accepted?.value ?? false
    precondition(didSetBalance && store.currentBalance == 0)

    let newExpense = try MoneyOperation(kind: .expense, day: today, amount: 1_401)
    let historicalIncome = try MoneyOperation(kind: .income, day: yesterday, amount: 300)
    let addedExpense = await store.insert(newExpense)?.value ?? false
    let addedHistorical = await store.insert(historicalIncome)?.value ?? false
    precondition(addedExpense && addedHistorical && store.currentBalance == -1_401,
                 "Same-day expenses count, even while new entries dated before reconciliation remain historical")
    now = tomorrow.date()
    let newIncome = try MoneyOperation(kind: .income, day: tomorrow, amount: 3_000)
    let addedIncome = await store.insert(newIncome)?.value ?? false
    precondition(addedIncome && store.currentBalance == 1_599)

    let movedReconciledExpense = try MoneyOperation(id: existingExpense.id, kind: .expense, day: tomorrow, amount: 888)
    let movedReconciled = await store.update(movedReconciledExpense, replacing: existingExpense)?.value ?? false
    precondition(movedReconciled && store.currentBalance == 1_599,
                 "Moving a reconciled historical identity into the new period must not count it again")
    let movedNewIncome = try MoneyOperation(id: newIncome.id, kind: .income, day: yesterday, amount: 2_100)
    let movedBefore = await store.update(movedNewIncome, replacing: newIncome)?.value ?? false
    precondition(movedBefore && store.currentBalance == -1_401)
    let movedAfter = await store.update(newIncome, replacing: movedNewIncome)?.value ?? false
    precondition(movedAfter && store.currentBalance == 1_599)
    let removedExpense = await store.remove(newExpense)?.value ?? false
    precondition(removedExpense && store.currentBalance == 3_000)
    let reopened = MoneyStore(fileURL: journal, now: { now })
    await reopened.load()
    precondition(reopened.currentBalance == 3_000 && reopened.operations == store.operations)

    let adjusted = await reopened.setBalance(8_000)?.value ?? false
    let removedBeforeAdjustment = await reopened.remove(newIncome)?.value ?? false
    precondition(adjusted && removedBeforeAdjustment && reopened.currentBalance == 8_000,
                 "Reconciliation resets which saved operations are already reflected in the amount")
    let sameDayAfterAdjustment = try MoneyOperation(kind: .expense, day: tomorrow, amount: 10)
    let appliedAfterAdjustment = await reopened.insert(sameDayAfterAdjustment)?.value ?? false
    precondition(appliedAfterAdjustment && reopened.currentBalance == 7_990)
    print("PASS money balance: unset and zero, day boundaries, reconciled IDs, corrections, deletion and restart")
}

@MainActor
private func testMoneyBalanceFailureCanRetry(in directory: URL, at now: Date) async throws {
    let journal = directory.appendingPathComponent("money.json")
    let store = MoneyStore(fileURL: journal, now: { now })
    await store.load()
    try Data("Blocks the ledger directory".utf8).write(to: directory)
    let failed = await store.setBalance(123)?.value ?? false
    precondition(!failed && store.currentBalance == nil && store.canMutate && store.error != nil)
    try FileManager.default.removeItem(at: directory)
    let retried = await store.setBalance(123)?.value ?? false
    precondition(retried && store.currentBalance == 123 && store.error == nil)
    try await testMoneyBalanceAfterLegacyWrites(at: journal, now: now)
    print("PASS money balance failure and compatibility: failed commit retry, valid legacy writes and wide exact totals")
}

@MainActor
private func testMoneyBalanceAfterLegacyWrites(at journal: URL, now: Date) async throws {
    for (checkpoint, kind, direction) in [
        (Int64.max, MoneyOperation.Kind.income, 1),
        (Int64.min, MoneyOperation.Kind.expense, -1)
    ] {
        let store = MoneyStore(fileURL: journal, now: { now })
        await store.load()
        let didSet = await store.setBalance(checkpoint)?.value ?? false
        precondition(didSet && store.currentBalance == Decimal(checkpoint))

        let legacyOperation = try MoneyOperation(kind: kind, day: Day(now), amount: 1)
        let legacyRows = [legacyOperation] + store.operations
        // Model the older binary, which rewrites the operations array and leaves the checkpoint alone.
        try JSONEncoder().encode(legacyRows).write(to: journal, options: .atomic)
        let reopened = MoneyStore(fileURL: journal, now: { now })
        await reopened.load()
        precondition(reopened.canMutate && reopened.operations == legacyRows &&
                     reopened.currentBalance == Decimal(checkpoint) + Decimal(direction))

        let newOperation = try MoneyOperation(kind: kind, day: Day(now), amount: 2)
        let added = await reopened.insert(newOperation)?.value ?? false
        precondition(added && reopened.currentBalance == Decimal(checkpoint) + Decimal(direction * 3))
        let durable = try await MoneyRepository(fileURL: journal).loadJournal()
        precondition(durable.operations == [newOperation] + legacyRows && durable.currentBalance == reopened.currentBalance)
    }
}
